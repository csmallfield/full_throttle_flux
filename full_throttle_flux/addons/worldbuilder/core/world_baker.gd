class_name WorldBaker
extends RefCounted
## Turns a recipe into a StreamedMap by running the stages in order (ARCHITECTURE "the idea"):
## heights from GroundFields on the WorkerThreadPool, then the recipe's rules (RuleEngine, also on
## the pool: primary, influence, dependent), then the splat (G8: SurfaceLayers weights per sample,
## after every scatter stage because weights may read influence), then MapBaker for the far meshes
## and navigation. `remake_area` redoes only the scatter and splat around changed pieces. Knows
## nothing about any biome.
##
## The thread pool is allowed here because this is bake time, not streaming. Each row of samples is
## written to its own slot and the rows are joined in order, so the bytes never depend on `threads`.

const BakeThreads := preload("res://addons/worldbuilder/core/bake_threads.gd")
const TERRAIN_SHADER := "res://addons/worldbuilder/surface/terrain.gdshader"
## (G9) The same terrain with Noise Lab's Damp Blob; used when present (the folder is optional).
const TERRAIN_SHADER_NOISELAB := "res://addons/worldbuilder/surface/optional/noiselab/terrain_noiselab.gdshader"

## Bake threads (heights and scatter). The bytes never depend on it.
var threads: int = clampi(OS.get_processor_count() - 1, 1, 8)
var rule_counts: Dictionary = {}   ## Records per rule id, from the last bake.
var scatter_timings: Dictionary = {}   ## RuleEngine.timings of the last bake (seconds per rule, "dependent").
var fields: GroundFields      ## The fields of the last bake, for whoever wants to keep reading them.
var timings: Dictionary = {}  ## Seconds per stage of the last bake.
## (G5) Promoted IDs of the last bake that the host's is_valid_id refused (each also logged as an error).
var invalid_ids := PackedStringArray()
## (G5) How the promoted IDs changed against the map this one replaced: {removed, added}, each sorted.
## Filled by GroundFiles (which knows the old map); empty when there was nothing to compare with.
var promoted_change: Dictionary = {}
## (G6) Pins of the last full scatter whose ID no longer exists (RuleEngine.orphans), each printed too.
var orphaned_pins := PackedStringArray()


## A new map from `recipe` into `folder`. `report` gets (what, done 0..1). `parent` must be in the
## tree (MapBaker is a node). `nav` false skips navigation (far meshes are still made).
func make(parent: Node, host: WorldHost, recipe: GroundRecipe, folder: String, report: Callable = Callable(),
		nav: bool = true) -> StreamedMap:
	assert(recipe.is_valid(), "WorldBaker needs a valid recipe:\n" + recipe.error_text())
	var started := Time.get_ticks_msec()
	_tell(report, "Shaping the ground", 0.0)
	for i in 2:
		await parent.get_tree().process_frame   # so that the message can be seen
	fields = GroundFields.new(recipe, host, null, {}, null, threads)
	var map := new_map(recipe, host, folder)
	map.derived = fields.derived_values()
	map.water = fields.water
	if map.water:
		print("Water: %s; solved in %.1f s %s." % [map.water.summary, map.water.seconds.total, map.water.seconds])
		for line in map.water.problems:
			push_warning("Water edit " + line)
	await make_ground(map, fields, report, parent.get_tree())
	make_shore(map, fields)
	var shaped := Time.get_ticks_msec()
	_tell(report, "Scattering", 0.0)
	await parent.get_tree().process_frame
	scatter(map, fields, recipe, host)
	var scattered := Time.get_ticks_msec()
	_tell(report, "Laying the ground layers", 0.0)
	await parent.get_tree().process_frame
	await make_splat(map, fields, Rect2i(), report, parent.get_tree())
	var splatted := Time.get_ticks_msec()
	_tell(report, "Colouring the far ground", 0.0)
	await parent.get_tree().process_frame
	far_textures(map, recipe)
	var textured := Time.get_ticks_msec()
	var baker := MapBaker.new()
	baker.deepest_wade = host.deepest_wade_m()
	parent.add_child(baker)
	if nav:
		await baker.bake(map, report)
	else:
		far_only(map)
	baker.queue_free()
	var done := Time.get_ticks_msec()
	timings = {"total": (done - started) / 1000.0, "ground": (shaped - started) / 1000.0,
			"scatter": (scattered - shaped) / 1000.0, "splat": (splatted - scattered) / 1000.0,
			"far_textures": (textured - splatted) / 1000.0, "far_and_nav": (done - textured) / 1000.0}
	print("Map made in %.1f s (ground %.1f s on %d threads, scatter %.1f s, splat %.1f s, far textures %.2f s %s, far and nav %.1f s)." % [
			timings.total, timings.ground, threads, timings.scatter, timings.splat, timings.far_textures, FarTextures.timings,
			timings.far_and_nav])
	return map


