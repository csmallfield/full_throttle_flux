"""Full Throttle Flux: check and export a gray box made in Maya.

Group and name the gray box like this, at the top of the scene (not inside
FTF_<level>, which the level build deletes and remakes):

    <level>_greybox                 the_drop_greybox
      <district>                    lowercase: summit, plunge, basin ...
        <Asset>                     a group, or a single mesh: one asset
          meshes, groups ...        anything below is that asset's gray box

Each asset becomes its own scene in Godot (td_<district>_<Asset>) and a
placement in the level's layout, as on the other levels:

  * Placement: the asset node's rotation and scale. The origin is worked out
    for you: the centre of the footprint, at the lowest point.
  * Assets with the same geometry (instances, or plain duplicates) share one
    scene, named after what their names have in common (Pylon01, Pylon02 ->
    Pylon). Scale then lives in the placement.
  * Materials: one Godot material per Maya material name. Faces on Maya's
    default material come in as "greybox".
  * Tier: family unless the asset or its district has an ftf_tier attribute
    (set_tier("hero") on the selection).

    import ftf_greybox as gb
    gb.check()                  # the flight check: a window listing what to fix
    gb.export()                 # check, then write <level>/_greybox/ next to the level's JSON
    gb.install_shelf_buttons()  # "FTFchk" and "FTFexp" on the current shelf

Then in the Godot project:

    godot --path . -s res://tools/art_pass/import_greybox.gd -- <level>
"""

import hashlib
import json
import math
import os
import re

import maya.api.OpenMaya as om
import maya.cmds as mc

SUFFIX = "_greybox"
TIERS = ("hero", "family", "env")
CM = 100.0
DEFAULT_MATERIALS = ("lambert1", "standardSurface1", "openPBRSurface1", "openPBR_shader1", "particleCloud1")
DISTRICT_RE = re.compile(r"^[a-z][a-z0-9_]*$")
ASSET_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_]*$")
DEFAULT_NAME_RE = re.compile(
    r"^(pCube|pSphere|pCylinder|pCone|pPlane|pTorus|pPipe|pPrism|pPyramid|pHelix|polySurface|group|null|transform)\d*$")
RESERVED_DISTRICTS = ("kit", "shared", "track")
CELL = 10000.0          # 100 m buckets for the clearance test
BIG_ASSET_TRIS = 20000
WINDOW = "ftfGreyboxCheck"


# --------------------------------------------------------------------------
# finding things
# --------------------------------------------------------------------------

def _levels():
    return [n[:-len(SUFFIX)] for n in mc.ls(assemblies=True) if n.endswith(SUFFIX) and len(n) > len(SUFFIX)]


def _level(level):
    if level:
        return level
    found = _levels()
    if len(found) == 1:
        return found[0]
    if not found:
        raise RuntimeError("No <level>%s group at the top of the scene (for example the_drop%s)." % (SUFFIX, SUFFIX))
    raise RuntimeError("Several gray box groups (%s): pass the level name." % ", ".join(found))


def _path(name):
    sel = om.MSelectionList()
    sel.add(name)
    return sel.getDagPath(0)


def _short(path_or_name):
    name = path_or_name if isinstance(path_or_name, str) else path_or_name.partialPathName()
    return name.split("|")[-1]


def _kids(path, fn_type=om.MFn.kTransform):
    out = []
    for i in range(path.childCount()):
        c = om.MDagPath(path)
        c.push(path.child(i))
        if c.apiType() == fn_type:
            out.append(c)
    return out


def _mesh_paths(path, others):
    """Every visible mesh shape below path. Other shape types are noted in others."""
    out = []

    def rec(p):
        for i in range(p.childCount()):
            c = om.MDagPath(p)
            c.push(p.child(i))
            if c.apiType() == om.MFn.kMesh:
                if not om.MFnDagNode(c).isIntermediateObject and c.isVisible():
                    out.append(c)
            elif c.apiType() == om.MFn.kTransform:
                rec(c)
            elif not om.MFnDagNode(c).isIntermediateObject:
                others.add(c.node().apiTypeStr[1:])
    rec(path)
    return out


def _tier(node, district_node):
    for n in (node, district_node):
        if mc.attributeQuery("ftf_tier", node=n, exists=True):
            return str(mc.getAttr(n + ".ftf_tier") or "")
    return "family"


