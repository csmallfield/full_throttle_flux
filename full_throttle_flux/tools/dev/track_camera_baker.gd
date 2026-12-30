extends Node
## Finds out where cameras work on a track and writes resources/track_cameras/.
## Races the AI, and checks every view against copies of all the scenery that is
## drawn (most of it has no collision in the game). Needs a window.
##
##   TC_TRACK=test_circuit_3_live godot --path . --windowed --fixed-fps 60 \
##       --disable-vsync -s res://tools/dev/track_camera_baker_boot.gd
##
##   TC_SHOTS=<folder>  also takes three pictures of every spot and take, to look through
##   TC_KEEP=1          keeps the spots and takes in the file and measures the rest again
##   TC_DROP=3,t12      bakes nothing, only takes this spot and this take out of the
##                      file (the numbers in the names of the pictures)

const L := 1 << 20
const LAPS := 3
const FLYING: Array[String] = ["front", "side", "drone", "lowchase", "orbit", "overtake", "vertigo",
		"crashzoom", "skim", "skim_right", "skim_left", "skim_high", "heli"]
## The shots looked for at every place of the lap: how many to keep, how long before
## and after the ship passes the camera (least and most seconds), and whether a view
## full of things close by counts against it.
const TAKES := {
	"roadkill": {"keep": 10, "before": [1.3, 2.0], "after": [0.4, 0.8], "clutter": false},
	"kamikaze": {"keep": 10, "before": [1.4, 2.0], "after": [0.6, 1.2], "clutter": false},
	"whip": {"keep": 6, "before": [1.5, 2.2], "after": [0.7, 1.5], "clutter": false},
	"handheld": {"keep": 10, "before": [1.8, 3.0], "after": [1.2, 2.5], "clutter": true},
	"crane": {"keep": 8, "before": [2.2, 2.2], "after": [2.2, 2.2], "clutter": true},
	"crossing": {"keep": 6, "before": [2.4, 2.4], "after": [1.4, 1.4], "clutter": true},
}
## Two takes of the same camera are at least this far apart on the lap.
const TAKE_GAP := 350.0
## Takes of any camera count as well apart from here on.
const SPREAD := 300.0
## Physics ticks between the points of the lap that takes are checked against.
const FINE := 2
const HULL: Array[Vector3] = [Vector3(0, 0.5, 0), Vector3(-1.6, 0.3, 1), Vector3(1.6, 0.3, 1),
		Vector3(0, 0.3, -3), Vector3(0, 0.5, 3.4)]
## Physics ticks between the points of the lap that spots are checked against.
const TICKS := 6
const SPOTS := 30
## Pieces of scenery per physics body: the engine has room for 10,000 bodies.
const PER_BODY := 100

var _bodies: Array[RID] = []
var _shapes := {}
var _space: PhysicsDirectSpaceState3D
var _track_id := OS.get_environment("TC_TRACK")
var _ship: ShipController
var _line: TrackSplineHelper
var _path: Array[Vector3] = []
var _at := PackedFloat32Array()
var _fine: Array[Transform3D] = []
var _fine_at := PackedFloat32Array()


func _ready() -> void:
	if OS.get_environment("TC_DROP") != "":
		_drop(OS.get_environment("TC_DROP").split(","))
		get_tree().quit()
		return
	_run.call_deferred()


func _drop(numbers: PackedStringArray) -> void:
	var path := TrackCameras.DIR + _track_id + ".tres"
	var data := load(path) as TrackCameras
	for i in range(data.positions.size() - 1, -1, -1):
		if str(i + 1) in numbers:
			data.positions.remove_at(i)
			data.starts.remove_at(i)
			data.lengths.remove_at(i)
	for i in range(data.takes.size() - 1, -1, -1):
		if "t%d" % (i + 1) in numbers:
			data.takes.remove_at(i)
	ResourceSaver.save(data, path)
	print("BAKE %s: %d spots and %d takes left" % [_track_id, data.positions.size(), data.takes.size()])


