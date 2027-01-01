extends Node3D
## What The Drop's storm sounds like: wind that follows the gusts the snow follows, the sea's rumble, and waves that beat on the shore at the
## moment the picture shows it. drop_storm.gd makes one with the storm; when the weather changes it fades out by itself (`leave`).
##
##   wind    four loops of different lengths, each with its own way to follow EnvironmentState.gust, so the whole never repeats
##   surf    the far rumble and the breaking water near by, as loud as the shore around the ears makes them (drop_storm_shore.res)
##   hits    single waves on cliffs and on the road's wall. When one comes, how high it throws and when it clears the wall is worked out as in
##           drop_storm_burst.gdshader: change one, change both
##
## All of it is on the Storm channel, which runs through SFX: one place for how loud the storm is. The sounds are made by
## tools/the_drop/make_storm_sounds.py. Players are made once and stop by themselves while the game is paused, as those of the ships do.

signal wave_hit(at: Vector3, seen: float, starts: float, db: float)       ## For the tools' checks: where, when it's seen and heard (the sea's clock), how loud.

const SeaWaves := preload("res://addons/worldbuilder/water/sea_waves.gd")
const SHORE := "res://scenes/tracks/the_drop/land/sea/drop_storm_shore.res"
const SOUNDS := "res://sounds/the_drop/%s.ogg"
const HIT_SOUNDS := "res://sounds/the_drop/%s.wav"
const BUS := &"Storm"

# How loud, dB: in a lull and in a full gust. The files are about equally loud.
const BODY := Vector2(-25.5, -13.5)
const HOWL := Vector2(-35.0, -17.5)
const WHISTLE := Vector2(-52.0, -19.5)
const SNOW := Vector2(-30.0, -21.0)
const RUSH := Vector2(1.5, 4.0)          ## More of the body and of the snow's hiss at full speed, dB.
const FULL_SPEED := 120.0                ## m/s
const SURF_FAR := Vector2(-15.0, 0.7)    ## At the water's edge, and how many dB it loses for each dB the shore itself gets fainter.
const SURF_NEAR := Vector2(-15.0, 1.8)
const SHORE_CLOSE := -10.8               ## What the shore comes to at the foot of the drop, dB (_listen).

const HITS := 8                          ## The most at once.
const NEAR := Vector3(-11.5, 30.0, 0.32) ## A burst of AS_HIGH metres: dB, metres at which that's so, seconds between two at least.
const FAR := Vector3(-11.0, 110.0, 1.6)  ## At least, and up to FAR_GAPS more.
const FAR_GAPS := 2.5
const CLOSEST := 3.0                     ## dB more than that when it's closer, at most.
const FAR_FROM := 260.0                  ## Metres. Further off there's only a boom left.
const FAINTEST := -27.0                  ## dB at the ears: not worth a player.
const AS_HIGH := 26.0
const AHEAD := 0.6                       ## Seconds a wave is looked at before it hits.
const A_SECOND := 400.0                  ## Waves looked at, at most: about 137 come in, but many at once. What's left comes in the next frame.
const SOUND_MPS := 340.0
const AT_ONCE_M := 45.0                  ## So near by sound and picture come together; further off sound takes its time.
const BEGINS := 0.010                    ## The silence each of these files begins with, s.

const COMES_S := 3.0
const GOES_S := 2.5

# As in drop_storm_burst.gdshader
const LAG: Array[float] = [0.0, 0.16, 0.42, 0.10]
const HIGH: Array[float] = [1.0, 0.72, 0.88, 1.12]
const CLIFF_THROWS := 2.9
const LEAN := 0.9
const G := 9.81
const DRAG := 0.22
const SOLID := 0.85                      ## So high up in a card there's enough water to see.


class Hit:
	var at: Vector3
	var seen: float
	var starts: float
	var throws: float     # how high, metres
	var far: bool
	var db: float
	var loud: float       # at the ears, dB
	var gap: float        # seconds to any other of its kind


