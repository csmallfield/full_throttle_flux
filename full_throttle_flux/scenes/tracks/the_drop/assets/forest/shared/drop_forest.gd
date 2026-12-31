@tool
class_name DropForest
extends Node3D
## Draws The Drop's trees and rocks: MultiMeshes by square, one for each look and shadow of each kind. The shaders change every tree by
## its own distance and size; the visibility ranges here only keep squares out that can't show anything.
## The looks from close by go by small squares, so few triangles are worked out for nothing. The far look and shadow go by large ones:
## they are most of what is in view, and small squares would cost thousands of draw calls. Trees no race camera comes near, or that the
## road's walls hide from all of them, have only the last two looks, and those further away only the flat one (DropForestMap).
## No collision, nothing per frame. The places are baked (DropForestMap): nothing is worked out in the game. The instances are the
## rendering server's own, without nodes: there are thousands, and nodes would take most of the loading time.

@export var map: DropForestMap
## How far the changes of version lie, and where distant trees stop casting, at each of the game's quality settings.
## Low FX brings the versions closer. Shadows of distant trees end at shadows_m on Low and High (further on nobody could tell them
## apart in pictures, and they cost 0.8 ms); on Ultra they go as far as each tree says.
@export var low_versions := 0.7
@export var shadows_m := 380.0

@export_group("Test stand")
@export var chunk_m := 96.0
## Trees further away than this aren't drawn at all (0: no end). For plant() only.
@export var far_end := 0.0

var trees := 0
var rocks := 0
var chunks := 0
var build_ms := 0.0

var _versions := 1.0
var _shadows_m := 0.0      ## 0: as each tree says
## Everything drawn: [instance, multimesh, kind, look (-1 - k: shadow k), sort, reach, largest scale]
var _drawn: Array[Array] = []
var _materials: Dictionary[Vector3i, ShaderMaterial] = {}


func _ready() -> void:
	if map == null:
		return
	var started := Time.get_ticks_usec()
	if not Engine.is_editor_hint():
		_read_quality()
		get_node("/root/Settings").changed.connect(_on_setting)
	for kind in map.kinds.size():
		_grow(kind)
	_set_ranges()
	build_ms = (Time.get_ticks_usec() - started) / 1000.0
	print("DropForest: %d trees and %d rocks in %d squares, %.0f ms" % [trees, rocks, _drawn.size(), build_ms])


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		for each in _drawn:
			RenderingServer.instance_set_visible(each[0], is_visible_in_tree())
	elif what == NOTIFICATION_PREDELETE:
		for each in _drawn:
			RenderingServer.free_rid(each[0])
			RenderingServer.free_rid(each[1])
		_drawn.clear()


func _grow(kind: int) -> void:
	var tree := map.kinds[kind]
	var buffer := map.buffers[kind]
	if kind < map.tree_kinds:
		trees += map.count(kind)
	else:
		rocks += map.count(kind)
	var last := tree.looks.size() - 1
	var last_shadow := tree.shadows.size() - 1
	var squares := map.small[kind]
	var boxes := map.small_boxes[kind]
	for k in range(0, squares.size(), 3):
		@warning_ignore("integer_division")
		var box := DropForestMap.box_at(boxes, k / 3)
		@warning_ignore("integer_division")
		var largest := boxes[k / 3 * 7 + 6]
		var sort := squares[k + 2]
		var part := buffer.slice(squares[k] * 16, (squares[k] + squares[k + 1]) * 16)
		for i in range(0 if sort == DropForestMap.NEAR else last - 1, last):
			_show(tree.looks[i], part, box, kind, i, sort, largest)
		if sort == DropForestMap.NEAR and last_shadow > 0:
			for i in last_shadow:
				_show(tree.shadows[i], part, box, kind, -1 - i, sort, largest)
		else:
			_show(tree.shadows[last_shadow], part, box, kind, -1 - last_shadow, sort, largest)
		chunks += 1
	squares = map.large[kind]
	boxes = map.large_boxes[kind]
	for k in range(0, squares.size(), 4):
		@warning_ignore("integer_division")
		var box := DropForestMap.box_at(boxes, k / 4)
		@warning_ignore("integer_division")
		var largest := boxes[k / 4 * 7 + 6]
		var first := squares[k] * 16
		var near := first + squares[k + 2] * 16
		var deep := near + squares[k + 3] * 16
		var end := first + squares[k + 1] * 16
		if deep > first:
			_show(tree.looks[last], buffer.slice(first, deep), box, kind, last, DropForestMap.NEAR, largest)
		if near > first and last_shadow > 0:
			_show(tree.shadows[last_shadow], buffer.slice(first, near), box, kind, -1 - last_shadow, DropForestMap.NEAR, largest)
		if end > deep:
			_show(tree.looks[last], buffer.slice(deep, end), box, kind, last, DropForestMap.FAR, largest)
			if tree.shadow_ends[last_shadow] > 400.0:
				_show(tree.shadows[last_shadow], buffer.slice(deep, end), box, kind, -1 - last_shadow, DropForestMap.FAR, largest)


