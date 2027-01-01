# Copied from godot-ai-playground @ 12c8411 (streaming/streamed_map.gd); owned by this repo now.
@tool
class_name StreamedMap
extends Resource
## A map cut into square pieces: the shape of the ground, plus where to find what stands on it.
##
## What's in the folder next to it:
##   places/X_Z.tscn   things placed by hand, one scene for each piece that has any (keep in Git)
##   nav/X_Z.res       where people can walk, made by MapBaker (can always be remade)
##
## Things there are hundreds of, like rocks, aren't placed by hand. They're in `scattered`.
## Generated things that can change in play (promoted, G5) are in `promoted`: the generated places
## layer. Each becomes a node as its piece loads, through `host.make_promoted`, unless `host.is_gone`.
##
## Ground collision and the close-up mesh are made from `heights` on a loading thread when a piece
## loads. That takes less time than it sounds, and leaves nothing big on disk.

## Ground collision is added in squares of this many cells, because the physics engine builds each
## one on the main thread the moment it's added.
const COLLISION_CELLS: int = 32
const GROUND_LAYER: int = 1
## At most this many collision shapes and looks in one scatter body (one step on the main thread, under 1 ms).
const BODY_SHAPES: int = 128
const BODY_LOOKS: int = 32
const SKIRT: float = 4.0   ## Edges hang down this far, to hide gaps against the far ground.

## Numbers for each thing in `scattered`: its Scatter, x, y, z, turn and scale. Relative to the middle of the piece.
const SCATTER_NUMBERS: int = 6
const FAR_THING_FLOATS: int = 16
const FAR_CHUNKS: int = 4     ## Distant impostors are drawn in squares this many times as wide (_far_chunks).
const FAR_SLACK_M := 4.0      ## Extra overlap of near and far impostor squares: trees are a little wider than where they stand.
## (Clean foliage 2) Tree by tree hand-over (lod/handover.gdshaderinc): the metres over which one tree crosses from mesh
## to impostor, and the slack added to a chunk's range beyond the furthest tree that may still need it.
const HANDOVER_CROSS_M := 8.0
const HANDOVER_SLACK_M := 2.0
const HANDOVER_OVERLAP := 0.6   ## as in the shader: each look is whole over this share of a tree's cross-over
## (Clean foliage 3) Plant by plant casting (lod/cast.gdshaderinc): each plant's own distance for a change at d metres is
## spread over max(CAST_SPREAD_M, 0.2 d) round d, and it crosses over CAST_CROSS_M (cast_spread, cast_half).
const CAST_SPREAD_M := 6.0
const CAST_CROSS_M := 4.0

@export var folder: String
@export var places_folder: String        ## If what's placed by hand is kept somewhere else.
## Asked about every node in a places scene as it loads (on a loading thread): `leave_out(node)` true
## drops it. Also builds promoted things and says which are gone (G5). Set by whoever loads the map;
## not saved. Null leaves everything in and builds no promoted things.
var host: WorldHost
## (G13) Set by whoever loads the map (QualityPreset.apply), not saved: every kind's visible_m and
## shadow_m are multiplied by these as a piece loads. WorldStreamer.apply_ranges updates loaded pieces.
var range_scale: float = 1.0
var shadow_scale: float = 1.0
@export var piece_size: float = 256.0    ## Metres. A whole number of collision squares.
@export var pieces: int = 12             ## Along each side.
@export var cell: float = 2.0            ## Metres between heights.
@export var heights: PackedFloat32Array  ## Row after row along +X, starting at the -X -Z corner.
## (G8) The splat: ground layer weights for each height, one RGBA8 plane (4 bytes a sample, same order
## as `heights`) for every four layers (SurfaceLayers). The ground mesh carries planes 0 and 1 in
## CUSTOM0 and CUSTOM1; the terrain shader blends the layers' colours by them.
@export var splat: Array[PackedByteArray]
## The recipe's derived fields as the bake worked them out (DerivedFields' grid values by name), so play
## doesn't work them out again.
@export var derived: Dictionary[String, PackedFloat32Array]
## The ground by the water, 4 bytes for each height sample (WorldBaker.make_shore), in CUSTOM2 of the near ground's mesh: how
## far it stands above the nearest water (SHORE_LOW to SHORE_HIGH metres; 255 also where none is near), how high that water splashes
## (0 to 2 m), whether it's the sea (0 or 255), and how far off its edge is (0 to 16 m, 0 in it). Empty without water.
@export var shore: PackedByteArray
## Where the water is (WaterSolve), or null for a recipe without any.
@export var water: WaterMap
@export var far_meshes: Array[Mesh]      ## One for each piece, row after row. Made by MapBaker.
@export var ground_material: Material
@export var far_material: Material
@export var scatters: Array[Scatter]
@export var scattered: Array[PackedFloat32Array]   ## One for each piece, row after row. Can be empty.
## The ID of each thing in `scattered`, in the same order (G3): "g_<rule>_<16 hex digits>".
@export var scatter_ids: Array[PackedStringArray]
## (G5) The generated places layer: promoted things, one list for each piece, the same six numbers
## as `scattered` (their kind's Scatter has `promoted`). Never in `scattered`.
@export var promoted: Array[PackedFloat32Array]
## The ID of each thing in `promoted`, in the same order.
@export var promoted_ids: Array[PackedStringArray]
## One far stand-in for each promoted thing: for each piece, a MultiMesh buffer (FAR_THING_FLOATS a
## thing: a 3 x 4 transform, row after row, then a colour) whose instance k is promoted thing k of the
## piece, so one can be hidden by its ID. Empty if none. Made by MapBaker; WorldStreamer shows them.
@export var far_things: Array[PackedFloat32Array]
## (G13) The far ground's colour (with the scatter speckle) and normal, one texel per height sample,
## made at bake by FarTextures. Null in a map made before them: the terrain then shades as in G9.
@export var far_albedo_image: Image
@export var far_normal_image: Image

var _far_textures: Array[Texture2D] = []
const WaterLook := preload("res://addons/worldbuilder/water/water_look.gd")
var _water_look: WaterLook
const SeaWaves := preload("res://addons/worldbuilder/water/sea_waves.gd")
var _sea_waves: SeaWaves
var _sea_lock := Mutex.new()


## A map without water is saved without a word about it, as before there was any.
func _validate_property(property: Dictionary) -> void:
	if property.name in [&"water", &"shore"] and water == null:
		property.usage &= ~PROPERTY_USAGE_STORAGE


## (G13) Hands the far textures to both terrain materials (`on` false: back to the splat colours and
## mesh normals, as a low quality preset may want). Makes the GPU textures the first time (main thread).
func use_far_textures(on: bool) -> void:
	var have := far_albedo_image != null and far_normal_image != null
	if have and _far_textures.is_empty():
		_far_textures = [ImageTexture.create_from_image(far_albedo_image), ImageTexture.create_from_image(far_normal_image)]
	for material in [ground_material, far_material]:
		if not material is ShaderMaterial:
			continue
		var shader := material as ShaderMaterial
		shader.set_shader_parameter(&"has_far_textures", on and have)
		if have:
			shader.set_shader_parameter(&"far_albedo", _far_textures[0])
			shader.set_shader_parameter(&"far_normal", _far_textures[1])
			shader.set_shader_parameter(&"far_texel", Vector3(corner().x, corner().y, cell))
			shader.set_shader_parameter(&"far_texels", float(samples()))


