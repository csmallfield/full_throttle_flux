extends SceneTree
## Where on the lap the summit tower can be seen from the race camera: rays from the chase camera to eight heights up
## the tower, stopped by the ground, the road, its walls, supports and dressing (not by other ships), and then by the forest too.
##   godot --path . -s res://tools/the_drop/tower_view.gd -- [step, default 50] [save=<views.json>]
## WITH a window since phase 7: headless Godot can't read the places of the dressing's MultiMeshes, and would leave it out.
## Prints per lap metre: how much of the tower's height is in the clear, how much of that is in the picture, both again with
## the trees, and where it stands in the picture (0,0 = the middle, 1 = the edge; "out" = outside the frame). A tree stops a ray that
## passes through its crown's outline (DropForestMap.outlines) less a fifth, since the edge of a crown lets light through.
## save: the cameras and what each sees of the tower without trees and dressing, for make_forest.py and drop_dresser.gd, which keep out of those rays.

const ASPECT := 1920.0 / 1080.0


func _initialize() -> void:
	await process_frame
	var step := 50.0
	var save := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("save="):
			save = arg.trim_prefix("save=")
		else:
			step = float(arg)
	var track: Node3D = load("res://scenes/tracks/test_circuit_7_live.tscn").instantiate()
	root.add_child(track)
	await process_frame
	await process_frame
	for node in track.find_children("Ground_*_2", "MeshInstance3D", true, false):
		_solid(node.mesh, node.global_transform)
	for node in track.find_children("*Geo", "CSGShape3D", true, false):
		var made: Array = node.get_meshes()
		if made.size() == 2:
			_solid(made[1], node.global_transform * (made[0] as Transform3D))
	for node in track.find_children("d????_near", "MeshInstance3D", true, false):      # the track's supports
		_solid(node.mesh, node.global_transform)
	var dressing := 0
	for node in (track.find_children("*", "MultiMeshInstance3D", true, false) if save == "" else []):      # what stands on the walls and over the road
		if String(node.name).begins_with("ground_") or String(node.name).begins_with("wall_face_"):
			continue
		var shape: ConcavePolygonShape3D = node.multimesh.mesh.create_trimesh_shape()
		shape.backface_collision = true
		for i in node.multimesh.instance_count:
			_solid(node.multimesh.mesh, node.global_transform * node.multimesh.get_instance_transform(i), shape)
			dressing += 1
	if DisplayServer.get_name() == "headless":
		dressing = 0
		push_warning("tower_view: headless, so the track dressing isn't counted")
	print("TOWER with %d pieces of track dressing" % dressing)
	await physics_frame
	await physics_frame
	var tower: Node3D = track.find_child("td_summit_Tower", true, false)
	var kit := UtopiaKit.new(track)
	var space := root.get_world_3d().direct_space_state
	var line: BakedRacingLine = load("res://resources/ai_data/test_circuit_7_live_default_racer_trained_line.tres")
	var forest := track.find_child("Forest", true, false)
	var views := []
	var sum := PackedInt32Array([0, 0, 0, 0])
	var d := 0.0
	while d < kit.length:
		var at := _on_line(kit, line, d)
		var ahead := _on_line(kit, line, d + 6.0)
		var up := kit.frame(d).y
		var fwd := (ahead - at).normalized()
		var ship := at + up * 4.2
		var from := ship - fwd * 9.9 + up * 3.2          # render_shots.gd's chase camera at 85 % speed
		var view := Transform3D(Basis.IDENTITY, from).looking_at(ship + fwd * 9.0 + up, up)
		var clear := 0
		var shown := 0
		var tree_clear := 0
		var tree_shown := 0
		var seen := []
		var spot := Vector2.INF
		for k in 8:
			var to := tower.global_transform * Vector3(0, 40.0 + 32.0 * k, 0)
			var q := PhysicsRayQueryParameters3D.create(from, to)
			if space.intersect_ray(q).is_empty():
				clear += 1
				var free: bool = forest == null or not forest.blocks(from, to, 0.8)
				tree_clear += int(free)
				seen.append(0)
				var p := view.affine_inverse() * to
				var tall := tan(deg_to_rad(82.5 * 0.5))
				if p.z < 0.0:
					var s := Vector2(p.x / -p.z / tall / ASPECT, p.y / -p.z / tall)
					if absf(s.x) <= 1.0 and absf(s.y) <= 1.0:
						shown += 1
						tree_shown += int(free)
						seen[-1] = 40 + 32 * k
						spot = s
		print("TOWER d=%d dist=%d clear=%d/8 shown=%d/8 with trees clear=%d/8 shown=%d/8 %s" % [d, from.distance_to(tower.global_position), clear, shown,
				tree_clear, tree_shown, "x=%.2f y=%.2f" % [spot.x, spot.y] if shown else "out"])
		sum[0] += clear
		sum[1] += shown
		sum[2] += tree_clear
		sum[3] += tree_shown
		views.append([d, from.x, from.y, from.z, -view.basis.z.x, -view.basis.z.y, -view.basis.z.z, up.x, up.y, up.z, seen.filter(func(h: int) -> bool: return h > 0)])
		d += step
	print("TOWER SUM clear %d shown %d, with trees clear %d shown %d" % [sum[0], sum[1], sum[2], sum[3]])
	if save != "":
		var file := FileAccess.open(save, FileAccess.WRITE)
		file.store_string("{\n\"about\": \"Made by tower_view.gd. rows: d, camera xyz, looks along xyz, up xyz, heights of the tower in the picture and in the clear, without trees.\",\n\"rows\": [\n")
		for i in views.size():
			file.store_string(JSON.stringify(views[i].map(func(v: Variant) -> Variant: return snappedf(v, 1e-3) if v is float else v)) + (",\n" if i < views.size() - 1 else "\n"))
		file.store_string("]}\n")
	quit()


func _on_line(kit: UtopiaKit, line: BakedRacingLine, d: float) -> Vector3:
	d = fposmod(d, kit.length)
	return kit.center(d) + kit.frame(d).x * line.get_lateral_at(d / kit.length)


func _solid(mesh: Mesh, at: Transform3D, made: Shape3D = null) -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = made if made else mesh.create_trimesh_shape()
	(shape.shape as ConcavePolygonShape3D).backface_collision = true
	body.add_child(shape)
	root.add_child(body)
	body.global_transform = at
