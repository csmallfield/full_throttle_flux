"""Full Throttle Flux: build a whole level in Maya from its art pass export.

Reads <level>_assets.json written by tools/art_pass/export_level_assets.gd
(after tools/art_pass/blender/glb_to_fbx.py has made the FBX files) and builds:

    FTF_<level>
      track            referenced track FBX, on a reference layer (visible, not selectable)
      _library         hidden: one copy of every source (guide or your art)
      <district>       one group per district
        <asset id>     an instance of its source, placed from the JSON
        <asset id>     or, for an assembly, a group of instances of its components

An assembly (Swoopy's supports, webs, overhead clusters ...) is built from a
small kit of components, so one model in kit/<component id>/ shows up in
every assembly that uses it. Put <asset id>.ma in the assembly's own folder
to replace that one assembly with a model of its own.

Your art replaces the guide automatically: if <district>/<id>/ next to the
guide holds <id>.ma, <id>.mb or <id>_art.fbx, that file is referenced instead.

Usage (Script Editor, Python tab, or a shelf button):

    import sys
    sys.path.append(r"D:/06_GitHub/Godot/full_throttle_flux/full_throttle_flux/tools/art_pass/maya")
    import ftf_level_import as ftf
    ftf.build()                     # asks for the JSON
    ftf.build(r"D:/03_projects/FTF_MPJ/data/level_assets/hairpin_alley/hairpin_alley_assets.json")
    ftf.install_shelf_button()      # adds FTF, Edit, Back and Same buttons to the current shelf

Modelling an asset (Edit / Back):

    ftf.edit_selected()   # select any placement, then Edit: opens <id>.ma, or makes it
                          # at the origin with the guide on a reference layer
    ftf.back()            # saves the asset, reopens the level scene, swaps in new art
    ftf.refresh()         # in a level scene: swaps guides that now have art, no rebuild
    ftf.select_same()     # selects every placement that shares the selected one's model

In an assembly, Edit opens the component you selected, and Same selects that
component in every assembly.

Model the asset at the origin, under the <id> group. The guide is tagged
ftf_guide and hidden when the file is used in a level. Nothing is ever moved
back: the layout in Godot holds where every asset goes.

Re-running rebuilds FTF_<level> and removes only what this script created
(namespaces ftf_<level>__*, the level's layers and sets). Works in any linear working unit
(cm, m, ...): FBX units and placements are converted on the way in.
"""

import json
import os

import maya.api.OpenMaya as om
import maya.cmds as mc

# xform -matrix reads translation in Maya's internal unit (cm) whatever the
# scene's working unit, so placements are always converted metres -> cm.
CM_PER_M = 100.0
ART_NAMES = ("{id}.ma", "{id}.mb", "{id}_art.fbx")
TAG = "ftf_level"


def _ensure_fbx():
    if not mc.pluginInfo("fbxmaya", q=True, loaded=True):
        mc.loadPlugin("fbxmaya", quiet=True)


def _file_type(path):
    ext = os.path.splitext(path)[1].lower()
    return {".ma": "mayaAscii", ".mb": "mayaBinary", ".fbx": "FBX"}[ext]


def _ns(level, name=""):
    """ftf_<level>__<name>: one prefix per level, so rebuilding one level (or
    the greeble library) leaves the others in the scene alone."""
    clean = lambda t: "".join(c if c.isalnum() else "_" for c in t)
    return "ftf_%s__%s" % (clean(level), clean(name))


def _source(asset):
    """The asset scene's id. Shared scenes (deck lights, city prototypes) have
    many placements, each with its own id, but one source and one art file."""
    return asset.get("source") or asset["id"]


def _find_art(base, asset):
    sid = _source(asset)
    folder = os.path.join(base, asset["district"], sid)
    for pat in ART_NAMES:
        p = os.path.join(folder, pat.format(id=sid))
        if os.path.isfile(p):
            return p
    return None


def _guide_fbx(base, asset):
    g = asset.get("guide") or ""
    if not g:
        return None
    p = os.path.join(base, os.path.splitext(g)[0] + ".fbx")
    return p if os.path.isfile(p) else None


