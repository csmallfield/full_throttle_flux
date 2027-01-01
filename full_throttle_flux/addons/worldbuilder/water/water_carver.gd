extends RefCounted
## Shapes the ground for its water, and takes the hand edits for water (WaterEditChecks) into the solve. WaterSolve
## calls it twice: plan() before it decides where water goes, carve() once every channel has its line. Both
## change the solve's 2 m heights; what changed is kept in the WaterMap (`changes`), and GroundFields.height_at adds
## it to the recipe's own height at any point, so baked and worked-out heights agree. One thread; the only
## randomness is Hash64's, for how far apart falls stand.
##
## plan():
##   areas   dug to their depth below their level, with a shelf at the edge; their rim is built up or cut to the
##           level. They always stand full, and their way out (where the flood leaves them) is laid down to the level
##   lines   laid onto the solve's grid as one path that never climbs, which the flow must follow. A line or area
##           that needs a deeper cut than its limit is left out and reported in `problems`
## carve():
##   beds too deep    standing water over the recipe's deepest_m: the bed comes up, keeping its shape flattened
##                    (the first half of the allowed depth is untouched, so the shore stays where it was)
##   shores           the recipe's profile for the land's edge (WaterShores), which never moves the waterline
##   levels           each channel's water lies below the ground in its middle and on both its sides, never rises
##                    downstream, and meets the water it leaves and the water it runs into at their own level
##   rapids           everywhere the water's surface follows the ground's slope along it, smoothed
##   falls            only where that is steeper than FALL_SLOPE, far apart: a drop of uneven height (WaterMap.falls), a
##                    nearly flat pool cut into the slope below it until the ground has come down too, then rapids
##                    again. Where the ground is close to a cliff most of the drop stays one long slide
##   width            narrower where it's steep, wider where it's calm, and a little uneven
##   cross-section    a round-bottomed bed, a lip a little above the water, and banks that rise ever more steeply until
##                    they meet the ground, gentler for wider channels. Where the ground beside the bed is lower than the water, a low bank is
##                    built. Under standing water a channel only lowers the ground

const WaterEditChecks := preload("res://addons/worldbuilder/rules/water_edit_checks.gd")
const WaterShores := preload("res://addons/worldbuilder/water/water_shores.gd")

## The ground has one height every 2 m: no bed is narrower or shallower than this.
const LEAST_WIDTH := 2.4
const LEAST_DEPTH := 0.2
const LEAST_DUG := 1.9         ## Half the width that's dug at least: a line can pass 1.4 m from every sample beside it.
const FALL_SLOPE := 0.21       ## About 12 degrees: falls only where the water would run steeper than this.
const LEAST_FALL := 0.6        ## Metres.
const FALLS_APART := 26.0      ## Metres from one fall to the next, or FALLS_WIDTHS widths, times 0.6 to 1.8.
const FALLS_WIDTHS := 4.0
const PACE := 10.0             ## Metres over which a channel's slope is judged.
const BANK_REACH := 10.0       ## Banks are shaped at most this far from the bed's edge (twice that for wide channels).
const AREA_BANK := 12.0
const UNDERCUT := 1.3          ## Ground samples a fall's bed is cut back under its lip.
const STRIP := 2.0             ## Metres: less ground than this between two beds holds neither apart.
const SLIP := 0.002            ## Metres a laid path falls at each grid point.

var edits: Array[Dictionary] = []     ## GroundRecipe.water_edits
var map_seed: int = 0
var problems := PackedStringArray()
var placed: Array[Dictionary] = []    ## Each edit as it went in: {kind, name, points (its line, its outline or its place)}
var drawn: Dictionary[int, Dictionary] = {}   ## Solve grid point -> the line edit laid over it.

var _solve: WaterSolve
var _land: PackedFloat32Array         ## The heights before any of this.
var _samples: int
var _cell: float
var _corner: Vector2
var _touched := PackedByteArray()     ## By tile of the WaterMap's changes.
var _tiles: int


# === before the solve ===

func plan(solve: WaterSolve) -> void:
	_solve = solve
	_land = solve.heights.duplicate()
	_samples = solve.samples
	_cell = solve.cell
	_corner = solve.corner
	@warning_ignore("integer_division")
	_tiles = (_samples - 1) / WaterMap.TILE + 1
	_touched.resize(_tiles * _tiles)
	var held: Array[Dictionary] = []
	var lines: Array[Dictionary] = []
	var parched: Array[Dictionary] = []
	for edit in edits:
		match edit.kind:
			"water_spring":
				var at := Vector2(edit.at_m[0], edit.at_m[1])
				solve.springs.append([at, float(edit.flow_m3s)])
				placed.append({"kind": edit.kind, "name": edit.name, "points": PackedVector2Array([at]), "flow_m3s": float(edit.flow_m3s)})
			"water_dry":
				var shape := _Shape.new(edit)
				parched.append({"shape": shape})
				placed.append({"kind": edit.kind, "name": edit.name, "points": shape.outline()})
			"water_area":
				var dug := _dig(edit)
				if not dug.is_empty():
					held.append(dug)
			"water_line":
				lines.append(edit)
	if not parched.is_empty():
		solve.dry = func(p: Vector2) -> bool:
			return parched.any(func(each: Dictionary) -> bool: return each.shape.holds(p))
	if held.is_empty() and lines.is_empty():
		return
	solve._take_heights()
	solve._flood()   # the land as it is: what stands full, and the ways out
	for dug in held:
		_lay_outlet(dug)
	for edit in lines:
		_lay_line(edit)