## The rules' records into the map (RuleEngine on `threads` threads). Needs the baked heights.
func scatter(map: StreamedMap, with_fields: GroundFields, recipe: GroundRecipe, host: WorldHost) -> void:
	var engine := RuleEngine.new()
	engine.threads = threads
	engine.run(map, with_fields, recipe, host)
	rule_counts = engine.counts
	scatter_timings = engine.timings
	_print_scatter(engine, "Scatter")
	orphaned_pins = engine.orphans
	for line in orphaned_pins:
		print("Orphaned pin: " + line)
	check_ids(map, host)


## A partial remake of an already made map (TDD 7 and 11): the `changed` pieces plus the halo get
## their records made again, every stage in order (RuleEngine.run_area), with the map's own heights.
## Returns the pieces whose records were replaced; they need MapBaker again.
func remake_area(map: StreamedMap, recipe: GroundRecipe, host: WorldHost, changed: Array[Vector2i]) -> Array[Vector2i]:
	fields = GroundFields.new(recipe, host, null, {}, map.water, threads)
	fields.use_baked(map.heights)
	var engine := RuleEngine.new()
	engine.threads = threads
	var affected := engine.run_area(map, fields, recipe, host, changed)
	rule_counts = engine.counts
	scatter_timings = engine.timings
	_print_scatter(engine, "Partial scatter of %d pieces (halo %.0f m)" % [affected.size(), RuleEngine.halo(recipe)])
	check_ids(map, host)
	# Influence changed only within the halo of the changed pieces, so only the affected pieces' splat can.
	for at in affected:
		var low := at * map.piece_cells()
		make_splat(map, fields, Rect2i(low, Vector2i.ONE * (map.piece_cells() + 1)))
	return affected


## (G13) The far ground's colour and normal textures into the map (FarTextures), from its splat,
## heights and records and the layers' far colours. After the splat; again after a partial remake.
func far_textures(map: StreamedMap, recipe: GroundRecipe) -> void:
	FarTextures.make(map, LayerTextures.far_colors(recipe, LayerTextures.open(recipe)), threads)


## Asks the host about every promoted ID (TDD 11: every promoted ID passes the project's ID check).
## Refused ones go into `invalid_ids` and the log.
func check_ids(map: StreamedMap, host: WorldHost) -> PackedStringArray:
	invalid_ids = PackedStringArray()
	for id in map.all_promoted_ids():
		if not host.is_valid_id(id):
			invalid_ids.append(id)
	if not invalid_ids.is_empty():
		push_error("%d promoted IDs fail the host's is_valid_id, first %s." % [invalid_ids.size(), invalid_ids[0]])
	return invalid_ids