func _run() -> void:
	seed(5)
	GameManager.select_mode("race")
	GameManager.select_track_by_id(_track_id)
	GameManager.select_ship_by_id("tiburon")
	GameManager.select_race_difficulty(2)
	get_tree().change_scene_to_file("res://scenes/race_launcher.tscn")
	while RaceManager.current_state != RaceManager.RaceState.COUNTDOWN:
		await get_tree().process_frame
	var mode: RaceMode = get_tree().current_scene.find_children("*", "RaceMode", true, false)[0]
	_ship = mode.ship_instance
	_space = get_viewport().find_world_3d().direct_space_state
	_copy_scenery(mode.track_instance)
	while _ship.controls_locked:
		await get_tree().process_frame
	mode._hand_player_to_ai()
	mode.director.queue_free()   # the race goes on past the finish here
	_line = TrackSplineHelper.new(mode.track_instance)
	var data := TrackCameras.new()
	data.length = _line.total_length
	await get_tree().physics_frame
	_measure_room(data)
	var rig := CinematicCameraRig.new()
	add_child(rig)
	rig.spline = _line
	rig.spots = data
	rig.follow(_ship)
	var path := TrackCameras.DIR + _track_id + ".tres"
	await _fly(rig, data)
	if OS.get_environment("TC_KEEP") != "":
		var old := load(path) as TrackCameras
		data.positions = old.positions
		data.starts = old.starts
		data.lengths = old.lengths
		data.takes = old.takes
	else:
		_find_spots(data)
		_find_takes(data)
	ResourceSaver.save(data, path)
	print("BAKE %s: %d spots, %d takes, saved" % [_track_id, data.positions.size(), data.takes.size()])
	if OS.get_environment("TC_SHOTS") != "":
		await _photograph(data, rig)
	for b in _bodies:
		PhysicsServer3D.free_rid(b)
	get_tree().quit()


# --- Scenery ----------------------------------------------------------------------

func _copy_scenery(track: Node) -> void:
	var space := get_viewport().find_world_3d().space
	var pieces := 0
	for g: GeometryInstance3D in track.find_children("*", "GeometryInstance3D", true, false):
		var mesh: Mesh = null
		var places: Array[Transform3D] = []
		if g is MeshInstance3D:
			mesh = (g as MeshInstance3D).mesh
			places = [g.global_transform]
		elif g is MultiMeshInstance3D and (g as MultiMeshInstance3D).multimesh:
			var many := (g as MultiMeshInstance3D).multimesh
			mesh = many.mesh
			for i in many.instance_count if many.visible_instance_count < 0 else many.visible_instance_count:
				places.append(g.global_transform * many.get_instance_transform(i))
		if mesh == null or not _is_solid(g, mesh):
			continue
		if not _shapes.has(mesh):
			_shapes[mesh] = mesh.create_trimesh_shape()
			if _shapes[mesh]:
				# Or a camera inside a building sees out through its walls.
				_shapes[mesh].backface_collision = true
		if _shapes[mesh] == null:
			continue
		for x in places:
			if absf(x.basis.determinant()) < 1e-9:
				continue
			if pieces % PER_BODY == 0:
				var b := PhysicsServer3D.body_create()
				PhysicsServer3D.body_set_mode(b, PhysicsServer3D.BODY_MODE_STATIC)
				PhysicsServer3D.body_set_collision_layer(b, L)
				PhysicsServer3D.body_set_collision_mask(b, 0)
				_bodies.append(b)
			PhysicsServer3D.body_add_shape(_bodies[-1], _shapes[mesh].get_rid(), x)
			pieces += 1
	# Into the world only when complete, or every piece rebuilds the whole body.
	for b in _bodies:
		PhysicsServer3D.body_set_space(b, space)
	print("BAKE %s: %d pieces of scenery" % [_track_id, pieces])


