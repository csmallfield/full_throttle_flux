extends RefCounted
## The meshes water is drawn with, made from a StreamedMap's WaterMap. Plain functions of the map: the same map
## gives the same bytes, and any thread may call them. What a vertex carries is in water_body.gdshaderinc's header.
##
##   standing water   one flat mesh per body and map piece (piece_standing): the 4 m squares with a corner in the body.
##                    They reach up to 4 m under the bank, and the ground's own triangles cut the shoreline
##   channels         ribbons (piece_channels), reaching OVER_M under each bank. A channel is first a list of Rows, one for
##                    each point of its line, and the mesh is filled in between them: ACROSS_M apart across, and
##                    along it every FINE_M where the water is white and once a row where it's calm. Three surfaces: the
##                    ribbons, the joins and the falls. A join is the last metres of a ribbon lying over the water it
##                    runs into (or out of): it fades out there, and is drawn after that water and LIFT_M above
##                    it, so there's neither an edge nor flicker
##   white water      worked out here, not in the shader: humps that stand still where it runs steeply (in the
##                    vertices), and COLOR.a, how much foam lies there: made by steepness, falls and the stones that stand in the
##                    water (stones(), from the map's scatter), carried downstream and fading (_white_water)
##   falls            sheets of their own between the lip and the foot (_add_fall), curved, so they hang clear of the
##                    ground, except at their sides, where a film of water lies on the rock. mists(): where spray stands
##   the sea          one flat mesh of rings round the camera (sea_mesh), finer near it, cut by a picture of where the
##                    sea is (sea_places), and a slope of seabed past the map's edge (seabed_mesh)
##
## Standing water and channels are made for the whole map once and stay: what's near and what's far is the same
## mesh, so nothing changes as you come closer. The far ground keeps its fine shape along every bank for
## that (ground_steps, read by StreamedMap.far_ground_mesh).

const OVER_M := 1.0
const COLUMNS: Array[float] = [-1.0, -0.5, 0.0, 0.5, 1.0]
const LIFT_M := 0.008
const FADE_M := 9.0        ## A join's longest fade.
const BEYOND_M := 3.0      ## How far a ribbon is led on into standing water.
const ACROSS_M := 0.6
const FINE_M := 0.65
const FALL_COLUMN_M := 0.3
const FALL_ROWS := 12
const APRON_M := 1.8       ## How far the water at a fall's foot reaches back under the falling water.
const LEAST_STONE_M := 0.22   ## A stone's radius, for the water to take notice.
const MIST_DROP_M := 1.2   ## Lower falls make no spray.
const STONE_SQUARE_M := 16.0
const WAKE := 7.0          ## How many times its radius a stone's wake is long.
const STEEP := 2.5         ## The steepest a vertex says it is.
## The sea's rings: cells this wide, until this far from the middle (half the side of a square). The node moves in
## steps of SEA_STEP, which every ring that may move with waves divides evenly, so no vertex swims.
const SEA_RINGS: Array[Vector2] = [Vector2(1, 48), Vector2(2, 128), Vector2(4, 256), Vector2(8, 512), Vector2(16, 1024),
		Vector2(32, 2048), Vector2(256, 4096), Vector2(2048, 16384), Vector2(16384, 262144)]
const SEA_STEP := 32.0
const SEABED_M: Array[float] = [0.0, 16.0, 48.0, 128.0, 320.0, 800.0, 2500.0]
const SEABED_DEEP := 60.0
const INLAND := 6            ## How many points of the water map the sea's places go on over land: a storm's surf runs up 20 m.
const ROUND_OFF := 0.3       ## rounded_arrival: how far round a point the time to the shore is evened out, for each metre off the shore,
const ROUND_MOST_M := 64.0   ## and at most.
const ROUND_TIMES := 3
const MEETS := Vector2(0.1, 0.6)   ## Where shores' waves come together from opposite sides, the time hardly changes: gone below x of its usual slope, whole from y.
const DRY := -50.0         ## In the sea's places: no sea here, whatever the ground's height.

const CUSTOM := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)


## Growing arrays for one surface.
class Sheet:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var custom := PackedFloat32Array()
	var open: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]   ## standing water: WaterMap.open, 4 + 4 winds
	var indices := PackedInt32Array()

	func add_to(mesh: ArrayMesh) -> void:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = uv2
		arrays[Mesh.ARRAY_CUSTOM0] = custom
		arrays[Mesh.ARRAY_INDEX] = indices
		var format := CUSTOM
		if not open[0].is_empty():
			arrays[Mesh.ARRAY_CUSTOM1] = open[0]
			arrays[Mesh.ARRAY_CUSTOM2] = open[1]
			format |= (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, format)


## One row of a ribbon across the line.
class Row:
	var middle: Vector2
	var left: Vector2          ## unit, to the left seen downstream
	var level: float
	var half: float            ## to the ribbon's edge, OVER_M past the water's
	var width: float
	var along: float
	var flow: Vector2
	var speed: float
	var steep: float
	var deep: float            ## in the middle, by the water map
	var fill: float = 1.0      ## the flow's own width as a share of `width`: far below 1 is a trickle
	var foam: float = 0.0      ## made here or carried here, 0..1
	var hump: float = 0.0      ## how high its standing waves are, metres
	var stones: Array[PackedFloat32Array] = []   ## near this row: [along, across, radius, above the water]
	var slant: Vector2         ## moved this much for each metre to the left (a fall's slanted lip)
	var points: Array[Vector3] = []
	var depth := PackedFloat32Array()
	var there := PackedFloat32Array([1.0, 1.0, 1.0, 1.0, 1.0])   ## COLOR.r, by column


# === standing water ===

