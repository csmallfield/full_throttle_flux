extends GPUParticles3D
## The spray the wind tears off the open sea's crests where they break, and the mist behind the largest. The graphics card does all of it:
## sea_spray_move.gdshader reads where the sea breaks now from SeaTiles' picture, so there's no spray anywhere else. WaterDrawn makes one
## and calls `follow` each frame.

const SeaWaves := preload("res://addons/worldbuilder/water/sea_waves.gd")
const SeaTiles := preload("res://addons/worldbuilder/water/sea_tiles.gd")
const MOVE := preload("res://addons/worldbuilder/water/sea_spray_move.gdshader")
const LOOK := preload("res://addons/worldbuilder/water/sea_spray.gdshader")
const MOST := 5000
const REACH_M := 400.0       ## As far as it's drawn at QualityPreset.water_spray_m = 120, the high preset's.

var move := ShaderMaterial.new()
var reach_most_m: float = REACH_M     ## (Full Throttle Flux) Instead of REACH_M, for a sea that's watched from high up. Up to 1,800.


func _init() -> void:
	name = "SeaSpray"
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
	material_override = look
	custom_aabb = AABB(Vector3.ONE * -600.0, Vector3.ONE * 1200.0)
	visibility_aabb = custom_aabb
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	hide()


## `spray_m`: WaterDrawn's. `runs`: the sea's clock does.
func follow(waves: SeaWaves, tiles: SeaTiles, eye: Vector3, spray_m: float, runs: bool) -> void:
	var much := waves.spray() if spray_m > 0.0 else 0.0
	visible = much > 0.01
	if not visible:
		return
	global_position = eye
	waves.push_time(move)
	tiles.push(move)
	move.set_shader_parameter(&"eye", eye)
	move.set_shader_parameter(&"much", minf(much, 1.0))
	move.set_shader_parameter(&"reach_m", reach_most_m * minf(spray_m / 120.0, 1.2))
	move.set_shader_parameter(&"pace", float(runs))
	move.set_shader_parameter(&"sea_level", waves.level)
	var blow := 9.0 + 5.5 * waves.strength()
	move.set_shader_parameter(&"blow", blow)
	(material_override as ShaderMaterial).set_shader_parameter(&"blow", blow)
	(material_override as ShaderMaterial).set_shader_parameter(&"sea_way", waves.foam_way().normalized())