func _is_solid(g: GeometryInstance3D, mesh: Mesh) -> bool:
	if g.visibility_range_begin > 0.0 or not g.is_visible_in_tree() or g.transparency > 0.0:
		return false
	for i in mesh.get_surface_count():
		var m := g.material_override
		if m == null and g is MeshInstance3D:
			m = (g as MeshInstance3D).get_active_material(i)
		if m == null:
			m = mesh.surface_get_material(i)
		if m is BaseMaterial3D and (m as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			return false
		if m is ShaderMaterial and (m as ShaderMaterial).shader and "ALPHA" in (m as ShaderMaterial).shader.code:
			return false
	return true


func _open(from: Vector3, to: Vector3) -> bool:
	return _space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, L | 5)).is_empty()


func _roomy(at: Vector3, radius: float) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = SphereShape3D.new()
	q.shape.radius = radius
	q.transform.origin = at
	q.collision_mask = L | 5
	return _space.intersect_shape(q, 1).is_empty()


# --- The space around the road ------------------------------------------------------

func _measure_room(data: TrackCameras) -> void:
	var count := ceili(data.length / TrackCameras.ROOM_STEP)
	var raw: Array[Vector3] = []
	# Follows the surface from the start line on, or a bridge would be taken for it.
	var height_now := 0.0
	data.road.resize(count)
	for i in count:
		var here := i * TrackCameras.ROOM_STEP / data.length
		var over := _line.get_up_at_offset(here, true).normalized()
		var base := _line.spline_offset_to_world(here) + over * height_now
		var hit := _space.intersect_ray(PhysicsRayQueryParameters3D.create(base + over * 4.0, base - over * 6.0, 5))
		if hit:
			height_now += (hit.position - base).dot(over)
		data.road[i] = height_now
	print("BAKE %s: the road is %.1f to %.1f m above the centre line" % [
			_track_id, Array(data.road).min(), Array(data.road).max()])
	for i in count:
		var off := i * TrackCameras.ROOM_STEP / data.length
		var up := _line.get_up_at_offset(off, true).normalized()
		var right := _line.get_tangent_at_offset(off).cross(up).normalized()
		var road := data.on_road(off, 0.0, 0.0, _line, _space, 5)
		var free := Vector3(45.0, 45.0, 45.0)
		for height: float in [1.2, 2.5, 4.5]:
			free.x = minf(free.x, _reach(road + up * height, -right, 45.0))
			free.y = minf(free.y, _reach(road + up * height, right, 45.0))
		for lateral: float in [-0.7, -0.35, 0.0, 0.35, 0.7]:
			var from := road + right * lateral * (free.x if lateral < 0.0 else free.y) + up * 1.5
			free.z = minf(free.z, 1.5 + _reach(from, up, 45.0))
		raw.append(free)
	for i in count:
		var least := raw[i]
		for k in [-1, 1]:
			least = least.min(raw[(i + k + count) % count])
		data.room.append(least)
	var narrow := 0
	var low := 0
	var wide := 0.0
	for free in data.room:
		narrow += int(free.x + free.y < 16.0)
		low += int(free.z < 12.0)
		wide += (free.x + free.y) / count
	print("BAKE %s: road %.0f m wide on average, under 16 m on %d%%, a low roof on %d%% of the lap" % [
			_track_id, wide, 100 * narrow / count, 100 * low / count])


func _reach(from: Vector3, way: Vector3, most: float) -> float:
	var hit := _space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + way * most, L | 5))
	return from.distance_to(hit.position) if hit else most


# --- The cameras that fly along -----------------------------------------------------