## {body number: mesh} for the standing water in a piece, relative to the piece's middle.
static func piece_standing(map: StreamedMap, at: Vector2i) -> Dictionary[int, ArrayMesh]:
	var water := map.water
	var side := water.side
	var cells := roundi(map.piece_size / water.step)
	var first := at * cells
	var middle := map.piece_rect(at).get_center()
	var sheets: Dictionary[int, Sheet] = {}
	var known: Dictionary[int, Dictionary] = {}
	var body := water.body
	for j in range(first.y, mini(first.y + cells, side - 1)):
		for i in range(first.x, mini(first.x + cells, side - 1)):
			var a := j * side + i
			if body[a] + body[a + 1] + body[a + side] + body[a + side + 1] == 0:
				continue
			var done := PackedInt32Array()
			for n: int in [body[a], body[a + 1], body[a + side], body[a + side + 1]]:
				if n == 0 or n in done or water.bodies[n].kind != WaterMap.STANDING:
					continue
				done.append(n)
				if not sheets.has(n):
					sheets[n] = Sheet.new()
					known[n] = {}
				var sheet := sheets[n]
				var corners := PackedInt32Array()
				for c in [a, a + 1, a + side, a + side + 1]:
					if not known[n].has(c):
						known[n][c] = sheet.vertices.size()
						@warning_ignore("integer_division")
						var p := water.corner + Vector2(c % side, c / side) * water.step
						var level: float = water.bodies[n].level
						sheet.vertices.append(Vector3(p.x - middle.x, level, p.y - middle.y))
						sheet.normals.append(Vector3.UP)
						sheet.colors.append(Color(1.0, 0.0, 0.0, 0.0))
						sheet.uv.append(p)
						sheet.uv2.append(Vector2(level - map.height_at(p.x, p.y), water.shore[c]))
						sheet.custom.append_array([0.0, 0.0, 0.0, 0.0])
						var open := water.open_bytes(p)
						sheet.open[0].append_array(open.slice(0, 4))
						sheet.open[1].append_array(open.slice(4, 8))
					corners.append(known[n][c])
				sheet.indices.append_array([corners[0], corners[1], corners[2], corners[1], corners[3], corners[2]])
	var out: Dictionary[int, ArrayMesh] = {}
	for n in sheets:
		out[n] = ArrayMesh.new()
		sheets[n].add_to(out[n])
	return out


## Whether body `n`'s mesh lies over (or under) a point.
static func _covered(water: WaterMap, n: int, p: Vector2) -> bool:
	var i := int((p.x - water.corner.x) / water.step)
	var j := int((p.y - water.corner.y) / water.step)
	if i < 0 or j < 0 or i >= water.side - 1 or j >= water.side - 1:
		return n > 0 and water.bodies[n].kind == WaterMap.SEA
	var a := j * water.side + i
	return water.body[a] == n or water.body[a + 1] == n or water.body[a + water.side] == n or water.body[a + water.side + 1] == n


# === channels ===

## Every channel as rows: [[rows], ...] in the order of water.channels, shared by all pieces. A channel's falls are
## the rows with `foot` after them; see piece_channels.
static func channel_rows(map: StreamedMap) -> Array[Array]:
	var water := map.water
	var standing := stones(map)
	var all: Array[Array] = []
	var lips: Dictionary[int, Dictionary] = {}
	for fall in water.falls:
		var channel: int = fall.channel
		if not lips.has(channel):
			lips[channel] = {}
		lips[channel][int(fall.point)] = fall
	for k in water.channels.size():
		all.append(_rows(water, k, lips.get(k, {})))
	for k in all.size():
		_fade_ends(water, k, all)
		for row: Row in all[k]:
			row.depth.resize(COLUMNS.size())
			for c in COLUMNS.size():
				row.depth[c] = row.points[c].y - map.height_at(row.points[c].x, row.points[c].z)
		_find_stones(all[k], standing)
		_white_water(all[k], lips.get(k, {}), 1 if water.channels[k].from_body > 0 else 0)
	return all


## The scattered things water breaks on, by squares of STONE_SQUARE_M: [x, top, z, radius] in the world. Those are the
## kinds that block walking; what stands in the water is sorted out in _find_stones.
static func stones(map: StreamedMap) -> Dictionary[Vector2i, Array]:
	var out: Dictionary[Vector2i, Array] = {}
	var tops := PackedFloat32Array()
	for about in map.scatters:
		tops.append(about.mesh.get_aabb().end.y if about.mesh else 0.0)
	for index in map.scattered.size():
		var numbers := map.scattered[index]
		@warning_ignore("integer_division")
		var middle := map.piece_rect(Vector2i(index % map.pieces, index / map.pieces)).get_center()
		for i in range(0, numbers.size(), StreamedMap.SCATTER_NUMBERS):
			var about := map.scatters[int(numbers[i])]
			var radius := about.footprint * numbers[i + 5]
			if not about.blocks_walking or about.lies_m > 0.0 or radius < LEAST_STONE_M:
				continue
			var p := Vector2(numbers[i + 1], numbers[i + 3]) + middle
			var square := Vector2i((p / STONE_SQUARE_M).floor())
			if not out.has(square):
				out[square] = []
			out[square].append(PackedFloat32Array([p.x, numbers[i + 2] + tops[int(numbers[i])] * numbers[i + 5], p.y, radius]))
	return out


## Gives each row the stones that stand in the water near it.
static func _find_stones(rows: Array, standing: Dictionary[Vector2i, Array]) -> void:
	if standing.is_empty():
		return
	var nearest := {}   # stone -> [metres from the line, row before it, share of the way to the next]
	for i in rows.size() - 1:
		var a: Row = rows[i]
		var b: Row = rows[i + 1]
		var way := b.middle - a.middle
		var reach := Vector2.ONE * (a.half + 2.0)
		var low := Vector2i(((a.middle.min(b.middle) - reach) / STONE_SQUARE_M).floor())
		var high := Vector2i(((a.middle.max(b.middle) + reach) / STONE_SQUARE_M).floor())
		for z in range(low.y, high.y + 1):
			for x in range(low.x, high.x + 1):
				for stone: PackedFloat32Array in standing.get(Vector2i(x, z), []):
					var off := Vector2(stone[0], stone[2]) - a.middle
					var t := clampf(off.dot(way) / maxf(way.length_squared(), 0.01), 0.0, 1.0)
					var d := off.distance_to(way * t)
					if d < nearest.get(stone, [INF])[0]:
						nearest[stone] = [d, i, t]
	for stone: PackedFloat32Array in nearest:
		var i: int = nearest[stone][1]
		var t: float = nearest[stone][2]
		var a: Row = rows[i]
		var b: Row = rows[i + 1]
		var out := (Vector2(stone[0], stone[2]) - a.middle.lerp(b.middle, t)).dot(a.left.lerp(b.left, t))
		var above := stone[1] - lerpf(a.level, b.level, t)
		if nearest[stone][0] > lerpf(a.width, b.width, t) * 0.5 + stone[3] or above < -0.1 or above > 6.0:
			continue
		var found := PackedFloat32Array([lerpf(a.along, b.along, t), out, stone[3], above])
		# the rows it changes the water at: a little upstream, and down its wake
		for n in range(i, -1, -1):
			if rows[n].along < found[0] - stone[3] * 2.0 - 1.0:
				break
			rows[n].stones.append(found)
		for n in range(i + 1, rows.size()):
			rows[n].stones.append(found)
			if rows[n].along > found[0] + stone[3] * WAKE:
				break


