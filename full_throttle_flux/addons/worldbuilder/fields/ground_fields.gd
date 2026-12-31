class_name GroundFields
extends RefCounted
## Every height, rule and surface weight reads the ground through this one object (TDD 5); the
## layer weights themselves are SurfaceLayers (`surface`, `layer_weights`, G8). Built from
## a valid GroundRecipe and the host (levels from `host.levels()`, road stops from
## `host.resolve_stop()`). Plain data: no nodes, and every query only reads, so bake threads may call
## it at once.
##
## The height program is the recipe's ordered list of terms, applied to h = 0:
##   "add"             h += masks * amplitude_m * value. `value` is the named field (optionally
##                     remapped by a smoothstep), or 1 with no field. `masks` multiply in order; each
##                     reads a field or a built-in source (road_distance m, edge_distance m, level 0/1),
##                     takes smoothstep(from, to, it) if given, and 1 - that if "invert". A term whose
##                     masks are 0 adds nothing and skips its noise.
##   "flatten_levels"  for each host level (sorted by centre), within flat + slope metres:
##                     h = lerp(level y, h, smoothstep(flat, flat + min(|level y - h| * climb_per_m +
##                     blend_min_m, slope), distance)). The further it has to climb, the longer the blend.
##   "heightmap"       (G18) v = image * scale + offset_m, w = masks * smoothstep(0, edge_falloff_m,
##                     metres inside the image's edge) (no fade without edge_falloff_m);
##                     mode "replace" (default): h = lerp(h, v, w); "add": h += w * v. The image is a baked
##                     image field in metres (its range says what black and white are), usually
##                     edge "clamp" and filter "bicubic". A term whose w is 0 skips the image.
## Fields are FastNoiseLite noises: seed = recipe seed + seed_offset, frequency = 1 / wavelength_m,
## FBM when octaves > 1 (else none), the recipe's gain and lacunarity (default 2).
## (G18) An add term's field and any term's masks may also name a baked image field (its units: 0..1,
## or metres or degrees) or a mask edit (0..1, 0 outside its image), read through FieldImage. Noise
## Lab noises (Directional, Cells, Grunge...) baked as image fields can so shape heights.
##
## Hand edits (G6, GroundEdits): stamps and splines change the program's height inside height_at, so
## height(), the baked grid, slope and every rule see the same edited ground. Masks are fields for
## sample(); spline_distance(tag, xz) and scatter_excluded(xz) are what rules read of them.
##
## Baked image fields (G7, FieldChecks): `fields/<name>.json` plus its R16 image, decoded once when the
## recipe loads; sample(name) reads them bilinearly, wrapping, at their m_per_px (FieldImage). The
## bake never calls Noise Lab: the committed image is the field.
##
## Derived fields (DerivedFields; format in FieldChecks): `fields` entries with a "derived" kind
## (landform, slope, northness, eastness, combine), worked out from height() on an 8 m grid when this
## object is made and then read like baked image fields. A height term can't read one.
##
## Water (WaterSolve, WaterCarver, WaterMap): a recipe with a `water` block gets its water worked out here, right
## after the edits and before the derived fields, over the finished land, which is carved to fit it. The carving
## is part of height_at from then on; `saved_water` (StreamedMap.water) brings it back at play time. water_at(xz) and the fields water_depth, water_distance and water_speed read it.
##
## Placed records and influence (G4): during a bake RuleEngine hands over each stage's records
## (`add_records`) and influence emitters (`add_emitter`) on the main thread, between stages; bake
## threads then only read them through `query(bounds, tags)` and `influence(tag, xz)`. Thread copies
## share the same Placed object. influence = the largest strength * (1 - smoothstep(0, radius, d))
## over the tag's emitters (max, not sum, so it stays in 0..strength and never depends on order).

## Distances to roads are worked out on a grid this far apart and blended; within EXACT_WITHIN metres
## of a road they're exact (segments near each grid square), and further away never below FAR_FLOOR.
const ROAD_GRID := 16.0
const EXACT_WITHIN := 20.0
const FAR_FLOOR := 12.0
## The largest scale cover_near allows for when it looks for lying things centred further away.
const LIES_SCALE := 2.0
## Records and emitters are kept in square buckets this many metres wide.
const PLACED_CELL := 32.0

const BakeThreads := preload("res://addons/worldbuilder/core/bake_threads.gd")
const WaterCarver := preload("res://addons/worldbuilder/water/water_carver.gd")

enum { SRC_FIELD, SRC_ROAD, SRC_EDGE, SRC_LEVEL, SRC_IMAGE }
enum { TERM_ADD, TERM_FLATTEN, TERM_HEIGHTMAP }


class Mask:
	var source: int
	var noise: FastNoiseLite
	var image: FieldImage        ## (G18) SRC_IMAGE: a baked image field or a mask edit.
	var stepped: bool = false
	var from: float
	var to: float
	var invert: bool = false


class Term:
	var kind: int
	var noise: FastNoiseLite      ## null: the value is 1 (or the image's, when there is one).
	var image: FieldImage         ## (G18) add: the field is an image; heightmap: the heights.
	var replace: bool = true      ## (G18) heightmap mode.
	var scale: float = 1.0
	var offset: float = 0.0
	var fade: float = 0.0         ## (G18) edge_falloff_m; 0 = no fade.
	var rect := Rect2()           ## (G18) the heightmap image on the ground.
	var remapped: bool = false
	var from: float
	var to: float
	var amplitude: float
	var masks: Array[Mask] = []
	var climb: float
	var blend_min: float


## What earlier stages placed, shared by every thread copy. Only written between stages.
class Placed:
	var records: Dictionary = {}    ## Vector2i bucket -> Array of ScatterRecord
	var emitters: Dictionary = {}   ## StringName tag -> {Vector2i bucket: PackedFloat64Array [x, z, radius, strength]...}