## Digs an area into the heights: {cells (the solve's grid points in it), level, name, limit}, or {} if it can't be.
func _dig(edit: Dictionary) -> Dictionary:
	var shape := _Shape.new(edit)
	var low := _sample_at(shape.bounds.position - Vector2.ONE * AREA_BANK)
	var high := _sample_at(shape.bounds.end + Vector2.ONE * AREA_BANK)
	var wide := high.x - low.x + 1
	var inside := shape.distances(low, high, _corner, _cell)   # metres in from the edge, below 0 outside
	var level := INF
	var broadest := 0.0
	for j in range(low.y, high.y + 1):
		for i in range(low.x, high.x + 1):
			var e := inside[(j - low.y) * wide + i - low.x]
			broadest = maxf(broadest, e)
			if e <= 0.0 and e > -2.0 * _cell:
				level = minf(level, _solve.heights[j * _samples + i] - 0.05)
	if broadest <= 0.0:
		problems.append("%s: the shape holds no ground point (they are %s m apart); make it larger" % [edit.file, _cell])
		return {}
	if edit.has("level_m"):
		level = float(edit.level_m)
	var depth := float(edit.depth_m)
	var shelf := minf(depth * 4.0, broadest)
	var bumps := FastNoiseLite.new()
	bumps.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	bumps.fractal_type = FastNoiseLite.FRACTAL_NONE
	bumps.seed = map_seed
	bumps.frequency = 1.0 / maxf(broadest, 12.0)
	var new := PackedFloat64Array()
	new.resize(inside.size())
	var worst := 0.0
	var where := Vector2.ZERO
	for j in range(low.y, high.y + 1):
		for i in range(low.x, high.x + 1):
			var k := (j - low.y) * wide + i - low.x
			var e := inside[k]
			var p := _corner + Vector2(i, j) * _cell
			var h := _solve.heights[j * _samples + i]
			new[k] = h
			if e > 0.0:
				var x := minf(e / shelf, 1.0)
				var bed := level - depth * x * (2.0 - x) * (0.9 + 0.1 * bumps.get_noise_2d(p.x, p.y))
				if h > bed:
					new[k] = bed
			elif e > -AREA_BANK:
				var out := -e
				new[k] = minf(h, level + 0.15 * minf(out, 1.0) + out * 0.45 + out * out * 0.06)
				if out < 6.0:
					new[k] = maxf(new[k], level + 0.3 - maxf(out - 2.0, 0.0) * 0.5)
			if h - new[k] > worst:
				worst = h - new[k]
				where = p
	if worst > float(edit.get("deepest_cut_m", WaterEditChecks.AREA_CUT_M)):
		problems.append("%s: left out: it would cut %.1f m into the ground at (%.0f, %.0f); the limit is %.1f (deepest_cut_m)" % [
				edit.file, worst, where.x, where.y, float(edit.get("deepest_cut_m", WaterEditChecks.AREA_CUT_M))])
		return {}
	var cells := PackedInt32Array()
	for j in range(low.y, high.y + 1):
		for i in range(low.x, high.x + 1):
			var k := (j - low.y) * wide + i - low.x
			_put(i, j, new[k])
			if inside[k] > 0.0 and i % _solve._stride == 0 and j % _solve._stride == 0:
				@warning_ignore("integer_division")
				cells.append((j / _solve._stride + 1) * _solve._n + i / _solve._stride + 1)
	placed.append({"kind": edit.kind, "name": edit.name, "points": shape.outline()})
	for c in cells:
		_solve._held[c] = 1
	return {"cells": cells, "level": level, "edit": edit}


## Lays the way out of a dug area down to its level, so that it stands at that level and no higher.
func _lay_outlet(dug: Dictionary) -> void:
	var cells: PackedInt32Array = dug.cells
	if cells.is_empty():
		return
	var c := cells[0]
	for each in cells:
		if _solve._z[each] < _solve._z[c]:
			c = each
	var level: float = dug.level
	var path := PackedInt32Array()
	var worst := 0.0
	var where := c
	while c >= 0:
		if path.is_empty() and _solve._z[c] <= level and _solve._held[c] == 1:
			c = _solve._back[c]   # still in it
			continue
		var to := level - SLIP * (path.size() + 1)
		if _solve._salt[c] == 1 or (_solve._held[c] == 0 and _solve._z[c] <= to):
			break
		if _solve._z[c] - to > worst:
			worst = _solve._z[c] - to
			where = c
		path.append(c)
		c = _solve._back[c]
	var limit := float(dug.edit.get("deepest_cut_m", WaterEditChecks.AREA_CUT_M))
	if worst > limit:
		var p := _solve._at(where)
		problems.append("%s: no outlet cut: it would go %.1f m into the ground at (%.0f, %.0f); the limit is %.1f (deepest_cut_m)" % [
				dug.edit.file, worst, p.x, p.y, limit])
		return
	for k in path.size():
		_solve._z[path[k]] = minf(_solve._z[path[k]], level - SLIP * (k + 1))
		if k + 1 < path.size():
			_solve._led[path[k]] = path[k + 1]


