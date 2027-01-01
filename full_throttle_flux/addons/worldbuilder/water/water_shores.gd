extends RefCounted
## Shapes the land's edge round the sea and standing water, as the recipe's `water.shores` says (WaterChecks has the keys). WaterCarver runs
## it once, after the solve and before the channels get their beds.
##
## The waterline stays exactly where it is: land near it stays above the water's level and bed stays below, only more or less so. So the
## solved bodies, their outlets and the distances to the shore stay true.
##
## Each place takes after the nearest point of the waterline:
##   gentle 1   land comes down to a slope that steepens further in until it meets the land as it was; the bed comes up to one too
##   gentle 0   the edge is made steeper and uneven by `broken_m`, on both sides of the line
## How gentle: the land's rise behind that point, the share of land round it (bays gather beaches, headlands lose them) and a slow noise.
##
## One thread, the only randomness a seeded noise: the same land gives the same shore.

const ROUND_M := 60.0          ## How far round a point of the waterline land is counted.
const BEHIND_M := 12.0         ## How far behind it the land's rise is judged.
const BROKEN_M := 4.0          ## How far from the waterline a broken edge is steepest.
const NEIGHBOURS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, 1),
		Vector2i(1, -1), Vector2i(-1, -1)]

var _carver: RefCounted
var _solve: WaterSolve
var _map: WaterMap
var _samples: int
var _cell: float
var _h: PackedFloat32Array
# Points of the waterline (in samples), and what's so there:
var _at := PackedVector2Array()
var _body := PackedInt32Array()
var _gentle := PackedFloat32Array()
# By sample: metres to the nearest of them (INF: none near) and which
var _far := PackedFloat32Array()
var _which := PackedInt32Array()
var _about: Array[Dictionary] = []   # by body: its kind's settings, or {}


func _init(carver: RefCounted, solve: WaterSolve, map: WaterMap) -> void:
	_carver = carver
	_solve = solve
	_map = map
	_samples = solve.samples
	_cell = solve.cell
	_h = solve.heights


func shape() -> void:
	var shores: Dictionary = _solve.settings.shores
	for body in _map.bodies:
		match body.get("kind"):
			WaterMap.SEA:
				_about.append(shores.get("sea", {}))
			WaterMap.STANDING:
				_about.append(shores.get("standing", {}))
			_:
				_about.append({})
	_find_line()
	_judge()
	_spread()
	_lay()


## Every place where the ground crosses a body's level between two samples beside each other.
func _find_line() -> void:
	_far.resize(_samples * _samples)
	_far.fill(INF)
	_which.resize(_samples * _samples)
	var side := _map.side
	var stride := _solve._stride
	var body := _map.body
	for j in side - 1:
		for i in side - 1:
			var a := j * side + i
			var n := maxi(maxi(body[a], body[a + 1]), maxi(body[a + side], body[a + side + 1]))
			if n == 0 or (body[a] == n and body[a + 1] == n and body[a + side] == n and body[a + side + 1] == n) or _about[n].is_empty():
				continue
			var level := _map.level_of(n)
			for z in range(j * stride, (j + 1) * stride):
				for x in range(i * stride, (i + 1) * stride):
					var s := z * _samples + x
					var here := _h[s] - level
					for way in 2:
						var to := s + 1 if way == 0 else s + _samples
						var there := _h[to] - level
						if (here > 0.0) == (there > 0.0):
							continue
						var p := _solve.corner + Vector2(x, z) * _cell
						# a hollow of its own beside the water isn't its shore
						if _map.body_at(p, level - 0.01) != n:
							continue
						var t := here / (here - there)
						var k := _at.size()
						var q := Vector2(x + (t if way == 0 else 0.0), z + (t if way == 1 else 0.0))
						_at.append(q)
						_body.append(n)
						for each: Array in [[s, Vector2(x, z)], [to, Vector2(x + 1 - way, z + way)]]:
							var d: float = q.distance_to(each[1]) * _cell
							if d < _far[each[0]]:
								_far[each[0]] = d
								_which[each[0]] = k


## How gentle the shore is to be at each point of the line.
func _judge() -> void:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	noise.seed = _carver.map_seed + 77
	noise.frequency = 1.0 / 140.0
	_gentle.resize(_at.size())
	for k in _at.size():
		var about := _about[_body[k]]
		var level := _map.level_of(_body[k])
		var p := _solve.corner + _at[k] * _cell
		var rise := 0.0
		var dry := 0
		for turn in 8:
			var up := _solve._ground(p + Vector2.from_angle(turn * TAU / 8.0) * BEHIND_M) - level
			if up > 0.0:
				rise += up
				dry += 1
		rise /= maxf(dry, 1.0) * BEHIND_M
		var steep: Array = about.steep
		var much := 1.0 - smoothstep(float(steep[0]), float(steep[1]), rise * 1.25 + 0.06 * noise.get_noise_2d(p.x, p.y))
		var wanted: Array = about.land_round
		if much > 0.0 and wanted[1] != wanted[0]:
			var land := 0
			for turn in 16:
				for ring in 2:
					land += 1 if _solve._ground(p + Vector2.from_angle((turn + ring * 0.5) * TAU / 16.0) * ROUND_M * (0.5 + 0.5 * ring)) > level else 0
			much *= smoothstep(float(wanted[0]), float(wanted[1]), land / 32.0 + 0.08 * noise.get_noise_2d(p.y + 500.0, p.x))
		_gentle[k] = much


