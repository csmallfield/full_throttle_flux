class_name WaterMap
extends Resource
## Where a map's water is: what WaterSolve worked out, saved with the baked StreamedMap (`water`) and read
## through GroundFields (water_at, sample("water_depth") and so on). Plain data; every query only reads.
##
## A grid of points `step` metres apart (point (i, j) at corner + (i, j) * step) holds which body each
## point is under and how far it is from the shore. The shoreline itself is finer than the grid: a body
## has one level, so near its edge a point is wet where the ground (2 m heights) is below that level.
##
##   body       the body's number at each point, 0 for none (channels are lines, not bodies)
##   shore      metres to the nearest water's edge: above 0 on land, below 0 in water. Both standing
##              water and channels count for land; a point in standing water measures to its own shore.
##              FAR where there's no water at all
##   near_level the level of the water whose edge is nearest, for every point (its own in standing water). Read with above()
##   near_sea   1 where that water is the sea
##   gentle     how far the recipe's gentle shore was laid there (WaterShores), 0..255, as far as it reaches inland and out
##   open       how far the water reaches upwind, for eight winds at every OPEN_EVERY-th point: what waves grow from.
##              Read with open_water()
##   arrive     the sea only: seconds a wave still needs to the shore, slower where it's shallow. Its lines of equal time are the
##              crests that run in on a coast, whatever its shape. ARRIVE_MOST further out, below 0 for the nearest
##              land (water running up). Empty without a sea
##   bodies     bodies[n] is body n (bodies[0] is an empty placeholder):
##                kind            SEA or STANDING
##                level           metres
##                area_m2, deepest_m
##                catchment_m2    the land draining into it, its own surface included (0 for the sea)
##                inflow_m3s, outflow_m3s   mean over a year (0 for the sea)
##                brims           full to its spill level, with an outlet
##                outlet          [x, z] the saddle it spills over (only when it brims)
##                to_body         the standing water or sea its outlet's channel reaches; 0 if the outlet
##                                is too small to be a channel there, or that ends elsewhere
##                at              [x, z] its deepest point
##                raise_bed_to_m  the recipe's deepest_m cap: the bed is to come up to this. Only when deeper, and
##                                gone once carved (deepest_m is then the new depth)
##   channels   every flowing line, each after the ones it joins:
##                points          PackedVector2Array, from the head down
##                level           the water's height at each point, never rising downstream
##                catchment_m2, flow_m3s, width_m, depth_m, slope, speed_mps   at each point. The width is the
##                                bed's (at least WaterCarver's LEAST_WIDTH once carved), the depth the middle's
##                fill            (once carved) the width the flow would take by itself as a share of width_m: far below 1
##                                is a trickle in a bed too wide for it, above 1 a full one squeezed through a narrows
##                from_body       the body it flows out of, 0 if it starts on land
##                to_body         the body it ends in, 0 if none
##                to_channel, to_point   the channel (and its point) it joins, -1 if none. Its last point is there
##                leaves_map      it runs off the map's edge
##                soaks_away      it ends in a hollow too dry to hold water
##                drawn           names of the line edits it follows
##   falls      every short drop in a channel (only once carved): {channel, point (the lip; the foot is the next
##              point), top [x, y, z] and foot [x, y, z] (the water's surface), width (metres), drop (metres), slant (metres:
##              how much further downstream the lip's left end is than its right one, seen downstream from above
##              (left is way.orthogonal()); below 0 the other way)}. Every other steep reach is rapids: see slope
##   edits      the hand edits that went in: {kind, name, points}; `problems` says which didn't, and why
##   changes    what carving did to the ground: metres added at the height samples (change())
## Numbers are places in these lists. They change whenever the land does, so don't keep them in edits or saves.

enum { NONE, SEA, STANDING, CHANNEL }