func _show(mesh: Mesh, data: PackedFloat32Array, box: AABB, kind: int, look: int, sort: int, largest: float) -> void:
	var many := RenderingServer.multimesh_create()
	@warning_ignore("integer_division")
	RenderingServer.multimesh_allocate_data(many, data.size() / 16, RenderingServer.MULTIMESH_TRANSFORM_3D, false, true)
	RenderingServer.multimesh_set_mesh(many, mesh.get_rid())
	RenderingServer.multimesh_set_buffer(many, data)
	RenderingServer.multimesh_set_custom_aabb(many, box)
	var one := RenderingServer.instance_create2(many, get_world_3d().scenario)
	RenderingServer.instance_set_custom_aabb(one, box)
	RenderingServer.instance_set_visible(one, is_visible_in_tree())
	RenderingServer.instance_geometry_set_flag(one, RenderingServer.INSTANCE_FLAG_USE_BAKED_LIGHT, false)
	RenderingServer.instance_geometry_set_cast_shadows_setting(one, RenderingServer.SHADOW_CASTING_SETTING_SHADOWS_ONLY if look < 0 else RenderingServer.SHADOW_CASTING_SETTING_OFF)
	var key := Vector3i(kind, look, sort)
	if not _materials.has(key):
		_materials[key] = mesh.surface_get_material(0).duplicate()
	RenderingServer.instance_geometry_set_material_override(one, _materials[key].get_rid())
	_drawn.append([one, many, kind, look, sort, box.size.length() * 0.5, largest])


## Metres between which a look (or shadow: -1 - k) shows, for a tree of full size. The same sum for its shader and for its squares.
func _band(tree: DropTree, look: int, sort: int) -> Vector2:
	if look >= 0:
		return Vector2(tree.ends[look - 1] * _versions if look > 0 and (sort == DropForestMap.NEAR or (sort == DropForestMap.DEEP and look == tree.looks.size() - 1)) else 0.0,
				tree.ends[look] * _versions if look < tree.ends.size() else tree.end)
	var k := -1 - look
	return Vector2(tree.shadow_ends[k - 1] * _versions if k > 0 and sort == DropForestMap.NEAR else 0.0, tree.shadow_ends[k] * (_versions if k < tree.shadow_ends.size() - 1 else 1.0))


## Ranges are measured to a box's middle, so each is widened by how far a tree can stand from it.
func _set_ranges() -> void:
	for each in _drawn:
		var tree := map.kinds[each[2]]
		var look: int = each[3]
		var band := _band(tree, look, each[4])
		var reach: float = each[5]
		# a small tree changes nearer (td_share), a large rock further away (td_rock.gdshader)
		var least := 0.5 if int(each[2]) < map.tree_kinds else 0.4
		var most := clampf(each[6], least, 1.0 if int(each[2]) < map.tree_kinds else 2.0)
		var last := look == tree.looks.size() - 1 or look == -tree.shadows.size()
		var from := maxf(band.x * least - tree.slack - reach, 0.0) if band.x > 0.0 else 0.0
		var to := band.y * (1.0 if last else most) + tree.slack if band.y > 0.0 else 0.0
		if look == -tree.shadows.size() and _shadows_m > 0.0:
			to = minf(to, _shadows_m)
		RenderingServer.instance_geometry_set_visibility_range(each[0], from, to + reach if to > 0.0 else 0.0, 0.0, 0.0, RenderingServer.VISIBILITY_RANGE_FADE_DISABLED)
	for key in _materials:
		var tree := map.kinds[key.x]
		var band := _band(tree, key.y, key.z)
		_materials[key].set_shader_parameter(&"lod_from", band.x)
		# the last look and shadow have no version to hand on to
		var last := key.y == tree.looks.size() - 1 or key.y == -tree.shadows.size()
		_materials[key].set_shader_parameter(&"lod_to", 0.0 if last else band.y)


func _read_quality() -> void:
	var graphics := get_node("/root/GraphicsSettings")
	_versions = low_versions if FxSettings.active().quality in [FxSettings.Quality.LOW, FxSettings.Quality.OFF] else 1.0
	_shadows_m = shadows_m if graphics.shadows < 2 else 0.0      # Ultra: all of them


