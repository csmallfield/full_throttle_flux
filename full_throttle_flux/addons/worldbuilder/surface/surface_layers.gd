class_name SurfaceLayers
extends RefCounted
## The one weight function (TDD 3 principle 5, TDD 9): how much of each ground layer lies at a
## point, read from GroundFields only. The baked splat, rules filtering on a layer and (G11)
## `material_at` all call `weights`, so placement and surface can't disagree. Plain data: built from
## a valid recipe's `layers` (LayerChecks has the format and the weight rules), and `weights` only
## reads, so bake threads may call it at once (GroundFields gives each thread copy its own).
##
## A layer's raw weight starts at `base`; each term reads its source at the point, smoothsteps and
## inverts it if asked, then multiplies or adds. Normal layers are clamped at 0 and normalised to sum
## 1 (all 0: the first normal layer gets 1); overlay layers are clamped to 0..1 and laid over the
## result in list order (everything else * (1 - w), the overlay w). Each source is read once a point.
##
## The splat (TDD 9 "Splat in the map", decided in DECISIONS G8): one RGBA8 plane per four layers,
## the weights of layers 4p..4p+3 as bytes round(w * 255), one plane for up to 4 layers, two for up to
## 8. Weights stay filterable, so the shader needs no hand-made neighbour fetches.

const MAX_LAYERS := LayerChecks.MAX_LAYERS

## GroundFields.sample's answers for the water fields (WaterChecks.FIELDS), read without a lookup by name.
const WATER_READS := {"water_distance": "f.water.distance(p)", "water_speed": "f.water.speed(p)", "above_water": "f.water.above(p, f._height_for_slope(x, z))",
		"near_sea": "f.water.sea_share(p)", "shore_gentle": "f.water.gentle_at(p)"}

enum { S_FIELD, S_SLOPE, S_ROAD, S_EDGE, S_HEIGHT, S_LEVEL, S_INFLUENCE, S_SPLINE }
## A term while running: [source index, stepped, from, to, invert, add, amount]
enum { T_SOURCE, T_STEPPED, T_FROM, T_TO, T_INVERT, T_ADD, T_AMOUNT }

var ids := PackedStringArray()        ## Layer ids, in splat order.
var colors := PackedColorArray()      ## Flat colours (sRGB), in splat order.
var far_colors := PackedColorArray()  ## Average colours for far ground (sRGB).
## (G11) Each layer's gameplay properties (LayerChecks.GAMEPLAY with the layer's own values over
## the defaults), in splat order. Read by GroundFields.surface_at.
var gameplay: Array[Dictionary] = []
var count: int = 0
var planes: int = 0                   ## RGBA8 splat planes: ceil(count / 4).

var _sources: Array[Array] = []       ## [kind, StringName name, upto]
var _base := PackedFloat32Array()
var _overlay: Array[bool] = []
var _terms: Array[Array] = []         ## Per layer: Array of terms.
var _first_normal: int = 0
var _half: float = 0.0
var _watered: bool = false
var _program: Object   ## weights() written out as one straight GDScript function; see _compile.


## `noises` and `images` (StringName -> FastNoiseLite / FieldImage) are the fields' own objects for
## this thread, so the compiled weights read them without a lookup; other fields go through sample().
func _init(recipe: GroundRecipe, noises: Dictionary = {}, images: Dictionary = {}) -> void:
	var index_of := {}
	for layer: Dictionary in recipe.layers:
		ids.append(layer.id)
		var c: Array = layer.color
		colors.append(Color(c[0], c[1], c[2]))
		var f: Array = layer.get("far_color", c)
		far_colors.append(Color(f[0], f[1], f[2]))
		var props: Dictionary = LayerChecks.GAMEPLAY.duplicate()
		props.merge(layer.get("gameplay", {}), true)
		props.grip = float(props.grip)
		props.noise = float(props.noise)
		gameplay.append(props)
		var weight: Dictionary = layer.weight
		_base.append(float(weight.base))
		_overlay.append(weight.get("overlay", false))
		var terms: Array[Array] = []
		for term: Dictionary in weight.get("terms", []):
			var key := _source_key(term.of)
			if not index_of.has(key):
				index_of[key] = _sources.size()
				_sources.append(_source(term.of))
			var step: Variant = term.get("smoothstep", term.get("smoothstep_m", term.get("smoothstep_degrees")))
			var source: Array = _sources[index_of[key]]
			# A spline distance only matters up to the largest smoothstep end that reads it.
			source[2] = maxf(source[2], maxf(float(step[0]), float(step[1]))) if step != null else INF
			terms.append([index_of[key], step != null, float(step[0]) if step != null else 0.0,
					float(step[1]) if step != null else 0.0, term.get("invert", false), term.op == "add",
					float(term.get("amount", 1.0))])
		_terms.append(terms)
	count = ids.size()
	planes = ceili(count / 4.0)
	_first_normal = _overlay.find(false)
	_half = recipe.size * 0.5
	_watered = not recipe.water.is_empty()
	_program = _compile(noises, images)


