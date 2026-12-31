class_name RuleEngine
extends RefCounted
## The scatter stages (TDD 7): turns a recipe's rules into records filed into the map's pieces.
## Plain data and functions; no nodes are made here (AssetBuilder makes the shared meshes and shapes).
##
## Stages, in order: primary rules (by id), the influence they emit (plus the host's tag sources),
## then dependent rules, each after every rule it reads (RuleChecks.run_order). After each rule its
## records go into GroundFields (query) and its emitters into the influence (GroundFields.influence).
##
## A lattice rule (every primary rule, and a dependent rule without a parent):
##   1. Candidates on a global lattice of `cell_m` cells, anchored at the world origin, so pieces and
##      map size don't move them. A cell has `ceil(E)` slots, E = density_per_100m2 * cell_m^2 / 100.
##      Slot s is accepted when its acceptance channel u < clamp(E - s, 0, 1): the expected count is E,
##      and raising the density only raises thresholds and adds slots, so no accepted slot is lost.
##   2. A slot's position (in its cell), asset, scale and turn come from their own channels.
##   (G11) A density curve (`density_by`) scales E at the slot's position by a factor f in 0..1 (the
##   product of each entry's floor + (1 - floor) * smoothstep of a field): the slot is accepted when
##   u < clamp(E * f - s, 0, 1). Slots and positions don't depend on f, so where the field rises a
##   slot's threshold only rises: candidates are only added, and the ones there keep everything.
## A cluster rule (dependent, with a parent and children) instead, for every parent record (an asset
## tag or a rule id, GroundFields.query): count = min + floor(u * (max - min + 1)) children (u from
## slot -1's acceptance channel); child s at angle CH_X * TAU, nudged downhill by downhill_bias, at
## parent radius + own radius + lerp(radius_m, sqrt(CH_Z)) from the parent's middle, so it never
## overlaps the parent. Channels hash the parent's ID in: base = cell_prefix(rule, parent cell) with
## the parent ID absorbed. ID = Hash64.instance_id(seed, rule id, parent cell, s, parent ID).
## Then, for both:
##   3. Hard filters, always: inside the map, off the road surface (paint road_half_width_m), off every
##      level's flat and `clear` ring, off every host footprint (WorldHost.exclusions). Then the rule's
##      own filters (fields, influence, clearances counted from the footprint's edge). Children also
##      keep their parent rule's clearances. A lying thing (lies_m) passes the influence filters along
##      its whole length.
##   4. Spacing by priority thinning: a candidate survives if no other eligible candidate of the same
##      rule within spacing_m has a higher priority channel (ties: the larger ID wins). Each candidate
##      decides alone from all the candidates, so order, threads and piece borders don't matter.
##      "thinning": "packed" instead gives way only to a higher candidate that itself survives: it
##      dies once one within spacing_m has survived, and survives once every higher one within
##      spacing_m has died. That is worked out in PACK_ROUNDS rounds, each reading the last round's
##      answers; one still undecided then is dropped, so the spacing always holds. A round looks
##      spacing_m away, so a decision depends on nothing beyond PACK_ROUNDS * spacing_m (`halo`).
##   5. Records go into the piece that owns their position, with IDs in `scatter_ids`, each piece's
##      records sorted by ID. Records of a promoted asset (G5) go into the piece's `promoted` list and
##      `promoted_ids` instead (the generated places layer); they're records like any other for
##      queries, influence and thinning.
##   (G6) Hard filters also keep scatter off where a mask edit with exclude_scatter_above says so;
##   a rule may filter on a mask like a field, and on spline_distance_m {tag: [low, high]}.
##   (G8) and on a ground layer's weight, layer {id: [low, high]}, read last (it's the dearest) from
##   GroundFields.layer_weights, the function the splat is made from.
## Scale by field (`scale_by`): the random scale times lerp(low, high, smoothstep of a field) for each
## entry. Assets by field (`assets_by`): an asset's weight times its curve's factor at the spot, before
## the pick; where every weight is 0 nothing is placed. Children read both at their parent's position.
## `turn`: along the contour or downhill, give or take spread_degrees, instead of any way; or {toward}: the
## asset's heavy side (heavy_degrees, else measured from its mesh) faces up the gradient of a field or an
## influence (down it with invert), read TOWARD_STEP_M to each side. No gradient, or an asset as heavy all
## round: any way. The same channel gives the spread, so everything else about a record stays as it was.
## Pins (G6, EditChecks): right after a rule's records are made (after thinning) and before anything
## reads them, its pins apply in file order: move (position, turn, scale), delete, replace (another
## asset), and add (a hand-placed record, ID p_<name>, no filters). Authored wins: pinned records skip
## every filter. Children are seeded by their parent's ID and placed around its position, so a moved
## parent takes its children along (same pattern, filters checked at the new spot) and a deleted one
## leaves none. A pin whose ID the rule didn't make is an orphan: listed in `orphans` (full runs only;
## a partial run doesn't make every ID).
## Lattice IDs = Hash64.instance_id(seed, rule id, cell, slot, ""), printed g_<rule>_<hex>.
## Channels use Hash64.channel(seed, rule id, cell, slot, CH_*).
##
## Partial remakes (`run_area`): the changed pieces grown by `halo()` are the affected pieces; every
## stage is worked out over those grown by the halo again (so all their inputs are there), and only
## the affected pieces' records are replaced. The host is asked for footprints in that area only.

const BakeThreads := preload("res://addons/worldbuilder/core/bake_threads.gd")
## Rounds of "packed" thinning. More keep a little more (docs/reports/forest-02-canopy.md) and reach further.
const PACK_ROUNDS := 8
## How far apart a lying thing's influence filters are read along it, in metres.
const ALONG_STEP_M := 0.75

enum { CH_ACCEPT, CH_X, CH_Z, CH_ASSET, CH_SCALE, CH_TURN, CH_PRIORITY }
## A candidate while it's being worked on.
enum { C_X, C_Z, C_KIND, C_SCALE, C_TURN, C_PRIORITY, C_ID, C_CELL, C_PARENT }

