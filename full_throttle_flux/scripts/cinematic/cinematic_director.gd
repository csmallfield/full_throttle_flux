class_name CinematicDirector
extends Node
## Films the race once the player has finished: cuts between the cameras of a
## CinematicCameraRig, mostly on the player's ship and now and then on a close
## fight. Costs nothing before the finish. The results lie over it; WatchPage
## shows it alone.
##
## Two sorts of shot take turns: ATTACHED ones travel with the ship, and SPECTATORS
## stand somewhere along the track (or fly at the ship) and work only at their own
## place. So the director looks ahead: it picks a spectator the ship will reach
## shortly, and the shot before it lasts until the ship is there.
##
## The rules for a cut:
##   * Spectators get SPECTATOR_SHARE of the time.
##   * After a camera mounted on the hull always a spectator.
##   * No kind of camera twice within the last few shots, and the ones not seen for
##     longest are the likeliest.
##   * Only to a camera that will see the ship for the whole shot (TrackCameras).
##   * Away early when the view stays blocked. A short wipe is fine.

const GROUP := &"cinematic_director"

## The player's own view stays for this long after the line.
const HOLD := 2.0
const SHOT_MIN := 4.0
## Cut away when the ship has been out of sight for this long.
const PATIENCE := 0.6
## Ships closer than this are in a fight.
const FIGHT := 60.0
## How often to leave the player's ship for a fight, or else for any other ship.
const FIGHT_CHANCE := 0.5
const OTHER_CHANCE := 0.15
## The ears are never further from the ship than this, or distant shots are silent.
const EARSHOT := 30.0

enum Kind { MOUNTED, RIDING, SPECTATOR }

## name: [kind, family, how often, shortest shot, longest shot]
const SHOTS := {
	"cockpit": [Kind.MOUNTED, "nose", 0.3, 3.5, 5.0],
	"bumper": [Kind.MOUNTED, "nose", 0.5, 3.5, 5.0],
	"flank": [Kind.MOUNTED, "flank", 0.8, 3.5, 6.0],
	"tail": [Kind.MOUNTED, "tail", 0.8, 3.5, 6.0],
	"fisheye_deck": [Kind.MOUNTED, "fisheye", 0.2, 3.5, 6.0],
	"fisheye_left": [Kind.MOUNTED, "fisheye", 0.2, 3.5, 6.0],
	"fisheye_right": [Kind.MOUNTED, "fisheye", 0.2, 3.5, 6.0],
	"fisheye_top": [Kind.MOUNTED, "fisheye", 0.2, 3.5, 6.0],
	"fisheye_rear_deck": [Kind.MOUNTED, "fisheye", 0.2, 3.5, 6.0],
	"fisheye_rear_left": [Kind.MOUNTED, "fisheye", 0.2, 3.5, 6.0],
	"fisheye_rear_right": [Kind.MOUNTED, "fisheye", 0.2, 3.5, 6.0],
	"fisheye_rear_top": [Kind.MOUNTED, "fisheye", 0.2, 3.5, 6.0],
	"front": [Kind.RIDING, "front", 0.8, 3.5, 6.5],
	"side": [Kind.RIDING, "side", 1.0, 3.5, 6.5],
	"drone": [Kind.RIDING, "drone", 1.0, 3.5, 6.5],
	"lowchase": [Kind.RIDING, "lowchase", 0.6, 3.5, 6.0],
	"orbit": [Kind.RIDING, "orbit", 0.8, 3.5, 7.0],
	"overtake": [Kind.RIDING, "overtake", 1.0, 5.0, 8.0],
	"vertigo": [Kind.RIDING, "vertigo", 0.6, 4.0, 7.8],
	"crashzoom": [Kind.RIDING, "crashzoom", 0.5, 3.5, 4.9],
	"skim": [Kind.RIDING, "skim", 0.25, 3.5, 6.0],
	"skim_right": [Kind.RIDING, "skim", 0.25, 3.5, 6.0],
	"skim_left": [Kind.RIDING, "skim", 0.25, 3.5, 6.0],
	"skim_high": [Kind.RIDING, "skim", 0.25, 3.5, 6.0],
	"heli": [Kind.RIDING, "heli", 1.0, 3.5, 7.0],
	# The lengths of these are given by their places; "fixed" may be joined late.
	"fixed": [Kind.SPECTATOR, "", 1.2, 3.5, 7.0],
	"handheld": [Kind.SPECTATOR, "handheld", 1.0, 2.2, 6.0],
	"crane": [Kind.SPECTATOR, "crane", 1.0, 2.2, 6.0],
	"crossing": [Kind.SPECTATOR, "crossing", 1.0, 2.2, 6.0],
	"roadkill": [Kind.SPECTATOR, "roadkill", 1.2, 1.6, 3.5],
	"kamikaze": [Kind.SPECTATOR, "kamikaze", 1.2, 1.6, 4.0],
	"whip": [Kind.SPECTATOR, "whip", 0.7, 1.6, 4.0],
}
## Without TrackCameras for a track these plant themselves and check the road ahead.
const PLANTED: Array[String] = ["crane", "crossing", "roadkill", "whip"]
const SPECTATOR_SHARE := 0.6
## The balance is kept over about this many seconds.
const BALANCE_OVER := 50.0
## Shots before a kind of camera may come back, and before a tripod spot may.
const MEMORY := 3
const SPOT_MEMORY := 6
## A shot may run this much over its longest time to wait for the next spectator.
const WAIT := 1.5
## A take may hand over to the next this long after the ship has gone by.
const PASSED := 1.0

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
## All spectator shots of this track, the one on screen, and the one the next cut
## waits for, with the ship it is about.
var _takes: Array[Dictionary] = []
var _take := {}
var _next := {}
var _next_ship: ShipController
var _shots := 0
var _last_used := {}
var _recent_spots: Array[Dictionary] = []
var _attached_time := 0.0
var _spectator_time := 0.0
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


