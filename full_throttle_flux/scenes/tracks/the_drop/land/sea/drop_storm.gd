@tool
extends Node3D
## The Drop's sea in a storm: the world builder's big waves with all their white water, over places of their own (drop_storm_sea.res,
## tools/the_drop/make_storm_sea.py), in which the road's low stretch is a shore that the waves break in front of. drop_sea.gd makes one when a
## weather's `sea_storm` asks for it, calls `follow` each frame and frees it when the storm is over.
##
##   waves    SeaWaves with its foam on, so that it knows where the sea breaks
##   tiles    SeaTiles whole: waves, breaking and foam, three compute passes a frame
##   spray    SeaSpray, seen from further: torn off the crests by the wind
##   bursts   DropStormBursts: where waves beat on the cliffs, and on the road's wall
##   plumes   DropPlumes: snow blown off the land's ridges, cliffs and treetops. Not the sea's, but the storm's
##   sound    DropStormSound: wind, surf, and the waves that beat on the shore

const DropSeaMap := preload("res://scenes/tracks/the_drop/land/sea/drop_sea_map.gd")
const DropSeaWaves := preload("res://scenes/tracks/the_drop/land/sea/drop_sea_waves.gd")
const DropStormBursts := preload("res://scenes/tracks/the_drop/land/sea/drop_storm_bursts.gd")
const DropPlumes := preload("res://scenes/tracks/the_drop/land/drop_plumes.gd")
const DropStormSound := preload("res://scenes/tracks/the_drop/land/sea/drop_storm_sound.gd")
const SeaTiles := preload("res://addons/worldbuilder/water/sea_tiles.gd")
const SeaSpray := preload("res://addons/worldbuilder/water/sea_spray.gd")
const MAP := "res://scenes/tracks/the_drop/land/sea/drop_storm_sea.res"
const FOOT := "res://scenes/tracks/the_drop/land/sea/drop_storm_foot.gdshader"
const FOOT_LIKE := "res://scenes/tracks/the_drop/land/sea/drop_ice_foot.tres"
const LOOK := "res://scenes/tracks/the_drop/land/sea/drop_storm_sea.gdshader"
const FAR_LAND := "res://scenes/tracks/the_drop/land/far_land.tres"
const FAR_OPEN := "res://scenes/tracks/the_drop/land/textures/far_open.png"

const SWELL_M := 2.0            ## The swell in a strong breeze, metres; a storm's is about 1.5 times that.
const HEIGHT := 1.35            ## Times the height of the wind's own waves.
const FOAM := 7.0               ## Times how much of the sea breaks.
const FOAM_LASTS := 3.2
const CROSSING := 0.75          ## How far the long waves' ways are spread: crests are short and cross each other.
const SWELL_TURN := 38.0        ## Degrees the swell comes in beside the wind's waves.
const UNEVEN := Vector2(0.85, 1.0)     ## How unlike each other the waves along the shore are, and how patchily the open sea breaks.
const SPILLS := 1.7             ## Times how far white water comes down the front of a breaking wave.
const DEEP := Color(0.055, 0.1, 0.098)     ## The water's own colour, drop_sea.tres' is lighter.
const SPRAY := 9000             ## Bits of spray off the open sea's crests.
const SPRAY_M := 900.0          ## As far off as they fly.
const SPRAY_LARGER := 2.4       ## Times the world builder's size: it's mostly seen from a few hundred metres.
const SPRAY_LIGHT := 1.7        ## Times the light on it: it was grey against white water.

var strength: float = 0.0
var waves: DropSeaWaves
var tiles: SeaTiles
var spray: SeaSpray
var bursts: DropStormBursts
var plumes: DropPlumes
var sound: DropStormSound
var material: ShaderMaterial
var foot: ShaderMaterial        ## The ice along the shore, with the water that runs off it.
var map: DropSeaMap             ## The calm sea's, with the storm's places.

var _world: Environment


