extends SceneTree
## Step 2 of The Drop's forest and rocks: runs the rules of recipes/the_drop_forest with the world builder's rule engine and saves where
## everything stands.
##
##   godot --headless --path . -s res://tools/the_drop/forest/bake_forest.gd
##
## Out: scenes/tracks/the_drop/assets/forest/drop_forest_places.res (DropForestMap), and tools/the_drop/forest/forest_report.json with
## the counts. The game draws none of it before see_forest.gd has run on the finished level.
## The rules place things by field; here each one near the road is then measured against the real envelope with the outline of its
## own mesh, and made smaller or left out. The same goes for the protected views (view_m). Then come its height on the ground, its
## snow, and for rocks how they lie. The same input gives the same places.

const RECIPE := "res://recipes/the_drop_forest"
const OUT := "res://scenes/tracks/the_drop/assets/forest/drop_forest_places.res"
const FOREST := "res://scenes/tracks/the_drop/assets/forest/td_forest_%s/td_forest_%s.tres"
const ROCKS := "res://scenes/tracks/the_drop/assets/rocks/td_rock_%s.tres"
const TREES := {"spruce_norway": "SpruceNorway", "spruce_engelmann": "SpruceEngelmann", "pine_lodgepole": "PineLodgepole", "spruce_black": "SpruceBlack",
		"spruce_small": "SpruceArctic"}
const STONES: Array[String] = ["outcrop_a", "outcrop_b", "outcrop_c", "rib_a", "rib_b", "rib_c", "boulder_a", "boulder_b", "boulder_c", "scree_a", "scree_b"]

const HALF_W := 31.0         ## check_clearance.gd's envelope
const H_BOT := -2.0
const H_TOP := 19.0
const FREE_M := 1.2          ## kept free round it: a tree sways up to 0.4 m in the strongest wind
const SMALLEST := 0.62       ## a tree is made this much smaller at most before it's left out
const BANDS := 16
const LOWEST := -61.5         ## no tree nearer to the sea (-66.2) than this
## Trees further than this from the middle of the road never show their first two looks to a camera over it: those end at 63 and 137 m, with
## 25 m of cross-fade. They get only the last two, and so do trees nearer by that stay hidden behind the road's walls.
const NEAR_ROAD := 162.0
## And further than this never their third: it ends at 210 m. The race camera flies up to 16 m off the middle.
const FAR_FROM_ROAD := 250.0
const FAR_FOR_ROCKS := 170.0
## A square is halved while it holds more than this many.
const MOST_NEAR := 32
const MOST_DEEP := 96
## And while it is wider than this, however few it holds: a wide square is drawn from far away.
const WIDEST := 192.0
const RIB_LEANS: Array[float] = [1.05, 0.68, 0.36]      ## as RIBS in make_rocks.gd

var _rows: Array
var _grid: Dictionary[Vector2i, PackedInt32Array] = {}
var _eyes: Dictionary[Vector2i, PackedVector3Array] = {}
var _seen := 0
var _unseen := 0


