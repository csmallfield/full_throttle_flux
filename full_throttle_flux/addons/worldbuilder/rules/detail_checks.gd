class_name DetailChecks
## Checks a recipe's detail kinds (`detail.json`, G12, TDD 10 "the detail ring") and fills
## `recipe.detail`. Every problem goes into the recipe's `errors` as "<file>: <key path>: <what's
## wrong>". DetailCells turns the checked kinds into instances around the camera at play time. The
## file is optional: without it a recipe has no detail. It's left out of the recipe hash (nothing of
## it is baked), so changing it never remakes the map.
##
## detail.json:
##   kinds         a list of up to MAX_KINDS kinds, drawn in this order
##   near_m        optional metres (default DEFAULT_NEAR_M, 4 to MAX_REACH_M): (G17) the near band. Within
##                 it every kind shows at full density in 16 m cells; it thins from 0.6 x near_m to
##                 near_m down to each kind's far_density, and beyond it the ring holds 32 m far cells
##                 with only those instances. Kinds whose max_m is at most near_m + 16 are near only
## A kind:
##   id            lowercase letters, digits, "_" and "."; unique. Seeds its instances (Hash64)
##   generator     a neutral mesh generator, as in asset files (RuleChecks.GENERATORS; AssetBuilder):
##                 lumpy_blob for pebbles, blade_clump for tufts, blade_patch for dense blades (shaped by
##                 lod/blades.gdshader, looked by an optional blade_look block), box_parts for bits.
##                 Or {"kind": "mesh", "path": "res://..."}: a small mesh with its LODs, drawn by
##                 lod/detail_mesh.gdshader with its first material's albedo_tex, normal_tex and orm_tex
##   color         [r, g, b] 0..1, the kind's colour (each instance's tint varies it)
##   tint          optional 0..1 (default 0.15): how much each instance's brightness varies
##   layers        {layer id: instances per m2 where that layer's weight is 1}. The density at a
##                 point is the sum of these times the splat's weights there, so detail follows the
##                 drawn ground and is 0 where every listed layer is 0. At least one above 0; at most
##                 MAX_DENSITY in all
##   between       optional [layer id, layer id]: density times 4 x the one's weight x the other's: all of it
##                 where the two lie half and half, 0 where either is missing. Things of a border or of
##                 half-light, such as seedlings where litter (shade) and grass (light) mix
##   not_on        optional list of layer ids: density fades to 0 where these together weigh from 0.35 to 0.75. Keeps the last
##                 few blades off ground that only has a trace of the kind's own layers
##   road_distance_m  optional [from, to] metres: density times 1 - smoothstep(from, to, distance to
##                 the nearest road's middle). Things that lie by roads
##   above_water_m  optional [from] or [from, to] metres over the level of the nearest water, below 0 under it: where it may stand. [from, to]
##                 also keeps it to within 16 m of water. Default [0.02]: anywhere but in water. Only reads anything on a map with water
##   scale         [min, max] above 0: each instance's size, uniform between them
##   sway          0..1: how far it bends in the wind (0: never, like pebbles)
##   max_m         metres from the camera it shows to, at most MAX_REACH_M. It thins out over the
##                 outer FADE_FROM of that with a fixed threshold per instance (TDD 14 "density
##                 falloff"), so what remains doesn't change as you move
##   far_density   optional 0..1 (default 1): (G17) the share of instances kept beyond near_m (the
##                 same fixed thresholds, so the ones that remain never change)
##   far_scale     optional 1..3 (default 1): (G17) how much bigger instances are drawn beyond near_m
##                 (growing smoothly across the thinning), to keep the coverage of a thinner band
##   ground_tint   optional 0..1 (default 0): (G17) how far the terrain takes this kind's colour where
##                 the kind thins out and beyond, on each layer in proportion to the kind's density
##                 there (its layer density over its largest), so the thinning has no edge
##   sink_m        optional metres it sits in the ground at scale 1 (default 0)
##   align         optional bool (default false): tilt it to the ground's slope (pebbles), else upright

const FILE := "detail.json"
const MAX_KINDS := 12
const MAX_DENSITY := 12.0   ## Instances per m2, all layers together (3,072 slots in a 16 m cell).
const MAX_REACH_M := 128.0
const DEFAULT_NEAR_M := 32.0
const KEYS: Array[String] = ["id", "generator", "color", "tint", "layers", "between", "road_distance_m", "scale", "sway",
		"max_m", "sink_m", "align", "far_density", "far_scale", "ground_tint", "ground_under", "blade_look",
		"above_water_m", "not_on"]
