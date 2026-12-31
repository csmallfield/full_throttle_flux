extends SceneTree
## Step 3 of The Drop's land: bakes recipes/the_drop with the world builder and saves what the game loads.
##
##   godot --headless --path . -s res://tools/the_drop/bake_land.gd [-- far]      (far: only the far land)
##
## Out, both in scenes/tracks/the_drop/land/, so an exported game never bakes:
##   drop_land_map.res   the StreamedMap: heights and ground layer weights (for scatter rules: the ground isn't drawn from them)
##   drop_far_land.scn   the land beyond the core map (fields/far_land.r16) as tiles, each with only the triangles its
##                       distance to the track needs
## drop_land.gd makes the core's meshes when the track loads. How the ground looks is in drop_ground.tres and far_land.tres,
## which read textures/. Run make_land.py first, then `godot --headless --path . --import` if its two pictures changed.

const RECIPE := "res://recipes/the_drop"
const OUT := "res://scenes/tracks/the_drop/land"
const TUCK := 48.0      ## The far mesh runs on this far inside the core map, sunk, so no gap shows.
const TILE := 128       ## Cells along a far tile's side: 1,536 m.
const OFF_PER_M := 0.0016   ## How far a far tile may be off its heights for each metre to the track: about 1 px in the race camera.
const TRACK := Rect2(-520, -72, 1608, 1360)   ## Where a camera can be.


func _initialize() -> void:
	await process_frame
	if not "far" in OS.get_cmdline_user_args():
		await _core()
	_far()
	quit()


func _core() -> void:
	var recipe := GroundRecipe.load_folder(RECIPE)
	if not recipe.is_valid():
		push_error(recipe.error_text())
		quit(1)
		return
	var parent := Node.new()
	root.add_child(parent)
	var map := await WorldBaker.new().make(parent, WorldHost.new(), recipe, OUT, Callable(), false)
	map.far_meshes.clear()      # drop_land.gd makes every distance step itself, with a material of its own
	map.far_things.clear()
	map.far_albedo_image = null
	map.far_normal_image = null
	map.ground_material = null
	map.far_material = null
	map.splat.resize(1)         # three layers: one plane is enough
	_weights(map)
	map.set_meta("near_road", _near_road(map))
	var path := OUT.path_join("drop_land_map.res")
	var err := ResourceSaver.save(map, path, ResourceSaver.FLAG_COMPRESS)
	print("LAND BAKED: %d pieces, saved %s, %.1f MB" % [map.pieces * map.pieces, error_string(err), _mb(path)])


func _mb(path: String) -> float:
	return FileAccess.get_file_as_bytes(path).size() / 1048576.0


## Snow and rock weights as they are drawn: from how bare map_shape.png says the ground is. Ice stays as the recipe has it.
func _weights(map: StreamedMap) -> void:
	var shape := Image.load_from_file(ProjectSettings.globalize_path(OUT + "/textures/map_shape.png"))
	var n := map.samples()
	var plane := map.splat[0]
	for j in n:
		for i in n:
			var at := (j * n + i) * 4
			var bare := shape.get_pixel(mini(int(i * map.cell), shape.get_width() - 1), mini(int(j * map.cell), shape.get_height() - 1)).a
			var left := 255 - plane[at + 2]
			var rock := roundi(left * smoothstep(0.42, 0.58, bare))
			plane[at + 1] = rock
			plane[at] = left - rock
	map.splat[0] = plane


## The pieces (row x pieces + column) with road over or beside them. Meshes with points 8 m or more apart cut
## corners up through the road, so drop_land.gd never uses those for these.
func _near_road(map: StreamedMap) -> PackedInt32Array:
	var samples: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tools/the_drop/track_samples.json"))
	var out := PackedInt32Array()
	for k in map.pieces * map.pieces:
		@warning_ignore("integer_division")
		var rect := map.piece_rect(Vector2i(k % map.pieces, k / map.pieces)).grow(60.0)
		for row: Array in samples.rows:
			if rect.has_point(Vector2(row[1], row[3])):
				out.append(k)
				break
	return out