func _initialize() -> void:
	await process_frame
	var recipe := GroundRecipe.load_folder(RECIPE)
	if not recipe.is_valid():
		push_error(recipe.error_text())
		quit(1)
		return
	var threads := clampi(OS.get_processor_count() - 1, 1, 8)
	var host := WorldHost.new()
	var fields := GroundFields.new(recipe, host, null, {}, null, threads)
	var map := WorldBaker.new_map(recipe, host, "res://")
	var baker := WorldBaker.new()
	await baker.make_ground(map, fields)
	var engine := RuleEngine.new()
	engine.threads = threads
	engine.run(map, fields, recipe, host)
	print("RULES: ", engine.counts)
	_read_track()

	var out := DropForestMap.new()
	var at_kind := {}
	for id: String in TREES:
		at_kind[id] = out.kinds.size()
		out.names.append(id)
		out.kinds.append(load(FOREST % [TREES[id], TREES[id]]))
	out.tree_kinds = TREES.size()
	for id in STONES:
		at_kind[id] = out.kinds.size()
		out.names.append(id)
		out.kinds.append(load(ROCKS % id))
	var points: Array[PackedVector3Array] = []
	for tree in out.kinds:
		out.outlines.append(_outline(tree))
		points.append((tree.looks[0] as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX])
	var rows: Array[Array] = []
	for k in out.kinds.size():
		rows.append([])
	var report := {"about": "Made by bake_forest.gd.", "by_rule": {}, "left_out": {"envelope": 0, "view": 0}, "made_smaller": {"envelope": 0, "view": 0}, "swapped_for_small": 0}
	for record: ScatterRecord in engine.records:
		var kind: int = at_kind[map.scatters[record.kind].id]
		var made := _tree(record, kind, out, map, fields, report) if kind < out.tree_kinds else _rock(record, kind, out, map, fields, points[kind], report)
		if made.is_empty():
			continue
		rows[made[0]].append(made[1])
		report.by_rule[record.rule] = report.by_rule.get(record.rule, 0) + 1
	_far_trees(out, rows, report)
	await _raise_walls()
	report["by_kind"] = {}
	for k in out.kinds.size():
		_file(out, k, rows[k])
		report.by_kind[out.names[k]] = rows[k].size()
	report["trees_near_the_road_in_sight"] = _seen
	report["trees_near_the_road_behind_walls"] = _unseen
	report["trees"] = range(out.tree_kinds).reduce(func(sum: int, k: int) -> int: return sum + rows[k].size(), 0)
	report["rocks"] = range(out.tree_kinds, out.kinds.size()).reduce(func(sum: int, k: int) -> int: return sum + rows[k].size(), 0)
	_forest_map(out)
	var err := ResourceSaver.save(out, OUT, ResourceSaver.FLAG_COMPRESS)
	var file := FileAccess.open("res://tools/the_drop/forest/forest_report.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(report, " ") + "\n")
	file.close()
	print("FOREST BAKED: %s, saved %s, %.1f MB. Next: the dressing, then see_forest.gd" % [JSON.stringify(report), error_string(err), FileAccess.get_file_as_bytes(OUT).size() / 1048576.0])
	quit()


func _read_track() -> void:
	_rows = (JSON.parse_string(FileAccess.get_file_as_string("res://tools/the_drop/track_samples.json")) as Dictionary).rows
	for k in _rows.size():
		var key := Vector2i(floori(_rows[k][1] / 32.0), floori(_rows[k][3] / 32.0))
		if not _grid.has(key):
			_grid[key] = PackedInt32Array()
		_grid[key].append(k)


## The road samples within about `reach` metres in plan.
func _near(x: float, z: float, reach: float) -> PackedInt32Array:
	var found := PackedInt32Array()
	var steps := ceili(reach / 32.0)
	for dz in range(-steps, steps + 1):
		for dx in range(-steps, steps + 1):
			found.append_array(_grid.get(Vector2i(floori(x / 32.0) + dx, floori(z / 32.0) + dz), PackedInt32Array()))
	return found


## How far a point is from the envelope (0 inside it).
func _free(p: Vector3, near: PackedInt32Array) -> float:
	var least := INF
	for k in near:
		var r: Array = _rows[k]
		var v := p - Vector3(r[1], r[2], r[3])
		var a := v.dot(Vector3(r[4], r[5], r[6]))
		var u := v.dot(Vector3(r[7], r[8], r[9]))
		var along := maxf(sqrt(maxf(v.length_squared() - a * a - u * u, 0.0)) - 1.0, 0.0)
		var side := maxf(absf(a) - HALF_W, 0.0)
		var high := maxf(maxf(u - H_TOP, H_BOT - u), 0.0)
		least = minf(least, sqrt(side * side + high * high + along * along))
	return least


## The widest reach from the trunk in each of BANDS equal bands of height, over every look: the flat picture is the widest one.
static func _outline(tree: DropTree) -> PackedFloat32Array:
	var wide := PackedFloat32Array()
	wide.resize(BANDS)
	for look in tree.looks.size() - 1:
		for s in tree.looks[look].get_surface_count():
			var arrays := tree.looks[look].surface_get_arrays(s)
			var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] else PackedInt32Array(range(v.size()))
			for t in range(0, index.size() - 2, 3):       # a triangle reaches into every band between its corners
				var low := INF
				var high := -INF
				var far := 0.0
				for e in 3:
					var p := v[index[t + e]]
					low = minf(low, p.y)
					high = maxf(high, p.y)
					far = maxf(far, Vector2(p.x, p.z).length())
				for b in range(clampi(int(low / tree.height * BANDS), 0, BANDS - 1), clampi(int(high / tree.height * BANDS), 0, BANDS - 1) + 1):
					wide[b] = maxf(wide[b], far)
	return wide