var threads: int = 4
var timings: Dictionary = {}   ## Seconds: "assets", each rule id, "dependent" (all dependent rules), "filing".
var counts: Dictionary = {}    ## Records per rule id (in the area worked on).
var records: Array[ScatterRecord] = []   ## Every record of the last run, in run order.
## (G6) Pins whose ID no longer exists, as "<file>: <id>: ...", in run order. Full runs only.
var orphans := PackedStringArray()
## Candidates "packed" thinning dropped undecided after PACK_ROUNDS, by rule id.
var undecided: Dictionary = {}

var _seed: int
var _half: float
var _road_surface: float
var _levels: Array[Array] = []       ## [centre: Vector2, kept clear: float]
var _footprints: Array[Array] = []   ## [bounds: Rect2, polygon, centre, half size, turn, margin]
var _lies_of: PackedFloat32Array        ## How far each way a lying thing reaches (Scatter.lies_m), by kind.
var _footprint_of: PackedFloat32Array   ## Footprint radius at scale 1, by scatter kind.
var _tags_of: Array[PackedStringArray] = []   ## Asset tags, by scatter kind.
var _mesh_of: Array[Mesh] = []       ## Looks, by scatter kind.
var _heavy_of := {}                  ## Kind -> `_heavy`, for the kinds a turn {toward} uses.
var _work: Rect2                     ## Candidates outside this aren't made.
var _compiled := {}                  ## Rule id -> Rule, for children to read their parent's clearances.
var _masked: bool = false            ## (G6) Whether a mask edit excludes scatter somewhere.
var _partial: bool = false           ## A partial run: pins whose ID isn't made aren't orphans.


## Fills `map.scatters`, `map.scattered` and `map.scatter_ids` from the recipe's rules. `fields`
## must have the baked heights (WorldBaker.make_ground hands them over).
func run(map: StreamedMap, fields: GroundFields, recipe: GroundRecipe, host: WorldHost) -> void:
	var started := Time.get_ticks_usec()
	timings = {}
	counts = {}
	_seed = recipe.map_seed
	_half = map.size() * 0.5
	_partial = false
	# Shared meshes and shapes, once per asset that a rule uses, in asset-ID order.
	var kind_of := {}
	map.scatters.clear()
	for id: String in used_assets(recipe):
		kind_of[id] = map.scatters.size()
		map.scatters.append(AssetBuilder.build(id, recipe.assets[id], _seed))
	_kinds_from(map)
	timings["assets"] = (Time.get_ticks_usec() - started) / 1e6
	var all := _stages(Rect2(-_half, -_half, _half * 2.0, _half * 2.0), fields, recipe, host, kind_of)
	var began := Time.get_ticks_usec()
	var every: Array[Vector2i] = []
	for i in map.pieces * map.pieces:
		@warning_ignore("integer_division")
		every.append(Vector2i(i % map.pieces, i / map.pieces))
	_file(map, all, every)
	timings["filing"] = (Time.get_ticks_usec() - began) / 1e6
	timings["total"] = (Time.get_ticks_usec() - started) / 1e6


## A partial remake: `changed` pieces (whose host footprints or places changed) plus everything
## within the halo get their records made again, all stages in order; the rest of the map is left
## alone. The map must already have been made from this recipe (its `scatters` are reused).
## Returns the pieces whose records were replaced.
func run_area(map: StreamedMap, fields: GroundFields, recipe: GroundRecipe, host: WorldHost,
		changed: Array[Vector2i]) -> Array[Vector2i]:
	var started := Time.get_ticks_usec()
	timings = {"assets": 0.0}
	counts = {}
	_seed = recipe.map_seed
	_half = map.size() * 0.5
	_partial = true
	var affected: Array[Vector2i] = []
	if changed.is_empty():
		return affected
	var reach := halo(recipe)
	var area := map.piece_rect(changed[0])
	for at in changed:
		area = area.merge(map.piece_rect(at))
	area = area.grow(reach)
	var low := map.piece_at(Vector3(area.position.x, 0.0, area.position.y))
	var high := map.piece_at(Vector3(area.end.x, 0.0, area.end.y))
	for z in range(maxi(low.y, 0), mini(high.y, map.pieces - 1) + 1):
		for x in range(maxi(low.x, 0), mini(high.x, map.pieces - 1) + 1):
			# A piece just touching the grown area at its edge isn't affected.
			if map.piece_rect(Vector2i(x, z)).intersects(area, false):
				affected.append(Vector2i(x, z))
	var replaced := map.piece_rect(affected[0])
	for at in affected:
		replaced = replaced.merge(map.piece_rect(at))
	var kind_of := {}
	for kind in map.scatters.size():
		kind_of[map.scatters[kind].id] = kind
	_kinds_from(map)
	var all := _stages(replaced.grow(reach), fields, recipe, host, kind_of)
	var began := Time.get_ticks_usec()
	_file(map, all, affected)
	timings["filing"] = (Time.get_ticks_usec() - began) / 1e6
	timings["total"] = (Time.get_ticks_usec() - started) / 1e6
	return affected


## How far a change can reach through the stages, in metres: the deepest chain of (spacing_m +
## query radius) through the rules' dependencies, plus the largest footprint any record can have.
## A change inside a piece can only alter records within this distance of the piece.
static func halo(recipe: GroundRecipe) -> float:
	var needs := RuleChecks.dependencies(recipe.rules, recipe.assets, recipe.layer_tags)
	var reach := {}
	var most := 0.0
	var biggest := 0.0
	for rule in RuleChecks.run_order(recipe.rules, recipe.assets, recipe.layer_tags):
		var r := float(rule.spacing_m) * (PACK_ROUNDS if rule.get("thinning", "") == "packed" else 1)
		if rule.layer == "dependent":
			var deeper := 0.0
			for id: String in needs[rule.id]:
				deeper = maxf(deeper, reach[id])
			r += RuleChecks.query_radius(rule, recipe.rules, recipe.assets, recipe.layer_tags) + deeper
		reach[rule.id] = r
		most = maxf(most, r)
		for emit: Dictionary in rule.get("emits", []):   # an influence the layers read changes the splat
			if emit.tag in recipe.layer_tags:
				most = maxf(most, r + RuleChecks.emit_reach(rule, emit, recipe.assets))
		biggest = maxf(biggest, RuleChecks.largest_radius(rule, recipe.assets))
	return most + biggest