func _lay_line(edit: Dictionary) -> void:
	var given := PackedVector2Array()
	for each: Array in edit.points_m:
		given.append(Vector2(each[0], each[1]))
	var curve := GroundEdits.tessellate(given)
	var path := _grid_path(curve)
	var heights := PackedFloat64Array()
	var last := INF
	var worst := 0.0
	var where := path[0]
	for k in path.size():
		var c := path[k]
		if _solve._salt[c] == 1 or drawn.has(c):
			path = path.slice(0, k + 1)   # it feeds what it meets
			break
		last = minf(last - SLIP, _solve._full[c])
		heights.append(last)
		if _solve._full[c] - last > worst:
			worst = _solve._full[c] - last
			where = c
	var limit := float(edit.get("deepest_cut_m", WaterEditChecks.LINE_CUT_M))
	if worst > limit:
		var p := _solve._at(where)
		problems.append("%s: left out: to run downhill it needs a cut %.1f m deep at (%.0f, %.0f); the limit is %.1f (deepest_cut_m)" % [
				edit.file, worst, p.x, p.y, limit])
		return
	if heights.size() < 2:
		problems.append("%s: left out: it starts in other water" % edit.file)
		return
	for k in heights.size():
		var c := path[k]
		_solve._z[c] = minf(_solve._z[c], heights[k])
		_solve._led[c] = path[k + 1] if k + 1 < path.size() else -1
		_solve._kept[c] = 1
		drawn[c] = {"edit": edit, "curve": curve}
	if edit.has("flow_m3s"):
		_solve.springs.append([_solve._at(path[0]), float(edit.flow_m3s)])
	placed.append({"kind": edit.kind, "name": edit.name, "points": curve})


## The solve's grid points along a curve, each beside the last (never diagonally, so nothing crosses it). Loops
## are cut off.
func _grid_path(curve: PackedVector2Array) -> PackedInt32Array:
	var path := PackedInt32Array()
	var place := {}
	var at := Vector2i.ZERO
	for k in curve.size():
		var to := Vector2i(((curve[k] - _corner) / _solve._step).round()).clamp(Vector2i.ZERO, Vector2i.ONE * (_solve._side - 1))
		if k == 0:
			at = to
			path.append((at.y + 1) * _solve._n + at.x + 1)
			place[path[0]] = 0
		while at != to:
			var d := to - at
			at += Vector2i(signi(d.x), 0) if absi(d.x) >= absi(d.y) else Vector2i(0, signi(d.y))
			var c := (at.y + 1) * _solve._n + at.x + 1
			if place.has(c):
				for each in path.slice(int(place[c]) + 1):
					place.erase(each)
				path = path.slice(0, int(place[c]) + 1)
			else:
				place[c] = path.size()
				path.append(c)
	return path


# === after the solve ===

func carve(map: WaterMap) -> void:
	map.prepare()   # for body_at
	_raise_beds(map)
	if not _solve.settings.get("shores", {}).is_empty():
		WaterShores.new(self, _solve, map).shape()
	for k in map.channels.size():
		_halve(map.channels[k])
	map.falls.clear()
	for k in map.channels.size():
		_set_levels(map, k)
	_cut(map)
	map.edits = placed
	map.problems = problems
	_keep_changes(map)


func _raise_beds(map: WaterMap) -> void:
	for n in map.bodies.size():
		var about := map.bodies[n]
		if not about.has("raise_bed_to_m"):
			continue
		var level: float = about.level
		var most := level - float(about.raise_bed_to_m)
		var deepest := 0.0
		var found := PackedInt32Array()
		for c in map.body.size():
			if map.body[c] != n:
				continue
			@warning_ignore("integer_division")
			var at := Vector2i(c % map.side, c / map.side) * _solve._stride
			for j in range(at.y, mini(at.y + _solve._stride, _samples)):
				for i in range(at.x, mini(at.x + _solve._stride, _samples)):
					var s := j * _samples + i
					if level - _solve.heights[s] > most * 0.5:
						found.append(s)
						deepest = maxf(deepest, level - _solve.heights[s])
		# From half the allowed depth on: starts at the old slope and reaches `most` where it was deepest.
		var half := most * 0.5
		var bend := maxf(((deepest - half) / half - 1.0) / maxf(deepest - half, 0.001), 0.0)
		for s in found:
			var x := level - _solve.heights[s] - half
			@warning_ignore("integer_division")
			_put(s % _samples, s / _samples, level - half - x / (1.0 + bend * x))
		about.deepest_m = minf(deepest, most)
		about.erase("raise_bed_to_m")


## Twice as many points, so that a fall can be as short as the ground allows.
func _halve(line: Dictionary) -> void:
	var count: int = line.points.size()
	for what: String in ["points", "level"] + WaterSolve.PER_POINT:
		var was: Variant = line[what]
		var now: Variant = PackedVector2Array() if what == "points" else PackedFloat32Array()
		for i in count:
			now.append(was[i])
			if i + 1 < count:
				now.append((was[i] + was[i + 1]) * 0.5)
		line[what] = now
	if line.to_channel >= 0:
		line.to_point *= 2