## How white the water is and how high its waves stand, along a channel. White water is made where it runs steeply and at the
## foot of a fall, and carried on from there, thinning out where nothing makes more.
static func _white_water(rows: Array, lips: Dictionary, shift: int) -> void:
	var carried := 0.0
	var churn := 0.0
	for i in rows.size():
		var row: Row = rows[i]
		var much := clampf(row.fill, 0.15, 1.0)   # a trickle makes neither much foam nor waves
		var gone: float = row.along - rows[i - 1].along if i > 0 else 0.0
		carried *= exp(-gone / (2.5 + 2.5 * row.speed))
		churn *= exp(-gone / 2.5)
		if lips.has(i - 1 - shift):
			var drop := float(lips[i - 1 - shift].drop)
			carried = lerpf(0.55, 1.0, smoothstep(0.6, 2.0, drop)) * lerpf(0.6, 1.0, much)
			churn = minf(0.07 + 0.05 * drop, 0.22) * much
		carried = maxf(carried, smoothstep(0.06, 0.6, row.steep) * 0.7 * lerpf(0.5, 1.0, much))
		row.foam = carried
		row.hump = minf(0.2 * smoothstep(0.02, 0.25, row.steep) * much + churn, 0.45 * row.deep)


static func _rows(water: WaterMap, k: int, lips: Dictionary) -> Array:
	var channel := water.channels[k]
	var points: PackedVector2Array = channel.points
	var level: PackedFloat32Array = channel.level
	var width: PackedFloat32Array = channel.width_m
	var speed: PackedFloat32Array = channel.speed_mps
	var rows := []
	var along := 0.0
	var last := points.size() - 1
	for i in points.size():
		var row := Row.new()
		var before := points[maxi(i - 1, 0)]
		var after := points[mini(i + 1, last)]
		row.middle = points[i]
		row.flow = before.direction_to(after)
		row.left = row.flow.orthogonal()
		row.level = level[i]
		row.width = width[i]
		row.deep = channel.depth_m[i]
		row.fill = channel.fill[i]
		row.half = width[i] * 0.5 + OVER_M
		if i > 0:
			along += points[i].distance_to(points[i - 1])
		row.along = along
		row.speed = speed[i] * clampf(row.fill, 0.7, 1.5)   # the same water through a narrower bed runs faster
		# a fall's drop isn't the slope of the water above and below it
		var from := i if lips.has(i - 1) else maxi(i - 1, 0)
		var to := i if lips.has(i) else mini(i + 1, last)
		row.steep = clampf((level[from] - level[to]) / maxf(points[from].distance_to(points[to]), 0.5), 0.0, STEEP) if to > from else 0.0
		for lip in [i, i - 1]:
			if lips.has(lip):
				var fall: Dictionary = lips[lip]
				var way := points[lip].direction_to(points[lip + 1])
				row.left = way.orthogonal()
				row.slant = way * (float(fall.slant) / maxf(float(fall.width), 0.5))
		rows.append(row)
	# Below a fall the water spreads to the sides of its hollow; the ground cuts it.
	for lip: int in lips:
		for n in 2:
			if lip + 1 + n <= last:
				rows[lip + 1 + n].half += clampf(float(lips[lip].drop) * 0.5, 0.3, 1.5) / (n + 1)
	if channel.from_body > 0:
		rows.push_front(_led_on(rows[0], -BEYOND_M))
	if channel.to_body > 0:   # on into the open water, spreading and slowing down
		for n in 3:
			rows.append(_led_on(rows[-1], clampf(width[last] * 0.3, 1.0, BEYOND_M)))
			rows[-1].half *= 1.12
	for i in rows.size():
		var row: Row = rows[i]
		var ends: Array[Vector2] = []
		for s: float in [-1.0, 1.0]:
			var out := row.half * s
			var p := row.middle + row.left * out + row.slant * out
			if i > 0:   # inside a tight bend the edge would run backwards: it waits there instead
				var held: Vector3 = rows[i - 1].points[0 if s < 0.0 else -1]
				if (p - Vector2(held.x, held.z)).dot(row.flow) < 0.0:
					p = Vector2(held.x, held.z)
			ends.append(p)
		for s in COLUMNS:
			var p := row.middle.lerp(ends[0] if s < 0.0 else ends[1], absf(s))
			row.points.append(Vector3(p.x, row.level, p.y))
	return rows


static func _led_on(from: Row, metres: float) -> Row:
	var row := Row.new()
	row.middle = from.middle + from.flow * metres
	for key: String in ["left", "level", "half", "width", "flow", "speed", "deep", "fill"]:
		row.set(key, from.get(key))
	row.along = from.along + metres
	return row


## Fades a channel's ends over the water they lie on, and lifts them a little above it.
static func _fade_ends(water: WaterMap, k: int, all: Array[Array]) -> void:
	var channel := water.channels[k]
	var rows := all[k]
	for end: int in [0, 1]:
		var body: int = channel.from_body if end == 0 else channel.to_body
		if body <= 0:
			continue
		var level: float = water.bodies[body].level
		var run := _run(rows, level, end)
		var tip: Row = rows[0 if end == 0 else -1]
		var long := clampf(absf(rows[run].along - tip.along), BEYOND_M, FADE_M)
		if end == 1:
			for i in range(run, rows.size()):
				rows[i].speed *= lerpf(0.3, 1.0, smoothstep(0.0, 2.0 * long, tip.along - rows[i].along))
		for i in (range(0, run + 1) if end == 0 else range(run, rows.size())):
			var row: Row = rows[i]
			for c in COLUMNS.size():
				var p := row.points[c]
				if row == tip or _covered(water, body, Vector2(p.x, p.z)):
					row.there[c] = minf(row.there[c], smoothstep(0.0, long, absf(row.along - tip.along)) if absf(COLUMNS[c]) < 1.0 else 0.0)
	if channel.to_channel >= 0:
		var main := all[channel.to_channel]
		var near: int = channel.to_point + (1 if water.channels[channel.to_channel].from_body > 0 else 0)
		var level: float = main[clampi(near, 0, main.size() - 1)].level
		for i in range(_run(rows, level, 1), rows.size()):
			var row: Row = rows[i]
			for c in COLUMNS.size():
				var p := Vector2(row.points[c].x, row.points[c].z)
				var share := INF   # 0 in the middle of the other channel, 1 at its water's edge
				for m in range(maxi(near - 12, 0), mini(near + 12, main.size() - 1)):
					var close := Geometry2D.get_closest_point_to_segment(p, main[m].middle, main[m + 1].middle)
					share = minf(share, p.distance_to(close) / (main[m].width * 0.5))
				row.there[c] = minf(row.there[c], smoothstep(0.35, 1.0, share))
			if i == rows.size() - 1:
				row.there.fill(0.0)
	for row: Row in rows:
		if row.there[0] < 1.0 or row.there[2] < 1.0 or row.there[4] < 1.0:
			for c in COLUMNS.size():
				row.points[c].y += LIFT_M