func _fly(rig: CinematicCameraRig, data: TrackCameras) -> void:
	var bins := ceili(data.length / TrackCameras.STEP)
	var hits := {}
	var tries := PackedFloat32Array()
	tries.resize(bins)
	for n in FLYING:
		hits[n] = PackedFloat32Array()
		hits[n].resize(bins)
	var laps := 0
	var tick := 0
	var last := -1.0
	while laps <= LAPS:
		await get_tree().physics_frame
		tick += 1
		var d := _line.world_to_spline_offset(_ship.global_position) * data.length
		if last >= 0.0 and d < last - data.length * 0.5:
			laps += 1
			tick = 0
		last = d
		if laps == 0:
			continue
		if laps == LAPS and tick % TICKS == 0:
			_path.append(_ship.global_position)
			_at.append(d)
		if laps == LAPS and tick % FINE == 0:
			_fine.append(_ship.global_transform)
			_fine_at.append(d)
		if laps == LAPS or tick % 3 != 0:
			continue
		var bin := mini(int(d / TrackCameras.STEP), bins - 1)
		tries[bin] += 1.0
		for n in FLYING:
			var cam := rig.camera(n)
			var seen := 0
			for p in HULL:
				var to := _ship.global_transform * p
				seen += int(cam.is_position_in_frustum(to) and _open(cam.global_position, to))
			if seen >= 3 and _roomy(cam.global_position, 0.25):
				hits[n][bin] += 1.0
	var report := PackedStringArray()
	for n in FLYING:
		var bytes := PackedByteArray()
		bytes.resize(bins)
		var before := 1.0
		var clear := 0
		for i in bins:
			if tries[i] > 0.0:
				before = hits[n][i] / tries[i]
			bytes[i] = roundi(before * 255.0)
			clear += int(bytes[i] >= TrackCameras.CLEAR)
		data.seen[n] = bytes
		report.append("%s %d%%" % [n, 100 * clear / bins])
	print("BAKE %s: %s" % [_track_id, ", ".join(report)])


# --- Takes: shots with a place of their own -------------------------------------------

func _find_takes(data: TrackCameras) -> void:
	var count := _fine.size()
	var report := PackedStringArray()
	var all := {}
	for camera: String in TAKES:
		var rules: Dictionary = TAKES[camera]
		var found: Array[Dictionary] = []
		var last := -INF
		for i in count:
			if absf(_fine_at[i] - last) < 12.0:
				continue
			last = _fine_at[i]
			var best := {}
			for take in _ideas(camera, i, data):
				var tried := _try_take(take, i, rules, data)
				if not tried.is_empty() and tried.score > best.get("score", 0.0):
					best = tried
			if not best.is_empty():
				found.append(best)
		all[camera] = found
	# The cameras choose in turns, each the best place that is not where something is
	# already: takes spread over the lap instead of all meeting at its best corners.
	var kept := {}
	var chosen: Array[Dictionary] = []
	for turn in 10:
		for camera: String in TAKES:
			if turn >= int(TAKES[camera].keep):
				continue
			var best := {}
			var best_worth := 0.0
			for take: Dictionary in all[camera]:
				var near := SPREAD
				for k in chosen:
					var gap := absf(_apart(k, take, data.length))
					near = minf(near, gap)
					if k.camera == camera and gap < TAKE_GAP:
						near = -1.0
						break
				if near < 0.0:
					continue
				var worth: float = take.score * (0.15 + 0.85 * near / SPREAD)
				if worth > best_worth:
					best_worth = worth
					best = take
			if not best.is_empty():
				chosen.append(best)
				kept[camera] = kept.get(camera, 0) + 1
	for camera: String in TAKES:
		for take in chosen:
			if take.camera == camera:
				take.erase("score")
				data.takes.append(take)
		report.append("%s %d (of %d places)" % [camera, kept.get(camera, 0), all[camera].size()])
	print("BAKE %s: %s" % [_track_id, ", ".join(report)])


## Metres of lap from where the ship passes one take to where it passes the other.
func _apart(a: Dictionary, b: Dictionary, length: float) -> float:
	return fposmod(a.from + a.meet - b.from - b.meet + length * 0.5, length) - length * 0.5


