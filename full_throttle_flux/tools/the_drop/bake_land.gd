extends SceneTree
## Step 3 of The Drop's land: bakes recipes/the_drop with the world builder and saves what the game loads.
##
##   godot --headless --path . -s res://tools/the_drop/bake_land.gd
##
## Out, both in scenes/tracks/the_drop/land/ and both plain resources, so an exported game never bakes:
##   drop_land_map.res   the StreamedMap: heights, ground layer weights, far colour and normal textures, materials
##   drop_far_land.res   the land beyond the core map as one mesh (from fields/far_land.r16)
## drop_land.gd makes the meshes from them when the track loads. Run make_land.py first.

const RECIPE := "res://recipes/the_drop"
const OUT := "res://scenes/tracks/the_drop/land"
const FAR_SHADER := "res://scenes/tracks/the_drop/land/far_land.gdshader"
const TUCK := 48.0      ## The far mesh runs on this far inside the core map, sunk, so no gap shows.


func _initialize() -> void:
	await process_frame
	var recipe := GroundRecipe.load_folder(RECIPE)
	if not recipe.is_valid():
		push_error(recipe.error_text())
		quit(1)
		return
	var parent := Node.new()
	root.add_child(parent)
	var map := await WorldBaker.new().make(parent, WorldHost.new(), recipe, OUT, Callable(), false)
	map.far_meshes.clear()      # drop_land.gd makes every distance step itself
	map.far_things.clear()
	map.splat.resize(1)         # three layers: one plane is enough
	map.set_meta("near_road", _near_road(map))
	var err := ResourceSaver.save(map, OUT.path_join("drop_land_map.res"), ResourceSaver.FLAG_COMPRESS)
	var far := _far_mesh(map.size())
	var err2 := ResourceSaver.save(far, OUT.path_join("drop_far_land.res"), ResourceSaver.FLAG_COMPRESS)
	print("LAND BAKED: %d pieces, saved %s / %s, %.1f + %.1f MB" % [map.pieces * map.pieces, error_string(err), error_string(err2),
			_mb(OUT.path_join("drop_land_map.res")), _mb(OUT.path_join("drop_far_land.res"))])
	quit()


func _mb(path: String) -> float:
	return FileAccess.get_file_as_bytes(path).size() / 1048576.0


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


## The far land: a grid of the far heights with a hole where the core map is.
func _far_mesh(core: float) -> ArrayMesh:
	var about: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(RECIPE + "/fields/far_land.json"))
	var n := int(about.size_px)
	var cell := float(about.m_per_px)
	var low := float(about.range[0])
	var high := float(about.range[1])
	var h := FieldImage.decode_r16(FileAccess.get_file_as_bytes(RECIPE + "/fields/far_land.r16"))
	for k in h.size():
		h[k] = lerpf(low, high, h[k] / 65535.0)
	var half := (n - 1) * cell * 0.5
	var hole := core * 0.5
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	for j in n:
		for i in n:
			var x := i * cell - half
			var z := j * cell - half
			var y := h[j * n + i]
			if maxf(absf(x), absf(z)) < hole - 1.0:
				y -= 12.0
			vertices.append(Vector3(x, y, z))
			var dx := h[j * n + maxi(i - 1, 0)] - h[j * n + mini(i + 1, n - 1)]
			var dz := h[maxi(j - 1, 0) * n + i] - h[mini(j + 1, n - 1) * n + i]
			normals.append(Vector3(dx, 2.0 * cell, dz).normalized())
	var indices := PackedInt32Array()
	for j in n - 1:
		for i in n - 1:
			var x0 := i * cell - half
			var z0 := j * cell - half
			var x1 := x0 + cell
			var z1 := z0 + cell
			if x0 > -hole + TUCK - 1.0 and x1 < hole - TUCK + 1.0 and z0 > -hole + TUCK - 1.0 and z1 < hole - TUCK + 1.0:
				continue
			var a := j * n + i
			if maxf(maxf(vertices[a].y, vertices[a + 1].y), maxf(vertices[a + n].y, vertices[a + n + 1].y)) < -100.0:
				continue      # deep sea bed: never seen
			indices.append_array([a, a + 1, a + n, a + 1, a + n + 1, a + n])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := ShaderMaterial.new()
	material.shader = load(FAR_SHADER)
	mesh.surface_set_material(0, material)
	print("far land: %d triangles" % (indices.size() / 3))
	return mesh