## The materials the map's water is drawn with, or null without water. Made the first time (main thread).
func water_look() -> WaterLook:
	if _water_look == null and water != null:
		_water_look = WaterLook.new(water.look)
		_water_look.ground = ground_material as ShaderMaterial
	return _water_look


## The sea's waves, or null without a sea. Made the first time (about 1.2 s on the island; any thread).
func sea_waves() -> SeaWaves:
	if water == null or water.arrive.is_empty():
		return null
	_sea_lock.lock()
	if _sea_waves == null:
		_sea_waves = SeaWaves.new(self)
	_sea_lock.unlock()
	return _sea_waves


func size() -> float:
	return piece_size * pieces


## The corner with the lowest X and Z. The map is centred on the world's origin.
func corner() -> Vector2:
	return Vector2.ONE * size() * -0.5


func samples() -> int:
	return roundi(size() / cell) + 1


func piece_cells() -> int:
	return roundi(piece_size / cell)


func piece_at(p: Vector3) -> Vector2i:
	return Vector2i(((Vector2(p.x, p.z) - corner()) / piece_size).floor())


func has_piece(at: Vector2i) -> bool:
	return at.x >= 0 and at.y >= 0 and at.x < pieces and at.y < pieces


func piece_rect(at: Vector2i) -> Rect2:
	return Rect2(corner() + Vector2(at) * piece_size, Vector2.ONE * piece_size)


func piece_index(at: Vector2i) -> int:
	return at.y * pieces + at.x


func places_path(at: Vector2i) -> String:
	return (places_folder if places_folder != "" else folder.path_join("places")).path_join("%d_%d.tscn" % [at.x, at.y])


func nav_path(at: Vector2i) -> String:
	return folder.path_join("nav/%d_%d.res" % [at.x, at.y])


## Ground height anywhere on the map, loaded or not. Matches the collision, triangle for triangle.
func height_at(x: float, z: float) -> float:
	var n := samples()
	var fx := clampf((x - corner().x) / cell, 0.0, n - 1.001)
	var fz := clampf((z - corner().y) / cell, 0.0, n - 1.001)
	var i := int(fx)
	var j := int(fz)
	var u := fx - i
	var v := fz - j
	var a := j * n + i
	var h10 := heights[a + 1]
	var h01 := heights[a + n]
	if u + v <= 1.0:
		var h00 := heights[a]
		return h00 + (h10 - h00) * u + (h01 - h00) * v
	var h11 := heights[a + n + 1]
	return h11 + (h01 - h11) * (1.0 - u) + (h10 - h11) * (1.0 - v)


# === loading, on a loading thread ===

## Fills in the piece. Nothing here may touch the scene tree.
func load_piece(piece: StreamedPiece) -> void:
	var started := Time.get_ticks_usec()
	var root := Node3D.new()
	root.name = "Piece_%d_%d" % [piece.at.x, piece.at.y]
	var middle := piece_rect(piece.at).get_center()
	root.position = Vector3(middle.x, 0.0, middle.y)
	piece.root = root

	@warning_ignore("integer_division")
	var tiles := piece_cells() / COLLISION_CELLS
	for tz in tiles:
		for tx in tiles:
			piece.steps.append([root, _collision_tile(piece.at, Vector2i(tx, tz), tiles)])
	piece.collision_steps = piece.steps.size()

	var nav := nav_path(piece.at)
	if ResourceLoader.exists(nav):
		var region := NavigationRegion3D.new()
		region.name = "Navigation"
		region.navigation_mesh = load(nav)
		piece.steps.append([root, region])

	for body in scatter_bodies(piece.at):
		piece.steps.append([root, body])

	_add_promoted(piece, root)

	var places := places_path(piece.at)
	if ResourceLoader.exists(places):
		var scene: Node3D = (load(places) as PackedScene).instantiate()
		if host:
			for node: Node in scene.find_children("*", "", true, false):
				if is_instance_valid(node) and host.leave_out(node):
					node.free()
		# With physics interpolation on, adding a MultiMesh makes the game wait for the graphics card.
		for many: Node in scene.find_children("*", "MultiMeshInstance3D", true, false):
			many.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		var things := scene.get_children()
		for thing in things:
			thing.owner = null
			scene.remove_child(thing)
		piece.steps.append([root, scene])
		for thing in things:
			piece.steps.append([scene, thing])

	var ground := MeshInstance3D.new()
	ground.name = "GroundMesh"
	ground.mesh = ground_mesh(piece.at, 1)
	ground.material_override = ground_material
	piece.steps.append([root, ground])
	piece.worker_ms = (Time.get_ticks_usec() - started) / 1000.0


## The generated places layer: a "Promoted" node, then each promoted thing that isn't gone as its own
## step. The host builds each node (make_promoted, on this loading thread); it carries its ID in "id"
## metadata, so StreamedPiece.find_thing finds it.
func _add_promoted(piece: StreamedPiece, root: Node3D) -> void:
	var index := piece_index(piece.at)
	if host == null or promoted_ids.size() <= index or promoted_ids[index].is_empty():
		return
	var layer := Node3D.new()
	layer.name = "Promoted"
	var things: Array[Node] = []
	for k in promoted_ids[index].size():
		var record := promoted_record(index, k)
		if host.is_gone(record.id):
			continue
		var node := host.make_promoted(record, promoted_asset(record.kind))
		if node == null:
			continue
		var had: String = node.get_meta(&"id", "")
		var id: String = record.id
		if had != id:
			node.set_meta(&"id", record.id)
		for many: Node in node.find_children("*", "MultiMeshInstance3D", true, false):
			many.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		things.append(node)
	if things.is_empty():
		layer.free()
		return
	piece.steps.append([root, layer])
	for node in things:
		piece.steps.append([layer, node])


## Where one scattered thing stands in its piece (whose middle is at `middle`): turned and scaled, and, for
## a kind that lies (Scatter.lies_m), tilted so it rests on the ground under its two ends, or on the
## middle where that is higher. Worked out from the map's heights, so nothing more is baked for it.
func placed(about: Scatter, at: Vector3, turn: float, size: float, middle: Vector2) -> Transform3D:
	var basis := Basis(Vector3.UP, turn)
	var half := about.lies_m * size
	if half > 0.0:
		var here := middle + Vector2(at.x, at.z)
		var along := Vector2(basis.z.x, basis.z.z) * half
		var front := height_at(here.x + along.x, here.y + along.y)
		var back := height_at(here.x - along.x, here.y - along.y)
		basis = Basis(basis.x, atan2(back - front, 2.0 * half)) * basis
		at.y += maxf((front + back) * 0.5 - height_at(here.x, here.y), 0.0)
	return Transform3D(basis.scaled(Vector3.ONE * size), at)


