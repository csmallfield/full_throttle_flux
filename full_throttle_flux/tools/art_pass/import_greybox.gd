extends SceneTree
## Brings a gray box made in Maya into a level, the way the other levels are
## laid out: one scene per asset, placed in the level's layout.
##
##   godot --path . -s res://tools/art_pass/import_greybox.gd -- <level> [--in <dir>] [--dry-run] [--prune]
##
## Reads <dir>/<level>_greybox.json and its *.mesh.json files, written by
## tools/art_pass/maya/ftf_greybox.py (default dir: ArtLevels.DEFAULT_OUT/<level>/_greybox).
## Writes under the level's folder:
##   assets/<district>/<id>/<id>.tscn   root (ftf_* metadata) + Greybox/Mesh
##   meshes/gb_<district>_<name>.res    the gray box mesh, one surface per material
##   materials/<name>.tres              made plain if missing; never overwritten
##   <level>_layout.tscn                one Node3D per district, one instance per placement
##
## Safe to re-run after every Maya export:
##   * an asset scene that exists keeps everything except Greybox/Mesh, so art,
##     lights and a hidden Greybox survive;
##   * placements follow Maya: moved, added and (if they came from Maya) removed.
##     Anything else in the layout is left alone;
##   * asset scenes Maya no longer has are listed, and deleted only with --prune.
## Not headless: meshes need a real renderer to be saved.

var cfg: Dictionary
var level := ""
var dry := false
var layout: Node3D
var stats := {"new": 0, "updated": 0, "same": 0, "placed": 0, "moved": 0, "removed": 0, "materials": 0}

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	level = args[0] if args.size() > 0 and not args[0].begins_with("--") else ""
	cfg = ArtLevels.get_level(level)
	if cfg.is_empty():
		quit(1)
		return
	dry = args.has("--dry-run")
	var prune := args.has("--prune")
	var dir := ArtLevels.DEFAULT_OUT.path_join(level).path_join("_greybox")
	var i := args.find("--in")
	if i >= 0 and i + 1 < args.size():
		dir = args[i + 1]
	var mpath := dir.path_join("%s_greybox.json" % level)
	if not FileAccess.file_exists(mpath):
		push_error("no %s: export the gray box from Maya first (ftf_greybox.export())" % mpath)
		quit(1)
		return
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(mpath))
	if manifest.get("format", "") != "ftf-greybox" or manifest.get("level", "") != level:
		push_error("%s is not a gray box export of %s" % [mpath, level])
		quit(1)
		return
	await process_frame

	# asset scenes
	var scene_of := {}      # "district/name" -> scene path
	for s: Dictionary in manifest.sources:
		var id := "%s_%s_%s" % [cfg.prefix, s.district, s.name]
		var path := "%s/assets/%s/%s/%s.tscn" % [cfg.dir, s.district, id, id]
		scene_of["%s/%s" % [s.district, s.name]] = path
		_asset(s, id, path, dir)

	# layout
	layout = _load_layout()
	var wanted := {}
	for p: Dictionary in manifest.placements:
		var id := "%s_%s_%s" % [cfg.prefix, p.district, p.name]
		wanted[id] = true
		var scene: String = scene_of.get("%s/%s" % [p.district, p.source], "")
		if scene == "":
			push_warning("%s: its source %s is not in the export" % [id, p.source])
			continue
		_place(p, id, scene)
	for g in layout.get_children():
		for inst in g.get_children():
			if inst.get_meta("ftf_from_maya", false) and not wanted.has(String(inst.name)):
				print("  removed from the layout: %s" % inst.name)
				stats.removed += 1
				g.remove_child(inst)
				inst.free()
	if not dry:
		var ps := PackedScene.new()
		ps.pack(layout)
		var err := ResourceSaver.save(ps, cfg.layout)
		if err != OK:
			push_error("save %s: %s" % [cfg.layout, error_string(err)])
	layout.free()

	# asset scenes that came from Maya and are no longer there
	var stale := _stale(scene_of.values())
	for path: String in stale:
		print("  %s: %s" % ["deleted" if prune and not dry else "no longer in Maya (delete with --prune)", path])
		if prune and not dry:
			_delete_asset(path)

	print("%sgray box of %s: %d assets new, %d updated, %d unchanged; %d placements (%d new or moved, %d removed); %d materials made; %d stale scenes"
			% ["DRY RUN, nothing written. " if dry else "", level, stats.new, stats.updated, stats.same,
			manifest.placements.size(), stats.moved, stats.removed, stats.materials, stale.size()])
	print("IMPORT OK")
	print("next: check_clearance.gd -- %s %s, then export_level_assets.gd -- %s" % [cfg.track, cfg.strip[0], level])
	quit()

# ---------------------------------------------------------------------------
# assets

func _material(name: String, color: Array) -> Material:
	var path := "%s/materials/%s.tres" % [cfg.dir, name]
	if ResourceLoader.exists(path):
		return load(path)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(color[0], color[1], color[2])
	m.roughness = 0.9
	stats.materials += 1
	if dry:
		return m
	ArtLevels.ensure_dir(path.get_base_dir())
	ResourceSaver.save(m, path)
	return load(path)

