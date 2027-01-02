class_name TrackCameras
extends Resource
## Where cameras work on one track. Made by tools/dev/track_camera_baker.gd, which
## checks every view against the scenery you see: most of that has no collision, so
## the game can't check it while it runs. Bake again after changing a track.

const DIR := "res://resources/track_cameras/"
## Metres of lap per entry in `seen`.
const STEP := 10.0
## Metres of lap per entry in `room`.
const ROOM_STEP := 5.0
## A camera has a clear view where the ship was seen at least this often (0..255).
const CLEAR := 170
## The view may be lost for this many metres: something wiping past the lens.
const WIPE := 60.0
## A spot still counts this far before its stretch: the measured position of the ship
## wavers a little, and a cut comes right where a stretch begins.
const SLACK := 10.0
## The kamikaze camera flies at this part of the ship's speed, the other way.
const KAMIKAZE_SPEED := 0.35

## Length of the lap this was made for. Another length means the track changed.
@export var length := 0.0
## Spots for a tripod beside the track.
@export var positions: PackedVector3Array
## The stretch of the lap each spot sees: its start and its length in metres.
@export var starts: PackedFloat32Array
@export var lengths: PackedFloat32Array
## For the cameras that fly along: how well each sees the ship around the lap.
## Camera name -> one byte per STEP.
@export var seen: Dictionary = {}
## The free space around the road, every ROOM_STEP: metres to the left of the centre
## line, to the right, and up.
@export var room: PackedVector3Array
## How far the road lies above the centre line at the same places: on steep parts they
## are up to 20 m apart.
@export var road: PackedFloat32Array
## Shots that only work at their own place:
##   camera     roadkill, whip, handheld, crane, crossing or kamikaze
##   from       where the ship is when the shot starts, metres along the lap
##   metres     how far the ship goes during the shot
##   meet       how far it has gone when it passes the camera
##   at, to     where the camera stands, and where it moves to
##   lateral, up, side   for kamikaze: its place across and above the road
@export var takes: Array[Dictionary] = []


## The data for a track, or null if there is none that fits.
static func for_track(track_id: String, spline: TrackSplineHelper) -> TrackCameras:
	if spline == null or not spline.is_valid:
		return null
	var data := load_for(track_id)
	if data == null:
		return null
	if absf(data.length - spline.total_length) > 1.0:
		push_warning("TrackCameras: %s was made for another version of this track, bake it again" % data.resource_path)
		return null
	return data


static func load_for(track_id: String) -> TrackCameras:
	var path := DIR + track_id + ".tres"
	return load(path) as TrackCameras if ResourceLoader.exists(path) else null


## All shots with a place of their own, the tripod spots included, as `takes`.
func all_takes() -> Array[Dictionary]:
	var all := takes.duplicate()
	for i in positions.size():
		all.append({"camera": "fixed", "from": starts[i], "metres": lengths[i], "at": positions[i], "to": positions[i]})
	return all


## Metres the ship has gone since the start of a take, negative shortly before it.
func gone(take: Dictionary, distance: float) -> float:
	return fposmod(distance - take.from + 300.0, length) - 300.0


## Where the camera of a take is when the ship has gone `metres_gone` of it. It depends
## on the ship's way, not on time, so a take looks the same at any speed.
func place(take: Dictionary, metres_gone: float, line: TrackSplineHelper,
		space: PhysicsDirectSpaceState3D, mask: int) -> Vector3:
	var u := clampf(metres_gone / take.metres, 0.0, 1.0)
	match take.camera:
		"kamikaze":
			return on_road(kamikaze_at(take, metres_gone) / line.total_length, take.lateral, take.up, line, space, mask)
		"crane":
			return (take.at as Vector3).lerp(take.to, u * u * (3.0 - 2.0 * u))
		"crossing":
			return (take.at as Vector3).lerp(take.to, u)
	return take.at


## Metres along the lap where a kamikaze camera is.
func kamikaze_at(take: Dictionary, metres_gone: float) -> float:
	var u := clampf(metres_gone, 0.0, take.metres)
	return fposmod(take.from + take.meet + KAMIKAZE_SPEED * (take.meet - u), length)


## A point above the surface of the road.
func on_road(off: float, lateral: float, height: float, line: TrackSplineHelper,
		space: PhysicsDirectSpaceState3D, mask: int) -> Vector3:
	var up := line.get_up_at_offset(off, true).normalized()
	var at := line.spline_offset_to_world_with_lateral(off, lateral, true) + up * road_at(off * length)
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + up * 4.0, at - up * 6.0, mask))
	return (hit.position if hit else at) + up * height


## The free space around the road at a distance: left, right, up.
func room_at(distance: float) -> Vector3:
	var at := fposmod(distance, length) / ROOM_STEP
	var i := int(at) % room.size()
	return room[i].lerp(room[(i + 1) % room.size()], at - floorf(at))


## The height of the road over the centre line at a distance.
func road_at(distance: float) -> float:
	var at := fposmod(distance, length) / ROOM_STEP
	var i := int(at) % road.size()
	return lerpf(road[i], road[(i + 1) % road.size()], at - floorf(at))


## How far the ship at `distance` can still go in view of a spot; negative when the
## spot doesn't see it now.
func metres_left(spot: int, distance: float) -> float:
	return lengths[spot] + SLACK - fposmod(distance - starts[spot] + SLACK, length)


## A random spot that sees the ship for the next `metres`, or failing that the one
## that sees it longest. -1 when none sees it.
func pick(distance: float, metres: float, not_this := -1) -> int:
	var good: Array[int] = []
	var best := -1
	var best_left := 0.0
	for i in positions.size():
		if i == not_this:
			continue
		var left := metres_left(i, distance)
		if left >= metres:
			good.append(i)
		if left > best_left:
			best_left = left
			best = i
	return good.pick_random() if not good.is_empty() else best


## How far the ship can go from `distance` before a camera that flies along loses
## sight of it, up to `metres`.
func clear_metres(camera: String, distance: float, metres: float) -> float:
	if not seen.has(camera):
		return metres
	var view: PackedByteArray = seen[camera]
	var lost := 0.0
	var gone_on := 0.0
	while gone_on < metres:
		if view[int(fposmod(distance + gone_on, length) / STEP) % view.size()] < CLEAR:
			lost += STEP
			if lost > WIPE:
				return gone_on + STEP - lost
		else:
			lost = 0.0
		gone_on += STEP
	return metres