## The asset IDs the rules and pins use, sorted: their order is the scatter kinds' order.
static func used_assets(recipe: GroundRecipe) -> Array:
	var used := {}
	for rule in recipe.rules:
		for asset: String in rule.assets:
			used[asset] = true
	for pin in recipe.pins:
		if pin.has("replace"):
			used[pin.replace] = true
		if pin.has("asset"):
			used[pin.asset] = true
	var ids := used.keys()
	ids.sort()
	return ids


func _kinds_from(map: StreamedMap) -> void:
	_footprint_of = PackedFloat32Array()
	_lies_of = PackedFloat32Array()
	_tags_of.clear()
	_mesh_of.clear()
	_heavy_of.clear()
	for scatter in map.scatters:
		_mesh_of.append(scatter.mesh)
		_footprint_of.append(scatter.footprint)
		_lies_of.append(scatter.lies_m)
		_tags_of.append(scatter.tags)


## Every stage over `work`: returns every record made, in run order.
func _stages(work: Rect2, fields: GroundFields, recipe: GroundRecipe, host: WorldHost, kind_of: Dictionary) -> Array[ScatterRecord]:
	_work = work
	_road_surface = float(recipe.data.paint.road_half_width_m)
	_levels.clear()
	for level in host.levels():
		_levels.append([Vector2(level.centre.x, level.centre.z), maxf(level.flat, level.clear)])
	var biggest := 0.0
	for rule in recipe.rules:
		biggest = maxf(biggest, RuleChecks.largest_radius(rule, recipe.assets))
	_footprints.clear()
	for each in host.exclusions(work.grow(biggest)):
		_footprints.append(_prepare(each))
	_masked = fields.excludes_scatter()
	orphans = PackedStringArray()
	var pins_of := {}
	for pin in recipe.pins:
		var rule_id: String = pin.rule if pin.has("add") else pin.pin_id.substr(2, pin.pin_id.length() - 19)
		if not pins_of.has(rule_id):
			pins_of[rule_id] = []
		pins_of[rule_id].append(pin)
	fields.clear_placed()
	for source in host.tag_sources():
		fields.add_emitter(source.tag, source.position, source.radius, source.strength)
	var count := maxi(threads, 1)
	var copies: Array[GroundFields] = [fields]
	for k in range(1, count):
		copies.append(fields.copy_for_thread())
	records = []
	_compiled = {}
	var dependent_time := 0.0
	for data in RuleChecks.run_order(recipe.rules, recipe.assets, recipe.layer_tags):
		var began := Time.get_ticks_usec()
		var rule := _compile(data, kind_of, recipe)
		_compiled[rule.id] = rule
		var found := _children(rule, copies, fields) if rule.parent_tags.size() > 0 else _candidates(rule, copies)
		var kept := _thin(rule, found, count)
		var made: Array[ScatterRecord] = []
		for c: Array in kept:
			var record := ScatterRecord.new()
			record.hash = c[C_ID]
			record.id = "g_%s_%s" % [rule.id, Hash64.id_hex(c[C_ID])]
			record.rule = rule.id
			record.kind = c[C_KIND]
			record.position = Vector2(c[C_X], c[C_Z])
			record.turn = c[C_TURN]
			record.scale = c[C_SCALE]
			record.sink = rule.sink
			record.radius = _footprint_of[record.kind] * record.scale
			record.cell = c[C_CELL]
			record.parent = c[C_PARENT]
			record.tags = _tags_of[record.kind].duplicate()
			record.tags.append(rule.id)
			made.append(record)
		if pins_of.has(rule.id):
			made = _pin(rule, made, pins_of[rule.id], kind_of)
		fields.add_records(made)
		for emit: Array in rule.emits:
			for record in made:
				if emit[4].is_empty() or record.kind in emit[4]:
					var reach: float = emit[1] * (record.scale if emit[3] else 1.0) + record.radius
					var half: float = _lies_of[record.kind] * record.scale if emit[5] else 0.0
					if half <= 0.0:
						fields.add_emitter(emit[0], record.position, reach, emit[2])
						continue
					# a lying thing: circles along its length (the strongest counts), close enough to join up
					var steps := maxi(ceili(2.0 * half / (reach * 0.5)), 1)
					var line := Vector2(sin(record.turn), cos(record.turn)) * half
					for k in steps + 1:
						fields.add_emitter(emit[0], record.position + line * (2.0 * k / steps - 1.0), reach, emit[2])
		records.append_array(made)
		counts[rule.id] = made.size()
		var took := (Time.get_ticks_usec() - began) / 1e6
		timings[rule.id] = took
		if data.layer == "dependent":
			dependent_time += took
	timings["dependent"] = dependent_time
	return records


## Applies a rule's pins to its records (authored wins: no filters). Returns the records, still
## sorted by ID for anything that reads them in order.
func _pin(rule: Rule, made: Array[ScatterRecord], pins: Array, kind_of: Dictionary) -> Array[ScatterRecord]:
	var by_id := {}
	for record in made:
		by_id[record.id] = record
	for pin: Dictionary in pins:
		if pin.has("add"):
			var at := Vector2(pin.at_m[0], pin.at_m[1])
			if not _work.has_point(at):
				continue
			var record := ScatterRecord.new()
			record.id = pin.pin_id
			record.hash = Hash64.absorb_string(_seed, record.id)
			record.rule = rule.id
			record.position = at
			record.turn = deg_to_rad(float(pin.turn_degrees))
			record.scale = float(pin.scale)
			record.sink = rule.sink
			record.cell = Vector2i.ZERO
			record.parent = ""
			_set_kind(record, kind_of[pin.asset], rule)
			by_id[record.id] = record
			continue
		var record: ScatterRecord = by_id.get(pin.pin_id)
		if record == null:
			if not _partial:
				orphans.append("%s: %s: no record with this ID; rule '%s' no longer makes it, so the pin does nothing" % [
						pin.file, pin.pin_id, rule.id])
			continue
		if pin.has("delete"):
			by_id.erase(pin.pin_id)
		elif pin.has("replace"):
			_set_kind(record, kind_of[pin.replace], rule)
		else:
			var move: Dictionary = pin.move
			if move.has("to_m"):
				record.position = Vector2(move.to_m[0], move.to_m[1])
			if move.has("turn_degrees"):
				record.turn = deg_to_rad(float(move.turn_degrees))
			if move.has("scale"):
				record.scale = float(move.scale)
			record.radius = _footprint_of[record.kind] * record.scale
	var ids := by_id.keys()
	ids.sort()
	var out: Array[ScatterRecord] = []
	for id: String in ids:
		out.append(by_id[id])
	return out


