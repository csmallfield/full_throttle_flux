class_name DetailCells
extends RefCounted
## The detail ring's contents (G12, TDD 4 L4 and 10): what stands in one 16 m cell, as a pure
## function of the cell's coordinates, the recipe's seed and detail kinds (DetailChecks), the baked
## splat (read through a play-time GroundFields given the map with `use_map`) and the map's heights.
## No cache, no save, no IDs: a cell made twice, on any thread, in any order, is the same bytes, and
## doesn't depend on its neighbours. DetailRing decides which cells exist and adds them to the scene;
## this only makes them, so tests can make them headless.
##
## A cell of a kind (make_cell): `slots` = ceil(the kind's largest layer density * 256 m2) candidate
## slots. Slot s hashes (Hash64) the seed, "detail.<kind id>", the cell and s into two 64-bit words,
## each cut into four 16-bit fractions: x, z, acceptance, falloff threshold; scale, turn, tint, sway
## phase. The slot is kept where acceptance * largest density < the density there. The density is
## the kind's `layers` densities times the splat's weights, bilinear between the 2 m splat samples
## (exactly: density is linear in the weights), times the road factor when the kind has
## `road_distance_m` and, for a kind with `between`, 4 x the product of those two layers' weights (both
## worked out at the samples, bilinear between them). The height is StreamedMap.height_at (the collision's own surface) minus sink.
##
## Distance falloff (TDD 14): every instance keeps its fixed threshold t (custom data z). It shows,
## at size `shown(t, d, ...)`, where t < limit(d) * (1 + SHRINK_BAND), with limit falling from 1 to 0
## over the outer FADE_FROM of max_m * reach. (G17) Two bands: limit also falls from 1 to the kind's
## far_density between NEAR_START * near and near (the recipe's near_m times the ring's reach), and
## instances grow toward far_scale across the same stretch (the shader only). limit only falls with
## distance, so an instance present at distance d is present at every smaller distance.
## detail.gdshader does the same sums per vertex (keep them in step), so nothing is rebuilt as the
## camera moves.
##
## (G17) Far cells (make_block): a 2 x 2 block of cells (32 m) holding only the instances that can show
## beyond the near band: of kinds whose max_m is beyond near_m + NEAR_MARGIN_M, those whose threshold is below
## far_density * (1 + SHRINK_BAND). Exactly the same instances, the same bytes, as in the four cells
## (`make_cell(cell, true)` is the full cell filtered), so the ring swaps a block for its cells as it
## comes into the near band without anything moving.
##
## One MultiMesh buffer per kind: per instance a 3 x 4 transform (rows) relative to the cell's
## middle, and custom data (sway phase 0..1, sway 0..1, threshold, brightness 1 +- tint; a blade_patch
## kind's x is instead the density share there, see PATCH_BOOST). The kind's
## colour is its material's `albedo`; there are no per-instance colours.

## What isn't drawn: make_node puts a buffer's instances in order of threshold, so `trim` can have the
## MultiMesh draw only the first ones, those that can show at the unit's nearest point. The shader would shrink the rest to
## nothing, but only after running for every vertex of them. Beyond MID_M a blade_patch's blades also
## have one segment less.

const CELL_M := 16.0
const FLOATS := 16        ## Floats per instance in a buffer: transform 12, custom 4.
const GRID := 8           ## Splat samples (2 m apart) along a cell; GRID + 1 sampled.
const FADE_FROM := 0.2    ## The outer share of max_m over which a kind thins out to nothing.
const SHRINK_BAND := 0.08 ## Instances shrink into the ground over this much of the threshold.
const NEAR_START := 0.6   ## (G17) The old band: thinning to far_density starts at this share of the near band.
## (clean foliage 4) The curve's knee: thin() is flat to about d0 = near_m * far_density / CURVE_K, then falls as d0 / d.
const CURVE_K := 0.8
## (clean foliage 4) Blade kinds sink into the ground over this outer share of their reach (blades.gdshader).
const SINK_FROM := 0.4
## (clean foliage 4) One thinning curve (thin) instead of the old near band. A demo lever (F1) for comparing: set it
## before making cells, then use_curve on every DetailCells so materials, far meshes and caps follow.
static var one_curve := true
const BLOCK := 2          ## (G17) A far cell is BLOCK x BLOCK cells.
## (G17) The ring wants near cells this far beyond the near band, so far cells start at least this far
## out: a kind that ends within near_m + NEAR_MARGIN_M is never seen in one and is left out.
const NEAR_MARGIN_M := 16.0
const SHADER := preload("res://addons/worldbuilder/lod/detail.gdshader")
const MESH_SHADER := preload("res://addons/worldbuilder/lod/detail_mesh.gdshader")
const BLADES_SHADER := preload("res://addons/worldbuilder/lod/blades.gdshader")
## A grass kind's look (detail.json "blade_look", DetailChecks.BLADE_LOOK): uniform name -> default.
const BLADE_LOOK := {"clump_m": 1.2, "clump_height": [0.6, 1.25], "clump_lean": 0.4, "variation": 0.35,
		"dry_color": [0.62, 0.55, 0.3], "dry_share": 0.12, "tip_bright": 1.25, "root_dark": 0.55,
		"root_ground": 0.6, "normal_up": 0.35, "translucency": 0.45, "roughness": 0.65, "specular": 0.3,
		"edge_height": 0.45, "edge_share": 0.6}