var recipe: GroundRecipe
var host: WorldHost
var size: float
var cell: float
var roads: Array[PackedVector2Array] = []   ## Baked points of each road.
var levels: Array[Array] = []               ## [centre: Vector3, flat, slope], sorted by centre.

var _noises: Dictionary[StringName, FastNoiseLite] = {}
var _images: Dictionary[StringName, FieldImage] = {}   ## (G7) This copy's own image field objects, derived fields among them.
## (G18) The mask edits as images for height terms (this copy's own objects; GroundEdits has others).
var _mask_images: Dictionary[StringName, FieldImage] = {}
var _terms: Array[Term] = []
var _curves: Array[Curve2D] = []
var _grid_side: int
var _road_grid := PackedFloat32Array()
var _pieces_of_road: Dictionary[Vector2i, PackedVector2Array] = {}
## (G8) This copy's layer weights (its own objects, like the noises).
var surface: SurfaceLayers

## The final heights once baked (row after row, `_baked_side` a side), for slope_degrees.
var _baked := PackedFloat32Array()
var _baked_side: int = 0
var _program: Object   ## The height program compiled to GDScript; see _compile_program.
var _placed := Placed.new()
var _edits: GroundEdits   ## (G6) The recipe's hand edits.
var _edits_heights: bool = false
## Where the water is, or null (no `water` block in the recipe). This copy's own object.
var water: WaterMap
var _land := PackedFloat32Array()   ## The heights the water was worked out on, until a bake takes them.


## (G15) The play-time fields of a recipe folder, handed `baked` (use_map): what a game makes once
## after GroundFiles.fetch. Loading the recipe and making the fields (noises, road grid, edits) takes
## about 0.5 s for a 3 km map, so call it on a Thread of the game's own and keep the main thread
## going; the result is the same as on the main thread (fields_test). Null if the recipe is invalid.
static func make_for_play(recipe_folder: String, from_host: WorldHost, baked: StreamedMap) -> GroundFields:
	var loaded := GroundRecipe.load_folder(recipe_folder)
	if not loaded.is_valid():
		return null
	var made := GroundFields.new(loaded, from_host, null, baked.derived if baked else {}, baked.water if baked else null)
	if baked:
		made.use_map(baked)
	return made


## A copy with its own noises and term objects, for one bake thread: threads that share objects
## fight over their reference counts and run no faster than one.
func copy_for_thread() -> GroundFields:
	return GroundFields.new(recipe, host, self)


## One row of heights, `n` samples `step` metres apart from x = -half, at `z`.
func fill_row(z: float, n: int, step: float, half: float) -> PackedFloat32Array:
	var row := PackedFloat32Array()
	row.resize(n)
	for i in n:
		var x := i * step - half
		row[i] = height_at(x, z, road_distance_at(x, z))
	return row


## (G8) The weight of each ground layer at `xz` (recipe.layers order, summing to 1): the one weight
## function (SurfaceLayers) the splat, layer filters and material queries share.
func layer_weights(xz: Vector2) -> PackedFloat32Array:
	return surface.weights(self, xz)


## `like`: another GroundFields of the same recipe and host, whose road grid is copied instead of
## being worked out again (copy_for_thread). `saved`: the derived fields a bake kept in its map
## (StreamedMap.derived), read instead of being worked out again; `saved_water` likewise
## (StreamedMap.water). `threads`: for the heights the water solve needs; they never change the result.
func _init(from_recipe: GroundRecipe, from_host: WorldHost, like: GroundFields = null, saved: Dictionary = {},
		saved_water: WaterMap = null, threads: int = clampi(OS.get_processor_count() - 1, 1, 8)) -> void:
	assert(from_recipe.is_valid(), "GroundFields needs a valid recipe")
	recipe = from_recipe
	host = from_host
	size = recipe.size
	cell = recipe.cell
	for each in host.levels():
		if each.flat > 0.0:
			levels.append([each.centre, each.flat, each.slope])
	levels.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var fields: Dictionary = recipe.data.fields
	var names := fields.keys()
	names.sort()
	for field_name: String in names:
		if not recipe.derived.has(field_name):
			_noises[StringName(field_name)] = _make_noise(fields[field_name])
	var image_names := recipe.image_fields.keys()
	image_names.sort()
	for image_name: String in image_names:
		_images[StringName(image_name)] = (recipe.image_fields[image_name] as FieldImage).copy()
	if like:
		for mask_name: StringName in like._mask_images:
			_mask_images[mask_name] = like._mask_images[mask_name].copy()
	else:
		var mask_names := recipe.masks.keys()
		mask_names.sort()
		for mask_name: String in mask_names:
			var data: Dictionary = recipe.masks[mask_name]
			var image := FieldImage.new()
			image.width = data.width
			image.height = data.height
			image.values = FieldImage.from_bytes(data.values)
			image.divisor = 255.0
			image.m_per_px = data.m_per_px
			image.origin = data.origin
			_mask_images[StringName(mask_name)] = image
	for each: Dictionary in recipe.data.height:
		_terms.append(_compile(each))
	_program = _compile_program()
	_grid_side = int(size / ROAD_GRID) + 1
	if like:
		_placed = like._placed
		_baked = like._baked
		_baked_side = like._baked_side
		roads = like.roads.duplicate()
		_road_grid = like._road_grid.duplicate()
		_pieces_of_road = like._pieces_of_road.duplicate(true)
		_edits = like._edits.copy()
		_edits_heights = _edits.changes_heights()
		if like.surface == null:
			return   # `like` is still being made: this copy only works out heights for its water (_solve_water)
		if like.water:
			water = like.water.for_thread()
		for field_name: String in recipe.derived:
			_images[StringName(field_name)] = like._images[StringName(field_name)].copy()
		surface = SurfaceLayers.new(recipe, _noises, _images)
		return
	for stops: Array in recipe.data.roads:
		var curve := Roads.bend(stops, host.resolve_stop)
		_curves.append(curve)
		roads.append(curve.get_baked_points())
	_measure_roads()
	_edits = GroundEdits.make(recipe, self)
	_edits_heights = _edits.changes_heights()
	if not recipe.water.is_empty():
		_take_water(saved_water, threads)
	if not recipe.derived.is_empty() and not DerivedFields.from_saved(saved, recipe.derived, size, _images):
		DerivedFields.make(recipe.derived, self, _images)
	surface = SurfaceLayers.new(recipe, _noises, _images)


