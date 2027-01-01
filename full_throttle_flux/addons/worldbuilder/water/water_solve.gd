class_name WaterSolve
extends RefCounted
## Works out where water is on finished heights: sea, standing water and channels (WaterMap). It runs once,
## when GroundFields is made for a bake, over the land after its height program and hand edits; play reads the
## saved answer. One thread, no random numbers, ties by grid index, so the result never depends on threads.
##
## On a grid GRID_M apart (picked from the 2 m heights):
##   1. Flood (Priority-Flood, Barnes): from the map's edge inward, always from the lowest place reached
##      so far, starting no lower than the sea. Each point's `full` height is the lowest its water can stand
##      before it finds a way out, and `back` the neighbour its way out goes through. The points the sea
##      reaches at its own level are sea: so only water joined to the map's edge is. The queue is a list
##      of buckets PRECISION apart.
##   2. Hollows: joined points whose full height is above the ground. Too small or too shallow ones are
##      left out, and the flow crosses them as if they were full.
##   3. Flow, from the highest point down: each land point passes its rain on. Below `from_ha` it splits
##      between all lower neighbours by their slope, so smooth slopes shed sheets and not threads along
##      the grid. From there on it's a channel and goes to one neighbour: of the two either side
##      of the true downhill direction, the one that keeps the path nearest to that direction so far (so a
##      slope facing 20 degrees off the grid is followed at 20 degrees, not at 0 or 45).
##      A hollow is settled once all that drains to it is known: it brims if inflow and rain beat
##      evaporation from its whole surface, and passes the rest on at its outlet. If not, its level is
##      where evaporation matches, and it keeps everything.
##   4. Part-full hollows become places where water ends, like the sea, and 1 to 3 run again, so that their
##      bare floors drain inward. In wet recipes there are none.
##   5. Lines: each channel from its head to water, the larger branch carrying on where two meet. Smoothed, then
##      given heights that never rise: the ground along it where that still falls, but never below `full`.
##      Sizes are power laws of the mean flow (WaterChecks).
##   6. Shore distance: from the shoreline (cut where the 2 m ground crosses the level) outward, each point
##      taking over the nearest edge from its neighbours.
##
## Going in: `springs` (extra water at a point) and `dry` (hollows that must not fill). With a `carver` (WaterCarver)
## the hand edits go in before step 1 and the ground is carved between steps 5 and 6: it changes `heights`, and
## the channels then have levels that fit their beds. Without one the ground stays as it is.

const GRID_M := 4.0
const PRECISION := 0.001       ## Metres: full heights closer than this may be taken in either order.
const MAX_BUCKETS := 4000000
const ROUNDS := 6
const SPLIT_POWER := 1.1       ## How strongly flow prefers the steeper of several ways down.
const SMOOTH_PASSES := 10
const SHORTEST_M := 30.0       ## Channels shorter than this are left out, unless they leave standing water.
const YEAR_S := 31557600.0
const DIAGONAL := 1.41421356
## What a channel has at each of its points, beside `points` and `level`.
const PER_POINT: Array[String] = ["catchment_m2", "flow_m3s", "width_m", "depth_m", "slope", "speed_mps"]

var settings: Dictionary                 ## GroundRecipe.water
var heights: PackedFloat32Array          ## The land, `samples` a side, `cell` metres apart from `corner`.
var samples: int
var cell: float
var corner := Vector2.ZERO
var rain := PackedFloat32Array()         ## mm a year for each grid point, or empty: the settings' rain_mm.
var springs: Array[Array] = []           ## [Vector2 where, m3/s]
var dry: Callable                        ## dry.call(Vector2) -> bool: a hollow with such a point holds no water.
var carver: RefCounted                   ## A WaterCarver: takes in the hand edits and shapes the ground. Null: neither.