const FAR := 10000.0
const BUCKET_M := 32.0
## Channels are looked up exactly this far from their edge; further away the grid answers.
const NEAR_M := 12.0
## A channel's speed is still felt this far from its edge, fading to 0, so banks can follow it.
const BANK_M := 4.0
const TILE := 16
## above() knows nothing of water further away than this.
const ABOVE_M := 16.0
## Dry ground beside water counts as rising at least this steeply from it: a channel can run higher than the hillside next to it.
const DRY_RISE := 0.1
## `open` has one point for this many of the grid's.
const OPEN_EVERY := 2
## The longest open distance told apart, metres. Kept as a byte: the square root of its share of this.
const OPEN_MOST := 4000.0
const ARRIVE_MOST := 32.0      ## Seconds. Waves further from the shore than this know nothing of it.
const RUN_UP_MPS := 3.5        ## How fast water runs up the land, for `arrive` there.

@export var step: float = 4.0
@export var side: int = 0
@export var corner := Vector2.ZERO
@export var body: PackedInt32Array
@export var shore: PackedFloat32Array
@export var near_level: PackedFloat32Array
@export var near_sea: PackedByteArray
@export var gentle: PackedByteArray
@export var open: PackedByteArray    ## 8 for each point: winds blowing toward +x, then on by 45 degrees toward +z
@export var arrive: PackedFloat32Array
@export var bodies: Array[Dictionary]
@export var channels: Array[Dictionary]
## What the solve counted: land_m2, sea_m2, standing, standing_m2, channel_m, largest_catchment_m2, rounds.
@export var summary: Dictionary
@export var falls: Array[Dictionary]
@export var edits: Array[Dictionary]
@export var problems: PackedStringArray
## Squares of TILE cells with the (TILE + 1)^2 samples of each, for the squares where anything changed:
## change_tiles says where a square starts in `changes`, -1 if nothing did.
@export var cell: float = 2.0
@export var change_side: int = 0
@export var change_tiles: PackedInt32Array
@export var changes: PackedFloat32Array

## How it looks: the recipe's `water.look` (WaterChecks), for WaterLook.
@export var look: Dictionary

var seconds: Dictionary = {}   ## Solve time by stage. Not saved.

# The channels in one row of points, for fast reading; a segment is named by its first point.
var _levels := PackedFloat32Array()     # by body
var _points := PackedVector2Array()
var _numbers := PackedFloat32Array()    # level, half width, depth, speed for each point
var _owner := PackedInt32Array()        # channel of each point
var _buckets: Dictionary[Vector2i, PackedInt32Array] = {}


## Makes the lookups. Once, after the solve or a load, before any query.
func prepare() -> void:
	_levels.resize(bodies.size())
	for n in bodies.size():
		_levels[n] = bodies[n].get("level", 0.0)
	_points.clear()
	_numbers.clear()
	_owner.clear()
	_buckets.clear()
	for k in channels.size():
		var points: PackedVector2Array = channels[k].points
		var level: PackedFloat32Array = channels[k].level
		var width: PackedFloat32Array = channels[k].width_m
		var depth: PackedFloat32Array = channels[k].depth_m
		var speeds: PackedFloat32Array = channels[k].speed_mps
		for i in points.size():
			if i + 1 < points.size():
				var grow := maxf(width[i], width[i + 1]) * 0.5 + NEAR_M
				var low := Vector2i(((points[i].min(points[i + 1]) - Vector2.ONE * grow) / BUCKET_M).floor())
				var high := Vector2i(((points[i].max(points[i + 1]) + Vector2.ONE * grow) / BUCKET_M).floor())
				for z in range(low.y, high.y + 1):
					for x in range(low.x, high.x + 1):
						var list: PackedInt32Array = _buckets.get(Vector2i(x, z), PackedInt32Array())
						list.append(_points.size())
						_buckets[Vector2i(x, z)] = list
			_points.append(points[i])
			_numbers.append_array([level[i], width[i] * 0.5, depth[i], speeds[i]])
			_owner.append(k)