def _clean_imported(group):
    """FBX from Blender lands with a 100x scale on its root and locator shapes
    on its empties. Freeze the hierarchy and drop the locators."""
    kids = mc.listRelatives(group, children=True, type="transform", fullPath=True) or []
    for k in kids:
        try:
            mc.makeIdentity(k, apply=True, translate=False, rotate=True, scale=True, normal=0)
        except RuntimeError:
            pass  # referenced or locked nodes: leave as is
    locs = mc.listRelatives(group, allDescendents=True, type="locator", fullPath=True) or []
    if locs:
        mc.delete(locs)


def _load(path, ns, group_name, reference):
    """Imports (or references) a file into its own namespace, grouped under
    a new transform. Returns the group's full path.

    FBX import ignores -namespace, so imports go in by setting the current
    namespace instead; references honour the flag."""
    before = set(mc.ls(assemblies=True, long=True))
    ftype = _file_type(path)
    if reference:
        mc.file(path, reference=True, type=ftype, ignoreVersion=True,
                namespace=ns, mergeNamespacesOnClash=False)
    else:
        mc.namespace(set=":")
        if not mc.namespace(exists=":" + ns):
            mc.namespace(add=ns)
        mc.namespace(set=":" + ns)
        try:
            mc.file(path, i=True, type=ftype, ignoreVersion=True)
        finally:
            mc.namespace(set=":")
    new = [n for n in mc.ls(assemblies=True, long=True) if n not in before]
    grp = mc.ls(mc.group(empty=True, world=True, name=group_name), long=True)[0]
    if new:
        mc.parent(new, grp)
    if not reference:
        _clean_imported(grp)
    else:
        _hide_guides(grp)
    return grp


def _hide_guides(group):
    """An asset file made by edit_selected() keeps its guide for reference;
    hide it wherever the file is used."""
    for n in mc.listRelatives(group, allDescendents=True, type="transform", fullPath=True) or []:
        if mc.attributeQuery("ftf_guide", node=n, exists=True):
            try:
                mc.setAttr(n + ".visibility", False)
            except RuntimeError:
                pass


def _cleanup(level):
    top = "FTF_" + level
    # references this script made
    for ref in mc.file(q=True, reference=True) or []:
        try:
            ns = mc.file(ref, q=True, namespace=True)
        except RuntimeError:
            continue
        if ns.startswith(_ns(level)):
            owner = mc.ls(mc.referenceQuery(ref, nodes=True) or [], long=True)
            if any(n.startswith("|" + top + "|") for n in owner) or not owner:
                mc.file(ref, removeReference=True)
    if mc.objExists(top):
        mc.delete(top)
    for ns in mc.namespaceInfo(":", listOnlyNamespaces=True) or []:
        if ns.startswith(_ns(level)) and mc.namespace(exists=ns):
            try:
                mc.namespace(removeNamespace=ns, deleteNamespaceContent=True)
            except RuntimeError:
                pass
    for n in mc.ls("ftf_%s_*" % level, type=("displayLayer", "objectSet")) or []:
        mc.delete(n)


def _mobject(path):
    sel = om.MSelectionList()
    sel.add(path)
    return sel.getDependNode(0)


def _instance_under(src_kids, parent_obj, name):
    """A new transform under parent_obj that shares the source's children.

    Made in place with OpenMaya: instancing the source group with cmds and
    then reparenting it gets slower with every instance already in the
    scene, which made a 12,000-block city take hours."""
    dg = om.MDagModifier()
    xf = dg.createNode("transform", parent_obj)
    dg.renameNode(xf, name)
    dg.doIt()
    fn = om.MFnDagNode(xf)
    for k in src_kids:
        fn.addChild(k, om.MFnDagNode.kNextPos, True)  # True: keep it under the source too (an instance)
    return fn.fullPathName()


def _source_kids(src, asset, level, lib, is_art, sources, source_kids):
    """Loads a source file into _library once and returns its children, which
    every placement of it instances."""
    if src not in sources:
        sid = _source(asset)
        g = _load(src, _ns(level, ("art_" if is_art else "guide_") + sid), "src_" + sid, reference=is_art)
        sources[src] = mc.ls(mc.parent(g, lib), long=True)[0]
        fn = om.MFnDagNode(_mobject(sources[src]))
        source_kids[src] = [fn.child(c) for c in range(fn.childCount())]
    return source_kids[src]


