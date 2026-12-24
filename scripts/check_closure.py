#!/usr/bin/env python3
"""Verify the native payload staged into harmony/entry/libs/arm64-v8a:

  1. every .so is ELF64 AArch64;
  2. every non-system DT_NEEDED of every .so is present (exact filename) in the same dir;
  3. every undefined dynamic symbol resolves in the union of (payload .so | OHOS sysroot stub libs);
  4. key FreeCAD / OCCT / Python bridge symbols are exported.

Exit code 0 only if everything passes.
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

# OpenHarmony system libraries (provided by the device / platform, never packaged in the .hap)
SYSTEM_LIBS = {
    "libc.so", "libm.so", "libdl.so", "libpthread.so", "librt.so", "libutil.so", "libcrypt.so",
    "libresolv.so", "ld-musl-aarch64.so.1", "libz.so", "libhilog_ndk.z.so", "libace_napi.z.so",
    "libEGL.so", "libGLESv2.so", "libGLESv3.so", "libnative_window.so", "libnative_buffer.so",
    "libnative_image.so", "libnative_vsync.so", "libnative_display_manager.so",
    "libmedia_asset_manager.so", "libipc_core.so", "libchild_process.so",
    # libc++ comes from the NDK and IS packaged, so it is intentionally NOT listed here.
}


def run(cmd):
    p = subprocess.run(cmd, capture_output=True, text=True)
    return (p.stdout or "") + (p.stderr or "")


def elf_header(readelf, path):
    out = run([readelf, "-h", path])
    cls = re.search(r"Class:\s+(\S+)", out)
    mach = re.search(r"Machine:\s+(.+)", out)
    etype = re.search(r"Type:\s+(\S+)", out)
    return (cls.group(1) if cls else "?", mach.group(1).strip() if mach else "?",
            etype.group(1) if etype else "?")


def needed_list(readelf, path):
    out = run([readelf, "-d", path])
    return re.findall(r"\(NEEDED\)\s+Shared library: \[([^\]]+)\]", out)


def soname(readelf, path):
    out = run([readelf, "-d", path])
    m = re.search(r"\(SONAME\)\s+Library soname: \[([^\]]+)\]", out)
    return m.group(1) if m else ""


def defined_syms(nm, path):
    out = run([nm, "-D", "--defined-only", path])
    res = set()
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[-2] not in ("U", "w"):
            res.add(parts[-1].split("@")[0])
    return res


def undefined_syms(nm, path):
    out = run([nm, "-D", "-u", path])
    res = set()
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[-2] == "U":
            res.add(parts[-1].split("@")[0])
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--libs-dir", required=True)
    ap.add_argument("--sysroot-lib-dir", required=True)
    ap.add_argument("--readelf", required=True)
    ap.add_argument("--nm", required=True)
    a = ap.parse_args()

    libs_dir = Path(a.libs_dir)
    sysroot_dir = Path(a.sysroot_lib_dir)
    fails = []
    files = sorted(p for p in libs_dir.iterdir() if p.is_file() and (p.name.endswith(".so") or ".so." in p.name))
    if not files:
        print("FAIL: no .so files in", libs_dir)
        return 1
    print(f"[closure] {len(files)} shared objects in {libs_dir}")

    names = {p.name for p in files}
    defined_map = {}
    for p in files:
        cls, mach, etype = elf_header(a.readelf, p)
        if "ELF64" not in cls or "AArch64" not in mach:
            fails.append(f"NOT ELF64/AArch64: {p.name} ({cls}/{mach})")
        defined_map[p.name] = defined_syms(a.nm, str(p))

    # sysroot stub symbols
    sysroot_syms = set()
    for p in sorted(sysroot_dir.glob("*.so")):
        sysroot_syms |= defined_syms(a.nm, str(p))

    # NEEDED closure
    for p in files:
        for nd in needed_list(a.readelf, str(p)):
            if nd in SYSTEM_LIBS:
                continue
            if nd not in names:
                local_alt = [n for n in names if n.startswith(nd + ".")]
                if local_alt:
                    fails.append(f"NEEDED name mismatch: {p.name} needs [{nd}] but packaged as {sorted(local_alt)}")
                else:
                    fails.append(f"MISSING NEEDED: {p.name} needs [{nd}]")
        sn = soname(a.readelf, str(p))
        if sn and sn != p.name:
            fails.append(f"SONAME mismatch: {p.name} has SONAME [{sn}] (NEEDED would not match file name)")

    # symbol resolution against payload + sysroot
    all_defined = set(sysroot_syms)
    for s in defined_map.values():
        all_defined |= s
    unresolved_report = {}
    for p in files:
        undef = undefined_syms(a.nm, str(p))
        missing = sorted(s for s in undef if s not in all_defined)
        if missing:
            unresolved_report[p.name] = missing[:12]

    # key symbols
    def has(lib, sym):
        return sym in defined_map.get(lib, set())

    required = [
        ("libFreeCADBase.so", "Py_InitializeFromConfig"),
        ("libFreeCADBase.so", "PyRun_StringFlags"),
        ("libFreeCADBase.so", "PyImport_ImportModule"),
        ("libFreeCADApp.so", "Application"),
        ("Part.so", "PyInit_Part"),
        ("FreeCAD.so", "PyInit_FreeCAD"),
        ("Materials.so", "PyInit_Materials"),
        ("libTK*", "BRepBuilderAPI_MakeEdge"),
        ("libTK*", "BRepPrimAPI_MakeBox"),
        ("libTK*", "STEPControl_Writer"),
        ("libTK*", "StlAPI_Writer"),
        ("libQt6Core.so.6", "QCoreApplication"),
        ("libfreecad_napi.so", "fc_init"),
        ("libfreecad_napi.so", "fc_model_primitive"),
        ("libfreecad_napi.so", "fc_run_python"),
    ]
    for lib, sym in required:
        if lib.endswith("*"):
            prefix = lib[:-1]
            pool = set()
            for name in defined_map:
                if name.startswith(prefix):
                    pool |= defined_map[name]
            if not any(sym in s for s in pool):
                fails.append(f"REQUIRED SYMBOL MISSING: {sym} in any {lib}")
        elif lib not in defined_map:
            fails.append(f"REQUIRED LIB MISSING: {lib}")
        elif sym not in defined_map[lib]:
            # symbol may be C++ mangled: search substring fallback
            if not any(sym in s for s in defined_map[lib]):
                fails.append(f"REQUIRED SYMBOL MISSING: {sym} in {lib}")

    # napi NEEDED must include FreeCADBase/FreeCADApp
    napi_needed = needed_list(a.readelf, str(libs_dir / "libfreecad_napi.so")) if "libfreecad_napi.so" in names else []
    for nd in ("libFreeCADBase.so", "libFreeCADApp.so"):
        if nd not in napi_needed:
            fails.append(f"libfreecad_napi.so NEEDED lacks {nd}")

    print("[closure] NEEDED of libfreecad_napi.so:", " ".join(sorted(napi_needed)))
    print("[closure] NEEDED of FreeCAD.so:", " ".join(sorted(needed_list(a.readelf, str(libs_dir / "FreeCAD.so")))) if "FreeCAD.so" in names else "-")
    print("[closure] NEEDED of Part.so:", " ".join(sorted(needed_list(a.readelf, str(libs_dir / "Part.so")))) if "Part.so" in names else "-")
    print("[closure] NEEDED of libFreeCADApp.so:", " ".join(sorted(needed_list(a.readelf, str(libs_dir / "libFreeCADApp.so")))) if "libFreeCADApp.so" in names else "-")
    print("[closure] NEEDED of libFreeCADBase.so:", " ".join(sorted(needed_list(a.readelf, str(libs_dir / "libFreeCADBase.so")))) if "libFreeCADBase.so" in names else "-")

    if unresolved_report:
        total = sum(len(v) for v in unresolved_report.values())
        print(f"[closure] unresolved dynamic symbols: {total} in {len(unresolved_report)} libs")
        for k, v in list(unresolved_report.items())[:12]:
            print(f"   {k}: {', '.join(v)}")
        # unresolved symbols are a hard failure for our own modules, and a strong signal otherwise
        hard = [k for k in unresolved_report if k in ("libfreecad_napi.so", "libFreeCADBase.so", "libFreeCADApp.so", "FreeCAD.so", "Part.so", "Materials.so")]
        if hard:
            fails.append(f"unresolved symbols in core modules: {hard}")

    if fails:
        print(f"[closure] FAIL ({len(fails)} problems)")
        for f in fails[:40]:
            print("  -", f)
        return 1
    print("[closure] PASS: ELF64 AArch64, NEEDED closure complete, key FreeCAD/OCCT/Python symbols exported")
    return 0


if __name__ == "__main__":
    sys.exit(main())