func _unit(record: ScatterRecord, channel: int) -> float:
	return Hash64.to_unit(Hash64.absorb(record.hash, 7000 + channel))


func _fits(out: DropForestMap, kind: int, foot: Vector3, scale: float, near: PackedInt32Array) -> bool:
	var step := out.kinds[kind].height * scale / BANDS
	for b in BANDS:
		for end in 2:
			if _free(foot + Vector3.UP * step * (b + end), near) < out.outlines[kind][b] * scale + FREE_M:
				return false
	return true


func _tree(record: ScatterRecord, kind: int, out: DropForestMap, map: StreamedMap, fields: GroundFields, report: Dictionary) -> Array:
	var small := out.names.find("spruce_small")
	var x := record.position.x
	var z := record.position.y
	var ground := map.height_at(x, z)
	if ground < LOWEST:
		return []
	var scale := record.scale
	var tan_slope := tan(deg_to_rad(fields.slope_degrees(record.position)))
	var top := fields.sample(&"view_m", record.position)
	if out.kinds[kind].height * scale > top:
		if out.kinds[kind].height * scale * SMALLEST <= top:
			scale = top / out.kinds[kind].height
			report.made_smaller.view += 1
		elif kind != small and top > 3.0 and _unit(record, 0) < 0.45:
			kind = small
			scale = minf(top / out.kinds[small].height, lerpf(0.6, 1.5, _unit(record, 1)))
			report.swapped_for_small += 1
		else:
			report.left_out.view += 1
			return []
	var foot := Vector3(x, ground, z)
	if fields.sample(&"room_m", record.position) < 12.0:
		var near := _near(x, z, 64.0)
		var tries := 0
		while not _fits(out, kind, foot, scale, near):
			tries += 1
			scale *= 0.88
			if tries > 3:
				report.left_out.envelope += 1
				return []
		if tries > 0:
			report.made_smaller.envelope += 1
	# the trunk's foot goes in as deep as the slope needs over its width, and the snow lies round the lowest boughs
	foot.y -= record.sink * scale + minf(tan_slope, 1.2) * 0.45 * scale
	var growth := fields.sample(&"growth", record.position)
	var snow := lerpf(-0.11, 0.14, smoothstep(20.0, 340.0, ground)) + 0.12 * (1.0 - growth) + (_unit(record, 2) - 0.5) * 0.22
	var turn := Basis(Vector3.UP, record.turn).scaled(Vector3.ONE * scale)
	return [kind, _row(Transform3D(turn, foot), snow, 0.0, 0.0, 0.0)]


