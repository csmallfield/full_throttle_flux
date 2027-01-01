extends SceneTree
## Step 3 of The Drop's track supports: turns what make_supports.py wrote into meshes the game loads.
##
##   godot --headless --path . -s res://tools/the_drop/supports/bake_supports.gd
##
## In: .godot/the_drop_supports/supports.bin and .json. Out: scenes/tracks/the_drop/assets/supports/drop_supports.scn, one MeshInstance3D for
## each CHUNK of the lap and distance. Plain nodes, so check_clearance.gd sees every one of them.

const WORK := "res://.godot/the_drop_supports/"
const OUT := "res://scenes/tracks/the_drop/assets/supports/"
const NEAR_M := 420.0        ## Up to here the detailed version, from the middle of a chunk.
const FAR_M := 3000.0
const FLOATS := 14           ## a corner: place 3, normal 3, colour 4, uv 2, uv2 2


func _initialize() -> void:
	var about: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WORK + "supports.json"))
	var all := FileAccess.get_file_as_bytes(WORK + "supports.bin")
	var material: Material = load(OUT + "drop_supports.tres")
	var top := Node3D.new()
	top.name = "DropSupports"
	var triangles := 0
	for m: Dictionary in about.meshes:
		var n := int(m.points)
		var from := int(m.at)
		var f := all.slice(from, from + n * FLOATS * 4).to_float32_array()
		var faces := all.slice(from + n * FLOATS * 4, from + n * FLOATS * 4 + int(m.triangles) * 12).to_int32_array()
		var vertices := PackedVector3Array()
		var normals := PackedVector3Array()
		var colors := PackedColorArray()
		var uv := PackedVector2Array()
		var uv2 := PackedVector2Array()
		for k in n:
			var o := k * FLOATS
			vertices.append(Vector3(f[o], f[o + 1], f[o + 2]))
			normals.append(Vector3(f[o + 3], f[o + 4], f[o + 5]))
			colors.append(Color(f[o + 6], f[o + 7], f[o + 8], f[o + 9]))
			uv.append(Vector2(f[o + 10], f[o + 11]))
			uv2.append(Vector2(f[o + 12], f[o + 13]))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = uv2
		arrays[Mesh.ARRAY_INDEX] = faces
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		var node := MeshInstance3D.new()
		node.name = "d%04d_%s" % [int(m.chunk) * 160, ["near", "far"][int(m.lod)]]
		node.mesh = mesh
		node.position = Vector3(m.middle[0], m.middle[1], m.middle[2])
		node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		if int(m.lod) == 0:
			node.visibility_range_end = NEAR_M
		else:
			node.visibility_range_begin = NEAR_M
			node.visibility_range_end = FAR_M
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		top.add_child(node)
		node.owner = top
		triangles += int(m.triangles)
	var scene := PackedScene.new()
	scene.pack(top)
	var err := ResourceSaver.save(scene, OUT + "drop_supports.scn", ResourceSaver.FLAG_COMPRESS)
	print("SUPPORTS BAKED: %d meshes, %d triangles, saved %s, %.1f MB" % [about.meshes.size(), triangles, error_string(err),
			FileAccess.get_file_as_bytes(OUT + "drop_supports.scn").size() / 1048576.0])
	quit()
