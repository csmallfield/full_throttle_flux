extends SceneTree
## Step 1 of The Drop's track supports: writes the road's and walls' real triangles in world space, for make_supports.py.
##
##   godot --headless --path . -s res://tools/the_drop/supports/dump_road.gd
##
## Out: .godot/the_drop_supports/<part>.f32 (x, y, z a corner). Only needed when the track itself changes.

const OUT := "res://.godot/the_drop_supports"


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var track: Node3D = load("res://scenes/tracks/test_circuit_7_live.tscn").instantiate()
	for n: String in ["DropCity", "DropLighting"]:
		track.get_node(n).free()
	root.add_child(track)
	for i in 4:
		await process_frame
	for part: String in ["groundGeo", "wallLeftGeo", "wallRightGeo"]:
		var csg := track.find_child(part, true, false) as CSGShape3D
		var mesh := csg.bake_static_mesh()
		var out := PackedFloat32Array()
		for s in mesh.get_surface_count():
			var a := mesh.surface_get_arrays(s)
			var vs: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var ids: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] else PackedInt32Array(range(vs.size()))
			for i in ids:
				var p := csg.global_transform * vs[i]
				out.append_array([p.x, p.y, p.z])
		var f := FileAccess.open(OUT.path_join(part + ".f32"), FileAccess.WRITE)
		f.store_buffer(out.to_byte_array())
		print(part, " tris ", out.size() / 9)
	quit()
