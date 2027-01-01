extends RefCounted
## The sea's waves over a map: the table of waves for a weather, and how high the sea is at a place and a time, the same as
## sea_waves.gdshaderinc draws it (that file says how they're made up). StreamedMap.sea_waves() makes one; WaterDrawn moves its clock,
## has the waves drawn into tiles (SeaTiles) and hands the numbers to the sea's material. Plain functions of the map, the weather and the
## time: the same give the same.
##
## The drawn sea has every wave near the camera; further off it leaves out what its mesh is too coarse for. These
## heights have them all.

const WaterSurfaces := preload("res://addons/worldbuilder/water/water_surfaces.gd")

## The squares the waves repeat in. wide: metres (SEA_WIDE), turn: degrees off the wind's way (the swell's off the swell's), waves: their
## longest and shortest, metres, rings: so many lengths, each in WAYS directions. Each wave goes a whole number of times
## across its square and along it, so the square repeats without a seam.
const TILES: Array[Dictionary] = [
	{"wide": 787.0, "turn": 21.0, "waves": [136.0, 62.0]},       # the swell
	{"wide": 1873.0, "turn": -33.0, "waves": [300.0, 90.0]},
	{"wide": 431.0, "turn": 52.0, "waves": [90.0, 21.0]},
	{"wide": 83.0, "turn": -74.0, "waves": [21.0, 2.8]}]
const RINGS := 6
const WAYS := 6
const EACH := RINGS * WAYS      ## Waves in a tile.
const WAVES := EACH * 4
const LOOP_S := 4096.0          ## Every wave comes a whole number of times in this many seconds: after it the sea starts again, without a jump. So phases stay exact for hours.

## The wind's waves by its strength (the first column; between the rows it's mixed). High: metres from trough to crest far out, the mean
## of the highest third. Long: metres, the longest that are high. Coast: how high they come in at an open coast, before the ground lifts them.
## White: the share of the open sea that's breaking at any moment. Lasts: seconds its foam takes to thin to a third. Streaks: 0..1.
## Sharp: times `choppy`. Crowd: how much short waves grow on the crests of longer ones and die in their troughs.
## Lean: how far the highest crests hang forward. Spray: 0..1. Surf: how big the coast's waves are made: they start further out and all their white water
## is the open sea's kind. Surge: metres more than `coast` they come in with at full drama.
const WEATHER: Array[Dictionary] = [
	{"wind": 0.0, "high": 0.0, "long": 15.0, "coast": 0.0, "white": 0.0, "lasts": 1.2, "streaks": 0.0, "sharp": 1.0, "crowd": 0.0, "lean": 0.0, "spray": 0.0, "surf": 0, "surge": 0},
	{"wind": 0.4, "high": 0.65, "long": 28.0, "coast": 0.148, "white": 0.0, "lasts": 1.2, "streaks": 0.0, "sharp": 1.0, "crowd": 0.2, "lean": 0.2, "spray": 0.0, "surf": 0, "surge": 0},
	{"wind": 1.0, "high": 2.8, "long": 85.0, "coast": 0.667, "white": 0.008, "lasts": 1.6, "streaks": 0.15, "sharp": 1.1, "crowd": 0.4, "lean": 0.5, "spray": 0.12, "surf": 0.25, "surge": 0.12},
	{"wind": 2.0, "high": 6.2, "long": 145.0, "coast": 1.288, "white": 0.018, "lasts": 2.0, "streaks": 0.6, "sharp": 1.08, "crowd": 0.42, "lean": 0.8, "spray": 0.5, "surf": 0.5, "surge": 0.7},
	{"wind": 3.0, "high": 12.8, "long": 215.0, "coast": 2.4, "white": 0.028, "lasts": 2.6, "streaks": 1.0, "sharp": 1.05, "crowd": 0.45, "lean": 1.0, "spray": 1.0, "surf": 1.0, "surge": 3.8}]
const STEEPEST := 0.0055        ## The most the waves of one length tilt the sea (its square, for each e-fold of length): steeper ones would break.
const MOST_SQUEEZED := 0.36     ## The most crests are pulled together, root mean square, before short waves crowd onto them. Where it comes to 1 they cross over themselves, which is only to happen where it's white.
const LEAN := 0.09              ## How far a crest as high as the root mean square hangs forward, times that height.
const PERIOD := 8.5             ## Seconds between waves at the coast (SEA_PERIOD).
const SEARCHES := 8             ## The most steps height_at takes to find the water that's at a place.
const COUNTED := 1024           ## They're counted up to this and start again.
const GRAVITY := 9.81
const SHELTER_M := 32.0         ## How far apart the points of the shelter pictures are.

## What the recipe's `water.look.sea` and F1 set. Changing one is a new table: call set_weather again (the setters do).
var swell_m: float = 1.0:            ## The swell's height from trough to crest in a strong breeze, out at sea (the mean of the highest third).
	set(v):
		swell_m = v
		_remake()
var height: float = 1.0:             ## Times the height of the wind's own waves.
	set(v):
		height = v
		_remake()
var choppy: float = 1.35:            ## How far crests are pulled together and sharpened. 0: round ones.
	set(v):
		choppy = v
		_remake()
var foam: float = 1.0:               ## Times how much of the sea is breaking: 0 none.
	set(v):
		foam = v
		_remake()
var foam_lasts: float = 1.0:         ## Times how long their foam lingers.
	set(v):
		foam_lasts = v
		_remake()
var drama: float = 1.0:              ## All that makes a sea wild together: height, sharp and leaning crests, white water, spray. 0: round and tame.
	set(v):
		drama = v
		_remake()
