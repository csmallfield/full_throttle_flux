class_name CinematicDirector
extends Node
## Films the race once the player has finished: cuts between the cameras of a
## CinematicCameraRig, mostly on the player's ship and now and then on a close
## fight. Costs nothing before the finish. The results lie over it; WatchPage
## shows it alone.
##
## The rules for a cut:
##   * After a camera mounted on the ship always one that watches from outside.
##   * No kind of camera twice within the last few shots.
##   * Only to a camera that will see the ship for the whole shot: TrackCameras for
##     the scenery, rays along the road ahead for cameras planted on the spot.
##   * Away early when the view stays blocked. A short wipe is fine.

const GROUP := &"cinematic_director"

## The player's own view stays for this long after the line.
const HOLD := 2.0
const SHOT_MIN := 5.0
const SHOT_MAX := 9.0
## Cut away when the ship has been out of sight for this long.
const PATIENCE := 0.6
## Ships closer than this are in a fight.
const FIGHT := 60.0
## How often to leave the player's ship for a fight, or else for any other ship.
const FIGHT_CHANCE := 0.5
const OTHER_CHANCE := 0.15
## The ears are never further from the ship than this, or distant shots are silent.
const EARSHOT := 30.0

enum Kind { MOUNTED, RIDING, OUTSIDE }

## name: [kind, family, how often, shortest shot, longest shot]
const SHOTS := {
	"cockpit": [Kind.MOUNTED, "nose", 0.3, 4.0, 6.0],
	"bumper": [Kind.MOUNTED, "nose", 0.6, 4.0, 7.0],
	"flank": [Kind.MOUNTED, "flank", 1.0, 4.0, 8.0],
	"tail": [Kind.MOUNTED, "tail", 1.0, 4.0, 8.0],
	"fisheye_deck": [Kind.MOUNTED, "fisheye", 0.4, 4.0, 9.0],
	"fisheye_left": [Kind.MOUNTED, "fisheye", 0.4, 4.0, 9.0],
	"fisheye_right": [Kind.MOUNTED, "fisheye", 0.4, 4.0, 9.0],
	"fisheye_top": [Kind.MOUNTED, "fisheye", 0.4, 4.0, 9.0],
	"fisheye_rear_deck": [Kind.MOUNTED, "fisheye", 0.4, 4.0, 9.0],
	"fisheye_rear_left": [Kind.MOUNTED, "fisheye", 0.4, 4.0, 9.0],
	"fisheye_rear_right": [Kind.MOUNTED, "fisheye", 0.4, 4.0, 9.0],
	"fisheye_rear_top": [Kind.MOUNTED, "fisheye", 0.4, 4.0, 9.0],
	"front": [Kind.RIDING, "front", 1.0, 4.0, 8.0],
	"side": [Kind.RIDING, "side", 1.2, 4.0, 9.0],
	"drone": [Kind.RIDING, "drone", 1.2, 4.0, 9.0],
	"lowchase": [Kind.RIDING, "lowchase", 0.8, 4.0, 8.0],
	"orbit": [Kind.RIDING, "orbit", 1.0, 4.0, 9.0],
	"overtake": [Kind.RIDING, "overtake", 1.0, 6.5, 7.0],
	"vertigo": [Kind.RIDING, "vertigo", 0.6, 5.0, 7.8],
	"crashzoom": [Kind.RIDING, "crashzoom", 0.5, 4.0, 4.9],
	"skim": [Kind.RIDING, "skim", 0.25, 4.0, 8.0],
	"skim_right": [Kind.RIDING, "skim", 0.25, 4.0, 8.0],
	"skim_left": [Kind.RIDING, "skim", 0.25, 4.0, 8.0],
	"skim_high": [Kind.RIDING, "skim", 0.25, 4.0, 8.0],
	"heli": [Kind.OUTSIDE, "heli", 0.8, 4.0, 9.0],
	"fixed": [Kind.OUTSIDE, "", 6.0, 3.5, 9.0],
	"crane": [Kind.OUTSIDE, "crane", 0.8, 3.5, 5.0],
	"crossing": [Kind.OUTSIDE, "quick", 0.6, 2.4, 4.0],
	"roadkill": [Kind.OUTSIDE, "quick", 0.6, 2.2, 3.0],
	"whip": [Kind.OUTSIDE, "quick", 0.4, 2.2, 3.0],
}
## Planted afresh for each shot, so they are checked along the road ahead.
const PLANTED: Array[String] = ["crane", "crossing", "roadkill", "whip"]
## Shots before a kind of camera may come back.
const MEMORY := 3
## A tripod spot sees the ship for a few seconds only, so the cut waits for it: when
## the ship comes into view of one, go there this often, if the shot has had its time.
const SPOT_CHANCE := 0.6
const SPOT_AFTER := 4.0

var track: Node3D
var player: ShipController
var spectator: AISpectator