## The camera that makes the picture.
func camera() -> Camera3D:
	return rig.camera(shot if _take.is_empty() else "take")


func _physics_process(delta: float) -> void:
	if is_instance_valid(spectator) and spectator._active:
		_step_aside()
		return
	if shot == "":
		_hold -= delta
		if _hold <= 0.0:
			_cut()
		return
	if not is_instance_valid(_subject):
		_cut()
		return
	_left -= delta
	_shown += delta
	var fade := exp(-delta / BALANCE_OVER)
	var attached := _is_attached(shot)
	_attached_time = _attached_time * fade + (delta if attached else 0.0)
	_spectator_time = _spectator_time * fade + (0.0 if attached else delta)
	_blocked = _blocked + delta if not _in_view() else 0.0
	if not _next.is_empty() and _reached(_next):
		_cut(_next)
	elif _left <= 0.0 or _blocked > PATIENCE:
		_cut()
	# Not in the first moment: a cut right after a cut looks like a mistake.
	elif _shown > 0.5 and (_view_ends() or _take.is_empty() and rig.jumped(shot)):
		_cut()


func _process(_delta: float) -> void:
	if shot == "" or not is_instance_valid(_subject):
		return
	var cam := camera().get_global_transform_interpolated()
	var ship := _subject.get_global_transform_interpolated().origin
	_ears.global_transform = Transform3D(cam.basis, ship + (cam.origin - ship).limit_length(EARSHOT))


## F9 takes the picture; the director carries on when it is switched off.
func _step_aside() -> void:
	if shot == "":
		return
	shot = ""
	_take = {}
	_next = {}
	_hold = 0.0
	rig.release()
	if spectator.camera is Camera3D:
		(spectator.camera as Camera3D).make_current()
	_ears.clear_current()
	set_process(false)


# --- Cutting --------------------------------------------------------------------

static func _is_attached(n: String) -> bool:
	return SHOTS[n][0] != Kind.SPECTATOR


func _distance(ship: ShipController) -> float:
	return rig.spline.smooth_distance(ship.global_position)


