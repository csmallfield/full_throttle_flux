extends GPUParticles3D
## The spray thrown up where the coast's waves beat on rocks and headlands. `find_steep` lists the places once for a map; `follow` gives the graphics
## card those near the camera, and sea_burst_move.gdshader throws water up there as each wave arrives. None on gentle beaches, nor in a light wind.

const SeaWaves := preload("res://addons/worldbuilder/water/sea_waves.gd")
const WetMap := preload("res://addons/worldbuilder/water/wet_map.gd")
const MOVE := preload("res://addons/worldbuilder/water/sea_burst_move.gdshader")
const LOOK := preload("res://addons/worldbuilder/water/sea_spray.gdshader")
const MOST := 1700          ## More, and larger ones, cost up to 1 ms while they're in the picture.
const REACH_M := 170.0       ## Steep places further off than this get none, at QualityPreset.water_spray_m = 120.
const NEAR := 48             ## At most so many places at a time.
const STEP_M := 12.0         ## The camera moves this far before they're picked again.
const HITS_S := 0.7          ## As in sea_burst_move.gdshader: how long a wave goes on throwing water up.
const OFF_M := 8.0           ## How steep a shore is, is measured so far out and so far in.

var move := ShaderMaterial.new()

var _steep: PackedVector4Array
var _picked_at := Vector2.INF
var _picked_reach: float = 0.0
var _picked: int = 0
var _near := PackedVector4Array()    # the places picked, and which wave hit each last
var _hit := PackedInt32Array()
var _next: int = 0
var _image := Image.create_empty(NEAR, 1, false, Image.FORMAT_RGBAF)
var _texture: ImageTexture


func _init(steep: PackedVector4Array) -> void:
	name = "SeaBursts"
	_steep = steep
	amount = MOST
	lifetime = 4.0
	fixed_fps = 0
	interpolate = false
	local_coords = false
	use_fixed_seed = true
	transform_align = GPUParticles3D.TRANSFORM_ALIGN_DISABLED
	move.shader = MOVE
	process_material = move
	draw_pass_1 = QuadMesh.new()
	(draw_pass_1 as QuadMesh).size = Vector2(2.0, 2.0)
	var look := ShaderMaterial.new()
	look.shader = LOOK
	look.set_shader_parameter(&"larger", 1.4)
	material_override = look
	custom_aabb = AABB(Vector3.ONE * -400.0, Vector3.ONE * 800.0)
	visibility_aabb = custom_aabb
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_texture = ImageTexture.create_from_image(_image)
	move.set_shader_parameter(&"steep_tex", _texture)
	hide()


## The shore's steep places: x, z, the way ashore as an angle, and how high a wave they can throw up, metres. Any thread.
static func find_steep(map: StreamedMap, waves: SeaWaves) -> PackedVector4Array:
	var out := PackedVector4Array()
	var water := map.water
	for j in range(2, water.side - 2):
		for i in range(2, water.side - 2):
			var xz := water.corner + Vector2(i, j) * water.step
			if water.arrive[j * water.side + i] <= 0.0 or water.arrive[j * water.side + i] > 1.2:
				continue
			var place := waves.place_at(xz)
			var way := Vector2(place.z, place.w)
			if place.x <= 0.0 or way.length() < 0.5:
				continue
			way = way.normalized()
			var off := waves.place_at(xz - way * OFF_M).x
			var land := map.height_at(xz.x + way.x * OFF_M, xz.y + way.y * OFF_M) - waves.level
			if off < 1.5 or land < 1.2:
				continue
			out.append(Vector4(xz.x, xz.y, way.angle(), minf(off * 1.4, 7.0) * smoothstep(2.5, 5.0, off + land)))
	return out


## `spray_m`: WaterDrawn's. `runs`: the sea's clock does.
func follow(waves: SeaWaves, eye: Vector3, spray_m: float, runs: bool) -> void:
	var reach := REACH_M * minf(spray_m / 120.0, 1.2) if waves.surf() > 0.05 else 0.0
	var at := Vector2(eye.x, eye.z)
	if at.distance_squared_to(_picked_at) > STEP_M * STEP_M or reach != _picked_reach:
		_pick(at, reach)
	visible = _picked > 0
	if not visible:
		return
	global_position = eye
	waves.push_time(move)
	move.set_shader_parameter(&"pace", float(runs))
	move.set_shader_parameter(&"sea_level", waves.level)
	var blow := (9.0 + 5.5 * waves.strength()) * 0.6      # in the lee of the rock
	move.set_shader_parameter(&"blow", blow)
	(material_override as ShaderMaterial).set_shader_parameter(&"blow", blow)
	(material_override as ShaderMaterial).set_shader_parameter(&"sea_way", waves.foam_way().normalized())


func _pick(at: Vector2, reach: float) -> void:
	_picked_at = at
	_picked_reach = reach
	var near := PackedInt32Array()
	for k in _steep.size():
		if absf(_steep[k].x - at.x) < reach and absf(_steep[k].y - at.y) < reach and _steep[k].w > 0.8:
			near.append(k)
	_picked = mini(near.size(), NEAR)
	_near.resize(_picked)
	_hit.resize(_picked)
	_hit.fill(-1)
	for k in _picked:
		@warning_ignore("integer_division")
		var each := _steep[near[k * near.size() / _picked]]
		_near[k] = each
		_image.set_pixel(k, 0, Color(each.x, each.y, each.z, each.w))
	if _picked > 0:
		_texture.update(_image)
	move.set_shader_parameter(&"steep_count", _picked)


## Wets the rocks where a wave has just hit them: first its face, then in patches where the water comes down again. Each frame a few places, so
## that each has its turn within HITS_S. Once for every wave.
func splash(waves: SeaWaves, wet: WetMap) -> void:
	for again in mini(ceili(_picked / 16.0), _picked):
		_next = (_next + 1) % _picked
		var each := _near[_next]
		var hit := waves.hit_at(Vector2(each.x, each.y))
		var tall := minf(hit.y, each.w)
		if hit.x > HITS_S or int(hit.z) == _hit[_next]:
			continue
		_hit[_next] = int(hit.z)
		if tall < 1.0:
			continue
		var way := Vector2.from_angle(each.z)
		var much := smoothstep(1.0, 2.5, tall)
		var face := Vector3(each.x + way.x * 1.5, waves.level, each.y + way.y * 1.5)
		wet.wet(face, 1.5 + 0.8 * tall, much, 0.6 + 0.9 * tall, 0.7, 0.2)
		var down := face + Vector3(way.x, 0.0, way.y) * (1.0 + 0.7 * tall)
		wet.wet(down, 1.5 + 1.1 * tall, much, 1.0 + 1.6 * tall, 1.3, 1.1)
