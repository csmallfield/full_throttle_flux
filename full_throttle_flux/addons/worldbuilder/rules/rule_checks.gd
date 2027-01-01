class_name RuleChecks
## Checks a recipe's rule files (`rules/*.json`) and asset files (`assets/*.json`) before anything
## bakes (TDD 6 "Validation before baking"). Every problem goes into the recipe's `errors` as
## "<file>: <key path>: <what's wrong>", like the rest of GroundRecipe. RuleEngine and AssetBuilder
## only ever see data that passed these checks.
##
## A rule (one file, the TDD 6 shape):
##   id                  letters, digits, "_" and "."; unique; used in instance IDs g_<id>_<hex>
##   layer               "primary", or "dependent" (runs after every primary rule and the influence
##                       they emit; may read influence and have a parent)
##   cell_m              lattice cell size; candidates live on a global lattice of this size
##                       (not for a cluster rule)
##   assets              {asset file name: weight > 0}
##   density_per_100m2   expected candidates per 100 m2 before filters and thinning (not for a
##                       cluster rule)
##   filters             {name: [low, high]} for a recipe field or slope_degrees, road_distance_m,
##                       edge_distance_m, height_m; road_clearance_m, level_clearance_m,
##                       edge_clearance_m are single distances kept clear (from the footprint's edge);
##                       influence {tag: [low, high]} (dependent rules only; a thing with lies_m must pass
##                       along its whole length, the other filters read its middle);
##                       spline_distance_m {spline tag: [low, high]} (G6: metres from the nearest
##                       spline edit with that tag; exact within GroundEdits.EXACT_M, further reads as
##                       that); a mask's name like a field (G6); a baked image field's name
##                       (`fields/<name>.json`, G7, FieldChecks) like a field
##   parent              (dependent, cluster) {"tag": t} or {"rule": id}: every record carrying that
##                       asset tag, or placed by that rule, gets children. A tag nobody carries gives
##                       no children; an unknown rule fails
##   children            (with parent) {count: [min, max] whole, radius_m: [low, high] counted from the
##                       parent's footprint edge, downhill_bias 0..1 (optional)}
##   density_by          (G11, optional, not for a cluster rule) a density curve: a list of
##                       {of: field, smoothstep: [from, to], invert, floor}. At each candidate the
##                       density is density_per_100m2 times, for each entry, floor + (1 - floor) *
##                       smoothstep(from, to, field) (1 - that smoothstep with invert). `of` is a recipe
##                       field (analytic noise, baked image field, mask edit: a gameplay field like a
##                       danger mask); floor 0..1, default 0. density_per_100m2 is then the most there
##                       can be; a slot's threshold only moves with the factor, so a higher field only
##                       adds candidates (RuleEngine header)
##   scale_by            (optional) the scale follows fields: a list of {of: field, smoothstep: [from,
##                       to], low, high}; the random scale is multiplied by lerp(low, high, smoothstep(from,
##                       to, field)) for each. low, high above 0, either may be the larger
##   assets_by           (optional) the asset mix follows fields: {asset: curve}, each curve a list like
##                       density_by's; the asset's weight is multiplied by the curve's factor at the
##                       spot. Assets it doesn't name keep their weight; where all come to 0 nothing is
##                       placed. A cluster rule reads scale_by and assets_by at the parent's position
##   turn                (optional) {along: "contour" | "downhill", spread_degrees}: the thing's own z axis
##                       lies along the contour (either way round) or points downhill, give or take
##                       spread_degrees (default 0). Or {toward: field | "road_distance" | {influence: tag},
##                       invert, spread_degrees}: the asset's heavy side (heavy_degrees below) faces where
##                       that rises fastest, or falls fastest with invert: a crown reaching for the light.
##                       An influence is for dependent rules, which then run after the rules emitting it.
##                       Without turn, on flat ground or where the source is even: any way round
##   thinning            (optional) how spacing_m is kept. "strict" (default): a candidate goes if any
##                       with a higher priority is within spacing_m, even one that goes itself; however
##                       high the density, that leaves at most 1 per (pi * spacing_m^2). "packed": it
##                       goes only for one that stays, which leaves 1.5 to 2 times as many. Reaches further in a partial
##                       remake (RuleEngine.PACK_ROUNDS * spacing_m)
##   spacing_m           no two of this rule's records closer than this
##   scale               {min, max, curve}: min + (max - min) * u^curve
##   sink_m              how far it sits in the ground at scale 1 (scaled with it)
##   emits               [{tag, radius_m, strength}]: each record spreads influence `tag`, radius_m
##                       counted from its footprint edge (GroundFields.influence). Optional: scaled (true:
##                       radius_m times the record's scale), assets ([asset names]: only their records),
##                       along (true: round the whole length of an asset with lies_m, not just its middle)
##   filters.layer       (G8) {layer id: [low, high]}: the layer's weight (SurfaceLayers, 0..1) at
##                       the candidate. Weights are normalised over every layer, so such a rule reads
##                       every influence any layer reads (recipe.layer_tags): then it must be
##                       dependent, and it runs after the rules emitting them (LayerChecks header)
## Across rules: parent rules exist, dependencies (parent, influence read <- rules emitting it) have
## no loops, and every query radius (children's reach from the parent's middle, an influence
## emitter's reach) is at most STAGE_HALO_M.
## An asset (one file; the file name is its ID):
##   generator {kind, ...} or mesh "res://..."; color; shape {kind: convex | cylinder | box | mesh}
##   (mesh: {kind, mesh: "res://..."}, a few dozen triangles made to fit a thing no simple shape fits);
##   footprint_radius_m; tags; far_color; blocks_walking (false: no collision, not in nav, no shape);
##   promoted (G5, optional, default false: true means each instance can change in play and becomes a
##   node through WorldHost.make_promoted, kept out of `scattered`); thing (required with promoted:
##   the scene path of that node, which must exist; only for promoted assets)
##   visible_m (G13, optional, 10..3000, look-only assets): where its look ends with a dithered fade, metres from the
##   camera; shadow_m (G13, optional, 0..3000, at most visible_m): casts shadows within it, 0 never.
##   Without them AssetBuilder picks defaults by size (AssetBuilder.default_ranges)
##   lies_m (optional, up to 20): a long thing lying along its own z axis, this far each way from its
##   middle at scale 1: it's tilted to rest on the ground under both ends, and its footprint is a capsule
##   (footprint_radius_m round that line) for an emitter that is `along` and for GroundFields.cover_near
##   heavy_degrees (optional, -360..360): which way its heavy side (a tree's longer branches) points, degrees
##   round from its own +z toward +x. Read only by a rule's turn {toward}; without it the side is measured
##   from the mesh (AssetBuilder.heavy_side), so most assets don't need it
##   shadow_mesh (optional, "res://..."): a simpler mesh that casts in place of the look and its impostor,
##   as far as shadow_m says (or wherever the thing is seen)
##   lods (G14, optional bool, default true for a generator, false for a mesh file): the mesh gets
##   simplified LODs at bake (ImporterMesh.generate_lods); impostor (G14, optional, IMPOSTORS, default
##   "none"): "octahedral" an atlas of views from above the horizon, "card" eight views round the
##   horizon on an upright card, both made in the running game (ImpostorBaker, user folder cache,
##   never headless); impostor_m (G14, optional, 20..1000, below visible_m, default
##   AssetBuilder.IMPOSTOR_M): where the mesh hands over to the impostor (a dithered cross-fade); the
##   impostor then shows to visible_m, or for a solid kind until its piece unloads;
##   far_impostor (optional, solid kinds with an impostor): true and it also stands on the far ground, out
##   to the map's edge, so far hills keep their trees. For big things: every one on the map is drawn