## A copy for one bake thread (the arrays are shared until written, so it's cheap).
func for_thread() -> WaterMap:
	var made := WaterMap.new()
	made.step = step
	made.side = side
	made.corner = corner
	made.body = body
	made.shore = shore
	made.near_level = near_level
	made.near_sea = near_sea
	made.gentle = gentle
	made.open = open
	made.arrive = arrive
	made.bodies = bodies
	made.channels = channels
	made.summary = summary
	made.look = look
	made.falls = falls
	made.cell = cell
	made.change_side = change_side
	made.change_tiles = change_tiles
	made.changes = changes
	made._levels = _levels
	made._points = _points
	made._numbers = _numbers
	made._owner = _owner
	made._buckets = _buckets.duplicate(true)
	return made


## The body whose standing water (or sea) covers `xz`, where the ground is `ground` high; 0 if none does.
func body_at(xz: Vector2, ground: float) -> int:
	var fx := clampf((xz.x - corner.x) / step, 0.0, side - 1.001)
	var fz := clampf((xz.y - corner.y) / step, 0.0, side - 1.001)
	var i := int(fx)
	var j := int(fz)
	var a := j * side + i
	var b00 := body[a]
	var b10 := body[a + 1]
	var b01 := body[a + side]
	var b11 := body[a + side + 1]
	if (b00 | b10 | b01 | b11) == 0:
		return 0
	if b00 == b10 and b00 == b01 and b00 == b11:
		return b00 if _levels[b00] > ground else 0
	# The nearest corner's first; a neighbour's water only where the ground is below its level.
	var u := fx - i
	var v := fz - j
	var corners := PackedInt32Array([b00, b10, b01, b11])
	var found := 0
	var best := INF
	for k in 4:
		var n := corners[k]
		if n == 0 or _levels[n] <= ground:
			continue
		var du := u - (k & 1)
		var dv := v - (k >> 1)
		var d := du * du + dv * dv
		if d < best:
			best = d
			found = n
	return found


func level_of(n: int) -> float:
	return _levels[n]


## Metres to the nearest water's edge, below 0 in water (see `shore`).
func distance(xz: Vector2) -> float:
	var fx := clampf((xz.x - corner.x) / step, 0.0, side - 1.001)
	var fz := clampf((xz.y - corner.y) / step, 0.0, side - 1.001)
	var i := int(fx)
	var a := int(fz) * side + i
	var u := fx - i
	var v := fz - int(fz)
	var d := lerpf(lerpf(shore[a], shore[a + 1], u), lerpf(shore[a + side], shore[a + side + 1], u), v)
	if absf(d) < NEAR_M and not _buckets.is_empty():
		d = minf(d, _nearest(xz).z)
	return d


## How far `ground` stands above the water nearest to `xz`: below 0 under water, never below 0 on dry ground, FAR further than ABOVE_M from any.
func above(xz: Vector2, ground: float) -> float:
	var fx := clampf((xz.x - corner.x) / step, 0.0, side - 1.001)
	var fz := clampf((xz.y - corner.y) / step, 0.0, side - 1.001)
	var a := int(fz + 0.5) * side + int(fx + 0.5)
	var off := shore[a]
	if off > ABOVE_M + step or near_level.is_empty():
		return FAR
	if off < -2.0 * step:
		return ground - _levels[body[a]]
	var n := body_at(xz, ground)
	if n > 0:
		return ground - _levels[n]
	var near := _nearest(xz)
	if near.x >= 0.0 and near.z < maxf(off, 0.0) + step * 0.5 and (near.z <= 0.0 or body[a] == 0):
		var i := int(near.x) * 4
		var over := ground - lerpf(_numbers[i], _numbers[i + 4], near.y)
		return over if near.z <= 0.0 else maxf(over, near.z * DRY_RISE)
	return maxf(ground - near_level[a], maxf(off, 0.0) * DRY_RISE)


## How high the water nearest to `xz` wets the ground over its level, in metres: a channel by its speed, standing water by how far
## waves can grow on it. Not the sea, whose waves say that themselves.
func splash(xz: Vector2) -> float:
	var fast := speed(xz)
	if fast > 0.0:
		return clampf(0.1 + 0.09 * fast, 0.0, 0.6)
	var bytes := open_bytes(xz)
	var most := 0
	for wind in 8:
		most = maxi(most, bytes[wind])
	var share := most / 255.0
	return 0.08 + 0.32 * clampf(sqrt(share * share * OPEN_MOST / 600.0), 0.0, 1.0)