var rig: CinematicCameraRig
var shot := ""
## The ship the viewer asked for, or null: the director chooses.
var wanted: ShipController

var _on := false
var _hold := 0.0
var _left := 0.0
var _shown := 0.0
var _spots_ahead: Array[int] = []
var _blocked := 0.0
var _families: Array[String] = []
var _subject: ShipController
var _shots_on_subject := 0
var _ears: AudioListener3D


static func of(tree: SceneTree) -> CinematicDirector:
	return tree.get_first_node_in_group(GROUP) as CinematicDirector


func _ready() -> void:
	add_to_group(GROUP)
	# After the ships and the rig have moved.
	process_physics_priority = 10
	set_physics_process(false)
	set_process(false)


## The player has crossed the line.
func start() -> void:
	if _on or not is_instance_valid(player) or not is_instance_valid(track):
		return
	_on = true
	_hold = HOLD
	set_physics_process(true)


func is_filming() -> bool:
	return _on and shot != ""


func subject() -> ShipController:
	return _subject


## Cut to another camera now.
func next_camera() -> void:
	if is_filming():
		_cut()


## Follow another ship: `step` places down (+1) or up (-1) the order.
func next_ship(step: int) -> void:
	if not is_filming():
		return
	var ships := _ships()
	if ships.size() < 2:
		return
	wanted = ships[wrapi(ships.find(_subject) + step, 0, ships.size())]
	_cut()


func _physics_process(delta: float) -> void:
	if is_instance_valid(spectator) and spectator._active:
		_step_aside()
		return
	if shot == "":
		_hold -= delta
		if _hold <= 0.0:
			_cut()
		return
	_left -= delta
	_shown += delta
	_blocked = _blocked + delta if not _in_view() else 0.0
	# Not in the first moment: a cut right after a cut looks like a mistake.
	var ends := _shown > 0.5 and (_view_ends() or rig.jumped(shot))
	if _left <= 0.0 or _blocked > PATIENCE or ends or not is_instance_valid(_subject):
		_cut()
	elif _spot_opens() and shot != "fixed" and _shown > maxf(SPOT_AFTER, SHOTS[shot][3]) and randf() < SPOT_CHANCE:
		_cut("fixed")


func _process(_delta: float) -> void:
	if shot == "" or not is_instance_valid(_subject):
		return
	var cam := rig.camera(shot).get_global_transform_interpolated()
	var ship := _subject.get_global_transform_interpolated().origin
	_ears.global_transform = Transform3D(cam.basis, ship + (cam.origin - ship).limit_length(EARSHOT))


## F9 takes the picture; the director carries on when it is switched off.
func _step_aside() -> void:
	if shot == "":
		return
	shot = ""
	_hold = 0.0
	rig.release()
	if spectator.camera is Camera3D:
		(spectator.camera as Camera3D).make_current()
	_ears.clear_current()
	set_process(false)


# --- Cutting --------------------------------------------------------------------

## Is the ship about to pass behind something? The length of a shot is a guess from
## the speed at its start; out of a hairpin the ship gets there sooner.
func _view_ends() -> bool:
	if rig.spots == null or not rig.spots.seen.has(shot) or not rig.on_main_lap():
		return false
	return rig.spots.clear_metres(shot, rig.ship_distance(), TrackCameras.WIPE + 40.0) < 20.0


## Has the ship just come into view of a tripod spot?
func _spot_opens() -> bool:
	if rig.spots == null or not rig.on_main_lap():
		return false
	var opened := false
	var seeing: Array[int] = []
	var at := rig.ship_distance()
	var need: float = maxf(_subject.velocity.length(), 40.0) * SHOTS.fixed[3]
	for i in rig.spots.positions.size():
		if rig.spots.metres_left(i, at) >= need:
			seeing.append(i)
			opened = opened or not i in _spots_ahead
	_spots_ahead = seeing
	return opened


## Cut to `only`, which must see the ship, or to whatever fits.
func _cut(only := "") -> void:
	if rig == null:
		_build()
	var to := _next_subject() if only == "" else _subject
	if to != _subject:
		_subject = to
		_shots_on_subject = 0
		rig.follow(to)
	_shots_on_subject += 1
	rig.start_takes(SHOTS.keys())
	var speed := maxf(_subject.velocity.length(), 40.0)
	var last_kind: int = SHOTS[shot][0] if shot != "" else Kind.MOUNTED
	var picks := {}
	var spare := {}
	for n: String in SHOTS:
		var s: Array = SHOTS[n]
		if n == shot:
			continue
		var clear := _clear_seconds(n, speed)
		if clear < s[3]:
			continue
		if s[0] != Kind.MOUNTED:
			spare[n] = 1.0
		if last_kind == Kind.MOUNTED and s[0] != Kind.OUTSIDE or s[1] in _families:
			continue
		picks[n] = s[2]
	if only in spare:
		picks = {only: 1.0}
	elif picks.is_empty():
		picks = spare if not spare.is_empty() else {"drone": 1.0}
	_go(_weighted(picks), speed)