const RULE_KEYS: Array[String] = ["id", "layer", "cell_m", "assets", "density_per_100m2", "filters", "spacing_m",
		"scale", "sink_m", "emits", "parent", "children", "density_by", "scale_by", "assets_by", "turn", "thinning"]
const THINNINGS: Array[String] = ["strict", "packed"]
const TURNS: Array[String] = ["contour", "downhill"]
## How far each way a turn {toward} looks for where its source rises, in metres.
const TOWARD_STEP_M: float = 4.0
const DENSITY_BY_KEYS: Array[String] = ["of", "smoothstep", "invert", "floor"]
const LAYERS: Array[String] = ["primary", "dependent"]
## The furthest any one dependent rule may look (children around a parent, an influence emitter's
## reach), in metres. A partial remake's halo is worked out from the real radii (RuleEngine.halo).
const STAGE_HALO_M: float = 32.0
const MAX_CHILDREN: int = 64
const RANGE_FILTERS: Array[String] = ["slope_degrees", "road_distance_m", "edge_distance_m", "height_m"]
const CLEARANCES: Array[String] = ["road_clearance_m", "level_clearance_m", "edge_clearance_m"]
## Candidate slots per lattice cell (density * cell area / 100). Above this, use a smaller cell_m.
const MAX_SLOTS: int = 64

const ASSET_KEYS: Array[String] = ["generator", "mesh", "color", "shape", "footprint_radius_m", "tags", "far_color",
		"blocks_walking", "promoted", "thing", "visible_m", "shadow_m", "shadow_mesh", "lies_m", "heavy_degrees", "lods", "impostor", "impostor_m",
		"far_impostor"]
## (G14) An asset's `impostor` values (ImpostorBaker).
const IMPOSTORS: Array[String] = ["none", "card", "octahedral"]
## Each generator's parameters (all required) and what kind of value each is.
const GENERATORS := {
	"lumpy_blob": {"radius_m": "number", "stretch": "vec3", "lump_wavelength_m": "number", "lump_base": "number",
			"lump_amount": "number", "segments": "count", "rings": "count"},
	"branching_trunk": {"trunk_radius_m": "taper", "height_m": "number", "segments": "count", "branches": "count",
			"branch_from_m": "pair", "branch_tilt_degrees": "pair", "branch_length_m": "pair", "branch_radius_m": "taper"},
	"trunk_and_crown": {"trunk_radius_m": "taper", "height_m": "number", "segments": "count",
			"crown_radius_m": "number", "crown_stretch": "vec3", "crown_at_m": "number", "crown_blobs": "count",
			"crown_color": "color", "lump_amount": "number"},
	"box_parts": {"parts": "parts"},
	"ring": {"radius_m": "number", "tube_m": "number", "segments": "count", "sides": "count"},
	"blade_clump": {"blades": "count", "height_m": "pair", "width_m": "number", "spread_m": "number", "lean": "number"},
	"blade_patch": {"blades": "count", "segments": "count", "height_m": "pair", "width_m": "number", "spread_m": "number",
			"lean": "number", "bend": "number"},
}
const SHAPES := {
	"mesh": ["mesh"],
	"convex": [],
	"cylinder": ["radius_m", "height_m", "at_m"],
	"box": ["size_m", "at_m"],
}


