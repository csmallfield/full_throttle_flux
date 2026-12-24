extends SceneTree
## Exports a level's art pass data for work outside the repo (Maya / Blender).
##
##   godot --path . -s res://tools/art_pass/export_level_assets.gd -- <level> [--out <dir>] [--no-track]
##
## Safe to re-run any time; it only reads the project. Writes under
## <out>/<level>/ (default out: ArtLevels.DEFAULT_OUT):
##   <district>/<id>/<id>_guide.glb   the asset's Greybox at the origin, true size
##   kit/<id>/<id>_guide.glb          a component that assemblies are built from
##   _track/<level>_track.glb         road + walls baked from the CSG, world space
##   _track/<level>_guides.glb        clearance envelope + an arrow every 100 m of the lap
##   <level>_assets.json             every asset with its world transform
##
## Guides carry one plain material per gray box material, named after it
## (night_windows, neon_cyan, ...), so assignments survive the trip.
## Not headless: CSG and instance parameters need a real renderer.

## The space that must stay empty, as in tools/utopia/check_clearance.gd.
const CLEAR_HALF_W := 31.0
const CLEAR_BOTTOM := -2.0
const CLEAR_TOP := 19.0
const CLEAR_STEP := 10.0
const MARKER_STEP := 100.0

var kit: UtopiaKit
var _mat_cache := {}
var components := {}    # kit scene id -> summary, for the manifest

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
		"parts": "an asset of kind 'assembly' lists its components; each part's matrix is in the asset's own space",
		"matrix_layout": "16 floats: X axis, Y axis, Z axis, translation (4 each, last of each 0/0/0/1); Maya xform -matrix order",
		"track": {"length": kit.length},
		"assets": [],
	}
	if do_track:
		var rel := "_track/%s_track.glb" % level
		if _export_track(track, base.path_join(rel)):
			manifest.track["glb"] = rel
		var grel := "_track/%s_guides.glb" % level
		if _export_guides(base.path_join(grel)):
			manifest.track["guides"] = grel
			manifest.track["clearance"] = {"half_width": CLEAR_HALF_W, "bottom": CLEAR_BOTTOM, "top": CLEAR_TOP,
				"frame": "banked track frame, heights from the centreline (the road surface is about 2 m above it)"}
			manifest.track["marker_step"] = MARKER_STEP

	var layout: Node3D = (load(cfg.layout) as PackedScene).instantiate()
	root.add_child(layout)
	var guides := {}
	var protos := {}
	for gnode in layout.get_children():
		for inst in gnode.get_children():
			if inst.has_method("export_instances"):
				# a PrototypeScatter: every block is a placement of a prototype scene
				for e in inst.export_instances():
					var src := _proto(e.scene, protos)
					manifest.assets.append(_entry(src, e.id, e.xf, String(gnode.name), e.scene, guides, base))
				continue
			if not inst is Node3D or inst.scene_file_path == "":
				continue
			manifest.assets.append(_entry(inst, String(inst.name), (inst as Node3D).global_transform,
					String(gnode.name), inst.scene_file_path, guides, base))
	if not components.is_empty():
		manifest["components"] = components.values()
	var f := FileAccess.open(base.path_join("%s_assets.json" % level), FileAccess.WRITE)
	f.store_string(JSON.stringify(manifest, "\t", false))
	f.close()
	print("exported %d placements, %d guides -> %s" % [manifest.assets.size(), guides.values().filter(func(g): return g != "").size(), base])
	for n in protos.values():
		n.queue_free()
	layout.queue_free()
	track.queue_free()
	print("EXPORT OK")
	quit()

func _proto(scene: String, cache: Dictionary) -> Node3D:
	if not cache.has(scene):
		var n: Node3D = (load(scene) as PackedScene).instantiate()
		root.add_child(n)
		cache[scene] = n
	return cache[scene]