## Promoted thing k of piece `index` as the dictionary make_promoted gets: id, kind, asset (its ID),
## transform (in the piece, whose root is at the piece's middle), position (in the world).
func promoted_record(index: int, k: int) -> Dictionary:
	var n := promoted[index]
	var i := k * SCATTER_NUMBERS
	@warning_ignore("integer_division")
	var middle := piece_rect(Vector2i(index % pieces, index / pieces)).get_center()
	var at := Vector3(n[i + 1], n[i + 2], n[i + 3])
	return {"id": promoted_ids[index][k], "kind": int(n[i]), "asset": scatters[int(n[i])].id,
			"transform": placed(scatters[int(n[i])], at, n[i + 4], n[i + 5], middle),
			"position": at + Vector3(middle.x, 0.0, middle.y)}


## A promoted kind as the dictionary make_promoted gets: id, thing (scene path), tags, and the shared
## mesh, shape and shape_at its scene may use.
func promoted_asset(kind: int) -> Dictionary:
	var about := scatters[kind]
	return {"id": about.id, "thing": about.thing, "tags": about.tags, "mesh": about.mesh, "shape": about.shape,
			"shape_at": about.shape_at}


## Every promoted ID in the map, sorted.
func all_promoted_ids() -> PackedStringArray:
	var all := PackedStringArray()
	for ids in promoted_ids:
		all.append_array(ids)
	all.sort()
	return all


## For MapBaker: a stand-in body for each promoted thing in a piece, from its kind's shared shape
## (navigation goes round it), with its ID in "id" metadata. The game's thing scene isn't loaded.
func promoted_bodies(at: Vector2i) -> Array[Node3D]:
	var bodies: Array[Node3D] = []
	var index := piece_index(at)
	if promoted_ids.size() <= index:
		return bodies
	for k in promoted_ids[index].size():
		var record := promoted_record(index, k)
		var about := scatters[record.kind]
		if not about.blocks_walking or about.shape == null:
			continue
		var body := StaticBody3D.new()
		body.name = "Promoted_%d" % k
		body.collision_layer = GROUND_LAYER
		body.collision_mask = 0
		body.set_meta(&"id", record.id)
		body.set_meta(&"promoted", true)   # MapBaker gives it its own far stand-in
		var collider := CollisionShape3D.new()
		collider.shape = about.shape
		collider.transform = (record.transform as Transform3D).translated_local(about.shape_at)
		body.add_child(collider)
		bodies.append(body)
	return bodies


## A body for each kind of scattered thing in a piece, with the collision and the look of all of them;
## several ("<kind>", "<kind>_1", ...) for a kind with more than BODY_SHAPES things or BODY_LOOKS looks there.
## A kind that doesn't block walking is only a MultiMesh: no body, no collision, so MapBaker leaves
## it out of navigation and far stand-ins.
func scatter_bodies(at: Vector2i) -> Array[Node3D]:
	var bodies: Array[Node3D] = []
	var numbers := scattered[piece_index(at)] if not scattered.is_empty() else PackedFloat32Array()
	var middle := piece_rect(at).get_center()
	for kind in scatters.size():
		var places: Array[Transform3D] = []
		for i in range(0, numbers.size(), SCATTER_NUMBERS):
			if int(numbers[i]) == kind:
				places.append(placed(scatters[kind], Vector3(numbers[i + 1], numbers[i + 2], numbers[i + 3]), numbers[i + 4],
						numbers[i + 5], middle))
		if places.is_empty():
			continue
		var about := scatters[kind]
		var looks := _looks(about, places)
		if not about.blocks_walking or about.shape == null:
			if looks.size() == 1:
				looks[0].name = about.name
				bodies.append(looks[0])
			else:
				var holder := Node3D.new()   # one step for the kind, however many chunks
				holder.name = about.name
				for look in looks:
					holder.add_child(look)
				bodies.append(holder)
			continue
		# Each body is one main thread step, so a kind with many things in a piece is shared out over several.
		var parts := maxi(ceili(places.size() / float(BODY_SHAPES)), ceili(looks.size() / float(BODY_LOOKS)))
		var next := 0
		for part in parts:
			var body := StaticBody3D.new()
			body.name = about.name if part == 0 else "%s_%d" % [about.name, part]
			body.collision_layer = GROUND_LAYER
			body.collision_mask = 0
			body.set_meta(&"far_color", about.far_color)
			@warning_ignore("integer_division")
			for i in range(places.size() * part / parts, places.size() * (part + 1) / parts):
				var collider := CollisionShape3D.new()
				collider.shape = about.shape
				collider.transform = places[i].translated_local(about.shape_at)
				body.add_child(collider)
			var shapes := body.get_child_count()
			# A chunk's look, impostor and shadow stay together: WorldStreamer finds them by name beside each other.
			while next < looks.size():
				var role: String = looks[next].get_meta(&"role")
				if role in ["look", "impostor_far"] and part < parts - 1 and (body.get_child_count() - shapes >= BODY_LOOKS
						or next >= looks.size() * (part + 1) / float(parts)):
					break
				body.add_child(looks[next])
				next += 1
			bodies.append(body)
	return bodies