static var _hard_cut: Shader

var kinds: Array[Dictionary] = []
var meshes: Array[Mesh] = []
var far_meshes: Array[Mesh] = []       ## Per kind: the mesh far cells draw (grass blades in one segment), or the same.
var _near_meshes: Array[Mesh] = []     # per kind, the near mesh far meshes are made from (use_curve)
var materials: Array[ShaderMaterial] = []
var map: StreamedMap
var fields: GroundFields
var _seed: int
var _prefix := PackedInt64Array()      ## Hash64.rule_prefix(seed, "detail.<id>") per kind.
var _slots := PackedInt32Array()       ## Candidate slots per cell, per kind.
var _most := PackedFloat32Array()      ## The kind's largest layer density.
var _layer_density: Array[PackedFloat32Array] = []   ## Per kind: density per splat layer index.
var _not_on: Array[PackedInt32Array] = []    ## Per kind: the layers of `not_on`, or empty.
var _between: Array[PackedInt32Array] = []   ## Per kind: the two layers of `between`, or empty.
var _uses_roads: bool = false
var near_m: float = 32.0               ## (G17) The recipe's near band (detail.json near_m).
var _reach: float = 1.0                # what the materials were last given, for trim
var _near: float = 32.0
var _density: float = 1.0
var _far_cap := PackedFloat32Array()   ## Per kind: thresholds below this go in far cells; 0: near only.


## `play_fields` must have been given `baked` with use_map (its weights then come from the splat).
func _init(recipe: GroundRecipe, baked: StreamedMap, play_fields: GroundFields) -> void:
	map = baked
	fields = play_fields
	_seed = recipe.map_seed
	near_m = recipe.detail_near_m
	_near = near_m
	var layer_index := {}
	for i in recipe.layers.size():
		layer_index[recipe.layers[i].id] = i
	for kind in recipe.detail:
		kinds.append(kind)
		var key := "detail." + str(kind.id)
		_prefix.append(Hash64.rule_prefix(_seed, key))
		var density := PackedFloat32Array()
		density.resize(recipe.layers.size())
		var most := 0.0
		for layer: String in kind.layers:
			density[layer_index[layer]] = float(kind.layers[layer])
			most = maxf(most, float(kind.layers[layer]))
		_layer_density.append(density)
		_most.append(most)
		_between.append(PackedInt32Array(kind.get("between", []).map(func(layer: String) -> int: return layer_index[layer])))
		_not_on.append(PackedInt32Array(kind.get("not_on", []).map(func(layer: String) -> int: return layer_index[layer])))
		_slots.append(ceili(most * CELL_M * CELL_M))
		_uses_roads = _uses_roads or kind.has("road_distance_m")
		var far_density := float(kind.get("far_density", 1.0))
		_far_cap.append(far_share(far_density) * (1.0 + SHRINK_BAND) if float(kind.max_m) > near_m + NEAR_MARGIN_M else 0.0)
		var own: bool = kind.generator.kind == "mesh"
		var mesh: Mesh = load(kind.generator.path) if own else AssetBuilder.mesh(kind.generator, Hash64.absorb_string(_seed, key), null)
		meshes.append(_with_mid(kind, mesh))
		_near_meshes.append(mesh)
		far_meshes.append(_far_mesh(kind, mesh))
		var material := ShaderMaterial.new()
		material.shader = BLADES_SHADER if kind.generator.kind == "blade_patch" else (_mesh_shader(baked) if own else SHADER)
		if own:
			_mesh_look(material, mesh)
		if kind.generator.kind == "blade_patch":
			_blade_look(material, kind)
		material.set_shader_parameter(&"max_m", float(kind.max_m))
		material.set_shader_parameter(&"height_m", maxf(mesh.get_aabb().end.y, 0.01))
		material.set_shader_parameter(&"reach", 1.0)
		material.set_shader_parameter(&"near_m", near_m)
		material.set_shader_parameter(&"far_density", float(kind.get("far_density", 1.0)))
		material.set_shader_parameter(&"far_scale", float(kind.get("far_scale", 1.0)))
		material.set_shader_parameter(&"curve", 1.0 if one_curve else 0.0)
		material.set_shader_parameter(&"albedo", Color(float(kind.color[0]), float(kind.color[1]), float(kind.color[2])))
		materials.append(material)
		if baked and baked.water_look():
			baked.water_look().wet.join(material)
	_ground_tints(recipe)