var _dice := RandomNumberGenerator.new()      # its own: the AI uses the global one
var _waves: SeaWaves
var _steep: PackedVector4Array
var _tops: PackedFloat32Array
var _shore: Resource
var _when := PackedFloat32Array()      # the part of a wave's period at which each burst begins, in order
var _which := PackedInt32Array()       # its place, times 2, + 1 for the wall's second burst
var _next := -1
var _waiting: Array[Hit] = []          # the loudest first
var _played: Array[Hit] = []

var _loops: Dictionary[StringName, AudioStreamPlayer] = {}
var _near: AudioStreamPlayer3D
var _hits: Array[AudioStreamPlayer3D] = []
var _hit_sounds: Array[AudioStream] = []
var _far_sounds: Array[AudioStream] = []
var _late := 0.0                       # from play() to the ears, s

var _there := 0.0
var _winds_turn := false
var _before := 0.0                     # the last frame's time
var _leaving := false
var _time := 0.0
var _turns := PackedFloat32Array()
var _ears := Vector3.INF
var _speed := 0.0
var _way := Vector3.ZERO               # the ears' velocity
var _shore_at := 0
var _sum := 0.0
var _toward := Vector3.ZERO
var _surf_to := -24.0
var _surf := -24.0
var _surf_way_to := Vector3.FORWARD
var _surf_way := Vector3.FORWARD


func _init(waves: SeaWaves, steep: PackedVector4Array, wall_tops: PackedFloat32Array) -> void:
	name = "StormSound"
	top_level = true
	_dice.randomize()
	_waves = waves
	_steep = steep
	_tops = wall_tops
	_shore = load(SHORE)
	_order()
	for each: StringName in [&"wind_body", &"wind_howl", &"wind_whistle", &"wind_snow", &"surf_far"]:
		var loop := AudioStreamPlayer.new()
		loop.name = each
		loop.stream = load(SOUNDS % each)
		loop.bus = BUS
		loop.volume_db = -80.0
		add_child(loop)
		_loops[each] = loop
	_near = _place(&"surf_near")
	_near.stream = load(SOUNDS % _near.name)
	_near.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
	_near.attenuation_filter_cutoff_hz = 20500.0      # off
	for k in 5:
		_hit_sounds.append(load(HIT_SOUNDS % ("wave_hit_%d" % (k + 1))))
	for k in 3:
		_far_sounds.append(load(HIT_SOUNDS % ("wave_far_%d" % (k + 1))))
	for k in HITS:
		_hits.append(_place("Hit_%d" % k))
	for k in 6:
		_turns.append(_dice.randf() * TAU)


func _place(called: StringName) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.name = called
	player.bus = BUS
	player.volume_db = -80.0
	player.area_mask = 0
	player.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(player)
	return player


func _ready() -> void:
	_late = AudioServer.get_output_latency() + 0.5 / Engine.physics_ticks_per_second + BEGINS
	for each: AudioStreamPlayer in _loops.values():
		each.play(_dice.randf() * each.stream.get_length())
	_near.play(_dice.randf() * _near.stream.get_length())


## The weather is over: fade out beside the storm, which goes at once.
func leave() -> void:
	if _leaving or not is_inside_tree():       # with the level everything goes at once
		return
	_leaving = true
	reparent(get_parent().get_parent())


func _process(delta: float) -> void:
	_there = move_toward(_there, 0.0 if _leaving else 1.0, delta / (GOES_S if _leaving else COMES_S))
	if _leaving and _there <= 0.0:
		queue_free()
		return
	_listen(delta)
	if _ears == Vector3.INF:       # nobody listens yet
		return
	# wind and surf change slowly: they take turns
	_winds_turn = not _winds_turn
	if _winds_turn:
		_blow(delta + _before)
	else:
		_hear_surf(delta + _before)
	_before = delta
	if _leaving:
		for player in _hits:
			player.volume_db -= 30.0 * delta
	else:
		_look_ahead(delta)
		_play_hits(delta)


# --- the ears ---