func _set_kind(record: ScatterRecord, kind: int, rule: Rule) -> void:
	record.kind = kind
	record.radius = _footprint_of[kind] * record.scale
	record.tags = _tags_of[kind].duplicate()
	record.tags.append(rule.id)


class Rule:
	var id: String
	var cell_hash_base: int   ## Hash64.rule_prefix(seed, id)
	var cell: float
	var expected: float       ## Candidates per cell before filters.
	var slots: int
	var kinds := PackedInt32Array()
	var cumulative := PackedFloat64Array()   ## Running total of the asset weights.
	var scale_min: float
	var scale_max: float
	var curve: float
	var sink: float
	var spacing: float
	var field_ranges: Array[Array] = []   ## [field name, low, high]
	var influence: Array[Array] = []      ## [tag, low, high]
	var splines: Array[Array] = []        ## [tag, low, high] (G6)
	var layers: Array[Array] = []         ## [layer index, low, high] (G8)
	var density_by: Array[Array] = []     ## [field name, from, to, invert, floor] (G11)
	## (G11) Where the density curve can be above 0: a mask read with floor 0 is 0 outside its image,
	## so cells outside every such mask are skipped (same result, much faster). Infinite: no limit.
	var density_area := Rect2(-INF, -INF, INF, INF)
	var slope := Vector2(-INF, INF)
	var road := Vector2(-INF, INF)
	var edge := Vector2(-INF, INF)
	var height := Vector2(-INF, INF)
	var road_clear: float = -INF
	var level_clear: float = 0.0
	var edge_clear: float = -INF
	var emits: Array[Array] = []          ## [tag, radius_m, strength, scaled, kinds (empty: all), along]
	var packed: bool = false
	var scale_by: Array[Array] = []       ## [field name, from, to, low, high]
	var weights := PackedFloat64Array()   ## Each kind's own weight (cumulative has the running total).
	var assets_by: Array[Array] = []      ## Per kind: curve entries as in density_by; empty with no assets_by.
	var turn_along: StringName = &""      ## &"", &"contour", &"downhill" or &"toward".
	var toward: StringName = &""          ## The field or influence faced, and whether it's an influence.
	var toward_influence: bool = false
	var toward_sign: float = 1.0          ## -1 with invert.
	var heavy := {}                       ## Kind -> the turn its heavy side points at unturned, NAN for none.
	var turn_spread: float = 0.0
	var parent_tags := PackedStringArray()   ## Empty: a lattice rule.
	var count_min: int
	var count_max: int
	var radius := Vector2.ZERO            ## children.radius_m
	var downhill: float = 0.0


func _compile(data: Dictionary, kind_of: Dictionary, recipe: GroundRecipe) -> Rule:
	var rule := Rule.new()
	rule.id = data.id
	rule.cell_hash_base = Hash64.rule_prefix(_seed, rule.id)
	if data.has("parent"):
		rule.parent_tags.append(data.parent.get("tag", data.parent.get("rule", "")))
		rule.count_min = int(data.children.count[0])
		rule.count_max = int(data.children.count[1])
		rule.radius = Vector2(data.children.radius_m[0], data.children.radius_m[1])
		rule.downhill = float(data.children.get("downhill_bias", 0.0))
	else:
		rule.cell = float(data.cell_m)
		rule.expected = float(data.density_per_100m2) * rule.cell * rule.cell / 100.0
		rule.slots = ceili(rule.expected)
		rule.density_by = _curve(data.get("density_by", []))
		for each: Dictionary in data.get("density_by", []):
			if recipe.masks.has(each.of) and float(each.get("floor", 0.0)) == 0.0 and not each.get("invert", false) 					and float(each.smoothstep[0]) >= 0.0:
				var m: Dictionary = recipe.masks[each.of]
				var area := Rect2(m.origin, Vector2(m.width, m.height) * float(m.m_per_px))
				rule.density_area = area if is_inf(rule.density_area.size.x) else rule.density_area.intersection(area)
	var names: Array = data.assets.keys()
	names.sort()
	var total := 0.0
	for asset: String in names:
		total += float(data.assets[asset])
		rule.kinds.append(kind_of[asset])
		rule.cumulative.append(total)
		rule.weights.append(float(data.assets[asset]))
		if data.has("assets_by"):
			rule.assets_by.append(_curve(data.assets_by.get(asset, [])))
	for each: Dictionary in data.get("scale_by", []):
		rule.scale_by.append([StringName(each.of), float(each.smoothstep[0]), float(each.smoothstep[1]), float(each.low), float(each.high)])
	rule.packed = data.get("thinning", "") == "packed"
	if data.has("turn"):
		if data.turn.has("toward"):
			rule.turn_along = &"toward"
			rule.toward_influence = data.turn.toward is Dictionary
			rule.toward = StringName(data.turn.toward.influence if rule.toward_influence else data.turn.toward)
			rule.toward_sign = -1.0 if data.turn.get("invert", false) else 1.0
			for k in rule.kinds.size():
				rule.heavy[rule.kinds[k]] = _heavy(rule.kinds[k], recipe.assets[names[k]])
		else:
			rule.turn_along = StringName(data.turn.along)
		rule.turn_spread = deg_to_rad(float(data.turn.get("spread_degrees", 0.0)))
	rule.scale_min = float(data.scale.min)
	rule.scale_max = float(data.scale.max)
	rule.curve = float(data.scale.curve)
	rule.sink = float(data.sink_m)
	rule.spacing = float(data.spacing_m)
	for emit: Dictionary in data.get("emits", []):
		rule.emits.append([StringName(emit.tag), float(emit.radius_m), float(emit.strength), emit.get("scaled", false),
				emit.get("assets", []).map(func(asset: String) -> int: return kind_of[asset]), emit.get("along", false)])
	var filters: Dictionary = data.get("filters", {})
	var keys := filters.keys()
	keys.sort()
	for key: String in keys:
		var value: Variant = filters[key]
		match key:
			"slope_degrees":
				rule.slope = Vector2(value[0], value[1])
			"road_distance_m":
				rule.road = Vector2(value[0], value[1])
			"edge_distance_m":
				rule.edge = Vector2(value[0], value[1])
			"height_m":
				rule.height = Vector2(value[0], value[1])
			"road_clearance_m":
				rule.road_clear = float(value)
			"level_clearance_m":
				rule.level_clear = float(value)
			"edge_clearance_m":
				rule.edge_clear = float(value)
			"influence":
				var tags: Array = value.keys()
				tags.sort()
				for tag: String in tags:
					rule.influence.append([StringName(tag), float(value[tag][0]), float(value[tag][1])])
			"spline_distance_m":
				var tags: Array = value.keys()
				tags.sort()
				for tag: String in tags:
					rule.splines.append([StringName(tag), float(value[tag][0]), float(value[tag][1])])
			"layer":
				var ids: Array = recipe.layers.map(func(each: Dictionary) -> String: return each.id)
				var named: Array = value.keys()
				named.sort()
				for id: String in named:
					rule.layers.append([ids.find(id), float(value[id][0]), float(value[id][1])])
			_:
				assert(recipe.data.fields.has(key) or recipe.masks.has(key) or recipe.image_fields.has(key)
						or (WaterChecks.FIELDS.has(key) and not recipe.water.is_empty()))
				rule.field_ranges.append([StringName(key), float(value[0]), float(value[1])])
	return rule