func _go(to: String, speed: float) -> void:
	shot = to
	var s: Array = SHOTS[to]
	_families.append(s[1] if s[1] != "" else "-")
	if _families.size() > MEMORY:
		_families.pop_front()
	_left = minf(randf_range(maxf(SHOT_MIN, s[3]), SHOT_MAX), minf(s[4], maxf(_clear_seconds(to, speed), s[3])))
	_blocked = 0.0
	_shown = 0.0
	rig.select(to)
	MotionBlurEffect.notify_camera_cut(2)
	_ears.make_current()
	set_process(true)
	_process(0.0)


func _weighted(picks: Dictionary) -> String:
	var sum := 0.0
	for n: String in picks:
		sum += picks[n]
	var at := randf() * sum
	for n: String in picks:
		at -= picks[n]
		if at <= 0.0:
			return n
	return picks.keys()[-1]


## Who the next shot is about.
func _next_subject() -> ShipController:
	if is_instance_valid(wanted):
		return wanted
	if not is_instance_valid(_subject):
		return player
	if _shots_on_subject < 2:
		return _subject
	if _subject != player:
		return player
	var ships := _ships()
	if ships.size() < 2:
		return player
	if randf() < FIGHT_CHANCE:
		var fighting: Array[ShipController] = []
		for a in ships:
			for b in ships:
				if a != b and a != player and a.global_position.distance_to(b.global_position) < FIGHT:
					fighting.append(a)
					break
		if not fighting.is_empty():
			return fighting.pick_random()
	return ships.pick_random() if randf() < OTHER_CHANCE else player


## All ships, in race order.
func _ships() -> Array[ShipController]:
	var out: Array[ShipController] = []
	if RaceManager.is_race_mode():
		for r in RaceManager.get_race_results():
			if is_instance_valid(r.ship) and r.ship is ShipController:
				out.append(r.ship)
	if out.is_empty():
		out.append(player)
	return out


# --- What a camera sees -----------------------------------------------------------

## How long a camera will keep the ship in view if we cut to it now.
func _clear_seconds(n: String, speed: float) -> float:
	var s: Array = SHOTS[n]
	if s[0] == Kind.MOUNTED:
		return s[4]
	if n == "fixed":
		if rig.spots == null or not rig.on_main_lap():
			return 0.0
		var spot: int = rig._state.fixed.spot
		return rig.spots.metres_left(spot, rig.ship_distance()) / speed if spot >= 0 else 0.0
	if n in PLANTED:
		var known := INF
		if rig.spots != null and rig.on_main_lap():
			known = rig.spots.planted_seconds(n, rig.taken_side(n), rig.ship_distance())
		return minf(known, _clear_from(rig.camera(n).global_position, speed, s[4]))
	if not _sees(n):
		return 0.0
	if rig.spots == null or not rig.on_main_lap():
		return s[4]
	return rig.spots.clear_metres(n, rig.ship_distance(), speed * s[4]) / speed


## The same for a camera standing at `from`: looks at the road the ship will take.
func _clear_from(from: Vector3, speed: float, seconds: float) -> float:
	var line := rig.spline
	if line == null or not line.is_valid:
		return 0.0
	var here := line.world_to_spline_offset(_subject.global_position)
	var side := line.calculate_lateral_offset(_subject.global_position, here, true)
	const EVERY := 0.25
	var t := 0.0
	var lost := 0.0
	while t < seconds:
		var at := fposmod(here + speed * t / line.total_length, 1.0)
		var to := line.spline_offset_to_world_with_lateral(at, side, true) + line.get_up_at_offset(at, true) * 2.0
		lost = lost + EVERY if not _clear(from, to) else 0.0
		if lost > PATIENCE:
			return t + EVERY - lost
		t += EVERY
	return seconds


## Can we see the ship at this moment? Mounted cameras need not.
func _in_view() -> bool:
	return SHOTS[shot][0] == Kind.MOUNTED or _sees(shot)


func _sees(n: String) -> bool:
	var cam := rig.camera(n)
	var at := _subject.global_position + _subject.global_basis.y * 0.5
	return cam.is_position_in_frustum(at) and _clear(cam.global_position, at)


func _clear(from: Vector3, to: Vector3) -> bool:
	return track.get_world_3d().direct_space_state.intersect_ray(
			PhysicsRayQueryParameters3D.create(from, to, rig.ground_mask)).is_empty()


func _build() -> void:
	rig = CinematicCameraRig.new()
	rig.name = "CinematicCameraRig"
	rig.spline = TrackSplineHelper.new(track)
	rig.spots = TrackCameras.for_track(AILineTrainer.track_id_for(track), rig.spline)
	add_child(rig)
	_ears = AudioListener3D.new()
	_ears.top_level = true
	_ears.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_ears)
	_ears.clear_current()
