extends Node
## Finds out where cameras work on a track and writes resources/track_cameras/.
## Races the AI, and checks every view against copies of all the scenery that is
## drawn (most of it has no collision in the game). Needs a window.
##
##   TC_TRACK=test_circuit_3_live godot --path . --windowed --fixed-fps 60 \
##       --disable-vsync -s res://tools/dev/track_camera_baker_boot.gd
##
##   TC_SHOTS=<folder>  also takes three pictures from every spot, to look through
##   TC_KEEP=1          keeps the spots in the file and only measures the rest again
##   TC_DROP=3,12       bakes nothing, only takes these spots out of the file (the
##                      numbers in the names of the pictures)

const L := 1 << 20
const LAPS := 3
const FLYING: Array[String] = ["front", "side", "drone", "lowchase", "orbit", "overtake", "vertigo",
		"crashzoom", "skim", "skim_right", "skim_left", "skim_high", "heli"]
## Takes of planted cameras running at the same time, and how long each is watched.
const CREWS := 12
const TAKE := 300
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
	ResourceSaver.save(data, path)
	print("BAKE %s: %d spots left" % [_track_id, data.positions.size()])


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
	var rig := CinematicCameraRig.new()
	add_child(rig)
	_line = TrackSplineHelper.new(mode.track_instance)
	rig.spline = _line
	rig.follow(_ship)

	var data := TrackCameras.new()
	data.length = _line.total_length
	var path := TrackCameras.DIR + _track_id + ".tres"
	await _fly(rig, data)
	await _plant(data)
	if OS.get_environment("TC_KEEP") != "":
		var old := load(path) as TrackCameras
		data.positions = old.positions
		data.starts = old.starts
		data.lengths = old.lengths
	else:
		_find_spots(data)
	ResourceSaver.save(data, path)
	print("BAKE %s: %d spots, saved" % [_track_id, data.positions.size()])
	if OS.get_environment("TC_SHOTS") != "":
		await _photograph(data)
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


# --- The cameras planted for each shot ----------------------------------------------

## Starts takes all around the lap, on one side of the road and then on the other,
## and times how long each keeps the ship in view.
func _plant(data: TrackCameras) -> void:
	var bins := ceili(data.length / TrackCameras.PLANT_STEP)
	for n in CinematicDirector.PLANTED:
		for side in 2:
			data.planted[TrackCameras.key(n, side * 2 - 1)] = PackedByteArray()
			data.planted[TrackCameras.key(n, side * 2 - 1)].resize(bins)
			data.planted[TrackCameras.key(n, side * 2 - 1)].fill(255)
	var crews: Array[Dictionary] = []
	for i in CREWS:
		var rig := CinematicCameraRig.new()
		add_child(rig)
		rig.spline = _line
		rig.follow(_ship)
		crews.append({"rig": rig, "age": -(i * TAKE) / CREWS})
	var laps := 0
	var last := -1.0
	while laps <= 2:
		await get_tree().physics_frame
		var d := _line.world_to_spline_offset(_ship.global_position) * data.length
		if last >= 0.0 and d < last - data.length * 0.5:
			laps += 1
		last = d
		for c in crews:
			var rig: CinematicCameraRig = c.rig
			if c.age == 0:
				c.bin = mini(int(d / TrackCameras.PLANT_STEP), bins - 1)
				c.side = 1 if laps % 2 == 0 else -1
				c.lost = {}
				rig.start_takes(CinematicDirector.PLANTED, c.side)
			elif c.age > 0 and c.age % 3 == 0:
				for n in CinematicDirector.PLANTED:
					var lost: int = c.lost.get(n, 0)
					if lost < 0:
						continue
					var cam := rig.camera(n)
					var seen := 0
					for p in HULL:
						var to := _ship.global_transform * p
						seen += int(cam.is_position_in_frustum(to) and _open(cam.global_position, to))
					lost = 0 if seen >= 3 and _roomy(cam.global_position, 0.25) else lost + 3
					if lost / 60.0 > CinematicDirector.PATIENCE or c.age >= TAKE - 3:
						var bytes: PackedByteArray = data.planted[TrackCameras.key(n, c.side)]
						bytes[c.bin] = mini(bytes[c.bin], (c.age - lost) * 10 / 60)
						lost = -1
					c.lost[n] = lost
			c.age += 1
			if c.age >= TAKE:
				c.age = 0
	for c in crews:
		c.rig.queue_free()
	var report := PackedStringArray()
	for n: String in data.planted:
		var good := 0
		var known := 0
		for b: int in data.planted[n]:
			known += int(b < 255)
			good += int(b < 255 and b >= 22)
		report.append("%s %d%% of %d" % [n, 100 * good / maxi(known, 1), known])
	print("BAKE %s: %s" % [_track_id, ", ".join(report)])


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
		var now := _clutter(at, (start + k) % count)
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
func _clutter(at: Vector3, i: int) -> int:
	var to := _path[i] - at
	var x := to.normalized().cross(Vector3.UP).normalized()
	var y := x.cross(to.normalized())
	var close := 0
	for across: float in [-12.0, -6.0, 0.0, 6.0, 12.0]:
		for up: float in [-5.5, 0.0, 5.5]:
			if across != 0.0 or up != 0.0:
				close += int(not _open(at, at + (to + x * across + y * up) * 0.75))
	return close


# --- Pictures ---------------------------------------------------------------------------

func _photograph(data: TrackCameras) -> void:
	for l: CanvasLayer in get_tree().root.find_children("*", "CanvasLayer", true, false):
		l.visible = false
	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(cam)
	cam.make_current()
	var todo := {}
	for i in data.positions.size():
		for part in 3:
			todo["%02d_%d" % [i + 1, part]] = [i, [0.1, 0.5, 0.9][part]]
	var limit := 0
	while not todo.is_empty() and limit < 12000:
		limit += 1
		await get_tree().process_frame
		var d := _line.world_to_spline_offset(_ship.global_position) * data.length
		for key: String in todo:
			var i: int = todo[key][0]
			var past := fposmod(d - data.starts[i] - data.lengths[i] * float(todo[key][1]), data.length)
			if past > 15.0:
				continue
			for wait in 2:
				var to := _ship.get_global_transform_interpolated().origin
				cam.global_position = data.positions[i]
				cam.look_at(to)
				cam.fov = clampf(rad_to_deg(2.0 * atan(8.0 / cam.global_position.distance_to(to))), 7.0, 58.0)
				await get_tree().process_frame
			get_viewport().get_texture().get_image().save_png(
					"%s/%s_%s.png" % [OS.get_environment("TC_SHOTS"), _track_id, key])
			todo.erase(key)
			break
	print("BAKE %s: %d pictures missing" % [_track_id, todo.size()])