func index_of(id: String) -> int:
	return Array(ids).find(id)


## The weight of each layer at `xz` (splat order), each 0..1, summing to 1. Runs the compiled
## program (about twice as fast as reading the terms one by one, which `weights_interpreted` does).
func weights(fields: GroundFields, xz: Vector2) -> PackedFloat32Array:
	return _program.weights(fields, xz.x, xz.y)


## The same weights, read term by term (for the test that the compiled program agrees).
func weights_interpreted(fields: GroundFields, xz: Vector2) -> PackedFloat32Array:
	var values := PackedFloat32Array()
	values.resize(_sources.size())
	for i in _sources.size():
		values[i] = _read(_sources[i], fields, xz)
	var w := PackedFloat32Array()
	w.resize(count)
	var total := 0.0
	for k in count:
		var v := _base[k]
		for term: Array in _terms[k]:
			var s := values[term[T_SOURCE]]
			if term[T_STEPPED]:
				s = smoothstep(term[T_FROM], term[T_TO], s)
			if term[T_INVERT]:
				s = 1.0 - s
			if term[T_ADD]:
				v += term[T_AMOUNT] * s
			else:
				v *= s
		if _overlay[k]:
			w[k] = clampf(v, 0.0, 1.0)
		else:
			w[k] = maxf(v, 0.0) if is_finite(v) else 0.0
			total += w[k]
	for k in count:
		if not _overlay[k]:
			w[k] = w[k] / total if total > 0.0 else (1.0 if k == _first_normal else 0.0)
	for k in count:
		if _overlay[k]:
			var over := w[k]
			for o in count:
				if o != k:
					w[o] *= 1.0 - over
	return w


## The index of the strongest layer in `w` (ties: the first). What GroundFields.material_at gives.
static func strongest(w: PackedFloat32Array) -> int:
	var best := 0
	for k in w.size():
		if w[k] > w[best]:
			best = k
	return best


## (G11) What the ground at weights `w` means to play: the strongest layer's `id`, `index` and
## `weight`, and its gameplay properties (LayerChecks.GAMEPLAY). With `blended`, the numbers (grip,
## noise) are the weight-blended average over every layer instead; tags and flags (footstep, tracks,
## drivable) always come from the strongest layer.
func surface(w: PackedFloat32Array, blended: bool = false) -> Dictionary:
	var k := strongest(w)
	var out := gameplay[k].duplicate()
	out.id = ids[k]
	out.index = k
	out.weight = w[k]
	if blended:
		var total := 0.0
		var grip := 0.0
		var noise := 0.0
		for i in count:
			total += w[i]
			grip += w[i] * gameplay[i].grip
			noise += w[i] * gameplay[i].noise
		if total > 0.0:
			out.grip = grip / total
			out.noise = noise / total
	return out


## One row of the splat: `n` samples `step` metres apart from x = `x0`, at `z`. One PackedByteArray
## per plane, four bytes a sample (layers 4p..4p+3, round(w * 255), missing layers 0).
func splat_row(fields: GroundFields, z: float, x0: float, n: int, step: float) -> Array[PackedByteArray]:
	var rows: Array[PackedByteArray] = []
	for p in planes:
		var row := PackedByteArray()
		row.resize(n * 4)
		rows.append(row)
	for i in n:
		var w := weights(fields, Vector2(x0 + i * step, z))
		for k in count:
			rows[k >> 2][i * 4 + (k & 3)] = roundi(w[k] * 255.0)
	return rows