## The level of the water and the shape of the bed along channel `k`. What it joins is done already.
func _set_levels(map: WaterMap, k: int) -> void:
	var line := map.channels[k]
	var points: PackedVector2Array = line.points
	var count := points.size()
	var last := count - 1
	var along := PackedFloat32Array([0.0])
	for i in range(1, count):
		along.append(along[i - 1] + points[i - 1].distance_to(points[i]))
	var base := _smooth(line.width_m)
	var depth: PackedFloat32Array = line.depth_m
	for i in count:
		depth[i] = maxf(depth[i], LEAST_DEPTH)
	depth = _smooth(depth)
	# The width depends on how steep the water runs and how steep it can run on the width: so twice.
	var level := PackedFloat32Array()
	for i in count:
		level.append(_solve._ground(points[i]))
	var falls: Array[Dictionary] = []
	var width := PackedFloat32Array()
	for pass_ in 2:
		width = _widths(base, level, along, points, falls)
		falls.clear()
		level = _profile(map, line, along, width, depth, falls)
	for fall in falls:
		fall.channel = k
		map.falls.append(fall)
	var bed := INF
	for i in count:
		bed = minf(bed, level[i] - depth[i])
		depth[i] = level[i] - bed
	var slope: PackedFloat32Array = line.slope
	var speed: PackedFloat32Array = line.speed_mps
	for i in count:
		var a := maxi(i - 2, 0)
		var b := mini(i + 2, last)
		slope[i] = (level[a] - level[b]) / maxf(along[b] - along[a], 0.01)
		speed[i] = _solve.speed_for(line.flow_m3s[i], slope[i])
	var fill := PackedFloat32Array()
	for i in count:
		fill.append(base[i] / width[i])
	line.fill = fill
	line.width_m = width
	line.depth_m = depth
	line.level = level
	line.slope = slope
	line.speed_mps = speed


## 0.7 to 1.4 times the flow's own width: narrow where the water runs steeply, wide where it's calm and below falls.
func _widths(base: PackedFloat32Array, level: PackedFloat32Array, along: PackedFloat32Array, points: PackedVector2Array,
		falls: Array[Dictionary]) -> PackedFloat32Array:
	var count := base.size()
	var out := PackedFloat32Array()
	for i in count:
		var a := _step_from(along, i, -PACE * 0.5)
		var b := _step_from(along, i, PACE * 0.5)
		var steep := (level[a] - level[b]) / maxf(along[b] - along[a], 0.01)
		var times := lerpf(1.22, 0.8, smoothstep(0.02, 0.3, steep))
		# A value every three widths along it, blended.
		var place := along[i] / maxf(base[i] * 3.0, 10.0)
		var from := floori(place)
		var mark := Vector2i(points[0].floor())
		times *= lerpf(lerpf(0.86, 1.14, Hash64.channel(map_seed, "width", mark, from, 0)),
				lerpf(0.86, 1.14, Hash64.channel(map_seed, "width", mark, from + 1, 0)), smoothstep(0.0, 1.0, place - from))
		for fall in falls:
			var past := along[i] - along[fall.point + 1]
			if past > -2.0 and past < base[i] * 1.5:
				times *= 1.15
		out.append(maxf(base[i] * clampf(times, 0.7, 1.4), LEAST_WIDTH))
	return _smooth(out)


## The point about `far` metres along from point i (below 0: upstream), at least one away where there is one.
static func _step_from(along: PackedFloat32Array, i: int, far: float) -> int:
	var k := i
	if far < 0.0:
		while k > 0 and (k == i or along[i] - along[k] < -far):
			k -= 1
	else:
		while k < along.size() - 1 and (k == i or along[k] - along[i] < far):
			k += 1
	return k