## The shader of mesh kinds. On a map with water its leaves are cut hard: with softened edges they'd be drawn after the water has
## taken its picture of the screen, and mirror as black patches.
static func _mesh_shader(for_map: StreamedMap) -> Shader:
	if for_map == null or for_map.water == null:
		return MESH_SHADER
	if _hard_cut == null:
		_hard_cut = Shader.new()
		_hard_cut.code = RegEx.create_from_string("(?m)^\\s*ALPHA_(ANTIALIASING_EDGE|TEXTURE_COORDINATE) = .*$").sub(MESH_SHADER.code, "", true)
	return _hard_cut


## A mesh kind's textures, from the mesh's own material.
static func _mesh_look(material: ShaderMaterial, mesh: Mesh) -> void:
	var from := mesh.surface_get_material(0) as ShaderMaterial
	if from:
		for map: StringName in [&"albedo_tex", &"normal_tex", &"orm_tex"]:
			material.set_shader_parameter(map, from.get_shader_parameter(map))


## A blade_patch kind's far mesh: its blades in one row (a triangle each). (clean foliage 4) With one_curve every blade,
## so a far cell draws exactly what its cells drew at the hand-over (the curve thins patches, the same in both); with
## the old band OLD_FAR_BLADES_SHARE of them, each wider by the blades it stands for (Outerra and AMD's scheme), which
## steps where 16 m cells hand over to 32 m far cells.
const OLD_FAR_BLADES_SHARE := 0.25
## A blade_patch kind takes a slot where acceptance * most < density * PATCH_BOOST (at most every slot),
## and its patch keeps density / that share of its blades (blades.gdshader, from custom data x): thin
## ground gets more, sparser patches instead of a few full round tufts. Blades per m2 still follow the
## density exactly.
const PATCH_BOOST := 2.5
## The gust shade on the terrain under blade_patch kinds: about what the blades show seen from afar
## (their wave_shade, 0.3, at the tips, less lower down).
const WAVE_SHADE_FAR := 0.2
## From here a blade_patch's blades lose a segment (a curve a few pixels wide): a LOD of the mesh, which the
## renderer picks for each unit. Never give a MultiMesh another mesh in play: Godot then reads its buffer
## back from the graphics card, a 23 ms frame.
const MID_M := 24.0
## Godot takes a LOD where its edge length is about a pixel: 0.001 a metre at 1080p and 75 degrees.
const LOD_EDGE_PER_M := 0.001
func _with_mid(kind: Dictionary, near: Mesh) -> Mesh:
	var rows := int(kind.generator.segments) if kind.generator.kind == "blade_patch" else 0
	if rows < 3:
		return near
	var arrays := near.surface_get_arrays(0)
	var a_blade := rows * 2 + 1   # two vertices a row, and the tip
	var fewer := PackedInt32Array()
	for first in range(0, arrays[Mesh.ARRAY_VERTEX].size(), a_blade):
		var kept := range(rows).filter(func(r: int) -> bool: return r != 1)   # without its second row
		for k in kept.size() - 1:
			var a: int = first + kept[k] * 2
			var b: int = first + kept[k + 1] * 2
			fewer.append_array([a, b, a + 1, a + 1, b, b + 1])
		var last: int = first + kept[-1] * 2
		fewer.append_array([last, first + a_blade - 1, last + 1])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {MID_M * LOD_EDGE_PER_M: fewer})
	return mesh