def _tag(node, asset, has_art):
    for attr, val in (("ftf_id", asset["id"]), ("ftf_source", _source(asset)), ("ftf_district", asset["district"]),
                      ("ftf_tier", asset.get("tier", "")), ("ftf_scene", asset.get("scene", ""))):
        mc.addAttr(node, longName=attr, dataType="string")
        mc.setAttr(node + "." + attr, val, type="string")
    for attr in ("track_d", "track_lat"):
        mc.addAttr(node, longName=attr, attributeType="double")
        mc.setAttr(node + "." + attr, float(asset.get(attr, 0.0)))
    mc.addAttr(node, longName="ftf_has_art", attributeType="bool")
    mc.setAttr(node + ".ftf_has_art", bool(has_art))


def build(json_path=None, use_art=True, with_track=True):
    """Builds (or rebuilds) FTF_<level> from an assets JSON. Returns the top group."""
    if json_path is None:
        res = mc.fileDialog2(fileMode=1, caption="FTF level assets or greebles JSON",
                             fileFilter="FTF exports (*_assets.json greebles.json)")
        if not res:
            return None
        json_path = res[0]
    with open(json_path, "r") as f:
        data = json.load(f)
    if data.get("format") == "ftf-greebles":
        return build_greebles(json_path)
    if data.get("format") != "ftf-level-assets":
        raise RuntimeError("%s is not an FTF level assets file" % json_path)
    base = os.path.dirname(json_path)
    level = data["level"]
    unit = mc.currentUnit(q=True, linear=True)
    k = CM_PER_M
    _ensure_fbx()
    _cleanup(level)

    top = mc.ls(mc.group(empty=True, name="FTF_" + level), long=True)[0]
    mc.addAttr(top, longName=TAG, dataType="string")
    mc.setAttr(top + "." + TAG, json_path, type="string")
    lib = mc.ls(mc.group(empty=True, name="_library", parent=top), long=True)[0]
    mc.setAttr(lib + ".visibility", False)

    if with_track and data.get("track", {}).get("glb"):
        tpath = os.path.join(base, os.path.splitext(data["track"]["glb"])[0] + ".fbx")
        if os.path.isfile(tpath):
            g = _load(tpath, _ns(level, "track"), "track", reference=True)
            g = mc.ls(mc.parent(g, top), long=True)[0]
            for loc in mc.listRelatives(g, allDescendents=True, type="locator", fullPath=True) or []:
                mc.setAttr(loc + ".visibility", False)  # Blender's empties, as reference edits
            lay = mc.createDisplayLayer(name="ftf_%s_track" % level, empty=True)
            mc.editDisplayLayerMembers(lay, g, noRecurse=True)
            mc.setAttr(lay + ".displayType", 2)
        else:
            mc.warning("track FBX missing (%s): run glb_to_fbx.py" % tpath)

    if with_track and data.get("track", {}).get("guides"):
        gpath = os.path.join(base, os.path.splitext(data["track"]["guides"])[0] + ".fbx")
        if os.path.isfile(gpath):
            # the space to keep empty (wireframe) and an arrow every 100 m of the lap
            g = _load(gpath, _ns(level, "guides"), "track_guides", reference=True)
            g = mc.ls(mc.parent(g, top), long=True)[0]
            for loc in mc.listRelatives(g, allDescendents=True, type="locator", fullPath=True) or []:
                mc.setAttr(loc + ".visibility", False)
            kids = mc.listRelatives(g, allDescendents=True, type="transform", fullPath=True) or []
            short = lambda n: n.split("|")[-1].split(":")[-1]
            for name, display in (("clearance", 1), ("markers", 2)):
                nodes = [n for n in kids if short(n) == name]
                if nodes:
                    lay = mc.createDisplayLayer(name="ftf_%s_%s" % (level, name), empty=True)
                    mc.editDisplayLayerMembers(lay, nodes, noRecurse=True)
                    mc.setAttr(lay + ".displayType", display)
        else:
            mc.warning("track guides FBX missing (%s): run glb_to_fbx.py" % gpath)

    assets = data["assets"]
    interactive = not mc.about(batch=True)
    if interactive:
        mc.progressWindow(title="FTF " + level, progress=0, maxValue=len(assets),
                          status="placing assets", isInterruptable=True)
    sources = {}
    source_kids = {}
    districts = {}
    district_obj = {}
    sets = {}
    missing = []
    placed = 0
    placed_parts = 0
    try:
        for i, a in enumerate(assets):
            if interactive:
                if mc.progressWindow(q=True, isCancelled=True):
                    break
                mc.progressWindow(e=True, progress=i, status=a["id"])
            art = _find_art(base, a) if use_art else None
            src = art or _guide_fbx(base, a)
            d = a["district"]
            if d not in districts:
                districts[d] = mc.ls(mc.group(empty=True, name=d, parent=top), long=True)[0]
                district_obj[d] = _mobject(districts[d])
                lay = mc.createDisplayLayer(name="ftf_%s_%s" % (level, d), empty=True)
                mc.editDisplayLayerMembers(lay, districts[d], noRecurse=True)
            parts = a.get("parts") or []
            if art is None and parts:
                # an assembly: a group at the asset's placement, one instance per component
                node = mc.createNode("transform", name=a["id"], parent=districts[d])
                node = mc.ls(node, long=True)[0]
                node_obj = _mobject(node)
                all_art = True
                if src is not None:
                    # what the assembly has besides components (swept tunnel walls)
                    own = _instance_under(_source_kids(src, a, level, lib, False, sources, source_kids),
                                          node_obj, a["id"] + "_own")
                for p in parts:
                    part_art = _find_art(base, p) if use_art else None
                    psrc = part_art or _guide_fbx(base, p)
                    if psrc is None:
                        missing.append("%s/%s" % (a["id"], p["id"]))
                        continue
                    all_art = all_art and bool(part_art)
                    kids = _source_kids(psrc, p, level, lib, bool(part_art), sources, source_kids)
                    child = _instance_under(kids, node_obj, p["id"])
                    pm = list(p["matrix"])
                    pm[12], pm[13], pm[14] = pm[12] * k, pm[13] * k, pm[14] * k
                    mc.xform(child, matrix=pm, worldSpace=False)
                    for attr, val in (("ftf_id", p["id"]), ("ftf_source", _source(p))):
                        mc.addAttr(child, longName=attr, dataType="string")
                        mc.setAttr(child + "." + attr, val, type="string")
                    placed_parts += 1
                art = all_art  # for the ftf_has_art tag
            elif src is None and a.get("kind") == "light":
                # light-only asset (deck lights): a 1 m locator marks it
                node = mc.createNode("transform", name=a["id"], parent=districts[d])
                node = mc.ls(node, long=True)[0]
                shape = mc.createNode("locator", name=a["id"] + "Shape", parent=node)
                mc.setAttr(shape + ".localScale", 100.0, 100.0, 100.0)
            elif src is None:
                missing.append(a["id"])
                continue
            else:
                kids = _source_kids(src, a, level, lib, bool(art), sources, source_kids)
                node = _instance_under(kids, district_obj[d], a["id"])
            m = list(a["matrix"])
            m[12], m[13], m[14] = m[12] * k, m[13] * k, m[14] * k
            mc.xform(node, matrix=m, worldSpace=False)
            _tag(node, a, bool(art))
            tier = a.get("tier") or "untiered"
            if tier not in sets:
                sets[tier] = mc.sets(empty=True, name="ftf_%s_%s" % (level, tier))
            mc.sets(node, add=sets[tier])
            placed += 1
    finally:
        if interactive:
            mc.progressWindow(endProgress=True)
    mc.select(clear=True)
    msg = "FTF %s: %d assets placed from %d sources (%s units)" % (level, placed, len(sources), unit)
    if placed_parts:
        msg += ", %d component placements" % placed_parts
    if missing:
        msg += "; %d without an FBX guide (run glb_to_fbx.py): %s" % (
            len(missing), ", ".join(missing[:5]) + (" ..." if len(missing) > 5 else ""))
        mc.warning(msg)
    else:
        print(msg)
    return top