func _rock(record: ScatterRecord, kind: int, out: DropForestMap, map: StreamedMap, fields: GroundFields, points: PackedVector3Array, report: Dictionary) -> Array:
	var x := record.position.x
	var z := record.position.y
	var ground := map.height_at(x, z)
	var reach := 3.0
	var n := Vector3(map.height_at(x - reach, z) - map.height_at(x + reach, z), 2.0 * reach, map.height_at(x, z - reach) - map.height_at(x, z + reach)).normalized()
	var sort: String = out.names[kind].get_slice("_", 0)
	var turn := Basis(Vector3.UP, record.turn)
	var scale := record.scale
	var at := Vector3(x, ground - record.sink * scale, z)
	if sort == "outcrop":
		# along the contour with the worn side downhill, dipping as the beds of the ground do
		var down := Vector3(n.x, 0.0, n.z)
		if (turn * Vector3.FORWARD).dot(down) < 0.0:
			turn = Basis(Vector3.UP, record.turn + PI)
		var dip := Vector3(-(_folds(x + 2.0, z) - _folds(x - 2.0, z)) / 4.0, 1.0, -(_folds(x, z + 2.0) - _folds(x, z - 2.0)) / 4.0)
		# folds() lifts the beds' picture, so the beds themselves fall where it rises
		turn = Basis(Quaternion(Vector3.UP, Vector3(-dip.x, 1.0, -dip.z).normalized())) * turn
		turn = turn * Basis.from_scale(Vector3(lerpf(0.85, 1.2, _unit(record, 3)), lerpf(0.8, 1.25, _unit(record, 4)), 1.0))
		at.y -= out.kinds[kind].height * scale * 0.12
	elif sort == "rib":
		var outward := Vector3(n.x, 0.0, n.z).normalized()
		var back := clampf(n.y / maxf(Vector2(n.x, n.z).length(), 0.05), 0.0, 1.5)
		var fit := 0
		for k in RIB_LEANS.size():
			if absf(RIB_LEANS[k] - back) < absf(RIB_LEANS[fit] - back):
				fit = k
		kind = out.names.find("rib_a") + fit
		var lean := Vector3.UP - outward * (back - RIB_LEANS[fit])
		turn = Basis(outward.cross(Vector3.UP), lean, -outward) * Basis.from_scale(Vector3(lerpf(0.8, 1.35, _unit(record, 3)), 1.0, 1.0))
		at.y = ground
	elif sort == "boulder":
		var lean := Basis(Quaternion(Vector3.UP, Vector3.UP.lerp(n, 0.6).normalized()))
		turn = lean * turn * Basis(Vector3(cos(_unit(record, 3) * TAU), 0.0, sin(_unit(record, 3) * TAU)), (_unit(record, 4) - 0.5) * 0.9)
		turn = turn * Basis.from_scale(Vector3(lerpf(0.85, 1.25, _unit(record, 5)), lerpf(0.75, 1.1, _unit(record, 6)), 1.0))
	else:
		turn = Basis(Quaternion(Vector3.UP, n)) * turn
	turn = turn.scaled(Vector3.ONE * scale)
	var t := Transform3D(turn, at)
	if sort != "boulder" and sort != "scree":
		var sunk := _bed_in(t, sort, out.kinds[kind], points, map, n)
		if is_inf(sunk.origin.y):
			report.left_out["no_fit"] = report.left_out.get("no_fit", 0) + 1
			return []
		t = sunk
	if fields.sample(&"room_m", record.position) < out.kinds[kind].radius * scale * 1.3 + 4.0:
		var near := _near(x, z, 64.0)
		for p in points:
			var world := t * p
			if world.y > map.height_at(world.x, world.z) - 0.3 and _free(world, near) < 0.6:
				report.left_out.envelope += 1
				return []
	# a rib lies along its face, so "over the ground" means nothing for it: no drift
	return [kind, _row(t, n.x, n.z, ground - t.origin.y if sort != "rib" else -50.0, lerpf(-0.08, 0.10, smoothstep(0.0, 380.0, ground)) + (_unit(record, 2) - 0.5) * 0.12 - (0.12 if sort == "rib" else 0.0))]