# The grid with a ring of points round it that are never visited, so no neighbour needs a bounds check.
var _n: int            # side with the ring
var _side: int
var _stride: int
var _step: float
var _sea: float
var _near: PackedInt32Array      # offsets of the 8 neighbours, by direction: 0 is +x, 2 is +z, 4 is -x, 6 is -z
var _z := PackedFloat64Array()
var _full := PackedFloat64Array()
var _back := PackedInt32Array()
var _rank := PackedInt32Array()      # when the flood reached it; -1 never (the ring)
var _order := PackedInt32Array()
var _salt := PackedByteArray()       # 1: sea
var _hollow := PackedInt32Array()    # 0 none, else its hollow in this round
var _members := PackedInt32Array()   # hollow points, hollow after hollow
var _starts := PackedInt32Array()    # where hollow h (from 1) starts in _members; one more at the end
var _sink := PackedByteArray()       # 1: water ends here (a part-full pool or a soak-away)
var _level_at: Dictionary[int, float] = {}   # full height of each sink point
var _catch := PackedFloat64Array()
var _flow := PackedFloat64Array()
var _next := PackedInt32Array()      # channel points: the point downstream (itself at the map's edge)
var _outlets: Dictionary[int, int] = {}      # saddle -> a point of the hollow that spills there
var _pools: Array[Dictionary] = []           # settled hollows
var _body := PackedInt32Array()
var _strayed: float = 0.0
# What the carver lays down, by grid point:
var _led := PackedInt32Array()       # the point the flow must go to next, or -1
var _kept := PackedByteArray()       # 1: on a drawn line: a channel whatever drains there
var _held := PackedByteArray()       # 1: in a dug area: stands full, however small or dry
var _seconds: Dictionary = {}
var _clock: int = 0


## Heights per grid point along a side, for a map of `map_samples` heights `map_cell` metres apart.
static func stride_for(map_samples: int, map_cell: float) -> int:
	var stride := maxi(1, floori(GRID_M / map_cell + 0.001))
	while (map_samples - 1) % stride != 0:
		stride -= 1
	return stride


func run() -> WaterMap:
	_clock = Time.get_ticks_usec()
	_begin()
	_lap("grid")
	if carver:
		carver.plan(self)
		_lap("edits")
	var rounds := 0
	var again := true
	while again:
		rounds += 1
		_flood()
		_lap("flood")
		_find_hollows()
		_lap("hollows")
		again = _run_off() and rounds < ROUNDS
		_lap("flow")
	var map := WaterMap.new()
	map.step = _step
	map.side = _side
	map.corner = corner
	_name_bodies(map)
	_lap("bodies")
	_trace(map)
	_lap("lines")
	if carver:
		carver.carve(map)
		_lap("carving")
	_measure_shore(map)
	_lap("shore")
	map.measure_open()
	_lap("open water")
	var ground := PackedFloat32Array()
	ground.resize(_side * _side)
	for j in _side:
		for i in _side:
			ground[j * _side + i] = heights[(j * samples + i) * _stride]
	map.measure_arrival(ground)
	_lap("waves' way in")
	_sum_up(map, rounds)
	map.prepare()
	_lap("lookups")
	var total := 0.0
	for what: String in _seconds:
		total += _seconds[what]
	_seconds["total"] = total
	map.seconds = _seconds
	return map


func _lap(what: String) -> void:
	var now := Time.get_ticks_usec()
	_seconds[what] = _seconds.get(what, 0.0) + (now - _clock) / 1e6
	_clock = now


func _begin() -> void:
	_stride = stride_for(samples, cell)
	_step = cell * _stride
	@warning_ignore("integer_division")
	_side = (samples - 1) / _stride + 1
	_n = _side + 2
	_near = PackedInt32Array([1, _n + 1, _n, _n - 1, -1, -_n - 1, -_n, -_n + 1])
	_sea = float(settings.get("sea_level_m", -INF))
	_sink.resize(_n * _n)
	_led.resize(_n * _n)
	_led.fill(-1)
	_kept.resize(_n * _n)
	_held.resize(_n * _n)
	_take_heights()


func _take_heights() -> void:
	_z.resize(_n * _n)
	for j in _side:
		var to := (j + 1) * _n + 1
		var from := j * _stride * samples
		for i in _side:
			_z[to + i] = heights[from + i * _stride]


func _at(c: int) -> Vector2:
	@warning_ignore("integer_division")
	return corner + Vector2(c % _n - 1, c / _n - 1) * _step


## The ground at `p` from the 2 m heights, bilinear.
func _ground(p: Vector2) -> float:
	var fx := clampf((p.x - corner.x) / cell, 0.0, samples - 1.001)
	var fz := clampf((p.y - corner.y) / cell, 0.0, samples - 1.001)
	var i := int(fx)
	var j := int(fz)
	var a := j * samples + i
	return lerpf(lerpf(heights[a], heights[a + 1], fx - i), lerpf(heights[a + samples], heights[a + samples + 1], fx - i), fz - j)


func _smallest() -> int:
	return maxi(ceili(float(settings.smallest_m2) / (_step * _step)), 1)


# === 1. the flood ===

