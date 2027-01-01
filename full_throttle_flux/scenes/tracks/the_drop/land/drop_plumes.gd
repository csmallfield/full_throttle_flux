@tool
extends Node3D
## Snow that a storm blows off The Drop's ridges, cliffs and treetops, in step with its gusts. Places are made ahead (make_plumes.py), each is one
## card along the wind, and drop_plumes.gdshader works out the rest. No particles. land/sea/drop_storm.gd makes one and frees it with the storm.
## Places close together are one patch, so that those out of sight aren't drawn and the nearer ones are drawn over the further.

const MAP := "res://scenes/tracks/the_drop/land/drop_plumes.tres"
const LOOK := "res://scenes/tracks/the_drop/land/drop_plumes.gdshader"
const SNOW := "res://scenes/tracks/the_drop/weather/drop_veils.res"
const PATCH_M: Array[float] = [900.0, 260.0, 160.0]         ## For each kind.
const ROUND := 12.0          ## The snow's pattern is carried along this fast at least, m/s.

var look := ShaderMaterial.new()
var _blown := Vector3.ZERO


func _init() -> void:
	name = "Plumes"
	look.shader = load(LOOK)
	look.set_shader_parameter(&"air_snow", load(SNOW))
	var map: Resource = load(MAP)
	var places: PackedVector4Array = map.places
	var kinds: PackedByteArray = map.kinds
	var patches: Dictionary[Vector3i, PackedInt32Array] = {}
	for k in places.size():
		var at := Vector2(places[k].x, places[k].z) / PATCH_M[kinds[k]]
		var patch := Vector3i(floori(at.x), floori(at.y), kinds[k])
		var those: PackedInt32Array = patches.get(patch, PackedInt32Array())
		those.append(k)
		patches[patch] = those
	var card := QuadMesh.new()
	card.size = Vector2.ONE
	card.subdivide_width = 7           # it widens along its way
	for patch in patches:
		_add(patches[patch], places, kinds, card)


func _add(those: PackedInt32Array, places: PackedVector4Array, kinds: PackedByteArray, card: Mesh) -> void:
	var box := AABB(_at(places[those[0]]), Vector3.ZERO)
	var longest := 0.0
	for k in those:
		box = box.expand(_at(places[k]))
		longest = maxf(longest, places[k].w)
	var middle := box.get_center()
	box.position -= middle
	var all := MultiMesh.new()
	all.transform_format = MultiMesh.TRANSFORM_3D
	all.use_custom_data = true
	all.mesh = card
	all.instance_count = those.size()
	for n in those.size():
		var place := places[those[n]]
		all.set_instance_transform(n, Transform3D(Basis.IDENTITY, _at(place) - middle))
		all.set_instance_custom_data(n, Color(place.w, kinds[those[n]], fposmod(place.x * 0.137 + place.z * 0.071, 1.0), 0.0))
	var patch := MultiMeshInstance3D.new()
	patch.multimesh = all
	patch.material_override = look
	patch.position = middle
	patch.custom_aabb = box.grow(longest * 1.2)
	patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	patch.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	patch.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(patch)


static func _at(place: Vector4) -> Vector3:
	return Vector3(place.x, place.y, place.z)


## Each frame. The wind is the same all the time, as for the falling snow: a gust only brings more.
func follow(state: EnvironmentState, delta: float) -> void:
	if state == null:
		return
	var wind := state.wind_direction * maxf(state.wind_speed, ROUND)
	_blown += Vector3(wind.x, -0.6, wind.y) * delta
	look.set_shader_parameter(&"blown", _blown)
	look.set_shader_parameter(&"wind_way", state.wind_direction)
	look.set_shader_parameter(&"gust", state.gust)