## Checks the files (file path -> parsed JSON) and fills `recipe.rules` (sorted by id) and
## `recipe.assets` (asset ID -> data). `fields` are the recipe's field names.
static func check(recipe: GroundRecipe, rule_files: Dictionary, asset_files: Dictionary, fields: Dictionary) -> void:
	var paths := asset_files.keys()
	paths.sort()
	for path: String in paths:
		recipe._source = path
		var id := path.get_file().get_basename()
		if _asset(recipe, asset_files[path]):
			recipe.assets[id] = asset_files[path]
	paths = rule_files.keys()
	paths.sort()
	var seen := {}
	for path: String in paths:
		recipe._source = path
		var rule: Variant = rule_files[path]
		if not _rule(recipe, rule, fields, asset_files):
			continue
		if seen.has(rule.id):
			recipe._fail("id", "rule '%s' is also in %s" % [rule.id, seen[rule.id]])
			continue
		seen[rule.id] = path
		recipe.rules.append(rule)
	recipe.rules.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.id < b.id)
	_across(recipe, seen)


## The checks that need every rule: parent rules exist, no dependency loops, radii within the halo.
static func _across(recipe: GroundRecipe, source_of: Dictionary) -> void:
	if not recipe.errors.is_empty():
		return   # a broken rule would only make the cross-rule messages misleading
	var by_id := {}
	for rule in recipe.rules:
		by_id[rule.id] = rule
	for rule in recipe.rules:
		recipe._source = source_of[rule.id]
		var parent: Dictionary = rule.get("parent", {})
		if parent.has("rule") and not by_id.has(parent.rule):
			var known: Array = by_id.keys()
			recipe._fail("parent.rule", "no rule called %s (rules: %s)" % [JSON.stringify(parent.rule), ", ".join(known)])
	if not recipe.errors.is_empty():
		return
	var needs := dependencies(recipe.rules, recipe.assets, recipe.layer_tags)
	for rule in recipe.rules:
		var loop := _loop_from(rule.id, needs)
		if not loop.is_empty():
			recipe._source = source_of[rule.id]
			recipe._fail("parent" if rule.has("parent") else _influence_key(rule),
					"the rules depend on each other in a loop: %s" % " -> ".join(loop))
			return
	for rule in recipe.rules:
		var reaches := _reaches(rule, recipe.rules, recipe.assets, recipe.layer_tags)
		recipe._source = source_of[rule.id]
		if reaches.x > STAGE_HALO_M:
			recipe._fail("children.radius_m", "looks %.1f m away, over the stage halo of %s m (keep radius_m high plus the parent's and the child's footprints within it)" % [
					reaches.x, STAGE_HALO_M])
		if reaches.y > STAGE_HALO_M:
			recipe._fail(_influence_key(rule), "looks %.1f m away, over the stage halo of %s m (keep the emitters' radius_m plus their footprints within it)" % [
					reaches.y, STAGE_HALO_M])


## The key a rule reads influence through, for messages.
static func _influence_key(rule: Dictionary) -> String:
	if rule.get("filters", {}).has("influence"):
		return "filters.influence"
	return "filters.layer" if rule.get("filters", {}).has("layer") else "turn.toward.influence"


## Rule id -> the ids of the rules it reads (its parents, and the rules emitting an influence it
## filters on, directly or through a layer filter: `layer_tags`), each list sorted.
static func dependencies(rules: Array[Dictionary], assets: Dictionary, layer_tags := PackedStringArray()) -> Dictionary:
	var needs := {}
	for rule in rules:
		var found := {}
		var parent: Dictionary = rule.get("parent", {})
		var influence := influence_read(rule, layer_tags)
		for other in rules:
			if parent.has("rule") and other.id == parent.rule:
				found[other.id] = true
			if parent.has("tag") and tag_in(other, parent.tag, assets):
				found[other.id] = true
			for emit: Dictionary in other.get("emits", []):
				if influence.has(emit.tag):
					found[other.id] = true
		var list: Array = found.keys()
		list.sort()
		needs[rule.id] = list
	return needs


## The influence tags a rule reads (as keys): its influence filter's, plus `layer_tags` (every tag the
## layers' weights read) if it filters on a layer, and the one its turn faces.
static func influence_read(rule: Dictionary, layer_tags: PackedStringArray) -> Dictionary:
	var filters: Variant = rule.get("filters", {})
	if not filters is Dictionary:
		return {}
	var read: Dictionary = filters.get("influence", {}).duplicate() if filters.get("influence") is Dictionary else {}
	if filters.has("layer"):
		for tag in layer_tags:
			read[tag] = true
	var faced := turn_tag(rule)
	if faced != "":
		read[faced] = true
	return read


