extends SceneTree
## Keeps the real triangles of the road and its walls for DropDresser. Run it, and survey_road.gd, only if the track's shape changes.
##
##   godot --headless --path . -s res://tools/the_drop/dressing/dump_surface.gd
##
## The rails alone aren't enough here. Where the road hardly bends, its mesh has triangles over 100 m long, and where it also banks they
## crease it: at 4,240-4,400 the surface lies up to 1.2 m beside any smooth frame. So every piece is set on these triangles.

const OUT := "res://scenes/tracks/the_drop/assets/dressing/drop_road_surface.scn"


func _initialize() -> void:
	var track: Node3D = load("res://scenes/tracks/test_circuit_7_live.tscn").instantiate()
	track.get_node("DropCity").free()
	root.add_child(track)
	await process_frame
	await process_frame
	var top := Node3D.new()
	top.name = "DropRoadSurface"
	for each: Array in [["groundGeo", "Road"], ["wallLeftGeo", "Wall1"], ["wallRightGeo", "Wall2"]]:
		var csg: CSGShape3D = track.find_child(each[0], true, false)
		var made: Array = csg.get_meshes()
		var mesh := ArrayMesh.new()
		var faces: PackedVector3Array = (made[1] as Mesh).get_faces()
		var at: Transform3D = csg.global_transform * (made[0] as Transform3D)
		for i in faces.size():
			faces[i] = at * faces[i]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = faces
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var node := MeshInstance3D.new()
		node.name = each[1]
		node.mesh = mesh
		top.add_child(node)
		node.owner = top
		print("%s: %d triangles" % [each[1], faces.size() / 3])
	var ps := PackedScene.new()
	ps.pack(top)
	ResourceSaver.save(ps, OUT, ResourceSaver.FLAG_COMPRESS)
	quit()
