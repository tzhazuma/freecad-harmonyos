#!/usr/bin/env python3
"""Build fcpython.tar (ustar) shipped in the .hap rawfile and extracted by the native bridge
into <filesDir>/fc at first launch:

  python311.zip      CPython 3.11.9 stdlib (zipimport)
  Mod/Part/...       FreeCAD Part workbench Python layer (Init.py, BOPTools, BasicShapes, ...)
  Mod/Material/...   FreeCAD Material workbench Python layer + material cards
  Ext/freecad/...    FreeCAD 'freecad' support package (imported by FreeCADInit.py)

Usage: make_payload.py <freecad_src> <python311.zip> <out_tar>
"""
import sys
import tarfile
from pathlib import Path

SKIP_PARTS = {"test", "tests", "Test", "Tests", "parttests", "materialtests", "Gui"}
SKIP_FILES = {"TestPartApp.py", "TestPartGui.py", "TestPartPreview.py", "InitGui.py",
              "TestMaterialsApp.py", "TestMaterialsGui.py"}


def add_tree(tar, src_root, arc_root, keep_exts, keep_all=False):
    count = 0
    for p in sorted(src_root.rglob("*")):
        if not p.is_file():
            continue
        rel = p.relative_to(src_root)
        if any(part in SKIP_PARTS for part in rel.parts[:-1]):
            continue
        if rel.name in SKIP_FILES or rel.name == "CMakeLists.txt":
            continue
        if not keep_all and p.suffix not in keep_exts:
            continue
        if p.suffix in (".pyc", ".so", ".a", ".o"):
            continue
        arc = f"{arc_root}/{rel.as_posix()}"
        tar.add(str(p), arcname=arc, recursive=False)
        count += 1
    return count


def main():
    if len(sys.argv) != 4:
        print("usage: make_payload.py <freecad_src> <python311.zip> <out_tar>", file=sys.stderr)
        return 2
    src = Path(sys.argv[1])
    pyzip = Path(sys.argv[2])
    out = Path(sys.argv[3])
    out.parent.mkdir(parents=True, exist_ok=True)
    counts = {}
    with tarfile.open(out, "w", format=tarfile.USTAR_FORMAT) as tar:
        tar.add(str(pyzip), arcname="python311.zip", recursive=False)
        counts["python311.zip"] = 1
        counts["Mod/Part"] = add_tree(tar, src / "src/Mod/Part", "Mod/Part", {".py", ".pyi"})
        counts["Mod/Material"] = add_tree(
            tar, src / "src/Mod/Material", "Mod/Material", {".py", ".yml", ".yaml", ".json", ".FCMat", ".txt", ".md"},
            keep_all=True)
        counts["Ext/freecad"] = add_tree(tar, src / "src/Ext/freecad", "Ext/freecad", {".py"})
    print("payload entries:", counts)
    print("payload tar:", out, out.stat().st_size, "bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