func _far_mesh(kind: Dictionary, near: Mesh) -> Mesh:
	if kind.generator.kind != "blade_patch":
		return near
	var g: Dictionary = kind.generator.duplicate()
	var blades := maxi(int(round(float(g.blades) * (1.0 if one_curve else OLD_FAR_BLADES_SHARE))), 1)
	var wide := float(g.blades) / blades
	g.blades = blades
	g.segments = 1
	return AssetBuilder.blade_patch(g, Hash64.absorb_string(_seed, "detail." + str(kind.id)), null, sqrt(wide))


## A blade_patch kind's shape (from its generator) and look (its "blade_look" block, else BLADE_LOOK), and
## the map's far colour texture for the roots' ground colour.
func _blade_look(material: ShaderMaterial, kind: Dictionary) -> void:
	var g: Dictionary = kind.generator
	material.set_shader_parameter(&"height_lo", float(g.height_m[0]))
	material.set_shader_parameter(&"height_hi", float(g.height_m[1]))
	material.set_shader_parameter(&"width_m", float(g.width_m))
	material.set_shader_parameter(&"lean", float(g.lean))
	material.set_shader_parameter(&"bend", float(g.bend))
	material.set_shader_parameter(&"patch_boost", PATCH_BOOST)
	var look: Dictionary = kind.get("blade_look", {})
	for key: String in BLADE_LOOK:
		var v: Variant = look.get(key, BLADE_LOOK[key])
		if key == "dry_color":
			v = Color(float(v[0]), float(v[1]), float(v[2]))
		elif key == "clump_height":
			v = Vector2(float(v[0]), float(v[1]))
		material.set_shader_parameter(StringName(key), v)
	if map and map.far_albedo_image:
		material.set_shader_parameter(&"ground_color", ImageTexture.create_from_image(map.far_albedo_image))
		material.set_shader_parameter(&"ground_texel", Vector3(map.corner().x, map.corner().y, map.cell))
		material.set_shader_parameter(&"ground_texels", float(map.samples()))
		material.set_shader_parameter(&"has_ground", true)


## (G17) Each layer's ground tint on the near terrain material (detail_tint_<layer>: colour, amount):
## the kinds with a ground_tint, each weighted by ground_tint x its density on the layer / its largest.
func _ground_tints(recipe: GroundRecipe) -> void:
	var ground := map.ground_material as ShaderMaterial if map else null
	if ground == null:
		return
	var unders := PackedFloat32Array()
	for l in 8:
		var color := Vector3.ZERO
		var amount := 0.0
		for k in kinds.size():
			var share := float(kinds[k].get("ground_tint", 0.0)) * _layer_density[k][l] / maxf(_most[k], 1e-6) \
					if l < recipe.layers.size() else 0.0
			var c: Array = kinds[k].color
			color += Vector3(float(c[0]), float(c[1]), float(c[2])) * 0.9 * share   # 0.9: blades darken to their roots
			amount += share
		var under := 0.0
		for k in kinds.size():
			under += float(kinds[k].get("ground_under", 0.0)) * _layer_density[k][l] / maxf(_most[k], 1e-6) \
					if l < recipe.layers.size() else 0.0
		if amount <= 0.0 and under > 0.0:
			# a layer only tinted near: take the colour of the kinds that ask for it
			for k in kinds.size():
				var share := float(kinds[k].get("ground_under", 0.0)) * _layer_density[k][l] / maxf(_most[k], 1e-6) \
						if l < recipe.layers.size() else 0.0
				var c: Array = kinds[k].color
				color += Vector3(float(c[0]), float(c[1]), float(c[2])) * 0.9 * share
				amount += share
		if amount > 0.0:
			color /= amount
		ground.set_shader_parameter("detail_tint_%d" % l, Color(color.x, color.y, color.z, minf(amount, 1.0)))
		unders.append(minf(under, 1.0))
	# The first blade_patch kind's clumps and gust shade, for the terrain's tint (the same patches and
	# waves near and far)
	ground.set_shader_parameter(&"detail_wave_shade", 0.0)
	for kind in kinds:
		if kind.generator.kind == "blade_patch":
			var look: Dictionary = kind.get("blade_look", {})
			ground.set_shader_parameter(&"detail_clump_m", float(look.get("clump_m", BLADE_LOOK.clump_m)))
			ground.set_shader_parameter(&"detail_clump_variation", float(look.get("variation", BLADE_LOOK.variation)))
			ground.set_shader_parameter(&"detail_wave_shade", WAVE_SHADE_FAR)
			break
	ground.set_shader_parameter(&"detail_under_a", Vector4(unders[0], unders[1], unders[2], unders[3]))
	ground.set_shader_parameter(&"detail_under_b", Vector4(unders[4], unders[5], unders[6], unders[7]))


