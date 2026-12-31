class_name LayerChecks
## Checks a recipe's ground layer set (`layers.json`, G8, TDD 9 "One weight function") and fills
## `recipe.layers` and `recipe.layer_tags`. Every problem goes into the recipe's `errors` as
## "<file>: <key path>: <what's wrong>". SurfaceLayers turns the checked data into weights.
##
## layers.json:
##   layers        an ordered list of 1 to MAX_LAYERS layers. The order is the splat's channel order.
##   packed_from   (G18) optional: the name of a sibling recipe folder whose packed textures
##                 (recipes/<that>/layers/) this recipe draws with, matched by layer id, instead of
##                 its own (saves committing the same 15 MB twice). Look only: never in the bake
## A layer:
##   id            lowercase letters, digits, "_" and "."; unique. Rules filter on it by this name
##   color         [r, g, b] 0..1: the flat colour the terrain shader draws (G8)
##   far_color     optional [r, g, b]: the layer's average colour for far ground (default: color;
##                 G9 works it out from the layer's textures)
##   texture       optional (G9): the layer's textures, rendered by tools/layers/render_layers.py and
##                 packed by tools/layers/pack_layers.py into recipes/<name>/layers/ (LayerTextures):
##     graph       the .sbsar's name in the Substance library (tools only; never read in the game), or
##                 "<name>.py", a script in tools/layers/ that makes the maps itself
##     preset      optional preset label of that graph (tools only)
##     parameters  optional {input: value} over the preset (tools only)
##     seed        optional whole number, the graph's $randomseed (tools only)
##     size_px     optional power of two 64..4096, default 1024 (tools only)
##     tile_m      metres one texture repeat covers on the ground (default 4); no re-pack needed
##     triplanar   optional bool: projected from three sides where the ground is steep
##     damp        optional 0..1: how much the near-camera damp darkening shows on this layer
##     soaks       optional 0..1, default 0: how far water soaks into it. Wet, it gets darker the more it soaks, and shines the less
##                 (surface/wet.gdshaderinc): 0 stone, about 0.5 sand, 1 soil and what grows on it
##     tiling      (G14) optional, how repeats are broken (TILINGS; default "plain"): "plain" one
##                 sample; "hex" hex tiling (3 samples a map, each hex cell offset and turned, blended
##                 by height; off on presets without hex tiling, which fall back to "macro"); "macro"
##                 the macro mask shifts the texture slowly over the ground (no extra sample)
##   gameplay      optional (G11): what the layer means to play, read through
##                 GroundFields.surface_at / material_at. Generic keys, each optional (GAMEPLAY has the
##                 defaults); values are the recipe's:
##     grip        number 0..2: tyre grip (1 = a good road)
##     footstep    a sound tag (lowercase letters, digits, "_" and "."): which footstep sample to play
##     noise       number 0..1: how loud moving over it is (for sneaking and hearing)
##     tracks      bool: whether wheels and feet leave tracks
##     drivable    bool: whether a vehicle may drive on it at all (GroundFields.drivable)
##   weight        the weight recipe, a fixed vocabulary (no expressions):
##     base        a number >= 0 to start from
##     terms       optional list, applied in order. Each reads one source:
##       of        a recipe field (analytic noise, baked image field, mask edit) or a built-in
##                 (slope_degrees, road_distance, edge_distance, height, level), or
##                 {"influence": tag} (0..strength, needs the scatter stages) or
##                 {"spline_distance": tag} (metres to a spline edit with that tag)
##       smoothstep / smoothstep_m / smoothstep_degrees   optional [from, to]: v = smoothstep(from,
##                 to, v), the key naming the source's unit (metres: road_distance, edge_distance,
##                 height, spline_distance and image fields in m; degrees: slope_degrees and image
##                 fields in degrees; none: everything else). level (0/1) takes none
##       invert    optional bool: v = 1 - v
##       op        "multiply" (w *= v) or "add" (w += amount * v)
##       amount    optional number, with "add" only (default 1)
##     overlay     optional bool. A normal layer's weight (clamped at 0) is normalised with the other
##                 normal layers so they sum to 1 (all 0: the first normal layer takes 1). An overlay
##                 layer's weight is clamped to 0..1 and laid over the result in list order:
##                 everything else is scaled by (1 - w) and the overlay gets w. So a road can win
##                 near roads whatever the other layers say. At least one layer must be normal
## Beside "layers", optionally (G9):
##   macro         {field, tint, breakup}: a baked image field (fields/<field>.json) the terrain shader
##                 uses as a macro mask: tint 0..1 (large-scale light/dark), breakup 0..1 (how far it
##                 moves the edges between layers). The packer writes it to layers/macro.res
##   damp          {near_m}: within near_m metres of the camera, damp layers darken in damp_noise
##                 patches (Noise Lab's Damp Blob when optional/noiselab/ is present). Default 0: off,
##                 because the per-pixel Damp Blob costs about 2.6 ms GPU at 8 m (DECISIONS G9); further
##                 out (and when off) damp layers get their cheap average darkening
##   contract      {input: number}: shared contract values (scale, wear, dirt, hue_offset,
##                 saturation_offset, value_offset, style) the renderer gives every graph that has them
## A recipe without layers.json gets DEFAULT: one plain layer "ground".
##
## Stages (TDD 3 principle 4): the splat is made after every scatter stage, so every source exists
## then. A rule may filter on a layer's weight ("filters": {"layer": {id: [low, high]}}), but the
## weights are normalised across every layer, so the rule reads all of them: if any layer reads an
## influence, only a dependent rule may filter on layers, and it runs after every rule that emits
## an influence a layer reads (RuleChecks.dependencies). `recipe.layer_tags` lists those tags.