## The first (or last) row of the stretch at one end that lies at `level`.
static func _run(rows: Array, level: float, end: int) -> int:
	var i := 0 if end == 0 else rows.size() - 1
	var step := 1 if end == 0 else -1
	while i + step >= 0 and i + step < rows.size() and absf(rows[i + step].level - level) < 0.02:
		i += step
	return i


## The channels in a piece, relative to its middle: a mesh with up to three surfaces, in this order, and metadata that
## says which are there: "ribbons", "joins", "falls". Null if there are none.
## A stretch between two rows belongs to the piece its middle is in.
static func piece_channels(map: StreamedMap, at: Vector2i, all: Array[Array]) -> ArrayMesh:
	var rect := map.piece_rect(at)
	var middle := rect.get_center()
	var ribbons := Sheet.new()
	var joins := Sheet.new()
	var falling := Sheet.new()
	var waves := _noise(1.0)
	for k in all.size():
		var rows := all[k]
		var shift := 1 if map.water.channels[k].from_body > 0 else 0
		var lips: Dictionary[int, Dictionary] = {}
		for fall in map.water.falls:
			if int(fall.channel) == k:
				lips[int(fall.point) + shift] = fall
		var widest := 0.0
		for row: Row in rows:
			widest = maxf(widest, row.half)
		var run := Run.new()
		run.across = clampi(ceili(widest / ACROSS_M), 2, 12) * 2
		run.wave_m = clampf(widest * 0.5, 1.5, 2.6)
		run.waves = waves
		run.middle = middle
		var last: Sheet = null   # the sheet the row before went into
		for i in rows.size() - 1:
			var a: Row = rows[i]
			var b: Row = rows[i + 1]
			if not rect.has_point((a.middle + b.middle) * 0.5):
				last = null
				continue
			if lips.has(i):
				_add_fall(falling, map, a, b, lips[i], middle, waves)
				# the water at its foot reaches back under it
				var back := _led_on(b, -APRON_M)
				back.foam = b.foam
				back.hump = b.hump
				for p in b.points:
					back.points.append(p - Vector3(b.flow.x, 0.0, b.flow.y) * APRON_M)
				back.depth.resize(COLUMNS.size())
				back.depth.fill(0.5)
				_add_rows(ribbons, run, back, b, Vector3.UP, Vector3.UP, true)
				last = null
				continue
			var sheet := joins if _partly(a) or _partly(b) else ribbons
			_add_rows(sheet, run, a, b, _tilt(rows, i, lips), _tilt(rows, i + 1, lips), last != sheet)
			last = sheet
	var mesh := ArrayMesh.new()
	for part: Array in [[ribbons, &"ribbons"], [joins, &"joins"], [falling, &"falls"]]:
		mesh.set_meta(part[1], not part[0].vertices.is_empty())
		if not part[0].vertices.is_empty():
			part[0].add_to(mesh)
	return mesh if mesh.get_surface_count() > 0 else null


static func _partly(row: Row) -> bool:
	return row.there[0] < 1.0 or row.there[2] < 1.0 or row.there[4] < 1.0


## The normal of a ribbon at a row, from the levels either side (not across a fall).
static func _tilt(rows: Array, i: int, lips: Dictionary[int, Dictionary]) -> Vector3:
	var from := i if i - 1 in lips else maxi(i - 1, 0)
	var to := i if i in lips else mini(i + 1, rows.size() - 1)
	if from == to:
		return Vector3.UP
	var a: Row = rows[from]
	var b: Row = rows[to]
	var drop := (a.level - b.level) / maxf(a.middle.distance_to(b.middle), 0.1)
	var flow: Vector2 = rows[i].flow
	return Vector3(flow.x * drop, 1.0, flow.y * drop).normalized()


## What's the same for a whole channel as its mesh is filled in.
class Run:
	var across: int        ## squares across, an even number
	var wave_m: float      ## from one standing wave to the next, about
	var waves: FastNoiseLite
	var middle: Vector2    ## of the piece


static func _noise(wavelength_m: float) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	noise.seed = 11
	noise.frequency = 1.0 / wavelength_m
	return noise


## Fills in the ribbon from row a to row b. `fresh`: the sheet doesn't end in row a already.
static func _add_rows(sheet: Sheet, run: Run, a: Row, b: Row, up_a: Vector3, up_b: Vector3, fresh: bool) -> void:
	var white := maxf(a.hump, b.hump) > 0.01 or maxf(a.foam, b.foam) > 0.03 or not a.stones.is_empty() or not b.stones.is_empty()
	var steps := maxi(roundi((b.along - a.along) / FINE_M), 1) if white else 1
	for s in range(0 if fresh else 1, steps + 1):
		var t := float(s) / steps
		_add_row(sheet, run, a, b, t, up_a.lerp(up_b, t).normalized())
		if s > 0:
			_join_rows(sheet, run.across + 1)


