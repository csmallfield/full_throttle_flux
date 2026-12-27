class_name TrackCameras
extends Resource
## Where cameras work on one track. Made by tools/dev/track_camera_baker.gd, which
## checks every view against the scenery you see: most of that has no collision, so
## the game can't check it while it runs. Bake again after changing a track.

const DIR := "res://resources/track_cameras/"
## Metres of lap per entry in `seen`.
const STEP := 10.0
## Metres of lap per entry in `planted`.
const PLANT_STEP := 50.0
## A camera has a clear view where the ship was seen at least this often (0..255).
const CLEAR := 170
## The view may be lost for this many metres: something wiping past the lens.
const WIPE := 60.0
## A spot still counts this far before its stretch: the measured position of the ship
## wavers a little, and a cut comes right where a stretch begins.
const SLACK := 10.0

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
## For the cameras planted afresh for each shot: how many tenths of a second they keep
## the ship in view when the shot starts here. key() -> one byte per PLANT_STEP,
## 255 = not measured.
@export var planted: Dictionary = {}


## The data for a track, or null if there is none that fits.
static func for_track(track_id: String, spline: TrackSplineHelper) -> TrackCameras:
	var path := DIR + track_id + ".tres"
	if spline == null or not spline.is_valid or not ResourceLoader.exists(path):
		return null
	var data := load(path) as TrackCameras
	if data == null or absf(data.length - spline.total_length) > 1.0:
		push_warning("TrackCameras: %s was made for another version of this track, bake it again" % path)
		return null
	return data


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


static func key(camera: String, side: float) -> String:
	return camera + ("_a" if side > 0.0 else "_b")


## How long a camera planted now keeps the ship in view, INF where nobody measured.
func planted_seconds(camera: String, side: float, distance: float) -> float:
	if not planted.has(key(camera, side)):
		return INF
	var times: PackedByteArray = planted[key(camera, side)]
	var i := int(fposmod(distance, length) / PLANT_STEP)
	var least := mini(times[i % times.size()], times[(i + 1) % times.size()])
	return least / 10.0 if least < 255 else INF


## How far the ship can go from `distance` before a camera that flies along loses
## sight of it, up to `metres`.
func clear_metres(camera: String, distance: float, metres: float) -> float:
	if not seen.has(camera):
		return metres
	var view: PackedByteArray = seen[camera]
	var lost := 0.0
	var gone := 0.0
	while gone < metres:
		if view[int(fposmod(distance + gone, length) / STEP) % view.size()] < CLEAR:
			lost += STEP
			if lost > WIPE:
				return gone + STEP - lost
		else:
			lost = 0.0
		gone += STEP
	return metres