## Promoted IDs in `before` but not `after` (removed or renamed: a game that saves them should bump its
## save version, TDD 8), and the other way round. Both lists sorted.
static func promoted_diff(before: PackedStringArray, after: PackedStringArray) -> Dictionary:
	var now := {}
	for id in after:
		now[id] = true
	var then := {}
	var removed := PackedStringArray()
	for id in before:
		then[id] = true
		if not now.has(id):
			removed.append(id)
	var added := PackedStringArray()
	for id in after:
		if not then.has(id):
			added.append(id)
	removed.sort()
	added.sort()
	return {"removed": removed, "added": added}


static func _print_scatter(engine: RuleEngine, what: String) -> void:
	var parts := PackedStringArray()
	for id: String in engine.counts:
		parts.append("%s %d (%.2f s)" % [id, engine.counts[id], engine.timings[id]])
	print("%s: %s; assets %.2f s, dependent stage %.2f s, filing %.2f s." % [what,
			", ".join(parts) if not parts.is_empty() else "no rules", engine.timings.get("assets", 0.0),
			engine.timings.get("dependent", 0.0), engine.timings.get("filing", 0.0)])


## An empty StreamedMap the size of the recipe, with the terrain materials: near and far, both from
## the recipe's layers (and its packed layer textures, when it has them: LayerTextures).
static func new_map(recipe: GroundRecipe, host: WorldHost, folder: String) -> StreamedMap:
	var map := StreamedMap.new()
	map.folder = folder
	map.places_folder = host.places_folder()
	map.piece_size = recipe.piece
	map.pieces = roundi(recipe.size / recipe.piece)
	map.cell = recipe.cell
	var textures := LayerTextures.open(recipe)
	if textures != null:
		for problem in textures.problems:
			print("Layer textures (%s): %s" % [recipe.name, problem])
	map.ground_material = terrain_material(recipe, textures, false)
	map.far_material = terrain_material(recipe, textures, true)
	return map


## The terrain shader for `recipe`'s layers (up to 8, splat order). Near: the packed textures when
## `textures` isn't null, else the flat colours. Far (`far`): the layers' far colours (packed averages
## when there are textures), no textures. Both get the macro mask when there is one.
static func terrain_material(recipe: GroundRecipe, textures: LayerTextures, far: bool) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = load(TERRAIN_SHADER_NOISELAB if ResourceLoader.exists(TERRAIN_SHADER_NOISELAB) else TERRAIN_SHADER)
	var colors := LayerTextures.far_colors(recipe, textures) if far else PackedColorArray()
	var vectors := {"slot": [], "tile": [], "triplanar": [], "damp": [], "soaks": [], "tiling": []}
	for k in SurfaceLayers.MAX_LAYERS:
		var color := Color.BLACK
		var slot := -1.0
		var tile := 4.0
		var triplanar := 0.0
		var damp := 0.0
		var soaks := 0.0
		var tiling := 0.0
		if k < recipe.layers.size():
			var layer: Dictionary = recipe.layers[k]
			var c: Array = layer.color
			color = colors[k] if far else Color(c[0], c[1], c[2])
			var texture: Dictionary = layer.get("texture", {})
			if textures != null:
				slot = textures.slots[k]
			tile = float(texture.get("tile_m", 4.0))
			triplanar = 1.0 if texture.get("triplanar", false) else 0.0
			damp = float(texture.get("damp", 0.0))
			soaks = float(texture.get("soaks", 0.0))
			tiling = float(maxi(LayerChecks.TILINGS.find(texture.get("tiling", "plain")), 0))
		material.set_shader_parameter("color_%d" % k, color)
		vectors.slot.append(slot)
		vectors.tile.append(tile)
		vectors.triplanar.append(triplanar)
		vectors.damp.append(damp)
		vectors.soaks.append(soaks)
		vectors.tiling.append(tiling)
	for key: String in vectors:
		var v: Array = vectors[key]
		material.set_shader_parameter(key + "_a", Vector4(v[0], v[1], v[2], v[3]))
		material.set_shader_parameter(key + "_b", Vector4(v[4], v[5], v[6], v[7]))
	material.set_shader_parameter("far", far)
	material.set_shader_parameter("textured", textures != null and not far)
	material.set_shader_parameter("textured_far", textures != null and far)
	material.set_shader_parameter("damp_m", recipe.layer_damp_m)
	if not far and not recipe.water.is_empty():
		material.set_shader_parameter("shore_on", true)
	if textures != null and not far:
		material.set_shader_parameter("albedo_height", textures.albedo)
		material.set_shader_parameter("normal_rough_ao", textures.material)
	var macro_field: FieldImage = recipe.image_fields.get(recipe.layer_macro.get("field", ""))
	if textures != null and textures.macro != null and macro_field != null:
		material.set_shader_parameter("macro", textures.macro)
		material.set_shader_parameter("has_macro", true)
		material.set_shader_parameter("macro_tile_m", macro_field.m_per_px * macro_field.width)
		material.set_shader_parameter("macro_origin", macro_field.origin)
		material.set_shader_parameter("macro_tint", float(recipe.layer_macro.get("tint", 0.2)))
		material.set_shader_parameter("macro_breakup", float(recipe.layer_macro.get("breakup", 0.3)))
	else:
		material.set_shader_parameter("has_macro", false)
	return material