## One placement. `src` is a node holding the asset scene (for its metadata and
## guide); `id` names the placement, which differs from the scene's id when one
## scene is placed many times (deck lights, city prototypes).
func _entry(src: Node3D, id: String, xf: Transform3D, group: String, scene: String, guides: Dictionary, base: String) -> Dictionary:
	var source := String(src.get_meta("ftf_asset_id", id))
	var district := String(src.get_meta("ftf_district", group.to_snake_case()))
	var size: Vector3 = src.get_meta("ftf_greybox_size", Vector3.ZERO)
	var tc := ArtLevels.track_coords(kit, xf * Vector3(0, size.y * 0.5, 0))
	var gb := src.get_node_or_null("Greybox") as Node3D
	var lights := src.find_children("*", "Light3D", true, false).size()
	var greybox_mesh := gb != null and not gb.find_children("*", "MeshInstance3D", true, false).is_empty()
	var any_mesh := not src.find_children("*", "MeshInstance3D", true, false).is_empty()
	# an assembly is placed as its components
	var parts := _parts(src, guides, base) if src.get_meta("ftf_assembly", false) and gb and gb.visible else []
	if not guides.has(scene):
		var rel := "%s/%s/%s_guide.glb" % [district, source, source]
		# an assembly's guide holds only what isn't a component (Hairpin's swept tunnel walls)
		var own_mesh := false
		if gb:
			for mi in gb.find_children("*", "MeshInstance3D", true, false):
				if mi.owner == src:
					own_mesh = true
		var wanted := greybox_mesh if parts.is_empty() else own_mesh
		guides[scene] = rel if wanted and _export_guide(src, base.path_join(rel)) else ""
	var e := _entry_dict(src, id, xf, source, district, size, tc, scene, lights, any_mesh, gb, guides)
	if not parts.is_empty():
		e["kind"] = "assembly"
		e["parts"] = parts
		e["has_art"] = parts.all(func(p): return p.has_art)
	return e

## The components of an assembly: kit scenes instanced under its Greybox,
## each with its matrix in the assembly's own space.
func _parts(src: Node3D, guides: Dictionary, base: String) -> Array:
	var out := []
	for c in src.get_node("Greybox").get_children():
		if not c is Node3D or c.scene_file_path == "":
			continue
		var part := c as Node3D
		var scene := part.scene_file_path
		var source := String(part.get_meta("ftf_asset_id", scene.get_file().get_basename()))
		var district := String(part.get_meta("ftf_district", "kit"))
		var pgb := part.get_node_or_null("Greybox") as Node3D
		if not guides.has(scene):
			var rel := "%s/%s/%s_guide.glb" % [district, source, source]
			guides[scene] = rel if pgb and _export_guide(part, base.path_join(rel)) else ""
		if not components.has(source):
			var size: Vector3 = part.get_meta("ftf_greybox_size", Vector3.ZERO)
			components[source] = {"id": source, "district": district, "scene": scene, "guide": guides[scene],
				"greybox_size": [size.x, size.y, size.z], "placements": 0}
		components[source].placements += 1
		var b := part.transform.basis
		var o := part.transform.origin
		# per-placement settings of a component (kit_params.gd): neon / screen colour, arrow, ad pattern
		var params := {}
		if part.get("color") is Color:
			var col: Color = part.get("color")
			params = {"color": [col.r, col.g, col.b], "arrow": part.get("arrow"), "pattern_seed": part.get("pattern_seed")}
		out.append({
			"params": params,
			"id": String(part.name),
			"source": source,
			"district": district,
			"tier": String(part.get_meta("ftf_tier", "component")),
			"scene": scene,
			"matrix": [b.x.x, b.x.y, b.x.z, 0.0, b.y.x, b.y.y, b.y.z, 0.0,
					b.z.x, b.z.y, b.z.z, 0.0, o.x, o.y, o.z, 1.0],
			"has_art": (not pgb.visible) if pgb else true,
			"guide": guides[scene],
		})
	return out