static func _add_row(sheet: Sheet, run: Run, a: Row, b: Row, t: float, up: Vector3) -> void:
	var n := run.across
	var along := lerpf(a.along, b.along, t)
	var half := lerpf(a.half, b.half, t)
	var water := lerpf(a.width, b.width, t) * 0.5
	var hump := lerpf(a.hump, b.hump, t)
	var foam := lerpf(a.foam, b.foam, t)
	var speed := lerpf(a.speed, b.speed, t)
	var steep := lerpf(a.steep, b.steep, t)
	var fill := clampf(lerpf(a.fill, b.fill, t), 0.0, 1.0)
	var flow := a.flow.lerp(b.flow, t).normalized()
	var left := a.left.lerp(b.left, t).normalized()
	var breaks := smoothstep(0.35, 1.4, speed)   # how hard the water runs into a stone
	var near := b.stones if t >= 1.0 else a.stones   # (a row is the same whichever side it's made from)
	var columns := PackedVector3Array([a.points[0].lerp(b.points[0], t), a.points[2].lerp(b.points[2], t), a.points[4].lerp(b.points[4], t)])
	for c in n + 1:
		var f := c * 2.0 / n - 1.0
		var out := f * half
		var p := columns[1].lerp(columns[0] if f < 0.0 else columns[2], absf(f))
		var edge := 1.0 - smoothstep(0.55, 1.0, absf(out) / water)   # nothing stands up at the bank
		var white := foam
		var rise := 0.0
		var along_rise := 0.0
		var out_rise := 0.0
		if hump > 0.004:
			# long across the water, short along it
			var x := along / run.wave_m
			var y := out / (run.wave_m * 1.25)
			var h := run.waves.get_noise_2d(x, y)
			var dx := (run.waves.get_noise_2d(x + 0.12, y) - h) / (0.12 * run.wave_m)
			var dy := (run.waves.get_noise_2d(x, y + 0.12) - h) / (0.12 * run.wave_m * 1.25)
			rise = h * hump * edge
			along_rise = dx * hump * edge
			out_rise = dy * hump * edge
			# it breaks in the hollow and up the wave behind it, and runs dark and smooth down into the next one
			white *= clampf(0.8 + (dx * run.wave_m * 0.3 - h * 0.4) * smoothstep(0.02, 0.1, hump), 0.3, 1.4)
		for stone in near:
			var d := along - stone[0]
			var r := stone[2]
			if d < -r * 2.0 or d > r * WAKE:
				continue
			var away := absf(out - stone[1])
			var dry := clampf(1.0 + stone[3] * 4.0, 0.4, 1.0)   # one just under the surface breaks the water less
			var ring := 1.0 - smoothstep(r * 0.9, r * 1.25 + 0.35, sqrt(d * d + away * away))
			var wake := 0.0
			if d > 0.0:
				var side := absf(away - r * 0.75 - d * 0.16) / (0.22 + 0.16 * r + 0.05 * d)   # two arms, opening downstream
				wake = maxf(1.0 - smoothstep(0.4, 1.0, side), 0.75 * (1.0 - smoothstep(0.3, 1.0, away / r)) * exp(-d / (r * 1.6))) * exp(-d / (r * 3.0))
			white = maxf(white, maxf(ring * 0.8, wake * 0.9) * breaks * dry)
			# water heaps up against it and dips behind it
			var bump := exp(-away * away / (r * r)) * breaks * dry * edge * minf(0.25 * r, 0.16)
			rise += bump * (exp(-pow((d + r * 0.9) / (r * 0.5), 2.0)) - 0.6 * exp(-pow((d - r * 1.1) / (r * 0.7), 2.0)))
		p.y += rise
		# the five columns of a row, for what changes little across it
		var at := (f + 1.0) * 2.0
		var from := mini(int(at), 3)
		var part := at - from
		sheet.vertices.append(Vector3(p.x - run.middle.x, p.y, p.z - run.middle.y))
		sheet.normals.append((up - Vector3(flow.x * along_rise + left.x * out_rise, 0.0, flow.y * along_rise + left.y * out_rise)).normalized())
		sheet.colors.append(Color(lerpf(lerpf(a.there[from], a.there[from + 1], part), lerpf(b.there[from], b.there[from + 1], part), t),
				fill, minf(absf(out) / water, 1.0), clampf(white, 0.0, 1.0)))
		sheet.uv.append(Vector2(along, out))
		sheet.uv2.append(Vector2(lerpf(lerpf(a.depth[from], a.depth[from + 1], part), lerpf(b.depth[from], b.depth[from + 1], part), t), absf(out) - water))
		sheet.custom.append_array([flow.x, flow.y, speed, steep])


## Triangles between the last two rows of a sheet (n points each), seen from above.
static func _join_rows(sheet: Sheet, n: int) -> void:
	var a := sheet.vertices.size() - n * 2
	for c in n - 1:
		# across goes to the left, seen downstream
		sheet.indices.append_array([a + c, a + c + 1, a + c + n, a + c + 1, a + c + n + 1, a + c + n])


## A fall. The middle leaves the lip level and drops faster and faster, so it hangs clear of the ground behind it; some of it
## runs on a little before it drops, and some is thrown further than the rest. Past the water's edges the sheet goes on
## over the rock beside it, as a film of water. What a vertex carries is in water_fall.gdshader.
static func _add_fall(sheet: Sheet, map: StreamedMap, a: Row, b: Row, fall: Dictionary, middle: Vector2, noise: FastNoiseLite) -> void:
	var drop := a.level - b.level
	var way := a.middle.direction_to(b.middle)
	var out_a := a.width * 0.5
	var beside := 0.4 + 0.35 * drop   # how far the film reaches past the water
	var columns := ceili((out_a + beside) * 2.0 / FALL_COLUMN_M)
	var place := a.middle.x * 0.37 + a.middle.y * 0.61   # each fall its own shape
	var much := clampf(a.fill, 0.1, 1.0)
	var first := sheet.vertices.size()
	for r in FALL_ROWS + 1:
		var t := float(r) / FALL_ROWS
		for c in columns + 1:
			var out := lerpf(-1.0, 1.0, float(c) / columns) * (out_a + beside)
			var past := absf(out) - out_a        # above 0: on the rock
			var rough := noise.get_noise_2d(out * 0.45, place)
			var fine := noise.get_noise_2d(out * 1.3, place + 31.0)
			var spread := 1.0 + 0.1 * t * drop / maxf(out_a, 1.0)
			var lip := a.middle + a.left * out + a.slant * out
			var foot := b.middle + a.left * out * spread + a.slant * out
			var wait := clampf(0.12 + 0.2 * rough + 0.06 * fine, 0.0, 0.3)         # runs on this share of the way, level
			var u := clampf((t - wait) / (1.0 - wait), 0.0, 1.0)
			var p := lip.lerp(foot, t * (1.0 + 0.1 * fine + 0.12 * rough))
			var y := a.level - 0.03 * t - (drop + 0.05) * u * u
			var ground := map.height_at(p.x, p.y)
			var there := 1.0
			if past > -0.6:
				# on the rock: just over the ground, as long as that isn't above the lip
				var over := smoothstep(-0.6, 0.1, past)
				y = maxf(y, lerpf(y, minf(ground + 0.05, a.level), over))
				there = (1.0 - smoothstep(0.25, 1.0, past / beside)) * (1.0 - smoothstep(-0.25, -0.05, ground - a.level))
				# where the rock holds it up it would stick out level: it ends there
				there *= clampf(1.0 - (t - (a.level - y) / drop - 0.25) * 6.0, 0.0, 1.0)
			sheet.vertices.append(Vector3(p.x - middle.x, y, p.y - middle.y))
			sheet.normals.append(Vector3.UP)
			var flat := clampf((y - ground) * 3.0, 0.0, 1.0)    # 1 in the air, 0 on the rock
			sheet.colors.append(Color(there, flat, 1.0 - smoothstep(-1.3, 0.3, past + 0.8 * rough), much))
			sheet.uv.append(Vector2(sqrt(2.0 * maxf(a.level - y, 0.0) / 9.8) + t * 0.12, out))
			sheet.uv2.append(Vector2(a.level - y, y - b.level))
			sheet.custom.append_array([way.x, way.y, a.speed, drop])
		if r > 0:
			_join_rows(sheet, columns + 1)
	# the normals, from the shape itself
	var n := columns + 1
	for r in FALL_ROWS + 1:
		for c in n:
			var up := first + maxi(r - 1, 0) * n + c
			var down := first + mini(r + 1, FALL_ROWS) * n + c
			var right := first + r * n + maxi(c - 1, 0)
			var left := first + r * n + mini(c + 1, columns)
			var v := sheet.vertices
			var normal := (v[down] - v[up]).cross(v[right] - v[left]).normalized()
			sheet.normals[first + r * n + c] = normal if normal.dot(Vector3(way.x, 1.0, way.y)) > 0.0 else -normal