## (G13) The look of one kind in a piece: MultiMeshes with a dithered visibility-range fade at the
## kind's visible_m (× range_scale), and a shadow-only copy ending at its shadow_m when that's shorter
## (the look itself then casts nothing). Godot measures a MultiMesh's range from the middle of its
## whole bounds, so a kind with an end is cut into square chunks of at most about 0.6 × visible_m
## (piece / 1, 2, 4 or 8); a kind with no end stays one MultiMesh for the piece. Chunks in a fixed
## order. Each MultiMeshInstance3D keeps its kind's index in "kind" metadata and its role ("look",
## "shadow", (G14) "impostor" or "impostor_far") in "role", for WorldStreamer.apply_ranges.
## (G14) A kind whose impostor has been made (Scatter.impostor_material, at play time) also gets an
## impostor MultiMesh per chunk (same transforms, the impostor's camera-facing quad); the mesh then
## ends where the impostor takes over (set_ranges), and chunks are sized by that nearer distance.
func _looks(about: Scatter, places: Array[Transform3D]) -> Array[MultiMeshInstance3D]:
	var kind := scatters.find(about)
	var visible := about.visible_m * range_scale
	var swap := _impostor_at(about)
	var nearest := swap if swap > 0.0 else visible
	var split := 1
	if nearest > 0.0:
		split = clampi(nearest_po2(ceili(piece_size / (nearest * 0.6))), 1, 8)
	var chunks: Dictionary[int, Array] = {}
	for each in places:
		var c := Vector2i(((Vector2(each.origin.x, each.origin.z) / piece_size + Vector2.ONE * 0.5) * split).floor()).clampi(0, split - 1)
		var key := c.y * split + c.x
		if not chunks.has(key):
			chunks[key] = []
		chunks[key].append(each)
	var keys := chunks.keys()
	keys.sort()
	var looks: Array[MultiMeshInstance3D] = []
	for key: int in keys:
		var list: Array = chunks[key]
		var standing := _buffer(list)
		var many := _multimesh(about.mesh, standing)
		@warning_ignore("integer_division")
		var suffix := "" if split == 1 else "_%d_%d" % [key % split, key / split]
		var look := MultiMeshInstance3D.new()
		look.name = ("Look" if about.blocks_walking else about.name) + suffix
		look.multimesh = many
		look.set_meta(&"kind", kind)
		look.set_meta(&"role", "look")
		look.set_meta(&"reach", _reach(list, about.mesh))
		looks.append(look)
		var impostor: MultiMeshInstance3D = null
		if swap > 0.0:
			impostor = MultiMeshInstance3D.new()
			impostor.name = look.name + "_impostor"
			impostor.multimesh = _multimesh(about.impostor_mesh, standing)
			impostor.material_override = about.impostor_material
			impostor.set_meta(&"kind", kind)
			impostor.set_meta(&"role", "impostor")
			impostor.set_meta(&"reach", _reach(list, about.impostor_mesh))
			looks.append(impostor)
		var shadow := MultiMeshInstance3D.new()   # used only if the kind needs it
		shadow.name = look.name + "_shadow"
		shadow.multimesh = many
		shadow.set_meta(&"reach", look.get_meta(&"reach"))
		if about.shadow_mesh:
			# (clean foliage 3) one shadow-only copy per level of the shadow mesh, the finest the parent (set_ranges)
			var levels: Array[Mesh] = [about.shadow_mesh]
			if not about.shadow_levels.is_empty():
				levels = about.shadow_levels
			shadow.multimesh = _multimesh(levels[0], standing)
			shadow.set_meta(&"reach", _reach(list, levels[0]))
			for k in range(1, levels.size()):
				var level := MultiMeshInstance3D.new()
				level.name = "Level%d" % k
				level.multimesh = _multimesh(levels[k], standing)
				level.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				level.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
				level.set_meta(&"kind", kind)
				level.set_meta(&"role", "shadow_level")
				level.set_meta(&"level", k)
				shadow.add_child(level)
		shadow.set_meta(&"kind", kind)
		shadow.set_meta(&"role", "shadow")
		if set_ranges(look, shadow, about, impostor):
			looks.append(shadow)
		else:
			shadow.free()
	if swap > 0.0 and split >= FAR_CHUNKS:
		looks.append_array(_far_chunks(about, kind, chunks, looks, split))
	for look in looks:
		look.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	return looks


## Past the hand-over, a kind's impostors are drawn in squares FAR_CHUNKS times as wide, because every
## chunk of every kind is a batch, and they were half of a forest's batches. Each big square starts once the
## meshes of all its small squares have ended, and each small square's impostors end only after the big one
## has started (set_ranges); in between both are drawn, the same picture in the same place. The ranges are measured from
## the middles of the bounds, so "far" metadata keeps how far apart those are: (the furthest small middle
## from the big one, this one).
func _far_chunks(about: Scatter, kind: int, chunks: Dictionary[int, Array], looks: Array[MultiMeshInstance3D],
		split: int) -> Array[MultiMeshInstance3D]:
	var far: Array[MultiMeshInstance3D] = []
	var small := {}   # chunk name -> its impostor
	for look in looks:
		small[String(look.name)] = look
	var groups: Dictionary[int, Array] = {}
	var keys := chunks.keys()
	keys.sort()
	@warning_ignore("integer_division")
	var wide := split / FAR_CHUNKS
	for key: int in keys:
		@warning_ignore("integer_division")
		var group := key / split / FAR_CHUNKS * wide + key % split / FAR_CHUNKS
		if not groups.has(group):
			groups[group] = []
		groups[group].append(key)
	for group: int in groups:
		var list: Array[Transform3D] = []
		var middles: Array[Vector3] = []
		for key: int in groups[group]:
			middles.append(_middle(chunks[key]))
			list.append_array(chunks[key])
		var middle := _middle(list)
		var furthest := 0.0
		for each in middles:
			furthest = maxf(furthest, each.distance_to(middle))
		var look := MultiMeshInstance3D.new()
		look.name = "%sFar_%d" % ["Look" if about.blocks_walking else about.name, group]
		look.multimesh = _multimesh(about.impostor_mesh, _buffer(list))
		look.material_override = about.impostor_material
		look.set_meta(&"kind", kind)
		look.set_meta(&"role", "impostor_far")
		look.set_meta(&"far", Vector2(furthest, 0.0))
		look.set_meta(&"reach", _reach(list, about.impostor_mesh))
		for i in middles.size():
			var key: int = groups[group][i]
			@warning_ignore("integer_division")
			var one: MultiMeshInstance3D = small["%s_%d_%d_impostor" % ["Look" if about.blocks_walking else about.name, key % split, key / split]]
			one.set_meta(&"far", Vector2(furthest, middles[i].distance_to(middle)))
			set_impostor_range(one, about)
		set_impostor_range(look, about)
		far.append(look)
	return far