GREEBLE_ROWS = ("ground", "wall_face", "wall_top", "outside", "overhead", "unused")


def build_greebles(json_path):
    """Builds FTF_greebles from the shared greebles.json: every greeble once, at
    true size, in one row per rail layer (ground, wall face, wall top, outside,
    overhead, then any no style uses). Like the levels, <name>.ma, <name>.mb or
    <name>_art.fbx in the greeble's folder is referenced in place of its guide."""
    with open(json_path, "r") as f:
        data = json.load(f)
    base = os.path.dirname(json_path)
    k = CM_PER_M
    _ensure_fbx()
    _cleanup("greebles")
    top = mc.ls(mc.group(empty=True, name="FTF_greebles"), long=True)[0]
    mc.addAttr(top, longName=TAG, dataType="string")
    mc.setAttr(top + "." + TAG, json_path, type="string")
    rows = {}
    for g in data["greebles"]:
        layers = g.get("layers") or []
        rows.setdefault(layers[0] if layers else "unused", []).append(g)
    z = 0.0
    placed = 0
    for row in GREEBLE_ROWS:
        items = sorted(rows.get(row, []), key=lambda g: g["id"])
        if not items:
            continue
        rgrp = mc.ls(mc.group(empty=True, name=row, parent=top), long=True)[0]
        depth = max(g["size"][2] for g in items)
        x = 0.0
        for g in items:
            asset = {"id": g["id"], "district": "", "guide": g.get("guide", "")}
            art = None
            for pat in ART_NAMES:
                cand = os.path.join(base, g["id"], pat.format(id=g["id"]))
                if os.path.isfile(cand):
                    art = cand
                    break
            src = art or _guide_fbx(base, asset)
            if src is None:
                mc.warning("%s has no FBX guide (run glb_to_fbx.py)" % g["id"])
                continue
            node = _load(src, _ns("greebles", ("art_" if art else "guide_") + g["id"]), g["id"], reference=bool(art))
            node = mc.ls(mc.parent(node, rgrp), long=True)[0]
            # side by side along X, each piece's own pivot kept (left edge at x)
            mc.xform(node, translation=((x - g["aabb_min"][0]) * k, 0.0, z * k), worldSpace=False)
            for attr, val in (("ftf_id", g["id"]), ("ftf_mesh", g["mesh"]),
                              ("ftf_styles", ", ".join(g.get("styles", []))), ("ftf_layers", ", ".join(g.get("layers", [])))):
                mc.addAttr(node, longName=attr, dataType="string")
                mc.setAttr(node + "." + attr, val, type="string")
            mc.addAttr(node, longName="ftf_placements", attributeType="long")
            mc.setAttr(node + ".ftf_placements", int(g.get("placements_total", 0)))
            mc.addAttr(node, longName="ftf_has_art", attributeType="bool")
            mc.setAttr(node + ".ftf_has_art", bool(art))
            x += g["size"][0] + 2.0
            placed += 1
        z += depth + 6.0
    mc.select(clear=True)
    print("FTF greebles: %d placed in %d rows" % (placed, len(rows)))
    return top