## 0..1: how far the water nearest to `xz` is the sea, and how gentle its shore was made.
func sea_share(xz: Vector2) -> float:
	return _byte(near_sea, xz) if not near_sea.is_empty() else 0.0


func gentle_at(xz: Vector2) -> float:
	return _byte(gentle, xz) / 255.0 if not gentle.is_empty() else 0.0


func _byte(of: PackedByteArray, xz: Vector2) -> float:
	var fx := clampf((xz.x - corner.x) / step, 0.0, side - 1.001)
	var fz := clampf((xz.y - corner.y) / step, 0.0, side - 1.001)
	var a := int(fz) * side + int(fx)
	if of[a] == of[a + 1] and of[a] == of[a + side] and of[a] == of[a + side + 1]:
		return of[a]
	var u := fx - int(fx)
	return lerpf(lerpf(of[a], of[a + 1], u), lerpf(of[a + side], of[a + side + 1], u), fz - int(fz))


## The nearest channel within NEAR_M of its edge: {channel, point (the segment's first), along 0..1, from_edge
## (below 0 inside), middle (metres to the middle line), half, level, depth, speed, flow (unit vector)}, or {}.
func channel_at(xz: Vector2) -> Dictionary:
	var near := _nearest(xz)
	if near.x < 0.0:
		return {}
	var i := int(near.x)
	var t := near.y
	var a := i * 4
	var half := lerpf(_numbers[a + 1], _numbers[a + 5], t)
	var first := i
	while first > 0 and _owner[first - 1] == _owner[i]:
		first -= 1
	return {"channel": _owner[i], "point": i - first, "along": t, "from_edge": near.z, "middle": near.z + half, "half": half,
			"level": lerpf(_numbers[a], _numbers[a + 4], t), "depth": lerpf(_numbers[a + 2], _numbers[a + 6], t),
			"speed": lerpf(_numbers[a + 3], _numbers[a + 7], t), "flow": _points[i].direction_to(_points[i + 1])}


## The level of the channel whose bed `xz` is in, -INF outside one.
func channel_level(xz: Vector2) -> float:
	var near := _nearest(xz)
	if near.x < 0.0 or near.z >= 0.0:
		return -INF
	var a := int(near.x) * 4
	return lerpf(_numbers[a], _numbers[a + 4], near.y)


## Metres carving added to the ground at a point (below 0 where it dug), bilinear between the samples.
func change(x: float, z: float) -> float:
	var fx: float = (x - corner.x) / cell
	var fz: float = (z - corner.y) / cell
	var i: int = floori(fx)
	var j: int = floori(fz)
	var tx: int = i >> 4
	var tz: int = j >> 4
	if tx < 0 or tz < 0 or tx >= change_side or tz >= change_side:
		return 0.0
	var start: int = change_tiles[tz * change_side + tx]
	if start < 0:
		return 0.0
	var a: int = start + (j & 15) * 17 + (i & 15)
	var u: float = fx - i
	return lerpf(lerpf(changes[a], changes[a + 1], u), lerpf(changes[a + 17], changes[a + 18], u), fz - j)