## The influence tag a rule's turn faces, or "".
static func turn_tag(rule: Dictionary) -> String:
	var turn: Variant = rule.get("turn")
	if turn is Dictionary and turn.get("toward") is Dictionary and turn.toward.get("influence") is String:
		return turn.toward.influence
	return ""


## Whether a rule's records carry `tag` (one of its assets' tags, or the rule's own id).
static func tag_in(rule: Dictionary, tag: String, assets: Dictionary) -> bool:
	if rule.id == tag:
		return true
	for asset: String in rule.assets:
		if assets.has(asset) and tag in assets[asset].get("tags", []):
			return true
	return false


## The rules in the order they run: primary rules by id, then dependent rules so that each comes
## after everything it reads (ties by id). Assumes no loops (validation refuses them).
static func run_order(rules: Array[Dictionary], assets: Dictionary, layer_tags := PackedStringArray()) -> Array[Dictionary]:
	var needs := dependencies(rules, assets, layer_tags)
	var order: Array[Dictionary] = []
	var done := {}
	for rule in rules:
		if rule.layer == "primary":
			order.append(rule)
			done[rule.id] = true
	var left: Array[Dictionary] = rules.filter(func(r: Dictionary) -> bool: return r.layer != "primary")
	while not left.is_empty():
		var progressed := false
		for rule in left.duplicate():
			if (needs[rule.id] as Array).all(func(id: String) -> bool: return done.has(id)):
				order.append(rule)
				done[rule.id] = true
				left.erase(rule)
				progressed = true
				break   # restart from the lowest id, so ties always go by id
		if not progressed:
			push_error("RuleChecks.run_order: the rules depend on each other in a loop")
			break
	return order


## How far from a record of this rule its inputs can be: children's furthest reach from the
## parent's middle (parent footprint + own footprint + radius_m high), or the furthest reach of an emitter of an influence it reads. 0 for a primary
## or lattice rule without influence.
static func query_radius(rule: Dictionary, rules: Array[Dictionary], assets: Dictionary,
		layer_tags := PackedStringArray()) -> float:
	var reaches := _reaches(rule, rules, assets, layer_tags)
	return maxf(reaches.x, reaches.y)


## (children's reach, influence emitters' reach)
static func _reaches(rule: Dictionary, rules: Array[Dictionary], assets: Dictionary,
		layer_tags := PackedStringArray()) -> Vector2:
	var reach := 0.0
	var felt := 0.0
	var parent: Dictionary = rule.get("parent", {})
	var influence := influence_read(rule, layer_tags)
	var filtered: Dictionary = rule.get("filters", {}).get("influence", {})   # read along a lying thing's whole length
	var own := largest_radius(rule, assets)
	for other in rules:
		var other_radius := largest_radius(other, assets)
		if (parent.has("rule") and other.id == parent.rule) or (parent.has("tag") and tag_in(other, parent.tag, assets)):
			reach = maxf(reach, other_radius + own + float(rule.children.radius_m[1]))
		for emit: Dictionary in other.get("emits", []):
			if influence.has(emit.tag):
				felt = maxf(felt, emit_reach(other, emit, assets) + maxf(
						TOWARD_STEP_M if emit.tag == turn_tag(rule) else 0.0,
						largest_length(rule, assets) if filtered.has(emit.tag) else 0.0))
	return Vector2(reach, felt)


## How far one of a rule's emitters can reach from a record's middle.
static func emit_reach(rule: Dictionary, emit: Dictionary, assets: Dictionary) -> float:
	var length := largest_length(rule, assets) if emit.get("along", false) else 0.0
	return largest_radius(rule, assets) + length + float(emit.radius_m) * (largest_scale(rule) if emit.get("scaled", false) else 1.0)


## How far each way the longest lying thing (lies_m) of this rule can reach from its middle; 0 with none.
static func largest_length(rule: Dictionary, assets: Dictionary) -> float:
	var length := 0.0
	for asset: String in rule.assets:
		length = maxf(length, float(assets.get(asset, {}).get("lies_m", 0.0)) * largest_scale(rule))
	return length


## The largest scale a record of this rule can have: scale max times each scale_by entry's larger end.
static func largest_scale(rule: Dictionary) -> float:
	var scale := float(rule.scale.max)
	for each: Dictionary in rule.get("scale_by", []):
		scale *= maxf(float(each.low), float(each.high))
	return scale


## The largest footprint radius a record of this rule can have (footprint_radius_m * largest scale).
static func largest_radius(rule: Dictionary, assets: Dictionary) -> float:
	var largest := 0.0
	for asset: String in rule.assets:
		if assets.has(asset):
			largest = maxf(largest, float(assets[asset].footprint_radius_m))
	return largest * largest_scale(rule)


## The first dependency loop through `start`, as ids (start ... start), or [] if there is none.
static func _loop_from(start: String, needs: Dictionary) -> Array:
	var path: Array = [start]
	var seen := {}
	return _walk(start, start, needs, path, seen)


static func _walk(start: String, at: String, needs: Dictionary, path: Array, seen: Dictionary) -> Array:
	for next: String in needs.get(at, []):
		if next == start:
			return path + [start]
		if seen.has(next):
			continue
		seen[next] = true
		var found := _walk(start, next, needs, path + [next], seen)
		if not found.is_empty():
			return found
	return []