static func cell_of(xz: Vector2) -> Vector2i:
	return Vector2i((xz / CELL_M).floor())


static func cell_rect(cell: Vector2i) -> Rect2:
	return Rect2(Vector2(cell) * CELL_M, Vector2.ONE * CELL_M)


## Whether the cell lies wholly on the map.
func on_map(cell: Vector2i) -> bool:
	var rect := cell_rect(cell)
	var half := map.size() * 0.5
	return rect.position.x >= -half and rect.position.y >= -half and rect.end.x <= half and rect.end.y <= half


## How much of a kind remains at `d` metres: 1 near, falling to 0 over the outer FADE_FROM of
## max_m * reach. `near` (metres, already times the ring's reach) and `far_density` thin it before that:
## (clean foliage 4) with `one_curve`, thin() (1 near, then about d0 / d); without, the old near band, which falls
## from NEAR_START * near to near down to `far_density` (`band_near` gives the near end actually used). Never rises
## with distance.
static func limit(d: float, max_m: float, reach: float, near: float = INF, far_density: float = 1.0) -> float:
	var far := max_m * reach
	if far < 0.01:
		return 0.0
	var a := 1.0
	if far_density < 1.0:
		if one_curve:
			a = thin(d, near, far_density)
		else:
			var n := band_near(near, far)
			a = far_density if n < 0.01 else 1.0 - (1.0 - far_density) * smoothstep(n * NEAR_START, n, d)
	return a * (1.0 - smoothstep(far * (1.0 - FADE_FROM), far, d))


## (G17) The old near band's end: `near`, but never into the final fade of a kind reaching `far` metres.
static func band_near(near: float, far: float) -> float:
	return minf(near, far * (1.0 - FADE_FROM))


## (clean foliage 4) The one thinning curve: the share of a kind kept `d` metres away, (1 + (d / d0)^4)^(-1/4) with
## d0 = near * far_density / CURVE_K. Flat near the camera, then about d0 / d, so there's no distance where the
## picture changes character, and on-screen density falls slowly. 1 for a kind without far_density.
static func thin(d: float, near: float, far_density: float) -> float:
	if far_density >= 1.0:
		return 1.0
	if near == INF:
		return 1.0
	var x := d / maxf(near * far_density / CURVE_K, 0.01)
	return pow(1.0 + x * x * x * x, -0.25)


## (clean foliage 4) The share of a kind a far cell must hold: everything that can show beyond the near band
## (thin there, which doesn't depend on the band's size), or with the old band far_density; 2 (all) without one.
static func far_share(far_density: float) -> float:
	if far_density >= 1.0:
		return 1.0
	return pow(1.0 + pow(CURVE_K / far_density, 4.0), -0.25) if one_curve else far_density


## The size (0..1) an instance with threshold `t` shows at, `d` metres from the camera.
## (G13) `density` (quality presets, 0..1) keeps only the instances with t below it.
static func shown(t: float, d: float, max_m: float, reach: float, density: float = 1.0, near: float = INF,
		far_density: float = 1.0) -> float:
	return clampf((limit(d, max_m, reach, near, far_density) * density * (1.0 + SHRINK_BAND) - t) / SHRINK_BAND, 0.0, 1.0)


## (G17) The far cell (2 x 2 block of cells) holding `cell`.
static func block_of(cell: Vector2i) -> Vector2i:
	return Vector2i(floori(cell.x / float(BLOCK)), floori(cell.y / float(BLOCK)))


static func block_rect(block: Vector2i) -> Rect2:
	return Rect2(Vector2(block) * CELL_M * BLOCK, Vector2.ONE * CELL_M * BLOCK)