const MAX_LAYERS := 8
const KEYS: Array[String] = ["id", "color", "far_color", "texture", "gameplay", "weight"]
## (G11) Gameplay keys and their defaults (a layer without them, or a recipe without layers.json).
const GAMEPLAY := {"grip": 1.0, "footstep": "", "noise": 0.5, "tracks": false, "drivable": true}
const WEIGHT_KEYS: Array[String] = ["base", "terms", "overlay"]
const TERM_KEYS: Array[String] = ["of", "smoothstep", "smoothstep_m", "smoothstep_degrees", "invert", "op", "amount"]
const TEXTURE_KEYS: Array[String] = ["graph", "preset", "parameters", "seed", "size_px", "tile_m", "triplanar", "damp", "soaks", "tiling"]
## (G14) Values of a texture block's `tiling`, in the order the terrain shader numbers them (0, 1, 2).
const TILINGS: Array[String] = ["plain", "hex", "macro"]
const MACRO_KEYS: Array[String] = ["field", "tint", "breakup"]
const OPS: Array[String] = ["multiply", "add"]
## Built-in sources and their unit: "m", "degrees", "flag" or "" (none).
const BUILT_IN := {"slope_degrees": "degrees", "road_distance": "m", "edge_distance": "m", "height": "m", "level": "flag"}
const DEFAULT := {"layers": [{"id": "ground", "color": [0.52, 0.46, 0.38], "weight": {"base": 1}}]}


