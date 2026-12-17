extends SceneTree
## One-time conversion of gray box districts into per-asset scenes plus a level
## layout scene. After this the layout is the source of truth for placement.
##
##   godot --path . -s res://tools/art_pass/bake_assets.gd -- <level> <district> [...] [--force]
##
## Not headless: instance shader parameters (the night screens) and MultiMesh
## buffers are kept by the real renderer only.
##
## Writes, per asset:   <level dir>/assets/<district>/<id>/<id>.tscn
##   root Node3D <id> at the asset pivot, child "Greybox" holding the original
##   meshes (and "Lights" for lights that belong to it). Pivot = centre of the
##   footprint at the lowest point; +Y up; the front (-Z) faces the road,
##   snapped to the asset's main box axes. For an asset over the road (a
##   sky-bridge, a tunnel) +X runs along the direction of travel.
## and adds a <District> group to <level dir>/<level>_layout.tscn.
##
## District rules (art_levels.gd):
##   child      -- each direct child of the district root is one asset, with its
##                 hierarchy kept (tunnels, corner signs, landmarks). "split"
##                 names children whose own children are the assets instead
##                 ("Flanks": each child; "Fabric/*": each grandchild; "by":
##                 "stem" groups them by name stem, like the prefix rule)
##   prefix     -- side containers whose children share a name stem
##                 (frontage: Left/B000 + Left/B000_Tower; ground: Pylon00 + Cap00)
##   lights     -- lights go into the asset they belong to (attach), or become
##                 placements of one shared scene (shared). Bake it in the same
##                 run as the districts it attaches to.
##   prototypes -- a MultiMesh city becomes a few prototype scenes plus one
##                 PrototypeScatter that stretches them over the old blocks.
##                 Plain mesh children (ground, river) become assets too.
##
## An existing asset scene is never overwritten (your art lives there) unless
## --force is given; its layout transform is still refreshed.

const FACE_MIN := 8.0  # m: closer to the centreline than this (horizontally) = over the road

var kit: UtopiaKit
var force := false
var cfg: Dictionary
var layout: Node3D

func _initialize() -> void:
	var raw := OS.get_cmdline_user_args()
	force = raw.has("--force")
	var args: Array = Array(raw).filter(func(a): return not a.begins_with("--"))
	if args.size() < 2:
		push_error("usage: -- <level> <district> [...] [--force]")
		quit(1)
		return
	var level: String = args[0]
	cfg = ArtLevels.get_level(level)
	if cfg.is_empty():
		quit(1)
		return
	var track := ArtLevels.load_track(self, cfg)
	await process_frame
	kit = UtopiaKit.new(track)
	layout = _load_layout()

	# load every requested district first: lights attach across districts
	var srcs := {}
	for district in args.slice(1):
		if not cfg.districts.has(district):
			push_error("level %s has no district '%s'" % [level, district])
			continue
		var src_path: String = cfg.district_scene % district
		if not ResourceLoader.exists(src_path):
			push_error("%s not found (already baked?)" % src_path)
			continue
		var src: Node3D = load(src_path).instantiate()
		root.add_child(src)  # MultiMesh buffers need the tree
		srcs[district] = src
	await process_frame

	var groups := {}
	for district in srcs:
		var dcfg: Dictionary = cfg.districts[district]
		if dcfg.group in ["child", "prefix"]:
			groups[district] = _group(srcs[district], dcfg)

	for district in srcs:
		var dcfg: Dictionary = cfg.districts[district]
		var gnode := _district_node(district)
		match dcfg.group:
			"child", "prefix":
				if srcs.has("lights"):
					_attach_lights(srcs.lights, cfg.districts.lights, district, groups[district])
				_place_groups(district, dcfg, groups[district], gnode)
			"lights":
				_place_shared_lights(srcs[district], dcfg, gnode, groups)
			"prototypes":
				_bake_prototypes(srcs[district], district, dcfg, gnode)

	var ps := PackedScene.new()
	ps.pack(layout)
	var err := ResourceSaver.save(ps, cfg.layout)
	print("layout %s: %s" % [cfg.layout, error_string(err)])
	for s in srcs.values():
		s.queue_free()
	layout.free()
	track.queue_free()
	print("BAKE OK")
	quit()