## Where spray stands over the foot of the higher falls of a piece: [{at (the foot's middle, in the piece), way, width,
## drop, much (0..1, how much water comes down)}].
static func mists(map: StreamedMap, at: Vector2i) -> Array[Dictionary]:
	var rect := map.piece_rect(at)
	var middle := rect.get_center()
	var out: Array[Dictionary] = []
	for fall in map.water.falls:
		var foot := Vector3(fall.foot[0], fall.foot[1], fall.foot[2])
		var channel := map.water.channels[fall.channel]
		var much := clampf(channel.fill[fall.point], 0.0, 1.0)
		if float(fall.drop) < MIST_DROP_M or much < 0.5 or not rect.has_point(Vector2(foot.x, foot.z)):
			continue
		out.append({"at": foot - Vector3(middle.x, 0.0, middle.y), "width": float(fall.width), "drop": float(fall.drop), "much": much,
				"way": (channel.points[fall.point] as Vector2).direction_to(channel.points[int(fall.point) + 1])})
	return out


# === the sea ===

static func sea_level(map: StreamedMap) -> float:
	for body in map.water.bodies if map.water else ([] as Array[Dictionary]):
		if body.get("kind") == WaterMap.SEA:
			return body.level
	return NAN


## Flat rings round (0, 0): squares, each ring's cells twice as wide as the one inside it (more for the last, which
## never move). Where a ring meets finer cells its triangles take in their extra points, so there are no cracks.
static func sea_mesh() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var known: Dictionary[Vector2i, int] = {}
	var point := func(p: Vector2i) -> int:
		if not known.has(p):
			known[p] = vertices.size()
			vertices.append(Vector3(p.x, 0.0, p.y))
		return known[p]
	var inner := 0
	var finer := 0
	for ring in SEA_RINGS:
		var cell := int(ring.x)
		var outer := int(ring.y)
		for z in range(-outer, outer, cell):
			for x in range(-outer, outer, cell):
				if x >= -inner and x < inner and z >= -inner and z < inner:
					continue
				# round the cell from its first corner, with the finer ring's points on a shared side
				var rim := PackedInt32Array()
				var sides := [[Vector2i(x, z), Vector2i(1, 0), z == inner and x >= -inner and x < inner],
						[Vector2i(x + cell, z), Vector2i(0, 1), x + cell == -inner and z >= -inner and z < inner],
						[Vector2i(x + cell, z + cell), Vector2i(-1, 0), z + cell == -inner and x >= -inner and x < inner],
						[Vector2i(x, z + cell), Vector2i(0, -1), x == inner and z >= -inner and z < inner]]
				var split := false
				for each in sides:
					var step: int = finer if each[2] else cell
					split = split or each[2]
					for d in range(0, cell, step):
						rim.append(point.call(each[0] + each[1] * d))
				if split:
					@warning_ignore("integer_division")
					var centre: int = point.call(Vector2i(x + cell / 2, z + cell / 2))
					for i in rim.size():
						indices.append_array([centre, rim[i], rim[(i + 1) % rim.size()]])
				else:
					indices.append_array([rim[0], rim[1], rim[3], rim[1], rim[2], rim[3]])
		inner = outer
		finer = cell
	return _flat_water(vertices, indices)


## The sea's mesh in ten parts, so that what's behind the camera isn't worked out: the innermost ring, then what lies round it in eight
## squares (compass by compass, cut along that ring's edges), and last the few large cells far out, which would stretch those over the middle.
static func sea_parts() -> Array[ArrayMesh]:
	var arrays := sea_mesh().surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var edge := SEA_RINGS[0].y * 3.0    # three corners are added up
	var lists: Array[PackedInt32Array] = []
	for k in 10:
		lists.append(PackedInt32Array())
	for i in range(0, indices.size(), 3):
		var box := AABB(vertices[indices[i]], Vector3.ZERO).expand(vertices[indices[i + 1]]).expand(vertices[indices[i + 2]])
		if box.get_longest_axis_size() > SEA_STEP * 2.0:
			lists[9].append_array(indices.slice(i, i + 3))
			continue
		var sum := vertices[indices[i]] + vertices[indices[i + 1]] + vertices[indices[i + 2]]
		var x := int(sum.x > edge) - int(sum.x < -edge)
		var z := int(sum.z > edge) - int(sum.z < -edge)
		lists[(x + 1) * 3 + z + 1].append_array(indices.slice(i, i + 3))
	lists.push_front(lists.pop_at(4))
	var out: Array[ArrayMesh] = []
	for list in lists:
		var known := PackedInt32Array()
		known.resize(vertices.size())
		known.fill(-1)
		var points := PackedVector3Array()
		for i in list.size():
			var n := list[i]
			if known[n] < 0:
				known[n] = points.size()
				points.append(vertices[n])
			list[i] = known[n]
		out.append(_flat_water(points, list))
	return out


static func _flat_water(vertices: PackedVector3Array, indices: PackedInt32Array) -> ArrayMesh:
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.UP)
	var colors := PackedColorArray()
	colors.resize(vertices.size())
	colors.fill(Color(1.0, 0.0, 0.0, 0.0))
	var custom := PackedFloat32Array()
	custom.resize(vertices.size() * 4)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_CUSTOM0] = custom
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, CUSTOM)
	return mesh