## The water's level at each point, and the falls in it (into `falls`).
func _profile(map: WaterMap, line: Dictionary, along: PackedFloat32Array, width: PackedFloat32Array, depth: PackedFloat32Array,
		falls: Array[Dictionary]) -> PackedFloat32Array:
	var points: PackedVector2Array = line.points
	var count := points.size()
	var last := count - 1
	# Both ends lie in other water: they take its level.
	var first := mini(2, last) if line.from_body > 0 else 0
	var top: float = map.bodies[line.from_body].level if line.from_body > 0 else INF
	var bottom := -INF
	var free_to := last
	var joined := PackedFloat32Array()
	joined.resize(count)
	if line.to_channel >= 0:
		var other := map.channels[line.to_channel]
		joined[last] = other.level[line.to_point]
		free_to = last - 1
		# From where the two beds touch on, or the strip between them is under a ground sample wide, it's the
		# other's water.
		while free_to > first:
			var there := _level_beside(points[free_to], other, line.to_point, width[free_to] * 0.5 + STRIP)
			if there == -INF:
				break
			joined[free_to] = maxf(there, joined[free_to + 1])
			free_to -= 1
		bottom = joined[free_to + 1]
	elif line.to_body > 0:
		bottom = map.bodies[line.to_body].level
		free_to = last - 1
		while free_to > first and map.body_at(points[free_to], _solve._ground(points[free_to])) == line.to_body:
			free_to -= 1
		for i in range(free_to + 1, count):
			joined[i] = bottom
	# The highest the water may lie: under the ground in the middle and on the lower of its two sides.
	var under := PackedFloat64Array()
	var lowest := top
	for i in count:
		if i > first and i <= free_to:
			var side := (points[mini(i + 1, last)] - points[maxi(i - 1, 0)]).orthogonal().normalized()
			var half := width[i] * 0.5
			var ground := _solve._ground(points[i])
			for way: float in [-1.0, 1.0]:
				ground = minf(ground, maxf(_solve._ground(points[i] + side * way * (half + 1.5)), _solve._ground(points[i] + side * way * (half + 3.0))))
			lowest = minf(lowest, ground - _free(depth[i]))
		elif i == 0 and line.from_body == 0:
			lowest = _solve._ground(points[0]) - _free(depth[0])
		under.append(maxf(lowest, bottom) if i <= free_to else joined[i])
	# Smoothed without rising above it: as it never climbs, the mean of what lies ahead is never higher than here.
	var level := PackedFloat32Array()
	for i in count:
		if i <= first or i > free_to:
			level.append(under[i])
			continue
		# Less far on steep ground, where looking ahead cuts deep.
		var pace := _step_from(along, i, PACE)
		var steep := (under[i] - under[pace]) / maxf(along[pace] - along[i], 0.01)
		var ahead := minf(clampf(width[i], 4.0, 10.0) * lerpf(1.0, 0.35, smoothstep(0.2, 0.8, steep)), along[i] - along[first])
		var sum := 0.0
		var long := 0.0
		for j in range(i, last):
			var piece := minf(along[j + 1], along[i] + ahead) - along[j]
			if piece <= 0.0:
				break
			var t := piece / maxf(along[j + 1] - along[j], 1e-6)
			sum += piece * (under[j] + lerpf(under[j], under[j + 1], t)) * 0.5
			long += piece
		level.append(minf(maxf(sum / long, bottom) if long > 0.0 else under[i], level[i - 1]))
	# Falls.
	var next := along[first] + PACE * 0.5
	var i := first
	while i < free_to - 2:
		var to := _step_from(along, i, PACE)
		if along[i] < next or level[i] - level[to] < FALL_SLOPE * (along[to] - along[i]):
			i += 1
			continue
		# Where the land itself drops most within the next few metres.
		var lip := i
		for j in range(i, mini(to, free_to - 2)):
			if under[j] - under[j + 1] > under[lip] - under[lip + 1]:
				lip = j
		var mark := Vector2i(points[lip].floor())
		var tall := Hash64.channel(map_seed, "fall", mark, 0, 0)
		var drop := lerpf(0.9, 1.3 + width[lip] * 0.55, tall * tall)
		drop = minf(maxf(drop, (under[lip] - under[lip + 1]) * 0.8), level[lip] - joined[free_to + 1] if free_to < last else INF)
		drop = minf(drop, level[lip] - under[lip + 1] + 1.2 + width[lip] * 0.35)   # no deeper into the ground than this
		next = along[lip] + maxf(FALLS_APART, width[lip] * FALLS_WIDTHS) * lerpf(0.6, 1.8, Hash64.channel(map_seed, "fall", mark, 0, 1))
		if drop < LEAST_FALL or level[lip] - drop > level[lip + 1]:
			i = lip + 1
			continue
		var foot := level[lip] - drop
		var calm := lerpf(0.005, 0.06, Hash64.channel(map_seed, "fall", mark, 0, 2))
		for j in range(lip + 1, mini(free_to, last) + 1):
			var held := foot - calm * (along[j] - along[lip + 1])
			if held >= level[j]:
				break
			level[j] = maxf(held, joined[free_to + 1]) if free_to < last else held
		falls.append({"channel": -1, "point": lip, "drop": level[lip] - level[lip + 1], "width": width[lip],
				"slant": width[lip] * lerpf(-0.45, 0.45, Hash64.channel(map_seed, "fall", mark, 0, 3)),
				"top": [points[lip].x, level[lip], points[lip].y], "foot": [points[lip + 1].x, level[lip + 1], points[lip + 1].y]})
		i = lip + 1
	return level


## How far the water stays below its banks.
static func _free(depth: float) -> float:
	return clampf(0.1 + depth * 0.3, 0.1, 0.5)


static func _smooth(values: PackedFloat32Array) -> PackedFloat32Array:
	var out := values.duplicate()
	for pass_ in 4:
		var was := out.duplicate()
		for i in range(1, out.size() - 1):
			out[i] = (was[i - 1] + was[i] * 2.0 + was[i + 1]) * 0.25
	return out


## The level of `line` where its bed, near its point `near`, comes within `gap` metres of `p`; -INF if it doesn't.
static func _level_beside(p: Vector2, line: Dictionary, near: int, gap: float) -> float:
	var points: PackedVector2Array = line.points
	var best := INF
	var found := -INF
	for i in range(maxi(near - 80, 0), mini(near + 20, points.size() - 1)):   # side by side for up to 150 m before they join
		var q := Geometry2D.get_closest_point_to_segment(p, points[i], points[i + 1])
		var d := p.distance_to(q) - float(line.width_m[i]) * 0.5
		if d < gap and d < best:
			best = d
			found = lerpf(line.level[i], line.level[i + 1], points[i].distance_to(q) / maxf(points[i].distance_to(points[i + 1]), 1e-6))
	return found