## Pushes an outcrop down, or a rib into its face, until its rim is in the ground. Where that takes too much, the ground is too uneven
## there: y is INF.
func _bed_in(t: Transform3D, sort: String, rock: DropTree, points: PackedVector3Array, map: StreamedMap, n: Vector3) -> Transform3D:
	var box := rock.looks[0].get_aabb()
	var scale := t.basis.x.length()
	var gaps := PackedFloat32Array()
	for p in points:
		var rim := p.y < box.position.y + 0.3
		if sort == "rib":
			rim = pow(p.x / box.end.x, 2.0) + 0.9 * pow(p.y / box.end.y, 2.0) > 0.97        # where _rib() has it going into the face
		if rim:
			var world := t * p
			gaps.append(world.y - map.height_at(world.x, world.z))
	gaps.sort()
	var out := maxf(gaps[int((gaps.size() - 1) * (1.0 if sort == "outcrop" else 0.8))], 0.0)
	if out > (1.4 if sort == "outcrop" else 3.0) * maxf(scale, 0.6):
		t.origin.y = INF
	elif sort == "outcrop":
		t.origin.y -= out
	else:
		t.origin -= Vector3(n.x, 0.0, n.z).normalized() * out * n.y / Vector2(n.x, n.z).length()
	return t


## As folds() in make_land.py and drop_ground.gdshaderinc.
static func _folds(x: float, z: float) -> float:
	return 0.10 * x - 0.05 * z + 21.0 * sin(0.0071 * x + 0.0043 * z + 0.8) + 13.0 * sin(-0.0052 * x + 0.0105 * z + 2.1) + 2.5 * sin(0.0213 * x + 0.0171 * z + 4.0)


static func _row(t: Transform3D, a: float, b: float, c: float, d: float) -> PackedFloat32Array:
	var m := t.basis
	return PackedFloat32Array([m.x.x, m.y.x, m.z.x, t.origin.x, m.x.y, m.y.y, m.z.y, t.origin.y, m.x.z, m.y.z, m.z.z, t.origin.z, a, b, c, d])


## The flat trees beyond the core map (make_forest.py, far_forest()).
func _far_trees(out: DropForestMap, rows: Array[Array], report: Dictionary) -> void:
	var list := FileAccess.get_file_as_bytes("res://.godot/the_drop_forest/far_trees.f32").to_float32_array()
	var kinds := [out.names.find("spruce_norway"), out.names.find("spruce_engelmann"), out.names.find("pine_lodgepole"), out.names.find("spruce_black")]
	for i in range(0, list.size(), 6):
		var turn := Basis(Vector3.UP, fposmod(list[i] * 7.13 + list[i + 2] * 3.71, TAU)).scaled(Vector3.ONE * list[i + 4])
		rows[kinds[int(list[i + 3])]].append(_row(Transform3D(turn, Vector3(list[i], list[i + 1], list[i + 2])), list[i + 5], 0.0, 0.0, 0.0))
	@warning_ignore("integer_division")
	report["far_trees"] = list.size() / 6


## How much of the sky the trees take from the ground, 1.5 m a texel, for the ground's shader: from the trees as they stand.
func _forest_map(out: DropForestMap) -> void:
	var size := 2048
	var metre := size / 3072.0
	var dark := PackedFloat32Array()
	dark.resize(size * size)
	for kind in out.tree_kinds:
		var buffer := out.buffers[kind]
		for i in range(0, buffer.size(), 16):
			if absf(buffer[i + 3]) > 1536.0 or absf(buffer[i + 11]) > 1536.0:
				continue
			var x := (buffer[i + 3] + 1536.0) * metre
			var z := (buffer[i + 11] + 1536.0) * metre
			var reach := out.kinds[kind].radius * buffer[i + 5] * 1.25 * metre + 0.6
			for v in range(maxi(int(z - reach * 1.6), 0), mini(int(z + reach * 1.6) + 1, size - 1) + 1):
				for u in range(maxi(int(x - reach * 1.6), 0), mini(int(x + reach * 1.6) + 1, size - 1) + 1):
					var d := (Vector2(u + 0.5 - x, v + 0.5 - z) / reach).length_squared()
					dark[v * size + u] += 0.85 * exp(-d * 1.6)
	var bytes := PackedByteArray()
	bytes.resize(size * size)
	for i in dark.size():
		bytes[i] = roundi((1.0 - exp(-dark[i])) * 255.0)
	Image.create_from_data(size, size, false, Image.FORMAT_L8, bytes).save_png("res://scenes/tracks/the_drop/land/textures/map_forest.png")