## Which way a kind's heavy side points at turn 0, NAN if it has none. Measured once per run.
func _heavy(kind: int, asset: Dictionary) -> float:
	if not _heavy_of.has(kind):
		_heavy_of[kind] = deg_to_rad(float(asset.heavy_degrees)) if asset.has("heavy_degrees") else AssetBuilder.heavy_side(_mesh_of[kind])
	return _heavy_of[kind]


## A density_by or assets_by curve as [field name, from, to, invert, floor].
static func _curve(list: Array) -> Array[Array]:
	var out: Array[Array] = []
	for each: Dictionary in list:
		out.append([StringName(each.of), float(each.smoothstep[0]), float(each.smoothstep[1]), each.get("invert", false),
				float(each.get("floor", 0.0))])
	return out


## Every eligible candidate of a lattice rule in the work area, row of cells by row of cells on the
## thread pool. Each row's list is a pure function of the row, so the joined list never depends on
## the thread count.
func _candidates(rule: Rule, copies: Array[GroundFields]) -> Array:
	if rule.slots == 0:
		return []
	var low_x := floori(_work.position.x / rule.cell)
	var high_x := ceili(_work.end.x / rule.cell) - 1
	var low_z := floori(_work.position.y / rule.cell)
	var high_z := ceili(_work.end.y / rule.cell) - 1
	var rows_count := high_z - low_z + 1
	var rows: Array = []
	rows.resize(rows_count)
	var count := copies.size()
	var clear := Vector3(rule.road_clear, rule.level_clear, rule.edge_clear)
	BakeThreads.run(rows_count, count, func(k: int, r: int) -> void:
			rows[r] = _row(rule, copies[k], low_z + r, low_x, high_x, clear), "Worldbuilder scatter")
	var all: Array = []
	for row: Array in rows:
		all.append_array(row)
	return all


func _row(rule: Rule, fields: GroundFields, cy: int, low: int, high: int, clear: Vector3) -> Array:
	var found: Array = []
	# Influence that must be above 0 is 0 in a cell no emitter reaches: skip it (same result, faster).
	var needed: Array[StringName] = []
	for each in rule.influence:
		var least: float = each[1]
		if least > 0.0:
			needed.append(each[0])
	# The same for a spline distance that must be under EXACT_M: no spline comes near, skip the cell.
	var near_tags: Array[StringName] = []
	for each in rule.splines:
		var most: float = each[2]
		if most < GroundEdits.EXACT_M:
			near_tags.append(each[0])
	var limited := not is_inf(rule.density_area.size.x)
	# A derived distance changes by at most about 1 a metre (sqrt(2) read between its grid points), so its
	# value in the middle of a cell says whether a filter on it can pass anywhere in the cell.
	var bands: Array[Array] = []
	for each in rule.field_ranges:
		var about: Dictionary = fields.recipe.derived.get(String(each[0]), {})
		var derived: String = about.get("derived", "")
		var read: StringName = each[0]
		var upto: float = each[2]
		if derived == "distance" or read == &"water_distance":
			bands.append(each)
		elif read == &"above_water" and upto < WaterMap.FAR:   # only known near water
			bands.append([&"water_distance", -INF, WaterMap.ABOVE_M + 4.0])
	var slack := rule.cell * 1.01   # half the cell's diagonal times sqrt(2)
	for cx in range(low, high + 1):
		var cell := Vector2i(cx, cy)
		if limited and not rule.density_area.intersects(Rect2(cx * rule.cell, cy * rule.cell, rule.cell, rule.cell)):
			continue
		if not bands.is_empty():
			var middle := Vector2(cx + 0.5, cy + 0.5) * rule.cell
			if not bands.all(func(each: Array) -> bool:
					var v := fields.sample(each[0], middle)
					var least: float = each[1]
					var most: float = each[2]
					return v >= least - slack and v <= most + slack):
				continue
		if not near_tags.is_empty():
			var cell_rect := Rect2(cx * rule.cell, cy * rule.cell, rule.cell, rule.cell)
			if not near_tags.all(func(tag: StringName) -> bool: return fields.spline_near(tag, cell_rect)):
				continue
		if not needed.is_empty():
			var cell_rect := Rect2(cx * rule.cell, cy * rule.cell, rule.cell, rule.cell)
			if not needed.all(func(tag: StringName) -> bool: return fields.emitters_near(tag, cell_rect)):
				continue
		var cell_hash := Hash64.cell_prefix(rule.cell_hash_base, cell)
		for slot in rule.slots:
			var accept := Hash64.channel_from(cell_hash, slot, CH_ACCEPT)
			if accept >= clampf(rule.expected - slot, 0.0, 1.0):
				continue
			var x := (cx + Hash64.channel_from(cell_hash, slot, CH_X)) * rule.cell
			var z := (cy + Hash64.channel_from(cell_hash, slot, CH_Z)) * rule.cell
			if not _work.has_point(Vector2(x, z)):
				continue
			# The curve and the influence filters in whichever order drops most first: an influence that must be
			# above 0 (saplings in gaps) is rarer than a field, anything else is commoner and dearer to read.
			if not needed.is_empty() and not _felt_right(rule, fields, Vector2(x, z)):
				continue
			if not rule.density_by.is_empty() and accept >= clampf(rule.expected * _factor(rule.density_by, fields, Vector2(x, z)) - slot, 0.0, 1.0):
				continue
			if needed.is_empty() and not _felt_right(rule, fields, Vector2(x, z)):
				continue
			var kind := _pick(rule, fields, Vector2(x, z), Hash64.channel_from(cell_hash, slot, CH_ASSET))
			if kind < 0:
				continue
			var scale := _scale(rule, fields, Vector2(x, z), Hash64.channel_from(cell_hash, slot, CH_SCALE))
			if not _passes(rule, fields, x, z, _footprint_of[kind] * scale, clear):
				continue
			var turn := _turn(rule, fields, kind, Vector2(x, z), Hash64.channel_from(cell_hash, slot, CH_TURN))
			if not _clear_along(rule, fields, Vector2(x, z), turn, _lies_of[kind] * scale):
				continue
			var id := Hash64.absorb_string(Hash64.absorb(cell_hash, slot), "")
			found.append([x, z, kind, scale, turn,
					Hash64.channel_from(cell_hash, slot, CH_PRIORITY), id, cell, ""])
	return found