## Where this camera could stand when the ship passes it at point `i` of the lap.
func _ideas(camera: String, i: int, data: TrackCameras) -> Array[Dictionary]:
	var d := _fine_at[i]
	var off := d / data.length
	var out: Array[Dictionary] = []
	if _line.zone_weight_at_offset(off) > 0.0:
		return out
	var free := data.room_at(d)
	var ship := _line.calculate_lateral_offset(_fine[i].origin, off, true)
	var ahead := _line.get_tangent_at_offset(off)
	var right := ahead.cross(Vector3.UP).normalized()
	var road := data.on_road(off, 0.0, 0.0, _line, _space, 5)
	for side: float in [-1.0, 1.0]:
		var edge := free.y if side > 0.0 else free.x
		match camera:
			"roadkill":
				if absf(ship + side * 1.6) < edge - 1.0:
					out.append({"at": data.on_road(off, ship + side * 1.6, 0.45, _line, _space, 5)})
			"kamikaze":
				if absf(ship + side * 3.0) < edge - 1.5:
					out.append({"lateral": ship + side * 3.0, "up": 1.7, "side": side})
			"whip":
				if absf(side * (edge - 1.3) - ship) > 3.5:
					out.append({"at": data.on_road(off, side * (edge - 1.3), 1.3, _line, _space, 5)})
			"handheld":
				for out_by: float in [3.0, 6.0, 10.0]:
					for up: float in [3.5, 6.0, 9.0]:
						out.append({"at": road + right * side * (edge + out_by) + Vector3.UP * up})
			"crane":
				for out_by: float in [-1.5, 3.0, 8.0]:
					var at := road + right * side * (edge + out_by) + Vector3.UP * (3.0 if out_by < 0.0 else 5.5)
					for back: float in [-12.0, 12.0]:
						out.append({"at": at, "to": at + Vector3.UP * 13.0 + ahead * back})
			"crossing":
				for wide: float in [14.0, 20.0, 28.0]:
					for up: float in [9.0, 13.0]:
						out.append({"at": road - right * side * wide + Vector3.UP * up,
								"to": road + right * side * wide + Vector3.UP * up})
	for take in out:
		take["camera"] = camera
		if take.has("at") and not take.has("to"):
			take["to"] = take.at
	return out


## How long the take sees the ship before and after it passes, or {} if too short.
func _try_take(take: Dictionary, i: int, rules: Dictionary, data: TrackCameras) -> Dictionary:
	var count := _fine.size()
	var per_second := 60.0 / FINE
	var moves: bool = take.camera in ["crane", "crossing"]
	var most_before := int(float(rules.before[1]) * per_second)
	var most_after := int(float(rules.after[1]) * per_second)
	var meet := fposmod(_fine_at[i] - _fine_at[posmod(i - most_before, count)], data.length)
	var after := fposmod(_fine_at[(i + most_after) % count] - _fine_at[i], data.length)
	# The ship was put back on the road here, or the lap is recorded in part.
	if meet > 500.0 or after > 500.0 or meet < 30.0 or after < 10.0:
		return {}
	take["from"] = fposmod(_fine_at[i] - meet, data.length)
	take["meet"] = meet
	take["metres"] = meet + after
	if take.has("at") and not _roomy(take.at, 0.35):
		return {}
	if moves:
		for u: float in [0.25, 0.5, 0.75, 1.0]:
			if not _roomy(data.place(take, take.metres * u, _line, _space, 5), 0.8):
				return {}
	var before_ok := _clear_run(data, take, i, -1, most_before)
	if before_ok < float(rules.before[0]) * per_second:
		return {}
	var after_ok := _clear_run(data, take, i, 1, most_after)
	if after_ok < float(rules.after[0]) * per_second:
		return {}
	var crowd := 0.0
	if rules.clutter:
		for k: int in [-before_ok * 2 / 3, -before_ok / 3, 0, after_ok / 2]:
			var at := data.place(take, meet + _ahead(i, k, data.length), _line, _space, 5)
			crowd += _clutter(at, _fine[posmod(i + k, count)].origin) / 56.0
		if crowd > 0.2:
			return {}
	if not moves:
		var start := fposmod(_fine_at[posmod(i - before_ok, count)], data.length)
		meet = fposmod(_fine_at[i] - start, data.length)
		take.from = start
		take.meet = meet
		take.metres = meet + fposmod(_fine_at[(i + after_ok) % count] - _fine_at[i], data.length)
	var fast := _fine[posmod(i - 5, count)].origin.distance_to(_fine[(i + 5) % count].origin) / 35.0
	take["score"] = (float(before_ok) / most_before + float(after_ok) / most_after) * (1.0 - crowd * 3.0) * clampf(fast, 0.5, 1.2) \
			+ randf() * 0.1
	return take


