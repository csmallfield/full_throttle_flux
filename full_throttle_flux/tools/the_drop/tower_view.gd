extends SceneTree
## Where on the lap the summit tower can be seen from the race camera: rays from the chase camera to eight heights up
## the tower, stopped by the ground, the road and the walls (not by other ships).
##   godot --headless --path . -s res://tools/the_drop/tower_view.gd -- [step, default 50]
## Prints per lap metre: how much of the tower's height is in the clear, and where it stands in the picture
## (0,0 = the middle, 1 = the edge; "out" = outside the frame).

const ASPECT := 1920.0 / 1080.0


func _initialize() -> void:
	await process_frame
	var step := float(OS.get_cmdline_user_args()[0]) if not OS.get_cmdline_user_args().is_empty() else 50.0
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
	await physics_frame
	await physics_frame
	var tower: Node3D = track.find_child("td_summit_Tower", true, false)
	var kit := UtopiaKit.new(track)
	var space := root.get_world_3d().direct_space_state
	var line: BakedRacingLine = load("res://resources/ai_data/test_circuit_7_live_default_racer_trained_line.tres")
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
		var spot := Vector2.INF
		for k in 8:
			var to := tower.global_transform * Vector3(0, 40.0 + 32.0 * k, 0)
			var q := PhysicsRayQueryParameters3D.create(from, to)
			if space.intersect_ray(q).is_empty():
				clear += 1
				var p := view.affine_inverse() * to
				var tall := tan(deg_to_rad(82.5 * 0.5))
				if p.z < 0.0:
					var s := Vector2(p.x / -p.z / tall / ASPECT, p.y / -p.z / tall)
					if absf(s.x) <= 1.0 and absf(s.y) <= 1.0:
						shown += 1
						spot = s
		print("TOWER d=%d dist=%d clear=%d/8 shown=%d/8 %s" % [d, from.distance_to(tower.global_position), clear, shown, "x=%.2f y=%.2f" % [spot.x, spot.y] if shown else "out"])
		d += step
	quit()


func _on_line(kit: UtopiaKit, line: BakedRacingLine, d: float) -> Vector3:
	d = fposmod(d, kit.length)
	return kit.center(d) + kit.frame(d).x * line.get_lateral_at(d / kit.length)


func _solid(mesh: Mesh, at: Transform3D) -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = mesh.create_trimesh_shape()
	(shape.shape as ConcavePolygonShape3D).backface_collision = true
	body.add_child(shape)
	root.add_child(body)
	body.global_transform = at