static func _rule(r: GroundRecipe, rule: Variant, fields: Dictionary, asset_files: Dictionary) -> bool:
	var before := r.errors.size()
	if not rule is Dictionary:
		r._fail("", "a rule must be an object")
		return false
	r._only_keys(rule, "", RULE_KEYS)
	var id: Variant = rule.get("id")
	var pattern := RegEx.create_from_string("^[a-z0-9_.]+$")
	if not id is String or pattern.search(id) == null:
		r._fail("id", "required: lowercase letters, digits, '_' and '.' (it goes into instance IDs)")
	var layer: Variant = rule.get("layer")
	if not layer in LAYERS:
		r._fail("layer", "unknown layer %s (known: %s)" % [JSON.stringify(layer), ", ".join(LAYERS)])
	var cluster: bool = rule.has("parent") or rule.has("children")
	if cluster:
		if layer != "dependent":
			r._fail("parent", "only a dependent rule can have a parent and children")
		_cluster(r, rule)
		for key in ["cell_m", "density_per_100m2", "density_by"]:
			if rule.has(key):
				r._fail(key, "a cluster rule places children around each parent: leave out cell_m and density_per_100m2")
	else:
		var cell := r._number(rule, "cell_m", "", 1.0)
		var density := r._number(rule, "density_per_100m2", "", 0.0)
		if cell > 0.0 and density >= 0.0 and density * cell * cell / 100.0 > MAX_SLOTS:
			r._fail("density_per_100m2", "%s per 100 m2 in %s m cells is over %d candidates a cell: use a smaller cell_m" % [
					density, cell, MAX_SLOTS])
	if rule.has("density_by") and not cluster:
		_curve(r, rule.density_by, "density_by", fields)
	if rule.has("scale_by"):
		_scale_by(r, rule.scale_by, fields)
	if rule.has("thinning") and not rule.thinning in THINNINGS:
		r._fail("thinning", "must be one of %s" % ", ".join(THINNINGS))
	if rule.has("turn"):
		if rule.turn is Dictionary and rule.turn.has("toward"):
			_toward(r, rule.turn, layer, fields)
		elif not rule.turn is Dictionary or not rule.turn.get("along") in TURNS:
			r._fail("turn", "must be {along: %s, spread_degrees} or {toward: field or {influence: tag}, invert, spread_degrees}" % " | ".join(TURNS))
		else:
			r._only_keys(rule.turn, "turn", ["along", "spread_degrees"])
			if rule.turn.has("spread_degrees"):
				r._number(rule.turn, "spread_degrees", "turn", 0.0)
	r._number(rule, "spacing_m", "", 0.0)
	r._number(rule, "sink_m", "")
	var weights: Variant = rule.get("assets")
	if not weights is Dictionary or weights.is_empty():
		r._fail("assets", "required: {asset name: weight}")
	else:
		var known := PackedStringArray()
		for path: String in asset_files:
			known.append(path.get_file().get_basename())
		known.sort()
		for asset: Variant in weights:
			if not str(asset) in known:
				r._fail("assets.%s" % asset, "no asset called %s (assets: %s)" % [JSON.stringify(asset), ", ".join(known)])
			r._number(weights, str(asset), "assets", 0.000001)
		if rule.has("assets_by"):
			if not rule.assets_by is Dictionary or rule.assets_by.is_empty():
				r._fail("assets_by", "must be {asset name: [{of: field, smoothstep: [from, to], invert, floor}]}")
			else:
				for asset: Variant in rule.assets_by:
					if not weights.has(asset):
						r._fail("assets_by.%s" % asset, "not one of this rule's assets (%s)" % ", ".join(weights.keys()))
					_curve(r, rule.assets_by[asset], "assets_by.%s" % asset, fields)
	var scale: Variant = rule.get("scale")
	if not scale is Dictionary:
		r._fail("scale", "required: {min, max, curve}")
	else:
		r._only_keys(scale, "scale", ["min", "max", "curve"])
		var low := r._number(scale, "min", "scale", 0.001)
		var high := r._number(scale, "max", "scale", 0.001)
		r._number(scale, "curve", "scale", 0.001)
		if low > 0.0 and high > 0.0 and high < low:
			r._fail("scale.max", "must be at least min")
	var filters: Variant = rule.get("filters", {})
	if not filters is Dictionary:
		r._fail("filters", "must be an object")
	else:
		for key: Variant in filters:
			var name := str(key)
			var path := "filters." + name
			if name == "influence":
				if layer != "dependent":
					r._fail(path, "only a dependent rule can read influence (it's made after the primary rules)")
				if not filters[key] is Dictionary or filters[key].is_empty():
					r._fail(path, "must be {tag: [low, high]}")
				else:
					for tag: Variant in filters[key]:
						_range(r, filters[key][tag], "%s.%s" % [path, tag])
			elif name == "layer":
				var ids := r.layers.map(func(each: Dictionary) -> String: return each.id)
				if not filters[key] is Dictionary or filters[key].is_empty():
					r._fail(path, "must be {layer id: [low, high]}")
				else:
					for layer_id: Variant in filters[key]:
						if not str(layer_id) in ids:
							r._fail("%s.%s" % [path, layer_id], "no layer called %s (layers: %s)" % [JSON.stringify(layer_id), ", ".join(ids)])
						_range(r, filters[key][layer_id], "%s.%s" % [path, layer_id])
				if not r.layer_tags.is_empty() and layer != "dependent":
					r._fail(path, "the layers' weights read influence (%s), which is made after the primary rules: only a dependent rule can filter on a layer" % ", ".join(r.layer_tags))
			elif name == "spline_distance_m":
				if not filters[key] is Dictionary or filters[key].is_empty():
					r._fail(path, "must be {spline tag: [low, high]}")
				else:
					for tag: Variant in filters[key]:
						if not str(tag) in r.spline_tags:
							r._fail("%s.%s" % [path, tag], "no spline edit has the tag %s (tags: %s)" % [
									JSON.stringify(tag), ", ".join(r.spline_tags)])
						_range(r, filters[key][tag], "%s.%s" % [path, tag])
			elif name in CLEARANCES:
				r._number(filters, name, "filters", 0.0)
			elif name in RANGE_FILTERS or fields.has(name):
				_range(r, filters[key], path)
			elif name + "_m" in RANGE_FILTERS or name + "_m" in CLEARANCES:
				r._fail(path, "lengths need their unit: write %s_m" % name)
			else:
				r._fail(path, "no field or filter called %s (fields: %s; filters: %s)" % [JSON.stringify(name),
						", ".join(fields.keys()), ", ".join(RANGE_FILTERS + CLEARANCES + ["influence", "spline_distance_m", "layer"])])
	var emits: Variant = rule.get("emits", [])
	if not emits is Array:
		r._fail("emits", "must be a list")
	else:
		for i in emits.size():
			var emit: Variant = emits[i]
			var path := "emits[%d]" % i
			if not emit is Dictionary:
				r._fail(path, "must be an object")
				continue
			r._only_keys(emit, path, ["tag", "radius_m", "strength", "scaled", "along", "assets"])
			if not emit.get("tag") is String:
				r._fail(path + ".tag", "required: a tag name")
			r._number(emit, "radius_m", path, 0.0)
			r._number(emit, "strength", path)
			if emit.has("along") and not emit.along is bool:
				r._fail(path + ".along", "must be true or false")
			if emit.has("scaled") and not emit.scaled is bool:
				r._fail(path + ".scaled", "must be true or false")
			if emit.has("assets") and (not emit.assets is Array or emit.assets.is_empty() or not weights is Dictionary \
					or emit.assets.any(func(each: Variant) -> bool: return not weights.has(each))):
				r._fail(path + ".assets", "must be a list of this rule's assets")
	return r.errors.size() == before