## Transforms as a MultiMesh buffer: 12 floats each.
static func _buffer(places: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(places.size() * 12)
	var k := 0
	for t: Transform3D in places:
		var b := t.basis
		out[k] = b.x.x
		out[k + 1] = b.y.x
		out[k + 2] = b.z.x
		out[k + 3] = t.origin.x
		out[k + 4] = b.x.y
		out[k + 5] = b.y.y
		out[k + 6] = b.z.y
		out[k + 7] = t.origin.y
		out[k + 8] = b.x.z
		out[k + 9] = b.y.z
		out[k + 10] = b.z.z
		out[k + 11] = t.origin.z
		k += 12
	return out


static func _multimesh(mesh: Mesh, buffer: PackedFloat32Array) -> MultiMesh:
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.mesh = mesh
	@warning_ignore("integer_division")
	many.instance_count = buffer.size() / 12
	many.buffer = buffer
	return many


## (Clean foliage 2) How far the furthest of `places` stands from the middle of the bounds Godot measures a MultiMesh
## of `mesh` there from (every instance's box): a chunk's range must reach that much beyond its furthest tree's own.
static func _reach(places: Array, mesh: Mesh) -> float:
	if mesh == null or places.is_empty():
		return 0.0
	var own := mesh.get_aabb()
	if mesh is ArrayMesh and (mesh as ArrayMesh).custom_aabb.has_volume():
		own = (mesh as ArrayMesh).custom_aabb   # what the renderer uses (an impostor's quad)
	var first: Transform3D = places[0]
	var box := first * own
	for each: Transform3D in places:
		box = box.merge(each * own)
	var middle := box.get_center()
	var reach := 0.0
	for each: Transform3D in places:
		reach = maxf(reach, each.origin.distance_to(middle))
	return reach


## The middle of the bounds of where things stand.
static func _middle(places: Array) -> Vector3:
	var first: Transform3D = places[0]
	var box := AABB(first.origin, Vector3.ZERO)
	for each: Transform3D in places:
		box = box.expand(each.origin)
	return box.get_center()


## What stands on a piece's far ground, for WorldStreamer to show with it: one MultiMesh of impostors for
## each kind with `far_impostor` (its impostor must have been made). No shadows. Null if there's nothing.
func far_impostors(at: Vector2i) -> Node3D:
	var numbers := scattered[piece_index(at)] if not scattered.is_empty() else PackedFloat32Array()
	var root: Node3D = null
	for kind in scatters.size():
		var about := scatters[kind]
		if not about.far_impostor or about.impostor_material == null or about.impostor_mesh == null:
			continue
		var buffer := PackedFloat32Array()
		for i in range(0, numbers.size(), SCATTER_NUMBERS):
			if int(numbers[i]) == kind:
				var t := placed(about, Vector3(numbers[i + 1], numbers[i + 2], numbers[i + 3]), numbers[i + 4], numbers[i + 5],
						piece_rect(at).get_center())
				buffer.append_array(_buffer([t]))
		if buffer.is_empty():
			continue
		var many := _multimesh(about.impostor_mesh, buffer)
		var look := MultiMeshInstance3D.new()
		look.name = about.name
		look.multimesh = many
		look.material_override = about.impostor_material
		look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		look.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		if root == null:
			root = Node3D.new()
			root.name = "FarImpostors"
		root.add_child(look)
	return root


## (G13) Sets a look's visibility range, fade and shadow casting from its kind (× range_scale and
## shadow_scale), and those of its shadow-only copy; true if the kind needs the copy (it casts, but
## not as far as it's seen). The fade margin is 15 % of the range, at least 12 m: at 42 m/s that is
## a fade of about half a second, not a pop.
## (G14) With an `impostor` node, the mesh hands over at swap = impostor_m × range_scale with margin m:
## the mesh ends at swap + m (fading over the margin) and the impostor begins at swap - m (fading in
## over its margin), so whichever way Godot places a fade inside or outside its margin, at every
## distance at least one of the two is fully shown: no gap. The impostor ends where the kind does
## (visible_m, or never for a solid kind) and casts if the kind casts beyond swap.
## A kind with its own shadow_mesh always needs the copy, if it casts at all: the copy casts as far as
## the kind does (shadow_m, or its visible_m, or with no end), and look and impostor cast nothing.
## (Clean foliage 2) A kind whose mesh hands over tree by tree (Scatter.impostor_hands_over) instead keeps the chunk
## drawn, with no engine fade, until its furthest tree may still show its mesh (handover_band().y + the chunk's reach),
## and its shaders take each tree out by its own distance (set_handover; lod/handover.gdshaderinc).
func set_ranges(look: GeometryInstance3D, shadow: GeometryInstance3D, about: Scatter, impostor: GeometryInstance3D = null) -> bool:
	var visible := about.visible_m * range_scale
	var swap := _impostor_at(about) if impostor != null else 0.0
	var end := swap + range_margin(swap) if swap > 0.0 else visible
	var cast := about.shadow_m * shadow_scale if about.shadow_m > 0.0 else about.shadow_m
	look.visibility_range_end = end
	look.visibility_range_end_margin = range_margin(swap if swap > 0.0 else visible) if end > 0.0 else 0.0
	look.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF if end > 0.0 else GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	if swap > 0.0 and about.impostor_hands_over:
		look.visibility_range_end = handover_band(about).y + float(look.get_meta(&"reach", 0.0)) + HANDOVER_SLACK_M
		look.visibility_range_end_margin = 0.0
		look.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	var copy := cast > 0.0 and (end <= 0.0 or cast < end - 1.0)
	var own := about.shadow_mesh != null and shadow != null and cast != 0.0
	if own:
		copy = true
		if cast < 0.0:
			cast = visible
	look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if not own and (cast < 0.0 or (cast > 0.0 and (not copy or shadow == null))) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if shadow:
		shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		shadow.visibility_range_end = cast if copy else 0.0
		shadow.visibility_range_end_margin = range_margin(cast) if copy and cast > 0.0 else 0.0
		shadow.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		shadow.visible = copy
		if copy:
			_set_cast_ranges(shadow, about, cast)
	if impostor:
		set_impostor_range(impostor, about)
	return copy


## (Clean foliage 3) A shadow-only copy plant by plant (lod/cast.gdshaderinc): the copy, and each level of a shadow mesh,
## stays drawn, with no engine fade, while any plant in the chunk may still cast from it (its own distance ± half its
## change, plus the chunk's reach), and the shader takes each plant in and out. `cast` is where the kind stops (0: never).
## With StreamedMap.cast_by_plant off, the whole shadow mesh is drawn as one copy with Godot's levels, as before.
func _set_cast_ranges(shadow: GeometryInstance3D, about: Scatter, cast: float) -> void:
	var reach := float(shadow.get_meta(&"reach", 0.0)) + HANDOVER_SLACK_M
	var levels := shadow.get_children()
	if not cast_by_plant:
		if about.shadow_mesh and shadow is MultiMeshInstance3D:   # a debugging lever: the old whole mesh
			var many := (shadow as MultiMeshInstance3D).multimesh
			if many.mesh != about.shadow_mesh:
				(shadow as MultiMeshInstance3D).multimesh = _multimesh(about.shadow_mesh, many.buffer)
		for level: Node3D in levels:
			level.visible = false
		return
	if about.shadow_mesh and shadow is MultiMeshInstance3D and not about.shadow_levels.is_empty():
		var many := (shadow as MultiMeshInstance3D).multimesh
		if many.mesh != about.shadow_levels[0]:
			(shadow as MultiMeshInstance3D).multimesh = _multimesh(about.shadow_levels[0], many.buffer)
	if not about.cast_fades:
		return
	if cast > 0.0:
		shadow.visibility_range_end = cast + cast_half(cast) + reach
		shadow.visibility_range_end_margin = 0.0
	var at := cast_levels(about)
	for level: Node in levels:
		var k: int = level.get_meta(&"level", 0)
		var one := level as GeometryInstance3D
		var from := at[k] if k < at.size() else INF
		var to := at[k + 1] if k + 1 < at.size() else 0.0
		one.visibility_range_begin = maxf(from - cast_half(from) - reach, 0.0)
		one.visibility_range_end = to + cast_half(to) + reach if to > 0.0 else 0.0
		if cast > 0.0 and (one.visibility_range_end <= 0.0 or one.visibility_range_end > shadow.visibility_range_end):
			one.visibility_range_end = shadow.visibility_range_end
		one.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		one.visible = cast <= 0.0 or from - cast_half(from) < cast + cast_half(cast)
	if at.size() > 1:   # the finest level, the copy itself, ends where the next takes over
		var end := at[1] + cast_half(at[1]) + reach
		if shadow.visibility_range_end <= 0.0 or end < shadow.visibility_range_end:
			shadow.visibility_range_end = end
			shadow.visibility_range_end_margin = 0.0


## (Clean foliage 3) Where each level of a kind's shadow mesh begins, in metres from the camera (the first 0), with the
## map's shadow_scale and the cast_level_scale lever; one 0 for a kind without levels.
func cast_levels(about: Scatter) -> PackedFloat32Array:
	var at := PackedFloat32Array([0.0])
	for k in range(1, about.shadow_level_m.size() if about.shadow_levels.size() > 1 else 0):
		at.append(about.shadow_level_m[k] * shadow_scale * cast_level_scale)
	return at


## (Clean foliage 3) Each plant's own distance for a change at `at` metres lies within ± spread / 2 of it (a hash of where
## it stands), and it crosses over CAST_CROSS_M; half the two is how far from `at` any plant may still be changing.
static func cast_spread(at: float) -> float:
	return maxf(CAST_SPREAD_M, at * 0.2) * margin_scale


static func cast_half(at: float) -> float:
	return (cast_spread(at) + CAST_CROSS_M) * 0.5


## (Clean foliage 3) Where a kind's plants stop casting, as set_ranges works it out (0: they never do).
func cast_end(about: Scatter) -> float:
	var cast := about.shadow_m * shadow_scale if about.shadow_m > 0.0 else about.shadow_m
	if cast < 0.0 and about.shadow_mesh != null:
		cast = about.visible_m * range_scale
	return maxf(cast, 0.0)


## (Clean foliage 3) Gives a kind's own materials the uniforms lod/cast.gdshaderinc reads: each level of its shadow mesh
## where it casts, and a look that casts through its own copy where it stops; all zero with `on` false or with the
## cast_by_plant lever off. Main thread only (ShadowLevels.prepare made the copies): WorldStreamer._ready and apply_ranges.
func set_cast(about: Scatter, on: bool = true) -> void:
	on = on and cast_by_plant
	var end := cast_end(about)
	var finishing := Vector4(end, cast_spread(end), CAST_CROSS_M, 0.0) if on and end > 0.0 else Vector4.ZERO
	var at := cast_levels(about)
	for k in about.shadow_levels.size():
		var from := at[k] if k < at.size() else 0.0
		var to := at[k + 1] if k + 1 < at.size() else 0.0
		for i in about.shadow_levels[k].get_surface_count():
			var m := about.shadow_levels[k].surface_get_material(i) as ShaderMaterial
			if m == null:
				continue
			m.set_shader_parameter(&"wb_cast_from", Vector4(from, cast_spread(from), CAST_CROSS_M, 2.0 if about.shadow_soup else 1.0)
					if on and from > 0.0 else Vector4(0.0, 0.0, 0.0, 2.0 if about.shadow_soup else 1.0))
			m.set_shader_parameter(&"wb_cast_to", Vector4(to, cast_spread(to), CAST_CROSS_M, 0.0) if on and to > 0.0 else Vector4.ZERO)
			m.set_shader_parameter(&"wb_cast_end", finishing)
	if about.shadow_mesh == null and about.cast_fades:
		for i in about.mesh.get_surface_count():
			var m := about.mesh.surface_get_material(i) as ShaderMaterial
			if m:
				m.set_shader_parameter(&"wb_cast_end", finishing)


## (Clean foliage 3) How much of a level one plant casts, as lod/cast.gdshaderinc works it out (keep the two in step):
## the material's three uniforms, `distance` from the camera to the plant, `h` its hash less 0.5.
static func cast_share(from: Vector4, to: Vector4, end: Vector4, distance: float, h: float) -> float:
	var share := 1.0
	var at: Array[Vector4] = [from, to, end]
	for k in 3:
		if at[k].x > 0.0:
			var ramp := clampf((distance + h * at[k].y - at[k].x) / maxf(at[k].z, 0.01) + 0.5, 0.0, 1.0)
			share *= ramp if k == 0 else 1.0 - ramp
	return share


## (Clean foliage 3) Debugging levers (the demo's F1 "Foliage checks"): plant by plant casting on (as built) or the old
## chunk at a time, and every shadow level's distance × cast_level_scale. WorldStreamer.apply_ranges updates loaded pieces.
static var cast_by_plant: bool = true
static var cast_level_scale: float = 1.0


## The range of an impostor chunk ("impostor"), or of the bigger square further out ("impostor_far"; _far_chunks).
## (Clean foliage 2) Tree by tree (Scatter.impostor_hands_over): no fade in, the chunk begins once its nearest tree may
## show its impostor (handover_band().x less the chunk's reach), and the bigger square once every small one's meshes may
## have ended; the shader shows each tree only past its own distance, in either, so the two draw the same picture.
func set_impostor_range(look: GeometryInstance3D, about: Scatter) -> void:
	var visible := about.visible_m * range_scale
	var swap := _impostor_at(about)
	var margin := range_margin(swap)
	var hands := swap > 0.0 and about.impostor_hands_over

	var cast := about.shadow_m * shadow_scale if about.shadow_m > 0.0 else about.shadow_m
	look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if about.shadow_mesh == null and (cast < 0.0 or cast > swap) \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	look.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	look.visibility_range_end = visible
	look.visibility_range_end_margin = range_margin(visible) if visible > 0.0 else 0.0
	look.visibility_range_begin = swap - margin
	look.visibility_range_begin_margin = margin
	if hands:
		look.visibility_range_begin = maxf(handover_band(about).x - float(look.get_meta(&"reach", 0.0)) - HANDOVER_SLACK_M, 0.0)
		look.visibility_range_begin_margin = 0.0
	var far: Vector2 = look.get_meta(&"far", Vector2(-1.0, 0.0))
	if far.x < 0.0:
		return
	var from := (handover_band(about).y if hands else swap + margin) + far.x + FAR_SLACK_M
	var role: String = look.get_meta(&"role")
	if role == "impostor_far":
		look.visibility_range_begin = from
		look.visibility_range_begin_margin = 0.0
		look.visible = swap > 0.0 and (visible <= 0.0 or from < visible)
	elif visible <= 0.0 or from + far.y + FAR_SLACK_M < visible:
		look.visibility_range_end = from + far.y + FAR_SLACK_M
		look.visibility_range_end_margin = 0.0


## (Clean foliage 2) The distances a kind's hand-over spans, tree by tree: x the nearest any tree may begin to show its
## impostor, y the furthest any may still show its mesh. Each tree's own distance is spread over range_margin(swap) round
## swap (so margin_scale still widens it) and it crosses over HANDOVER_CROSS_M.
func handover_band(about: Scatter) -> Vector2:
	var swap := _impostor_at(about)
	var half := (range_margin(swap) + HANDOVER_CROSS_M) * 0.5
	return Vector2(swap - half, swap + half)


## (Clean foliage 2) Gives a kind's own materials (its mesh's surfaces, its impostor) the uniform lod/handover.gdshaderinc
## reads: role 1 on the mesh, -1 on the impostor, all 0 when `on` is false or the kind doesn't hand over tree by tree.
## Main thread only (materials aren't safe to change from the loading threads): ImpostorBaker.bake and
## WorldStreamer.apply_ranges call it, and anything that changes range_scale, margin_scale or impostor_m must then call
## apply_ranges.
func set_handover(about: Scatter, on: bool = true) -> void:
	var swap := _impostor_at(about)
	var off := not on or swap <= 0.0 or not about.impostor_hands_over
	var value := Vector4.ZERO if off else Vector4(swap, range_margin(swap), HANDOVER_CROSS_M, 1.0)
	if about.mesh:
		for i in about.mesh.get_surface_count():
			var m := about.mesh.surface_get_material(i) as ShaderMaterial
			if m:
				m.set_shader_parameter(&"wb_handover", value)
	if about.impostor_material is ShaderMaterial:
		(about.impostor_material as ShaderMaterial).set_shader_parameter(&"wb_handover", Vector4(value.x, value.y, value.z, -value.w))


## The uniform set_handover gives the kind's mesh (role 1); the impostor's is the same with role -1.
func handover_uniform(about: Scatter) -> Vector4:
	var m := about.mesh.surface_get_material(0) as ShaderMaterial if about.mesh and about.mesh.get_surface_count() > 0 else null
	return m.get_shader_parameter(&"wb_handover") if m and m.get_shader_parameter(&"wb_handover") != null else Vector4.ZERO


## How much of a look one tree shows, as lod/handover.gdshaderinc works it out (keep the two in step): `handover` the
## instance uniform, `distance` from the camera to the tree's origin, `spot` its hash (0..1).
static func handover_share(handover: Vector4, distance: float, spot: float) -> float:
	if handover.w == 0.0:
		return 1.0
	var at := handover.x + (spot - 0.5) * handover.y
	var t := clampf((distance - at) / maxf(handover.z, 0.01) + 0.5, 0.0, 1.0)
	return clampf((1.0 - t if handover.w > 0.0 else t) / HANDOVER_OVERLAP, 0.0, 1.0)


## (G14) Where a kind's mesh hands over to its impostor (× range_scale), or 0 when it has none made
## yet (headless, or before ImpostorBaker ran) or the impostor wouldn't be seen before the kind ends.
func _impostor_at(about: Scatter) -> float:
	if about.impostor == "none" or about.impostor_material == null or about.impostor_mesh == null:
		return 0.0
	var swap := about.impostor_m * range_scale
	var visible := about.visible_m * range_scale
	if visible > 0.0 and swap + range_margin(swap) >= visible:
		return 0.0
	return swap


## A debugging lever (the demo's F1 "Foliage checks"): every fade margin × this. 1 as built; WorldStreamer.apply_ranges
## updates loaded pieces.
static var margin_scale: float = 1.0


static func range_margin(end: float) -> float:
	return maxf(12.0, end * 0.15) * margin_scale


func _collision_tile(at: Vector2i, tile: Vector2i, tiles: int) -> StaticBody3D:
	var n := samples()
	var start := at * piece_cells() + tile * COLLISION_CELLS
	var data := PackedFloat32Array()
	for j in COLLISION_CELLS + 1:
		var row := (start.y + j) * n + start.x
		data.append_array(heights.slice(row, row + COLLISION_CELLS + 1))
	# A height map has its points 1 m apart, so it's made small and scaled up evenly.
	for i in data.size():
		data[i] /= cell
	var shape := HeightMapShape3D.new()
	shape.map_width = COLLISION_CELLS + 1
	shape.map_depth = COLLISION_CELLS + 1
	shape.map_data = data
	var collider := CollisionShape3D.new()
	collider.shape = shape
	collider.scale = Vector3.ONE * cell
	var body := StaticBody3D.new()
	body.name = "Ground_%d_%d" % [tile.x, tile.y]
	body.collision_layer = GROUND_LAYER
	body.collision_mask = 0
	var middle := (Vector2(tile) + Vector2.ONE * (0.5 - tiles * 0.5)) * COLLISION_CELLS * cell
	body.position = Vector3(middle.x, 0.0, middle.y)
	body.add_child(collider)
	return body


## The ground of one piece, centred on it, using every `step`th height. The splat goes in CUSTOM0
## (layers 0-3) and CUSTOM1 (layers 4-7) as RGBA8: whole rows of the planes at step 1 (cheap on the
## loading thread); further apart (the far ground), each vertex takes the mean of a 3 x 3 spread of
## samples `step / 2` apart, so a road narrower than the far spacing still shows.
##
## `fine` (WaterSurfaces.ground_steps, for the far ground): cells that keep every second or every sample instead, so
## that water lies in its bed from afar too. Where one meets a coarser cell its edge follows the coarser line.
func ground_mesh(at: Vector2i, step: int, fine: PackedByteArray = PackedByteArray()) -> ArrayMesh:
	var n := samples()
	@warning_ignore("integer_division")
	var cells := piece_cells() / step
	var side := cells + 1
	var start := at * piece_cells()
	var spacing := cell * step
	var half := piece_size * 0.5
	var h := heights
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	vertices.resize(side * side)
	normals.resize(side * side)
	var custom: Array[PackedByteArray] = [_splat_plane(0, at, step, side), _splat_plane(1, at, step, side)]
	var shored := step == 1 and not shore.is_empty()
	if shored:
		custom.append(_rows_of(shore, at, side))
	var k := 0
	for j in side:
		var gj := start.y + j * step
		var row := gj * n
		var up := maxi(gj - 1, 0) * n
		var down := mini(gj + 1, n - 1) * n
		for i in side:
			var gi := start.x + i * step
			vertices[k] = Vector3(i * spacing - half, h[row + gi], j * spacing - half)
			normals[k] = Vector3(h[row + maxi(gi - 1, 0)] - h[row + mini(gi + 1, n - 1)], 2.0 * cell,
					h[up + gi] - h[down + gi]).normalized()
			k += 1
	var indices := PackedInt32Array()
	indices.resize(cells * cells * 6)
	var whole := pieces * cells   # cells along the map
	var finer: Array[Vector2i] = []
	k = 0
	for j in cells:
		for i in cells:
			if not fine.is_empty() and fine[(at.y * cells + j) * whole + at.x * cells + i] > 0:
				finer.append(Vector2i(i, j))
				continue
			var a := j * side + i
			var b := a + side
			indices[k] = a
			indices[k + 1] = a + 1
			indices[k + 2] = b
			indices[k + 3] = a + 1
			indices[k + 4] = b + 1
			indices[k + 5] = b
			k += 6
	if not finer.is_empty():
		indices.resize(k)
	_add_skirt(side, vertices, normals, custom, indices, finer)
	for each in finer:
		_add_fine_cell(at, step, each, fine, vertices, normals, custom, indices)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_CUSTOM0] = custom[0]
	arrays[Mesh.ARRAY_CUSTOM1] = custom[1]
	if shored:
		arrays[Mesh.ARRAY_CUSTOM2] = custom[2]
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			(Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			| (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
			| (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT if shored else 0))
	return mesh


## The piece's part of a plane of 4 bytes a sample.
func _rows_of(plane: PackedByteArray, at: Vector2i, side: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	var n := samples()
	var start := at * piece_cells()
	for j in side:
		var row := (start.y + j) * n + start.x
		bytes.append_array(plane.slice(row * 4, (row + side) * 4))
	return bytes


const SHORE_LOW := -2.0
const SHORE_HIGH := 6.0


## How far the ground stands above the water nearest to it, below 0 under it, as baked (within 2 cm, and no lower than SHORE_LOW).
## INF from SHORE_HIGH up, away from water and in a map without any. Cheap: for things made near the camera.
func above_water(x: float, z: float) -> float:
	if shore.is_empty():
		return INF
	var n := samples()
	var fx := clampf((x - corner().x) / cell, 0.0, n - 1.001)
	var fz := clampf((z - corner().y) / cell, 0.0, n - 1.001)
	var a := (int(fz) * n + int(fx)) * 4
	var low := lerpf(lerpf(shore[a], shore[a + 4], fx - int(fx)), lerpf(shore[a + n * 4], shore[a + n * 4 + 4], fx - int(fx)), fz - int(fz))
	return SHORE_LOW + low / 255.0 * (SHORE_HIGH - SHORE_LOW) if low < 254.5 else INF


## Splat plane `p` for the vertices of a piece's mesh (4 bytes a vertex, row after row); zeros if the
## map has no such plane.
func _splat_plane(p: int, at: Vector2i, step: int, side: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	if p >= splat.size() or splat[p].is_empty():
		bytes.resize(side * side * 4)
		return bytes
	var plane := splat[p]
	var n := samples()
	var start := at * piece_cells()
	if step == 1:
		return _rows_of(plane, at, side)
	bytes.resize(side * side * 4)
	@warning_ignore("integer_division")
	var spread := step / 2
	var k := 0
	for j in side:
		var gj := start.y + j * step
		for i in side:
			var gi := start.x + i * step
			var sum := PackedInt32Array([0, 0, 0, 0])
			var taps := 0
			for dz: int in [-spread, 0, spread]:
				var sz: int = gj + dz
				if sz < 0 or sz >= n:
					continue
				for dx: int in [-spread, 0, spread]:
					var sx: int = gi + dx
					if sx < 0 or sx >= n:
						continue
					var a := (sz * n + sx) * 4
					sum[0] += plane[a]
					sum[1] += plane[a + 1]
					sum[2] += plane[a + 2]
					sum[3] += plane[a + 3]
					taps += 1
			for c in 4:
				bytes[k + c] = roundi(float(sum[c]) / taps)
			k += 4
	return bytes


func _add_skirt(side: int, vertices: PackedVector3Array, normals: PackedVector3Array,
		custom: Array[PackedByteArray], indices: PackedInt32Array, finer: Array[Vector2i] = []) -> void:
	var edge := PackedInt32Array()   # once round the outside, clockwise seen from above
	for i in side - 1:
		edge.append(i)
	for j in side - 1:
		edge.append(j * side + side - 1)
	for i in side - 1:
		edge.append(side * side - 1 - i)
	for j in side - 1:
		edge.append((side - 1 - j) * side)
	var first := vertices.size()
	for v in edge:
		vertices.append(vertices[v] + Vector3.DOWN * SKIRT)
		normals.append(normals[v])
	for c in custom.size():
		var bytes: PackedByteArray = custom[c]
		var extra := PackedByteArray()
		extra.resize(edge.size() * 4)
		for e in edge.size():
			for b in 4:
				extra[e * 4 + b] = bytes[edge[e] * 4 + b]
		custom[c] = bytes + extra
	for e in edge.size():
		var f := (e + 1) % edge.size()
		if not finer.is_empty():   # a finer cell hangs its own (_add_fine_cell)
			@warning_ignore("integer_division")
			var cell_at := Vector2i(mini(edge[e] % side, edge[f] % side), mini(edge[e] / side, edge[f] / side)).clampi(0, side - 2)
			if cell_at in finer:
				continue
		indices.append_array([edge[e], first + e, edge[f], edge[f], first + e, first + f])


## One far cell at its finer step (`fine`), with points of its own, and a skirt where it lies on the piece's edge.
func _add_fine_cell(at: Vector2i, step: int, cell_at: Vector2i, fine: PackedByteArray, vertices: PackedVector3Array,
		normals: PackedVector3Array, custom: Array[PackedByteArray], indices: PackedInt32Array) -> void:
	var n := samples()
	@warning_ignore("integer_division")
	var cells := piece_cells() / step
	var whole := pieces * cells
	var here := at * cells + cell_at
	var every := int(fine[here.y * whole + here.x])   # samples between its points: 1 or 2
	@warning_ignore("integer_division")
	var count := step / every
	var start := here * step
	var half := piece_size * 0.5
	var first := vertices.size()
	var samples_at := PackedInt32Array()   # which sample each new point is, for its splat
	var next_to: Array[int] = []   # the step of the neighbour on each side: -x, +x, -z, +z
	for d: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var other := here + d
		var theirs := step
		if other.x < 0 or other.y < 0 or other.x >= whole or other.y >= whole:
			theirs = every
		elif fine[other.y * whole + other.x] > 0:
			theirs = fine[other.y * whole + other.x]
		next_to.append(theirs)
	for j in count + 1:
		for i in count + 1:
			var s := start + Vector2i(i, j) * every
			var h := heights[s.y * n + s.x]
			var along := 0
			var apart := every
			var way := 1
			if i == 0 or i == count:
				apart = maxi(apart, next_to[0 if i == 0 else 1])
				along = j * every
				way = n
			if (j == 0 or j == count) and apart == every:
				apart = maxi(apart, next_to[2 if j == 0 else 3])
				along = i * every
				way = 1
			if apart > every and along % apart != 0:
				var back := s.y * n + s.x - along % apart * way
				h = lerpf(heights[back], heights[back + apart * way], float(along % apart) / apart)
			vertices.append(Vector3((s.x - at.x * piece_cells()) * cell - half, h, (s.y - at.y * piece_cells()) * cell - half))
			var row := s.y * n
			normals.append(Vector3(heights[row + maxi(s.x - 1, 0)] - heights[row + mini(s.x + 1, n - 1)], 2.0 * cell,
					heights[maxi(s.y - 1, 0) * n + s.x] - heights[mini(s.y + 1, n - 1) * n + s.x]).normalized())
			samples_at.append(row + s.x)
	var side := count + 1
	for j in count:
		for i in count:
			var a := first + j * side + i
			indices.append_array([a, a + 1, a + side, a + 1, a + side + 1, a + side])
	for e in 4:   # clockwise seen from above, as _add_skirt
		if [cell_at.y == 0, cell_at.x == cells - 1, cell_at.y == cells - 1, cell_at.x == 0][e]:
			var below := vertices.size()
			for i in side:
				var v: int = first + [i, i * side + side - 1, side * side - 1 - i, (side - 1 - i) * side][e]
				vertices.append(vertices[v] + Vector3.DOWN * SKIRT)
				normals.append(normals[v])
				samples_at.append(samples_at[v - first])
				if i > 0:
					var u: int = first + [i - 1, i * side - 1, side * side - i, (side - i) * side][e]
					indices.append_array([u, below + i - 1, v, v, below + i - 1, below + i])
	for p in custom.size():
		var more := PackedByteArray()
		if p < splat.size() and not splat[p].is_empty():
			var plane := splat[p]
			for s in samples_at:
				more.append_array(plane.slice(s * 4, s * 4 + 4))
		else:
			more.resize(samples_at.size() * 4)
		custom[p] = custom[p] + more
