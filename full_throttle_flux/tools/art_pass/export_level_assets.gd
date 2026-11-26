extends SceneTree
## Exports a level's art pass data for work outside the repo (Maya / Blender).
##
##   godot --path . -s res://tools/art_pass/export_level_assets.gd -- <level> [--out <dir>] [--no-track]
##
## Safe to re-run any time; it only reads the project. Writes under
## <out>/<level>/ (default out: ArtLevels.DEFAULT_OUT):
##   <district>/<id>/<id>_guide.glb   the asset's Greybox at the origin, true size
##   _track/<level>_track.glb         road + walls baked from the CSG, world space
##   <level>_assets.json              every asset with its world transform
##
## Guides carry one plain material per gray box material, named after it
## (night_windows, neon_cyan, ...), so assignments survive the trip.
## Not headless: CSG and instance parameters need a real renderer.

var kit: UtopiaKit
var _mat_cache := {}

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out := ArtLevels.DEFAULT_OUT
	var i := args.find("--out")
	if i >= 0 and i + 1 < args.size():
		out = args[i + 1]
	var do_track := not args.has("--no-track")
	var level: String = args[0] if args.size() > 0 else ""
	var cfg := ArtLevels.get_level(level)
	if cfg.is_empty():
		quit(1)
		return
	var track := ArtLevels.load_track(self, cfg)
	await process_frame
	await process_frame
	kit = UtopiaKit.new(track)
	var base := out.path_join(level)
	ArtLevels.ensure_dir(base)

	var manifest := {
		"format": "ftf-level-assets",
		"version": 1,
		"level": level,
		"generated": Time.get_datetime_string_from_system(false, true),
		"godot_layout": cfg.layout,
		"godot_track": cfg.track,
		"units": "meters",
		"up_axis": "+Y",
		"asset_front": "-Z",
		"matrix_layout": "16 floats: X axis, Y axis, Z axis, translation (4 each, last of each 0/0/0/1); Maya xform -matrix order",
		"track": {"length": kit.length},
		"assets": [],
	}
	if do_track:
		var rel := "_track/%s_track.glb" % level
		if _export_track(track, base.path_join(rel)):
			manifest.track["glb"] = rel

	var layout: Node3D = (load(cfg.layout) as PackedScene).instantiate()
	root.add_child(layout)
	var guides := {}
	for gnode in layout.get_children():
		for inst in gnode.get_children():
			if not inst is Node3D:
				continue
			var a := _asset_entry(inst as Node3D, String(gnode.name))
			var scene: String = inst.scene_file_path
			if not guides.has(scene):
				var rel := "%s/%s/%s_guide.glb" % [a.district, a.id, a.id]
				guides[scene] = rel if _export_guide(inst as Node3D, base.path_join(rel)) else ""
			a["guide"] = guides[scene]
			manifest.assets.append(a)
	var f := FileAccess.open(base.path_join("%s_assets.json" % level), FileAccess.WRITE)
	f.store_string(JSON.stringify(manifest, "\t", false))
	f.close()
	print("exported %d assets, %d guides -> %s" % [manifest.assets.size(), guides.size(), base])
	layout.queue_free()
	track.queue_free()
	print("EXPORT OK")
	quit()

func _asset_entry(inst: Node3D, group: String) -> Dictionary:
	var xf := inst.global_transform
	var b := xf.basis
	var o := xf.origin
	var size: Vector3 = inst.get_meta("ftf_greybox_size", Vector3.ZERO)
	var tc := ArtLevels.track_coords(kit, xf * Vector3(0, size.y * 0.5, 0))
	return {
		"id": String(inst.get_meta("ftf_asset_id", inst.name)),
		"district": String(inst.get_meta("ftf_district", group.to_snake_case())),
		"tier": String(inst.get_meta("ftf_tier", "")),
		"scene": inst.scene_file_path,
		"matrix": [b.x.x, b.x.y, b.x.z, 0.0, b.y.x, b.y.y, b.y.z, 0.0,
				b.z.x, b.z.y, b.z.z, 0.0, o.x, o.y, o.z, 1.0],
		"translate": [o.x, o.y, o.z],
		"rotate_y_deg": rad_to_deg(b.get_euler().y),
		"greybox_size": [size.x, size.y, size.z],
		"track_d": snappedf(tc.x, 0.1),
		"track_lat": snappedf(tc.y, 0.1),
		"has_art": inst.get_node_or_null("Greybox") == null or not (inst.get_node("Greybox") as Node3D).visible,
	}

func _plain_mat(src: Material) -> StandardMaterial3D:
	if src == null:
		return null
	if _mat_cache.has(src):
		return _mat_cache[src]
	var m := StandardMaterial3D.new()
	m.resource_name = src.resource_path.get_file().get_basename() if src.resource_path != "" else "greybox"
	if src is BaseMaterial3D:
		m.albedo_color = (src as BaseMaterial3D).albedo_color
		if (src as BaseMaterial3D).emission_enabled:
			m.emission_enabled = true
			m.emission = (src as BaseMaterial3D).emission
	else:
		m.albedo_color = Color(0.55, 0.55, 0.58)
	_mat_cache[src] = m
	return m

## Copies the meshes under `src` into a fresh tree with plain materials.
func _clean_copy(src: Node, dst: Node3D) -> void:
	for c in src.get_children():
		if c is MeshInstance3D:
			var mi := c as MeshInstance3D
			var n := MeshInstance3D.new()
			n.name = mi.name
			n.mesh = mi.mesh
			n.transform = mi.transform
			var surf := mi.material_override
			if surf == null and mi.mesh and mi.mesh.get_surface_count() > 0:
				surf = mi.mesh.surface_get_material(0)
			n.material_override = _plain_mat(surf)
			dst.add_child(n)
			_clean_copy(c, n)
		elif c is Node3D:
			var n3 := Node3D.new()
			n3.name = c.name
			n3.transform = (c as Node3D).transform
			dst.add_child(n3)
			_clean_copy(c, n3)

func _export_guide(inst: Node3D, path: String) -> bool:
	var gb := inst.get_node_or_null("Greybox")
	if gb == null:
		push_warning("%s has no Greybox node; no guide" % inst.name)
		return false
	var tmp := Node3D.new()
	tmp.name = String(inst.name)
	var holder := Node3D.new()
	holder.name = "Greybox"
	tmp.add_child(holder)
	_clean_copy(gb, holder)
	return _write_glb(tmp, path)

func _export_track(track: Node3D, path: String) -> bool:
	var tmp := Node3D.new()
	tmp.name = "Track"
	var plain := StandardMaterial3D.new()
	plain.resource_name = "track"
	plain.albedo_color = Color(0.25, 0.27, 0.3)
	var n := 0
	for csg in track.find_children("*", "CSGShape3D", true, false):
		var s := csg as CSGShape3D
		if not s.is_root_shape() or not s.visible:
			continue
		var mesh := s.bake_static_mesh()
		if mesh == null or mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.name = s.name
		mi.mesh = mesh
		mi.transform = s.global_transform
		mi.material_override = plain
		tmp.add_child(mi)
		n += 1
	print("track: %d CSG shapes baked" % n)
	return n > 0 and _write_glb(tmp, path)

func _write_glb(tmp: Node3D, path: String) -> bool:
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