## What the sea's waves need to know, four numbers for each point of the water map's grid ("place" in sea_waves.gdshaderinc): its depth
## in metres, the seconds to the shore (WaterMap.arrive) and the way there. Land within INLAND points of the sea is kept above -3 deep,
## so the sea always reaches under its shore; everything else is DRY, so it shows neither in a dry hollow below its
## level nor under an inland lake. The way's length is below 1 where the sea is to lie calm: round the mouths of channels, whose
## ribbons lie flat on it.
static func sea_places(map: StreamedMap) -> PackedFloat32Array:
	var water := map.water
	var side := water.side
	var level := sea_level(map)
	var sea := 0
	for n in water.bodies.size():
		if water.bodies[n].get("kind") == WaterMap.SEA:
			sea = n
	var deep := PackedFloat32Array()
	deep.resize(side * side)
	deep.fill(DRY)
	var body := water.body
	var n := map.samples()
	var every := roundi(water.step / map.cell)
	var arrive := water.arrive.duplicate()
	for j in side:
		for i in side:
			var a := j * side + i
			if body[a] != sea:
				continue
			deep[a] = level - map.heights[j * every * n + i * every]
			if (i > 0 and body[a - 1] != sea) or (i < side - 1 and body[a + 1] != sea) or (j > 0 and body[a - side] != sea) \
					or (j < side - 1 and body[a + side] != sea):
				for z in range(maxi(j - INLAND, 0), mini(j + INLAND + 1, side)):
					for x in range(maxi(i - INLAND, 0), mini(i + INLAND + 1, side)):
						var b := z * side + x
						if body[b] != sea:
							deep[b] = maxf(level - map.heights[z * every * n + x * every], -3.0)
							arrive[b] = minf(arrive[b], -water.shore[b] / WaterMap.RUN_UP_MPS if water.shore[b] < 100.0 else -1.0)
	arrive = rounded_arrival(water, arrive)
	var out := PackedFloat32Array()
	out.resize(side * side * 4)
	for j in side:
		for i in side:
			var a := j * side + i
			var here := arrive[a]
			out[a * 4] = deep[a]
			out[a * 4 + 1] = here if deep[a] > DRY else 0.0
			if deep[a] == DRY or here >= WaterMap.ARRIVE_MOST:
				continue
			# over a few points: the shore's own small teeth aren't in the waves
			var wide := 1 if here < 2.0 else (2 if here < 5.0 else 4)
			var left := _arrival(arrive, deep, side, i - wide, j, here)
			var right := _arrival(arrive, deep, side, i + wide, j, here)
			var up := _arrival(arrive, deep, side, i, j - wide, here)
			var down := _arrival(arrive, deep, side, i, j + wide, here)
			var way := Vector2(left - right, up - down)
			var slower := way.length() / (2.0 * wide * water.step) * WaterMap.wave_speed(deep[a])     # 1 where one shore's waves come in
			way = way.normalized()
			if here > 3.0:
				way *= lerpf(1.0, clampf((slower - MEETS.x) / (MEETS.y - MEETS.x), 0.0, 1.0), smoothstep(3.0, 6.0, here))
			out[a * 4 + 2] = way.x
			out[a * 4 + 3] = way.y
	for channel in water.channels:
		var points: PackedVector2Array = channel.points
		if points.is_empty() or channel.to_body != sea or sea == 0:
			continue
		var mouth := points[-1]
		var reach: float = channel.width_m[-1] * 0.5 + 8.0
		var low := Vector2i(((mouth - Vector2.ONE * reach * 2.0 - water.corner) / water.step).floor()).clampi(0, side - 1)
		var high := Vector2i(((mouth + Vector2.ONE * reach * 2.0 - water.corner) / water.step).ceil()).clampi(0, side - 1)
		for j in range(low.y, high.y + 1):
			for i in range(low.x, high.x + 1):
				var calm := smoothstep(reach, reach * 2.0, mouth.distance_to(water.corner + Vector2(i, j) * water.step))
				out[(j * side + i) * 4 + 2] *= calm
				out[(j * side + i) * 4 + 3] *= calm
	return out


## The seconds to the shore without the creases where two shores are equally near. There the earliest way in changes from one shore to the
## other: the time itself doesn't jump, but its direction does, and a crest along it had a sharp corner that stood in the same place wave
## after wave. Each point gets the mean round it, over ROUND_OFF times as far as it's from the shore: a crest is as straight as it's far out,
## and at the shore it keeps to every stone. Worked out at every other point, by sums over squares, ROUND_TIMES over (about a bell curve).
static func rounded_arrival(water: WaterMap, arrive: PackedFloat32Array) -> PackedFloat32Array:
	var side := water.side
	var fast := WaterMap.wave_speed(1000.0)
	# beyond ARRIVE_MOST it goes on with the distance, or the edge of what's known would be a crease too
	var late := 0.0
	var count := 0
	for a in range(0, side * side, 7):
		if arrive[a] > WaterMap.ARRIVE_MOST - 2.0 and arrive[a] < WaterMap.ARRIVE_MOST:
			late += arrive[a] + water.shore[a] / fast
			count += 1
	late /= maxf(count, 1.0)
	@warning_ignore("integer_division")
	var n := (side + 1) / 2
	var now := PackedFloat32Array()
	var wide := PackedFloat32Array()      # how far round each point, in points of this coarser grid
	now.resize(n * n)
	wide.resize(n * n)
	var todo := PackedInt32Array()
	for j in n:
		for i in n:
			var a := (j * side + i) * 2
			var k := j * n + i
			now[k] = arrive[a]
			if arrive[a] >= WaterMap.ARRIVE_MOST:
				now[k] = maxf(WaterMap.ARRIVE_MOST, late - water.shore[a] / fast)
			wide[k] = minf(-water.shore[a] * ROUND_OFF, ROUND_MOST_M) / (water.step * 2.0)
			if now[k] > 0.0 and now[k] < WaterMap.ARRIVE_MOST + 4.0 and wide[k] > 0.3:
				todo.append(k)
	for k in n:     # the map's outermost points were never worked out (measure_arrival): as the ones beside them
		for pair: Vector2i in [Vector2i(k, n + k), Vector2i((n - 1) * n + k, (n - 2) * n + k), Vector2i(k * n, k * n + 1), Vector2i(k * n + n - 1, k * n + n - 2)]:
			now[pair.x] = now[pair.y]
	var sums := PackedFloat64Array()      # of everything above and to the left
	sums.resize((n + 1) * (n + 1))
	for again in ROUND_TIMES:
		for j in n:
			var row := 0.0
			for i in n:
				row += now[j * n + i]
				sums[(j + 1) * (n + 1) + i + 1] = sums[j * (n + 1) + i + 1] + row
		for k in todo:
			var i := k % n
			@warning_ignore("integer_division")
			var j := k / n
			var r := minf(wide[k], minf(minf(i, j), minf(n - 1 - i, n - 1 - j)))
			var less := int(r)
			now[k] = lerpf(_mean(sums, n, i, j, less), _mean(sums, n, i, j, less + 1), r - less) if r > less else _mean(sums, n, i, j, less)
	var out := arrive.duplicate()
	for j in side - 1:
		for i in side - 1:
			var a := j * side + i
			var off := -water.shore[a]
			if off < 4.0 or arrive[a] <= 0.0:
				continue
			@warning_ignore("integer_division")
			var k := (j / 2) * n + i / 2
			var right := k + (i & 1)
			var below := n * (j & 1)
			var mean := (now[k] + now[right] + now[k + below] + now[right + below]) * 0.25
			out[a] = minf(lerpf(arrive[a], mean, smoothstep(4.0, 12.0, off)), WaterMap.ARRIVE_MOST)
	return out