## Every eligible child of a cluster rule: parents (records so far carrying the rule's parent tag,
## in the work area, sorted by ID) shared out over the threads; each parent's children depend only
## on the parent, so the joined list never depends on the thread count.
func _children(rule: Rule, copies: Array[GroundFields], fields: GroundFields) -> Array:
	var parents := fields.query(_work, rule.parent_tags)
	if parents.is_empty() or rule.count_max == 0:
		return []
	var per_parent: Array = []
	per_parent.resize(parents.size())
	var count := copies.size()
	BakeThreads.run(parents.size(), count, func(k: int, i: int) -> void:
			per_parent[i] = _family(rule, copies[k], parents[i]), "Worldbuilder children")
	var all: Array = []
	for list: Array in per_parent:
		all.append_array(list)
	return all


func _family(rule: Rule, fields: GroundFields, parent: ScatterRecord) -> Array:
	var found: Array = []
	var prefix := Hash64.cell_prefix(rule.cell_hash_base, parent.cell)
	var base := Hash64.absorb_string(prefix, parent.id)
	var n := mini(rule.count_min + floori(Hash64.channel_from(base, -1, CH_ACCEPT) * (rule.count_max - rule.count_min + 1)),
			rule.count_max)
	var clear := Vector3(rule.road_clear, rule.level_clear, rule.edge_clear)
	var parent_rule: Rule = _compiled.get(parent.rule)
	if parent_rule:
		clear = Vector3(maxf(clear.x, parent_rule.road_clear), maxf(clear.y, parent_rule.level_clear),
				maxf(clear.z, parent_rule.edge_clear))
	var downhill := fields.downhill(parent.position) if rule.downhill > 0.0 else Vector2.ZERO
	for slot in n:
		var kind := _pick(rule, fields, parent.position, Hash64.channel_from(base, slot, CH_ASSET))
		if kind < 0:
			continue
		var scale := _scale(rule, fields, parent.position, Hash64.channel_from(base, slot, CH_SCALE))
		var r := _footprint_of[kind] * scale
		var way := Vector2.from_angle(Hash64.channel_from(base, slot, CH_X) * TAU)
		if downhill != Vector2.ZERO:
			var nudged := way * (1.0 - rule.downhill) + downhill * rule.downhill
			way = nudged.normalized() if nudged.length() > 1e-6 else downhill
		var reach := parent.radius + r + lerpf(rule.radius.x, rule.radius.y, sqrt(Hash64.channel_from(base, slot, CH_Z)))
		var p := parent.position + way * reach
		if p.distance_to(parent.position) < parent.radius + r:   # never inside the parent
			continue
		if not _work.has_point(p) or not _felt_right(rule, fields, p) or not _passes(rule, fields, p.x, p.y, r, clear):
			continue
		var turn := _turn(rule, fields, kind, p, Hash64.channel_from(base, slot, CH_TURN))
		if not _clear_along(rule, fields, p, turn, _lies_of[kind] * scale):
			continue
		var id := Hash64.absorb_string(Hash64.absorb(prefix, slot), parent.id)
		found.append([p.x, p.y, kind, scale, turn,
				Hash64.channel_from(base, slot, CH_PRIORITY), id, parent.cell, parent.id])
	return found


## (G11) A curve's factor at `p`, 0..1: the product of its entries.
static func _factor(curve: Array, fields: GroundFields, p: Vector2) -> float:
	var f := 1.0
	for each: Array in curve:
		var s := smoothstep(each[1], each[2], fields.sample(each[0], p))
		if each[3]:
			s = 1.0 - s
		var least: float = each[4]
		f *= least + (1.0 - least) * s
		if f <= 0.0:   # nothing after it can raise it again
			break
	return f


## The kind for `u`, or -1 where assets_by leaves no weight at all.
static func _pick(rule: Rule, fields: GroundFields, p: Vector2, u: float) -> int:
	if not rule.assets_by.is_empty():
		var weights := PackedFloat64Array()
		var total := 0.0
		for k in rule.kinds.size():
			weights.append(rule.weights[k] * (_factor(rule.assets_by[k], fields, p) if not rule.assets_by[k].is_empty() else 1.0))
			total += weights[k]
		if total <= 0.0:
			return -1
		var left := u * total
		for k in rule.kinds.size():
			if left < weights[k]:
				return rule.kinds[k]
			left -= weights[k]
		for k in range(rule.kinds.size() - 1, -1, -1):   # rounding ran past the end
			if weights[k] > 0.0:
				return rule.kinds[k]
	var pick := u * rule.cumulative[-1]
	var a := 0
	while a < rule.cumulative.size() - 1 and pick >= rule.cumulative[a]:
		a += 1
	return rule.kinds[a]