## Fills in the map's heights. With a `tree` it reports progress each frame; without one it
## just waits for the threads. Each thread gets its own copy of the fields and takes every
## `threads`-th row; each row is a pure function of its z, written to its own slot.
func make_ground(map: StreamedMap, with_fields: GroundFields, report: Callable = Callable(), tree: SceneTree = null) -> void:
	var n := map.samples()
	map.heights = with_fields.take_land()
	if map.heights.size() == n * n:   # the water needed them all already
		with_fields.use_baked(map.heights)
		return
	var count := maxi(threads, 1)
	var copies: Array[GroundFields] = [with_fields]
	for k in range(1, count):
		copies.append(with_fields.copy_for_thread())
	var rows: Array = []
	rows.resize(n)
	var done: Array[int] = []
	done.resize(count)
	done.fill(0)
	var half := map.size() * 0.5
	var step := map.cell
	var task := BakeThreads.start(n, count, func(k: int, j: int) -> void:
			rows[j] = copies[k].fill_row(j * step - half, n, step, half)
			done[k] += 1, "Worldbuilder heights")
	while tree and not BakeThreads.is_done(task):
		var finished := 0
		for each: int in done:
			finished += each
		_tell(report, "Shaping the ground", float(finished) / n)
		await tree.process_frame
	BakeThreads.wait(task)
	map.heights = PackedFloat32Array()
	for j in n:
		map.heights.append_array(rows[j])
	with_fields.use_baked(map.heights)


## (G8) Fills in the splat from `with_fields` (which must have the baked heights and, for layers
## reading influence, the scatter's emitters): the whole map, or only the samples in `block` (sample
## indices, clipped to the map) of a splat already there. Rows on the thread pool, each a pure
## function of its z, joined in order, so the bytes never depend on `threads`. With a `tree` it reports
## progress each frame; without one it just waits for the threads.
func make_splat(map: StreamedMap, with_fields: GroundFields, block := Rect2i(), report: Callable = Callable(),
		tree: SceneTree = null) -> void:
	var n := map.samples()
	var layers := with_fields.surface
	# A map made before the splat existed (or with another layer count) gets a whole one.
	var whole := block.size == Vector2i.ZERO or map.splat.size() != layers.planes
	var area := Rect2i(0, 0, n, n) if whole else block.intersection(Rect2i(0, 0, n, n))
	var count := maxi(threads, 1)
	var copies: Array[GroundFields] = [with_fields]
	for k in range(1, count):
		copies.append(with_fields.copy_for_thread())
	var rows: Array = []
	rows.resize(area.size.y)
	var half := map.size() * 0.5
	var step := map.cell
	var done: Array[int] = []
	done.resize(count)
	done.fill(0)
	var task := BakeThreads.start(area.size.y, count, func(k: int, j: int) -> void:
			var mine := copies[k]
			rows[j] = mine.surface.splat_row(mine, (area.position.y + j) * step - half, area.position.x * step - half,
					area.size.x, step)
			done[k] += 1, "Worldbuilder splat")
	while tree and not BakeThreads.is_done(task):
		var finished := 0
		for each: int in done:
			finished += each
		_tell(report, "Laying the ground layers", float(finished) / area.size.y)
		await tree.process_frame
	BakeThreads.wait(task)
	if whole:
		map.splat.clear()
		for p in layers.planes:
			var plane := PackedByteArray()
			for j in n:
				plane.append_array(rows[j][p])
			map.splat.append(plane)
		return
	for p in layers.planes:
		var plane: PackedByteArray = map.splat[p]
		for j in area.size.y:
			var row: PackedByteArray = rows[j][p]
			var at := ((area.position.y + j) * n + area.position.x) * 4
			for b in row.size():
				plane[at + b] = row[b]
		map.splat[p] = plane


