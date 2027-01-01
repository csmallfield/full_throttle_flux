extends SceneTree
## Step 1 of The Drop's land: writes what the land has to fit round.
##
##   godot --path . -s res://tools/the_drop/sample_track.gd -- [track_samples.json]
##
## Out (default res://tools/the_drop/track_samples.json): the road's centre and
## banked frame every STEP metres, in the same frame as check_clearance.gd
## (UtopiaKit, so road_xf is in it), and the lowest points of the real road and
## wall meshes. make_land.py reads it. Needs a window (CSG meshes).

const STEP := 2.0
const TRACK := "res://scenes/tracks/test_circuit_7_live.tscn"
const PARTS := ["groundGeo", "wallLeftGeo", "wallRightGeo"]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "res://tools/the_drop/track_samples.json"
	var track: Node3D = load(TRACK).instantiate()
	for n in ["DropCity", "DropLighting"]:
		if track.has_node(n):
			track.get_node(n).free()
	root.add_child(track)
	for i in 4:
		await process_frame
	var kit := UtopiaKit.new(track)
	var rows := []
	var d := 0.0
	while d < kit.length:
		var c := kit.center(d)
		var b := kit.frame(d)
		var row := [d]
		for v: Vector3 in [c, b.x, b.y]:
			row.append_array([snappedf(v.x, 1e-4), snappedf(v.y, 1e-4), snappedf(v.z, 1e-4)])
		rows.append(row)
		d += STEP

	# the real undersides: every vertex of the road and wall meshes
	var parts := {}
	var low_all := Vector3(0, INF, 0)
	for part: String in PARTS:
		var csg := track.find_child(part, true, false) as CSGShape3D
		var mesh := csg.bake_static_mesh()
		var low := Vector3(0, INF, 0)
		var count := 0
		for s in mesh.get_surface_count():
			var vs: PackedVector3Array = mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
			count += vs.size()
			for v in vs:
				var p := csg.global_transform * v
				if p.y < low.y:
					low = p
		if low.y < low_all.y:
			low_all = low
		parts[part] = {"vertices": count, "lowest": [low.x, low.y, low.z]}
	var file := FileAccess.open(out, FileAccess.WRITE)
	file.store_string("{\n\"about\": \"Made by sample_track.gd. rows: d, centre xyz, right xyz, up xyz.\",\n")
	file.store_string("\"length_m\": %s,\n\"parts\": %s,\n\"lowest\": %s,\n\"rows\": [\n" % [
			kit.length, JSON.stringify(parts), JSON.stringify([low_all.x, low_all.y, low_all.z])])
	for i in rows.size():
		file.store_string(JSON.stringify(rows[i]) + (",\n" if i < rows.size() - 1 else "\n"))
	file.store_string("]}\n")
	file.close()
	print("SAMPLED %d rows, length %.1f, lowest road or wall point %s, parts %s" % [rows.size(), kit.length, low_all, parts])
	quit()
