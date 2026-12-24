#!/usr/bin/env python3
"""Replace one entry inside a .hap (zip) in place, preserving all other entries.

Used to swap the NDK-15 libc++_shared.so that hvigor bundles into the unsigned .hap for
the libc++ 18 runtime (FreeCAD 26.3 C++23 std::format needs it; SONAME is unchanged).

Usage: hap_replace_lib.py <hap> <zip_entry_name> <new_file>
"""
import os
import sys
import zipfile


def main():
    if len(sys.argv) != 4:
        print("usage: hap_replace_lib.py <hap> <entry> <new_file>", file=sys.stderr)
        return 2
    hap, entry, newfile = sys.argv[1], sys.argv[2], sys.argv[3]
    data_new = open(newfile, "rb").read()
    tmp = hap + ".tmp"
    replaced = False
    with zipfile.ZipFile(hap) as zin, zipfile.ZipFile(tmp, "w") as zout:
        for item in zin.infolist():
            data = zin.read(item.filename)
            if item.filename == entry:
                data = data_new
                replaced = True
            zi = zipfile.ZipInfo(item.filename, date_time=item.date_time)
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = item.external_attr
            zi.create_system = item.create_system
            zout.writestr(zi, data)
    if not replaced:
        os.unlink(tmp)
        print(f"ERROR: entry {entry} not found in {hap}", file=sys.stderr)
        return 1
    os.replace(tmp, hap)
    print(f"replaced {entry} with {newfile} ({len(data_new)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
