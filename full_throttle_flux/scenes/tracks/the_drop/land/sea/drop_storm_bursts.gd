extends "res://addons/worldbuilder/water/sea_bursts.gd"
## Spray where a storm's waves beat on The Drop's cliffs and on the wall of its low road. As the world builder's, but seen from a few
## hundred metres up: more places at a time, further off, and larger. Places at the road get three times the spray.

const PLACES := 160
const BITS := 6000
const FAR_M := 850.0
const LARGER := 2.3
const AT_ROAD := 14.0      ## Only the places at the road's wall can throw it up higher than this (config "storm_sea", wall_burst_m).
const AGAIN_M := 40.0       ## The camera moves this far before they're picked again.


func _init(steep: PackedVector4Array) -> void:
	super(steep)
	amount = BITS
	lifetime = 5.0
	(material_override as ShaderMaterial).set_shader_parameter(&"larger", LARGER)
	custom_aabb = AABB(Vector3.ONE * -FAR_M * 1.1, Vector3.ONE * FAR_M * 2.2)
	visibility_aabb = custom_aabb
	_image = Image.create_empty(PLACES, 1, false, Image.FORMAT_RGBAF)
	_texture = ImageTexture.create_from_image(_image)
	move.set_shader_parameter(&"steep_tex", _texture)


func follow(waves: SeaWaves, eye: Vector3, _spray_m: float, runs: bool) -> void:
	var at := Vector2(eye.x, eye.z)
	if at.distance_squared_to(_picked_at) > AGAIN_M * AGAIN_M:
		_pick(at, FAR_M)
	visible = _picked > 0
	if not visible:
		return
	global_position = eye
	waves.push_time(move)
	move.set_shader_parameter(&"pace", float(runs))
	move.set_shader_parameter(&"sea_level", waves.level)
	var blow := (9.0 + 5.5 * waves.strength()) * 0.6
	var look := material_override as ShaderMaterial
	move.set_shader_parameter(&"blow", blow)
	look.set_shader_parameter(&"blow", blow)
	look.set_shader_parameter(&"sea_way", waves.foam_way().normalized())


func _pick(at: Vector2, reach: float) -> void:
	_picked_at = at
	var near: Array[Vector2] = []       # how far off, and which
	for k in _steep.size():
		var off := Vector2(_steep[k].x, _steep[k].y).distance_to(at)
		if off < reach and _steep[k].w > 0.8:
			for again in 3 if _steep[k].w > AT_ROAD else 1:
				near.append(Vector2(off, k))
	near.sort()
	# every other one and so on, so that they reach as far as there's shore in sight
	_picked = mini(near.size(), PLACES)
	for k in _picked:
		@warning_ignore("integer_division")
		var each := _steep[int(near[k * near.size() / _picked].y)]
		_image.set_pixel(k, 0, Color(each.x, each.y, each.z, each.w))
	if _picked > 0:
		_texture.update(_image)
	move.set_shader_parameter(&"steep_count", _picked)