func _cut(map: WaterMap) -> void:
	var count := _samples * _samples
	var ceiling := PackedFloat64Array()   # no ground above this
	ceiling.resize(count)
	ceiling.fill(INF)
	var bank := PackedFloat64Array()      # nor below this, outside every bed and standing water
	bank.resize(count)
	bank.fill(-INF)
	var bedded := PackedByteArray()       # in some channel's bed
	bedded.resize(count)
	var all := PackedInt32Array()
	var best := PackedFloat32Array()      # this channel's distance from the middle line, and where along it
	best.resize(count)
	best.fill(INF)
	var where := PackedFloat32Array()
	where.resize(count)
	for number in map.channels.size():
		var line := map.channels[number]
		var mine_falls := map.falls.filter(func(each: Dictionary) -> bool: return each.channel == number)
		var points: PackedVector2Array = line.points
		var level: PackedFloat32Array = line.level
		var width: PackedFloat32Array = line.width_m
		var depth: PackedFloat32Array = line.depth_m
		var mine := PackedInt32Array()
		for i in points.size() - 1:
			var a := (points[i] - _corner) / _cell
			var b := (points[i + 1] - _corner) / _cell
			var half := maxf(width[i], width[i + 1]) * 0.5
			var side := (b - a).orthogonal().normalized() * half
			var top := maxf(_solve._ground(points[i]), maxf(_solve._ground(points[i] + side * 2.0), _solve._ground(points[i] - side * 2.0)))
			var wide := clampf((half * 2.0 - 3.0) / 4.0, 0.0, 1.0)
			var reach := (half + clampf((top - level[i + 1]) * lerpf(1.2, 3.0, wide) + 3.0, 5.0, BANK_REACH * (1.0 + wide))) / _cell
			for z in range(maxi(ceili(minf(a.y, b.y) - reach), 0), mini(floori(maxf(a.y, b.y) + reach), _samples - 1) + 1):
				for x in range(maxi(ceili(minf(a.x, b.x) - reach), 0), mini(floori(maxf(a.x, b.x) + reach), _samples - 1) + 1):
					var p := Vector2(x, z)
					var q := Geometry2D.get_closest_point_to_segment(p, a, b)
					var d := p.distance_to(q)
					var s := z * _samples + x
					if d > reach or d >= best[s]:
						continue
					if best[s] == INF:
						mine.append(s)
					best[s] = d
					where[s] = i + minf(a.distance_to(q) / maxf(a.distance_to(b), 1e-6), 1.0)
		for s in mine:
			var d := best[s] * _cell
			best[s] = INF
			var i := mini(int(where[s]), points.size() - 2)
			var t := where[s] - i
			var water := lerpf(level[i], level[i + 1], t)
			var half := lerpf(width[i], width[i + 1], t) * 0.5
			var deep := lerpf(depth[i], depth[i + 1], t)
			if d <= maxf(half, LEAST_DUG):   # a little deeper where it runs steeply, or the 2 m ground shows through
				deep += clampf((level[i] - level[i + 1]) / maxf(points[i].distance_to(points[i + 1]), 0.01) * 0.6, 0.0, 0.4)
			if ceiling[s] == INF and bank[s] == -INF:
				all.append(s)
			var dug := maxf(half, LEAST_DUG)
			if d <= dug:
				bedded[s] = 1
				# At a fall the bed is cut back under the lip, or the ground's 2 m triangles would stick out through
				# the falling water. The lip runs across at a slant, and rock stands at either end of it.
				for fall in mine_falls:
					if absi(int(fall.point) - i) > 6 or d > maxf(half - 1.2, 1.5):
						continue
					var at := points[fall.point]
					var way := at.direction_to(points[fall.point + 1])
					var off := _corner + Vector2(s % _samples, floori(float(s) / _samples)) * _cell - at
					var past := off.dot(way) - float(fall.slant) * off.dot(way.orthogonal()) / float(fall.width)
					if past > -UNDERCUT * _cell and past < 2.0 * _cell:
						water = minf(water, float(fall.foot[1]))
				ceiling[s] = minf(ceiling[s], water - deep * (1.0 - d * d / (dug * dug)))
				continue
			var out := d - half
			var free := _free(deep)
			# A wide channel lies in a small valley, a narrow one in a notch.
			var wide := clampf((half * 2.0 - 3.0) / 4.0, 0.0, 1.0)
			var top := water + free * minf(out, 1.0) + out * lerpf(0.5, 0.28, wide) + out * out * lerpf(0.07, 0.03, wide)
			@warning_ignore("integer_division")
			var other := _rim(map, s % _samples, s / _samples)
			if other > water + 0.05:
				top = maxf(top, other + 0.1)   # not through the rim of higher water beside it
			ceiling[s] = minf(ceiling[s], top)
			if out < 5.0:
				bank[s] = maxf(bank[s], water + free - maxf(out - 2.8, 0.0) * 0.6)
	for s in all:
		var h := _solve.heights[s]
		var to := minf(h, ceiling[s])
		@warning_ignore("integer_division")
		var i := s % _samples
		@warning_ignore("integer_division")
		var j := s / _samples
		if map.body_at(_corner + Vector2(i, j) * _cell, h) == 0:
			if bedded[s] == 1:
				to = ceiling[s]   # a bed across a small hollow is filled up to it
			elif bank[s] > to:
				to = bank[s]
		if to != h:
			_put(i, j, to)