const DRY: Array[float] = [0.02]   ## A kind's above_water_m when it has none: it stands in no water.
## A blade_patch kind's optional look ("blade_look") (DetailCells.BLADE_LOOK has the defaults): key -> [kind, low, high].
const BLADE_LOOK := {"clump_m": ["number", 0.1, 20.0], "clump_height": ["pair", 0.05, 4.0], "clump_lean": ["number", 0.0, 1.0],
		"variation": ["number", 0.0, 1.0], "dry_color": ["color"], "dry_share": ["number", 0.0, 1.0],
		"tip_bright": ["number", 0.2, 3.0], "root_dark": ["number", 0.0, 2.0], "root_ground": ["number", 0.0, 1.0],
		"normal_up": ["number", 0.0, 1.0], "translucency": ["number", 0.0, 2.0], "roughness": ["number", 0.0, 1.0],
		"specular": ["number", 0.0, 1.0], "edge_height": ["number", 0.05, 1.0], "edge_share": ["number", 0.01, 1.0]}


## Checks `value` (parsed detail.json, or null when the recipe has none) from `path`. Needs the
## recipe's layers checked first (layer ids).
static func check(recipe: GroundRecipe, value: Variant, path: String) -> void:
	if value == null:
		return
	recipe._source = path
	if not value is Dictionary:
		recipe._fail("", "must be an object with a list of kinds")
		return
	recipe._only_keys(value, "", ["kinds", "near_m"])
	if value.has("near_m"):
		var near: Variant = value.near_m
		if not GroundRecipe._is_finite_number(near) or float(near) < 4.0 or float(near) > MAX_REACH_M:
			recipe._fail("near_m", "metres of the near band, 4 to %.0f, not %s" % [MAX_REACH_M, JSON.stringify(near)])
		else:
			recipe.detail_near_m = float(near)
	var kinds: Variant = value.get("kinds")
	if not kinds is Array:
		recipe._fail("kinds", "required: a list of up to %d kinds" % MAX_KINDS)
		return
	if kinds.size() > MAX_KINDS:
		recipe._fail("kinds", "%d kinds; at most %d" % [kinds.size(), MAX_KINDS])
		return
	var layer_ids := {}
	for layer: Dictionary in recipe.layers:
		layer_ids[layer.id] = true
	var before := recipe.errors.size()
	var seen := {}
	for i in kinds.size():
		var kind: Variant = kinds[i]
		var at := "kinds[%d]" % i
		if not kind is Dictionary:
			recipe._fail(at, "a kind must be an object")
			continue
		var id: Variant = kind.get("id")
		if not id is String or RegEx.create_from_string(EditChecks.NAME_SHAPE).search(id) == null:
			recipe._fail(at + ".id", "required: lowercase letters, digits, '_' and '.'")
		elif seen.has(id):
			recipe._fail(at + ".id", "kind '%s' is also kinds[%d]" % [id, seen[id]])
		else:
			seen[id] = i
			at = "kinds.%s" % id
		_kind(recipe, kind, at, path, layer_ids)
	if recipe.errors.size() != before:
		return
	for kind: Dictionary in kinds:
		recipe.detail.append(kind)