# ---------------------------------------------------------------------------
# layout

func _load_layout() -> Node3D:
	if ResourceLoader.exists(cfg.layout):
		return (load(cfg.layout) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	var n := Node3D.new()
	n.name = cfg.layout_root
	return n

func _district_node(district: String) -> Node3D:
	var nm := district.to_pascal_case()
	var old := layout.get_node_or_null(nm)
	if old:
		layout.remove_child(old)
		old.free()
	var g := Node3D.new()
	g.name = nm
	layout.add_child(g)
	g.owner = layout
	return g

func _scene_path(district: String, id: String) -> String:
	return "%s/assets/%s/%s/%s.tscn" % [cfg.dir, district, id, id]

func _place(gnode: Node3D, scene_path: String, name: String, xf: Transform3D) -> void:
	var inst: Node3D = (load(scene_path) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	inst.name = name
	inst.transform = xf
	gnode.add_child(inst)
	inst.owner = layout

func _place_groups(district: String, dcfg: Dictionary, groups: Array, gnode: Node3D) -> void:
	var written := 0
	var lights := 0
	for g in groups:
		var id := "%s_%s_%s" % [cfg.prefix, district, g.key]
		var frame := _frame(g.meshes)
		var path := _scene_path(district, id)
		var tier := _tier(dcfg, g)
		if force or not ResourceLoader.exists(path):
			_write_asset(path, id, district, tier, g, frame)
			written += 1
		lights += g.lights.size()
		_place(gnode, path, id, frame.xf)
	print("district %s: %d assets, %d lights attached (%d scenes written)" % [district, groups.size(), lights, written])

func _tier(dcfg: Dictionary, g: Dictionary) -> String:
	if dcfg.get("hero", []).has(g.key):
		return "hero"
	var tiers: Dictionary = dcfg.get("tiers", {})
	if tiers.has(g.key):
		return tiers[g.key]
	return dcfg.get("split_tier", "family") if g.get("split", false) else dcfg.get("tier", "family")

# ---------------------------------------------------------------------------
# grouping

## Returns [{key, src, top, meshes: [{node, xf, path}], lights: [{node, xf, path}]}].
## `top` is the node whose hierarchy is kept (child rule), or null (flattened).
func _group(src: Node3D, dcfg: Dictionary) -> Array:
	var out: Array = []
	var by_key := {}
	var rename: Dictionary = dcfg.get("rename", {})
	var side_letters: bool = dcfg.get("side", true)
	var split: Dictionary = dcfg.get("split", {})
	for c in src.get_children():
		var cname := String(c.name)
		if dcfg.group == "child" and split.has(cname):
			_split(c, src, cname, split[cname], dcfg, out)
			continue
		if dcfg.group == "child" and split.has(cname + "/*"):
			for sub in c.get_children():
				_split(sub, src, cname, split[cname + "/*"], dcfg, out)
			continue
		if dcfg.group == "child" or c is MeshInstance3D:
			out.append(_whole(c, src, cname, false))
			continue
		var side := String(c.name).substr(0, 1)  # Left -> L, Right -> R, Oversail -> O
		for m in c.get_children():
			var stem := String(m.name).split("_")[0].replace("Trim", "")
			for k in rename:
				stem = stem.replace(k, rename[k])
			var key := "%s_%s" % [side, stem] if side_letters else stem
			if not by_key.has(key):
				by_key[key] = {"key": key, "src": src, "top": null, "meshes": [], "lights": []}
				out.append(by_key[key])
			_collect(m, src, by_key[key].meshes)
	out = out.filter(func(g): return not g.meshes.is_empty())
	var seen := {}
	for g in out:
		if seen.has(g.key):
			push_error("two assets would be named %s: rename one in art_levels.gd" % g.key)
		seen[g.key] = true
	return out

## One asset from a node and everything under it. A group node keeps its
## hierarchy; a mesh (with whatever hangs off it) is flattened.
func _whole(n: Node, src: Node3D, key: String, is_split: bool) -> Dictionary:
	var g := {"key": key, "src": src, "top": null if n is MeshInstance3D else n, "meshes": [], "lights": [], "split": is_split}
	_collect(n, src, g.meshes)
	return g

## The children of `cont` become assets: each on its own, or grouped by name
## stem (Pylon00 + Cap00 -> Pylon00 with rename {"Cap": "Pylon"}). Keys are
## <Container>_<name>, or just <name> when the spec or district says "bare".
func _split(cont: Node, src: Node3D, cname: String, spec: Dictionary, dcfg: Dictionary, out: Array) -> void:
	var by: String = spec.get("by", "each")
	var bare: bool = spec.get("bare", dcfg.get("bare", false))
	var rename: Dictionary = dcfg.get("rename", {})
	var by_key := {}
	for m in cont.get_children():
		var leaf := String(m.name)
		if by == "stem":
			leaf = leaf.split("_")[0]
			for k in rename:
				leaf = leaf.replace(k, rename[k])
		var key := leaf if bare else "%s_%s" % [cname, leaf]
		if by == "each":
			out.append(_whole(m, src, key, true))
			continue
		if not by_key.has(key):
			by_key[key] = {"key": key, "src": src, "top": null, "meshes": [], "lights": [], "split": true}
			out.append(by_key[key])
		_collect(m, src, by_key[key].meshes)

func _collect(n: Node, src: Node3D, acc: Array) -> void:
	if n is MeshInstance3D:
		acc.append({"node": n, "xf": _rel_xf(n, src), "path": String(src.get_path_to(n))})
	for c in n.get_children():
		_collect(c, src, acc)

func _rel_xf(n: Node3D, top: Node3D) -> Transform3D:
	var xf := n.transform
	var p := n.get_parent()
	while p and p != top:
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf

# ---------------------------------------------------------------------------
# lights

## Moves lights from the lights district into the assets of `district`.
func _attach_lights(lsrc: Node3D, lcfg: Dictionary, district: String, groups: Array) -> void:
	var attach: Dictionary = lcfg.get("attach", {})
	for cname in attach:
		var rule: Dictionary = attach[cname]
		if rule.to != district:
			continue
		var cont := lsrc.get_node_or_null(cname)
		if cont == null:
			continue
		var anchors := []
		if rule.by == "nearest":
			for g in groups:
				anchors.append(_anchor(g))
		for l in cont.get_children():
			if not l is Light3D:
				continue
			var xf := _rel_xf(l, lsrc)
			var target: Dictionary = {}
			if rule.by == "prefix":
				var key := String(l.name).split("_")[0]
				for g in groups:
					if g.key == key:
						target = g
			else:
				var best := INF
				for i in groups.size():
					var dd: float = (anchors[i] as Vector3).distance_to(xf.origin)
					if dd < best:
						best = dd
						target = groups[i]
			if target.is_empty():
				push_warning("light %s/%s has no %s asset" % [cname, l.name, district])
				continue
			target.lights.append({"node": l, "xf": xf, "path": String(lsrc.get_path_to(l))})

## Where a group's own light would sit: its screen if it has one, else its centre.
func _anchor(g: Dictionary) -> Vector3:
	var box := AABB()
	var first := true
	for m in g.meshes:
		if String(m.node.name) == "Screen":
			return _aabb_world(m, Transform3D.IDENTITY).get_center()
	for m in g.meshes:
		var a := _aabb_world(m, Transform3D.IDENTITY)
		box = a if first else box.merge(a)
		first = false
	return box.get_center()

## Each light in a "shared" container becomes a placement of one light scene.
func _place_shared_lights(lsrc: Node3D, lcfg: Dictionary, gnode: Node3D, groups: Dictionary) -> void:
	for t in lcfg.get("attach", {}).values():
		if not groups.has(t.to):
			push_error("lights attach to '%s': bake it in the same run" % t.to)
	var shared: Dictionary = lcfg.get("shared", {})
	for cname in shared:
		var cont := lsrc.get_node_or_null(cname)
		if cont == null:
			continue
		var id := "%s_lights_%s" % [cfg.prefix, shared[cname]]
		var path := _scene_path("lights", id)
		var n := 0
		for l in cont.get_children():
			if not l is Light3D:
				continue
			var xf := _rel_xf(l, lsrc)
			if n == 0 and (force or not ResourceLoader.exists(path)):
				_write_light_scene(path, id, l as Light3D, cont.get_child_count())
			var d := ArtLevels.track_coords(kit, xf.origin).x
			var to_road := kit.center(d) - xf.origin
			to_road.y = 0.0
			var front := to_road.normalized() if to_road.length() > 0.5 else kit.right_flat(d)
			var b := Basis.looking_at(front, Vector3.UP)  # -Z towards the road
			_place(gnode, path, "%s_%s" % [id, l.name], Transform3D(b, xf.origin))
			n += 1
		print("shared %s: %d placements of %s" % [cname, n, id])

func _write_light_scene(path: String, id: String, light: Light3D, count: int) -> void:
	ArtLevels.ensure_dir(path.get_base_dir())
	var r := Node3D.new()
	r.name = id
	r.set_meta("ftf_asset_id", id)
	r.set_meta("ftf_district", "lights")
	r.set_meta("ftf_tier", "family")
	r.set_meta("ftf_note", "shared by %d placements; -Z faces the road" % count)
	var lg := Node3D.new()
	lg.name = "Lights"
	r.add_child(lg)
	lg.owner = r
	var dup := light.duplicate() as Light3D
	dup.name = "Light"
	dup.transform = Transform3D.IDENTITY
	lg.add_child(dup)
	dup.owner = r
	_save(r, path)

# ---------------------------------------------------------------------------
# frames

func _aabb_world(m: Dictionary, to_local: Transform3D) -> AABB:
	var box: AABB = (m.node as MeshInstance3D).mesh.get_aabb()
	var xf: Transform3D = to_local * m.xf
	var r := AABB(xf * box.position, Vector3.ZERO)
	for i in 8:
		r = r.expand(xf * box.get_endpoint(i))
	return r

## Pivot transform for a group of meshes: {xf, size, mode}.
func _frame(meshes: Array) -> Dictionary:
	var world := AABB()
	var main: Dictionary = meshes[0]
	var best_vol := -1.0
	for i in meshes.size():
		var a := _aabb_world(meshes[i], Transform3D.IDENTITY)
		world = a if i == 0 else world.merge(a)
		if a.get_volume() > best_vol:
			best_vol = a.get_volume()
			main = meshes[i]
	var c := world.get_center()
	var tc := ArtLevels.track_coords(kit, c)
	var d := tc.x
	var to_road := kit.center(d) - c
	to_road.y = 0.0
	var mode := "face" if to_road.length() > FACE_MIN else "along"
	var want := to_road.normalized() if mode == "face" else kit.fwd_flat(d)

	# main box axis, flattened
	var mb: Basis = main.xf.basis
	var ax := Vector3(mb.x.x, 0.0, mb.x.z)
	if ax.length() < 0.01:
		ax = Vector3(mb.z.x, 0.0, mb.z.z)
	if ax.length() < 0.01:
		ax = Vector3.RIGHT
	ax = ax.normalized()
	var phi0 := atan2(-ax.z, ax.x)
	var basis := Basis.IDENTITY
	var best := -INF
	for k in 4:
		var b := Basis(Vector3.UP, phi0 + k * PI * 0.5)
		var s := (-b.z).dot(want) if mode == "face" else b.x.dot(want)
		if s > best:
			best = s
			basis = b

	var local := AABB()
	var inv := Transform3D(basis, Vector3.ZERO).affine_inverse()
	for i in meshes.size():
		var a := _aabb_world(meshes[i], inv)
		local = a if i == 0 else local.merge(a)
	var lc := local.get_center()
	var pivot := basis * Vector3(lc.x, local.position.y, lc.z)
	return {"xf": Transform3D(basis, pivot), "size": local.size, "mode": mode}

# ---------------------------------------------------------------------------
# writing

func _write_asset(path: String, id: String, district: String, tier: String, g: Dictionary, frame: Dictionary) -> void:
	ArtLevels.ensure_dir(path.get_base_dir())
	var r := Node3D.new()
	r.name = id
	r.set_meta("ftf_asset_id", id)
	r.set_meta("ftf_district", district)
	r.set_meta("ftf_tier", tier)
	r.set_meta("ftf_greybox_size", frame.size)
	r.set_meta("ftf_source_nodes", PackedStringArray(g.meshes.map(func(m): return m.path) + g.lights.map(func(m): return "lights/" + m.path)))
	var gb := Node3D.new()
	gb.name = "Greybox"
	r.add_child(gb)
	gb.owner = r
	var inv: Transform3D = frame.xf.affine_inverse()
	if g.top:
		# keep the group's own hierarchy (Bore/Ribs/..., Frame, Gantry...)
		for ch in g.top.get_children():
			var dup := ch.duplicate() as Node3D
			dup.transform = _clean(inv * _rel_xf(ch, g.src))
			gb.add_child(dup, true)
			_own(dup, r)
	else:
		for m in g.meshes:
			var dup := (m.node as MeshInstance3D).duplicate() as MeshInstance3D
			for ch in dup.get_children():
				ch.free()
			dup.transform = _clean(inv * m.xf)
			gb.add_child(dup, true)
			dup.owner = r
	if not g.lights.is_empty():
		var lg := Node3D.new()
		lg.name = "Lights"
		r.add_child(lg)
		lg.owner = r
		for l in g.lights:
			var dup := (l.node as Light3D).duplicate() as Light3D
			dup.transform = _clean(inv * l.xf)
			lg.add_child(dup, true)
			dup.owner = r
	_save(r, path)

func _own(n: Node, owner_node: Node) -> void:
	n.owner = owner_node
	for c in n.get_children():
		_own(c, owner_node)

func _save(r: Node, path: String) -> void:
	var ps := PackedScene.new()
	ps.pack(r)
	var err := ResourceSaver.save(ps, path)
	if err != OK:
		push_error("save %s: %s" % [path, error_string(err)])
	r.free()

## Removes float noise (values a hair off 0, 1 or a round mm) without moving
## anything: tunnel walls are world-space meshes, so a coarse rounding of the
## rotation would shift their far ends.
func _clean(xf: Transform3D) -> Transform3D:
	var b := xf.basis
	for i in 3:
		var v: Vector3 = b[i]
		for k in 3:
			var s := snappedf(v[k], 0.0001)
			if absf(s - v[k]) < 2e-6:
				v[k] = s
		b[i] = v
	return Transform3D(b, xf.origin.snappedf(0.001))

# ---------------------------------------------------------------------------
# prototypes

## Turns a MultiMesh block city into prototype scenes plus a PrototypeScatter.
func _bake_prototypes(src: Node3D, district: String, dcfg: Dictionary, gnode: Node3D) -> void:
	var classes: Array = dcfg.classes
	var members := []  # per class: [{long, short, h, dir, bottom}]
	var mats := []
	var mesh: Mesh = null
	for c in classes:
		members.append([])
		mats.append(null)
	var total := 0
	var plain := []
	for t in src.get_children():
		var mmi := t as MultiMeshInstance3D
		if mmi == null:
			plain.append(_whole(t, src, String(t.name), false))
			continue
		var mat := mmi.material_override
		var mname := mat.resource_path.get_file().get_basename() if mat else ""
		var txf := _rel_xf(mmi, src)
		mesh = mmi.multimesh.mesh
		for i in mmi.multimesh.instance_count:
			var x := txf * mmi.multimesh.get_instance_transform(i)
			var sx := x.basis.x.length()
			var sy := x.basis.y.length()
			var sz := x.basis.z.length()
			var along := x.basis.x if sx >= sz else x.basis.z
			along.y = 0.0
			var row := {"long": maxf(sx, sz), "short": minf(sx, sz), "h": sy,
				"dir": along.normalized(), "bottom": x.origin - Vector3.UP * sy * 0.5}
			for ci in classes.size():
				var cl: Dictionary = classes[ci]
				if cl.mat == mname and row.long <= cl.get("long_max", INF) and row.short <= cl.get("short_max", INF) \
						and row.h <= cl.get("h_max", INF):
					members[ci].append(row)
					mats[ci] = mat
					break
			total += 1
	plain = plain.filter(func(g): return not g.meshes.is_empty())
	if not plain.is_empty():
		_place_groups(district, dcfg, plain, gnode)

	var scenes: Array[PackedScene] = []
	var protos := PackedInt32Array()
	var xforms: Array[Transform3D] = []
	for ci in classes.size():
		var rows: Array = members[ci]
		if rows.is_empty():
			push_warning("prototype %s has no blocks" % classes[ci].name)
			continue
		var size := Vector3(_median(rows, "long"), _median(rows, "h"), _median(rows, "short"))
		var id := "%s_%s_%s" % [cfg.prefix, district, classes[ci].name]
		var path := _scene_path(district, id)
		var stretch := Vector3.ONE * INF
		var stretch_max := Vector3.ZERO
		for r in rows:
			var k := Vector3(r.long / size.x, r.h / size.y, r.short / size.z)
			stretch = Vector3(minf(stretch.x, k.x), minf(stretch.y, k.y), minf(stretch.z, k.z))
			stretch_max = Vector3(maxf(stretch_max.x, k.x), maxf(stretch_max.y, k.y), maxf(stretch_max.z, k.z))
		if force or not ResourceLoader.exists(path):
			_write_prototype(path, id, district, mesh, mats[ci], size, rows.size(), stretch, stretch_max)
		var pi := scenes.size()
		scenes.append(load(path))
		for r in rows:
			var bx: Vector3 = r.dir
			var b := Basis(bx * (r.long / size.x), Vector3.UP * (r.h / size.y), bx.cross(Vector3.UP) * (r.short / size.z))
			protos.append(pi)
			xforms.append(Transform3D(b, r.bottom))
		print("prototype %s: %d blocks, size %s, stretch x%.2f-%.2f h%.2f-%.2f" % [id, rows.size(), size.round(), stretch.x, stretch_max.x, stretch.y, stretch_max.y])

	var sc := PrototypeScatter.new()
	sc.name = dcfg.get("scatter_name", "Scatter")
	sc.prototypes = scenes
	sc.instance_proto = protos
	sc.instance_xforms = xforms
	sc.cast_shadows = false
	sc.chunk_size = dcfg.get("chunk_size", 600.0)
	gnode.add_child(sc)
	sc.owner = layout
	print("district %s: %d of %d blocks on %d prototypes" % [district, xforms.size(), total, scenes.size()])

func _median(rows: Array, key: String) -> float:
	var v := rows.map(func(r): return r[key])
	v.sort()
	return snappedf(v[v.size() / 2], 0.5)

func _write_prototype(path: String, id: String, district: String, mesh: Mesh, mat: Material,
		size: Vector3, count: int, smin: Vector3, smax: Vector3) -> void:
	ArtLevels.ensure_dir(path.get_base_dir())
	var r := Node3D.new()
	r.name = id
	r.set_meta("ftf_asset_id", id)
	r.set_meta("ftf_district", district)
	r.set_meta("ftf_tier", "prototype")
	r.set_meta("ftf_greybox_size", size)
	r.set_meta("ftf_instances", count)
	r.set_meta("ftf_stretch_min", smin)
	r.set_meta("ftf_stretch_max", smax)
	r.set_meta("ftf_note", "+X = long side, -Z/+Z = short sides, no front. Stretched per block to its footprint and height.")
	var gb := Node3D.new()
	gb.name = "Greybox"
	r.add_child(gb)
	gb.owner = r
	var box := MeshInstance3D.new()
	box.name = "Block"
	box.mesh = mesh
	box.material_override = mat
	box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	box.transform = Transform3D(Basis.from_scale(size), Vector3(0, size.y * 0.5, 0))
	gb.add_child(box)
	box.owner = r
	_save(r, path)
