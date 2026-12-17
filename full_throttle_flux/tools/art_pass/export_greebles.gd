extends SceneTree
## Exports the greeble library for work outside the repo (Maya / Blender).
## Greebles are shared by every level (and future ones), so they go to the
## shared folder, not a level's.
##
##   godot --path . -s res://tools/art_pass/export_greebles.gd [-- --out <dir>]
##
## Safe to re-run any time; it only reads the project. Writes under
## <out>/shared/greebles/ (default out: ArtLevels.DEFAULT_OUT):
##   <name>/<name>_guide.glb   the greeble at its pivot, true size
##   greebles.json             every greeble: size, the rules that use it, how
##                             many times each level places it
##
## Nothing is listed by hand: the greebles, the dressing styles (each level's
## and the Track Builder presets) and every level's track dressing are found by
## searching the project, so new greebles, styles and levels are picked up.
## Not headless: dressing MultiMeshes need a real renderer.

const GREEBLES := "res://scenes/tracks/utopia/greebles"
const STYLE_DIRS := ["res://scenes/tracks", "res://resources/greeble_presets"]
const DRESSING_SUFFIX := "_track_dressing.tscn"

var _mat_cache := {}

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out := ArtLevels.DEFAULT_OUT
	var i := args.find("--out")
	if i >= 0 and i + 1 < args.size():
		out = args[i + 1]
	var base := out.path_join("shared").path_join("greebles")
	ArtLevels.ensure_dir(base)

	var lib := {}  # mesh path -> entry
	for f in DirAccess.get_files_at(GREEBLES):
		if f.begins_with("gb_") and f.ends_with(".tres"):
			var path := GREEBLES.path_join(f)
			var mesh := load(path) as Mesh
			if mesh:
				lib[path] = _entry(f.get_basename(), path, mesh)

	var styles := _find(STYLE_DIRS, func(f): return f.get_file().begins_with("style_") and f.ends_with(".tres"))
	for sp in styles:
		var style := load(sp) as UtopiaGreebleStyle
		if style == null:
			continue
		var sname := "%s (%s)" % [style.style_name, _owner(sp)]
		if style.threshold_mesh:
			_use(lib, style.threshold_mesh, {"style": sname, "layer": "overhead", "role": "threshold"})
		for r in style.rules:
			if r == null or r.mesh == null:
				continue
			var use := {"style": sname, "layer": r.layer, "side": r.side, "enabled": r.enabled,
				"mesh_length": r.mesh_length, "scale": [r.scale_min, r.scale_max],
				"upright": r.upright, "cast_shadows": r.cast_shadows}
			if r.mesh_right:
				use["right_variant"] = r.mesh_right.resource_path.get_file().get_basename()
			_use(lib, r.mesh, use)
			if r.mesh_right:
				var ru := use.duplicate()
				ru.erase("right_variant")
				ru["role"] = "right-hand variant of " + r.mesh.resource_path.get_file().get_basename()
				_use(lib, r.mesh_right, ru)

	var levels := {}
	for dp in _find(["res://scenes/tracks"], func(f): return f.ends_with(DRESSING_SUFFIX)):
		var level: String = dp.get_base_dir().get_file()
		var n: Node = load(dp as String).instantiate()
		root.add_child(n)
		await process_frame
		var counts := {}
		for mmi in n.find_children("*", "MultiMeshInstance3D", true, false):
			var mm := (mmi as MultiMeshInstance3D).multimesh
			if mm and mm.mesh:
				counts[mm.mesh.resource_path] = counts.get(mm.mesh.resource_path, 0) + mm.instance_count
		for mp in counts:
			if lib.has(mp):
				lib[mp].placements[level] = counts[mp]
		levels[level] = dp
		n.queue_free()

	var written := 0
	for e in lib.values():
		var rel := "%s/%s_guide.glb" % [e.id, e.id]
		if _export_guide(load(e.mesh) as Mesh, e.id, base.path_join(rel)):
			e["guide"] = rel
			written += 1
		e["styles"] = _unique(e.uses.map(func(u): return u.style))
		e["layers"] = _unique(e.uses.map(func(u): return u.layer))
		var total := 0
		for v in e.placements.values():
			total += v
		e["placements_total"] = total

	var ids := lib.keys()
	ids.sort()
	var manifest := {
		"format": "ftf-greebles",
		"version": 1,
		"generated": Time.get_datetime_string_from_system(false, true),
		"units": "meters",
		"up_axis": "+Y",
		"convention": "origin = attachment point on its rail; +Y = rail up (road normal); -Z = direction of travel; +X = toward the track centre (side pieces). Right-hand placements are turned 180 deg about Y, so directional pieces need a right-hand variant pointing +Z.",
		"mesh_length": "when a use has mesh_length > 0, the greeble is authored that long along Z and stretched along Z to fill its slot (pipes, railings)",
		"swap": "overwrite the greeble's .tres (mesh) with your model, same pivot and axes: every level picks it up without a rebuild",
		"levels": levels,
		"greebles": ids.map(func(k): return lib[k]),
	}
	var f := FileAccess.open(base.path_join("greebles.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(manifest, "\t", false))
	f.close()
	var unused := ids.filter(func(k): return lib[k].uses.is_empty())
	print("exported %d greebles (%d guides), %d styles, %d levels -> %s" % [lib.size(), written, styles.size(), levels.size(), base])
	if not unused.is_empty():
		print("not used by any style: ", ", ".join(unused.map(func(k): return lib[k].id)))
	print("EXPORT OK")
	quit()

func _entry(id: String, path: String, mesh: Mesh) -> Dictionary:
	var a := mesh.get_aabb()
	var mats := []
	for s in mesh.get_surface_count():
		var m := mesh.surface_get_material(s)
		mats.append(m.resource_path.get_file().get_basename() if m and m.resource_path != "" else "")
	return {"id": id, "mesh": path,
		"aabb_min": [a.position.x, a.position.y, a.position.z],
		"size": [a.size.x, a.size.y, a.size.z],
		"materials": mats, "uses": [], "placements": {}}

func _use(lib: Dictionary, mesh: Mesh, use: Dictionary) -> void:
	var p := mesh.resource_path
	if not lib.has(p):
		if p == "" or p.contains("::"):
			return  # a mesh built into a style, not part of the library
		lib[p] = _entry(p.get_file().get_basename(), p, mesh)
	lib[p].uses.append(use)

## Who a style belongs to: the level folder, or "preset" for the Track Builder library.
func _owner(path: String) -> String:
	if path.begins_with("res://resources/greeble_presets"):
		return "preset"
	return path.trim_prefix("res://scenes/tracks/").get_slice("/", 0)

func _unique(a: Array) -> Array:
	var out := []
	for v in a:
		if not out.has(v):
			out.append(v)
	return out

func _find(dirs: Array, want: Callable) -> Array:
	var out := []
	for d in dirs:
		_walk(d, want, out)
	out.sort()
	return out

func _walk(dir: String, want: Callable, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		var p := dir.path_join(f)
		if want.call(p):
			out.append(p)
	for sub in DirAccess.get_directories_at(dir):
		_walk(dir.path_join(sub), want, out)

func _plain_mat(src: Material) -> StandardMaterial3D:
	if _mat_cache.has(src):
		return _mat_cache[src]
	var m := StandardMaterial3D.new()
	m.resource_name = src.resource_path.get_file().get_basename() if src and src.resource_path != "" else "greybox"
	if src is BaseMaterial3D:
		m.albedo_color = (src as BaseMaterial3D).albedo_color
		if (src as BaseMaterial3D).emission_enabled:
			m.emission_enabled = true
			m.emission = (src as BaseMaterial3D).emission
	else:
		m.albedo_color = Color(0.55, 0.55, 0.58)
	_mat_cache[src] = m
	return m

## The greeble with one plain material per surface, named after the original,
## so the guide shows which parts are glow, accent or dark.
func _export_guide(mesh: Mesh, id: String, path: String) -> bool:
	var copy := mesh.duplicate() as Mesh
	for s in copy.get_surface_count():
		copy.surface_set_material(s, _plain_mat(mesh.surface_get_material(s)))
	var tmp := Node3D.new()
	tmp.name = id
	var mi := MeshInstance3D.new()
	mi.name = id
	mi.mesh = copy
	tmp.add_child(mi)
	ArtLevels.ensure_dir(path.get_base_dir())
	root.add_child(tmp)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_scene(tmp, state)
	if err == OK:
		err = doc.write_to_filesystem(state, path)
	tmp.queue_free()
	if err != OK:
		push_error("glTF %s: %s" % [path, error_string(err)])
	return err == OK