def set_tier(tier="hero"):
    """Sets ftf_tier on the selected assets (or district groups)."""
    if tier not in TIERS:
        raise RuntimeError("tier must be one of %s" % ", ".join(TIERS))
    for n in mc.ls(selection=True, long=True, type="transform"):
        if not mc.attributeQuery("ftf_tier", node=n, exists=True):
            mc.addAttr(n, longName="ftf_tier", dataType="string")
        mc.setAttr(n + ".ftf_tier", tier, type="string")


# --------------------------------------------------------------------------
# geometry
# --------------------------------------------------------------------------

def _material(sg):
    """(name, colour) of the surface shader on a shading group."""
    if sg is None or sg.isNull():
        return "greybox", [0.55, 0.55, 0.58]
    plug = om.MFnDependencyNode(sg).findPlug("surfaceShader", False)
    src = plug.source()
    if src.isNull:
        return "greybox", [0.55, 0.55, 0.58]
    shader = om.MFnDependencyNode(src.node()).name()
    if shader.split(":")[-1] in DEFAULT_MATERIALS:
        return "greybox", [0.55, 0.55, 0.58]
    col = [0.55, 0.55, 0.58]
    for attr in ("color", "baseColor", "base_color", "outColor"):
        if mc.attributeQuery(attr, node=shader, exists=True):
            try:
                v = mc.getAttr(shader + "." + attr)[0]
                col = [round(float(c), 4) for c in v[:3]]
                break
            except (TypeError, ValueError, RuntimeError):
                pass
    name = re.sub(r"[^A-Za-z0-9_]", "_", shader.split(":")[-1])
    return name, col


def _extract(asset_path, issues, others):
    """Triangles of everything under an asset, in the asset node's own space (cm).

    Returns {material: {"p": [...], "n": [...], "uv": [...] or None, "color": [...]}}
    with three vertices per triangle, wound for Godot (clockwise from the front)."""
    inv = asset_path.inclusiveMatrixInverse()
    fwd_t = asset_path.inclusiveMatrix().transpose()
    surfaces = {}
    unassigned = 0
    for mp in _mesh_paths(asset_path, others):
        fn = om.MFnMesh(mp)
        if fn.numPolygons == 0:
            issues.append(("warning", mp.fullPathName(), "empty mesh, skipped"))
            continue
        try:
            sgs, face_sg = fn.getConnectedShaders(mp.instanceNumber())
        except RuntimeError:
            sgs, face_sg = [], []
        mats = [_material(sg) for sg in sgs]
        has_uv = fn.numUVs() > 0
        it = om.MItMeshPolygon(mp)
        while not it.isDone():
            fi = it.index()
            si = face_sg[fi] if fi < len(face_sg) else -1
            if si < 0 or si >= len(mats):
                unassigned += 1
                mname, mcol = "greybox", [0.55, 0.55, 0.58]
            else:
                mname, mcol = mats[si]
            s = surfaces.setdefault(mname, {"p": [], "n": [], "uv": [], "color": mcol, "uv_ok": True})
            verts = list(it.getVertices())
            local = {}
            for li, v in enumerate(verts):
                local.setdefault(v, li)
            try:
                pts, ids = it.getTriangles(om.MSpace.kWorld)
            except RuntimeError:
                it.next()
                continue
            for t in range(0, len(ids), 3):
                tri = []
                for k in range(3):
                    li = local[ids[t + k]]
                    p = om.MPoint(pts[t + k]) * inv
                    n = (it.getNormal(li, om.MSpace.kWorld) * fwd_t)
                    n.normalize()
                    uv = None
                    if has_uv:
                        try:
                            uv = it.getUV(li)
                        except RuntimeError:
                            uv = None
                    tri.append((p, n, uv))
                # make the corner order agree with the normals (mirrored
                # transforms flip it), then reverse it for Godot
                a, b, c = tri[0][0], tri[1][0], tri[2][0]
                g = (om.MVector(b - a)) ^ (om.MVector(c - a))
                avg = tri[0][1] + tri[1][1] + tri[2][1]
                if g * avg >= 0.0:
                    tri = [tri[0], tri[2], tri[1]]
                for p, n, uv in tri:
                    s["p"].extend((p.x, p.y, p.z))
                    s["n"].extend((n.x, n.y, n.z))
                    if uv is None:
                        s["uv_ok"] = False
                    else:
                        s["uv"].extend((uv[0], 1.0 - uv[1]))
            it.next()
    if unassigned:
        issues.append(("info", asset_path.fullPathName(),
                       "%d faces with no material: they come in as 'greybox'" % unassigned))
    return surfaces