## One kind's rows into its buffer: by large square, then sort (DropForestMap), then small square, then as they came.
func _file(out: DropForestMap, kind: int, rows: Array) -> void:
	var tree := out.kinds[kind]
	var is_tree := kind < out.tree_kinds
	var squares: Dictionary[Vector2i, Array] = {}         # of three lists each
	for i in rows.size():
		var row: PackedFloat32Array = rows[i]
		var away := _to_road(row[3], row[11])
		var sort := DropForestMap.NEAR
		if away > (FAR_FROM_ROAD if is_tree else FAR_FOR_ROCKS):
			sort = DropForestMap.FAR
		elif is_tree and (away > NEAR_ROAD or not _shows(Vector3(row[3], row[7] + tree.height * Vector3(row[0], row[4], row[8]).length() + 2.0, row[11]))):
			sort = DropForestMap.DEEP
		var key := Vector2i(floori(row[3] / out.large_m), floori(row[11] / out.large_m))
		if not squares.has(key):
			squares[key] = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
		squares[key][sort].append(i)
	var keys := squares.keys()
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y if a.y != b.y else a.x < b.x)
	var order := PackedInt32Array()
	var small := PackedInt32Array()
	var small_boxes := PackedFloat32Array()
	var large := PackedInt32Array()
	var large_boxes := PackedFloat32Array()
	for key: Vector2i in keys:
		var first := order.size()
		var sorts: Array = squares[key]
		for sort: int in [DropForestMap.NEAR, DropForestMap.DEEP]:
			var tall := PackedInt32Array()
			var short := PackedInt32Array()           # short trees by themselves, as they change version nearer
			for i: int in sorts[sort]:
				(short if is_tree and sort == DropForestMap.NEAR and Vector3(rows[i][0], rows[i][4], rows[i][8]).length() < 0.62 else tall).append(i)
			for list: PackedInt32Array in [tall, short]:
				for part in _halve(list, rows, Vector2(key) * out.large_m, out.large_m, out.small_m, MOST_NEAR if sort == DropForestMap.NEAR else MOST_DEEP):
					small.append_array([order.size(), part.size(), sort])
					small_boxes.append_array(_box(part, rows, tree, is_tree))
					order.append_array(part)
		order.append_array(sorts[DropForestMap.FAR])
		large.append_array([first, order.size() - first, sorts[0].size(), sorts[1].size()])
		large_boxes.append_array(_box(order.slice(first), rows, tree, is_tree))
	var buffer := PackedFloat32Array()
	for i in order:
		buffer.append_array(rows[i])
	out.buffers.append(buffer)
	out.large.append(large)
	out.large_boxes.append(large_boxes)
	out.small.append(small)
	out.small_boxes.append(small_boxes)


## A square's rows, or its four quarters', and theirs, until each has no more than `most` or is as small as they get.
func _halve(list: PackedInt32Array, rows: Array, corner: Vector2, size: float, least: float, most: int) -> Array[PackedInt32Array]:
	if list.is_empty():
		return []
	if (list.size() <= most and size <= WIDEST) or size <= least:
		return [list]
	var parts: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
	var half := size * 0.5
	for i in list:
		parts[int(rows[i][3] >= corner.x + half) + 2 * int(rows[i][11] >= corner.y + half)].append(i)
	var made: Array[PackedInt32Array] = []
	for k in 4:
		@warning_ignore("integer_division")
		made.append_array(_halve(parts[k], rows, corner + Vector2(k % 2, k / 2) * half, half, least, most))
	return made