## The highest standing water at the corners of the solve's grid square round sample (i, j), -INF if none.
func _rim(map: WaterMap, i: int, j: int) -> float:
	@warning_ignore("integer_division")
	var x := mini(i / _solve._stride, map.side - 2)
	@warning_ignore("integer_division")
	var z := mini(j / _solve._stride, map.side - 2)
	var a := z * map.side + x
	var high := -INF
	for c: int in [a, a + 1, a + map.side, a + map.side + 1]:
		if map.body[c] > 0:
			high = maxf(high, map.level_of(map.body[c]))
	return high


# === the changes ===

func _sample_at(p: Vector2) -> Vector2i:
	return Vector2i(((p - _corner) / _cell).round()).clamp(Vector2i.ZERO, Vector2i.ONE * (_samples - 1))


func _put(i: int, j: int, h: float) -> void:
	var s := j * _samples + i
	if _solve.heights[s] == h:
		return
	_solve.heights[s] = h
	# A tile holds its far edge too, so up to four tiles have this sample.
	@warning_ignore("integer_division")
	var x := i / WaterMap.TILE
	@warning_ignore("integer_division")
	var z := j / WaterMap.TILE
	_touched[z * _tiles + x] = 1
	if i % WaterMap.TILE == 0 and x > 0:
		_touched[z * _tiles + x - 1] = 1
	if j % WaterMap.TILE == 0 and z > 0:
		_touched[(z - 1) * _tiles + x] = 1
		if i % WaterMap.TILE == 0 and x > 0:
			_touched[(z - 1) * _tiles + x - 1] = 1


## What changed, into the map. The heights become exactly what height_at gives: before + change, as 32 bit numbers.
func _keep_changes(map: WaterMap) -> void:
	map.cell = _cell
	map.change_side = _tiles
	map.change_tiles.resize(_tiles * _tiles)
	map.change_tiles.fill(-1)
	map.changes.clear()
	var side := WaterMap.TILE + 1
	for t in _touched.size():
		if _touched[t] == 0:
			continue
		map.change_tiles[t] = map.changes.size()
		var part := PackedFloat32Array()
		part.resize(side * side)
		@warning_ignore("integer_division")
		var low := Vector2i(t % _tiles, t / _tiles) * WaterMap.TILE
		for v in side:
			for u in side:
				var i := low.x + u
				var j := low.y + v
				if i < _samples and j < _samples:
					part[v * side + u] = _solve.heights[j * _samples + i] - _land[j * _samples + i]
		map.changes.append_array(part)
	for t in _touched.size():
		if _touched[t] == 0:
			continue
		@warning_ignore("integer_division")
		var low := Vector2i(t % _tiles, t / _tiles) * WaterMap.TILE
		for v in WaterMap.TILE:
			for u in WaterMap.TILE:
				var i := low.x + u
				var j := low.y + v
				if i < _samples and j < _samples:
					_solve.heights[j * _samples + i] = _land[j * _samples + i] + map.changes[map.change_tiles[t] + v * side + u]


## How many channel points have water above their own bank on some side: {points, over, worst (metres), at, lips (those
## within 3 m of a fall's lip, where water leaves the ground anyway; not in `over`)}. On `ground` (a Callable, Vector2 ->
## height). Points in other water don't count. For tests and reports.
static func count_spills(map: WaterMap, ground: Callable) -> Dictionary:
	var points := 0
	var over := 0
	var lips := 0
	var fall_at := {}
	for fall in map.falls:
		fall_at[Vector2i(fall.channel, fall.point)] = true
		fall_at[Vector2i(fall.channel, fall.point - 1)] = true   # the bed is cut back this far
	var worst := 0.0
	var at := Vector2.ZERO
	for k in map.channels.size():
		var line := map.channels[k]
		for i in range(1, line.points.size() - 1):
			var p: Vector2 = line.points[i]
			if map.body_at(p, ground.call(p)) > 0 or (line.to_channel >= 0 and _level_beside(p, map.channels[line.to_channel], line.to_point, line.width_m[i] * 0.5 + STRIP) > -INF):
				continue
			points += 1
			var side: Vector2 = (line.points[i + 1] - line.points[i - 1]).orthogonal().normalized()
			var missing := 0.0
			for way: float in [-1.0, 1.0]:
				var highest := -INF
				for step in 8:
					var q: Vector2 = p + side * way * (line.width_m[i] * 0.5 + step * 0.5)
					var h: float = ground.call(q)
					var n := map.body_at(q, h)
					highest = maxf(highest, maxf(h, map.level_of(n) if n > 0 else -INF))
					var near := map.channel_at(q)   # another channel's water beside it holds it too
					if not near.is_empty() and near.channel != k and near.from_edge < 0.0:
						highest = maxf(highest, near.level)
				missing = maxf(missing, line.level[i] - highest)
			if missing > 0.02 and fall_at.has(Vector2i(k, i)):
				lips += 1
			elif missing > 0.02:
				over += 1
				if missing > worst:
					worst = missing
					at = p
	return {"points": points, "over": over, "worst": worst, "at": at, "lips": lips}