## Checks `value` (parsed layers.json, or null when the recipe has none) from `path`. `fields` are
## the field names a term may read (analytic, masks, image fields); `units` the image fields' units.
static func check(recipe: GroundRecipe, value: Variant, path: String, fields: Dictionary, units: Dictionary) -> void:
	if value == null:
		value = DEFAULT
	recipe._source = path
	if not value is Dictionary:
		recipe._fail("", "must be an object with a list of layers")
		return
	recipe._only_keys(value, "", ["layers", "macro", "contract", "damp", "packed_from"])
	if value.has("packed_from"):
		if not value.packed_from is String or RegEx.create_from_string(EditChecks.NAME_SHAPE).search(value.packed_from) == null:
			recipe._fail("packed_from", "must be the name of another recipe folder (lowercase letters, digits, '_' and '.')")
		else:
			recipe.layer_packed_from = value.packed_from
	if value.has("damp"):
		if not value.damp is Dictionary:
			recipe._fail("damp", "must be an object: {near_m}")
		else:
			recipe._only_keys(value.damp, "damp", ["near_m"])
			if value.damp.has("near_m"):
				recipe._number(value.damp, "near_m", "damp", 0.0)
	if value.has("macro"):
		_macro(recipe, value.macro, fields, units)
	if value.has("contract"):
		if not value.contract is Dictionary:
			recipe._fail("contract", "must be an object of graph input -> number")
		else:
			for key: String in value.contract:
				recipe._number(value.contract, key, "contract")
	var layers: Variant = value.get("layers")
	if not layers is Array or layers.is_empty():
		recipe._fail("layers", "required: a list of 1 to %d layers" % MAX_LAYERS)
		return
	if layers.size() > MAX_LAYERS:
		recipe._fail("layers", "%d layers; at most %d (the splat holds eight weights a sample)" % [layers.size(), MAX_LAYERS])
		return
	var before := recipe.errors.size()
	var seen := {}
	var tags := {}
	var normal := 0
	for i in layers.size():
		var layer: Variant = layers[i]
		var at := "layers[%d]" % i
		if not layer is Dictionary:
			recipe._fail(at, "a layer must be an object")
			continue
		var id: Variant = layer.get("id")
		if not id is String or RegEx.create_from_string(EditChecks.NAME_SHAPE).search(id) == null:
			recipe._fail(at + ".id", "required: lowercase letters, digits, '_' and '.'")
		elif seen.has(id):
			recipe._fail(at + ".id", "layer '%s' is also layers[%d]" % [id, seen[id]])
		else:
			seen[id] = i
			at = "layers.%s" % id
		recipe._only_keys(layer, at, KEYS)
		RuleChecks._color(recipe, layer.get("color"), at + ".color")
		if layer.has("far_color"):
			RuleChecks._color(recipe, layer.far_color, at + ".far_color")
		if layer.has("texture"):
			_texture(recipe, layer.texture, at + ".texture")
		if layer.has("gameplay"):
			_gameplay(recipe, layer.gameplay, at + ".gameplay")
		var weight: Variant = layer.get("weight")
		if not weight is Dictionary:
			recipe._fail(at + ".weight", "required: {base, terms}")
			continue
		recipe._only_keys(weight, at + ".weight", WEIGHT_KEYS)
		recipe._number(weight, "base", at + ".weight", 0.0)
		var overlay: Variant = weight.get("overlay", false)
		if not overlay is bool:
			recipe._fail(at + ".weight.overlay", "must be true or false")
		elif not overlay:
			normal += 1
		var terms: Variant = weight.get("terms", [])
		if not terms is Array:
			recipe._fail(at + ".weight.terms", "must be a list")
			continue
		for k in terms.size():
			_term(recipe, terms[k], "%s.weight.terms[%d]" % [at, k], fields, units, tags)
	if normal == 0 and recipe.errors.size() == before:
		recipe._fail("layers", "every layer is an overlay; at least one must be a normal layer")
	if recipe.errors.size() != before:
		return
	for layer: Dictionary in layers:
		recipe.layers.append(layer)
	recipe.layer_macro = value.get("macro", {})
	var damp: Variant = value.get("damp", {})
	recipe.layer_damp_m = float(damp.get("near_m", 0.0)) if damp is Dictionary else 0.0
	var list := tags.keys()
	list.sort()
	recipe.layer_tags = PackedStringArray(list)


static func _term(r: GroundRecipe, term: Variant, at: String, fields: Dictionary, units: Dictionary, tags: Dictionary) -> void:
	if not term is Dictionary:
		r._fail(at, "a term must be an object")
		return
	r._only_keys(term, at, TERM_KEYS)
	var unit := ""
	var source: Variant = term.get("of")
	if source is String:
		if BUILT_IN.has(source):
			unit = BUILT_IN[source]
		elif fields.has(source):
			unit = {"m": "m", "degrees": "degrees"}.get(units.get(source, ""), "")
		else:
			r._fail(at + ".of", "no field called %s (fields: %s; built in: %s; or {\"influence\": tag}, {\"spline_distance\": tag})" % [
					JSON.stringify(source), ", ".join(fields.keys()), ", ".join(BUILT_IN.keys())])
			return
	elif source is Dictionary and source.size() == 1 and source.has("influence") and source.influence is String:
		tags[source.influence] = true
	elif source is Dictionary and source.size() == 1 and source.has("spline_distance") and source.spline_distance is String:
		unit = "m"
		if not source.spline_distance in r.spline_tags:
			r._fail(at + ".of.spline_distance", "no spline edit has the tag %s (tags: %s)" % [
					JSON.stringify(source.spline_distance), ", ".join(r.spline_tags)])
	else:
		r._fail(at + ".of", "required: a field or built-in name, {\"influence\": tag} or {\"spline_distance\": tag}")
		return
	var wanted: String = {"m": "smoothstep_m", "degrees": "smoothstep_degrees", "": "smoothstep"}.get(unit, "")
	for key in ["smoothstep", "smoothstep_m", "smoothstep_degrees"]:
		if not term.has(key):
			continue
		if unit == "flag":
			r._fail(at + "." + key, "this source is 0 or 1: no smoothstep")
		elif key != wanted:
			r._fail(at + "." + key, "%s: write %s" % ["this source is in metres" if unit == "m" else
					("this source is in degrees" if unit == "degrees" else "this source has no unit"), wanted])
		else:
			r._pair(term, key, at, true)
	if term.has("invert") and not term.invert is bool:
		r._fail(at + ".invert", "must be true or false")
	var op: Variant = term.get("op")
	if not op in OPS:
		r._fail(at + ".op", "required: one of %s" % ", ".join(OPS))
	if term.has("amount"):
		if op != "add":
			r._fail(at + ".amount", "only an \"add\" term has an amount")
		else:
			r._number(term, "amount", at)