static func _toward(r: GroundRecipe, turn: Dictionary, layer: Variant, fields: Dictionary) -> void:
	r._only_keys(turn, "turn", ["toward", "invert", "spread_degrees"])
	var source: Variant = turn.toward
	if source is Dictionary:
		if source.size() != 1 or not source.get("influence") is String:
			r._fail("turn.toward", "must be a field name or {\"influence\": tag}")
		elif layer != "dependent":
			r._fail("turn.toward", "only a dependent rule can read influence (it's made after the primary rules)")
	elif not source is String or not (fields.has(source) or source == "road_distance"):
		r._fail("turn.toward", "no field called %s (fields: %s, road_distance)" % [JSON.stringify(source), ", ".join(fields.keys())])
	if turn.has("invert") and not turn.invert is bool:
		r._fail("turn.invert", "must be true or false")
	if turn.has("spread_degrees"):
		r._number(turn, "spread_degrees", "turn", 0.0)


static func _scale_by(r: GroundRecipe, list: Variant, fields: Dictionary) -> void:
	if not list is Array or list.is_empty():
		r._fail("scale_by", "must be a list of {of: field, smoothstep: [from, to], low, high}")
		return
	for i in list.size():
		var at := "scale_by[%d]" % i
		if not list[i] is Dictionary:
			r._fail(at, "must be an object: {of: field, smoothstep: [from, to], low, high}")
			continue
		r._only_keys(list[i], at, ["of", "smoothstep", "low", "high"])
		_field_step(r, list[i], at, fields)
		r._number(list[i], "low", at, 0.01)
		r._number(list[i], "high", at, 0.01)


## (G11) A density_by or assets_by curve: a list of {of, smoothstep, invert, floor} (header).
static func _curve(r: GroundRecipe, curve: Variant, key: String, fields: Dictionary) -> void:
	if not curve is Array or curve.is_empty():
		r._fail(key, "must be a list of {of: field, smoothstep: [from, to], invert, floor}")
		return
	for i in curve.size():
		var at := "%s[%d]" % [key, i]
		var entry: Variant = curve[i]
		if not entry is Dictionary:
			r._fail(at, "must be an object: {of: field, smoothstep: [from, to], invert, floor}")
			continue
		r._only_keys(entry, at, DENSITY_BY_KEYS)
		_field_step(r, entry, at, fields)
		if entry.has("invert") and not entry.invert is bool:
			r._fail(at + ".invert", "must be true or false")
		if entry.has("floor"):
			var v: Variant = entry.floor
			if not GroundRecipe._is_finite_number(v) or float(v) < 0.0 or float(v) > 1.0:
				r._fail(at + ".floor", "must be a number from 0 to 1")