func _flood() -> void:
	var cells := _n * _n
	_full.resize(cells)
	_back.resize(cells)
	_back.fill(-1)
	_rank.resize(cells)
	_rank.fill(-1)
	_order.resize(_side * _side)
	_salt.resize(cells)
	_salt.fill(0)
	var low := INF
	var high := -INF
	for j in range(1, _side + 1):
		for c in range(j * _n + 1, j * _n + _side + 1):
			low = minf(low, _z[c])
			high = maxf(high, _z[c])
	low = maxf(low, _sea)
	for c: int in _level_at:
		low = minf(low, _level_at[c])
	high = maxf(high, low)
	var per_m := 1.0 / maxf(PRECISION, (high - low) / MAX_BUCKETS)
	var buckets := int((high - low) * per_m) + 2
	var first := PackedInt32Array()
	first.resize(buckets)
	first.fill(-1)
	var last := PackedInt32Array()
	last.resize(buckets)
	var after := PackedInt32Array()
	after.resize(cells)
	after.fill(-1)
	var seen := PackedByteArray()   # the ring counts as seen
	seen.resize(cells)
	seen.fill(1)
	for j in range(1, _side + 1):
		for i in range(1, _side + 1):
			var c := j * _n + i
			seen[c] = 0
			if _sink[c] == 1:
				_full[c] = _level_at[c]
			elif i == 1 or j == 1 or i == _side or j == _side:
				_full[c] = maxf(_z[c], _sea)
				_salt[c] = 1 if _z[c] <= _sea else 0
			else:
				continue
			seen[c] = 1
			var b := int((_full[c] - low) * per_m)
			if first[b] < 0:
				first[b] = c
			else:
				after[last[b]] = c
			last[b] = c
	var count := 0
	for b in buckets:
		var c := first[b]
		while c >= 0:
			_order[count] = c
			_rank[c] = count
			count += 1
			var here := _full[c]
			for o in _near:
				var d := c + o
				if seen[d] == 1:
					continue
				seen[d] = 1
				var up := maxf(_z[d], here)
				_full[d] = up
				_back[d] = c
				if _salt[c] == 1 and up <= _sea:
					_salt[d] = 1
				var to := maxi(int((up - low) * per_m), b)
				if first[to] < 0:
					first[to] = d
				else:
					after[last[to]] = d
				last[to] = d
			c = after[c]


# === 2. hollows ===

func _find_hollows() -> void:
	_hollow.resize(_n * _n)
	_hollow.fill(0)
	_members.clear()
	_starts = PackedInt32Array([0, 0])
	var smallest := _smallest()
	var shallowest: float = settings.shallowest_m
	var tried := PackedByteArray()   # 1: not a hollow's, or looked at already
	tried.resize(_n * _n)
	tried.fill(1)
	for j in range(1, _side + 1):
		for c in range(j * _n + 1, j * _n + _side + 1):
			if _full[c] > _z[c] and _salt[c] == 0 and _sink[c] == 0:
				tried[c] = 0
	for j in range(1, _side + 1):
		for c in range(j * _n + 1, j * _n + _side + 1):
			if tried[c] == 1:
				continue
			tried[c] = 1
			var found := PackedInt32Array([c])
			var deepest := 0.0
			var held := false
			var k := 0
			while k < found.size():
				var here := found[k]
				k += 1
				held = held or _held[here] == 1
				deepest = maxf(deepest, _full[here] - _z[here])
				for o in _near:
					if tried[here + o] == 0:
						tried[here + o] = 1
						found.append(here + o)
			if not held and (found.size() < smallest or deepest < shallowest):
				continue
			var h := _starts.size() - 1
			for each in found:
				_hollow[each] = h
			_members.append_array(found)
			_starts.append(_members.size())


# === 3. flow ===