static func _scale(rule: Rule, fields: GroundFields, p: Vector2, u: float) -> float:
	var scale := rule.scale_min + (rule.scale_max - rule.scale_min) * pow(u, rule.curve)
	for each in rule.scale_by:
		var by := lerpf(each[3], each[4], smoothstep(each[1], each[2], fields.sample(each[0], p)))
		scale *= by
	return scale


## Any way round, or the thing's own z axis along the contour (either way) or pointing downhill, or its
## heavy side up a gradient.
static func _turn(rule: Rule, fields: GroundFields, kind: int, p: Vector2, u: float) -> float:
	if rule.turn_along == &"":
		return u * TAU
	if rule.turn_along == &"toward":
		var heavy: float = rule.heavy[kind]
		var up := _gradient(rule, fields, p) * rule.toward_sign
		if is_nan(heavy) or up.length() < 1e-5:
			return u * TAU
		return fposmod(atan2(up.x, up.y) - heavy + (u * 2.0 - 1.0) * rule.turn_spread, TAU)
	var way := fields.downhill(p)
	if way == Vector2.ZERO:
		return u * TAU
	if rule.turn_along == &"contour":
		way = Vector2(-way.y, way.x) * (1.0 if u < 0.5 else -1.0)
		u = fposmod(u * 2.0, 1.0)
	return fposmod(atan2(way.x, way.y) + (u * 2.0 - 1.0) * rule.turn_spread, TAU)


## How fast the rule's `toward` source rises at p (per metre, along x and z).
static func _gradient(rule: Rule, fields: GroundFields, p: Vector2) -> Vector2:
	var step := RuleChecks.TOWARD_STEP_M
	return Vector2(_toward_at(rule, fields, p + Vector2(step, 0.0)) - _toward_at(rule, fields, p + Vector2(-step, 0.0)),
			_toward_at(rule, fields, p + Vector2(0.0, step)) - _toward_at(rule, fields, p + Vector2(0.0, -step))) / (2.0 * step)


static func _toward_at(rule: Rule, fields: GroundFields, q: Vector2) -> float:
	return fields.influence(rule.toward, q) if rule.toward_influence else fields.sample(rule.toward, q)


## The hard filters and the rule's own but influence (_felt_right), cheapest first. `r` is the footprint radius; `clear` is
## (road, level, edge) clearance.
func _passes(rule: Rule, fields: GroundFields, x: float, z: float, r: float, clear: Vector3) -> bool:
	var edge := _half - maxf(absf(x), absf(z))
	if edge <= 0.0 or edge <= clear.z + r or edge < rule.edge.x or edge > rule.edge.y:
		return false
	var p := Vector2(x, z)
	for level in _levels:
		var kept_clear: float = level[1]
		if p.distance_to(level[0]) < kept_clear + clear.y + r:
			return false
	if _masked and fields.scatter_excluded(p):
		return false
	for each in rule.splines:
		var d := fields.spline_distance(each[0], p, each[2])
		var low: float = each[1]
		var high: float = each[2]
		if d < low or d > high:
			return false
	for each in rule.field_ranges:
		var v := fields.sample(each[0], p)
		var low: float = each[1]
		var high: float = each[2]
		if v < low or v > high:
			return false
	var road := fields.road_distance_at(x, z)
	if road < _road_surface + r or road <= clear.x + r or road < rule.road.x or road > rule.road.y:
		return false
	for each in _footprints:
		if _inside(each, p, r):
			return false
	if rule.slope != Vector2(-INF, INF):
		var slope := fields.slope_degrees(p)
		if slope < rule.slope.x or slope > rule.slope.y:
			return false
	if rule.height != Vector2(-INF, INF):
		var h := fields.height(p)
		if h < rule.height.x or h > rule.height.y:
			return false
	if not rule.layers.is_empty():   # (G8) the same weights the splat is made from
		var w := fields.layer_weights(p)
		for each in rule.layers:
			var v := w[each[0]]
			var low: float = each[1]
			var high: float = each[2]
			if v < low or v > high:
				return false
	return true


## Whether a thing lying `half` metres each way from p passes the rule's influence filters along its whole
## length, not just at its middle (read every ALONG_STEP_M or closer): a log that fits between the trunks.
static func _clear_along(rule: Rule, fields: GroundFields, p: Vector2, turn: float, half: float) -> bool:
	if half <= 0.0 or rule.influence.is_empty():
		return true
	var line := Vector2(sin(turn), cos(turn)) * half
	var steps := ceili(2.0 * half / ALONG_STEP_M)
	for k in steps + 1:
		var q := p + line * (2.0 * k / steps - 1.0)
		if not _felt_right(rule, fields, q):
			return false
	return true


## The rule's influence filters at one point. A lattice rule reads them first: they're cheap, and near
## other things they rule out most candidates before any field is sampled.
static func _felt_right(rule: Rule, fields: GroundFields, p: Vector2) -> bool:
	for each in rule.influence:
		var v := fields.influence(each[0], p)
		var low: float = each[1]   # typed, for the threads (BakeThreads)
		var high: float = each[2]
		if v < low or v > high:
			return false
	return true


## Priority thinning on a grid of spacing-sized buckets, so neighbours are in the 3 x 3 around.
func _thin(rule: Rule, candidates: Array, count: int) -> Array:
	if rule.spacing <= 0.0 or candidates.is_empty():
		return candidates
	var buckets := {}
	for c: Array in candidates:
		var key := Vector2i(floori(c[C_X] / rule.spacing), floori(c[C_Z] / rule.spacing))
		if buckets.has(key):
			buckets[key].append(c)
		else:
			buckets[key] = [c]
	if rule.packed:
		return _pack(rule, candidates, buckets, count)
	var keep := PackedByteArray()
	keep.resize(candidates.size())
	var spacing_sq := rule.spacing * rule.spacing
	BakeThreads.run(candidates.size(), count, func(_k: int, i: int) -> void:
			keep[i] = 1 if _survives(candidates[i], buckets, rule.spacing, spacing_sq) else 0, "Worldbuilder thinning")
	var kept: Array = []
	for i in candidates.size():
		if keep[i] == 1:
			kept.append(candidates[i])
	return kept