func _on_setting(key: String, _value: Variant) -> void:
	if key in ["graphics/fx", "graphics/shadows"]:
		_take_quality.call_deferred()      # after GraphicsSettings has taken it


func _take_quality() -> void:
	_read_quality()
	_set_ranges()


## Whether a tree stands between two points: through its outline at least `share` of the way in to the trunk's side. For tower_view.gd.
func blocks(from: Vector3, to: Vector3, share: float) -> bool:
	var flat := Vector2(to.x - from.x, to.z - from.z)
	var long := flat.length()
	var way := flat / long
	for kind in map.tree_kinds:
		var tree := map.kinds[kind]
		var buffer := map.buffers[kind]
		var squares := map.large[kind]           # these hold every tree, the small ones only those near the road
		for k in range(0, squares.size(), 4):
			@warning_ignore("integer_division")
			if not DropForestMap.box_at(map.large_boxes[kind], k / 4).intersects_segment(from, to):
				continue
			for i in range(squares[k] * 16, (squares[k] + squares[k + 1]) * 16, 16):
				var at := Vector2(buffer[i + 3] - from.x, buffer[i + 11] - from.z)
				var along := at.dot(way)
				if along < 1.0 or along > long:
					continue
				var off := absf(at.cross(way))
				var s := buffer[i + 5]
				if off > tree.radius * s:
					continue
				var high := (lerpf(from.y, to.y, along / long) - buffer[i + 7]) / (tree.height * s)
				if high >= 0.0 and high < 1.0 and off < map.outlines[kind][int(high * 16.0)] * s * share:
					return true
	return false


# --- the test stand (tools/the_drop/trees/test_trees.gd) ------------------------------------------------------------------

## places: where each tree stands (uniform scale and a turn about y). snow: added to the materials' snow_amount, one a tree or
## empty (0).
func plant(tree: DropTree, places: Array[Transform3D], snow := PackedFloat32Array()) -> void:
	var by_chunk: Dictionary[Vector2i, PackedInt32Array] = {}
	for i in places.size():
		var key := Vector2i(floori(places[i].origin.x / chunk_m), floori(places[i].origin.z / chunk_m))
		if not by_chunk.has(key):
			by_chunk[key] = PackedInt32Array()
		by_chunk[key].append(i)
	for key in by_chunk:
		var members := by_chunk[key]
		var middle := Vector3.ZERO
		for i in members:
			middle += places[i].origin
		middle /= members.size()
		var box := AABB(places[members[0]].origin - middle, Vector3.ZERO)
		var data := PackedFloat32Array()
		data.resize(members.size() * 16)
		for k in members.size():
			var t := places[members[k]]
			var at := t.origin - middle
			var s := t.basis.y.length()
			box = box.expand(at + Vector3(-tree.radius, -1.0, -tree.radius) * s).expand(at + Vector3(tree.radius, tree.height, tree.radius) * s)
			var row := [t.basis.x.x, t.basis.y.x, t.basis.z.x, at.x, t.basis.x.y, t.basis.y.y, t.basis.z.y, at.y, t.basis.x.z, t.basis.y.z, t.basis.z.z, at.z,
					snow[members[k]] if not snow.is_empty() else 0.0, 0.0, 0.0, 0.0]
			for j in 16:
				data[k * 16 + j] = row[j]
		# ranges are measured to the box's middle, so each is widened by how far a tree can stand from it
		var reach := box.size.length() * 0.5
		for i in tree.looks.size():
			var band := tree.band(i)
			_add(tree.looks[i], data, middle, box, maxf(band.x - reach, 0.0), band.y + reach if band.y > 0.0 else far_end, false)
		for i in tree.shadows.size():
			_add(tree.shadows[i], data, middle, box, maxf(tree.shadow_ends[i - 1] - tree.slack - reach, 0.0) if i > 0 else 0.0, tree.shadow_ends[i] + tree.slack + reach, true)
		chunks += 1
	trees += places.size()


func _add(mesh: Mesh, data: PackedFloat32Array, middle: Vector3, box: AABB, from: float, to: float, casts: bool) -> void:
	var look := _node(mesh, data, middle, box, casts)
	look.visibility_range_begin = from
	look.visibility_range_end = to


func _node(mesh: Mesh, data: PackedFloat32Array, middle: Vector3, box: AABB, casts: bool) -> MultiMeshInstance3D:
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.use_custom_data = true
	many.mesh = mesh
	@warning_ignore("integer_division")
	many.instance_count = data.size() / 16
	many.buffer = data
	many.custom_aabb = box
	var look := MultiMeshInstance3D.new()
	look.multimesh = many
	look.position = middle
	look.custom_aabb = box
	look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if casts else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	look.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(look, false, Node.INTERNAL_MODE_DISABLED)
	return look