## (G11) The gameplay block: only GAMEPLAY's keys, each the right kind.
static func _gameplay(r: GroundRecipe, gameplay: Variant, at: String) -> void:
	if not gameplay is Dictionary:
		r._fail(at, "must be an object: {%s}" % ", ".join(GAMEPLAY.keys()))
		return
	r._only_keys(gameplay, at, GAMEPLAY.keys())
	for key: String in ["grip", "noise"]:
		if not gameplay.has(key):
			continue
		var v: Variant = gameplay[key]
		var high := 2.0 if key == "grip" else 1.0
		if not GroundRecipe._is_finite_number(v) or float(v) < 0.0 or float(v) > high:
			r._fail("%s.%s" % [at, key], "must be a number from 0 to %s, not %s" % [high, JSON.stringify(v)])
	if gameplay.has("footstep"):
		var tag: Variant = gameplay.footstep
		if not tag is String or RegEx.create_from_string(EditChecks.NAME_SHAPE).search(tag) == null:
			r._fail(at + ".footstep", "must be a sound tag: lowercase letters, digits, '_' and '.', not %s" % JSON.stringify(tag))
	for key: String in ["tracks", "drivable"]:
		if gameplay.has(key) and not gameplay[key] is bool:
			r._fail("%s.%s" % [at, key], "must be true or false, not %s" % JSON.stringify(gameplay[key]))


static func _texture(r: GroundRecipe, texture: Variant, at: String) -> void:
	if not texture is Dictionary:
		r._fail(at, "must be an object: {graph, preset, parameters, seed, size_px, tile_m, triplanar, damp, soaks, tiling}")
		return
	r._only_keys(texture, at, TEXTURE_KEYS)
	if not texture.get("graph") is String or texture.graph == "":
		r._fail(at + ".graph", "required: the graph's name in the Substance library")
	if texture.has("preset") and not texture.preset is String:
		r._fail(at + ".preset", "must be a preset label")
	if texture.has("parameters") and not texture.parameters is Dictionary:
		r._fail(at + ".parameters", "must be an object of graph input -> value")
	if texture.has("seed"):
		r._whole(texture, "seed", at)
	if texture.has("size_px"):
		var side: Variant = texture.size_px
		if not GroundRecipe._is_finite_number(side) or int(side) != side or int(side) < 64 or int(side) > 4096 				or (int(side) & (int(side) - 1)) != 0:
			r._fail(at + ".size_px", "must be a power of two from 64 to 4096")
	if texture.has("tile_m"):
		r._number(texture, "tile_m", at, 0.01)
	if texture.has("triplanar") and not texture.triplanar is bool:
		r._fail(at + ".triplanar", "must be true or false")
	for key: String in ["damp", "soaks"]:
		if texture.has(key):
			_unit(r, texture, key, at)
	if texture.has("tiling") and not TILINGS.has(texture.tiling):
		r._fail(at + ".tiling", "one of %s" % ", ".join(TILINGS))


static func _macro(r: GroundRecipe, macro: Variant, fields: Dictionary, units: Dictionary) -> void:
	if not macro is Dictionary:
		r._fail("macro", "must be an object: {field, tint, breakup}")
		return
	r._only_keys(macro, "macro", MACRO_KEYS)
	var field: Variant = macro.get("field")
	if not field is String or not fields.has(field) or not units.has(field) or not r.image_fields.has(field):
		r._fail("macro.field", "required: a baked image field (fields/<name>.json); have: %s" % ", ".join(r.image_fields.keys()))
	for key in ["tint", "breakup"]:
		if macro.has(key):
			_unit(r, macro, key, "macro")


static func _unit(r: GroundRecipe, object: Dictionary, key: String, at: String) -> void:
	var v: Variant = object[key]
	if not GroundRecipe._is_finite_number(v) or v < 0.0 or v > 1.0:
		r._fail(at + "." + key, "must be a number from 0 to 1")
