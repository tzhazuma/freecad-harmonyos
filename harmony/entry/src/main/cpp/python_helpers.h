// Embedded Python helper module ("fcbridge") executed once after FreeCAD + Part are imported.
// Everything here runs on the real cross-compiled FreeCAD 26.3 Part/OCCT stack.
#ifndef FC_PY_HELPERS_H
#define FC_PY_HELPERS_H

static const char* FC_PY_HELPERS = R"FCPY(
import json
import os

import FreeCAD
import Part

_OPS = ("fuse", "cut", "common")


def _num(p, key, default):
    try:
        return float(p.get(key, default))
    except Exception:
        return float(default)


def _make(spec):
    if not isinstance(spec, dict):
        raise ValueError("shape spec must be an object")
    kind = str(spec.get("kind", "box"))
    p = spec.get("params", {}) or {}
    if kind == "box":
        s = Part.makeBox(_num(p, "length", 20.0), _num(p, "width", 12.0), _num(p, "height", 8.0))
    elif kind == "cylinder":
        s = Part.makeCylinder(_num(p, "radius", 6.0), _num(p, "height", 16.0))
    elif kind == "sphere":
        s = Part.makeSphere(_num(p, "radius", 8.0))
    elif kind == "cone":
        s = Part.makeCone(_num(p, "radius1", 8.0), _num(p, "radius2", 2.0), _num(p, "height", 14.0))
    elif kind == "torus":
        s = Part.makeTorus(_num(p, "radius1", 10.0), _num(p, "radius2", 3.0))
    else:
        raise ValueError("unknown primitive kind '%s'" % kind)
    tr = spec.get("translate")
    if tr and len(tr) >= 3:
        s.translate(FreeCAD.Vector(float(tr[0]), float(tr[1]), float(tr[2])))
    return s


def _build(kind, params):
    if kind in _OPS:
        a = _make(params.get("a", {}))
        b = _make(params.get("b", {}))
        return getattr(a, kind)(b)
    return _make({"kind": kind, "params": params, "translate": params.get("translate")})


def _fillet(shape, params):
    fillet = params.get("fillet")
    if fillet:
        try:
            r = float(fillet)
            if r > 0:
                return shape.makeFillet(r, shape.Edges)
        except Exception:
            return shape
    return shape


def _stats(shape, tol):
    verts, tris = shape.tessellate(tol)
    bb = shape.BoundBox
    pts = []
    for v in verts:
        pts.extend((round(v.x, 4), round(v.y, 4), round(v.z, 4)))
    idx = []
    for t in tris:
        idx.extend((int(t[0]), int(t[1]), int(t[2])))
    return {
        "volume": round(float(shape.Volume), 4),
        "area": round(float(shape.Area), 4),
        "bbox": [
            round(bb.XMin, 4), round(bb.YMin, 4), round(bb.ZMin, 4),
            round(bb.XMax, 4), round(bb.YMax, 4), round(bb.ZMax, 4),
        ],
        "edges": len(shape.Edges),
        "faces": len(shape.Faces),
        "vertices": len(shape.Vertexes),
        "solids": len(shape.Solids),
        "tess_vertices": len(verts),
        "tess_triangles": len(tris),
        "points": pts,
        "indices": idx,
    }


def model(kind, params_json):
    try:
        params = json.loads(params_json) if params_json else {}
        if not isinstance(params, dict):
            params = {}
        shape = _build(str(kind), params)
        shape = _fillet(shape, params)
        tol = _num(params, "tolerance", 0.5)
        if tol <= 0:
            tol = 0.5
        out = {"ok": True, "kind": str(kind)}
        out.update(_stats(shape, tol))
        return json.dumps(out)
    except Exception as e:
        return json.dumps({"ok": False, "kind": str(kind), "error": "%s: %s" % (type(e).__name__, e)})


def export_shape(kind, params_json, out_dir):
    try:
        params = json.loads(params_json) if params_json else {}
        if not isinstance(params, dict):
            params = {}
        shape = _build(str(kind), params)
        shape = _fillet(shape, params)
        tol = _num(params, "tolerance", 0.5)
        if tol <= 0:
            tol = 0.5
        names = {"step": "freecad_model.step", "stl": "freecad_model.stl", "brep": "freecad_model.brep"}
        paths = {k: os.path.join(out_dir, v) for k, v in names.items()}
        shape.exportStep(paths["step"])
        shape.exportStl(paths["stl"], tol)
        shape.exportBrep(paths["brep"])
        files = {}
        for k, pth in paths.items():
            try:
                files[k] = {"path": pth, "bytes": os.path.getsize(pth)}
            except Exception:
                files[k] = {"path": pth, "bytes": -1}
        return json.dumps({"ok": True, "files": files})
    except Exception as e:
        return json.dumps({"ok": False, "error": "%s: %s" % (type(e).__name__, e)})


def info():
    import platform
    import sys
    out = {"ok": True, "python": platform.python_version(), "platform": sys.platform, "machine": platform.machine()}
    try:
        ver = list(FreeCAD.Version())
        out["freecad_version"] = [str(x) for x in ver]
        out["freecad"] = ".".join(str(x) for x in ver[:3])
    except Exception as e:
        out["freecad_error"] = str(e)
    try:
        out["occt"] = str(getattr(Part, "OCC_VERSION", "") or "")
    except Exception:
        out["occt"] = ""
    try:
        out["home"] = str(FreeCAD.getHomePath())
        out["user_app_data"] = str(FreeCAD.getUserAppDataDir())
    except Exception:
        pass
    try:
        out["mod_dirs"] = [str(d) for d in getattr(FreeCAD, "__ModDirs__", [])]
    except Exception:
        out["mod_dirs"] = []
    return json.dumps(out)
)FCPY";

#endif  // FC_PY_HELPERS_H