var curls: float = 0.5               ## How many of the waves that could plunge do, 0..1 (SeaCurls). The others spill.
var swell_turn: float = 0.0:         ## Degrees the swell's way is turned off the wind's.
	set(v):
		swell_turn = v
		_remake()
var crossing: float = 0.0:           ## (Full Throttle Flux) 0..1: how far the long waves' ways are spread too. 0: they all go about one way, in long even lines.
	set(v):
		crossing = v
		_own_table = _make_table(v) if v > 0.0 else PackedFloat64Array()
		_remake()
var uneven := Vector2.ZERO:          ## (Full Throttle Flux) 0..1 each: x how unlike each other the coast's waves are, y how much the open sea breaks in some places and not in others. sea_sets in the shader.
	set(v):
		uneven = v
		_remake()

var level: float = 0.0
var clock: float = 0.0               ## Seconds: the time the sea is drawn at.
var place_image: Image               ## RGBAH, a texel for each of the water map's points: see "place" in the shader.
var open_images: Array[Image] = []   ## Two RGBA8: the eight winds' shelter.

var textures: Array[Texture2D] = []  ## make_textures()
var changed: int = 0                 ## Goes up with every new table, for SeaTiles.

var _corner: Vector2
var _step: float
var _side: int
var _places: PackedFloat32Array      # four for each point
var _open: PackedByteArray           # eight for each point of the shelter pictures
var _open_side: int
var _direction := Vector2(1, 0)
var _strength: float = 0.4
var _at: float = NAN                 # the time _now is for
var _now := PackedFloat64Array()     # the waves' phases then
var _kx := PackedFloat64Array()      # 2 pi / length times the way it goes, for each wave
var _kz := PackedFloat64Array()
var _tall := PackedFloat64Array()    # height over the middle, metres
var _lean := PackedFloat64Array()    # how far it moves water sideways, for each metre of height and of _kx
var _order: Array[PackedInt32Array] = []   # for each tile, its waves that are high enough to count
var _turn_c := Vector4.ONE
var _turn_s := Vector4.ZERO
var _tilt := Vector4.ZERO            # how much each tile's waves tilt the sea, squared
var _steep := Vector4.ZERO           # each tile's squeeze, root mean square
var _crowd := Vector4.ZERO           # sea_crowd in the shader
var _breaks := Vector2(9.0, 10.0)    # how far crests are pinched where they start to break, and where they do altogether
var _coast := Vector2.ZERO
var _surf: float = 0.0               # sea_surf in the shader
var _weather: Dictionary[String, float] = {}   # WEATHER at this strength
var _wind_weights := PackedFloat32Array()
var _swell_weights := PackedFloat32Array()


func _init(map: StreamedMap = null) -> void:
	if map == null:      # (Full Throttle Flux) one that gets its places and shelter ready made: see drop_sea_waves.gd
		return
	var water := map.water
	level = WaterSurfaces.sea_level(map)
	_corner = water.corner
	_step = water.step
	_side = water.side
	_places = WaterSurfaces.sea_places(map)
	place_image = Image.create_from_data(_side, _side, false, Image.FORMAT_RGBAF, _places.to_byte_array())
	place_image.convert(Image.FORMAT_RGBAH)
	_make_shelter(water)
	if _dice.is_empty():
		_throw_dice()
	var look: Dictionary = water.look.get("sea", {})
	for key: String in look:
		if key in WaterChecks.SEA:
			set(WaterChecks.SEA_NAMES.get(key, key), float(look[key]))
	_remake()


## The weather, as Wind.apply says it.
func set_weather(direction: Vector2, strength: float) -> void:
	_direction = direction.normalized()
	_strength = clampf(strength, 0.0, 3.0)
	_remake()


## The pictures on the graphics card, once: the places, then the two of shelter. Any thread.
func make_textures() -> void:
	if textures.is_empty():
		for image: Image in [place_image, open_images[0], open_images[1]]:
			textures.append(ImageTexture.create_from_image(image))


## Open water upwind, made soft: waves bend and spread into the shelter of a headland, so there's no line. The sea's points
## only, averaged over about 100 m, SHELTER_M apart; land takes its neighbours'.
func _make_shelter(water: WaterMap) -> void:
	var n := water.open_side()
	_open_side = roundi((n - 1) * water.step * WaterMap.OPEN_EVERY / SHELTER_M) + 1
	var sea := 0
	for k in water.bodies.size():
		if water.bodies[k].get("kind") == WaterMap.SEA:
			sea = k
	var sums := PackedFloat32Array()     # nine for each coarse point: how much sea, and the eight winds
	sums.resize(_open_side * _open_side * 9)
	var every := (n - 1.0) / (_open_side - 1)
	for j in n:
		for i in n:
			if water.body[(j * water.side + i) * WaterMap.OPEN_EVERY] != sea:
				continue
			var to := (roundi(j / every) * _open_side + roundi(i / every)) * 9
			var from := (j * n + i) * 8
			sums[to] += 1.0
			for wind in 8:
				sums[to + 1 + wind] += water.open[from + wind]
	for along: int in [1, _open_side, 1, _open_side]:     # two softening walks each way
		var before := sums.duplicate()
		for j in _open_side:
			for i in _open_side:
				var a := j * _open_side + i
				var at := i if along == 1 else j
				for other: int in [a - along if at > 0 else a, a + along if at < _open_side - 1 else a]:
					for k in 9:
						sums[a * 9 + k] += before[other * 9 + k]
	_open.resize(_open_side * _open_side * 8)
	for again in 4:    # land takes what its neighbours have, so that nothing is mixed with it along the shore
		var before := sums.duplicate()
		for j in _open_side:
			for i in _open_side:
				var a := (j * _open_side + i) * 9
				if before[a] > 0.0:
					continue
				for z in range(maxi(j - 1, 0), mini(j + 2, _open_side)):
					for x in range(maxi(i - 1, 0), mini(i + 2, _open_side)):
						for k in 9:
							sums[a + k] += before[(z * _open_side + x) * 9 + k]
	for a in _open_side * _open_side:
		for wind in 8:
			_open[a * 8 + wind] = roundi(sums[a * 9 + 1 + wind] / maxf(sums[a * 9], 1.0))
	for half in 2:
		var bytes := PackedByteArray()
		bytes.resize(_open_side * _open_side * 4)
		for a in _open_side * _open_side:
			for k in 4:
				bytes[a * 4 + k] = _open[a * 8 + half * 4 + k]
		open_images.append(Image.create_from_data(_open_side, _open_side, false, Image.FORMAT_RGBA8, bytes))