## Whether no higher candidate stands within the spacing.
static func _survives(c: Array, buckets: Dictionary, spacing: float, spacing_sq: float) -> bool:
	var x: float = c[C_X]
	var z: float = c[C_Z]
	var key := Vector2i(floori(x / spacing), floori(z / spacing))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			for o: Array in buckets.get(key + Vector2i(dx, dz), []):
				var ox: float = o[C_X]
				var oz: float = o[C_Z]
				var ex := ox - x
				var ez := oz - z
				if ex * ex + ez * ez < spacing_sq and _beats(o, c):
					return false
	return true


## The indices of the higher candidates within the spacing.
static func _higher(c: Array, buckets: Dictionary, index_of: Dictionary, spacing: float, spacing_sq: float) -> PackedInt32Array:
	var x: float = c[C_X]
	var z: float = c[C_Z]
	var key := Vector2i(floori(x / spacing), floori(z / spacing))
	var found := PackedInt32Array()
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			for o: Array in buckets.get(key + Vector2i(dx, dz), []):
				var ox: float = o[C_X]
				var oz: float = o[C_Z]
				var ex := ox - x
				var ez := oz - z
				if ex * ex + ez * ez < spacing_sq and _beats(o, c):
					var index: int = index_of[o[C_ID]]
					found.append(index)
	return found


## "Packed" thinning (header): PACK_ROUNDS rounds over each candidate's higher neighbours.
func _pack(rule: Rule, candidates: Array, buckets: Dictionary, count: int) -> Array:
	var index_of := {}
	for i in candidates.size():
		index_of[candidates[i][C_ID]] = i
	var higher: Array = []   # per candidate: the indices of the higher ones within spacing_m
	higher.resize(candidates.size())
	var spacing_sq := rule.spacing * rule.spacing
	BakeThreads.run(candidates.size(), count, func(_k: int, i: int) -> void:
			higher[i] = _higher(candidates[i], buckets, index_of, rule.spacing, spacing_sq), "Worldbuilder packing")
	const OPEN := 0
	const STAYS := 1
	const GOES := 2
	var state := PackedByteArray()
	state.resize(candidates.size())
	var open := PackedInt32Array(range(candidates.size()))
	for round_index in PACK_ROUNDS:
		var next := state.duplicate()
		var still := PackedInt32Array()
		for i in open:
			var answer := STAYS
			for o in higher[i]:
				if state[o] == STAYS:
					answer = GOES
					break
				if state[o] == OPEN:
					answer = OPEN
			next[i] = answer
			if answer == OPEN:
				still.append(i)
		state = next
		open = still
	undecided[rule.id] = open.size()
	var kept: Array = []
	for i in candidates.size():
		if state[i] == STAYS:
			kept.append(candidates[i])
	return kept


static func _beats(a: Array, b: Array) -> bool:
	var pa: float = a[C_PRIORITY]
	var pb: float = b[C_PRIORITY]
	if pa != pb:
		return pa > pb
	var ia: int = a[C_ID]
	var ib: int = b[C_ID]
	return ia > ib   # false against itself


## Files records into `pieces` (replacing what they had); records elsewhere are dropped.
func _file(map: StreamedMap, list: Array[ScatterRecord], pieces: Array[Vector2i]) -> void:
	var wanted := {}
	for at in pieces:
		wanted[map.piece_index(at)] = []
	for record in list:
		var index := map.piece_index(map.piece_at(Vector3(record.position.x, 0.0, record.position.y)))
		if wanted.has(index):
			wanted[index].append(record)
	if map.scattered.size() != map.pieces * map.pieces:
		map.scattered.resize(map.pieces * map.pieces)
		map.scatter_ids.resize(map.pieces * map.pieces)
	if map.promoted.size() != map.pieces * map.pieces:
		map.promoted.resize(map.pieces * map.pieces)
		map.promoted_ids.resize(map.pieces * map.pieces)
	for index: int in wanted:
		var here: Array = wanted[index]
		here.sort_custom(func(a: ScatterRecord, b: ScatterRecord) -> bool: return a.id < b.id)
		@warning_ignore("integer_division")
		var middle := map.piece_rect(Vector2i(index % map.pieces, index / map.pieces)).get_center()
		var numbers := PackedFloat32Array()
		var ids := PackedStringArray()
		var promoted_numbers := PackedFloat32Array()   # the generated places layer (G5)
		var promoted_ids := PackedStringArray()
		for record: ScatterRecord in here:
			var x := record.position.x
			var z := record.position.y
			var six := [record.kind, x - middle.x, map.height_at(x, z) - record.sink * record.scale, z - middle.y,
					record.turn, record.scale]
			if map.scatters[record.kind].promoted:
				promoted_numbers.append_array(six)
				promoted_ids.append(record.id)
			else:
				numbers.append_array(six)
				ids.append(record.id)
		map.scattered[index] = numbers
		map.scatter_ids[index] = ids
		map.promoted[index] = promoted_numbers
		map.promoted_ids[index] = promoted_ids


## A host footprint ready for quick tests.
static func _prepare(each: Footprint) -> Array:
	var bounds: Rect2
	if not each.polygon.is_empty():
		bounds = Rect2(each.polygon[0], Vector2.ZERO)
		for v in each.polygon:
			bounds = bounds.expand(v)
	else:
		var reach := each.size.length() * 0.5
		bounds = Rect2(each.centre - Vector2.ONE * reach, Vector2.ONE * reach * 2.0)
	return [bounds.grow(each.margin), each.polygon, each.centre, each.size * 0.5, each.turn, each.margin]


## Whether a circle of radius r at p touches the footprint (with its margin).
static func _inside(f: Array, p: Vector2, r: float) -> bool:
	if not (f[0] as Rect2).grow(r).has_point(p):
		return false
	var margin: float = f[5]
	var reach := margin + r
	var polygon: PackedVector2Array = f[1]
	if not polygon.is_empty():
		if Geometry2D.is_point_in_polygon(p, polygon):
			return true
		for i in polygon.size():
			var a := polygon[i]
			var b := polygon[(i + 1) % polygon.size()]
			if p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)) < reach:
				return true
		return false
	var local := (p - (f[2] as Vector2)).rotated(f[4] as float)   # world to the box's own axes (turn is around +Y)
	var half: Vector2 = f[3]
	var outside := (local.abs() - half).max(Vector2.ZERO)
	return outside.length() < reach or (absf(local.x) <= half.x and absf(local.y) <= half.y)