## Passes the rain down. True if hollows turned out not to brim: the flood has to run again.
func _run_off() -> bool:
	var cells := _n * _n
	var area := _step * _step
	var per_mm := area * 0.001 / YEAR_S            # a year's mm on one point as m3/s
	var runoff: float = settings.runoff
	var even := 0.0 if settings.rain_mm is Dictionary else float(settings.rain_mm)
	var loss: float = settings.evaporation_mm
	var from := float(settings.channels.from_ha) * 10000.0
	_catch.resize(cells)
	_catch.fill(0.0)
	_flow.resize(cells)
	_flow.fill(0.0)
	_next.resize(cells)
	_next.fill(-1)
	_outlets.clear()
	_pools.assign(_pools.filter(func(each: Dictionary) -> bool: return not each.brims))
	var forced := _kept.duplicate()                # a channel whatever its catchment: below a spring or a channel
	for spring in springs:
		var p: Vector2 = (((spring[0] as Vector2) - corner) / _step).round()
		var c := (clampi(int(p.y), 0, _side - 1) + 1) * _n + clampi(int(p.x), 0, _side - 1) + 1
		_flow[c] += float(spring[1])
		forced[c] = 1
	var hollows := _starts.size() - 1
	var inflow := PackedFloat64Array()
	inflow.resize(hollows)
	var gathered := PackedFloat64Array()
	gathered.resize(hollows)
	var left := PackedInt32Array()
	left.resize(hollows)
	for h in range(1, hollows):
		left[h] = _starts[h + 1] - _starts[h]
	var parted := false
	var off := PackedFloat64Array()                # how far each channel point's path has strayed from downhill, metres
	off.resize(cells)
	var most := PackedFloat64Array()               # the largest branch into it, which hands that on
	most.resize(cells)
	var down := PackedInt32Array()
	down.resize(8)
	var share := PackedFloat64Array()
	share.resize(8)
	for k in range(_order.size() - 1, -1, -1):
		var c := _order[k]
		if _salt[c] == 1 or _sink[c] == 1:
			continue
		var fallen := even if rain.is_empty() else rain[_index(c)]
		var h := _hollow[c]
		if h > 0:
			inflow[h] += _flow[c] + fallen * per_mm
			gathered[h] += _catch[c] + area
			left[h] -= 1
			if left[h] > 0:
				continue
			# The last of its points: the one the flood came in through, from the saddle.
			var pool := _settle(h, inflow[h], gathered[h], loss * per_mm)
			_pools.append(pool)
			if pool.brims:
				var saddle := _back[c]
				_catch[saddle] += gathered[h]
				_flow[saddle] += float(pool.outflow)
				_outlets[saddle] = c
				pool.saddle = saddle
				if pool.held and pool.outflow > 0.0:
					forced[saddle] = 1
			else:
				parted = true
			continue
		_catch[c] += area
		_flow[c] += fallen * per_mm * runoff
		var back := _back[c]
		var flowing := _catch[c] >= from or forced[c] == 1
		if back < 0:          # the map's edge: it leaves
			if flowing:
				_next[c] = c
			continue
		if flowing:
			var to := _led[c]
			if to >= 0 and _rank[to] < k:
				_strayed = 0.0
			else:
				to = _steer(c, off[c], k)
			_next[c] = to
			forced[to] = 1
			if _catch[c] > most[to]:
				most[to] = _catch[c]
				off[to] = _strayed
			_catch[to] += _catch[c]
			_flow[to] += _flow[c]
			continue
		var here := _full[c]
		var ways := 0
		var total := 0.0
		for o in 8:
			var d := c + _near[o]
			var fall := here - _full[d]
			if fall > 0.0 and _rank[d] < k and _rank[d] >= 0:
				# Slope to the power, times the width of the way (a diagonal one is narrower).
				var weight := pow(fall, SPLIT_POWER) if o & 1 == 0 else pow(fall / DIAGONAL, SPLIT_POWER) / DIAGONAL
				down[ways] = d
				share[ways] = weight
				total += weight
				ways += 1
		if total <= 0.0:
			_catch[back] += _catch[c]
			_flow[back] += _flow[c]
			continue
		var each_catch := _catch[c] / total
		var each_flow := _flow[c] / total
		for w in ways:
			_catch[down[w]] += each_catch * share[w]
			_flow[down[w]] += each_flow * share[w]
	return parted


## The index of point `c` in the grid without its ring.
func _index(c: int) -> int:
	@warning_ignore("integer_division")
	return (c / _n - 1) * _side + c % _n - 1


## The neighbour a channel goes to from `c`, whose path is `off` metres to one side of where pure downhill would
## have taken it. Puts the new offset in _strayed.
func _steer(c: int, off: float, rank: int) -> int:
	var here := _full[c]
	var dx := _full[c - 1] - _full[c + 1]
	var dz := _full[c - _n] - _full[c + _n]
	if dx * dx + dz * dz > 1e-10:
		var turn := fposmod(atan2(dz, dx), TAU) / (PI * 0.25)
		var low := int(turn)
		var t := (turn - low) * PI * 0.25
		low &= 7
		var high := (low + 1) & 7
		var a := c + _near[low]
		var b := c + _near[high]
		# Metres the step strays from the true direction: to one side on `low`, to the other on `high`.
		var stray_a := off - (_step if low & 1 == 0 else _step * DIAGONAL) * sin(t)
		var stray_b := off + (_step if high & 1 == 0 else _step * DIAGONAL) * sin(PI * 0.25 - t)
		var can_a := _rank[a] < rank and _full[a] < here
		var can_b := _rank[b] < rank and _full[b] < here
		if can_a and (not can_b or absf(stray_a) <= absf(stray_b)):
			_strayed = clampf(stray_a, -2.0 * _step, 2.0 * _step)
			return a
		if can_b:
			_strayed = clampf(stray_b, -2.0 * _step, 2.0 * _step)
			return b
	_strayed = 0.0
	var best := _back[c]
	var steepest := 0.0
	for o in 8:
		var d := c + _near[o]
		if _rank[d] < rank:
			var fall := (here - _full[d]) / (1.0 if o & 1 == 0 else DIAGONAL)
			if fall > steepest:
				steepest = fall
				best = d
	return best