## An edit's outline (WaterEditChecks, "Shapes").
class _Shape:
	var bounds: Rect2
	var _centre: Vector2
	var _radius: float = 0.0
	var _polygon := PackedVector2Array()
	var _image: FieldImage

	func _init(edit: Dictionary) -> void:
		if edit.has("circle"):
			_centre = Vector2(edit.circle.centre_m[0], edit.circle.centre_m[1])
			_radius = float(edit.circle.radius_m)
			bounds = Rect2(_centre - Vector2.ONE * _radius, Vector2.ONE * _radius * 2.0)
		elif edit.has("polygon_m"):
			for each: Array in edit.polygon_m:
				_polygon.append(Vector2(each[0], each[1]))
			bounds = Rect2(_polygon[0], Vector2.ZERO)
			for p in _polygon:
				bounds = bounds.expand(p)
		else:
			_image = FieldImage.new()
			_image.width = edit.pixels.width
			_image.height = edit.pixels.height
			_image.values = FieldImage.from_bytes(edit.pixels.values)
			_image.divisor = 255.0
			_image.m_per_px = float(edit.m_per_px)
			_image.origin = Vector2(edit.origin_m[0], edit.origin_m[1])
			bounds = Rect2(_image.origin, Vector2(_image.width, _image.height) * _image.m_per_px)

	func holds(p: Vector2) -> bool:
		if _image:
			return _image.sample(p) > 0.5
		return p.distance_to(_centre) < _radius if _radius > 0.0 else Geometry2D.is_point_in_polygon(p, _polygon)

	## Metres in from the edge (below 0 outside) at samples low..high, row after row. An image's come from its
	## pixels, good to about a tenth.
	func distances(low: Vector2i, high: Vector2i, corner: Vector2, cell: float) -> PackedFloat64Array:
		var wide := high.x - low.x + 1
		var tall := high.y - low.y + 1
		var out := PackedFloat64Array()
		out.resize(wide * tall)
		for j in tall:
			for i in wide:
				var p := corner + Vector2(low + Vector2i(i, j)) * cell
				if _radius > 0.0:
					out[j * wide + i] = _radius - p.distance_to(_centre)
				elif _image:
					out[j * wide + i] = INF if holds(p) else -INF
				else:
					var d := INF
					for k in _polygon.size():
						d = minf(d, p.distance_to(Geometry2D.get_closest_point_to_segment(p, _polygon[k], _polygon[(k + 1) % _polygon.size()])))
					out[j * wide + i] = d if holds(p) else -d
		if _image == null:
			return out
		# Where the edge crosses between two samples, then outward from there.
		var dry := PackedByteArray()
		var d := PackedFloat64Array()
		d.resize(out.size())
		d.fill(1e6)
		for each in out:
			dry.append(0 if each > 0.0 else 1)
		for j in tall:
			for i in wide:
				var a := j * wide + i
				for b: int in [a + 1 if i + 1 < wide else -1, a + wide if j + 1 < tall else -1]:
					if b < 0 or dry[a] == dry[b]:
						continue
					var p := corner + Vector2(low + Vector2i(i, j)) * cell
					var q := p + (Vector2(cell, 0) if b == a + 1 else Vector2(0, cell))
					var va := _image.sample(p) - 0.5
					var vb := _image.sample(q) - 0.5
					var t := va / (va - vb) if absf(va - vb) > 1e-6 else 0.5
					d[a] = minf(d[a], t * cell)
					d[b] = minf(d[b], (1.0 - t) * cell)
		for sweep in 2:
			var one := 1 if sweep == 0 else -1
			for y in tall:
				var j := y if sweep == 0 else tall - 1 - y
				for x in wide:
					var i := x if sweep == 0 else wide - 1 - x
					var a := j * wide + i
					for o: Vector2i in [Vector2i(-one, 0), Vector2i(0, -one), Vector2i(-one, -one), Vector2i(one, -one)]:
						var from := Vector2i(i, j) + o
						if from.x >= 0 and from.y >= 0 and from.x < wide and from.y < tall:
							d[a] = minf(d[a], d[from.y * wide + from.x] + cell * (1.0 if o.x == 0 or o.y == 0 else 1.414))
		for k in out.size():
			out[k] = d[k] if dry[k] == 0 else -d[k]
		return out

	## Points round the edge, for pictures. An image's is its frame.
	func outline() -> PackedVector2Array:
		if _radius > 0.0:
			var ring := PackedVector2Array()
			for k in 33:
				ring.append(_centre + Vector2.from_angle(k * TAU / 32.0) * _radius)
			return ring
		var corners := _polygon.duplicate() if not _polygon.is_empty() else PackedVector2Array([bounds.position,
				Vector2(bounds.end.x, bounds.position.y), bounds.end, Vector2(bounds.position.x, bounds.end.y)])
		corners.append(corners[0])
		return corners
