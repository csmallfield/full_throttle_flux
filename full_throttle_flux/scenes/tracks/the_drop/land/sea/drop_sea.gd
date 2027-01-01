@tool
extends Node3D
## The Drop's sea: the world builder's waves (addons/worldbuilder/water/) without its map, its baking and its white water.
## Everything it needs of the land comes ready made from drop_sea_map.res; here it only gets the weather and follows the camera.
## The ice along the shore and the floes are drop_ice.scn: floes ride the same waves, so their material is fed here too.
##
## Look only: no collision, and no ship asks it for a height. How high it can come under the road: tools/the_drop/sea_clearance.py.
##
## In a weather with `sea_storm` (WeatherPreset) drop_storm.gd takes over: another table of waves over other depths, white water, spray, and a
## material of its own. Nothing of it is loaded or drawn in the other weathers, and when it goes the sea is as it was.

const DropSeaMap := preload("res://scenes/tracks/the_drop/land/sea/drop_sea_map.gd")
const DropSeaWaves := preload("res://scenes/tracks/the_drop/land/sea/drop_sea_waves.gd")
const DropStorm := preload("res://scenes/tracks/the_drop/land/sea/drop_storm.gd")
const DropSeaTiles := preload("res://scenes/tracks/the_drop/land/sea/drop_sea_tiles.gd")
const RIPPLES := preload("res://addons/worldbuilder/water/ripples.res")
const STEP_M := 32.0      ## As WaterSurfaces.SEA_STEP: the mesh moves in steps its rings fit into, so no vertex swims.

@export var map: DropSeaMap
@export var material: ShaderMaterial
@export var floes: ShaderMaterial          ## drop_ice.scn's floes.
## The sea's strength at the wind's calmest and strongest (m/s near the road, EnvironmentState.wind_speed), as SeaWaves.WEATHER
## counts it. The road is 1 m over the water: run tools/the_drop/sea_clearance.py after any change here.
@export var wind_mps := Vector2(1.0, 12.0)
@export var strength := Vector2(0.38, 0.45)
@export var swell_m := 0.35
@export var usual_wind := Vector3(0.643, -0.766, 3.0)   ## Without an EnvironmentState (menus, the editor): the way it blows and m/s.
## Light from all of the sky on level ground, against the sky's own (ambient_light_energy): what the mirrored land is lit with.
@export var sky_share := Color(0.49, 0.62, 0.78)

var waves: DropSeaWaves
var tiles: DropSeaTiles
var load_ms := 0.0
var storm: DropStorm            ## While there's one.

var _parts: Array[MeshInstance3D] = []
var _blows := Vector3.ZERO      # the wind the waves were last made for
var _was := Vector3.ZERO        # and as it was a frame ago
var _look_in := 0.0


func _ready() -> void:
	if map == null or material == null:
		return
	var started := Time.get_ticks_usec()
	for k in map.parts.size():
		var part := MeshInstance3D.new()
		part.name = "Sea_%d" % k
		part.mesh = map.parts[k]
		part.material_override = material
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		part.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		part.custom_aabb = map.parts[k].get_aabb().grow(4.0)
		add_child(part, false, Node.INTERNAL_MODE_BACK)
		_parts.append(part)
	position = Vector3(0.0, map.level, 0.0)
	waves = DropSeaWaves.new(map)
	waves.swell_m = swell_m
	_set_up(material)
	if floes:
		_set_up(floes)
	_blow(_wind())
	tiles = DropSeaTiles.new()
	if tiles.prepare():
		tiles.give(material)
		if floes:
			tiles.give(floes)
	_light()
	load_ms = (Time.get_ticks_usec() - started) / 1000.0
	print("DropSea: ready in %.0f ms" % load_ms)


func _exit_tree() -> void:
	if tiles:
		var all: Array[ShaderMaterial] = [material]
		if floes:
			all.append(floes)
		tiles.free_all(all)
		tiles = null
	if storm:
		_end_storm()


func _process(delta: float) -> void:
	if waves == null or not is_visible_in_tree():
		return
	waves.clock += delta
	var camera := get_viewport().get_camera_3d()
	if camera:
		var eye := camera.global_position
		var to := Vector3(snappedf(eye.x, STEP_M), map.level, snappedf(eye.z, STEP_M))
		if to != position:
			position = to
			for part in _parts:
				part.force_update_transform()
				RenderingServer.instance_teleport(part.get_instance())    # or the step would count as motion and blur
	_look_in -= delta
	if _look_in <= 0.0:
		_look_in = 0.5
		_follow_weather()
		_light()
	if storm:
		storm.follow(waves.clock, camera)
		return
	waves.push_time(material)
	if floes:
		waves.push_time(floes)
	if tiles:
		tiles.update(waves)


## What a material with the sea's waves in it has to know of the land.
static func give_places(to: ShaderMaterial, map: DropSeaMap) -> void:
	for pair: Array in [[&"sea_map", map.places, &"sea_at"], [&"sea_open_a", map.open_a, &"sea_open_at"], [&"sea_open_b", map.open_b, &"sea_open_at"]]:
		var picture: Texture2D = pair[1]
		var texel := map.size / (picture.get_width() - 1)      # the first and last texel's middles are the map's edges
		to.set_shader_parameter(pair[0], picture)
		to.set_shader_parameter(pair[2], Vector3(map.corner.x - texel * 0.5, map.corner.y - texel * 0.5, map.size + texel))


