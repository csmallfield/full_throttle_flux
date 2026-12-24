extends Node
## Drops a ship onto a real track from several heights, at 12 spots around the
## lap, and checks that it gets back to hover height. A ship that bottoms out
## has its origin under the road; before _road_above_origin() in ShipController
## the hover ray then missed and the ship lay on the road without hover.
##
##   godot --headless --fixed-fps 60 --path . -s res://tools/dev/hover_drop_probe_boot.gd
##
## Exit code 1 if any ship is stuck. Spots where the ship leaves the road are
## not counted.
##
## Env:
##   HD_TRACK    track scene name (default test_circuit_3_live)
##   HD_PROFILE  ship profile name (default default_racer)
##   HD_SPEED    forward speed at the drop in u/s (default 25)

const HEIGHTS := [1.0, 3.0, 5.0, 8.0, 15.0]
const SPOTS := 12
const TICKS := 180
## Hull resting on the road leaves the origin about 0.1 m below it.
const STUCK_BELOW := 1.0


func _ready() -> void:
	_run.call_deferred()


func _env(key: String, fallback: String) -> String:
	var v := OS.get_environment(key)
	return v if v != "" else fallback


func _run() -> void:
	var track_id := _env("HD_TRACK", "test_circuit_3_live")
	var profile: ShipProfile = load("res://resources/ships/%s.tres" % _env("HD_PROFILE", "default_racer"))
	var speed := float(_env("HD_SPEED", "25"))
	var track: Node = load("res://scenes/tracks/%s.tscn" % track_id).instantiate()
	get_tree().root.add_child(track)
	for i in 4:
		await get_tree().physics_frame
	var helper := TrackSplineHelper.new(track)

	var stuck_total := 0
	var counted_total := 0
	for h: float in HEIGHTS:
		var counted := 0
		var bottomed := 0
		var stuck := 0
		for k in SPOTS:
			var r: Dictionary = await _drop(helper, profile, (k + 0.5) / SPOTS, h, speed)
			if r.is_empty():
				continue
			counted += 1
			bottomed += int(r.bottomed)
			stuck += int(r.stuck)
		stuck_total += stuck
		counted_total += counted
		print("DROP %s +%.0f m: %d drops, %d bottomed out, %d stuck" % [track_id, h, counted, bottomed, stuck])
	var ok := stuck_total == 0 and counted_total > 0
	print("DROP %s: %s" % [track_id, "OK" if ok else "FAILED"])
	get_tree().quit(0 if ok else 1)


## {} when there was no level road to drop on, or the ship left the road.
func _drop(helper: TrackSplineHelper, profile: ShipProfile, offset: float, height: float, speed: float) -> Dictionary:
	if helper.get_up_at_offset(offset, true).y < 0.8:
		return {}
	var s := AILineTrainer.spawn_ship(profile)
	s.ai_controlled = true
	get_tree().root.add_child(s)
	s.global_transform = Transform3D(
			Basis.looking_at(helper.get_tangent_at_offset(offset), Vector3.UP),
			helper.spline_offset_to_world(offset) + Vector3.UP * 6.0)
	await get_tree().physics_frame
	s.settle_on_surface()
	await get_tree().physics_frame
	s.global_position += Vector3.UP * height
	s.velocity = -s.global_basis.z * speed

	var result := {"bottomed": false, "stuck": false}
	for i in TICKS:
		await get_tree().physics_frame
		for c in s.get_slide_collision_count():
			if s.get_slide_collision(c).get_normal().y > 0.5:
				result.bottomed = true
		var above := _height_above_road(s)
		if above == INF:
			result = {}
			break
		result.stuck = above < STUCK_BELOW
	s.queue_free()
	await get_tree().physics_frame
	return result


func _height_above_road(s: ShipController) -> float:
	var q := PhysicsRayQueryParameters3D.create(
			s.global_position + Vector3.UP, s.global_position + Vector3.DOWN * 30.0, 1)
	var hit := s.get_world_3d().direct_space_state.intersect_ray(q)
	return s.global_position.y - (hit.position as Vector3).y if hit else INF