func _speed(ship: ShipController) -> float:
	return maxf(ship.velocity.length(), 40.0)


## Is this shot over, or the ship about to pass behind something?
func _view_ends() -> bool:
	if rig.spots == null or not rig.on_main_lap():
		return not _take.is_empty()
	if not _take.is_empty():
		var gone := rig.spots.gone(_take, rig.ship_distance())
		return gone > _take.metres or gone < -100.0
	if not rig.spots.seen.has(shot):
		return false
	return rig.spots.clear_metres(shot, rig.ship_distance(), TrackCameras.WIPE + 40.0) < 20.0


## Has the ship got to where the planned shot starts?
func _reached(take: Dictionary) -> bool:
	if not is_instance_valid(_next_ship):
		_next = {}
		return false
	var gone := rig.spots.gone(take, _distance(_next_ship))
	return gone >= 0.0 and gone < take.metres * 0.5


## Cut to a planned shot, or to whatever fits now.
func _cut(planned := {}) -> void:
	if rig == null:
		_build()
	var to := _next_ship
	if planned.is_empty():
		to = _next_subject()
	if to != _subject:
		_subject = to
		_shots_on_subject = 0
		rig.follow(to)
	_shots_on_subject += 1
	_shots += 1
	var take: Dictionary = planned
	var due := _spectator_due()
	if take.is_empty() and due:
		take = _open_take()
	if not take.is_empty():
		_go(take.camera, take)
		return
	rig.start_takes(SHOTS.keys().filter(func(n: String) -> bool: return _is_attached(n) or n in PLANTED))
	var speed := _speed(_subject)
	# A mounted camera only when a spectator can take over from it.
	var relieved := _takes.is_empty() or not _ahead(_subject, SHOTS.cockpit[3], SHOTS.cockpit[4] + WAIT).is_empty()
	var after_mounted: bool = shot != "" and SHOTS[shot][0] == Kind.MOUNTED
	var picks := {}
	var spare := {}
	for n: String in SHOTS:
		var s: Array = SHOTS[n]
		if n == shot or not _is_attached(n) and not (_takes.is_empty() and n in PLANTED):
			continue
		if _clear_seconds(n, speed) < s[3]:
			continue
		if s[0] != Kind.MOUNTED:
			spare[n] = _worth(n)
		if after_mounted and s[0] == Kind.MOUNTED or s[1] in _families:
			continue
		if s[0] == Kind.MOUNTED and not relieved:
			continue
		picks[n] = _worth(n)
	if picks.is_empty():
		picks = spare if not spare.is_empty() else {"drone": 1.0}
	_go(_weighted(picks))


## Is it a spectator's turn?
func _spectator_due() -> bool:
	if shot == "" or SHOTS[shot][0] == Kind.MOUNTED:
		return true
	return _spectator_time < (_spectator_time + _attached_time) * SPECTATOR_SHARE


## A camera counts for more the longer it has not been used.
func _worth(n: String) -> float:
	var ago: int = _shots - int(_last_used.get(n, -20))
	return float(SHOTS[n][2]) * clampf(ago / 8.0, 0.1, 2.5)


## Can this shot come now, going by what was on screen lately?
func _is_new(take: Dictionary) -> bool:
	return not take in _recent_spots and not SHOTS[take.camera][1] in _families


## A spectator shot that can start right away: a tripod whose stretch the ship is in,
## or anything that starts just here.
func _open_take() -> Dictionary:
	var at := _distance(_subject)
	var speed := _speed(_subject)
	if _takes.is_empty() or not rig.on_main_lap():
		return {}
	var picks := {}
	for i in _takes.size():
		var take := _takes[i]
		var gone := rig.spots.gone(take, at)
		var late := speed * 0.15 if take.camera != "fixed" else INF
		if gone >= 0.0 and gone < late and (take.metres - gone) / speed >= SHOTS[take.camera][3] and _is_new(take):
			picks[i] = _worth(take.camera)
	return _takes[_weighted(picks)] if not picks.is_empty() else {}