## Hands each point of the line to the samples nearest to it, outward ring by ring, as far as its kind reaches.
func _spread() -> void:
	var reach := PackedFloat32Array()
	for about in _about:
		reach.append(0.0 if about.is_empty() else _reach(about))
	var levels := PackedFloat32Array()
	for n in _map.bodies.size():
		levels.append(_map.level_of(n))
	var steps := PackedInt32Array()
	var across := PackedFloat32Array()
	var along := PackedFloat32Array()
	for o in NEIGHBOURS:
		steps.append(o.y * _samples + o.x)
		across.append(o.x)
		along.append(o.y)
	var now := PackedInt32Array()
	for k in _at.size():
		var low := Vector2i(_at[k].floor())
		for s: int in [low.y * _samples + low.x, mini(low.y + (1 if _at[k].y > low.y else 0), _samples - 1) * _samples + mini(low.x + (1 if _at[k].x > low.x else 0), _samples - 1)]:
			if _far[s] < INF:
				now.append(s)
	while not now.is_empty():
		var next := PackedInt32Array()
		for s in now:
			var k := _which[s]
			var n := _body[k]
			var level := levels[n]
			var dry := _h[s] > level
			var least := _far[s]
			var most := reach[n]
			var edge := _at[k]
			var x := s % _samples
			@warning_ignore("integer_division")
			var z := s / _samples
			if x == 0 or z == 0 or x == _samples - 1 or z == _samples - 1:
				continue
			var rx := x - edge.x
			var rz := z - edge.y
			for o in 8:
				var t := s + steps[o]
				if _far[t] <= least:      # nearer an edge than where we come from
					continue
				var dx := rx + across[o]
				var dz := rz + along[o]
				var d := sqrt(dx * dx + dz * dz) * _cell
				if d >= _far[t] - 0.02 or d > most or (_h[t] > level) != dry:
					continue
				_far[t] = d
				_which[t] = k
				next.append(t)
		now = next


## How far from the waterline anything changes, and over how much of that it fades out.
static func _reach(about: Dictionary) -> float:
	return maxf(float(about.width_m) + 16.0, float(about.width_under_m) + 16.0)


const FADE_M := 10.0


func _lay() -> void:
	var rough := FastNoiseLite.new()
	rough.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	rough.fractal_type = FastNoiseLite.FRACTAL_FBM
	rough.fractal_octaves = 3
	rough.seed = _carver.map_seed + 78
	rough.frequency = 1.0 / 15.0
	var side := _map.side
	var stride := _solve._stride
	_map.gentle.resize(side * side)
	var mine := PackedInt32Array()
	for s in _far.size():
		if _far[s] < INF:
			mine.append(s)
	# along the shore it changes smoothly: each place asks points round it, not only its nearest
	var soft := PackedFloat32Array()
	soft.resize(_far.size())
	for s in mine:
		soft[s] = _gentle[_which[s]]
	for far: int in [2, 5]:
		var before := soft.duplicate()
		var down := far * _samples
		var last := _far.size() - down
		for s in mine:
			if s < down or s >= last:
				continue
			var sum := before[s] * 2.0
			var count := 2.0
			if _far[s - far] < INF:
				sum += before[s - far]
				count += 1.0
			if _far[s + far] < INF:
				sum += before[s + far]
				count += 1.0
			if _far[s - down] < INF:
				sum += before[s - down]
				count += 1.0
			if _far[s + down] < INF:
				sum += before[s + down]
				count += 1.0
			soft[s] = sum / count
	var slopes := PackedFloat32Array()    # by body, dry then under water
	var widths := PackedFloat32Array()
	var breaks := PackedFloat32Array()
	var ends := PackedFloat32Array()
	var levels := PackedFloat32Array()
	for n in _about.size():
		var about := _about[n]
		slopes.append_array([about.get("slope", 0.0), about.get("slope_under", 0.0)])
		widths.append_array([about.get("width_m", 0.0), about.get("width_under_m", 0.0)])
		breaks.append(about.get("broken_m", 0.0))
		ends.append(0.0 if about.is_empty() else _reach(about))
		levels.append(_map.level_of(n))
	for s in mine:
		var n := _body[_which[s]]
		var level := levels[n]
		var d := _far[s]
		var much := soft[s]
		@warning_ignore("integer_division")
		var j := s / _samples
		var i := s % _samples
		if i % stride == 0 and j % stride == 0:
			@warning_ignore("integer_division")
			_map.gentle[j / stride * side + i / stride] = roundi(much * 255.0)
		var was := _h[s] - level
		var dry := was > 0.0
		var off := absf(was)
		var p := _solve.corner + Vector2(i, j) * _cell
		var bump := rough.get_noise_2d(p.x, p.y)
		# gentle: no further from the level than a curve that starts at the slope and steepens
		var slope: float = slopes[n * 2] if dry else slopes[n * 2 + 1]
		var wide: float = widths[n * 2] if dry else widths[n * 2 + 1]
		var past := maxf(d - wide * (1.0 + 0.25 * bump), 0.0)
		var most := slope * d + past * past * (0.028 if dry else 0.012) + past * (0.1 if dry else 0.04)
		var eased := minf(off, most)
		var round_off := 0.06 * d * clampf(1.0 - absf(off - most) / maxf(0.12 * d, 0.01), 0.0, 1.0)
		eased = maxf(eased - round_off * 0.5, minf(off, 0.5 * slope * d))
		# not gentle: further from it, most a few metres from the line
		var x := d / BROKEN_M
		var broken := off + breaks[n] * x * exp(1.0 - x) * clampf(0.45 + 0.9 * bump, 0.0, 1.0) * (1.0 - smoothstep(0.9, 1.6, off / maxf(d, 0.5)))
		var now := maxf(lerpf(broken, eased, much), minf(off, 0.01))
		now = lerpf(now, off, smoothstep(ends[n] - FADE_M, ends[n] - 1.0, d))
		if now != off:
			_carver._put(i, j, level + now if dry else level - now)