def select_near(level, d, radius=300.0):
    """Selects the assets whose track distance is within radius of d (metres)."""
    nodes = []
    for n in mc.ls("|FTF_%s|*|*" % level, type="transform", long=True) or []:
        if mc.attributeQuery("track_d", node=n, exists=True):
            if abs(mc.getAttr(n + ".track_d") - d) <= radius:
                nodes.append(n)
    mc.select(nodes, replace=True)
    return nodes


# --- editing one asset -------------------------------------------------------

LEVEL_SCENE_VAR = "ftf_level_scene"


def _interactive():
    return not mc.about(batch=True)


def _placement_of(node):
    """The FTF placement a selected node belongs to (it, or the nearest parent
    with ftf_id), and the FTF_* group above it."""
    path = mc.ls(node, long=True)[0]
    place = None
    parts = path.split("|")
    for i in range(len(parts), 1, -1):
        p = "|".join(parts[:i])
        if place is None and mc.attributeQuery("ftf_id", node=p, exists=True):
            place = p
        if mc.attributeQuery(TAG, node=p, exists=True):
            return place, p
    return place, None


def _placements(top):
    """Every placement under an FTF_<level> group as (node, components). The
    components are the instances inside an assembly; empty for other assets."""
    out = []
    for d in mc.listRelatives(top, children=True, type="transform", fullPath=True) or []:
        for n in mc.listRelatives(d, children=True, type="transform", fullPath=True) or []:
            if mc.attributeQuery("ftf_source", node=n, exists=True):
                kids = mc.listRelatives(n, children=True, type="transform", fullPath=True) or []
                out.append((n, [k for k in kids if mc.attributeQuery("ftf_source", node=k, exists=True)]))
    return out