## The derived fields' grids, for a bake to keep in its map.
func derived_values() -> Dictionary[String, PackedFloat32Array]:
	var out: Dictionary[String, PackedFloat32Array] = {}
	for field_name: String in recipe.derived:
		out[field_name] = _images[StringName(field_name)].values
	return out


# === water ===

## The saved water if it fits this map, else a fresh solve over the finished land.
func _take_water(saved: WaterMap, threads: int) -> void:
	var samples := roundi(size / cell) + 1
	@warning_ignore("integer_division")
	var side := (samples - 1) / WaterSolve.stride_for(samples, cell) + 1
	if saved and saved.side == side:
		water = saved.for_thread()
		water.prepare()
		return
	_land = _all_heights(samples, threads)
	var solve := WaterSolve.new()
	solve.settings = recipe.water
	solve.heights = _land
	solve.samples = samples
	solve.cell = cell
	solve.corner = Vector2.ONE * size * -0.5
	solve.rain = _rain(side, size / (side - 1))
	var carver := WaterCarver.new()   # the hand edits for water, and the shape of its beds
	carver.edits = recipe.water_edits
	carver.map_seed = recipe.map_seed
	solve.carver = carver
	_land = PackedFloat32Array()      # the solve's alone while it's carved
	water = solve.run()
	water.look = recipe.water.get("look", {})
	_land = solve.heights


## Every height of the map, row after row, on `threads` threads.
func _all_heights(samples: int, threads: int) -> PackedFloat32Array:
	var copies: Array[GroundFields] = []
	for k in maxi(threads, 1):
		copies.append(copy_for_thread())
	var rows: Array = []
	rows.resize(samples)
	var half := size * 0.5
	BakeThreads.run(samples, copies.size(), func(k: int, j: int) -> void:
			rows[j] = copies[k].fill_row(j * cell - half, samples, cell, half), "Worldbuilder land for water")
	var heights := PackedFloat32Array()
	for row: PackedFloat32Array in rows:
		heights.append_array(row)
	return heights