static func _mean(sums: PackedFloat64Array, n: int, i: int, j: int, r: int) -> float:
	var top := (j - r) * (n + 1) + i
	var low := (j + r + 1) * (n + 1) + i
	return (sums[low + r + 1] - sums[low - r] - sums[top + r + 1] + sums[top - r]) / ((2 * r + 1) * (2 * r + 1))


static func _arrival(arrive: PackedFloat32Array, deep: PackedFloat32Array, side: int, i: int, j: int, here: float) -> float:
	var a := clampi(j, 0, side - 1) * side + clampi(i, 0, side - 1)
	return arrive[a] if deep[a] > DRY else here


## The whole map from above for reflections: the far ground's colour (linear) and, in alpha, the height. Each texel takes the
## highest of a few points, so a ridge isn't lost between them.
static func land_picture(map: StreamedMap, wide: int = 256) -> Image:
	var n := map.samples()
	var image := Image.create_empty(wide, wide, false, Image.FORMAT_RGBAH)
	var colors := map.far_albedo_image
	for j in wide:
		for i in wide:
			var high := -INF
			for k in 4:
				@warning_ignore("integer_division")
				var x := ((i * 4 + 1 + (k & 1) * 2) * (n - 1)) / (wide * 4)
				@warning_ignore("integer_division")
				var z := ((j * 4 + 1 + (k >> 1) * 2) * (n - 1)) / (wide * 4)
				high = maxf(high, map.heights[z * n + x])
			var color := Color(0.13, 0.13, 0.11)
			if colors:
				@warning_ignore("integer_division")
				color = colors.get_pixel(i * colors.get_width() / wide, j * colors.get_height() / wide).srgb_to_linear()
			image.set_pixel(i, j, Color(color.r, color.g, color.b, high))
	return image


## The seabed going on past the map's edge, down to SEABED_DEEP below the sea, in the colour the far ground has at the
## edge (vertex colours). In the world's coordinates.
static func seabed_mesh(map: StreamedMap) -> ArrayMesh:
	var level := sea_level(map)
	var n := map.samples()
	var every := maxi(roundi(16.0 / map.cell), 1)
	var rim: Array[Vector2i] = []   # samples once round the edge, clockwise seen from above
	for i in range(0, n - 1, every):
		rim.append(Vector2i(i, 0))
	for i in range(0, n - 1, every):
		rim.append(Vector2i(n - 1, i))
	for i in range(0, n - 1, every):
		rim.append(Vector2i(n - 1 - i, n - 1))
	for i in range(0, n - 1, every):
		rim.append(Vector2i(0, n - 1 - i))
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var half := map.size() * 0.5
	for s in rim:
		var p := map.corner() + Vector2(s) * map.cell
		var h := map.heights[s.y * n + s.x]
		var color := Color(0.2, 0.2, 0.18)
		if map.far_albedo_image:
			var size := map.far_albedo_image.get_size()
			color = map.far_albedo_image.get_pixel(mini(s.x * size.x / n, size.x - 1), mini(s.y * size.y / n, size.y - 1))
		for d in SEABED_M:
			# outward, round the corners
			var q := p * (1.0 + d / half)
			vertices.append(Vector3(q.x, lerpf(h, minf(h, level - SEABED_DEEP), smoothstep(0.0, 800.0, d)), q.y))
			colors.append(color)
	var indices := PackedInt32Array()
	var across := SEABED_M.size()
	for i in rim.size():
		var a := i * across
		var b := (i + 1) % rim.size() * across
		for k in across - 1:
			indices.append_array([a + k, a + k + 1, b + k, b + k, a + k + 1, b + k + 1])
	var surface := SurfaceTool.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	surface.create_from_arrays(arrays)
	surface.generate_normals()
	return surface.commit()


# === the far ground along the water ===

## How finely the far ground is to keep its shape in each of its cells (`step` height samples wide), row after row
## over the whole map: 0 as ever, 2 every second sample (a shore crosses it), 1 every sample (a channel does).
static func ground_steps(map: StreamedMap, step: int) -> PackedByteArray:
	var water := map.water
	@warning_ignore("integer_division")
	var side := (map.samples() - 1) / step
	var out := PackedByteArray()
	out.resize(side * side)
	var wide := step * map.cell
	var each := roundi(wide / water.step)   # water points to a cell
	if each < 1:
		return out
	var body := water.body
	for j in water.side - 1:
		for i in water.side - 1:
			var a := j * water.side + i
			var b := body[a]
			if body[a + 1] != b or body[a + water.side] != b or body[a + water.side + 1] != b:
				# the true shore may lie a point further on
				for z: int in [j - 1, j + 2]:
					for x: int in [i - 1, i + 2]:
						@warning_ignore("integer_division")
						out[clampi(z / each, 0, side - 1) * side + clampi(x / each, 0, side - 1)] = 2
	for channel in water.channels:
		var points: PackedVector2Array = channel.points
		for i in points.size():
			var reach: float = channel.width_m[i] * 0.5 + 4.0
			var low := Vector2i(((points[i] - Vector2.ONE * reach - map.corner()) / wide).floor()).clampi(0, side - 1)
			var high := Vector2i(((points[i] + Vector2.ONE * reach - map.corner()) / wide).floor()).clampi(0, side - 1)
			for z in range(low.y, high.y + 1):
				for x in range(low.x, high.x + 1):
					out[z * side + x] = 1
	return out