func _set_up(to: ShaderMaterial) -> void:
	give_places(to, map)
	if to != material:
		return
	var ripples := ImageTexture.create_from_image(RIPPLES)
	for param: StringName in [&"ripple_tex", &"ripple_soft_tex", &"froth_tex"]:
		to.set_shader_parameter(param, ripples)
	to.set_shader_parameter(&"is_sea", true)
	to.set_shader_parameter(&"deck_map", map.deck)
	to.set_shader_parameter(&"deck_at", map.deck_at)
	to.set_shader_parameter(&"deck_most", map.deck_most)
	to.set_shader_parameter(&"land_map", map.land)
	to.set_shader_parameter(&"land_at", Vector4(-map.land_size * 0.5, -map.land_size * 0.5, map.land_size, 1.0))


# x, y: the way it blows, z: m/s
func _wind() -> Vector3:
	var state := EnvironmentState.find(get_tree()) if not Engine.is_editor_hint() else null
	return Vector3(state.wind_direction.x, state.wind_direction.y, state.wind_speed) if state else usual_wind


## A new wind is a new table of waves, which takes a millisecond or two. Its strength is followed in small steps, which don't show. Its
## direction turns every wave about, so that waits until the wind has settled, and is done at once.
func _follow_weather() -> void:
	var wind := _wind()
	var state := EnvironmentState.find(get_tree()) if not Engine.is_editor_hint() else null
	var wild: float = state.weather.sea_storm if state and state.weather else 0.0
	if storm and not is_equal_approx(wild, storm.strength):
		_end_storm()
	if wild > 0.0 and storm == null:
		_begin_storm(wild, state._t_wind_dir)
	if storm:       # the calm sea's waves wait as they are
		return
	var settled := wind.distance_to(_was) < 0.01
	_was = wind
	if settled and Vector2(wind.x, wind.y).dot(Vector2(_blows.x, _blows.y)) < 0.998:
		_blow(wind)
	elif absf(wind.z - _blows.z) > (0.02 if settled else 0.4):
		_blow(Vector3(_blows.x, _blows.y, wind.z))


func _begin_storm(wild: float, way: Vector2) -> void:
	var begun := DropStorm.new()
	if not begun.prepare(map, material, wild, way):
		begun.free()
		return
	storm = begun
	storm.waves.clock = waves.clock
	add_child(storm, false, Node.INTERNAL_MODE_BACK)
	for part in _parts:
		part.material_override = storm.material
		var box := part.mesh.get_aabb()
		# the highest waves, and how far they carry water sideways
		part.custom_aabb = box.grow(16.0).expand(box.get_center() + Vector3.UP * 36.0).expand(box.get_center() + Vector3.DOWN * 36.0)
	_ice(false)


func _end_storm() -> void:
	for part in _parts:
		part.material_override = material
		part.custom_aabb = part.mesh.get_aabb().grow(4.0)
	storm.stop()
	storm.queue_free()
	storm = null
	_ice(true)


# Loose ice: a storm breaks it up. The ice foot stays, the waves run up over it and water runs off it.
func _ice(calm: bool) -> void:
	var ice := get_parent().get_node_or_null(^"Ice")
	if ice:
		for each in ice.get_children():
			if not each.name.begins_with("foot"):
				each.visible = calm
			elif each is GeometryInstance3D:
				each.material_override = null if calm else storm.foot


func sea_strength(mps: float) -> float:
	return remap(clampf(mps, wind_mps.x, wind_mps.y), wind_mps.x, wind_mps.y, strength.x, strength.y)


func _blow(wind: Vector3) -> void:
	_blows = wind
	var way := Vector2(wind.x, wind.y).normalized()
	waves.set_weather(way, sea_strength(wind.z))
	waves.push_weather(material)
	material.set_shader_parameter(&"wind_direction", way)
	material.set_shader_parameter(&"lanes_way", way)
	material.set_shader_parameter(&"wind_strength", waves.strength())
	if floes:
		waves.push_weather(floes)


## What the mirrored land is lit with, from the level's own light and haze.
func _light() -> void:
	var to := storm.material if storm else material
	var around := get_world_3d().environment if get_world_3d() else null
	var world: Node = get_tree().root.find_child("WorldEnvironment", true, false) if around == null else null
	if world is WorldEnvironment:
		around = world.environment
	var sun: DirectionalLight3D = null
	for each: Node in get_tree().root.find_children("Sun", "DirectionalLight3D", true, false):
		sun = each
	if sun:
		var c := sun.light_color.srgb_to_linear() * sun.light_energy
		to.set_shader_parameter(&"sun_light", Vector3(c.r, c.g, c.b))
	if around:
		var s := sky_share.srgb_to_linear() * around.ambient_light_energy
		to.set_shader_parameter(&"sky_light", Vector3(s.r, s.g, s.b))
		var f := around.fog_light_color.srgb_to_linear() * around.fog_light_energy
		to.set_shader_parameter(&"sea_haze", Vector4(f.r, f.g, f.b, around.fog_density if around.fog_enabled else 0.0))
	if storm:
		storm.light(sun, around)