func _listen(delta: float) -> void:
	var ears: Node3D = get_viewport().get_audio_listener_3d()
	if ears == null:
		ears = get_viewport().get_camera_3d()
	if ears == null:
		return
	var at := ears.global_position
	var moved := (at - _ears) / maxf(delta, 0.001)
	_ears = at
	if moved.length() < 400.0:        # else it was a cut
		_way = _way.lerp(moved, 1.0 - exp(-delta * 8.0))
	_speed = lerpf(_speed, minf(_way.length() / FULL_SPEED, 1.0), 1.0 - exp(-delta * 2.0))


# --- wind ---

# A slow line that never comes the same again within a race, about -1..1.
func _wander(k: int, seconds: float) -> float:
	return 0.6 * sin(_time * TAU / seconds + _turns[k]) + 0.4 * sin(_time * TAU / (seconds * 0.382) + _turns[k] * 2.3)


func _blow(delta: float) -> void:
	_time += delta
	var state := EnvironmentState.find(get_tree())
	var gust := state.gust if state else 0.5
	_set_loop(&"wind_body", lerpf(BODY.x, BODY.y, gust) + RUSH.x * _speed + 1.2 * _wander(0, 7.3), 0.94 + 0.10 * gust)
	_set_loop(&"wind_howl", lerpf(HOWL.x, HOWL.y, smoothstep(0.05, 0.95, gust)) + 2.0 * _wander(1, 11.9), 0.88 + 0.20 * gust + 0.05 * _wander(2, 9.1))
	_set_loop(&"wind_whistle", lerpf(WHISTLE.x, WHISTLE.y, smoothstep(0.35, 1.0, gust)) + 4.0 * _wander(3, 8.3), 0.84 + 0.26 * gust + 0.06 * _wander(4, 5.7))
	_set_loop(&"wind_snow", lerpf(SNOW.x, SNOW.y, gust) + RUSH.y * _speed + 1.5 * _wander(5, 4.9), 0.95 + 0.10 * gust)


func _set_loop(which: StringName, db: float, pitch: float) -> void:
	_loops[which].volume_db = _faded(db)
	_loops[which].pitch_scale = pitch


func _faded(db: float) -> float:
	return db + linear_to_db(maxf(_there * _there, 0.0001))


# --- the sea's rumble ---

## Each piece of the shore sounds by its length and its distance. A few of them each frame, all in a fifth to two fifths of a second.
func _hear_surf(delta: float) -> void:
	var shore: PackedVector3Array = _shore.shore
	for k in mini(16, shore.size()):
		var piece := shore[_shore_at]
		var off := Vector3(piece.x - _ears.x, _waves.level - _ears.y, piece.y - _ears.z)
		var much := piece.z / (off.length_squared() + 900.0)
		_sum += much
		_toward += off.normalized() * much * much
		_shore_at += 1
		if _shore_at == shore.size():
			_surf_to = linear_to_db(_sum) * 0.5 - SHORE_CLOSE       # dB of power
			_surf_way_to = _toward.normalized()
			if _surf_way == Vector3.FORWARD:
				_surf = _surf_to
				_surf_way = _surf_way_to
			_shore_at = 0
			_sum = 0.0
			_toward = Vector3.ZERO
	_surf = lerpf(_surf, _surf_to, 1.0 - exp(-delta * 4.0))
	_surf_way = _surf_way.slerp(_surf_way_to, 1.0 - exp(-delta * 4.0)) if _surf_way.dot(_surf_way_to) > -0.95 else _surf_way_to
	_loops[&"surf_far"].volume_db = _faded(SURF_FAR.x + SURF_FAR.y * minf(_surf, 1.0))
	_near.volume_db = _faded(SURF_NEAR.x + SURF_NEAR.y * minf(_surf, 1.0))
	_near.global_position = _ears + _surf_way * 12.0


# --- single waves ---

# All bursts in the order they begin in within a wave's period.
func _order() -> void:
	var at: Array[float] = [_beat_of(0.25), _beat_of(0.75)]
	var all: Array[Vector2] = []
	for k in _steep.size():
		for part in 2 if _tops[k] > 0.0 else 1:
			all.append(Vector2(fposmod(at[part] - _shore.turns[k], 1.0), k * 2 + part))
	all.sort()
	for each in all:
		_when.append(each.x)
		_which.append(int(each.y))