## The `of` and `smoothstep` every curve entry has.
static func _field_step(r: GroundRecipe, entry: Dictionary, at: String, fields: Dictionary) -> void:
	if not entry.get("of") is String or not fields.has(entry.of):
		r._fail(at + ".of", "no field called %s (fields: %s)" % [JSON.stringify(entry.get("of")), ", ".join(fields.keys())])
	var step: Variant = entry.get("smoothstep")
	if not step is Array or step.size() != 2 or not GroundRecipe._is_finite_number(step[0]) \
			or not GroundRecipe._is_finite_number(step[1]) or float(step[0]) >= float(step[1]):
		r._fail(at + ".smoothstep", "required: [from, to], two finite numbers with from below to")


static func _cluster(r: GroundRecipe, rule: Dictionary) -> void:
	var parent: Variant = rule.get("parent")
	var named := 0
	if parent is Dictionary:
		named = parent.keys().filter(func(k: Variant) -> bool: return not str(k).begins_with("about")).size()
	if not parent is Dictionary or named != 1 or not (parent.get("tag") is String or parent.get("rule") is String):
		r._fail("parent", "required with children: {\"tag\": name} or {\"rule\": id}")
	var children: Variant = rule.get("children")
	if not children is Dictionary:
		r._fail("children", "required with a parent: {count: [min, max], radius_m: [low, high], downhill_bias}")
		return
	r._only_keys(children, "children", ["count", "radius_m", "downhill_bias"])
	var count: Variant = children.get("count")
	if not count is Array or count.size() != 2 or not count.all(func(c: Variant) -> bool:
			return GroundRecipe._is_finite_number(c) and float(c) == floorf(float(c)) and float(c) >= 0.0):
		r._fail("children.count", "required: [min, max], whole numbers from 0")
	elif float(count[0]) > float(count[1]) or float(count[1]) > MAX_CHILDREN:
		r._fail("children.count", "min must not be above max, and max at most %d" % MAX_CHILDREN)
	_range(r, children.get("radius_m"), "children.radius_m")
	if children.has("downhill_bias"):
		var bias := r._number(children, "downhill_bias", "children", 0.0)
		if bias > 1.0:
			r._fail("children.downhill_bias", "must be 0 to 1")


static func _range(r: GroundRecipe, value: Variant, path: String) -> void:
	if not value is Array or value.size() != 2 or not GroundRecipe._is_finite_number(value[0]) \
			or not GroundRecipe._is_finite_number(value[1]):
		r._fail(path, "must be [low, high], two finite numbers")
	elif float(value[0]) > float(value[1]):
		r._fail(path, "low must not be above high")


static func _asset(r: GroundRecipe, asset: Variant) -> bool:
	var before := r.errors.size()
	if not asset is Dictionary:
		r._fail("", "an asset must be an object")
		return false
	r._only_keys(asset, "", ASSET_KEYS)
	var blocks: Variant = asset.get("blocks_walking")
	if not blocks is bool:
		r._fail("blocks_walking", "required: true or false")
	if asset.has("generator") == asset.has("mesh"):
		r._fail("generator", "give exactly one of generator {kind, ...} or mesh \"res://...\"")
	elif asset.has("mesh"):
		if not asset.mesh is String or not ResourceLoader.exists(asset.mesh):
			r._fail("mesh", "no mesh resource at %s" % JSON.stringify(asset.mesh))
	else:
		_generator(r, asset.generator)
		_color(r, asset.get("color"), "color")
	_color(r, asset.get("far_color"), "far_color")
	r._number(asset, "footprint_radius_m", "", 0.0)
	var tags: Variant = asset.get("tags", [])
	if not tags is Array or tags.any(func(t: Variant) -> bool: return not t is String):
		r._fail("tags", "must be a list of names")
	if asset.has("shape"):
		if blocks is bool and not blocks:
			r._fail("shape", "an asset that doesn't block walking has no collision shape")
		_shape(r, asset.shape)
	elif blocks is bool and blocks:
		r._fail("shape", "required when blocks_walking is true: {kind: convex | cylinder | box | mesh}")
	if asset.has("visible_m") and blocks is bool and blocks:
		r._fail("visible_m", "only look-only assets fade out: a solid one shows until its piece unloads, when its far lump takes over")
	elif asset.has("visible_m") and r._number(asset, "visible_m", "", 10.0) > 3000.0:
		r._fail("visible_m", "at most 3000 m")
	if asset.has("shadow_m"):
		var shadow := r._number(asset, "shadow_m", "", 0.0)
		if shadow > 3000.0:
			r._fail("shadow_m", "at most 3000 m")
		elif asset.has("visible_m") and GroundRecipe._is_finite_number(asset.visible_m) and shadow > float(asset.visible_m):
			r._fail("shadow_m", "can't be more than visible_m (%s): it casts only while it's seen" % asset.visible_m)
	if asset.has("lies_m") and r._number(asset, "lies_m", "", 0.1) > 20.0:
		r._fail("lies_m", "at most 20 m")
	if asset.has("heavy_degrees") and absf(r._number(asset, "heavy_degrees", "")) > 360.0:
		r._fail("heavy_degrees", "must be -360 to 360")
	if asset.has("shadow_mesh") and (not asset.shadow_mesh is String or not ResourceLoader.exists(asset.shadow_mesh)):
		r._fail("shadow_mesh", "no mesh resource at %s" % JSON.stringify(asset.shadow_mesh))
	if asset.has("lods") and not asset.lods is bool:
		r._fail("lods", "must be true or false")
	if asset.has("impostor") and not IMPOSTORS.has(asset.impostor):
		r._fail("impostor", "one of %s" % ", ".join(IMPOSTORS))
	if asset.has("impostor_m"):
		if not asset.has("impostor") or asset.impostor == "none":
			r._fail("impostor_m", "only with an impostor (\"impostor\": \"card\" or \"octahedral\")")
		var swap := r._number(asset, "impostor_m", "", 20.0)
		if swap > 1000.0:
			r._fail("impostor_m", "at most 1000 m")
		elif asset.has("visible_m") and GroundRecipe._is_finite_number(asset.visible_m) and swap >= float(asset.visible_m):
			r._fail("impostor_m", "must be less than visible_m (%s): the impostor shows between them" % asset.visible_m)
	if asset.has("far_impostor"):
		if not asset.far_impostor is bool:
			r._fail("far_impostor", "must be true or false")
		elif asset.far_impostor and (asset.get("impostor", "none") == "none" or asset.has("visible_m")):
			r._fail("far_impostor", "only for a thing with an impostor and no end (no visible_m)")
	var promoted: Variant = asset.get("promoted", false)
	if not promoted is bool:
		r._fail("promoted", "must be true or false")
	elif promoted:
		var thing: Variant = asset.get("thing")
		if thing == null:
			r._fail("thing", "a promoted asset needs a thing scene: \"thing\": \"res://.../name.tscn\"")
		elif not thing is String or not thing.ends_with(".tscn") and not thing.ends_with(".scn") 				or not ResourceLoader.exists(thing):
			r._fail("thing", "no scene at %s" % JSON.stringify(thing))
	elif asset.has("thing"):
		r._fail("thing", "only a promoted asset has a thing scene (add \"promoted\": true)")
	return r.errors.size() == before