def _recentre(surfaces):
    """Moves the origin to the centre of the footprint at the lowest point.
    Returns (offset, size) in the asset's own space (cm)."""
    lo = [float("inf")] * 3
    hi = [float("-inf")] * 3
    for s in surfaces.values():
        p = s["p"]
        for a in range(3):
            col = p[a::3]
            lo[a] = min(lo[a], min(col))
            hi[a] = max(hi[a], max(col))
    off = ((lo[0] + hi[0]) * 0.5, lo[1], (lo[2] + hi[2]) * 0.5)
    for s in surfaces.values():
        p = s["p"]
        for a in range(3):
            p[a::3] = [v - off[a] for v in p[a::3]]
    return off, [hi[a] - lo[a] for a in range(3)]


def _digest(surfaces):
    h = hashlib.md5()
    for name in sorted(surfaces):
        s = surfaces[name]
        h.update(name.encode("utf-8"))
        tris = []
        p = s["p"]
        for t in range(0, len(p), 9):
            tris.append(tuple(int(round(v)) for v in p[t:t + 9]))   # to the cm
        tris.sort()
        h.update(repr(tris).encode("utf-8"))
    return h.hexdigest()


def _stem(name):
    return re.sub(r"[_\d]+$", "", name)


# --------------------------------------------------------------------------
# the clearance envelope
# --------------------------------------------------------------------------