## Whether hollow `h` brims on `inflow` (m3/s, the rain on it included) when each point loses `loss`, and its
## level if it doesn't. A part-full one marks its points as sinks for the next round.
func _settle(h: int, inflow: float, gathered: float, loss: float) -> Dictionary:
	var members := _members.slice(_starts[h], _starts[h + 1])
	var count := members.size()
	var outflow := inflow - loss * count
	var pool := {"members": members, "level": _full[members[0]], "brims": true, "inflow": inflow, "outflow": outflow,
			"catchment": gathered, "saddle": -1, "held": false}
	var parched := false
	if dry.is_valid():
		for c in members:
			if dry.call(_at(c)):
				parched = true
				break
	for c in members:
		if _held[c] == 1:
			pool.held = true
			break
	if not parched and (outflow >= 0.0 or pool.held):
		pool.outflow = maxf(outflow, 0.0)
		return pool
	var ground := PackedFloat64Array()
	ground.resize(count)
	for k in count:
		ground[k] = _z[members[k]]
	ground.sort()
	var level := ground[0 if parched else mini(int(inflow / loss), count - 1)]   # the first point left dry
	# Its separate pools, each in its place. Those too small are no water, only where the flow ends.
	var under := {}
	for c in members:
		if _z[c] < level:
			under[c] = true
	var kept := PackedInt32Array()
	for c in members:
		if not under.erase(c):
			continue
		var found := PackedInt32Array([c])
		var deepest := 0.0
		var k := 0
		while k < found.size():
			deepest = maxf(deepest, level - _z[found[k]])
			for o in _near:
				if under.erase(found[k] + o):
					found.append(found[k] + o)
			k += 1
		if found.size() >= _smallest() and deepest >= float(settings.shallowest_m):
			kept.append_array(found)
	pool.brims = false
	pool.outflow = 0.0
	pool.members = kept
	pool.level = level
	for c in kept:
		_sink[c] = 1
		_level_at[c] = level
	if kept.is_empty():
		var lowest := members[0]
		for c in members:
			if _z[c] < _z[lowest] or (_z[c] == _z[lowest] and c < lowest):
				lowest = c
		_sink[lowest] = 1
		_level_at[lowest] = _z[lowest]
	return pool


# === bodies ===

func _name_bodies(map: WaterMap) -> void:
	_body.resize(_n * _n)
	_body.fill(0)
	var bodies: Array[Dictionary] = [{}]
	var area := _step * _step
	var sea := 0
	var lowest := -1
	for j in range(1, _side + 1):
		for c in range(j * _n + 1, j * _n + _side + 1):
			if _salt[c] == 0:
				continue
			sea += 1
			_body[c] = 1
			if lowest < 0 or _z[c] < _z[lowest]:
				lowest = c
	if sea > 0:
		var p := _at(lowest)
		bodies.append({"kind": WaterMap.SEA, "level": _sea, "area_m2": sea * area, "deepest_m": _sea - _z[lowest],
				"catchment_m2": 0.0, "inflow_m3s": 0.0, "outflow_m3s": 0.0, "brims": false, "to_body": 0, "at": [p.x, p.y]})
	# In the order of each pool's first grid point.
	var first_of := {}
	for pool in _pools:
		for c: int in pool.members:
			first_of[c] = pool
	var starts := first_of.keys()
	starts.sort()
	for start: int in starts:
		if not first_of.has(start):
			continue   # in a body already
		var pool: Dictionary = first_of[start]
		first_of.erase(start)
		var number := bodies.size()
		var found := PackedInt32Array([start])
		var k := 0
		while k < found.size():
			for o in _near:
				var d := found[k] + o
				if first_of.has(d) and is_same(first_of[d], pool):
					first_of.erase(d)
					found.append(d)
			k += 1
		var low := start
		for c in found:
			_body[c] = number
			if _z[c] < _z[low] or (_z[c] == _z[low] and c < low):
				low = c
		var level: float = pool.level
		var p := _at(low)
		var about := {"kind": WaterMap.STANDING, "level": level, "area_m2": found.size() * area, "deepest_m": level - _z[low],
				"catchment_m2": pool.catchment, "inflow_m3s": pool.inflow, "outflow_m3s": pool.outflow, "brims": pool.brims,
				"to_body": 0, "at": [p.x, p.y]}
		if pool.brims:
			var out := _at(pool.saddle)
			about.outlet = [out.x, out.y]
		if about.deepest_m > float(settings.get("deepest_m", INF)):
			about.raise_bed_to_m = level - float(settings.deepest_m)
		bodies.append(about)
	map.bodies = bodies
	map.body.resize(_side * _side)
	for j in _side:
		for i in _side:
			map.body[j * _side + i] = _body[(j + 1) * _n + i + 1]