# Where in its period (turns of sea_angle without its lean) a wave is when its angle is `turn`. Waves are steeper in front, so their angle doesn't run evenly.
static func _beat_of(turn: float) -> float:
	var low := turn - 0.2
	var high := turn + 0.2
	for again in 18:
		var mid := (low + high) * 0.5
		if mid + LEAN / TAU * sin(mid * TAU) < turn:
			low = mid
		else:
			high = mid
	return (low + high) * 0.5


func _look_ahead(delta: float) -> void:
	var beats := (_waves.clock + AHEAD) / SeaWaves.PERIOD
	var now := beats - floorf(beats)
	if _next < 0:
		_next = _when.bsearch(now) % _when.size()
		return
	for again in ceili(delta * A_SECOND):
		# the next one, if the clock has just gone past it
		if fposmod(now - _when[_next], 1.0) > 0.5:
			return
		_consider(_which[_next], (floorf(beats - _when[_next]) + _when[_next]) * SeaWaves.PERIOD)
		_next = (_next + 1) % _when.size()


static func _one_of(p: Vector2, n: float) -> float:
	var n3 := Vector2(fmod(n, 512.0), n) * Vector2(7.0, 3.0)
	var cell := (p * 3.0).floor() + n3
	return SeaWaves._hash(int(cell.x), int(cell.y))


## A wave that begins to beat on a place at `comes` on the sea's clock: how high it throws, when that's seen, and is it worth a sound?
func _consider(which: int, comes: float) -> void:
	@warning_ignore("integer_division")
	var k := which / 2
	var part := 0.5 * (which % 2)
	var foot := Vector2(_steep[k].x, _steep[k].y)
	var ears := _ears + _way * (comes - _waves.clock)
	var away := ears.distance_to(Vector3(foot.x, _waves.level, foot.y))
	var road := _tops[k] > 0.0
	if _faint(FAR.x + 4.0, maxf(away - 200.0, 8.0), FAR.y) < FAINTEST:       # wherever the ears are by then
		return
	var turns: float = comes / SeaWaves.PERIOD
	var beat := Vector2(turns - floorf(turns), fposmod(floorf(turns), SeaWaves.COUNTED))
	var on: float = beat.x + _shore.turns[k]
	var wave := roundf(on + LEAN / TAU * sin(on * TAU) - 0.25 - part) + beat.y
	var own := SeaWaves.noise(foot * (0.050 if road else 0.034) + Vector2(fposmod(wave, 64.0) * 3.7, 1.3))
	own = smoothstep(0.28, 0.72, 1.0 - own if part > 0.25 else own)
	var number := wave + part * 222.0
	var throws: float
	if road:
		throws = _steep[k].w * (0.58 + 0.52 * own)
	else:
		throws = minf(_shore.high[k] * _waves._size(foot, number), _steep[k].w) * (own * 1.35 - 0.12) * CLIFF_THROWS
	if throws < 4.0:
		return
	# when it's seen: as soon as one of its cards has water over the road's wall, or at once on a cliff
	var soonest := INF
	for slot in LAG.size():
		var high := throws * HIGH[slot] * lerpf(0.78, 1.12, _one_of(foot, number + slot * 31.0))
		var starts := LAG[slot] + 0.35 * _one_of(Vector2(foot.y, foot.x), number * 1.7 + slot * 17.0)
		if starts >= soonest:
			continue
		soonest = minf(soonest, starts + _rises(sqrt(2.0 * G * high) * 1.08, _tops[k] + 1.0 if road else 1.5))
	if soonest == INF:
		return
	# the picture's own time runs with the wave's angle
	var hit := Hit.new()
	hit.seen = comes + (_beat_of(0.25 + part + soonest / SeaWaves.PERIOD) - _beat_of(0.25 + part)) * SeaWaves.PERIOD
	hit.at = Vector3(foot.x, _waves.level + minf(throws * 0.4, 12.0), foot.y)
	hit.starts = hit.seen + maxf((_ears + _way * (hit.seen - _waves.clock)).distance_to(hit.at) - AT_ONCE_M, 0.0) / SOUND_MPS
	var ears_then := _ears + _way * (hit.starts - _waves.clock)
	hit.far = ears_then.distance_to(hit.at) > FAR_FROM
	hit.db = (FAR.x if hit.far else NEAR.x) + 20.0 * log(throws / AS_HIGH) / log(10.0)
	hit.throws = throws
	hit.gap = FAR.z + FAR_GAPS * _dice.randf() if hit.far else NEAR.z
	hit.loud = _faint(hit.db, maxf(ears_then.distance_to(hit.at), 8.0), FAR.y if hit.far else NEAR.y)
	if hit.loud >= FAINTEST:
		var at := _waiting.size()
		while at > 0 and _waiting[at - 1].loud < hit.loud:
			at -= 1
		_waiting.insert(at, hit)