## The far land: tiles of the far heights with a hole where the core map is. A tile's edge keeps every point, so neighbours meet.
func _far() -> void:
	var about: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(RECIPE + "/fields/far_land.json"))
	var n := int(about.size_px)
	var cell := float(about.m_per_px)
	var h := FieldImage.decode_r16(FileAccess.get_file_as_bytes(RECIPE + "/fields/far_land.r16"))
	for k in h.size():
		h[k] = lerpf(about.range[0], about.range[1], h[k] / 65535.0)
	var core: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(RECIPE + "/recipe.json"))
	var hole := float(core.size_m) * 0.5
	var half := (n - 1) * cell * 0.5
	var sea := float(JSON.parse_string(FileAccess.get_file_as_string("res://tools/the_drop/land_config.json")).sea_level_m)
	var material: Material = load(OUT + "/far_land.tres")
	var top := Node3D.new()
	top.name = "FarLand"
	var total := 0
	@warning_ignore("integer_division")
	var tiles := (n - 1) / TILE
	for tz in tiles:
		for tx in tiles:
			var middle := Vector2((tx + 0.5) * TILE, (tz + 0.5) * TILE) * cell - Vector2(half, half)
			var vertices := PackedVector3Array()
			var normals := PackedVector3Array()
			for j in TILE + 1:
				for i in TILE + 1:
					var gi := tx * TILE + i
					var gj := tz * TILE + j
					var x := gi * cell - half
					var z := gj * cell - half
					var y := h[gj * n + gi]
					if maxf(absf(x), absf(z)) < hole - 1.0:
						y -= 12.0
					vertices.append(Vector3(x - middle.x, y, z - middle.y))
					normals.append(Vector3.UP)      # the shader takes normals from far_shape.png; real ones here only hold the simplifier back
			var indices := PackedInt32Array()
			for j in TILE:
				for i in TILE:
					var x0 := (tx * TILE + i) * cell - half
					var z0 := (tz * TILE + j) * cell - half
					if x0 > -hole + TUCK - 1.0 and x0 + cell < hole - TUCK + 1.0 and z0 > -hole + TUCK - 1.0 and z0 + cell < hole - TUCK + 1.0:
						continue
					var a := j * (TILE + 1) + i
					var b := a + TILE + 1
					if maxf(maxf(vertices[a].y, vertices[a + 1].y), maxf(vertices[b].y, vertices[b + 1].y)) < sea - 4.0:
						continue      # under the sea: never seen
					indices.append_array([a, a + 1, b, a + 1, b + 1, b])
			if indices.is_empty():
				continue
			var rect := Rect2(middle - Vector2.ONE * TILE * cell * 0.5, Vector2.ONE * TILE * cell)
			var away := Vector2(maxf(maxf(TRACK.position.x - rect.end.x, rect.position.x - TRACK.end.x), 0.0),
					maxf(maxf(TRACK.position.y - rect.end.y, rect.position.y - TRACK.end.y), 0.0)).length()
			var look := MeshInstance3D.new()
			look.name = "Far_%d_%d" % [tx, tz]
			look.mesh = _simplified(vertices, normals, indices, maxf(away, 300.0) * OFF_PER_M)
			look.mesh.surface_set_material(0, material)
			look.position = Vector3(middle.x, 0.0, middle.y)
			look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			top.add_child(look)
			look.owner = top
			total += look.mesh.surface_get_array_index_len(0) / 3
	var packed := PackedScene.new()
	packed.pack(top)
	var path := OUT.path_join("drop_far_land.scn")
	var err := ResourceSaver.save(packed, path, ResourceSaver.FLAG_COMPRESS)
	print("FAR LAND BAKED: %d tiles, %d triangles, saved %s, %.1f MB" % [top.get_child_count(), total, error_string(err), _mb(path)])
	top.free()


## The mesh with as few triangles as stay within `off` metres of it (meshoptimizer, through the importer's own LODs).
func _simplified(vertices: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, off: float) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var maker := ImporterMesh.new()
	maker.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
	maker.generate_lods(180.0, 180.0, [])
	var best := indices
	for k in maker.get_surface_lod_count(0):
		if maker.get_surface_lod_size(0, k) <= off:
			best = maker.get_surface_lod_indices(0, k)
	var from: PackedVector3Array = maker.get_surface_arrays(0)[Mesh.ARRAY_VERTEX]
	var from_n: PackedVector3Array = maker.get_surface_arrays(0)[Mesh.ARRAY_NORMAL]
	var place := {}
	var v := PackedVector3Array()
	var nn := PackedVector3Array()
	var out := PackedInt32Array()
	for index in best:
		if not place.has(index):
			place[index] = v.size()
			v.append(from[index])
			nn.append(from_n[index])
		out.append(place[index])
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = nn
	arrays[Mesh.ARRAY_INDEX] = out
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