# === 5. lines ===

func _trace(map: WaterMap) -> void:
	var into: Dictionary[int, PackedInt32Array] = {}   # channel point -> those that flow into it
	var waiting: Array[int] = []                       # where lines end: first at water, then at other lines
	for j in range(1, _side + 1):
		for c in range(j * _n + 1, j * _n + _side + 1):
			var to := _next[c]
			if to < 0:
				continue
			if to == c or _next[to] < 0:
				waiting.append(c)
			else:
				var list: PackedInt32Array = into.get(to, PackedInt32Array())
				list.append(c)
				into[to] = list
	var made: Array[Dictionary] = []
	var taken: Dictionary[int, Vector2i] = {}   # channel point -> (line, place in it)
	var k := 0
	while k < waiting.size():
		var end := waiting[k]
		k += 1
		var to := _next[end]
		var path := PackedInt32Array([end])
		var sides: Array[int] = []
		while into.has(path[-1]):
			var main := -1   # the larger branch carries on (ties by index)
			for b in into[path[-1]]:
				if main < 0 or _catch[b] > _catch[main]:
					main = b
			for b in into[path[-1]]:
				if b != main:
					sides.append(b)
			path.append(main)
		path.reverse()
		var from_body := _body[_outlets[path[0]]] if _outlets.has(path[0]) else 0
		if from_body == 0 and path.size() * _step < SHORTEST_M and _kept[path[0]] == 0:
			continue   # and whatever joined it
		if from_body > 0:
			path.insert(0, _outlets[path[0]])
		var join := Vector2i(-1, -1)
		if to != end:
			path.append(to)
			join = taken.get(to, join)
		for i in path.size():
			if not taken.has(path[i]) and _next[path[i]] >= 0:
				taken[path[i]] = Vector2i(made.size(), i)
		var line := _line(path, from_body > 0, to == end, join, made)
		line.merge({"from_body": from_body, "to_body": 0 if join.x >= 0 or to == end else _body[to], "to_channel": join.x,
				"to_point": join.y, "leaves_map": to == end, "soaks_away": join.x < 0 and to != end and _body[to] == 0})
		made.append(line)
		var drawn: Array[String] = []   # the line edits it follows
		if carver:
			for c in path:
				if carver.drawn.has(c) and not carver.drawn[c].edit.name in drawn:
					drawn.append(carver.drawn[c].edit.name)
		made[-1].drawn = drawn
		waiting.append_array(sides)
	map.channels = made
	for line in made:
		if line.from_body > 0:
			var end := line
			while end.to_channel >= 0:
				end = made[end.to_channel]
			map.bodies[line.from_body].to_body = end.to_body


