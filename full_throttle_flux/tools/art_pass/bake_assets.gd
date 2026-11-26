extends SceneTree
## One-time conversion of gray box districts into per-asset scenes plus a level
## layout scene. After this the layout is the source of truth for placement.
##
##   godot --path . -s res://tools/art_pass/bake_assets.gd -- <level> <district> [...] [--force]
##
## Not headless: instance shader parameters (the night screens) are kept by the
## real renderer only.
##
## Writes, per asset:   <level dir>/assets/<district>/<id>/<id>.tscn
##   root Node3D <id> at the asset pivot, child "Greybox" holding the original
##   meshes. Pivot = centre of the footprint at the lowest point; +Y up; the
##   front (-Z) faces the road, snapped to the asset's main box axes. For an
##   asset over the road (a sky-bridge) +X runs along the direction of travel.
## and adds a <District> group of instances to <level dir>/<level>_layout.tscn.
##
## An existing asset scene is never overwritten (your art lives there) unless
## --force is given; its layout transform is still refreshed.

const FACE_MIN := 8.0  # m: closer to the centreline than this (horizontally) = over the road

var kit: UtopiaKit

func _initialize() -> void:
	var raw := OS.get_cmdline_user_args()
	var force := raw.has("--force")
	var args: Array = Array(raw).filter(func(a): return not a.begins_with("--"))
	if args.size() < 2:
		push_error("usage: -- <level> <district> [...] [--force]")
		quit(1)
		return
	var level: String = args[0]
	var cfg := ArtLevels.get_level(level)
	if cfg.is_empty():
		quit(1)
		return
	var track := ArtLevels.load_track(self, cfg)
	await process_frame
	kit = UtopiaKit.new(track)

	var layout := _load_layout(cfg)
	for district in args.slice(1):
		if not cfg.districts.has(district):
			push_error("level %s has no district '%s'" % [level, district])
			continue
		var src_path: String = cfg.district_scene % district
		if not ResourceLoader.exists(src_path):
			push_error("%s not found (already baked?)" % src_path)
			continue
		var dcfg: Dictionary = cfg.districts[district]
		var src: Node3D = load(src_path).instantiate()
		var groups := _group(src, dcfg.group)
		var gnode := _district_node(layout, district)
		var written := 0
		for g in groups:
			var id := "%s_%s_%s" % [cfg.prefix, district, g.key]
			var frame := _frame(g.meshes)
			var scene_path := "%s/assets/%s/%s/%s.tscn" % [cfg.dir, district, id, id]
			if force or not ResourceLoader.exists(scene_path):
				_write_asset(scene_path, id, district, dcfg.tier, g, frame)
				written += 1
			var inst: Node3D = (load(scene_path) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
			inst.name = id
			inst.transform = frame.xf
			gnode.add_child(inst)
			inst.owner = layout
		print("district %s: %d assets (%d scenes written)" % [district, groups.size(), written])
		src.free()

	var ps := PackedScene.new()
	ps.pack(layout)
	var err := ResourceSaver.save(ps, cfg.layout)
	print("layout %s: %s" % [cfg.layout, error_string(err)])
	layout.free()
	track.queue_free()
	print("BAKE OK")
	quit()

# ---------------------------------------------------------------------------

func _load_layout(cfg: Dictionary) -> Node3D:
	if ResourceLoader.exists(cfg.layout):
		return (load(cfg.layout) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	var n := Node3D.new()
	n.name = cfg.layout_root
	return n

func _district_node(layout: Node3D, district: String) -> Node3D:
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

## Returns [{key, meshes: [{node, xf, path}]}] in scene order.
func _group(src: Node3D, rule: String) -> Array:
	var out: Array = []
	var by_key := {}
	for c in src.get_children():
		if rule == "child" or c is MeshInstance3D:
			var g := {"key": String(c.name), "meshes": []}
			_collect(c, src, g.meshes)
			out.append(g)
			continue
		var side := String(c.name).substr(0, 1)  # Left -> L, Right -> R, Oversail -> O
		for m in c.get_children():
			var stem := String(m.name).split("_")[0].replace("Trim", "")
			var key := "%s_%s" % [side, stem]
			if not by_key.has(key):
				by_key[key] = {"key": key, "meshes": []}
				out.append(by_key[key])
			_collect(m, src, by_key[key].meshes)
	return out.filter(func(g): return not g.meshes.is_empty())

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

func _write_asset(path: String, id: String, district: String, tier: String, g: Dictionary, frame: Dictionary) -> void:
	ArtLevels.ensure_dir(path.get_base_dir())
	var root := Node3D.new()
	root.name = id
	root.set_meta("ftf_asset_id", id)
	root.set_meta("ftf_district", district)
	root.set_meta("ftf_tier", tier)
	root.set_meta("ftf_greybox_size", frame.size)
	root.set_meta("ftf_source_nodes", PackedStringArray(g.meshes.map(func(m): return m.path)))
	var gb := Node3D.new()
	gb.name = "Greybox"
	root.add_child(gb)
	gb.owner = root
	var inv: Transform3D = frame.xf.affine_inverse()
	for m in g.meshes:
		var dup := (m.node as MeshInstance3D).duplicate() as MeshInstance3D
		for ch in dup.get_children():
			ch.free()
		dup.transform = _clean(inv * m.xf)
		gb.add_child(dup, true)
		dup.owner = root
	var ps := PackedScene.new()
	ps.pack(root)
	var err := ResourceSaver.save(ps, path)
	if err != OK:
		push_error("save %s: %s" % [path, error_string(err)])
	root.free()

## Rounds away float noise so the scenes (and guides) read cleanly in Maya.
func _clean(xf: Transform3D) -> Transform3D:
	var b := xf.basis
	for i in 3:
		b[i] = b[i].snappedf(0.0001)
	return Transform3D(b, xf.origin.snappedf(0.001))