## Metres the ship goes between point `i` and `k` points later.
func _ahead(i: int, k: int, length: float) -> float:
	var there := fposmod(_fine_at[posmod(i + k, _fine.size())] - _fine_at[i] + length * 0.5, length) - length * 0.5
	return there


## Points of the lap in a row, from the pass on, where the take sees the ship.
func _clear_run(data: TrackCameras, take: Dictionary, i: int, way: int, most: int) -> int:
	var lost := 0
	for k in range(1, most + 1):
		var x := _fine[posmod(i + way * k, _fine.size())]
		var at := data.place(take, take.meet + _ahead(i, way * k, _line.total_length), _line, _space, 5)
		var seen := 0
		for p: Vector3 in [HULL[0], HULL[1], HULL[2]]:
			seen += int(_open(at, x * p))
		if seen >= 2 and (take.camera != "kamikaze" or k % 4 != 0 or _roomy(at, 0.5)):
			lost = 0
		else:
			lost += 1
			if lost > 4:
				return k - lost
	return most - lost


# --- Spots beside the track -----------------------------------------------------------

func _find_spots(data: TrackCameras) -> void:
	var count := _path.size()
	var found: Array[Dictionary] = []
	for i in range(0, count, 2):
		var ahead := (_path[(i + 2) % count] - _path[i]).slide(Vector3.UP).normalized()
		var side := ahead.cross(Vector3.UP)
		for lateral: float in [-75.0, -56.0, -42.0, -32.0, -25.0, 25.0, 32.0, 42.0, 56.0, 75.0]:
			for height: float in [2.5, 6.0, 10.0, 15.0, 22.0, 32.0]:
				var spot := _try_spot(_path[i] + side * lateral + Vector3.UP * height)
				if not spot.is_empty():
					found.append(spot)
	var covered := PackedInt32Array()
	covered.resize(count)
	while data.positions.size() < SPOTS:
		var best := {}
		var best_gain := 6.0
		for s in found:
			var gain := 0.0
			for k: int in s.run:
				gain += [1.0, 0.5, 0.25, 0.0][mini(covered[(s.start + k) % count], 3)]
			gain *= s.quality
			if gain > best_gain and _distance_to_others(data, s.at) > 45.0:
				best_gain = gain
				best = s
		if best.is_empty():
			break
		found.erase(best)
		for k: int in best.run:
			covered[(best.start + k) % count] += 1
		data.positions.append(best.at)
		data.starts.append(_at[best.start])
		data.lengths.append(fposmod(_at[(best.start + best.run - 1) % count] - _at[best.start], data.length))
	var once := 0
	var twice := 0
	for c in covered:
		once += int(c >= 1)
		twice += int(c >= 2)
	print("BAKE %s: %d of the spots tried work; lap covered %d%%, twice %d%%" % [
			_track_id, found.size(), 100 * once / count, 100 * twice / count])


func _distance_to_others(data: TrackCameras, at: Vector3) -> float:
	var least := INF
	for p in data.positions:
		least = minf(least, p.distance_to(at))
	return least