## StreamedMap.shore: the ground by the water, for the wet band and for what's made near the camera. Needs the baked heights.
func make_shore(map: StreamedMap, with_fields: GroundFields) -> void:
	map.shore = PackedByteArray()
	if map.water == null:
		return
	var n := map.samples()
	var rows: Array = []
	rows.resize(n)
	var copies: Array[GroundFields] = [with_fields]
	for k in range(1, maxi(threads, 1)):
		copies.append(with_fields.copy_for_thread())
	var heights := map.heights
	var corner := map.corner()
	var cell := map.cell
	BakeThreads.run(n, copies.size(), func(k: int, j: int) -> void:
			rows[j] = _shore_row(copies[k].water, heights, j, n, corner, cell), "Worldbuilder shore")
	for j in n:
		map.shore.append_array(rows[j])


static func _shore_row(water: WaterMap, heights: PackedFloat32Array, j: int, n: int, corner: Vector2, cell: float) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(n * 4)
	var skip := 0
	for i in n:
		var p := corner + Vector2(i, j) * cell
		if i % 4 == 0 and water.distance(p) > WaterMap.ABOVE_M + cell * 4.0 + water.step:
			skip = i + 4
		if i < skip:
			out[i * 4] = 255
			continue
		var over := water.above(p, heights[j * n + i])
		if over >= WaterMap.FAR:
			out[i * 4] = 255
			continue
		out[i * 4] = clampi(roundi((over - StreamedMap.SHORE_LOW) / (StreamedMap.SHORE_HIGH - StreamedMap.SHORE_LOW) * 255.0), 0, 255)
		var sea := water.sea_share(p)
		out[i * 4 + 1] = roundi(clampf(water.splash(p) * 0.5, 0.0, 1.0) * 255.0)
		out[i * 4 + 2] = roundi(sea * 255.0)
		out[i * 4 + 3] = roundi(clampf(water.distance(p) / 16.0, 0.0, 1.0) * 255.0)
	return out


## Far meshes only, without navigation: what MapBaker.bake does before its navigation part.
static func far_only(map: StreamedMap) -> void:
	map.far_meshes.resize(map.pieces * map.pieces)
	map.far_things.resize(map.pieces * map.pieces)
	for i in map.pieces * map.pieces:
		@warning_ignore("integer_division")
		var at := Vector2i(i % map.pieces, i / map.pieces)
		var far := map.ground_mesh(at, roundi(MapBaker.FAR_CELL / map.cell))
		far.surface_set_material(0, map.far_material)
		map.far_meshes[i] = far
		map.far_things[i] = MapBaker.far_things(map, at)


static func _tell(report: Callable, what: String, done: float) -> void:
	if report.is_valid():
		report.call(what, done)