## Works out `open` from `body`. A wind's distance is the one from the point upwind of it plus a step, so each wind is
## one walk over the grid. A quarter of each neighbouring wind goes in: waves don't come from one line alone. Land
## next to water takes the most of its neighbours', since meshes reach under the bank.
func measure_open() -> void:
	var n := open_side()
	var count := n * n
	var bodies_at := PackedInt32Array()
	bodies_at.resize(count)
	for j in n:
		for i in n:
			bodies_at[j * n + i] = body[j * OPEN_EVERY * side + i * OPEN_EVERY]
	var metres: Array[PackedFloat32Array] = []
	for wind in 8:
		var way := Vector2i(Vector2.from_angle(wind * PI / 4.0).round())
		var long := step * OPEN_EVERY * Vector2(way).length()
		var far := PackedFloat32Array()
		far.resize(count)
		var back := way.y * n + way.x
		for jj in n:
			var j := jj if way.y >= 0 else n - 1 - jj
			var j_in := j - way.y >= 0 and j - way.y < n
			for ii in n:
				var i := ii if way.x >= 0 else n - 1 - ii
				var a := j * n + i
				var here := bodies_at[a]
				if here == 0:
					continue
				if not j_in or i - way.x < 0 or i - way.x >= n:
					far[a] = OPEN_MOST if bodies[here].kind == SEA else long * 0.5   # off the map the sea goes on
				elif bodies_at[a - back] == here:
					far[a] = minf(far[a - back] + long, OPEN_MOST)
				else:
					far[a] = long * 0.5
		metres.append(far)
	open.resize(count * 8)
	for a in count:
		if bodies_at[a] > 0:
			for wind in 8:
				var m: float = metres[wind][a] * 0.5 + (metres[(wind + 1) & 7][a] + metres[(wind + 7) & 7][a]) * 0.25
				open[a * 8 + wind] = clampi(roundi(sqrt(m / OPEN_MOST) * 255.0), 1, 255)
	for again in 2:
		var before := open.duplicate()
		for j in n:
			for i in n:
				var a := j * n + i
				if before[a * 8] > 0:
					continue
				for z in range(maxi(j - 1, 0), mini(j + 2, n)):
					for x in range(maxi(i - 1, 0), mini(i + 2, n)):
						var b := (z * n + x) * 8
						if before[b] > 0:
							for wind in 8:
								open[a * 8 + wind] = maxi(open[a * 8 + wind], before[b + wind])


## Works out `arrive` from the ground's height at each point: from the shoreline outward, each point takes the earliest way in over
## its neighbours (the eikonal equation, by sweeps down the grid and back). Needs `shore` and `body`.
func measure_arrival(ground: PackedFloat32Array) -> void:
	var sea := 0
	for n in bodies.size():
		if bodies[n].get("kind") == SEA:
			sea = n
	if sea == 0:
		return
	var level: float = bodies[sea].level
	arrive.resize(side * side)
	arrive.fill(ARRIVE_MOST)
	var cost := PackedFloat32Array()     # seconds to cross a step at each point
	cost.resize(side * side)
	var rows := PackedInt32Array()       # the points to work out, row after row
	var known := PackedInt32Array()
	var reach := ARRIVE_MOST * wave_speed(1000.0)
	for j in side:
		for i in side:
			var a := j * side + i
			var edge := i == 0 or j == 0 or i == side - 1 or j == side - 1
			if body[a] != sea:
				if shore[a] < step * 3.0:
					arrive[a] = -shore[a] / RUN_UP_MPS     # only where the sea is next to it, see below
				continue
			var off := -shore[a]
			if off > reach:
				continue
			var speed := wave_speed(level - ground[a])
			cost[a] = step / speed
			var beside := not edge and (body[a - 1] != sea or body[a + 1] != sea or body[a - side] != sea or body[a + side] != sea
					or body[a - side - 1] != sea or body[a - side + 1] != sea or body[a + side - 1] != sea or body[a + side + 1] != sea)
			if beside:
				arrive[a] = off / wave_speed((level - ground[a]) * 0.5)
				known.append(a)
			elif not edge:
				rows.append(a)
	var columns := rows.duplicate()      # the same points, each row backward
	var first := 0
	while first < columns.size():
		var last := first
		@warning_ignore("integer_division")
		while last + 1 < columns.size() and columns[last + 1] / side == columns[first] / side:
			last += 1
		var low := first
		var high := last
		while low < high:
			var swap := columns[low]
			columns[low] = columns[high]
			columns[high] = swap
			low += 1
			high -= 1
		first = last + 1
	# A sweep's neighbours include land, whose arrival is below 0: a point there isn't a way in.
	var times := arrive.duplicate()
	for a in times.size():
		if body[a] != sea:
			times[a] = ARRIVE_MOST
	var count := rows.size()
	for sweep in 8:
		var list := rows if sweep & 1 == 0 else columns
		var back := sweep & 3 == 1 or sweep & 3 == 2
		var changed := false
		for k in count:
			var a := list[count - 1 - k if back else k]
			var x := times[a - 1]
			if times[a + 1] < x:
				x = times[a + 1]
			var z := times[a - side]
			if times[a + side] < z:
				z = times[a + side]
			var f := cost[a]
			var t := x - z
			if t >= f:
				t = z + f
			elif t <= -f:
				t = x + f
			else:
				t = (x + z + sqrt(2.0 * f * f - t * t)) * 0.5
			if t < times[a]:
				times[a] = t
				changed = true
		if not changed and sweep >= 3:
			break
	for a in times.size():
		if body[a] == sea:
			arrive[a] = minf(times[a], ARRIVE_MOST)