static func _generator(r: GroundRecipe, generator: Variant) -> void:
	if not generator is Dictionary:
		r._fail("generator", "must be an object with a kind")
		return
	var kind: Variant = generator.get("kind")
	if not GENERATORS.has(kind):
		r._fail("generator.kind", "unknown generator %s (known: %s)" % [JSON.stringify(kind), ", ".join(GENERATORS.keys())])
		return
	var params: Dictionary = GENERATORS[kind]
	r._only_keys(generator, "generator", ["kind"] + params.keys())
	for key: String in params:
		var path := "generator." + key
		if not generator.has(key):
			r._fail(path, "required by %s" % kind)
			continue
		var value: Variant = generator[key]
		match params[key]:
			"number":
				r._number(generator, key, "generator", 0.0)
			"count":
				var n := r._whole(generator, key, "generator")
				if n < 1 or n > 64:
					r._fail(path, "must be 1 to 64")
			"pair":
				_range(r, value, path)
			"taper":   # [bottom, top], either may be the larger
				if not value is Array or value.size() != 2 or not value.all(func(c: Variant) -> bool:
						return GroundRecipe._is_finite_number(c) and float(c) > 0.0):
					r._fail(path, "required: [bottom, top], two numbers above 0")
			"vec3":
				_vec3(r, value, path)
			"color":
				_color(r, value, path)
			"parts":
				if not value is Array or value.is_empty():
					r._fail(path, "required: a list of {size_m: [x, y, z], at_m: [x, y, z]}")
					continue
				for i in value.size():
					var part: Variant = value[i]
					var part_path := "%s[%d]" % [path, i]
					if not part is Dictionary:
						r._fail(part_path, "must be an object")
						continue
					r._only_keys(part, part_path, ["size_m", "at_m"])
					_vec3(r, part.get("size_m"), part_path + ".size_m")
					_vec3(r, part.get("at_m"), part_path + ".at_m")


static func _shape(r: GroundRecipe, shape: Variant) -> void:
	if not shape is Dictionary or not SHAPES.has(shape.get("kind")):
		r._fail("shape.kind", "unknown shape (known: %s)" % ", ".join(SHAPES.keys()))
		return
	var keys: Array = SHAPES[shape.kind]
	r._only_keys(shape, "shape", ["kind"] + keys)
	for key: String in keys:
		if key == "at_m" or key == "size_m":
			_vec3(r, shape.get(key), "shape." + key)
		elif key == "mesh":
			if not shape.get(key) is String or not ResourceLoader.exists(shape.mesh):
				r._fail("shape.mesh", "no mesh resource at %s" % JSON.stringify(shape.get(key)))
		else:
			r._number(shape, key, "shape", 0.001)


static func _vec3(r: GroundRecipe, value: Variant, path: String) -> void:
	if not value is Array or value.size() != 3 or not value.all(func(c: Variant) -> bool: return GroundRecipe._is_finite_number(c)):
		r._fail(path, "required: [x, y, z], three finite numbers")


static func _color(r: GroundRecipe, value: Variant, path: String) -> void:
	if not value is Array or value.size() != 3 or not value.all(func(c: Variant) -> bool:
			return GroundRecipe._is_finite_number(c) and float(c) >= 0.0 and float(c) <= 1.0):
		r._fail(path, "required: [r, g, b], each 0 to 1")