## A channel's path as a smooth line with its numbers. The line it joins (`join`) is in `made` already.
func _line(path: PackedInt32Array, leaves_body: bool, leaves_map: bool, join: Vector2i, made: Array[Dictionary]) -> Dictionary:
	var count := path.size()
	var last := count - 1
	var points := PackedVector2Array()
	var full := PackedFloat64Array()
	for c in path:
		points.append(_at(c))
		full.append(_full[c])
		if carver and carver.drawn.has(c):   # the curve as drawn, not the grid's steps
			points[-1] = _nearest_on(carver.drawn[c].curve, points[-1])
	if join.x >= 0:
		points[last] = made[join.x].points[join.y]
		full[last] = made[join.x].level[join.y]
	for pass_ in SMOOTH_PASSES:
		var was := points.duplicate()
		for i in range(1, last):
			points[i] = (was[i - 1] + was[i] * 2.0 + was[i + 1]) * 0.25
	var level := PackedFloat32Array()
	var lowest := INF
	for i in count:
		lowest = minf(lowest, maxf(_ground(points[i]), full[i]))
		level.append(lowest)
	if not leaves_map:
		level[last] = full[last]
	for i in range(last - 1, -1, -1):   # never below what it runs into
		level[i] = maxf(level[i], level[i + 1])
	var along := PackedFloat32Array([0.0])
	for i in range(1, count):
		along.append(along[i - 1] + points[i - 1].distance_to(points[i]))
	var line := {"points": points, "level": level}
	for what in PER_POINT:
		var numbers := PackedFloat32Array()
		numbers.resize(count)
		line[what] = numbers
	var sizes: Dictionary = settings.channels
	for i in count:
		# An end point in other water, or on another line, carries its neighbour's flow.
		var c := path[clampi(i, 1 if leaves_body else 0, last if leaves_map else last - 1)]
		var flow := maxf(_flow[c], 1e-6)
		var a := maxi(i - 3, 0)
		var b := mini(i + 3, last)
		var slope := (level[a] - level[b]) / maxf(along[b] - along[a], 0.01)
		line.catchment_m2[i] = _catch[c]
		line.flow_m3s[i] = flow
		line.width_m[i] = float(sizes.width.at_1_m3s) * pow(flow, float(sizes.width.power))
		line.depth_m[i] = float(sizes.depth.at_1_m3s) * pow(flow, float(sizes.depth.power))
		line.slope[i] = slope
		line.speed_mps[i] = speed_for(flow, slope)
		if carver and carver.drawn.has(c):
			var edit: Dictionary = carver.drawn[c].edit
			line.width_m[i] = float(edit.get("width_m", line.width_m[i]))
			line.depth_m[i] = float(edit.get("depth_m", line.depth_m[i]))
	return line


## Metres a second at a mean flow (m3/s) down a slope.
func speed_for(flow: float, slope: float) -> float:
	var about: Dictionary = settings.channels.speed
	return float(about.at_1_m3s) * pow(flow, float(about.power)) * pow(maxf(slope, 0.0001) / 0.01, float(about.slope_power))


static func _nearest_on(curve: PackedVector2Array, p: Vector2) -> Vector2:
	var best := curve[0]
	for k in curve.size() - 1:
		var q := Geometry2D.get_closest_point_to_segment(p, curve[k], curve[k + 1])
		if p.distance_squared_to(q) < p.distance_squared_to(best):
			best = q
	return best


# === 6. shore distance ===