## Everything that can be made ahead. False without a RenderingDevice.
func prepare(of: DropSeaMap, like: ShaderMaterial, wild: float, way: Vector2) -> bool:
	name = "Storm"
	strength = wild
	tiles = SeaTiles.new()
	tiles.spills = SPILLS
	if not tiles.prepare():
		return false
	map = lay(of)
	waves = make_waves(map)
	waves.set_weather(way, wild)
	material = like.duplicate()
	material.shader = load(LOOK)
	material.set_shader_parameter(&"deep_color", DEEP)
	material.set_shader_parameter(&"wind_direction", way)
	material.set_shader_parameter(&"lanes_way", way)
	material.set_shader_parameter(&"wind_strength", wild)
	spray = SeaSpray.new()
	spray.amount = SPRAY
	spray.reach_most_m = SPRAY_M
	(spray.material_override as ShaderMaterial).set_shader_parameter(&"larger", SPRAY_LARGER)
	var box := AABB(Vector3.ONE * -SPRAY_M * 1.2, Vector3.ONE * SPRAY_M * 2.4)
	spray.custom_aabb = box
	spray.visibility_aabb = box
	bursts = DropStormBursts.new(load(MAP).steep, load(MAP).wall_tops, map.level)
	foot = load(FOOT_LIKE).duplicate()
	foot.shader = load(FOOT)
	for to: ShaderMaterial in [material, spray.move, bursts.look, foot]:
		give_places(to)
		waves.push_weather(to)
	for each: ShaderMaterial in [spray.material_override, bursts.look, foot]:
		each.set_shader_parameter(&"ripple_tex", like.get_shader_parameter(&"ripple_tex"))
	add_child(spray)
	add_child(bursts)
	plumes = DropPlumes.new()
	add_child(plumes)
	sound = DropStormSound.new(waves, load(MAP).steep, load(MAP).wall_tops)
	add_child(sound)
	var far_land: ShaderMaterial = load(FAR_LAND)
	far_land.set_shader_parameter(&"open_map", load(FAR_OPEN))
	far_land.set_shader_parameter(&"flat_light", 1.0)
	return true


## The calm sea's map with the storm's places in it.
static func lay(of: DropSeaMap) -> DropSeaMap:
	var laid: Resource = load(MAP)
	var made: DropSeaMap = of.duplicate()
	made.places = laid.places
	made.open_a = laid.open_a
	made.open_b = laid.open_b
	return made


## The storm's waves, before their weather is set (also for tools/the_drop/sea_clearance.gd).
static func make_waves(over: DropSeaMap) -> DropSeaWaves:
	var made := DropSeaWaves.new(over)
	made.swell_m = SWELL_M
	made.height = HEIGHT
	made.foam_lasts = FOAM_LASTS
	made.foam = FOAM
	made.crossing = CROSSING
	made.swell_turn = SWELL_TURN
	made.uneven = UNEVEN
	return made


func give_places(to: ShaderMaterial) -> void:
	(load("res://scenes/tracks/the_drop/land/sea/drop_sea.gd") as GDScript).give_places(to, map)


## Each frame, after the sea has followed the camera.
func follow(clock: float, camera: Camera3D) -> void:
	waves.clock = clock
	waves.push_time(material)
	waves.push_time(foot)
	if camera == null:
		return
	# the spray is put down in the world, and its box goes with the camera
	top_level = true
	global_position = Vector3.ZERO
	var eye := camera.global_position
	var first := not tiles.ready
	tiles.update(waves, Vector2(eye.x, eye.z))
	tiles.push(material)
	if first and tiles.ready:
		tiles.give(material)
		tiles.give(spray.move)
	if tiles.ready:
		spray.follow(waves, tiles, eye, 120.0, true)
	bursts.follow(waves)
	plumes.follow(EnvironmentState.find(get_tree()) if not Engine.is_editor_hint() else null, get_process_delta_time())
	if _world:       # the haze comes and goes in gusts
		var haze := _haze()
		material.set_shader_parameter(&"sea_haze", haze)
		for each: ShaderMaterial in [spray.material_override, bursts.look, plumes.look]:
			each.set_shader_parameter(&"land_haze", haze)


func _haze() -> Vector4:
	var f := _world.fog_light_color.srgb_to_linear() * _world.fog_light_energy
	return Vector4(f.r, f.g, f.b, _world.fog_density if _world.fog_enabled else 0.0)


## The level's light, when the sea looks for it (drop_sea.gd).
func light(sun: DirectionalLight3D, around: Environment) -> void:
	_world = around
	if sun == null:
		return
	var toward := sun.global_basis.z
	material.set_shader_parameter(&"sun", Vector4(toward.x, toward.y, toward.z, clampf(sun.light_energy * 0.5, 0.0, 1.0)))
	var c := sun.light_color.srgb_to_linear() * sun.light_energy
	var sky := Color(0.49, 0.62, 0.78).srgb_to_linear() * around.ambient_light_energy if around else Color.BLACK
	for each: ShaderMaterial in [spray.material_override, bursts.look, plumes.look]:
		# spray is lit from all round: a good deal of the sky's light with the sun's
		var most := SPRAY_LIGHT if each == spray.material_override else 1.0
		each.set_shader_parameter(&"land_light", Vector3(c.r + sky.r, c.g + sky.g, c.b + sky.b) * most)


func stop() -> void:
	sound.leave()
	tiles.free_all([material, spray.move] as Array[ShaderMaterial])
	var far_land: ShaderMaterial = load(FAR_LAND)
	far_land.set_shader_parameter(&"flat_light", null)
	far_land.set_shader_parameter(&"open_map", null)