var _own_table := PackedFloat64Array()       # with `crossing`: this sea's own
static var _table := PackedFloat64Array()   # for each wave: how often it crosses its tile each way, its phase (turns), how often it comes in LOOP_S, its length and how much of the spectrum it stands for


## The waves there are, whatever the weather: lengths spread evenly over each tile's, directions round the wind's, close to it for the long ones
## (long ones that cross make a weave, seen from a mountain) and wide for the short.
static func table() -> PackedFloat64Array:
	if _table.is_empty():
		_table = _make_table(0.0)
	return _table


func _waves() -> PackedFloat64Array:
	return table() if _own_table.is_empty() else _own_table


static func _make_table(crosses: float) -> PackedFloat64Array:
	var made := PackedFloat64Array()
	for tile in TILES.size():
		var about := TILES[tile]
		var wide: float = about.wide
		var ratio := log(float(about.waves[0]) / float(about.waves[1])) / RINGS
		var taken: Dictionary[Vector2i, bool] = {}
		for ring in RINGS:
			for way in WAYS:
				var k := ring * WAYS + way
				var dice := func(n: int) -> float: return Hash64.channel(9, "sea_wave", Vector2i(tile, 0), k, n)
				var long: float = float(about.waves[0]) * exp(-ratio * (ring + dice.call(0)))
				var spread := deg_to_rad(lerpf(13.0, 40.0, crosses) if tile == 0 else lerpf(58.0, lerpf(8.0, 36.0, crosses), smoothstep(log(5.0), log(170.0), log(long))))
				var part: float = (way + 0.1 + 0.8 * dice.call(1)) / WAYS
				var angle := clampf(spread * 0.6 * log(part / (1.0 - part)), -1.5, 1.5) - deg_to_rad(about.turn)
				var best := Vector2i.ZERO
				var off := INF
				var want := Vector2.from_angle(angle) * wide / long
				for z in range(-2, 3):       # the nearest that isn't taken
					for x in range(-2, 3):
						var each := Vector2i(want.round()) + Vector2i(x, z)
						if each != Vector2i.ZERO and not taken.has(each) and want.distance_squared_to(each) < off:
							off = want.distance_squared_to(each)
							best = each
				taken[best] = true
				var is_long := wide / Vector2(best).length()
				made.append_array([best.x, best.y, dice.call(2), roundf(sqrt(GRAVITY * TAU / is_long) * LOOP_S / TAU), is_long, ratio / WAYS])
	return made


## The heights for this weather. The wind's waves have the usual spectrum (Pierson and Moskowitz 1964), except that the short ones are never
## steeper than they get before they break: high seas are high by their long waves.
func _remake() -> void:
	if _places.is_empty():
		return
	var waves := _waves()
	var row := 1
	while row < WEATHER.size() - 1 and _strength > float(WEATHER[row].wind):
		row += 1
	var share := inverse_lerp(WEATHER[row - 1].wind, WEATHER[row].wind, _strength)
	for key: String in WEATHER[0]:
		_weather[key] = lerpf(WEATHER[row - 1][key], WEATHER[row][key], share)
	var wind := _direction.angle()
	var swell := wind + deg_to_rad(swell_turn)
	var swell_high := swell_m * (0.45 + 0.55 * minf(_strength, 2.0))
	var high := float(_weather.high) * lerpf(0.65, 1.0, drama)
	_kx.resize(WAVES)
	_kz.resize(WAVES)
	_tall.resize(WAVES)
	_lean.resize(WAVES)
	_order.clear()
	# how high each is: the swell about 100 m long, the wind's by the spectrum, made to come to the height the weather says
	var peak := TAU / float(_weather.long)
	var wanted := pow(high / 4.0, 2.0)
	var most := 1.0
	var least := 0.0
	for again in 14:
		var strong := (most + least) * 0.5
		var sum := 0.0
		for i in range(EACH, WAVES):
			var k := TAU / waves[i * 6 + 4]
			var slope := strong * 0.2 * exp(-1.25 * pow(peak / k, 2.0))
			slope = slope * STEEPEST / (slope + STEEPEST) if k > peak * 1.3 else slope
			var energy := slope / (k * k) * waves[i * 6 + 5]
			sum += energy
			_tall[i] = sqrt(2.0 * energy) * height
		if sum > wanted:
			most = strong
		else:
			least = strong
	var rolled := 0.0
	for i in EACH:
		_tall[i] = exp(-pow(log(waves[i * 6 + 4] / 97.0) / 0.3, 2.0) * 0.5)
		rolled += _tall[i] * _tall[i] * 0.5
	for i in EACH:
		_tall[i] *= swell_high * 0.25 / sqrt(rolled)
	_steep = Vector4.ZERO
	for tile in 4:
		var angle := deg_to_rad(TILES[tile].turn) + (swell if tile == 0 else wind)
		var c := cos(angle)
		var s := sin(angle)
		_turn_c[tile] = c
		_turn_s[tile] = s
		var one := TAU / float(TILES[tile].wide)
		var order := PackedInt32Array()
		for i in range(tile * EACH, (tile + 1) * EACH):
			var m := waves[i * 6]
			var n := waves[i * 6 + 1]
			_kx[i] = one * (c * m - s * n)
			_kz[i] = one * (s * m + c * n)
			_steep[tile] += pow(_tall[i] * TAU / waves[i * 6 + 4], 2.0) * 0.5
			if _tall[i] > 0.0004:
				order.append(i)
		_order.append(order)
		_steep[tile] = sqrt(_steep[tile])
	var lean := minf(choppy * float(_weather.sharp) * lerpf(0.6, 1.0, drama), MOST_SQUEEZED / maxf(_steep.length(), 1e-4))
	var tilt := _steep
	_steep *= lean
	for i in WAVES:
		_lean[i] = lean * waves[i * 6 + 4] / TAU
	_tilt = Vector4(tilt.x * tilt.x, tilt.y * tilt.y, tilt.z * tilt.z, tilt.w * tilt.w)
	_coast = Vector2(swell_high, (float(_weather.coast) + float(_weather.surge) * drama) * height)
	_surf = float(_weather.surf) * drama * minf(height, 1.0)
	var long_ones := _up(0, EACH * 2)
	var all := sqrt(long_ones * long_ones + pow(_up(EACH * 2, EACH * 3), 2.0))
	_crowd = Vector4(1.0 / maxf(long_ones, 1e-3), 1.0 / maxf(all, 1e-3), float(_weather.crowd) * drama, LEAN * all * float(_weather.lean) * drama)
	_breaks = _when_breaking(float(_weather.white) * foam * drama)
	_at = NAN
	changed += 1
	_wind_weights = _weights(_direction.angle())
	_swell_weights = _weights(swell)