def _by_source(data):
    """{source id: a JSON entry that uses it}, assets and kit components."""
    out = {}
    for a in data["assets"]:
        for x in [a] + (a.get("parts") or []):
            out.setdefault(_source(x), x)
    return out


def _asset_target(place, top):
    """(source id, folder, guide FBX or None) for a placement."""
    json_path = mc.getAttr(top + "." + TAG)
    base = os.path.dirname(json_path)
    sid = mc.getAttr(place + ".ftf_id")
    if not mc.attributeQuery("ftf_source", node=place, exists=True):
        # a greeble: shared/greebles/<id>/
        folder = os.path.join(base, sid)
        guide = os.path.join(folder, sid + "_guide.fbx")
        return sid, folder, guide if os.path.isfile(guide) else None
    sid = mc.getAttr(place + ".ftf_source")
    with open(json_path, "r") as f:
        data = json.load(f)
    a = _by_source(data).get(sid)
    if a is None:
        raise RuntimeError("%s is not in %s" % (sid, json_path))
    return sid, os.path.join(base, a["district"], sid), _guide_fbx(base, a)


def _save_scene(why):
    """Saves the open scene, asking for a name if it has none. False if the
    user cancels."""
    if not mc.file(q=True, sceneName=True):
        if not _interactive():
            raise RuntimeError("the scene has no name: save it first")
        res = mc.fileDialog2(fileMode=0, caption=why, fileFilter="Maya ASCII (*.ma);;Maya Binary (*.mb)")
        if not res:
            return False
        mc.file(rename=res[0])
    ext = os.path.splitext(mc.file(q=True, sceneName=True))[1].lower()
    mc.file(save=True, type="mayaBinary" if ext == ".mb" else "mayaAscii")
    return True


def _ask_save(why):
    """Before leaving a modified scene: save, discard, or stay. False = stay."""
    if not mc.file(q=True, modified=True):
        return True
    if not _interactive():
        return _save_scene(why)
    name = os.path.basename(mc.file(q=True, sceneName=True)) or "this untitled scene"
    ans = mc.confirmDialog(title="FTF", message="Save %s first?" % name,
                           button=["Save", "Don't Save", "Cancel"], defaultButton="Save",
                           cancelButton="Cancel", dismissString="Cancel")
    if ans == "Cancel":
        return False
    return _save_scene(why) if ans == "Save" else True


def _new_asset_file(path, sid, guide):
    mc.file(new=True, force=True)
    _ensure_fbx()
    if guide:
        g = _load(guide, "guide", sid + "_guide", reference=False)
        mc.addAttr(g, longName="ftf_guide", attributeType="bool")
        mc.setAttr(g + ".ftf_guide", True)
        lay = mc.createDisplayLayer(name="ftf_guide_layer", empty=True)
        mc.editDisplayLayerMembers(lay, g, noRecurse=True)
        mc.setAttr(lay + ".displayType", 2)  # visible, not selectable
    else:
        mc.warning("%s has no guide FBX (a light-only asset, or run glb_to_fbx.py)" % sid)
    mc.group(empty=True, world=True, name=sid)
    mc.fileInfo("ftf_asset", sid)
    if not os.path.isdir(os.path.dirname(path)):
        os.makedirs(os.path.dirname(path))
    mc.file(rename=path)
    mc.file(save=True, type="mayaAscii")


