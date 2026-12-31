class_name DropForest
extends Node3D
## Draws many DropTrees: square chunks of MultiMeshes, one for each look and shadow of each kind. The shaders change every
## tree by its own distance; the visibility ranges here only keep chunks out that can't show anything.
## No collision, nothing per frame. Phase 5 calls plant() for each kind while the track loads.

@export var chunk_m := 96.0
## Trees further away than this aren't drawn at all (0: no end).
@export var far_end := 0.0

var trees := 0
var chunks := 0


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
	look.visibility_range_begin = from
	look.visibility_range_end = to
	look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if casts else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	look.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(look, false, Node.INTERNAL_MODE_DISABLED)