## The waves as SeaTiles' shader takes them, eight numbers each.
func for_tiles() -> PackedFloat32Array:
	var waves := _waves()
	var out := PackedFloat32Array()
	for i in WAVES:
		out.append_array([waves[i * 6], waves[i * 6 + 1], waves[i * 6 + 2], waves[i * 6 + 3], _kx[i], _kz[i], _tall[i], _lean[i]])
	return out


# How high some of the waves are together, root mean square.
func _up(from: int, to: int) -> float:
	var sum := 0.0
	for i in range(from, to):
		sum += _tall[i] * _tall[i] * 0.5
	return sqrt(sum)


const _TRIES := 480
static var _dice := PackedFloat64Array()      # twelve for each try, spread as a bell


static func _throw_dice() -> void:
	var out := PackedFloat64Array()
	for k in _TRIES * 6:
		var far := sqrt(-2.0 * log(1.0 - Hash64.channel(3, "sea_dice", Vector2i.ZERO, k, 0)))
		var turn := Hash64.channel(3, "sea_dice", Vector2i.ZERO, k, 1) * TAU
		out.append(far * cos(turn))
		out.append(far * sin(turn))
	_dice = out


## How far a crest has to be pinched to break, so that `share` of the open sea does at any moment: Tessendorf's way, who picks how white the
## sea is to be and asks how pinched the most pinched part of that size is. What waves add up to at one place is a set of bell-spread numbers
## that hang together, so a few hundred throws of the dice stand for the whole sea. Most of them are thrown near high crests, and count for less.
func _when_breaking(share: float) -> Vector2:
	if share < 1e-5:
		return Vector2(9.0, 10.0)
	# for the long waves and for the middling ones: how height, squeeze along x and z and across hang together, and the slopes
	var tied: Array[PackedFloat64Array] = []
	for part: Array in [[0, EACH * 2], [EACH * 2, EACH * 3]]:
		var c := PackedFloat64Array()
		c.resize(13)
		for i in range(part[0], part[1]):
			var a := _tall[i] * sqrt(0.5)
			var row: Array[float] = [a, -_lean[i] * _kx[i] * _kx[i] * a, -_lean[i] * _kz[i] * _kz[i] * a, -_lean[i] * _kx[i] * _kz[i] * a]
			var n := 0
			for p in 4:
				for q in p + 1:
					c[n] += row[p] * row[q]
					n += 1
			c[10] += _kx[i] * _kx[i] * a * a
			c[11] += _kx[i] * _kz[i] * a * a
			c[12] += _kz[i] * _kz[i] * a * a
		tied.append(_root(c))
	var a := tied[0]
	var b := tied[1]
	const PUSH := 1.6
	var pinched: Array[Vector2] = []      # how far, and how much this try counts
	var all := 0.0
	for k in _TRIES:
		var d := k * 12
		var d0 := _dice[d] + PUSH         # toward high water
		var high := a[0] * d0
		var xx := a[1] * d0 + a[2] * _dice[d + 1]
		var zz := a[3] * d0 + a[4] * _dice[d + 1] + a[5] * _dice[d + 2]
		var xz := a[6] * d0 + a[7] * _dice[d + 1] + a[8] * _dice[d + 2] + a[9] * _dice[d + 3]
		var grown := _crowded(high, _crowd.x)
		var e0 := _dice[d + 4] + PUSH
		high += grown * b[0] * e0
		xx += grown * (b[1] * e0 + b[2] * _dice[d + 5])
		zz += grown * (b[3] * e0 + b[4] * _dice[d + 5] + b[5] * _dice[d + 6])
		xz += grown * (b[6] * e0 + b[7] * _dice[d + 5] + b[8] * _dice[d + 6] + b[9] * _dice[d + 7])
		var rise := Vector2(a[10] * _dice[d + 8] + grown * b[10] * _dice[d + 10],
				a[11] * _dice[d + 8] + a[12] * _dice[d + 9] + grown * (b[11] * _dice[d + 10] + b[12] * _dice[d + 11]))
		var counts := exp(-PUSH * (d0 + e0) + PUSH * PUSH)
		pinched.append(Vector2(_pinched(Vector3(xx, zz, xz), rise, high), counts))
		all += counts
	pinched.sort_custom(func(p: Vector2, q: Vector2) -> bool: return p.x > q.x)
	var out := Vector2(-1.0, pinched[0].x)
	var sum := 0.0
	for each in pinched:
		sum += each.y / all
		if sum < share * 0.45:
			out.y = each.x
		if sum > share * 1.8:
			out.x = each.x
			break
	return Vector2(maxf(out.x, 0.05), maxf(out.y, out.x + 0.02))