## The rain at each point of the solve's grid in mm a year, or nothing when it's the same everywhere.
func _rain(side: int, step: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if not recipe.water.rain_mm is Dictionary:
		return out
	var about: Dictionary = recipe.water.rain_mm
	var source := StringName(about.field)
	var low := float(about.smoothstep[0]) if about.has("smoothstep") else 0.0
	var high := float(about.smoothstep[1]) if about.has("smoothstep") else 1.0
	var driest := float(about.mm[0])
	var wettest := float(about.mm[1])
	out.resize(side * side)
	for j in side:
		for i in side:
			var v := sample(source, Vector2(i, j) * step - Vector2.ONE * size * 0.5)
			out[j * side + i] = lerpf(driest, wettest, smoothstep(low, high, v))
	return out


## Hands over the map's heights the water was worked out on (empty without water, or once taken), so that a
## bake doesn't work them out twice.
func take_land() -> PackedFloat32Array:
	var out := _land
	_land = PackedFloat32Array()
	return out


## The water at `xz`: {kind (WaterMap.NONE, SEA, STANDING or CHANNEL), body (its number, 0 in a channel),
## channel (its number, -1 outside one), level (metres), depth, flow (a unit vector in XZ, ZERO in the sea and in
## standing water), speed (m/s), distance (metres to the nearest water's edge, below 0 in water)}. Where
## there's no water: kind NONE, depth 0 and level NAN.
func water_at(xz: Vector2) -> Dictionary:
	var out := {"kind": WaterMap.NONE, "body": 0, "channel": -1, "level": NAN, "depth": 0.0, "flow": Vector2.ZERO,
			"speed": 0.0, "distance": WaterMap.FAR}
	if water == null:
		return out
	out.distance = water.distance(xz)
	var ground := _height_for_slope(xz.x, xz.y)
	var n := water.body_at(xz, ground)
	if n > 0:
		out.kind = water.bodies[n].kind
		out.body = n
		out.level = water.level_of(n)
		out.depth = out.level - ground
		return out
	var channel := water.channel_at(xz)
	if not channel.is_empty() and channel.from_edge < 0.0 and channel.level > ground:
		out.kind = WaterMap.CHANNEL
		out.channel = channel.channel
		out.level = channel.level
		out.depth = out.level - ground
		out.flow = channel.flow
		out.speed = channel.speed
	return out


## How high the water at `xz` stands now, in metres in the world: the still level, and at sea the waves at `time` (seconds on the sea's
## own clock; left out: as they're drawn now). NAN where there's no water. The sea's answer costs about 0.2 ms, the others 0.02.
## For play time: the waves need the baked map (use_map).
func water_surface(xz: Vector2, time: float = NAN) -> float:
	if water == null:
		return NAN
	var n := water.body_at(xz, _height_for_slope(xz.x, xz.y))
	if n == 0:
		var level := water.channel_level(xz)
		return level if level > _height_for_slope(xz.x, xz.y) else NAN
	if water.bodies[n].kind == WaterMap.SEA and map and map.sea_waves():
		return map.sea_waves().height_at(xz) if is_nan(time) else map.sea_waves().height_at(xz, time)
	return water.level_of(n)


## Whether someone who needs `deep` metres of water can swim at `xz`, by the still level: waves come and go.
func can_swim(xz: Vector2, deep: float = 1.3) -> bool:
	return water != null and water_depth(xz) >= deep


## Whether people can stand at `xz`: on dry ground, or in water no deeper than the host's deepest_wade_m. What navigation goes by.
func can_stand(xz: Vector2) -> bool:
	return water == null or water_depth(xz) <= host.deepest_wade_m()


## Metres of water at `xz`, 0 on land.
func water_depth(xz: Vector2) -> float:
	var ground := _height_for_slope(xz.x, xz.y)
	var n := water.body_at(xz, ground)
	return water.level_of(n) - ground if n > 0 else maxf(water.channel_level(xz) - ground, 0.0)


func _make_noise(field: Dictionary) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.noise_type = GroundRecipe.NOISE_TYPES[field.noise]
	noise.seed = recipe.map_seed + int(field.seed_offset)
	noise.frequency = 1.0 / float(field.wavelength_m)
	var octaves := int(field.octaves)
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM if octaves > 1 else FastNoiseLite.FRACTAL_NONE
	noise.fractal_octaves = octaves
	noise.fractal_gain = float(field.gain)
	noise.fractal_lacunarity = float(field.get("lacunarity", 2.0))
	return noise


func _compile(data: Dictionary) -> Term:
	var term := Term.new()
	if data.kind == "flatten_levels":
		term.kind = TERM_FLATTEN
		term.climb = float(data.climb_per_m)
		term.blend_min = float(data.blend_min_m)
		return term
	if data.kind == "heightmap":
		term.kind = TERM_HEIGHTMAP
		term.image = _images[StringName(data.field)]
		term.replace = data.get("mode", "replace") == "replace"
		term.scale = float(data.get("scale", 1.0))
		term.offset = float(data.get("offset_m", 0.0))
		term.fade = float(data.get("edge_falloff_m", 0.0))
		term.rect = Rect2(term.image.origin, Vector2(term.image.width, term.image.height) * term.image.m_per_px)
	else:
		term.kind = TERM_ADD
		term.amplitude = float(data.amplitude_m)
		if data.has("field"):
			var field := StringName(data.field)
			if _noises.has(field):
				term.noise = _noises[field]
			else:
				term.image = _image_named(field)
	if data.has("remap"):
		term.remapped = true
		term.from = float(data.remap.smoothstep[0])
		term.to = float(data.remap.smoothstep[1])
	for each: Dictionary in data.get("masks", []):
		var mask := Mask.new()
		match each.of:
			"road_distance":
				mask.source = SRC_ROAD
			"edge_distance":
				mask.source = SRC_EDGE
			"level":
				mask.source = SRC_LEVEL
			_:
				var field := StringName(each.of)
				if _noises.has(field):
					mask.source = SRC_FIELD
					mask.noise = _noises[field]
				else:
					mask.source = SRC_IMAGE
					mask.image = _image_named(field)
		var step: Variant = each.get("smoothstep", each.get("smoothstep_m"))
		if step != null:
			mask.stepped = true
			mask.from = float(step[0])
			mask.to = float(step[1])
		mask.invert = each.get("invert", false)
		term.masks.append(mask)
	return term


## (G18) A baked image field or, failing that, a mask edit, by name (this copy's own object).
func _image_named(field: StringName) -> FieldImage:
	return _images[field] if _images.has(field) else _mask_images[field]


## Writes the terms out as one straight GDScript function and compiles it: the same arithmetic in
## the same order as height_interpreted, without looping over term objects for every sample (about
## 1.7 times faster). Numbers are read from a PackedFloat64Array, so none are rounded by printing.
func _compile_program() -> Object:
	var k := PackedFloat64Array()
	var lines := PackedStringArray(["extends RefCounted", "var k: PackedFloat64Array", "var levels: Array"])
	var noise_list: Array[FastNoiseLite] = []
	var body := PackedStringArray()
	var constant := func(value: float) -> String:
		k.append(value)
		return "k[%d]" % (k.size() - 1)
	var noise_name := func(noise: FastNoiseLite) -> String:
		if not noise in noise_list:
			noise_list.append(noise)
			lines.append("var n%d: FastNoiseLite" % (noise_list.size() - 1))
		return "n%d" % noise_list.find(noise)
	var image_list: Array[FieldImage] = []
	var image_name := func(image: FieldImage) -> String:
		if not image in image_list:
			image_list.append(image)
			lines.append("var i%d: FieldImage" % (image_list.size() - 1))
		return "i%d" % image_list.find(image)
	for term in _terms:
		if term.kind == TERM_FLATTEN:
			body.append("	h = _flatten(x, z, h, %s, %s)" % [constant.call(term.climb), constant.call(term.blend_min)])
			continue
		body.append("	m = 1.0")
		for mask in term.masks:
			match mask.source:
				SRC_FIELD:
					body.append("	v = %s.get_noise_2d(x, z)" % noise_name.call(mask.noise))
				SRC_IMAGE:
					body.append("	v = %s.sample(Vector2(x, z))" % image_name.call(mask.image))
				SRC_ROAD:
					body.append("	v = road")
				SRC_EDGE:
					body.append("	v = %s - maxf(absf(x), absf(z))" % constant.call(size * 0.5))
				SRC_LEVEL:
					body.append("	v = 1.0 if _is_level(x, z) else 0.0")
			if mask.stepped:
				body.append("	v = smoothstep(%s, %s, v)" % [constant.call(mask.from), constant.call(mask.to)])
			if mask.invert:
				body.append("	v = 1.0 - v")
			body.append("	m *= v")
		if term.kind == TERM_HEIGHTMAP:
			if term.fade > 0.0:
				body.append("	v = minf(minf(x - %s, %s - x), minf(z - %s, %s - z))" % [constant.call(term.rect.position.x),
						constant.call(term.rect.end.x), constant.call(term.rect.position.y), constant.call(term.rect.end.y)])
				body.append("	m *= smoothstep(0.0, %s, v)" % constant.call(term.fade))
			body.append("	if m != 0.0:")
			body.append("		v = %s.sample(Vector2(x, z)) * %s + %s" % [image_name.call(term.image),
					constant.call(term.scale), constant.call(term.offset)])
			body.append("		h = lerpf(h, v, m)" if term.replace else "		h += m * v")
			continue
		var value := "1.0"
		if term.noise or term.image:
			if term.noise:
				value = "%s.get_noise_2d(x, z)" % noise_name.call(term.noise)
			else:
				value = "%s.sample(Vector2(x, z))" % image_name.call(term.image)
			if term.remapped:
				value = "smoothstep(%s, %s, %s)" % [constant.call(term.from), constant.call(term.to), value]
		body.append("	if m != 0.0:")
		body.append("		h += m * %s * %s" % [constant.call(term.amplitude), value])
	lines.append_array(["", "func height(x: float, z: float, road: float) -> float:", "	var h := 0.0",
			"	var m := 1.0", "	var v := 0.0"])
	lines.append_array(body)
	lines.append_array(["	return h", "",
		"func _is_level(x: float, z: float) -> bool:",
		"	for each: Array in levels:",
		"		var at: Vector3 = each[0]",
		"		var flat: float = each[1]",
		"		if Vector2(x - at.x, z - at.z).length() < flat:",
		"			return true",
		"	return false", "",
		"func _flatten(x: float, z: float, h: float, climb: float, blend_min: float) -> float:",
		"	for level: Array in levels:",
		"		var at: Vector3 = level[0]",
		"		var far := Vector2(x - at.x, z - at.z).length()",
		"		var flat: float = level[1]",
		"		var slope: float = level[2]",
		"		if far < flat + slope:",
		"			h = lerpf(at.y, h, smoothstep(flat, flat + minf(absf(at.y - h) * climb + blend_min, slope), far))",
		"	return h", ""])
	var script := GDScript.new()
	script.source_code = "
".join(lines)
	var error := script.reload()
	assert(error == OK, "GroundFields: the compiled height program didn't compile:
" + script.source_code)
	var program: Object = script.new()
	program.k = k
	program.levels = levels
	for i in noise_list.size():
		program.set("n%d" % i, noise_list[i])
	for i in image_list.size():
		program.set("i%d" % i, image_list[i])
	return program


# === queries ===

## The final ground height at a point (metres), from the recipe's height program and its height edits.
func height(xz: Vector2) -> float:
	return height_at(xz.x, xz.y, road_distance(xz))


## The same, when the road distance is already known (the baker works it out once per sample).
## Runs the program compiled to a small script (`_compile_program`), which is what the bake calls
## millions of times; `height_interpreted` is the same program, read term by term.
func height_at(x: float, z: float, road: float) -> float:
	var h: float = _program.height(x, z, road)
	if _edits_heights:
		h = _edits.apply(x, z, road, h)
	return _carved(x, z, h) if water else h


## `h` with what the water's carving changed there (WaterMap.change). Rounded to 32 bits first where it changed
## anything, as the baked heights were when the change was measured: so the two agree to the last bit.
func _carved(x: float, z: float, h: float) -> float:
	var change: float = water.change(x, z)
	return h if change == 0.0 else Vector2(h, 0.0).x + change


## The height program alone, before the hand edits.
func program_height(x: float, z: float, road: float) -> float:
	return _program.height(x, z, road)


func height_interpreted(x: float, z: float, road: float) -> float:
	var h := _interpreted(x, z, road)
	if _edits_heights:
		h = _edits.apply(x, z, road, h)
	return _carved(x, z, h) if water else h


func _interpreted(x: float, z: float, road: float) -> float:
	var h := 0.0
	for term in _terms:
		if term.kind == TERM_FLATTEN:
			for level in levels:
				var at: Vector3 = level[0]
				var far := Vector2(x - at.x, z - at.z).length()
				if far < level[1] + level[2]:
					h = lerpf(at.y, h, smoothstep(level[1], level[1] + minf(absf(at.y - h) * term.climb + term.blend_min, level[2]), far))
			continue
		var m := 1.0
		for mask in term.masks:
			var v: float
			match mask.source:
				SRC_FIELD:
					v = mask.noise.get_noise_2d(x, z)
				SRC_IMAGE:
					v = mask.image.sample(Vector2(x, z))
				SRC_ROAD:
					v = road
				SRC_EDGE:
					v = size * 0.5 - maxf(absf(x), absf(z))
				SRC_LEVEL:
					v = 1.0 if is_level(x, z) else 0.0
			if mask.stepped:
				v = smoothstep(mask.from, mask.to, v)
			if mask.invert:
				v = 1.0 - v
			m *= v
		if term.kind == TERM_HEIGHTMAP:
			if term.fade > 0.0:
				var inside := minf(minf(x - term.rect.position.x, term.rect.end.x - x), minf(z - term.rect.position.y, term.rect.end.y - z))
				m *= smoothstep(0.0, term.fade, inside)
			if m != 0.0:
				var hv := term.image.sample(Vector2(x, z)) * term.scale + term.offset
				h = lerpf(h, hv, m) if term.replace else h + m * hv
			continue
		if m == 0.0:
			continue
		var value := 1.0
		if term.noise or term.image:
			value = term.noise.get_noise_2d(x, z) if term.noise else term.image.sample(Vector2(x, z))
			if term.remapped:
				value = smoothstep(term.from, term.to, value)
		h += m * term.amplitude * value
	return h


## A named analytic field (about -1 to 1), a baked image field or derived field (its units), a mask edit (0 to 1), or a built-in: road_distance,
## edge_distance (m), level (0/1), height (m), slope_degrees, and in a recipe with water water_depth (m, 0 on
## land), water_distance (m, below 0 in water) and water_speed (m/s: a channel's, fading out 4 m beyond its edge), above_water (m: how far the ground stands above the water
## nearest to it, below 0 under water, 10000 further than 16 m from any), near_sea (1 where that water is the sea) and shore_gentle
## (0..1: how far the recipe's gentle shore was laid there, WaterShores). An unknown name is an error and gives
## NAN, never 0.
func sample(field: StringName, xz: Vector2) -> float:
	var noise: FastNoiseLite = _noises.get(field)
	if noise:
		return noise.get_noise_2d(xz.x, xz.y)
	var image: FieldImage = _images.get(field)
	if image:
		return image.sample(xz)
	if _edits.has_mask(field):
		return _edits.mask(field, xz)
	match field:
		&"road_distance":
			return road_distance(xz)
		&"edge_distance":
			return size * 0.5 - maxf(absf(xz.x), absf(xz.y))
		&"level":
			return 1.0 if level(xz) else 0.0
		&"height":
			return height(xz)
		&"slope_degrees":
			return slope_degrees(xz)
		&"water_depth" when water != null:
			return water_depth(xz)
		&"water_distance" when water != null:
			return water.distance(xz)
		&"water_speed" when water != null:
			return water.speed(xz)
		&"above_water" when water != null:
			return water.above(xz, _height_for_slope(xz.x, xz.y))
		&"near_sea" when water != null:
			return water.sea_share(xz)
		&"shore_gentle" when water != null:
			return water.gentle_at(xz)
	push_error("GroundFields: no field called '%s' in recipe '%s'." % [field, recipe.name])
	return NAN


func has_field(field: StringName) -> bool:
	return _noises.has(field) or _images.has(field) or _edits.has_mask(field)


## (G6) Metres to the nearest spline edit with `tag`: exact within GroundEdits.EXACT_M, that much
## further away (and everywhere if no spline has the tag).
## `upto`: only distances below it matter (faster near the curve when it's small).
func spline_distance(tag: StringName, xz: Vector2, upto: float = INF) -> float:
	return _edits.spline_distance(tag, xz, upto)


## (G6) Whether a spline with `tag` comes within GroundEdits.EXACT_M of `rect`.
func spline_near(tag: StringName, rect: Rect2) -> bool:
	return _edits.spline_near(tag, rect)


## (G6) Whether a mask edit keeps every rule's scatter off this point.
func scatter_excluded(xz: Vector2) -> bool:
	return _edits.excluded(xz)


func excludes_scatter() -> bool:
	return not _edits.excluding.is_empty()


# === levels ===

## Whether a point is inside a level's flat area (grown by `more` metres).
func level(xz: Vector2, more: float = 0.0) -> bool:
	return is_level(xz.x, xz.y, more)


func is_level(x: float, z: float, more: float = 0.0) -> bool:
	for each in levels:
		var at: Vector3 = each[0]
		var flat: float = each[1]
		if Vector2(x - at.x, z - at.z).length() < flat + more:
			return true
	return false


## Metres from the edge of the nearest level's flat area: negative inside it, INF with no levels.
func level_clearance(xz: Vector2) -> float:
	var least := INF
	for each in levels:
		var at: Vector3 = each[0]
		var flat: float = each[1]
		least = minf(least, Vector2(xz.x - at.x, xz.y - at.z).length() - flat)
	return least


# === gameplay (G11) ===
##
## Gameplay reads the ground through the same object as the bake (ADAPTATION 3, last row):
## material_at, surface_at, cover_near and drivable. During a bake they read the one weight function
## (SurfaceLayers.weights). At play time the scatter records and influence are gone (only a bake has
## them), so the layers that read influence couldn't be worked out again: `use_map(map)` hands over
## the baked map, and from then on the weights are the splat's, blended between the four samples
## around the point the way the ground shows them. The splat was made by that same weight function,
## so gameplay and the drawn surface can't disagree (tests/gameplay_test.gd checks the two at sample
## points). Every query only reads, so any thread may call them once use_map has run.

## (G11) The baked map, once handed over: its splat, heights and records answer the gameplay queries.
var map: StreamedMap
var _splat: Array[PackedByteArray] = []
var _splat_side: int = 0


## (G11) Hands over a baked map: slope reads its heights (use_baked), the material queries its splat,
## and cover_near its scattered and promoted records. For play time (the demo calls it after
## GroundFiles.fetch); a bake's own fields don't need it.
func use_map(baked: StreamedMap) -> void:
	map = baked
	use_baked(baked.heights)
	_splat = baked.splat
	_splat_side = baked.samples() if baked.splat.size() >= surface.planes else 0


## (G11) The weight of each layer at `xz` as gameplay sees it: the baked splat (bilinear, bytes / 255)
## once use_map has handed one over, else the weight function itself.
func material_weights(xz: Vector2) -> PackedFloat32Array:
	if _splat_side == 0:
		return layer_weights(xz)
	var last := _splat_side - 1
	var fx := clampf((xz.x + size * 0.5) / cell, 0.0, last - 0.001)
	var fz := clampf((xz.y + size * 0.5) / cell, 0.0, last - 0.001)
	var i := int(fx)
	var j := int(fz)
	var u := fx - i
	var v := fz - j
	var a := (j * _splat_side + i) * 4
	var b := a + _splat_side * 4
	var w := PackedFloat32Array()
	w.resize(surface.count)
	for k in surface.count:
		@warning_ignore("integer_division")
		var plane := _splat[k / 4]
		var o := k % 4
		w[k] = lerpf(lerpf(plane[a + o], plane[a + 4 + o], u), lerpf(plane[b + o], plane[b + 4 + o], u), v) / 255.0
	return w


## (G11) The id of the strongest ground layer at `xz` (ties: the first in layers.json).
func material_at(xz: Vector2) -> String:
	return surface.ids[SurfaceLayers.strongest(material_weights(xz))]


## (G11) The strongest layer at `xz` with its gameplay properties: {id, index, weight, grip,
## footstep, noise, tracks, drivable} (LayerChecks.GAMEPLAY). `blended`: grip and noise averaged
## over the layers by weight (SurfaceLayers.surface).
func surface_at(xz: Vector2, blended: bool = false) -> Dictionary:
	return surface.surface(material_weights(xz), blended)


## (G11) Scattered and promoted things within `radius` metres of `xz` (centre to centre) whose asset
## carries any of `tags`, or that block walking when `blocking` is true. A thing that lies (Scatter.lies_m)
## is as near as the nearest point of its length. Needs use_map. Promoted
## things the host says are gone are left out. Each: {id, asset, position (world, on the ground),
## radius (footprint at its scale), tags, blocks_walking, promoted, distance}, nearest first (ties
## by id). Reads the map's per-piece lists, so it costs the records of the pieces the circle touches.
func cover_near(xz: Vector2, radius: float, tags: PackedStringArray = PackedStringArray(["cover"]),
		blocking: bool = true) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if map == null:
		push_error("GroundFields.cover_near: no map yet (use_map)")
		return found
	var wanted: Array[bool] = []
	var longest := 0.0
	for about in map.scatters:
		longest = maxf(longest, about.lies_m * LIES_SCALE)
		var hit := blocking and about.blocks_walking
		for tag in tags:
			hit = hit or about.tags.has(tag)
		wanted.append(hit)
	var low := map.piece_at(Vector3(xz.x - radius - longest, 0.0, xz.y - radius - longest))
	var high := map.piece_at(Vector3(xz.x + radius + longest, 0.0, xz.y + radius + longest))
	for pz in range(maxi(low.y, 0), mini(high.y, map.pieces - 1) + 1):
		for px in range(maxi(low.x, 0), mini(high.x, map.pieces - 1) + 1):
			var index := map.piece_index(Vector2i(px, pz))
			var middle := map.piece_rect(Vector2i(px, pz)).get_center()
			for promoted in [false, true]:
				var lists: Array = map.promoted if promoted else map.scattered
				var id_lists: Array = map.promoted_ids if promoted else map.scatter_ids
				if lists.size() <= index:
					continue
				var n: PackedFloat32Array = lists[index]
				var ids: PackedStringArray = id_lists[index]
				for k in ids.size():
					var i := k * StreamedMap.SCATTER_NUMBERS
					var kind := int(n[i])
					if not wanted[kind]:
						continue
					var at := Vector2(middle.x + n[i + 1], middle.y + n[i + 3])
					var half := map.scatters[kind].lies_m * n[i + 5]
					var d := at.distance_to(xz)
					if half > 0.0:
						var line := Vector2(sin(n[i + 4]), cos(n[i + 4]))
						d = xz.distance_to(at + line * clampf((xz - at).dot(line), -half, half))
					if d > radius or (promoted and host.is_gone(ids[k])):
						continue
					var about: Scatter = map.scatters[kind]
					found.append({"id": ids[k], "asset": about.id, "position": Vector3(at.x, n[i + 2], at.y),
							"radius": about.footprint * n[i + 5], "tags": about.tags, "blocks_walking": about.blocks_walking,
							"promoted": promoted, "distance": d})
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.distance < b.distance or (a.distance == b.distance and a.id < b.id))
	return found


## (G11) A crude drivability check for AI: the slope is at most `max_slope` degrees, the strongest
## layer is `drivable` (layers.json gameplay), and no thing that blocks walking stands on the point
## (within its footprint plus `clearance` metres). The blocking test needs use_map.
func drivable(xz: Vector2, max_slope: float = 30.0, clearance: float = 1.0) -> bool:
	if slope_degrees(xz) > max_slope or not surface_at(xz).drivable:
		return false
	if map == null:
		return true
	for thing in cover_near(xz, 8.0 + clearance, PackedStringArray(), true):
		if thing.distance < thing.radius + clearance:
			return false
	return true


# === slope ===

## Hands over the final baked heights (StreamedMap.heights layout), so slope reads them.
func use_baked(heights: PackedFloat32Array) -> void:
	_baked = heights
	_baked_side = int(round(size / cell)) + 1


## Slope in degrees from heights `cell` metres apart (central differences). Reads the baked heights
## once `use_baked()` has been called; before that it works them out from `height()`, which is
## the same numbers, only slower.
func slope_degrees(xz: Vector2) -> float:
	var dx := (_height_for_slope(xz.x + cell, xz.y) - _height_for_slope(xz.x - cell, xz.y)) / (2.0 * cell)
	var dz := (_height_for_slope(xz.x, xz.y + cell) - _height_for_slope(xz.x, xz.y - cell)) / (2.0 * cell)
	return rad_to_deg(atan(sqrt(dx * dx + dz * dz)))


## The way down at `xz` (a unit vector in XZ), from the same heights as slope_degrees; ZERO where
## the ground is flat.
func downhill(xz: Vector2) -> Vector2:
	var dx := _height_for_slope(xz.x + cell, xz.y) - _height_for_slope(xz.x - cell, xz.y)
	var dz := _height_for_slope(xz.x, xz.y + cell) - _height_for_slope(xz.x, xz.y - cell)
	var down := Vector2(-dx, -dz)
	return down.normalized() if down.length() > 1e-6 else Vector2.ZERO


func _height_for_slope(x: float, z: float) -> float:
	if _baked_side == 0:
		return height(Vector2(x, z))
	var last := _baked_side - 1
	var fx := clampf((x + size * 0.5) / cell, 0.0, last - 0.001)
	var fz := clampf((z + size * 0.5) / cell, 0.0, last - 0.001)
	var i := int(fx)
	var j := int(fz)
	var a := j * _baked_side + i
	return lerpf(lerpf(_baked[a], _baked[a + 1], fx - i), lerpf(_baked[a + _baked_side], _baked[a + _baked_side + 1], fx - i), fz - j)


# === roads ===

func _measure_roads() -> void:
	_road_grid.resize(_grid_side * _grid_side)
	_road_grid.fill(INF)
	for j in _grid_side:
		for i in _grid_side:
			var p := Vector2(i, j) * ROAD_GRID - Vector2.ONE * size * 0.5
			var least := INF
			for curve in _curves:
				least = minf(least, p.distance_squared_to(curve.get_closest_point(p)))
			_road_grid[j * _grid_side + i] = sqrt(least)
	for road in roads:
		for k in road.size() - 1:
			var low := _grid_at(road[k].min(road[k + 1]) - Vector2.ONE * EXACT_WITHIN)
			var high := _grid_at(road[k].max(road[k + 1]) + Vector2.ONE * EXACT_WITHIN)
			for j in range(low.y, high.y + 1):
				for i in range(low.x, high.x + 1):
					var ends: PackedVector2Array = _pieces_of_road.get(Vector2i(i, j), PackedVector2Array())
					ends.append_array([road[k], road[k + 1]])
					_pieces_of_road[Vector2i(i, j)] = ends


func _grid_at(p: Vector2) -> Vector2i:
	return Vector2i(((p + Vector2.ONE * size * 0.5) / ROAD_GRID).floor())


## Metres to the middle of the nearest road: exact within EXACT_WITHIN, roughly right further away.
func road_distance(xz: Vector2) -> float:
	return road_distance_at(xz.x, xz.y)


func road_distance_at(x: float, z: float) -> float:
	var p := Vector2(x, z)
	var ends: PackedVector2Array = _pieces_of_road.get(_grid_at(p), PackedVector2Array())
	var least := INF
	for i in range(0, ends.size(), 2):
		least = minf(least, p.distance_squared_to(Geometry2D.get_closest_point_to_segment(p, ends[i], ends[i + 1])))
	if least < EXACT_WITHIN * EXACT_WITHIN:
		return sqrt(least)
	var fx := clampf((x + size * 0.5) / ROAD_GRID, 0.0, _grid_side - 1.001)
	var fz := clampf((z + size * 0.5) / ROAD_GRID, 0.0, _grid_side - 1.001)
	var a := int(fz) * _grid_side + int(fx)
	return maxf(lerpf(lerpf(_road_grid[a], _road_grid[a + 1], fx - int(fx)),
			lerpf(_road_grid[a + _grid_side], _road_grid[a + _grid_side + 1], fx - int(fx)), fz - int(fz)), FAR_FLOOR)


# === placed records and influence (G4) ===

## Forgets every record and emitter (this object and its thread copies).
func clear_placed() -> void:
	_placed.records.clear()
	_placed.emitters.clear()


## Adds records (ScatterRecord) for later queries. Main thread, between stages.
func add_records(list: Array) -> void:
	for record: ScatterRecord in list:
		var key := Vector2i((record.position / PLACED_CELL).floor())
		if _placed.records.has(key):
			_placed.records[key].append(record)
		else:
			_placed.records[key] = [record]


## Adds an influence emitter: `strength` at `at`, falling smoothly to 0 at `radius`. Main thread,
## between stages. It goes into every bucket its circle touches, so a lookup reads one bucket.
func add_emitter(tag: StringName, at: Vector2, radius: float, strength: float) -> void:
	if radius <= 0.0:
		return
	if not _placed.emitters.has(tag):
		_placed.emitters[tag] = {}
	var buckets: Dictionary = _placed.emitters[tag]
	var low := Vector2i(((at - Vector2.ONE * radius) / PLACED_CELL).floor())
	var high := Vector2i(((at + Vector2.ONE * radius) / PLACED_CELL).floor())
	for bz in range(low.y, high.y + 1):
		for bx in range(low.x, high.x + 1):
			var key := Vector2i(bx, bz)
			if not buckets.has(key):
				buckets[key] = PackedFloat64Array()
			buckets[key].append_array([at.x, at.y, radius, strength])


## How strongly `tag` is felt at `xz`: the largest strength * (1 - smoothstep(0, radius, distance))
## of its emitters, 0 where none reaches. A tag nobody emits is 0 everywhere.
func influence(tag: StringName, xz: Vector2) -> float:
	var buckets: Dictionary = _placed.emitters.get(tag, {})
	var list: PackedFloat64Array = buckets.get(Vector2i((xz / PLACED_CELL).floor()), PackedFloat64Array())
	var best := 0.0
	var i := 0
	while i < list.size():
		var dx := xz.x - list[i]
		var dz := xz.y - list[i + 1]
		var r := list[i + 2]
		var d_sq := dx * dx + dz * dz
		if d_sq < r * r:
			best = maxf(best, list[i + 3] * (1.0 - smoothstep(0.0, r, sqrt(d_sq))))
		i += 4
	return best


## Whether any emitter of `tag` might reach into `rect` (a quick test that lets a rule skip a cell
## where the influence is 0 everywhere).
func emitters_near(tag: StringName, rect: Rect2) -> bool:
	var buckets: Dictionary = _placed.emitters.get(tag, {})
	if buckets.is_empty():
		return false
	var low := Vector2i((rect.position / PLACED_CELL).floor())
	var high := Vector2i((rect.end / PLACED_CELL).floor())
	for bz in range(low.y, high.y + 1):
		for bx in range(low.x, high.x + 1):
			if buckets.has(Vector2i(bx, bz)):
				return true
	return false


## Records placed so far whose position is inside `bounds` and that carry any of `tags` (an asset
## tag or a rule ID), sorted by ID.
func query(bounds: Rect2, tags: PackedStringArray) -> Array[ScatterRecord]:
	var found: Array[ScatterRecord] = []
	var low := Vector2i((bounds.position / PLACED_CELL).floor())
	var high := Vector2i((bounds.end / PLACED_CELL).floor())
	for bz in range(low.y, high.y + 1):
		for bx in range(low.x, high.x + 1):
			for record: ScatterRecord in _placed.records.get(Vector2i(bx, bz), []):
				if not bounds.has_point(record.position):
					continue
				for tag in tags:
					if tag in record.tags:
						found.append(record)
						break
	found.sort_custom(func(a: ScatterRecord, b: ScatterRecord) -> bool: return a.id < b.id)
	return found