## The longest stretch of the lap a spot sees well, or {} if there is none worth it.
func _try_spot(at: Vector3) -> Dictionary:
	if not _roomy(at, 2.5):
		return {}
	var count := _path.size()
	var nearest := 0
	for i in count:
		if _path[i].distance_squared_to(at) < _path[nearest].distance_squared_to(at):
			nearest = i
	# Looking steeply down shows a ship on a grey floor.
	var down := at - _path[nearest]
	if down.y > down.slide(Vector3.UP).length() * 0.9 or down.length() < 16.0:
		return {}
	var best := 0
	var best_end := 0
	var run := 0
	var missed := 0
	for k in range(-60, 61):
		var i := posmod(nearest + k, count)
		if _shows(at, i):
			run += 1 + missed
			missed = 0
			if run > best:
				best = run
				best_end = k
		else:
			missed += 1
			if missed > 2:
				run = 0
				missed = 0
	if best < 42:
		return {}
	var start := posmod(nearest + best_end - best + 1, count)
	var clutter := 0
	var looks := 0
	for k in range(0, best, 4):
		var now := _clutter(at, _path[(start + k) % count])
		clutter += now
		looks += 14
	if clutter > looks * 0.14:
		return {}
	return {"at": at, "start": start, "run": best, "quality": maxf(1.0 - float(clutter) / looks * 10.0, 0.12)}


## The ship shows from here, also when it runs a little to either side.
func _shows(at: Vector3, i: int) -> bool:
	var to := _path[i] + Vector3.UP * 0.6
	if at.distance_to(to) > 300.0 or not _open(at, to):
		return false
	var side := (_path[(i + 1) % _path.size()] - _path[i]).normalized().cross(Vector3.UP) * 4.0
	return _open(at, to + side) or _open(at, to - side)


## How many of fourteen looks across the picture end on something close to the camera.
func _clutter(at: Vector3, ship: Vector3) -> int:
	var to := ship - at
	var x := to.normalized().cross(Vector3.UP).normalized()
	var y := x.cross(to.normalized())
	var close := 0
	for across: float in [-12.0, -6.0, 0.0, 6.0, 12.0]:
		for up: float in [-5.5, 0.0, 5.5]:
			if across != 0.0 or up != 0.0:
				close += int(not _open(at, at + (to + x * across + y * up) * 0.75))
	return close


# --- Pictures ---------------------------------------------------------------------------

func _photograph(data: TrackCameras, rig: CinematicCameraRig) -> void:
	for l: CanvasLayer in get_tree().root.find_children("*", "CanvasLayer", true, false):
		l.visible = false
	rig.spots = data
	var all: Array[Dictionary] = []
	var names: Array[String] = []
	for i in data.positions.size():
		all.append({"camera": "fixed", "from": data.starts[i], "metres": data.lengths[i], "at": data.positions[i]})
		names.append("%02d_fixed" % (i + 1))
	for i in data.takes.size():
		all.append(data.takes[i])
		names.append("t%02d_%s" % [i + 1, data.takes[i].camera])
	var todo := range(all.size())
	var limit := 0
	while not todo.is_empty() and limit < 90000:
		var d := rig.ship_distance()
		var next := -1
		var least := INF
		for i: int in todo:
			var wait := fposmod(all[i].from - d, data.length)
			if wait < least:
				least = wait
				next = i
		var take := all[next]
		while fposmod(take.from - rig.ship_distance(), data.length) < data.length - 30.0 and limit < 90000:
			limit += 1
			await get_tree().physics_frame
		rig.play(take)
		rig.select("take")
		var parts: Array = [0.1, 0.5, 0.9]
		if take.has("meet"):
			parts = [0.45 * take.meet / take.metres, (take.meet - 14.0) / take.metres, 0.35 + 0.65 * take.meet / take.metres]
		for part in 3:
			while data.gone(take, rig.ship_distance()) < take.metres * parts[part] and limit < 90000:
				limit += 1
				await get_tree().physics_frame
			await get_tree().process_frame
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png(
					"%s/%s_%s_%d.png" % [OS.get_environment("TC_SHOTS"), _track_id, names[next], part])
		todo.erase(next)
	print("BAKE %s: %d spots and takes without pictures" % [_track_id, todo.size()])
