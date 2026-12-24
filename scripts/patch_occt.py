#!/usr/bin/env python3
"""Minimal OpenCASCADE 7.9.3 source tweak for OpenHarmony (idempotent).

adm/MODULES lists the toolkits of each module. DataExchange needs TKXCAF, whose EXTERNLIB pulls
TKService + TKV3d from the Visualization module. Restrict Visualization to those two
platform-independent toolkits so the GL/GLES/VTK/D3D renderers (TKOpenGl, TKOpenGles, TKMeshVS,
TKIVtk, TKD3DHost) are not built: OpenHarmony has no desktop GL/X11/VTK stack.
"""
import sys
from pathlib import Path


def main():
    root = Path(sys.argv[1])
    p = root / "adm" / "MODULES"
    s = p.read_text()
    out = []
    changed = False
    for line in s.splitlines():
        if line.startswith("Visualization "):
            if line.strip() != "Visualization TKService TKV3d":
                out.append("Visualization TKService TKV3d")
                changed = True
            else:
                out.append(line)
        else:
            out.append(line)
    if changed:
        p.write_text("\n".join(out) + "\n")
        print("patch_occt: adm/MODULES Visualization -> TKService TKV3d")
    else:
        print("patch_occt: adm/MODULES already trimmed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