func _measure_shore(map: WaterMap) -> void:
	# In grid steps, on the ringed grid. Each point keeps the nearest edge's place and that edge's half width.
	var cells := _n * _n
	var best := PackedFloat64Array()
	best.resize(cells)
	best.fill(INF)
	var ex := PackedFloat64Array()
	ex.resize(cells)
	var ez := PackedFloat64Array()
	ez.resize(cells)
	var eh := PackedFloat64Array()
	eh.resize(cells)
	var el := PackedFloat32Array()   # the level there, and whether it's the sea's
	el.resize(cells)
	var es := PackedByteArray()
	es.resize(cells)
	var wet := PackedByteArray()     # 0 land, 1 water, 2 the ring
	wet.resize(cells)
	wet.fill(2)
	for j in range(1, _side + 1):
		for c in range(j * _n + 1, j * _n + _side + 1):
			wet[c] = 1 if _body[c] > 0 else 0
	for j in range(1, _side):
		for i in range(1, _side):
			var c := j * _n + i
			var mix := wet[c] + wet[c + 1] + wet[c + _n] + wet[c + _n + 1]
			if mix == 0 or mix == 4:
				continue
			# Where the shore cuts this square's sides, in order round it: 2 or 4 places, joined in pairs.
			var cuts := PackedVector2Array()
			var own := 0             # the body this edge is of (two that meet in a square share one level or nearly)
			for at: int in [c, c + 1, c + _n, c + _n + 1]:
				own = maxi(own, _body[at])
			var own_level: float = map.bodies[own].level
			var own_sea := 1 if map.bodies[own].kind == WaterMap.SEA else 0
			var ring: Array[Vector2i] = [Vector2i(i, j), Vector2i(i + 1, j), Vector2i(i + 1, j + 1), Vector2i(i, j + 1)]
			for k in 4:
				var a := ring[k]
				var b := ring[(k + 1) % 4]
				if wet[a.y * _n + a.x] != wet[b.y * _n + b.x]:
					cuts.append(_cut(a, b) if wet[a.y * _n + a.x] == 1 else _cut(b, a))
			for k in range(0, cuts.size(), 2):
				for y in range(maxi(j - 1, 1), mini(j + 2, _side) + 1):
					for x in range(maxi(i - 1, 1), mini(i + 2, _side) + 1):
						var p := Vector2(x, y)
						var q := Geometry2D.get_closest_point_to_segment(p, cuts[k], cuts[k + 1])
						var d := p.distance_to(q)
						var to := y * _n + x
						if d < best[to]:
							best[to] = d
							ex[to] = q.x
							ez[to] = q.y
							el[to] = own_level
							es[to] = own_sea
	for channel in map.channels:
		var points: PackedVector2Array = channel.points
		var width: PackedFloat32Array = channel.width_m
		var level: PackedFloat32Array = channel.level
		for k in points.size() - 1:
			var a := (points[k] - corner) / _step + Vector2.ONE
			var b := (points[k + 1] - corner) / _step + Vector2.ONE
			var half := width[k] * 0.5 / _step
			var reach := half + 1.5
			for y in range(maxi(floori(minf(a.y, b.y) - reach), 1), mini(ceili(maxf(a.y, b.y) + reach), _side) + 1):
				for x in range(maxi(floori(minf(a.x, b.x) - reach), 1), mini(ceili(maxf(a.x, b.x) + reach), _side) + 1):
					var to := y * _n + x
					if wet[to] != 0:
						continue
					var p := Vector2(x, y)
					var q := Geometry2D.get_closest_point_to_segment(p, a, b)
					var d := p.distance_to(q) - half
					if d < best[to]:
						best[to] = d
						ex[to] = q.x
						ez[to] = q.y
						eh[to] = half
						el[to] = level[k]
						es[to] = 0
	# Sweeps down the grid and back up, twice: each point asks the four neighbours just done for their edge.
	for sweep in 4:
		var one := 1 if sweep & 1 == 0 else -1
		var start := 1 if one == 1 else _side
		var asks := PackedInt32Array([-one, -one * _n, -one * _n - 1, -one * _n + 1])
		for row in _side:
			var j := start + row * one
			var i := start
			for column in _side:
				var c := j * _n + i
				var mine := best[c]
				var kind := wet[c]
				for o in asks:
					var d := c + o
					if best[d] >= mine or wet[d] != kind:   # one further off can hardly know a nearer edge
						continue
					var dx := i - ex[d]
					var dz := j - ez[d]
					var far := sqrt(dx * dx + dz * dz) - eh[d]
					if far < mine:
						mine = far
						best[c] = far
						ex[c] = ex[d]
						ez[c] = ez[d]
						eh[c] = eh[d]
						el[c] = el[d]
						es[c] = es[d]
				i += one
	map.shore.resize(_side * _side)
	map.near_level.resize(_side * _side)
	map.near_sea.resize(_side * _side)
	for j in _side:
		for i in _side:
			var c := (j + 1) * _n + i + 1
			var d := minf(best[c] * _step, WaterMap.FAR)
			var to := j * _side + i
			map.shore[to] = -d if wet[c] == 1 else d
			var in_body := _body[c]
			map.near_level[to] = map.bodies[in_body].level if in_body > 0 else el[c]
			map.near_sea[to] = es[c] if in_body == 0 else (1 if map.bodies[in_body].kind == WaterMap.SEA else 0)


## Where between wet point `a` and dry point `b` (places in the ringed grid) the ground first comes up through
## the water, by the 2 m heights between them.
func _cut(a: Vector2i, b: Vector2i) -> Vector2:
	var level := _full[a.y * _n + a.x]
	var from := (a - Vector2i.ONE) * _stride
	var each := b - a
	var under := level - heights[from.y * samples + from.x]
	for k in range(1, _stride + 1):
		var p := from + each * k
		var over := heights[p.y * samples + p.x] - level
		if over >= 0.0:
			var t := (k - 1 + (under / (under + over) if under + over > 0.0 else 0.0)) / _stride
			return Vector2(a) + Vector2(each) * t
		under = -over
	return Vector2(b)


func _sum_up(map: WaterMap, rounds: int) -> void:
	var area := _step * _step
	var sea := 0.0
	var standing := 0
	var standing_m2 := 0.0
	for about in map.bodies:
		if about.get("kind") == WaterMap.STANDING:
			standing += 1
			standing_m2 += about.area_m2
		elif about.get("kind") == WaterMap.SEA:
			sea = about.area_m2
	var long := 0.0
	for channel in map.channels:
		var points: PackedVector2Array = channel.points
		for k in points.size() - 1:
			long += points[k].distance_to(points[k + 1])
	var largest := 0.0
	for c in _order:
		if _salt[c] == 0:
			largest = maxf(largest, _catch[c])
	map.summary = {"land_m2": _order.size() * area - sea, "sea_m2": sea, "standing": standing, "standing_m2": standing_m2,
			"channel_m": long, "largest_catchment_m2": largest, "rounds": rounds}