## How fast a wave 8.5 s long goes in water this deep, m/s (Fenton and McKee 1990): sea_speed of sea_waves.gdshaderinc.
static func wave_speed(depth: float) -> float:
	return 13.2706 * pow(tanh(pow(maxf(depth, 0.3) * 0.0557, 0.75)), 0.666667)


func open_side() -> int:
	@warning_ignore("integer_division")
	return (side - 1) / OPEN_EVERY + 1


## The eight bytes of `open` at a place, bilinear.
func open_bytes(xz: Vector2) -> PackedByteArray:
	var n := open_side()
	var at := ((xz - corner) / (step * OPEN_EVERY)).clamp(Vector2.ZERO, Vector2.ONE * (n - 1.001))
	var a := (int(at.y) * n + int(at.x)) * 8
	var u := at.x - int(at.x)
	var v := at.y - int(at.y)
	var out := PackedByteArray()
	for wind in 8:
		out.append(roundi(lerpf(lerpf(open[a + wind], open[a + 8 + wind], u), lerpf(open[a + n * 8 + wind], open[a + n * 8 + 8 + wind], u), v)))
	return out


## Metres of open water upwind of a place, for a wind blowing toward `direction` (x, z). 0 away from water.
func open_water(xz: Vector2, direction: Vector2) -> float:
	var bytes := open_bytes(xz)
	var turn := fposmod(direction.angle() / (PI / 4.0), 8.0)
	var wind := int(turn) & 7
	var share := lerpf(bytes[wind], bytes[(wind + 1) & 7], turn - int(turn)) / 255.0
	return share * share * OPEN_MOST


## The channel's speed at `xz` in metres a second, full inside it and fading to 0 over BANK_M beyond its edge.
func speed(xz: Vector2) -> float:
	if not _near_edge(xz):
		return 0.0
	var near := _nearest(xz)
	if near.x < 0.0 or near.z >= BANK_M:
		return 0.0
	var a := int(near.x) * 4
	return lerpf(_numbers[a + 3], _numbers[a + 7], near.y) * (1.0 - clampf(near.z / BANK_M, 0.0, 1.0))


## Whether a channel's edge might be within BANK_M: a quick look at the grid.
func _near_edge(xz: Vector2) -> bool:
	var i := clampi(roundi((xz.x - corner.x) / step), 0, side - 1)
	var j := clampi(roundi((xz.y - corner.y) / step), 0, side - 1)
	return shore.is_empty() or shore[j * side + i] < BANK_M + step * 1.5


## The segment whose edge is nearest, within NEAR_M: (its first point, along it 0..1, metres from the edge),
## or (-1, 0, INF).
func _nearest(xz: Vector2) -> Vector3:
	var best := Vector3(-1.0, 0.0, INF)
	var list: PackedInt32Array = _buckets.get(Vector2i((xz / BUCKET_M).floor()), PackedInt32Array())
	for i in list:
		var a := _points[i]
		var ab := _points[i + 1] - a
		var long := ab.length_squared()
		var t := clampf((xz - a).dot(ab) / long, 0.0, 1.0) if long > 0.0 else 0.0
		var d := xz.distance_to(a + ab * t) - lerpf(_numbers[i * 4 + 1], _numbers[i * 4 + 5], t)
		if d < best.z:
			best = Vector3(i, t, d)
	return best if best.z < NEAR_M else Vector3(-1.0, 0.0, INF)
