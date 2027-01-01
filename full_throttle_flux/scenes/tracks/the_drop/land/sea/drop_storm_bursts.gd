extends Node3D
## Spray where a storm's waves beat on The Drop's cliffs and on the wall of its low road. All places are there from the start, each with SLOTS
## cards, and the shader works out the rest from the sea's clock: drop_storm_burst.gdshader says how. No particles, and nothing to do each frame.
## Places close together are one patch: see-through things are drawn from back to front patch by patch, and those out of sight aren't drawn.

const SeaWaves := preload("res://addons/worldbuilder/water/sea_waves.gd")
const LOOK := "res://scenes/tracks/the_drop/land/sea/drop_storm_burst.gdshader"      # loaded only when there's a storm
const SPLASH := "res://scenes/tracks/the_drop/land/sea/drop_splash.png"
const SLOTS := 5           ## As in the shader.
const PATCH_M := 180.0
const ROOM_M := 45.0       ## How far spray gets from where it's thrown up.

var look := ShaderMaterial.new()


func _init(steep: PackedVector4Array, wall_tops: PackedFloat32Array, level: float) -> void:
	name = "Bursts"
	look.shader = load(LOOK)
	look.set_shader_parameter(&"splash_tex", load(SPLASH))
	# At the road's wall water goes up a second time, half a wave later, where what it threw back meets the next one. So whenever somebody drives
	# past there's a fresh burst in front of them: one alone would leave gaps of four seconds, and the whole curve takes less than two.
	var patches: Dictionary[Vector2i, Array] = {}      # of which place, and how much later as a share of a wave
	for k in steep.size():
		var wall := wall_tops[k] > 0.0
		var patch := Vector2i(1 << 20, 0) if wall else Vector2i((Vector2(steep[k].x, steep[k].y) / PATCH_M).floor())
		var places: Array = patches.get_or_add(patch, [])
		places.append(Vector2(k, 0.0))
		if wall:
			places.append(Vector2(k, 0.5))
	var card := QuadMesh.new()
	card.size = Vector2.ONE
	for places: Array in patches.values():
		_add(places, steep, wall_tops, level, card)


func _add(places: Array, steep: PackedVector4Array, wall_tops: PackedFloat32Array, level: float, card: Mesh) -> void:
	var box := AABB(Vector3(steep[int(places[0].x)].x, level, steep[int(places[0].x)].y), Vector3.ZERO)
	for place: Vector2 in places:
		box = box.expand(Vector3(steep[int(place.x)].x, level, steep[int(place.x)].y))
	var middle := box.get_center()
	box.position -= middle
	var all := MultiMesh.new()
	all.transform_format = MultiMesh.TRANSFORM_3D
	all.use_custom_data = true
	all.mesh = card
	all.instance_count = places.size() * SLOTS
	for n in places.size():
		var place := steep[int(places[n].x)]
		for slot in SLOTS:
			all.set_instance_transform(n * SLOTS + slot, Transform3D(Basis.IDENTITY, Vector3(place.x, level, place.y) - middle))
			all.set_instance_custom_data(n * SLOTS + slot, Color(place.z, place.w, places[n].y, wall_tops[int(places[n].x)]))
	var patch := MultiMeshInstance3D.new()
	patch.multimesh = all
	patch.material_override = look
	patch.position = middle
	patch.custom_aabb = box.grow(ROOM_M)
	patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	patch.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	patch.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(patch)


func follow(waves: SeaWaves) -> void:
	waves.push_time(look)
	look.set_shader_parameter(&"blow", (9.0 + 5.5 * waves.strength()) * 0.55)      # in the lee of the rock