func _mesh(s: Dictionary, dir: String) -> ArrayMesh:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(s.mesh)))
	var mesh := ArrayMesh.new()
	for surf: Dictionary in data.surfaces:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var p: Array = surf.positions
		var n: Array = surf.normals
		var uv: Array = surf.get("uvs", [])
		for v in p.size() / 3:
			st.set_normal(Vector3(n[v * 3], n[v * 3 + 1], n[v * 3 + 2]))
			if not uv.is_empty():
				st.set_uv(Vector2(uv[v * 2], uv[v * 2 + 1]))
			st.add_vertex(Vector3(p[v * 3], p[v * 3 + 1], p[v * 3 + 2]))
		st.index()
		st.set_material(_material(surf.material, surf.color))
		st.commit(mesh)
	if dry:
		return mesh
	var path := "%s/meshes/gb_%s_%s.res" % [cfg.dir, s.district, s.name]
	ArtLevels.ensure_dir(path.get_base_dir())
	ResourceSaver.save(mesh, path, ResourceSaver.FLAG_COMPRESS)
	var loaded: ArrayMesh = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	loaded.take_over_path(path)
	return loaded

func _asset(s: Dictionary, id: String, path: String, dir: String) -> void:
	var r: Node3D
	var existed := ResourceLoader.exists(path)
	if existed:
		r = (load(path) as PackedScene).instantiate()
		if r.get_meta("ftf_greybox_hash", "") == s.hash and r.get_meta("ftf_tier", "") == s.tier:
			stats.same += 1
			r.free()
			return
		stats.updated += 1
	else:
		r = Node3D.new()
		r.name = id
		stats.new += 1
	r.set_meta("ftf_asset_id", id)
	r.set_meta("ftf_district", s.district)
	r.set_meta("ftf_tier", s.tier)
	r.set_meta("ftf_greybox_size", Vector3(s.size[0], s.size[1], s.size[2]))
	r.set_meta("ftf_from_maya", true)
	r.set_meta("ftf_greybox_hash", s.hash)
	var gb := r.get_node_or_null("Greybox") as Node3D
	if gb == null:
		gb = Node3D.new()
		gb.name = "Greybox"
		r.add_child(gb)
		r.move_child(gb, 0)
		gb.owner = r
	var mi := gb.get_node_or_null("Mesh") as MeshInstance3D
	if mi == null:
		mi = MeshInstance3D.new()
		mi.name = "Mesh"
		gb.add_child(mi)
		mi.owner = r
	mi.mesh = _mesh(s, dir)
	if not dry:
		ArtLevels.ensure_dir(path.get_base_dir())
		var ps := PackedScene.new()
		ps.pack(r)
		var err := ResourceSaver.save(ps, path)
		if err != OK:
			push_error("save %s: %s" % [path, error_string(err)])
	r.free()

# ---------------------------------------------------------------------------
# layout

func _load_layout() -> Node3D:
	if ResourceLoader.exists(cfg.layout):
		return (load(cfg.layout) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	var n := Node3D.new()
	n.name = cfg.layout_root
	return n

func _place(p: Dictionary, id: String, scene: String) -> void:
	var gname: String = String(p.district).to_pascal_case()
	var g := layout.get_node_or_null(gname) as Node3D
	if g == null:
		g = Node3D.new()
		g.name = gname
		layout.add_child(g)
		g.owner = layout
	var m: Array = p.matrix
	var xf := Transform3D(Basis(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]), Vector3(m[8], m[9], m[10])),
			Vector3(m[12], m[13], m[14]))
	var inst := g.get_node_or_null(id) as Node3D
	if inst and inst.scene_file_path != scene:
		g.remove_child(inst)
		inst.free()
		inst = null
	if inst == null:
		if dry and not ResourceLoader.exists(scene):
			stats.moved += 1
			return
		inst = (load(scene) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
		inst.name = id
		g.add_child(inst)
		inst.owner = layout
		stats.moved += 1
	elif not inst.transform.is_equal_approx(xf):
		stats.moved += 1
	inst.transform = xf
	inst.set_meta("ftf_from_maya", true)

# ---------------------------------------------------------------------------
# stale scenes

func _stale(current: Array) -> Array:
	var out := []
	var root_dir := "%s/assets" % cfg.dir
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(root_dir)):
		return out
	for district in DirAccess.get_directories_at(root_dir):
		for id in DirAccess.get_directories_at(root_dir.path_join(district)):
			var path := "%s/%s/%s/%s.tscn" % [root_dir, district, id, id]
			if current.has(path) or not ResourceLoader.exists(path):
				continue
			var state := (load(path) as PackedScene).get_state()
			for i in state.get_node_property_count(0):
				if state.get_node_property_name(0, i) == "metadata/ftf_from_maya":
					out.append(path)
	return out

func _delete_asset(path: String) -> void:
	var folder := ProjectSettings.globalize_path(path.get_base_dir())
	var id := path.get_file().get_basename()
	var mesh := "%s/meshes/gb_%s.res" % [cfg.dir, id.trim_prefix(cfg.prefix + "_")]
	for f in [path, mesh]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	if DirAccess.get_files_at(folder).is_empty() and DirAccess.get_directories_at(folder).is_empty():
		DirAccess.remove_absolute(folder)