## Until a ship at `at` metres of the lap is where this shot starts.
func _seconds_to(take: Dictionary, at: float, speed: float) -> float:
	var wait := -rig.spots.gone(take, at) / speed
	return wait if wait >= 0.0 else wait + rig.spots.length / speed


## The spectator shots that `ship` gets to between so many seconds from now, as
## index -> worth. A camera with many places is no likelier for it.
func _ahead(ship: ShipController, from: float, to: float) -> Dictionary:
	var picks := {}
	if _takes.is_empty() or not rig.on_main_lap():
		return picks
	var at := _distance(ship)
	var speed := _speed(ship)
	var places := {}
	for i in _takes.size():
		var take := _takes[i]
		var wait := _seconds_to(take, at, speed)
		if wait >= from and wait <= to and _is_new(take):
			picks[i] = _worth(take.camera)
			places[take.camera] = places.get(take.camera, 0) + 1
	for i: int in picks:
		picks[i] /= places[_takes[i].camera]
	return picks


func _go(to: String, take := {}) -> void:
	shot = to
	_take = take
	_next = {}
	var s: Array = SHOTS[to]
	_last_used[to] = _shots
	_families.append(s[1] if s[1] != "" else "-")
	if _families.size() > MEMORY:
		_families.pop_front()
	_blocked = 0.0
	_shown = 0.0
	var speed := _speed(_subject)
	var clear: float
	if take.is_empty():
		clear = maxf(_clear_seconds(to, speed), s[3])
		_left = randf_range(maxf(s[3], minf(SHOT_MIN, s[4])), minf(s[4], maxf(clear, s[3])))
		rig.select(to)
	else:
		if to == "fixed":
			_recent_spots.append(take)
			if _recent_spots.size() > SPOT_MEMORY:
				_recent_spots.pop_front()
		rig.play(take)
		rig.select("take")
		clear = (take.metres - rig.spots.gone(take, _distance(_subject))) / speed
		# Other takes end where the ship is, not after a time.
		_left = randf_range(minf(SHOT_MIN, clear), minf(s[4], clear)) if to == "fixed" else 12.0
	_plan(s, clear)
	MotionBlurEffect.notify_camera_cut(2)
	_ears.make_current()
	set_process(true)
	_process(0.0)


## Looks for a spectator shot to follow the one that has just begun, and has it wait.
func _plan(s: Array, clear: float) -> void:
	if _takes.is_empty():
		return
	var attached: bool = s[0] != Kind.SPECTATOR
	if not attached and not _spectator_due():
		return
	var ship := _next_subject()
	var picks: Dictionary
	if attached:
		picks = _ahead(ship, s[3], minf(s[4] + WAIT, clear))
	elif shot == "fixed":
		picks = _ahead(ship, s[3], minf(s[4], clear))
	else:
		# Any time after the ship has gone by the camera.
		var past: float = (_take.get("meet", 0.0) - rig.spots.gone(_take, _distance(_subject))) / _speed(_subject) + PASSED
		picks = _ahead(ship, clampf(past, s[3], clear - 0.4), clear + 0.1)
	if picks.is_empty():
		return
	var at := _distance(ship)
	var fast := _speed(ship)
	if _spectator_due():
		for i: int in picks:
			picks[i] /= 1.0 + _seconds_to(_takes[i], at, fast)
	_next = _takes[_weighted(picks)]
	_next_ship = ship
	if attached or shot == "fixed":
		# The ship may get there later than its speed now says.
		_left = _seconds_to(_next, at, fast) + 1.0


func _weighted(picks: Dictionary) -> Variant:
	var sum := 0.0
	for n: Variant in picks:
		sum += picks[n]
	var at := randf() * sum
	for n: Variant in picks:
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
	if n in PLANTED:
		return _clear_from(rig.camera(n).global_position, speed, s[4])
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
	var cam := rig.camera(n) if n != shot else camera()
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
	if rig.spots != null:
		_takes = rig.spots.all_takes()
	_ears = AudioListener3D.new()
	_ears.top_level = true
	_ears.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_ears)
	_ears.clear_current()