def edit_selected(node=None):
    """Opens the selected placement's asset file, at the origin. Makes
    <id>.ma (guide on a reference layer, an empty <id> group for your model)
    if there is none yet. The level scene is saved first, for back()."""
    if node is None:
        sel = mc.ls(selection=True, long=True)
        if not sel:
            mc.warning("FTF Edit: select a placement in an FTF level or the greebles")
            return None
        node = sel[0]
    place, top = _placement_of(node)
    if not place or not top:
        mc.warning("FTF Edit: %s is not part of an FTF build" % node)
        return None
    if dict(_placements(top)).get(place):
        mc.warning("FTF Edit: %s is an assembly of kit components. Select one of its components" % place.split("|")[-1])
        return None
    sid, folder, guide = _asset_target(place, top)
    level_scene = mc.file(q=True, sceneName=True)
    if mc.file(q=True, modified=True) or not level_scene:
        if not _save_scene("Save the level scene, to come back to it"):
            return None
        level_scene = mc.file(q=True, sceneName=True)
    mc.optionVar(stringValue=(LEVEL_SCENE_VAR, level_scene))
    existing = [os.path.join(folder, n % sid) for n in ("%s.ma", "%s.mb")]
    existing = [p for p in existing if os.path.isfile(p)]
    existing = [p.replace("\\", "/") for p in existing]
    if existing:
        mc.file(existing[0], open=True, force=True)
        print("FTF Edit: opened %s" % existing[0])
        return existing[0]
    path = os.path.join(folder, sid + ".ma").replace("\\", "/")
    _new_asset_file(path, sid, guide)
    print("FTF Edit: made %s. Model under the %s group; Back returns to the level." % (path, sid))
    return path


def back():
    """Saves the asset (or asks), reopens the level scene edit_selected() left,
    and swaps in any new art."""
    level_scene = mc.optionVar(q=LEVEL_SCENE_VAR) if mc.optionVar(exists=LEVEL_SCENE_VAR) else ""
    if not level_scene or not os.path.isfile(level_scene):
        mc.warning("FTF Back: no level scene to go back to (use Edit from a level first)")
        return None
    if mc.file(q=True, sceneName=True) == level_scene:
        return refresh()
    if not _ask_save("Save the asset"):
        return None
    mc.file(level_scene, open=True, force=True)
    return refresh()


def _is_art(src):
    """True if a _library source is an art file: those are referenced, guides
    are imported."""
    kids = mc.listRelatives(src, children=True, fullPath=True) if mc.objExists(src) else None
    return bool(kids) and mc.referenceQuery(kids[0], isNodeReferenced=True)


def refresh():
    """In a scene with FTF builds: placements still showing a guide whose
    asset now has art are switched to that art, without a rebuild. (Art that
    was already in use reloads from disk when the scene is opened.)"""
    _ensure_fbx()
    swapped = 0
    for top in mc.ls(assemblies=True, long=True) or []:
        if not mc.attributeQuery(TAG, node=top, exists=True):
            continue
        json_path = mc.getAttr(top + "." + TAG)
        if not os.path.isfile(json_path):
            continue
        with open(json_path, "r") as f:
            data = json.load(f)
        base = os.path.dirname(json_path)
        if data.get("format") == "ftf-greebles":
            stale = []
            for row in mc.listRelatives(top, children=True, fullPath=True) or []:
                for n in mc.listRelatives(row, children=True, fullPath=True) or []:
                    if mc.attributeQuery("ftf_has_art", node=n, exists=True) and not mc.getAttr(n + ".ftf_has_art"):
                        gid = mc.getAttr(n + ".ftf_id")
                        if _find_art(base, {"id": gid, "district": ""}):
                            stale.append(gid)
            if stale:
                build_greebles(json_path)  # seconds; simpler than swapping in place
                swapped += len(stale)
            continue
        level = data["level"]
        by_source = _by_source(data)
        lib = top + "|_library"
        places = {}
        assemblies = []
        for n, parts in _placements(top):
            if mc.getAttr(n + ".ftf_has_art"):
                continue
            if parts:
                assemblies.append((n, parts))
            for x in parts or [n]:
                places.setdefault(mc.getAttr(x + ".ftf_source"), []).append(x)
        for sid, nodes in places.items():
            a = by_source.get(sid)
            art = _find_art(base, a) if a else None
            old = lib + "|src_" + sid
            if not art or not mc.objExists(old) or _is_art(old):
                continue
            g = _load(art, _ns(level, "art_" + sid), "src_new_" + sid, reference=True)
            g = mc.ls(mc.parent(g, lib), long=True)[0]
            new_fn = om.MFnDagNode(_mobject(g))
            new_kids = [new_fn.child(c) for c in range(new_fn.childCount())]
            old_fn = om.MFnDagNode(_mobject(old))
            old_kids = [old_fn.child(c) for c in range(old_fn.childCount())]
            for n in nodes:
                fn = om.MFnDagNode(_mobject(n))
                for k in old_kids:
                    fn.removeChild(k)
                for k in new_kids:
                    fn.addChild(k, om.MFnDagNode.kNextPos, True)
                if mc.attributeQuery("ftf_has_art", node=n, exists=True):  # not on components
                    mc.setAttr(n + ".ftf_has_art", True)
            mc.delete(old)
            mc.rename(g, "src_" + sid)
            gns = _ns(level, "guide_" + sid)
            if mc.namespace(exists=gns):
                try:
                    mc.namespace(removeNamespace=gns, deleteNamespaceContent=True)
                except RuntimeError:
                    pass
            swapped += 1
        for n, parts in assemblies:
            if all(_is_art(lib + "|src_" + mc.getAttr(p + ".ftf_source")) for p in parts):
                mc.setAttr(n + ".ftf_has_art", True)
    mc.select(clear=True)
    print("FTF refresh: %d asset(s) switched to art" % swapped)
    return swapped