## Position, size and largest scale of what stands in a square.
func _box(list: PackedInt32Array, rows: Array, tree: DropTree, is_tree: bool) -> PackedFloat32Array:
	var box := AABB()
	var largest := 0.0
	for k in list.size():
		var row: PackedFloat32Array = rows[list[k]]
		var at := Vector3(row[3], row[7], row[11])
		var scale := Vector3(row[1], row[5], row[9]).length()
		var own: AABB
		if is_tree:
			own = AABB(at + Vector3(-tree.radius, -1.0, -tree.radius) * scale, Vector3(tree.radius * 2.0, tree.height + 1.0, tree.radius * 2.0) * scale).grow(0.5)
		else:
			own = Transform3D(Basis(Vector3(row[0], row[4], row[8]), Vector3(row[1], row[5], row[9]), Vector3(row[2], row[6], row[10])), at) * tree.looks[0].get_aabb()
		box = own if k == 0 else box.merge(own)
		largest = maxf(largest, scale)
	return PackedFloat32Array([box.position.x, box.position.y, box.position.z, box.size.x, box.size.y, box.size.z, largest])


## The road, its walls and the ground as bodies, and the race camera along the lap: on the middle of the road and 16 m to either side,
## 3 m higher than it flies, so that what they can't see no race camera sees.
func _raise_walls() -> void:
	var track: Node3D = load("res://scenes/tracks/test_circuit_7_live.tscn").instantiate()
	root.add_child(track)
	await process_frame
	await process_frame
	for node in track.find_children("Ground_*_2", "MeshInstance3D", true, false):
		_solid(node.mesh, node.global_transform)
	for node in track.find_children("*Geo", "CSGShape3D", true, false):
		var made: Array = node.get_meshes()
		if made.size() == 2:
			_solid(made[1], node.global_transform * (made[0] as Transform3D))
	await physics_frame
	await physics_frame
	for k in range(0, _rows.size(), maxi(roundi(9.0 / (float(_rows[1][0]) - float(_rows[0][0]))), 1)):
		var r: Array = _rows[k]
		for side: float in [-16.0, 0.0, 16.0]:
			var at := Vector3(r[1], r[2], r[3]) + Vector3(r[4], r[5], r[6]) * side + Vector3(r[7], r[8], r[9]) * 10.4
			var key := Vector2i(floori(at.x / 64.0), floori(at.z / 64.0))
			if not _eyes.has(key):
				_eyes[key] = PackedVector3Array()
			_eyes[key].append(at)


func _solid(mesh: Mesh, at: Transform3D) -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = mesh.create_trimesh_shape()
	(shape.shape as ConcavePolygonShape3D).backface_collision = true
	body.add_child(shape)
	root.add_child(body)
	body.global_transform = at


## Whether the top of a tree shows to any race camera near enough for the versions from close by.
func _shows(top: Vector3) -> bool:
	var space := root.get_world_3d().direct_space_state
	var here := Vector2i(floori(top.x / 64.0), floori(top.z / 64.0))
	for dz in range(-3, 4):
		for dx in range(-3, 4):
			for eye in _eyes.get(here + Vector2i(dx, dz), PackedVector3Array()):
				if eye.distance_squared_to(top) < 175.0 * 175.0 and space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, top)).is_empty():
					_seen += 1
					return true
	_unseen += 1
	return false


## Metres in plan to the middle of the road.
func _to_road(x: float, z: float) -> float:
	var least := INF
	for k in _near(x, z, FAR_FROM_ROAD):
		least = minf(least, Vector2(_rows[k][1] - x, _rows[k][3] - z).length())
	return least