# Seconds until water thrown up at `fast` m/s is `high` metres up. INF: never.
static func _rises(fast: float, high: float) -> float:
	var low := 0.0
	var late := minf(log(1.0 + SOLID * fast * DRAG / G) / DRAG, 1.6)       # when it's highest
	if _height(fast, late) < high:
		return INF
	for again in 7:
		var mid := (low + late) * 0.5
		if _height(fast, mid) < high:
			low = mid
		else:
			late = mid
	return late


static func _height(fast: float, t: float) -> float:
	var flown := (1.0 - exp(-DRAG * t)) / DRAG
	return SOLID * fast * flown - G * (t - flown) / DRAG


static func _faint(db: float, away: float, like: float) -> float:
	return db - 20.0 * log(away / like) / log(10.0)


func _play_hits(delta: float) -> void:
	var due := _waves.clock + _late + delta * 0.5
	var any := false
	for hit in _waiting:
		any = any or hit.starts <= due
	if not any:
		return
	_played = _played.filter(func(hit: Hit) -> bool: return hit.starts > _waves.clock - FAR.z - FAR_GAPS)
	# Hundreds of places are hit within a wave's period. Of those that come close together only the loudest is heard.
	var kept: Array[Hit] = []
	var later: Array[Hit] = []
	for hit in _waiting:
		if hit.starts > due:
			later.append(hit)
		if _has_room(hit, kept) and _has_room(hit, _played):
			kept.append(hit)
	for hit in kept:
		if hit.starts <= due:
			_played.append(hit)
			_play(hit)
	_waiting = later


static func _has_room(hit: Hit, others: Array[Hit]) -> bool:
	for other in others:
		if other.far == hit.far and absf(other.starts - hit.starts) < hit.gap:
			return false
	return true


func _play(hit: Hit) -> void:
	var player := _free_player()
	if player == null:
		return
	player.stream = _far_sounds[_dice.randi() % 3] if hit.far else _hit_sounds[_dice.randi() % 5]
	player.unit_size = FAR.y if hit.far else NEAR.y
	player.max_db = clampf(hit.db + CLOSEST, -24.0, 6.0)
	player.attenuation_filter_cutoff_hz = 20500.0 if hit.far else 4000.0
	player.global_position = hit.at
	player.volume_db = hit.db
	player.pitch_scale = clampf(1.12 - 0.004 * hit.throws, 0.94, 1.1) * _dice.randf_range(0.95, 1.05)       # larger ones are deeper
	player.play()
	wave_hit.emit(hit.at, hit.seen, hit.starts, hit.db)


func _free_player() -> AudioStreamPlayer3D:
	var oldest: AudioStreamPlayer3D = null
	for player in _hits:
		if not player.playing:
			return player
		if oldest == null or player.get_playback_position() > oldest.get_playback_position():
			oldest = player
	return oldest if oldest.get_playback_position() > 2.0 else null       # by then it's only drops


## For the tools: what each part is set to now, dB, and how many waves are heard.
func report() -> String:
	var out := PackedStringArray()
	for each: AudioStreamPlayer in _loops.values():
		out.append("%.1f" % each.volume_db)
	out.append("%.1f" % _near.volume_db)
	out.append("%d" % _hits.filter(func(player: AudioStreamPlayer3D) -> bool: return player.playing).size())
	out.append("%.1f" % _surf)
	return ",".join(out)