# The lower half of the square root (Cholesky) of a 4 x 4 and a 2 x 2 table, whose lower halves are given row by row.
static func _root(c: PackedFloat64Array) -> PackedFloat64Array:
	var out := c.duplicate()
	for table: Vector2i in [Vector2i(0, 4), Vector2i(10, 2)]:
		for p in table.y:
			for q in p + 1:
				@warning_ignore("integer_division")
				var at := table.x + p * (p + 1) / 2
				@warning_ignore("integer_division")
				var other := table.x + q * (q + 1) / 2
				var sum := out[at + q]
				for k in q:
					sum -= out[at + k] * out[other + k]
				out[at + q] = sqrt(maxf(sum, 1e-12)) if p == q else sum / out[other + q]
	return out


## How much of the far sea is breaking and how much is white altogether, about, for what's too far off to be drawn: as sea_foam in the shader.
func foam_far() -> Vector4:
	var share := float(_weather.white) * foam * drama
	return Vector4(share, share * 3.0, minf(share * 5.0, 0.4), 0.5)


## How much spray flies off breaking crests, 1: a storm's.
func spray() -> float:
	return float(_weather.spray) * drama * minf(foam, 1.5)


## How big the coast's surf is: 0 a quiet day's, 1 a storm's.
func surf() -> float:
	return _surf


func strength() -> float:
	return _strength


## Which way the foam drifts, times the wind's strength.
func foam_way() -> Vector2:
	return _direction * _strength


## What the foam's shader (SeaTiles.BREAK_GLSL and FOAM_GLSL) needs, in its own order.
func for_foam() -> Array[Vector4]:
	var w := _wind_weights
	var s := _swell_weights
	var open_step := _step * (_side - 1) / (_open_side - 1)
	return [Vector4(_corner.x - _step * 0.5, _corner.y - _step * 0.5, _step * _side, 0.0), Vector4(_corner.x - open_step * 0.5, _corner.y - open_step * 0.5, open_step * _open_side, 0.0),
			Vector4(w[0], w[1], w[2], w[3]), Vector4(w[4], w[5], w[6], w[7]), Vector4(s[0], s[1], s[2], s[3]), Vector4(s[4], s[5], s[6], s[7]),
			_turn_c, _turn_s, Vector4(_breaks.x, _breaks.y, float(_weather.lasts) * foam_lasts, minf(_crowd.y, 9.0)), _steep, _crowd, Vector4(_direction.x, _direction.y, _weather.streaks, _surf), Vector4(_coast.x, _coast.y, uneven.x, uneven.y)]