## The cells of a block on the map, in a fixed order (rows, then columns).
func block_cells(block: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for j in BLOCK:
		for i in BLOCK:
			var cell := block * BLOCK + Vector2i(i, j)
			if on_map(cell):
				out.append(cell)
	return out


## (G17) A far cell's instances: its cells' far instances (make_cell(cell, true)) moved to the block's
## middle, cell after cell in block_cells order. Any thread.
func make_block(block: Vector2i) -> Array[PackedFloat32Array]:
	var out: Array[PackedFloat32Array] = []
	out.resize(kinds.size())
	var middle := block_rect(block).get_center()
	for cell in block_cells(block):
		var shift := cell_rect(cell).get_center() - middle
		var buffers := make_cell(cell, true)
		for k in kinds.size():
			var b := buffers[k]
			for i in range(0, b.size(), FLOATS):
				b[i + 3] += shift.x
				b[i + 11] += shift.y
			var joined := out[k]   # (a packed array in an Array is a copy: put it back)
			joined.append_array(b)
			out[k] = joined
	return out


## The instances of every kind in `cell`: one MultiMesh buffer (FLOATS a instance) per kind, in
## kinds order, empty where none. Reads only; any thread may call it. (G17) `far`: only what a far
## cell holds (the same instances, filtered by threshold; kinds that are near only are empty).
func make_cell(cell: Vector2i, far: bool = false) -> Array[PackedFloat32Array]:
	var out: Array[PackedFloat32Array] = []
	var origin := Vector2(cell) * CELL_M
	var middle := origin + Vector2.ONE * CELL_M * 0.5
	var side := GRID + 1
	var step := CELL_M / GRID
	# The splat's weights at the cell's (GRID + 1)^2 samples, and the road distance there.
	var weights: Array[PackedFloat32Array] = []
	var road := PackedFloat32Array()
	for j in side:
		for i in side:
			var p := origin + Vector2(i, j) * step
			weights.append(fields.material_weights(p))
			if _uses_roads:
				road.append(fields.road_distance(p))
	var by_water := _near_water(origin)
	for k in kinds.size():
		var kind := kinds[k]
		var buffer := PackedFloat32Array()
		var cap := _far_cap[k] if far else 2.0
		if cap <= 0.0:
			out.append(buffer)
			continue
		# The kind's density at each sample.
		var grid := PackedFloat32Array()
		grid.resize(side * side)
		var any := false
		var between := _between[k]
		var not_on := _not_on[k]
		var per_layer := _layer_density[k]
		var road_from := -1.0
		var road_to := 0.0
		if kind.has("road_distance_m"):
			road_from = float(kind.road_distance_m[0])
			road_to = float(kind.road_distance_m[1])
		for n in side * side:
			var w := weights[n]
			var d := 0.0
			for l in per_layer.size():
				d += per_layer[l] * w[l]
			if between.size() == 2:
				d *= minf(4.0 * w[between[0]] * w[between[1]], 1.0)
			if not_on.size() > 0:
				var barren: float = 0.0
				for l in not_on:
					barren += w[l]
				d *= 1.0 - smoothstep(0.35, 0.75, barren)
			if road_from >= 0.0:
				d *= 1.0 - smoothstep(road_from, road_to, road[n])
			grid[n] = d
			any = any or d > 0.0
		if not any or (not by_water and kind.has("above_water_m") and kind.above_water_m.size() > 1):
			out.append(buffer)
			continue
		var most := _most[k]
		var cell_hash := Hash64.cell_prefix(_prefix[k], cell)
		var low := float(kind.scale[0])
		var high := float(kind.scale[1])
		var tint := float(kind.get("tint", 0.15))
		var sink := float(kind.get("sink_m", 0.0))
		var align: bool = kind.get("align", false)
		var sway := float(kind.sway)
		var maker: String = kind.generator.kind
		var patches := maker == "blade_patch"
		var boost := PATCH_BOOST if patches else 1.0
		var above: Array = kind.get("above_water_m", DetailChecks.DRY)
		var low_at := float(above[0])
		var high_at := float(above[1]) if above.size() > 1 else INF
		for s in _slots[k]:
			var h1 := Hash64.absorb(cell_hash, s)
			var u := _part(h1, 0)
			var v := _part(h1, 1)
			# Bilinear density at the slot.
			var fx := u * GRID
			var fz := v * GRID
			var i := mini(int(fx), GRID - 1)
			var j := mini(int(fz), GRID - 1)
			var a := j * side + i
			var density := lerpf(lerpf(grid[a], grid[a + 1], fx - i), lerpf(grid[a + side], grid[a + side + 1], fx - i), fz - j)
			if _part(h1, 2) * most >= density * boost:
				continue
			var threshold := _part(h1, 3)
			if threshold >= cap:
				continue
			var h2 := Hash64.absorb(h1, 1)
			var size := lerpf(low, high, _part(h2, 0))
			var turn := _part(h2, 1) * TAU
			var bright := 1.0 + tint * (_part(h2, 2) * 2.0 - 1.0)
			# blade_patch kinds: x is the density there as a share of the kind's largest (the patch thins
			# its blades and shortens them by it); their sway phase comes from the position instead
			var phase := clampf(density / most, 0.0, 1.0) if patches else _part(h2, 3)
			var x := origin.x + u * CELL_M
			var z := origin.y + v * CELL_M
			if by_water:
				var over := map.above_water(x, z)
				if over < low_at or over > high_at:
					continue
			var basis := Basis(Vector3.UP, turn)
			if align:
				var dx := map.height_at(x + 0.5, z) - map.height_at(x - 0.5, z)
				var dz := map.height_at(x, z + 0.5) - map.height_at(x, z - 0.5)
				var normal := Vector3(-dx, 1.0, -dz).normalized()
				basis = Basis(Quaternion(Vector3.UP, normal)) * basis
			basis = basis.scaled(Vector3.ONE * size)
			var y := map.height_at(x, z) - sink * size
			var at := Vector3(x - middle.x, y, z - middle.y)
			buffer.append_array([basis.x.x, basis.y.x, basis.z.x, at.x, basis.x.y, basis.y.y, basis.z.y, at.y,
					basis.x.z, basis.y.z, basis.z.z, at.z,
					phase, sway, threshold, bright])
		out.append(buffer)
	return out


## Whether any ground of the cell at `origin` is near water: only there does above_water_m matter (a kind limited to near water
## has no business elsewhere, and any other stands there freely).
func _near_water(origin: Vector2) -> bool:
	if map.shore.is_empty():
		return false
	for j in GRID + 1:
		for i in GRID + 1:
			var p := origin + Vector2(i, j) * (CELL_M / GRID)
			if map.above_water(p.x, p.y) < INF:
				return true
	return false


## The 16-bit fraction number `index` (0..3) of a hash, in [0, 1).
static func _part(h: int, index: int) -> float:
	return float((h >> (index * 16)) & 0xFFFF) / 65536.0


## The cell's node: a Node3D at the cell's middle with one MultiMeshInstance3D per kind that has
## instances (physics interpolation off, no shadows, no collision), named by kind. Not in the tree;
## a loading thread may make it. (G17) `far`: `cell` is a block and this its far cell.
func make_node(cell: Vector2i, buffers: Array[PackedFloat32Array], far: bool = false) -> Node3D:
	var root := Node3D.new()
	root.name = ("DetailFar_%d_%d" if far else "Detail_%d_%d") % [cell.x, cell.y]
	var rect := block_rect(cell) if far else cell_rect(cell)
	var side := rect.size.x
	var middle := rect.get_center()
	root.position = Vector3(middle.x, 0.0, middle.y)
	for k in kinds.size():
		if buffers[k].is_empty():
			continue
		var thresholds := PackedFloat32Array()
		var buffer := _by_threshold(buffers[k], thresholds)
		var many := MultiMesh.new()
		many.transform_format = MultiMesh.TRANSFORM_3D
		many.use_custom_data = true
		many.mesh = far_meshes[k] if far else meshes[k]
		@warning_ignore("integer_division")
		many.instance_count = buffer.size() / FLOATS
		many.buffer = buffer
		# (G14) Bounds given, so adding the node needn't work them out from every instance on the main
		# thread: the cell's square, from the lowest instance to the highest plus the mesh's height.
		var low := INF
		var high := -INF
		for i in range(7, buffer.size(), FLOATS):
			low = minf(low, buffer[i])
			high = maxf(high, buffer[i])
		var top := meshes[k].get_aabb().end.y * 2.5   # scale is at most a few times 1
		var grow := float(kinds[k].get("far_scale", 1.0))
		many.custom_aabb = AABB(Vector3(-side * 0.5 - grow, low - 1.0, -side * 0.5 - grow),
				Vector3(side + 2.0 * grow, high - low + 2.0 + top * grow, side + 2.0 * grow))
		var look := MultiMeshInstance3D.new()
		look.name = str(kinds[k].id)
		look.set_meta(&"kind", k)
		look.set_meta(&"thresholds", thresholds)
		look.multimesh = many
		look.material_override = materials[k]
		look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		look.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		# The node's middle is the cell's; its farthest instance is half a diagonal (0.71 side) away.
		look.visibility_range_end = float(kinds[k].max_m) + side * 0.75
		root.add_child(look)
	return root


## A buffer's instances in order of rising threshold (ties as they were); `thresholds` takes theirs.
static func _by_threshold(buffer: PackedFloat32Array, thresholds: PackedFloat32Array) -> PackedFloat32Array:
	var order := PackedInt64Array()
	@warning_ignore("integer_division")
	order.resize(buffer.size() / FLOATS)
	for i in order.size():
		order[i] = (int(buffer[i * FLOATS + 14] * 65536.0) << 32) | i
	order.sort()
	var out := PackedFloat32Array()
	for each in order:
		var i := (each & 0xFFFFFFFF) * FLOATS
		out.append_array(buffer.slice(i, i + FLOATS))
		thresholds.append(buffer[i + 14])
	return out


## Has one kind's look (made by make_node) draw only the instances that can show `d` metres away or further: the
## distance to the nearest point of its unit, less what the camera may move before the next trim.
func trim(look: MultiMeshInstance3D, d: float) -> void:
	var k: int = look.get_meta(&"kind")
	var thresholds: PackedFloat32Array = look.get_meta(&"thresholds")
	var kind := kinds[k]
	var cap := limit(d, float(kind.max_m), _reach, _near, float(kind.get("far_density", 1.0))) * _density * (1.0 + SHRINK_BAND)
	var count := thresholds.bsearch(cap)
	if look.multimesh.visible_instance_count != count:
		look.multimesh.visible_instance_count = count


## Instances in a set of buffers.
static func count(buffers: Array[PackedFloat32Array]) -> int:
	var total := 0
	for buffer in buffers:
		@warning_ignore("integer_division")
		total += buffer.size() / FLOATS
	return total


## Sets the one wind on every kind's material (DetailRing calls it): direction on the ground (any
## length), strength (the weather, as Wind.apply: 0 calm, 1 a strong breeze, 2 a gale; each kind's
## wind_bend_m turns it into metres), gust share 0..1. The terrain gets the same, for the gust shade
## under the grass (gusts.gdshaderinc).
func set_wind(direction: Vector2, strength: float, gust: float) -> void:
	var d := direction.normalized() if direction.length() > 0.0 else Vector2.RIGHT
	for material in materials:
		material.set_shader_parameter(&"wind_direction", d)
		material.set_shader_parameter(&"wind_strength", strength)
		material.set_shader_parameter(&"gust", gust)
	var ground := map.ground_material as ShaderMaterial if map else null
	if ground:
		ground.set_shader_parameter(&"detail_wind_direction", d)
		ground.set_shader_parameter(&"detail_wind_strength", strength)


## The angle of one pixel on screen (radians, DetailRing works it out from the camera): blades keep at
## least this width (blades.gdshader min_angle).
func set_pixel_angle(angle: float) -> void:
	for material in materials:
		material.set_shader_parameter(&"min_angle", angle)


## (G13) Share of instances kept (DetailRing.density_scale).
func set_density(density: float) -> void:
	_density = density
	for material in materials:
		material.set_shader_parameter(&"density", density)


## `reach` scales every kind's max_m; `near` is the near band in metres (near_m times the ring's
## height reach), for the kinds' thinning to far_density.
func set_reach(reach: float, near: float = -1.0) -> void:
	_reach = reach
	if near >= 0.0:
		_near = near
	for material in materials:
		material.set_shader_parameter(&"reach", reach)
		if near >= 0.0:
			material.set_shader_parameter(&"near_m", near)


## (clean foliage 4) Switches every kind between the one curve and the old near band (one_curve, set for all): the
## materials, the far cells' share and meshes. Cells already made keep what they have: the ring should be emptied.
func use_curve(on: bool) -> void:
	one_curve = on
	for k in kinds.size():
		materials[k].set_shader_parameter(&"curve", 1.0 if on else 0.0)
		var far_density := float(kinds[k].get("far_density", 1.0))
		_far_cap[k] = far_share(far_density) * (1.0 + SHRINK_BAND) if float(kinds[k].max_m) > near_m + NEAR_MARGIN_M else 0.0
		far_meshes[k] = _far_mesh(kinds[k], _near_meshes[k])


## (G17) The terrain's tint toward the detail colours (its per-layer colours set at start) fades in
## between `from` and `to` metres; `on` false turns it off (the ring off).
func set_ground_tint(from: float, to: float, on: bool) -> void:
	var ground := map.ground_material as ShaderMaterial if map else null
	if ground:
		ground.set_shader_parameter(&"detail_tint_m", Vector2(from, maxf(to, from + 0.01)))
		ground.set_shader_parameter(&"detail_tint_on", 1.0 if on else 0.0)
