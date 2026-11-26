@tool
extends Node3D
class_name PrototypeScatter
## Draws many placements of a few prototype scenes as MultiMeshes.
##
## Each placement is a prototype index and a transform (which may stretch the
## prototype to fit). Every MeshInstance3D inside a prototype scene becomes a
## MultiMesh per chunk, so a detailed prototype made of several meshes still
## costs one draw call per mesh per chunk. Hidden nodes (a hidden Greybox) are
## skipped; lights inside prototypes are ignored, since one light per block
## would be far too many.
##
## The MultiMeshes are built at load (and in the editor) and never saved.

@export var prototypes: Array[PackedScene] = []:
	set(v):
		prototypes = v
		_queue()
@export var instance_proto := PackedInt32Array()
@export var instance_xforms: Array[Transform3D] = []
## Placements are bucketed into square chunks of this size for culling.
@export var chunk_size := 600.0:
	set(v):
		chunk_size = maxf(v, 50.0)
		_queue()
@export var cast_shadows := false:
	set(v):
		cast_shadows = v
		_queue()
## Tick to rebuild after editing a prototype scene.
@export var rebuild := false:
	set(v):
		_queue()

var _built: Array[Node] = []
var _pending := false

func _ready() -> void:
	_build()

func _queue() -> void:
	if is_inside_tree() and not _pending:
		_pending = true
		_build.call_deferred()

func _build() -> void:
	_pending = false
	for n in _built:
		if is_instance_valid(n):
			n.queue_free()
	_built.clear()
	var parts := []
	for p in prototypes:
		var arr := []
		if p:
			var inst := p.instantiate()
			for c in inst.get_children():
				_parts(c, Transform3D.IDENTITY, arr)
			inst.free()
		parts.append(arr)
	var buckets := {}
	for i in mini(instance_xforms.size(), instance_proto.size()):
		var pi := instance_proto[i]
		if pi < 0 or pi >= parts.size():
			continue
		var o := instance_xforms[i].origin
		var key := Vector3i(floori(o.x / chunk_size), pi, floori(o.z / chunk_size))
		if not buckets.has(key):
			buckets[key] = []
		buckets[key].append(instance_xforms[i])
	for key: Vector3i in buckets:
		var xs: Array = buckets[key]
		for part in parts[key.y]:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = part.mesh
			mm.instance_count = xs.size()
			for j in xs.size():
				mm.set_instance_transform(j, (xs[j] as Transform3D) * (part.xf as Transform3D))
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "Chunk_%d_%d_P%d" % [key.x, key.z, key.y]
			mmi.multimesh = mm
			mmi.material_override = part.material
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows and part.shadow \
					else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mmi, false, Node.INTERNAL_MODE_BACK)
			_built.append(mmi)

func _parts(n: Node, parent_xf: Transform3D, arr: Array) -> void:
	if n is Node3D and not (n as Node3D).visible:
		return
	var xf := parent_xf * (n as Node3D).transform if n is Node3D else parent_xf
	if n is MeshInstance3D and (n as MeshInstance3D).mesh:
		var mi := n as MeshInstance3D
		arr.append({"mesh": mi.mesh, "xf": xf, "material": mi.material_override,
			"shadow": mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF})
	for c in n.get_children():
		_parts(c, xf, arr)

## Placements for the art pass exporter: [{id, scene, xf}].
func export_instances() -> Array:
	var out := []
	for i in mini(instance_xforms.size(), instance_proto.size()):
		var pi := instance_proto[i]
		if pi < 0 or pi >= prototypes.size() or prototypes[pi] == null:
			continue
		var scene := prototypes[pi].resource_path
		out.append({"id": "%s_%04d" % [scene.get_file().get_basename(), i], "scene": scene,
			"xf": global_transform * instance_xforms[i]})
	return out