SHELF = (
    ("FTF", "build()", "Build an FTF level (or the greebles) from its JSON"),
    ("Edit", "edit_selected()", "FTF: open the selected placement's asset at the origin"),
    ("Back", "back()", "FTF: save the asset and return to the level"),
    ("Same", "select_same()", "FTF: select every placement sharing the selected one's model"),
)


def select_same(node=None):
    """Selects every placement that shares the selected one's model (its
    ftf_source): the instances of it, in every assembly if it is a kit
    component. Placements are unique transforms; only
    the geometry under them is shared."""
    if node is None:
        sel = mc.ls(selection=True, long=True)
        if not sel:
            mc.warning("FTF: select a placement")
            return []
        node = sel[0]
    place, top = _placement_of(node)
    if not place or not mc.attributeQuery("ftf_source", node=place, exists=True):
        mc.warning("FTF: %s is not a level placement" % node)
        return []
    sid = mc.getAttr(place + ".ftf_source")
    same = [x for n, parts in _placements(top) for x in [n] + parts
            if mc.getAttr(x + ".ftf_source") == sid]
    mc.select(same, replace=True)
    if len(same) == 1:
        msg = "FTF Same: %s is unique, the only placement of its model" % sid
    else:
        msg = "FTF Same: %d placements share the model %s" % (len(same), sid)
    _tell(msg)
    return same


def _tell(msg):
    """Prints, and shows it in the viewport too, where it's seen."""
    print(msg)
    if _interactive():
        mc.inViewMessage(assistMessage=msg, position="topCenter", fade=True, fadeStayTime=3000)


def install_shelf_button():
    """Adds FTF, Edit, Back and Same buttons to the current shelf (replacing any
    made before)."""
    import maya.mel as mel
    shelf = mel.eval("$s = $gShelfTopLevel")
    current = mc.tabLayout(shelf, q=True, selectTab=True)
    here = os.path.dirname(os.path.abspath(__file__)).replace("\\", "/")
    for b in mc.shelfLayout(current, q=True, childArray=True) or []:
        if mc.shelfButton(b, exists=True) and "ftf_level_import" in (mc.shelfButton(b, q=True, command=True) or ""):
            mc.deleteUI(b)
    for label, call, note in SHELF:
        cmd = ("import sys\nif %r not in sys.path: sys.path.append(%r)\n"
               "import ftf_level_import as ftf\nimport importlib; importlib.reload(ftf)\nftf.%s" % (here, here, call))
        mc.shelfButton(parent=current, label=label, imageOverlayLabel=label,
                       image="pythonFamily.png", annotation=note,
                       command=cmd, sourceType="python")
