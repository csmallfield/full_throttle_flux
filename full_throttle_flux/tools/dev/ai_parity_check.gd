extends Node
## An AI ship must not be able to do anything the player's ship can't. Two ships
## of the same profile get the same inputs every tick, one the way the AI sets
## them, one through the player's controls, and must fly the same path.
## Run:  PARITY_TRACK=<track> PARITY_SHIP=<ship> godot
##       --headless --fixed-fps 60 --path . -s res://tools/dev/ai_parity_boot.gd
const SECONDS := 60
const ACTIONS := ["accelerate", "steer_left", "steer_right", "airbrake_left", "airbrake_right"]

func _ready() -> void:
	var track_id := OS.get_environment("PARITY_TRACK")
	var ship_id := OS.get_environment("PARITY_SHIP")
	var track: Node = load("res://scenes/tracks/%s.tscn" % track_id).instantiate()
	add_child(track)
	for i in 90: await get_tree().physics_frame
	var helper := TrackSplineHelper.new(track)
	var profile: ShipProfile = load("res://resources/ships/%s.tres" % ship_id)
	var ships: Array[ShipController] = []
	for as_ai in [true, false]:
		var s := AILineTrainer.spawn_ship(profile)
		var up := helper.get_up_at_offset(0.0, true)
		s.transform = Transform3D(Basis.looking_at(helper.get_tangent_at_offset(0.0).slide(up), up), helper.spline_offset_to_world(0.0) + up * 1.5)
		add_child(s)
		s.remove_from_group("ship_contacts")
		s.ai_controlled = as_ai
		s.controls_locked = false
		s.hover_ray.force_raycast_update()
		s.velocity = -s.global_basis.z * 60.0
		s.settle_on_surface()
		ships.append(s)
	var rng := RandomNumberGenerator.new(); rng.seed = 7
	var want := [1.0, 0.0, 0.0, 0.0, 0.0]
	var worst := 0.0
	var fastest := 0.0
	var way := 0.0
	var hits := [0, 0]
	for i in 2: ships[i].wall_hit.connect(func(_p, _n, _s, _c): hits[i] += 1)
	for tick in SECONDS * 60:
		await get_tree().physics_frame
		# Follow the road roughly, with random steering and airbrakes on top.
		if tick % 12 == 0:
			var a := ships[0]
			var o := fposmod(helper.world_to_spline_offset(a.global_position) + 40.0 / helper.total_length, 1.0)
			var aim := (helper.spline_offset_to_world(o) - a.global_position).normalized()
			var turn := (-a.global_basis.z).cross(aim).dot(a.global_basis.y)
			var steer := clampf(turn * 4.0 + rng.randf_range(-0.4, 0.4), -1.0, 1.0)
			want = [1.0 if rng.randf() < 0.85 else rng.randf(), maxf(steer, 0.0), maxf(-steer, 0.0),
					rng.randf() if steer > 0.5 or rng.randf() < 0.1 else 0.0, rng.randf() if steer < -0.5 or rng.randf() < 0.1 else 0.0]
		for i in ACTIONS.size():
			if want[i] > 0.0: Input.action_press(ACTIONS[i], want[i])
			else: Input.action_release(ACTIONS[i])
		var controls: Node = get_node("/root/Controls")
		ships[0].throttle_input = controls.strength("accelerate")
		ships[0].steer_input = controls.strength("steer_left") - controls.strength("steer_right")
		ships[0].airbrake_left = controls.strength("airbrake_left")
		ships[0].airbrake_right = controls.strength("airbrake_right")
		worst = maxf(worst, ships[0].global_position.distance_to(ships[1].global_position))
		fastest = maxf(fastest, ships[0].velocity.length())
		way += ships[0].velocity.length() / 60.0
	print("PARITY %s %s: %s, largest distance between the two %.6f m in %.0f m flown, up to %.0f m/s, wall hits %s" % [track_id, ship_id,
			"OK" if worst < 0.01 else "FAIL", worst, way, fastest, str(hits)])
	get_tree().quit()