class _Envelope(object):
    """The space round the road that must stay empty: the 'clearance' mesh the
    level build brings in under FTF_<level>|track_guides."""

    def __init__(self, level):
        self.fn = None
        self.markers = []
        top = "|FTF_" + level
        if not mc.objExists(top):
            return
        for t in mc.listRelatives(top, allDescendents=True, type="transform", fullPath=True) or []:
            short = t.split("|")[-1].split(":")[-1]
            if short == "clearance":
                shapes = mc.listRelatives(t, shapes=True, type="mesh", fullPath=True, noIntermediate=True) or []
                if shapes:
                    self.fn = om.MFnMesh(_path(shapes[0]))
            elif re.match(r"^d\d{4}$", short):
                bb = mc.exactWorldBoundingBox(t)
                self.markers.append((int(short[1:]), ((bb[0] + bb[3]) * 0.5, (bb[1] + bb[4]) * 0.5, (bb[2] + bb[5]) * 0.5)))
        if self.fn is None:
            return
        self.accel = self.fn.autoUniformGridParams()
        self.points = self.fn.getPoints(om.MSpace.kWorld)
        self.cells = set()
        self.edges = {}
        for p in self.points:
            self.cells.add((int(math.floor(p.x / CELL)), int(math.floor(p.z / CELL))))
        for e in range(self.fn.numEdges):
            a, b = self.fn.getEdgeVertices(e)
            for v in (a, b):
                p = self.points[v]
                self.edges.setdefault((int(math.floor(p.x / CELL)), int(math.floor(p.z / CELL))), set()).add((a, b))

    def near(self, lo, hi):
        """True when a world box (cm) comes within a bucket of the envelope."""
        for cx in range(int(math.floor(lo[0] / CELL)) - 1, int(math.floor(hi[0] / CELL)) + 2):
            for cz in range(int(math.floor(lo[2] / CELL)) - 1, int(math.floor(hi[2] / CELL)) + 2):
                if (cx, cz) in self.cells:
                    return True
        return False

    def where(self, p):
        if not self.markers:
            return ""
        d, _ = min(self.markers, key=lambda m: (m[1][0] - p[0]) ** 2 + (m[1][1] - p[1]) ** 2 + (m[1][2] - p[2]) ** 2)
        return " near d%04d" % d

    @staticmethod
    def _hit(fn, a, b, accel):
        d = om.MFloatVector(b[0] - a[0], b[1] - a[1], b[2] - a[2])
        length = d.length()
        if length < 1e-4:
            return False
        d /= length
        res = fn.anyIntersection(om.MFloatPoint(a[0], a[1], a[2]), d, om.MSpace.kWorld, length, False,
                                 accelParams=accel)
        return res is not None and res[2] != -1 and res[1] <= length

    def intrudes(self, asset_path, world_tris, lo, hi):
        """Where a gray box asset comes inside the envelope, or None.
        world_tris: flat world positions (cm), nine floats per triangle."""
        # 1. an edge of the asset passes through the envelope's skin
        seen = set()
        for t in range(0, len(world_tris), 9):
            c = [tuple(world_tris[t + k * 3:t + k * 3 + 3]) for k in range(3)]
            for a, b in ((c[0], c[1]), (c[1], c[2]), (c[2], c[0])):
                key = (a, b) if a <= b else (b, a)
                if key in seen:
                    continue
                seen.add(key)
                if self._hit(self.fn, a, b, self.accel):
                    return ((a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5, (a[2] + b[2]) * 0.5)
        # 2. an edge of the envelope passes through the asset (big faces across the road)
        cand = set()
        for cx in range(int(math.floor(lo[0] / CELL)), int(math.floor(hi[0] / CELL)) + 1):
            for cz in range(int(math.floor(lo[2] / CELL)), int(math.floor(hi[2] / CELL)) + 1):
                cand |= self.edges.get((cx, cz), set())
        if cand:
            others = set()
            meshes = [(om.MFnMesh(mp), None) for mp in _mesh_paths(asset_path, others)]
            meshes = [(fn, fn.autoUniformGridParams()) for fn, _ in meshes]
            for ia, ib in cand:
                pa, pb = self.points[ia], self.points[ib]
                a, b = (pa.x, pa.y, pa.z), (pb.x, pb.y, pb.z)
                if any(max(a[k], b[k]) < lo[k] or min(a[k], b[k]) > hi[k] for k in range(3)):
                    continue
                for fn, accel in meshes:
                    if self._hit(fn, a, b, accel):
                        return ((a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5, (a[2] + b[2]) * 0.5)
        # 3. the asset sits wholly inside
        if world_tris:
            p = world_tris[0:3]
            d = om.MFloatVector(0.123, 1.0, 0.0717)
            d.normalize()
            res = self.fn.allIntersections(om.MFloatPoint(p[0], p[1], p[2]), d, om.MSpace.kWorld, 1.0e9, False,
                                           accelParams=self.accel)
            if res is not None and len(res[1]) % 2 == 1:
                return tuple(p)
        return None


# --------------------------------------------------------------------------
# collect + check
# --------------------------------------------------------------------------

def collect(level=None, clearance=True):
    """Reads the gray box group. Returns (level, sources, placements, issues).

    issues: (severity, node, message) with severity error / warning / info.
    An error means the export would be wrong or refused."""
    level = _level(level)
    issues = []
    top = "|" + level + SUFFIX
    if not mc.objExists(top):
        raise RuntimeError("No %s group at the top of the scene." % top[1:])
    top_path = _path(top)
    env = _Envelope(level) if clearance else None
    if clearance and env.fn is None:
        issues.append(("warning", top, "clearance not checked: build the level first (FTF button, %s_assets.json) "
                       "so its clearance envelope is in the scene" % level))

    for mp in _kids(top_path, om.MFn.kMesh):
        issues.append(("error", top, "the top group has a mesh of its own (%s): it needs a district" % _short(mp)))

    records = []
    for dp in _kids(top_path):
        dname = _short(dp)
        dnode = dp.fullPathName()
        d_ok = True
        if _kids(dp, om.MFn.kMesh):
            issues.append(("error", dnode, "a mesh sits directly in the top group: put it in a district group "
                           "(top / district / asset)"))
            continue
        if not DISTRICT_RE.match(dname):
            issues.append(("error", dnode, "district names are lowercase letters, digits and _ (rename '%s')" % dname))
            d_ok = False
        elif dname in RESERVED_DISTRICTS:
            issues.append(("error", dnode, "'%s' is a reserved district name" % dname))
            d_ok = False
        assets = _kids(dp)
        if not assets:
            issues.append(("warning", dnode, "empty district"))
        for ap in assets:
            name = _short(ap)
            node = ap.fullPathName()
            if not ap.isVisible():
                issues.append(("warning", node, "hidden: skipped"))
                continue
            ok = d_ok
            if ":" in name or not ASSET_RE.match(name):
                issues.append(("error", node, "asset names are letters, digits and _, starting with a letter "
                               "(no namespaces)"))
                ok = False
            elif DEFAULT_NAME_RE.match(name):
                issues.append(("warning", node, "still has Maya's default name: it becomes the asset's id"))
            tier = _tier(node, dnode)
            if tier not in TIERS:
                issues.append(("error", node, "ftf_tier '%s' is not one of %s" % (tier, ", ".join(TIERS))))
                ok = False
            others = set()
            surfaces = _extract(ap, issues, others)
            surfaces = {k: v for k, v in surfaces.items() if v["p"]}
            if others:
                issues.append(("warning", node, "%s ignored: only meshes are exported" % ", ".join(sorted(others))))
            if not surfaces:
                issues.append(("warning", node, "no visible meshes: skipped"))
                continue
            m = ap.inclusiveMatrix()
            tm = om.MTransformationMatrix(m)
            scale = tm.scale(om.MSpace.kWorld)
            shear = tm.shear(om.MSpace.kWorld)
            rot = tm.rotation(False)
            if any(abs(v) > 1e-4 for v in shear):
                issues.append(("error", node, "sheared (a rotated parent with uneven scale?): freeze its transforms"))
                ok = False
            if any(v < 0.0 for v in scale):
                issues.append(("error", node, "negative scale: freeze its transforms (mirror the meshes inside instead)"))
                ok = False
            elif any(abs(v - 1.0) > 1e-3 for v in scale):
                issues.append(("warning", node, "scale %.3g, %.3g, %.3g: placements should be at scale 1 "
                               "(fine for a deliberately stretched copy)" % tuple(scale)))
            if abs(rot.x) > 1e-3 or abs(rot.z) > 1e-3:
                issues.append(("warning", node, "tilted (rotate X %.1f, Z %.1f): assets are normally turned about Y only"
                               % (math.degrees(rot.x), math.degrees(rot.z))))
            off, size = _recentre(surfaces)
            tris = sum(len(s["p"]) for s in surfaces.values()) // 9
            if tris > BIG_ASSET_TRIS:
                issues.append(("warning", node, "%d triangles: heavy for a gray box" % tris))
            if max(size) < 50.0:
                issues.append(("warning", node, "only %.2f m across: check the scene's units" % (max(size) / CM)))
            # the placement: the node's rotation and scale, origin at the bottom centre
            place = om.MTransformationMatrix().setTranslation(om.MVector(*off), om.MSpace.kTransform).asMatrix() * m
            # where it is in the world, for the clearance test
            lo = [float("inf")] * 3
            hi = [float("-inf")] * 3
            world = []
            for s in surfaces.values():
                p = s["p"]
                for t in range(0, len(p), 3):
                    w = om.MPoint(p[t], p[t + 1], p[t + 2]) * place
                    world.extend((w.x, w.y, w.z))
                    for a, v in enumerate((w.x, w.y, w.z)):
                        lo[a] = min(lo[a], v)
                        hi[a] = max(hi[a], v)
            if env and env.fn is not None and env.near(lo, hi):
                hit = env.intrudes(ap, world, lo, hi)
                if hit:
                    issues.append(("error", node, "inside the clearance envelope%s (at %.0f, %.0f, %.0f m): nothing may "
                                   "come within 31 m of the centreline sideways, 2 m below to 19 m above it"
                                   % (env.where(hit), hit[0] / CM, hit[1] / CM, hit[2] / CM)))
                    ok = False
            records.append({"district": dname, "name": name, "node": node, "tier": tier, "ok": ok,
                            "surfaces": surfaces, "size": size, "matrix": place, "hash": _digest(surfaces), "tris": tris})

    # assets with the same geometry share a source
    groups = {}
    for r in records:
        groups.setdefault((r["district"], r["hash"]), []).append(r)
    sources = []
    taken = {}
    for (district, _), rs in sorted(groups.items(), key=lambda kv: (kv[0][0], sorted(r["name"] for r in kv[1])[0])):
        rs.sort(key=lambda r: r["name"])
        stems = set(_stem(r["name"]) for r in rs)
        name = rs[0]["name"]
        if len(rs) > 1 and len(stems) == 1 and list(stems)[0] and (district, list(stems)[0]) not in taken \
                and not any(o["district"] == district and o["name"] == list(stems)[0] and o not in rs for o in records):
            name = list(stems)[0]
        taken[(district, name)] = True
        tiers = set(r["tier"] for r in rs)
        if len(tiers) > 1:
            issues.append(("warning", rs[0]["node"], "%d copies of this asset have different tiers (%s): using %s"
                           % (len(rs), ", ".join(sorted(tiers)), rs[0]["tier"])))
        for r in rs:
            r["source"] = name
        sources.append({"district": district, "name": name, "tier": rs[0]["tier"], "size": rs[0]["size"],
                        "hash": rs[0]["hash"], "surfaces": rs[0]["surfaces"], "tris": rs[0]["tris"], "placements": len(rs)})
    if not records:
        issues.append(("error", top, "nothing to export: no district holds an asset with meshes"))
    shared = sum(1 for s in sources if s["placements"] > 1)
    issues.append(("info", top, "%d placements of %d assets in %d districts, %d triangles%s"
                   % (len(records), len(sources), len(set(r["district"] for r in records)),
                      sum(r["tris"] for r in records),
                      "; %d assets are placed more than once" % shared if shared else "")))
    order = {"error": 0, "warning": 1, "info": 2}
    issues.sort(key=lambda i: order[i[0]])
    return level, sources, records, issues


def _report(level, issues):
    errors = sum(1 for i in issues if i[0] == "error")
    warnings = sum(1 for i in issues if i[0] == "warning")
    verdict = "READY to export" if not errors else "NOT ready: %d to fix" % errors
    print("FTF gray box check, %s: %s (%d errors, %d warnings)" % (level, verdict, errors, warnings))
    for sev, node, msg in issues:
        print("  [%s] %s: %s" % (sev.upper(), node.split("|", 2)[-1] if node.count("|") > 1 else node.strip("|"), msg))
    if mc.about(batch=True):
        return
    if mc.window(WINDOW, exists=True):
        mc.deleteUI(WINDOW)
    mc.window(WINDOW, title="FTF gray box check: " + level, widthHeight=(900, 420))
    form = mc.formLayout()
    head = mc.text(label="%s    %d errors, %d warnings.    Click a line to select what it is about."
                   % (verdict, errors, warnings), align="left", font="boldLabelFont")
    nodes = [i[1] for i in issues]

    def pick(*_):
        idx = mc.textScrollList(lst, q=True, selectIndexedItem=True) or []
        sel = [nodes[i - 1] for i in idx if mc.objExists(nodes[i - 1])]
        if sel:
            mc.select(sel, replace=True)

    lst = mc.textScrollList(allowMultiSelection=True, selectCommand=pick, font="fixedWidthFont")
    for sev, node, msg in issues:
        short = node.split("|", 2)[-1] if node.count("|") > 1 else node.strip("|")
        mc.textScrollList(lst, e=True, append="%-8s %s:  %s" % (sev.upper(), short, msg))
    again = mc.button(label="Check again", command=lambda *_: check(level))
    exp = mc.button(label="Export", enable=not errors, command=lambda *_: export(level))
    mc.formLayout(form, e=True,
                  attachForm=[(head, "top", 8), (head, "left", 8), (head, "right", 8), (lst, "left", 8), (lst, "right", 8),
                              (again, "left", 8), (again, "bottom", 8), (exp, "right", 8), (exp, "bottom", 8)],
                  attachControl=[(lst, "top", 8, head), (lst, "bottom", 8, again)],
                  attachPosition=[(again, "right", 4, 50), (exp, "left", 4, 50)])
    mc.showWindow(WINDOW)


def check(level=None):
    """The flight check. Lists what would stop or spoil the export. Returns True when there are no errors."""
    level, _, _, issues = collect(level)
    _report(level, issues)
    return not any(i[0] == "error" for i in issues)


# --------------------------------------------------------------------------
# export
# --------------------------------------------------------------------------

def _level_folder(level):
    """<out>/<level>, taken from the JSON the level was built from."""
    top = "FTF_" + level
    if mc.objExists(top) and mc.attributeQuery("ftf_level", node=top, exists=True):
        p = mc.getAttr(top + ".ftf_level")
        if p and os.path.isdir(os.path.dirname(p)):
            return os.path.dirname(p)
    if mc.about(batch=True):
        raise RuntimeError("Pass out_dir: the level folder (the one holding %s_assets.json)." % level)
    res = mc.fileDialog2(fileMode=3, caption="The level's export folder (holds %s_assets.json)" % level)
    if not res:
        return None
    return res[0]


def export(level=None, out_dir=None, force=False):
    """Checks, then writes <level folder>/_greybox/ for import_greybox.gd.
    Refuses while the check has errors, unless force is set (assets with errors are then left out)."""
    level, sources, records, issues = collect(level)
    errors = [i for i in issues if i[0] == "error"]
    if errors and not force:
        _report(level, issues)
        mc.warning("FTF gray box: not exported, %d errors to fix (see the check)" % len(errors))
        return None
    base = out_dir or _level_folder(level)
    if not base:
        return None
    folder = os.path.join(base, "_greybox")
    if not os.path.isdir(folder):
        os.makedirs(folder)
    good = [r for r in records if r["ok"]]
    used = set((r["district"], r["source"]) for r in good)
    written = set()
    manifest = {
        "format": "ftf-greybox", "version": 1, "level": level, "units": "meters", "up_axis": "+Y",
        "winding": "clockwise from the front (Godot)",
        "matrix_layout": "16 floats: X axis, Y axis, Z axis, translation (4 each)",
        "maya_scene": mc.file(q=True, sceneName=True) or "",
        "sources": [], "placements": [],
    }
    for s in sources:
        if (s["district"], s["name"]) not in used:
            continue
        fname = "%s__%s.mesh.json" % (s["district"], s["name"])
        surfaces = []
        for mname in sorted(s["surfaces"]):
            d = s["surfaces"][mname]
            surf = {"material": mname, "color": d["color"],
                    "positions": [round(v / CM, 4) for v in d["p"]],
                    "normals": [round(v, 4) for v in d["n"]]}
            if d["uv_ok"] and d["uv"]:
                surf["uvs"] = [round(v, 5) for v in d["uv"]]
            surfaces.append(surf)
        with open(os.path.join(folder, fname), "w") as f:
            json.dump({"format": "ftf-greybox-mesh", "district": s["district"], "name": s["name"], "surfaces": surfaces}, f)
        written.add(fname)
        manifest["sources"].append({"district": s["district"], "name": s["name"], "tier": s["tier"],
                                    "size": [round(v / CM, 4) for v in s["size"]], "hash": s["hash"],
                                    "triangles": s["tris"], "mesh": fname,
                                    "materials": sorted(s["surfaces"])})
    for r in good:
        m = list(r["matrix"])
        m[12], m[13], m[14] = m[12] / CM, m[13] / CM, m[14] / CM
        manifest["placements"].append({"district": r["district"], "name": r["name"], "source": r["source"],
                                       "matrix": [round(v, 6) for v in m]})
    for f in os.listdir(folder):
        if f.endswith(".mesh.json") and f not in written:
            os.remove(os.path.join(folder, f))
    path = os.path.join(folder, "%s_greybox.json" % level)
    with open(path, "w") as f:
        json.dump(manifest, f, indent="\t")
    _report(level, issues)
    msg = "FTF gray box: %d placements of %d assets written to %s" % (len(good), len(manifest["sources"]), folder)
    if len(good) < len(records):
        msg += " (%d with errors left out)" % (len(records) - len(good))
    print(msg)
    print("Next, in the Godot project:  godot --path . -s res://tools/art_pass/import_greybox.gd -- %s" % level)
    return path


def install_shelf_buttons():
    """Adds FTFchk (flight check) and FTFexp (export) to the current shelf."""
    import maya.mel as mel
    shelf = mel.eval("$s = $gShelfTopLevel")
    current = mc.tabLayout(shelf, q=True, selectTab=True)
    here = os.path.dirname(os.path.abspath(__file__)).replace("\\", "/")
    head = ("import sys\nif %r not in sys.path: sys.path.append(%r)\n"
            "import ftf_greybox as gb\nimport importlib; importlib.reload(gb)\n" % (here, here))
    mc.shelfButton(parent=current, label="FTFchk", imageOverlayLabel="chk", image="pythonFamily.png",
                   annotation="FTF: check the gray box before export", command=head + "gb.check()", sourceType="python")
    mc.shelfButton(parent=current, label="FTFexp", imageOverlayLabel="exp", image="pythonFamily.png",
                   annotation="FTF: export the gray box for Godot", command=head + "gb.export()", sourceType="python")