static func _kind(r: GroundRecipe, kind: Dictionary, at: String, path: String, layer_ids: Dictionary) -> void:
	r._only_keys(kind, at, KEYS)
	# RuleChecks._generator names its keys "generator...."; put this kind's path in front of them.
	var first := r.errors.size()
	if not kind.has("generator"):
		r._fail(at + ".generator", "required: {kind, ...} (%s)" % ", ".join(RuleChecks.GENERATORS.keys()))
	elif kind.generator is Dictionary and kind.generator.get("kind") == "mesh":
		r._only_keys(kind.generator, at + ".generator", ["kind", "path"])
		var mesh: Variant = kind.generator.get("path")
		if not mesh is String or not ResourceLoader.exists(mesh) or not load(mesh) is Mesh:
			r._fail(at + ".generator.path", "no mesh resource at %s" % JSON.stringify(mesh))
	else:
		RuleChecks._generator(r, kind.generator)
		for e in range(first, r.errors.size()):
			r.errors[e] = r.errors[e].replace("%s: generator" % path, "%s: %s.generator" % [path, at])
	RuleChecks._color(r, kind.get("color"), at + ".color")
	if kind.has("blade_look"):
		_blade_look(r, kind, at)
	if kind.has("tint"):
		_unit(r, kind, "tint", at)
	if kind.has("not_on") and (not kind.not_on is Array or kind.not_on.is_empty() or not kind.not_on.all(func(l: Variant) -> bool: return layer_ids.has(l))):
		r._fail(at + ".not_on", "must be a list of layer ids (layers: %s)" % ", ".join(layer_ids.keys()))
	var layers: Variant = kind.get("layers")
	if not layers is Dictionary or layers.is_empty():
		r._fail(at + ".layers", "required: {layer id: instances per m2} (layers: %s)" % ", ".join(layer_ids.keys()))
	else:
		var total := 0.0
		for layer: Variant in layers:
			var value: Variant = layers[layer]
			if not layer_ids.has(layer):
				r._fail("%s.layers.%s" % [at, layer], "no such layer (layers: %s)" % ", ".join(layer_ids.keys()))
			elif not GroundRecipe._is_finite_number(value) or float(value) < 0.0:
				r._fail("%s.layers.%s" % [at, layer], "must be a number of instances per m2, 0 or more, not %s" % JSON.stringify(value))
			else:
				total += float(value)
		if total <= 0.0:
			r._fail(at + ".layers", "every density is 0: the kind would never show")
		elif total > MAX_DENSITY:
			r._fail(at + ".layers", "%.1f instances per m2 in all; at most %.0f" % [total, MAX_DENSITY])
	if kind.has("between"):
		var two: Variant = kind.between
		if not two is Array or two.size() != 2 or not two.all(func(l: Variant) -> bool: return layer_ids.has(l)) or two[0] == two[1]:
			r._fail(at + ".between", "must be two different layer ids (layers: %s)" % ", ".join(layer_ids.keys()))
	if kind.has("road_distance_m"):
		RuleChecks._range(r, kind.road_distance_m, at + ".road_distance_m")
		if kind.road_distance_m is Array and kind.road_distance_m.size() == 2 \
				and float(kind.road_distance_m[0]) >= float(kind.road_distance_m[1]):
			r._fail(at + ".road_distance_m", "from must be below to")
	if kind.has("above_water_m"):
		var above: Variant = kind.above_water_m
		if not above is Array or above.is_empty() or above.size() > 2 or not above.all(func(v: Variant) -> bool: return GroundRecipe._is_finite_number(v)) \
				or (above.size() == 2 and float(above[0]) >= float(above[1])):
			r._fail(at + ".above_water_m", "must be [from] or [from, to] in metres, from below to")
	var scale: Variant = kind.get("scale")
	if not scale is Array or scale.size() != 2 or not scale.all(func(c: Variant) -> bool:
			return GroundRecipe._is_finite_number(c) and float(c) > 0.0):
		r._fail(at + ".scale", "required: [min, max], two numbers above 0")
	elif float(scale[0]) > float(scale[1]):
		r._fail(at + ".scale", "min must not be above max")
	if not kind.has("sway"):
		r._fail(at + ".sway", "required: 0..1 (0 for things that don't move)")
	else:
		_unit(r, kind, "sway", at)
	var reach: Variant = kind.get("max_m")
	if not GroundRecipe._is_finite_number(reach) or float(reach) < 1.0 or float(reach) > MAX_REACH_M:
		r._fail(at + ".max_m", "required: metres from the camera it shows to, 1 to %.0f" % MAX_REACH_M)
	if kind.has("sink_m"):
		r._number(kind, "sink_m", at, 0.0)
	if kind.has("far_density"):
		_unit(r, kind, "far_density", at)
	if kind.has("ground_tint"):
		_unit(r, kind, "ground_tint", at)
	if kind.has("ground_under"):
		_unit(r, kind, "ground_under", at)
	if kind.has("far_scale"):
		var grow: Variant = kind.far_scale
		if not GroundRecipe._is_finite_number(grow) or float(grow) < 1.0 or float(grow) > 3.0:
			r._fail(at + ".far_scale", "must be a number from 1 to 3, not %s" % JSON.stringify(grow))
	if kind.has("align") and not kind.align is bool:
		r._fail(at + ".align", "must be true or false")


static func _unit(r: GroundRecipe, object: Dictionary, key: String, at: String) -> void:
	var v: Variant = object[key]
	if not GroundRecipe._is_finite_number(v) or float(v) < 0.0 or float(v) > 1.0:
		r._fail(at + "." + key, "must be a number from 0 to 1, not %s" % JSON.stringify(v))


static func _blade_look(r: GroundRecipe, kind: Dictionary, at: String) -> void:
	var g: Variant = kind.blade_look
	var path := at + ".blade_look"
	if not kind.get("generator") is Dictionary or kind.generator.get("kind") != "blade_patch":
		r._fail(path, "only for a kind whose generator is blade_patch")
		return
	if not g is Dictionary:
		r._fail(path, "must be an object (%s)" % ", ".join(BLADE_LOOK.keys()))
		return
	r._only_keys(g, path, BLADE_LOOK.keys())
	for key: String in g:
		if not BLADE_LOOK.has(key):
			continue
		var spec: Array = BLADE_LOOK[key]
		var value: Variant = g[key]
		match spec[0]:
			"color":
				RuleChecks._color(r, value, "%s.%s" % [path, key])
			"pair":
				if not value is Array or value.size() != 2 or not value.all(func(c: Variant) -> bool:
						return GroundRecipe._is_finite_number(c) and float(c) >= spec[1] and float(c) <= spec[2]):
					r._fail("%s.%s" % [path, key], "[low, high], each %s to %s" % [spec[1], spec[2]])
			_:
				if not GroundRecipe._is_finite_number(value) or float(value) < spec[1] or float(value) > spec[2]:
					r._fail("%s.%s" % [path, key], "a number %s to %s, not %s" % [spec[1], spec[2], JSON.stringify(value)])