func _entry_dict(src: Node3D, id: String, xf: Transform3D, source: String, district: String, size: Vector3,
		tc: Vector2, scene: String, lights: int, any_mesh: bool, gb: Node3D, guides: Dictionary) -> Dictionary:
	var b := xf.basis
	var o := xf.origin
	return {
		"id": id,
		"source": source,
		"district": district,
		"tier": String(src.get_meta("ftf_tier", "")),
		"kind": "mesh" if any_mesh else ("light" if lights > 0 else "empty"),
		"scene": scene,
		"matrix": [b.x.x, b.x.y, b.x.z, 0.0, b.y.x, b.y.y, b.y.z, 0.0,
				b.z.x, b.z.y, b.z.z, 0.0, o.x, o.y, o.z, 1.0],
		"translate": [o.x, o.y, o.z],
		"rotate_y_deg": rad_to_deg(b.orthonormalized().get_euler().y),
		"scale": [b.x.length(), b.y.length(), b.z.length()],
		"greybox_size": [size.x, size.y, size.z],
		"lights": lights,
		"track_d": snappedf(tc.x, 0.1),
		"track_lat": snappedf(tc.y, 0.1),
		# art is in when the Greybox is hidden, or gone with something else in its place
		"has_art": (not gb.visible) if gb else any_mesh,
		"guide": guides[scene],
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
		if c.scene_file_path != "" and String(c.get_meta("ftf_tier", "")) == "component":
			continue   # a kit component: exported once, under kit/
		if c is MeshInstance3D:
			var mi := c as MeshInstance3D
			var n := MeshInstance3D.new()
			n.name = mi.name
			n.mesh = mi.mesh
			n.transform = mi.transform
			if mi.material_override or mi.mesh == null:
				n.material_override = _plain_mat(mi.material_override)
			else:
				# one plain material per surface: merged meshes (Swoopy's
				# supports and links) carry several
				var copy := mi.mesh.duplicate() as Mesh
				for s in copy.get_surface_count():
					var over := mi.get_surface_override_material(s)
					copy.surface_set_material(s, _plain_mat(over if over else mi.mesh.surface_get_material(s)))
				n.mesh = copy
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

## Guides to gray box against: the space that must stay empty (the same
## envelope check_clearance.gd sweeps) and an arrow on the road every
## MARKER_STEP metres, named after its track distance and pointing along the lap.
func _export_guides(path: String) -> bool:
	var tmp := Node3D.new()
	tmp.name = "TrackGuides"
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := int(ceil(kit.length / CLEAR_STEP))
	var rings := []
	for i in n:
		var d := kit.length * i / n
		var b := kit.frame(d)
		var c := kit.center(d)
		rings.append([c - b.x * CLEAR_HALF_W + b.y * CLEAR_BOTTOM, c + b.x * CLEAR_HALF_W + b.y * CLEAR_BOTTOM,
				c + b.x * CLEAR_HALF_W + b.y * CLEAR_TOP, c - b.x * CLEAR_HALF_W + b.y * CLEAR_TOP])
	for i in n:
		var a: Array = rings[i]
		var e: Array = rings[(i + 1) % n]
		for k in 4:
			var k2 := (k + 1) % 4
			for p in [a[k], e[k], e[k2], a[k], e[k2], a[k2]]:
				st.add_vertex(p)
	st.generate_normals()
	var clear_mat := StandardMaterial3D.new()
	clear_mat.resource_name = "clearance"
	clear_mat.albedo_color = Color(0.2, 0.9, 0.5)
	clear_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var cm := MeshInstance3D.new()
	cm.name = "clearance"
	cm.mesh = st.commit()
	cm.material_override = clear_mat
	tmp.add_child(cm)

	# a flat arrow, 10 m long, pointing -Z (the direction of travel)
	var at := SurfaceTool.new()
	at.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in [Vector3(0, 0, -5), Vector3(4, 0, 0), Vector3(-4, 0, 0),
			Vector3(-1.5, 0, 0), Vector3(1.5, 0, 0), Vector3(1.5, 0, 5),
			Vector3(-1.5, 0, 0), Vector3(1.5, 0, 5), Vector3(-1.5, 0, 5)]:
		at.add_vertex(p)
	at.generate_normals()
	var arrow := at.commit()
	var mark_mat := StandardMaterial3D.new()
	mark_mat.resource_name = "marker"
	mark_mat.albedo_color = Color(1.0, 0.8, 0.1)
	mark_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var markers := Node3D.new()
	markers.name = "markers"
	tmp.add_child(markers)
	var d := 0.0
	while d < kit.length - MARKER_STEP * 0.5:
		var b := kit.frame(d)
		var mi := MeshInstance3D.new()
		mi.name = "d%04d" % int(d)
		mi.mesh = arrow
		mi.material_override = mark_mat
		mi.transform = Transform3D(b, kit.center(d) + b.y * 2.4)
		markers.add_child(mi)
		d += MARKER_STEP
	print("guides: clearance envelope of %d sections, %d distance markers" % [n, markers.get_child_count()])
	return _write_glb(tmp, path)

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