## How much each of the eight winds of WaterMap.open counts for one blowing toward `angle`.
static func _weights(angle: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(8)
	var turn := fposmod(angle / (PI / 4.0), 8.0)
	out[int(turn) & 7] = 1.0 - (turn - floorf(turn))
	out[(int(turn) + 1) & 7] = turn - floorf(turn)
	return out


## What doesn't change with time, for the sea's material.
func push_weather(to: ShaderMaterial) -> void:
	to.set_shader_parameter(&"sea_turn_c", _turn_c)
	to.set_shader_parameter(&"sea_turn_s", _turn_s)
	to.set_shader_parameter(&"sea_streaks", _weather.streaks)
	to.set_shader_parameter(&"sea_foam_far", foam_far())
	to.set_shader_parameter(&"sea_tilt", _tilt)
	to.set_shader_parameter(&"sea_crowd", _crowd)
	to.set_shader_parameter(&"sea_way", _direction)
	to.set_shader_parameter(&"sea_breaks", _breaks)
	to.set_shader_parameter(&"sea_usual", _steep)
	to.set_shader_parameter(&"sea_coast", _coast)
	to.set_shader_parameter(&"sea_surf", _surf)
	to.set_shader_parameter(&"sea_sets", uneven)
	_push_shelter(to)
	push_time(to)


func _push_shelter(to: ShaderMaterial) -> void:
	for pair: Array in [[&"sea_wind_a", _wind_weights, 0], [&"sea_wind_b", _wind_weights, 4], [&"sea_swell_a", _swell_weights, 0], [&"sea_swell_b", _swell_weights, 4]]:
		to.set_shader_parameter(pair[0], Vector4(pair[1][pair[2]], pair[1][pair[2] + 1], pair[1][pair[2] + 2], pair[1][pair[2] + 3]))


## Where the coast's waves are now (at `clock`). Worked out here in doubles, so the sea doesn't get rough edges after hours.
func push_time(to: ShaderMaterial) -> void:
	to.set_shader_parameter(&"sea_beat", beat_at(clock))


## The same for anything else the sea's shore shows on (the ground: sea_coast.gdshaderinc).
func push_coast(to: ShaderMaterial) -> void:
	to.set_shader_parameter(&"sea_coast", _coast)
	to.set_shader_parameter(&"sea_surf", _surf)
	_push_shelter(to)
	to.set_shader_parameter(&"sea_beat", beat_at(clock))


## The part of LOOP_S that has gone by.
static func part_at(time: float) -> float:
	return fposmod(time, LOOP_S) / LOOP_S


func _set_now(time: float) -> void:
	if time == _at:
		return
	_at = time
	var waves := _waves()
	var part := part_at(time)
	_now.resize(WAVES)
	for i in WAVES:
		_now[i] = fposmod(waves[i * 6 + 2] - waves[i * 6 + 3] * part, 1.0) * TAU


static func beat_at(time: float) -> Vector2:
	var beats := time / PERIOD
	return Vector2(beats - floorf(beats), fposmod(floorf(beats), COUNTED))


# === the same as in the shader ===

## The sea's height at a place, metres in the world, at `time` (the drawn sea's is `clock`). Only where there's sea: on dry land far from it
## the answer means nothing. About 0.18 ms. From one thread only: the waves at the last time asked for are kept.
func height_at(xz: Vector2, time: float = clock) -> float:
	_set_now(time)
	var beat := beat_at(time)
	var place := place_at(xz)
	var shelter := shelter_at(xz)
	# Waves move water sideways too: find the place at rest that ends up here. Each step also learns how much the sideways way changes
	# from place to place (Broyden's way), without which it would never settle on sharp crests. Where a crest has folded over itself three places
	# end up here, and it takes the one it finds: the white water hides which.
	var rest := xz
	var lift := _lift(rest, place, shelter, beat, 3)
	var off := Vector2(lift.x, lift.z)
	var best := INF
	var up := lift.y
	var along := Vector2.RIGHT     # what undoes a metre of x and of z
	var across := Vector2.DOWN
	for again in SEARCHES:
		var step := -(along * off.x + across * off.y).limit_length(12.0)
		rest += step
		if again < 2:
			place = place_at(rest)
			shelter = shelter_at(rest)
		lift = _lift(rest, place, shelter, beat, 4)
		var now := rest + Vector2(lift.x, lift.z) - xz
		var miss := now.length_squared()
		if miss < best:
			best = miss
			up = lift.y
		if miss < 4e-4:
			break
		var change := now - off
		var undone := along * change.x + across * change.y
		var down := step.dot(undone)
		if absf(down) > 0.1 * step.length_squared():
			var turn := (step - undone) / down
			var by := Vector2(step.dot(along), step.dot(across))
			along += turn * by.x
			across += turn * by.y
		off = now
	return level + up


## How far the waves move the water that's at `xz` when the sea is flat.
func lift_at(xz: Vector2, time: float = clock) -> Vector3:
	_set_now(time)
	return _lift(xz, place_at(xz), shelter_at(xz), beat_at(time), 4)


# `tiles`: only so many of them.
func _lift(xz: Vector2, place: Vector4, shelter: Vector2, beat: Vector2, tiles: int) -> Vector3:
	var shares := shares_at(place, shelter, _surf)
	var x := 0.0
	var y := 0.0
	var z := 0.0
	var px: float = xz.x
	var pz: float = xz.y
	var kxs := _kx      # faster than asking the object each time
	var kzs := _kz
	var talls := _tall
	var leans := _lean
	var phases := _now
	for tile in tiles:
		var share := shares[tile]
		if tile > 1:
			share *= _crowded(y, _crowd.x if tile == 2 else _crowd.y)
		if share < 1e-4:
			continue
		for i in _order[tile]:
			var kx := kxs[i]
			var kz := kzs[i]
			var angle := kx * px + kz * pz + phases[i]
			var tall := talls[i] * share
			var side := sin(angle) * tall * leans[i]
			x -= kx * side
			z -= kz * side
			y += tall * cos(angle)
	var over := _leaned(y)
	var lift := Vector3(x + _direction.x * over, y, z + _direction.y * over)
	# the coast
	var inshore := _inshore(place.y, _surf)
	if inshore > 0.0:
		var calm := smoothstep(0.0, 0.8, Vector2(place.z, place.w).length())
		var high := _high(shelter)
		var breaker := _breaker(xz, place, high, beat)
		var sharp := lerpf(2.4, 1.0, smoothstep(1.0, 6.0, place.x / (high + 0.05)))
		var crest := pow(0.5 + 0.5 * sin(breaker.x), sharp)
		var shallow := (1.0 - smoothstep(0.0, 1.5, place.x)) * smoothstep(0.0, 0.2, _surf)
		crest = lerpf(crest, maxf(crest, 1.0 - smoothstep(0.0, 0.62, fposmod(breaker.x / TAU - 0.25, 1.0))), shallow)
		var on := 0.45 * breaker.y * (crest - 0.4)
		lift += Vector3(place.z * on, breaker.y * crest - breaker.z * 0.5 * pow(sharp, -0.43), place.w * on) * (inshore * calm)
	lift.y -= (1.5 + minf(_surf, 1.0)) * (1.0 - _ends(place.y))
	return lift


# sea_crowded, sea_leaned, sea_pinched in the shader.
func _crowded(high: float, per: float) -> float:
	var q := clampf(high * per, -2.5, 1.7)
	return exp(_crowd.z * (q - 0.5 * _crowd.z))


func _leaned(high: float) -> float:
	var q := clampf(high * _crowd.y, 0.0, 4.0)
	return _crowd.w * q * q


func _pinched(pull: Vector3, rise: Vector2, high: float) -> float:
	var q := clampf(high * _crowd.y, 0.0, 4.0)
	var over := 2.0 * _crowd.w * _crowd.y * q * float(q < 4.0)
	var a := pull.x + over * _direction.x * rise.x
	var c := pull.y + over * _direction.y * rise.y
	var o := pull.z + 0.5 * over * (_direction.x * rise.y + _direction.y * rise.x)
	return sqrt(0.25 * (a - c) * (a - c) + o * o) - 0.5 * (a + c)


## How hard the open sea breaks at a place at rest: the drawn sea's one number, from which its white crests, foam, spray and light come.
## x: 0..1 breaking, y: how far it's pinched together (1: a sharp peak, more: it has folded over).
func breaking_at(xz: Vector2, time: float = clock) -> Vector2:
	_set_now(time)
	var place := place_at(xz)
	var shelter := shelter_at(xz)
	var shares := shares_at(place, shelter, _surf)
	var high := 0.0
	var pull := Vector3.ZERO
	var rise := Vector2.ZERO
	for tile in 3:
		var share := shares[tile] * (_crowded(high, _crowd.x) if tile == 2 else 1.0)
		for i in _order[tile]:
			var kx := _kx[i]
			var kz := _kz[i]
			var angle := kx * xz.x + kz * xz.y + _now[i]
			var tall := _tall[i] * share
			var c := tall * cos(angle)
			var s := tall * sin(angle)
			high += c
			pull -= Vector3(kx * kx, kz * kz, kx * kz) * (c * _lean[i])
			rise -= Vector2(kx, kz) * s
	var pinched := _pinched(pull, rise, high)
	var from := _breaks * clampf((_steep * shares * Vector4(1, 1, 1, 0)).length() / maxf((_steep * Vector4(1, 1, 1, 0)).length(), 1e-4), 0.3, 1.0)
	var breaking := smoothstep(from.x, from.y, pinched)
	if _surf > 0.0 and _inshore(place.y, _surf) > 0.0:
		breaking = maxf(breaking, _surf_breaks(_breaker(xz, place, _high(shelter), beat_at(time)), place))
	return Vector2(breaking, pinched)


# sea_surf_breaks in the shader.
func _surf_breaks(wave: Vector4, place: Vector4) -> float:
	var since := fposmod(wave.x / TAU - 0.25, 1.0)
	var there := _inshore(place.y, _surf) * smoothstep(0.0, 0.8, Vector2(place.z, place.w).length()) * smoothstep(0.0, 0.2, _surf)
	return wave.w * maxf(smoothstep(0.84, 0.93, since), 1.0 - smoothstep(0.0, 0.07, since)) * smoothstep(0.25, 0.8, wave.y) * there


const _LONG: Array[float] = [95.0, 150.0, 45.0, 10.0]     # SEA_LONG and SEA_NEAR
const _NEAR: Array[float] = [1.0, 0.7, 0.5, 0.85]


## How much there is of each tile's waves: sea_shares in the shader.
static func shares_at(place: Vector4, shelter: Vector2, surf: float = 0.0) -> Vector4:
	var out := Vector4.ZERO
	var big := minf(surf, 1.0)
	var inshore := _inshore(place.y, surf)
	var still := lerpf(1.0, smoothstep(0.0, 0.8, Vector2(place.z, place.w).length()), inshore)
	var far := smoothstep(26.0, 85.0, place.y)
	for tile in 4:
		var need := _LONG[tile] * 12.0
		var share := shelter.x / (shelter.x + need) * (1.0 + need / 4000.0) * lerpf(lerpf(_NEAR[tile], 1.0, 0.5 * big), 1.0, far)
		if tile == 0:
			share = shelter.y * (1.0 - inshore)
		elif tile < 3:
			share *= 1.0 - 0.8 * big * inshore
		out[tile] = share * clampf(place.x * (3.8 + 2.5 * big) / _LONG[tile], 0.0, 1.0) * still
	return out


func _high(shelter: Vector2) -> float:
	return Vector2(_coast.x * shelter.y, _coast.y * shelter.x / (shelter.x + 600.0)).length()


func _breaker(xz: Vector2, place: Vector4, high: float, beat: Vector2) -> Vector4:
	var turns := beat.x + place.y / PERIOD + 0.55 * (noise(xz / 150.0 + Vector2(7.3, 1.9)) - 0.5)
	if uneven.x > 0.0:
		turns += uneven.x * 0.34 * (noise(xz / 47.0 + Vector2(2.7, 5.1)) - 0.5)
	var lean := lerpf(0.72, 0.9, smoothstep(0.0, 0.5, _surf)) * (1.0 - smoothstep(0.8, 3.5, place.x / (high + 0.05)))
	var angle := turns * TAU + lean * sin(turns * TAU)
	var number := fposmod(floorf(angle / TAU + 0.25) + beat.y, COUNTED)
	var size := _size(xz, number)
	var shoal := clampf(pow(9.0 / maxf(place.x, 0.5), 0.25), 1.0, 1.5)
	var most := 0.78 * maxf(place.x, 0.0)
	var run_up := 0.32 * high * lerpf(1.0, 0.62, smoothstep(1.5, 5.5, high)) * (1.0 - smoothstep(0.0, 1.1 * high + 0.1, place.x)) * _ends(place.y)
	var rough := smoothstep(0.0, 0.2, _surf)
	return Vector4(angle, _held(high * shoal * size, most) + run_up * size, _held(high * shoal * 0.85, most) + run_up * 0.85,
			smoothstep(lerpf(0.7, 0.85, rough), lerpf(1.5, 1.25, rough), high * shoal * size / (most + 0.05)))


# sea_size in the shader.
func _size(xz: Vector2, number: float) -> float:
	var usual := lerpf(0.4, 1.3, noise(xz / 75.0 + Vector2(number * 7.31, number * 3.17)))
	if uneven.x <= 0.0:
		return usual
	var one := noise(xz / 41.0 + Vector2(number * 5.23, number * 9.71))
	return lerpf(usual, lerpf(0.12, 1.3, smoothstep(0.26, 0.66, one)) * lerpf(0.62, 1.0, noise(Vector2(number * 0.37, 4.5))), uneven.x)


## The coast's wave that reached a place at the shore last. x: how many seconds ago, y: how high it was out there, metres, z: its number. SeaBursts
## throws up spray by the same (sea_burst_move.gdshader).
func hit_at(xz: Vector2) -> Vector3:
	var high := _high(shelter_at(xz))
	var beat := beat_at(clock)
	var place := place_at(xz)
	place.x = 0.0
	var turns := _breaker(xz, place, high, beat).x / TAU - 0.25
	var number := fposmod(floorf(turns + 0.5) + beat.y, COUNTED)
	# ahead of its crest the number is the next wave's already, as in the shader
	var own := 0.55 + 0.75 * noise(xz * 0.21 + Vector2(fposmod(number, 64.0) * 3.7, 1.3))
	return Vector3(fposmod(turns, 1.0) * PERIOD, high * _size(xz, number) * own, number)


## The turn of sea_angle at which the coast's wave is highest, a little before a quarter because its front is the steeper side.
func crest_turn(place: Vector4, high: float) -> float:
	var lean := lerpf(0.72, 0.9, smoothstep(0.0, 0.5, _surf)) * (1.0 - smoothstep(0.8, 3.5, place.x / (high + 0.05)))
	var turns := 0.25
	for again in 8:
		turns = 0.25 - lean / TAU * sin(turns * TAU)
	return turns


static func _held(tall: float, most: float) -> float:
	return tall * most / sqrt(sqrt(pow(tall, 4.0) + pow(most, 4.0)) + 1e-6)


static func _inshore(arrive: float, surf: float) -> float:
	var big := minf(surf, 1.0)
	return 1.0 - smoothstep(9.0 + 4.0 * big, 22.0 + 12.0 * big, arrive)


func _ends(arrive: float) -> float:
	var big := minf(_surf, 1.0)
	return 1.0 - smoothstep(2.2 + 2.0 * big, 3.2 + 2.6 * big, -arrive)


## Depth, seconds to the shore and the way there: sea_place in the shader.
func place_at(xz: Vector2) -> Vector4:
	var at := (xz - _corner) / _step
	var inside := at.clamp(Vector2.ZERO, Vector2.ONE * (_side - 1.001))
	var a := (int(inside.y) * _side + int(inside.x)) * 4
	var u := inside.x - int(inside.x)
	var v := inside.y - int(inside.y)
	var out := Vector4.ZERO
	for k in 4:
		out[k] = lerpf(lerpf(_places[a + k], _places[a + 4 + k], u), lerpf(_places[a + _side * 4 + k], _places[a + _side * 4 + 4 + k], u), v)
	var beyond := (((at + Vector2.ONE * 0.5) / _side - Vector2.ONE * 0.5).abs() - Vector2.ONE * 0.5).max(Vector2.ZERO).length() * _step * _side
	out.x += beyond * 0.06
	out.y += beyond * 0.08
	return out


## Metres of open water for the wind's waves, and the share of the swell that comes here: sea_shelter in the shader.
func shelter_at(xz: Vector2) -> Vector2:
	var at := ((xz - _corner) / (_step * (_side - 1)) * (_open_side - 1)).clamp(Vector2.ZERO, Vector2.ONE * (_open_side - 1.001))
	var a := (int(at.y) * _open_side + int(at.x)) * 8
	var u := at.x - int(at.x)
	var v := at.y - int(at.y)
	var blown := 0.0
	var rolled := 0.0
	for wind in 8:
		if _wind_weights[wind] == 0.0 and _swell_weights[wind] == 0.0:
			continue
		var b := a + wind
		var share := lerpf(lerpf(_open[b], _open[b + 8], u), lerpf(_open[b + _open_side * 8], _open[b + _open_side * 8 + 8], u), v) / 255.0
		blown += share * _wind_weights[wind]
		rolled += share * _swell_weights[wind]
	return Vector2(blown * blown * WaterMap.OPEN_MOST, lerpf(0.05, 1.0, smoothstep(0.4, 0.92, rolled)))


## gust_noise of gusts.gdshaderinc.
static func noise(p: Vector2) -> float:
	var i := p.floor()
	var f := p - i
	var u := f * f * (Vector2.ONE * 3.0 - f * 2.0)
	var x := int(i.x)
	var z := int(i.y)
	return lerpf(lerpf(_hash(x, z), _hash(x + 1, z), u.x), lerpf(_hash(x, z + 1), _hash(x + 1, z + 1), u.x), u.y)


static func _hash(x: int, z: int) -> float:
	var a := ((x & 0xffffffff) * 1597334677) & 0xffffffff
	var b := ((z & 0xffffffff) * 3812015801) & 0xffffffff
	var h := ((a ^ b) * 1597334677) & 0xffffffff
	return float((h ^ (h >> 15)) & 0xffffff) / 16777216.0