## Writes weights() out as one GDScript function: each source read once into a local, then each
## layer's terms as straight arithmetic, then the normalising and the overlays, in the same order as
## weights_interpreted (which keeps its sources as float32, so the two agree to about 1e-6). Numbers come from a PackedFloat64Array, so none are rounded by printing.
func _compile(noises: Dictionary, images: Dictionary) -> Object:
	var k := PackedFloat64Array()
	var head := PackedStringArray(["extends RefCounted", "var k: PackedFloat64Array"])
	var objects := {}
	var body := PackedStringArray(["func weights(f: GroundFields, x: float, z: float) -> PackedFloat32Array:",
			"	var p := Vector2(x, z)"])
	var constant := func(value: float) -> String:
		k.append(value)
		return "k[%d]" % (k.size() - 1)
	for i in _sources.size():
		var source: Array = _sources[i]
		var read := ""
		match source[0]:
			S_SLOPE:
				read = "f.slope_degrees(p)"
			S_ROAD:
				read = "f.road_distance_at(x, z)"
			S_EDGE:
				read = "%s - maxf(absf(x), absf(z))" % constant.call(_half)
			S_HEIGHT:
				# the same to the last bit where there's water, and ten times faster once the heights are baked
				read = "f._height_for_slope(x, z)" if _watered else "f.height(p)"
			S_LEVEL:
				read = "(1.0 if f.is_level(x, z) else 0.0)"
			S_INFLUENCE:
				read = "f.influence(&%s, p)" % JSON.stringify(str(source[1]))
			S_SPLINE:
				read = "f.spline_distance(&%s, p, %s)" % [JSON.stringify(str(source[1])), constant.call(source[2])]
			_:
				if noises.has(source[1]):
					objects["o%d" % i] = noises[source[1]]
					head.append("var o%d: FastNoiseLite" % i)
					read = "o%d.get_noise_2d(x, z)" % i
				elif images.has(source[1]):
					objects["o%d" % i] = images[source[1]]
					head.append("var o%d: FieldImage" % i)
					read = "o%d.sample(p)" % i
				elif WATER_READS.has(str(source[1])):
					read = WATER_READS[str(source[1])]
				else:
					read = "f.sample(&%s, p)" % JSON.stringify(str(source[1]))
		body.append("	var s%d: float = %s" % [i, read])
	body.append_array(["	var w := PackedFloat32Array()", "	w.resize(%d)" % count, "	var v := 0.0", "	var total := 0.0"])
	for layer in count:
		body.append("	v = %s" % constant.call(PackedFloat32Array([_base[layer]])[0]))
		for term: Array in _terms[layer]:
			var value := "s%d" % term[T_SOURCE]
			if term[T_STEPPED]:
				value = "smoothstep(%s, %s, %s)" % [constant.call(term[T_FROM]), constant.call(term[T_TO]), value]
			if term[T_INVERT]:
				value = "(1.0 - %s)" % value
			if term[T_ADD]:
				body.append("	v += %s * %s" % [constant.call(term[T_AMOUNT]), value])
			else:
				body.append("	v *= %s" % value)
		if _overlay[layer]:
			body.append("	w[%d] = clampf(v, 0.0, 1.0)" % layer)
		else:
			body.append("	w[%d] = maxf(v, 0.0) if is_finite(v) else 0.0" % layer)
			body.append("	total += w[%d]" % layer)
	for layer in count:
		if not _overlay[layer]:
			body.append("	w[%d] = w[%d] / total if total > 0.0 else %s" % [layer, layer, "1.0" if layer == _first_normal else "0.0"])
	for layer in count:
		if _overlay[layer]:
			body.append("	v = 1.0 - w[%d]" % layer)
			for other in count:
				if other != layer:
					body.append("	w[%d] *= v" % other)
	body.append("	return w")
	var script := GDScript.new()
	script.source_code = "
".join(head) + "


" + "
".join(body) + "
"
	var error := script.reload()
	assert(error == OK, "SurfaceLayers: the compiled weights didn't compile:
" + script.source_code)
	var program: Object = script.new()
	program.k = k
	for name: String in objects:
		program.set(name, objects[name])
	return program


func _read(source: Array, fields: GroundFields, xz: Vector2) -> float:
	match source[0]:
		S_SLOPE:
			return fields.slope_degrees(xz)
		S_ROAD:
			return fields.road_distance(xz)
		S_EDGE:
			return fields.size * 0.5 - maxf(absf(xz.x), absf(xz.y))
		S_HEIGHT:
			return fields.height(xz)
		S_LEVEL:
			return 1.0 if fields.level(xz) else 0.0
		S_INFLUENCE:
			return fields.influence(source[1], xz)
		S_SPLINE:
			return fields.spline_distance(source[1], xz, source[2])
	return fields.sample(source[1], xz)


static func _source_key(of: Variant) -> String:
	if of is Dictionary:
		return "%s:%s" % [of.keys()[0], of.values()[0]]
	return str(of)


static func _source(of: Variant) -> Array:
	if of is Dictionary:
		if of.has("influence"):
			return [S_INFLUENCE, StringName(of.influence), -INF]
		return [S_SPLINE, StringName(of.spline_distance), -INF]
	match str(of):
		"slope_degrees":
			return [S_SLOPE, &"", -INF]
		"road_distance":
			return [S_ROAD, &"", -INF]
		"edge_distance":
			return [S_EDGE, &"", -INF]
		"height":
			return [S_HEIGHT, &"", -INF]
		"level":
			return [S_LEVEL, &"", -INF]
	return [S_FIELD, StringName(of), -INF]
