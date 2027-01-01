extends RefCounted
## The materials a map's water is drawn with, and the few switches over all of them. StreamedMap.water_look()
## makes it once; Wind.apply hands it the weather. The look itself is in water_body.gdshaderinc, and a recipe's
## `water.look` sets its colours (WaterChecks).
##
## See-through things are drawn after the ground by priority first and distance second, so water comes before any
## leaf, blade or smoke (all 0), a join after the water it fades out over, and a fall after both:

const SeaWaves := preload("res://addons/worldbuilder/water/sea_waves.gd")

const WetMap := preload("res://addons/worldbuilder/water/wet_map.gd")

enum Kind { STANDING, SEA, RIBBON, JOIN, FALL }

const PRIORITY: Dictionary[Kind, int] = {Kind.STANDING: -4, Kind.SEA: -4, Kind.RIBBON: -3, Kind.JOIN: -2, Kind.FALL: -1}
const CLEAR := preload("res://addons/worldbuilder/water/water_clear.gdshader")
const DULL := preload("res://addons/worldbuilder/water/water_clear_dull.gdshader")
const SOLID := preload("res://addons/worldbuilder/water/water_solid.gdshader")
const FALL := preload("res://addons/worldbuilder/water/water_fall.gdshader")
const MIST := preload("res://addons/worldbuilder/water/water_mist.gdshader")
const RIPPLES := preload("res://addons/worldbuilder/water/ripples.res")

var materials: Dictionary[Kind, ShaderMaterial] = {}
var standing: Array[ShaderMaterial] = []   ## one for each of the recipe's kinds of standing water (`look.standing`)
var mist: ShaderMaterial          ## spray at the feet of falls
var solid: bool = false:         ## drawn solid: nothing shows through, but the engine's own reflections and motion vectors
	set(v):
		solid = v
		for kind in materials:
			if kind == Kind.FALL:
				continue
			materials[kind].shader = SOLID if v else (DULL if dull and kind == Kind.SEA else CLEAR)
			materials[kind].render_priority = 0 if v else PRIORITY[kind]
		for material in standing:
			material.shader = SOLID if v else CLEAR
			material.render_priority = 0 if v else PRIORITY[Kind.STANDING]
## The sun is too weak against the sky's light for a shadow on the sea to be seen (WaterDrawn says when): then it does without them.
var dull: bool = false:
	set(v):
		if v != dull:
			dull = v
			solid = solid
## How well it mirrors what's on the screen, a row of REFLECTIONS. 0: only the sky.
var reflections: int = 3:
	set(v):
		reflections = clampi(v, 0, REFLECTIONS.size() - 1)
		var about: Dictionary = REFLECTIONS[reflections]
		for param: StringName in about:
			set_all(param, about[param])

const REFLECTIONS: Array[Dictionary] = [
	{&"trace_on": false},
	{&"trace_on": true, &"trace_steps": 6, &"trace_m": 35.0, &"far_tries": 2, &"land_looks": 4},
	{&"trace_on": true, &"trace_steps": 9, &"land_looks": 8, &"trace_m": 50.0, &"far_tries": 3},
	{&"trace_on": true, &"trace_steps": 11, &"land_looks": 8, &"trace_m": 70.0, &"far_tries": 3},
]

var sea_too: Array[ShaderMaterial] = []   ## others that take what the sea's material gets of its waves (SeaSpray's)
var like_sea: Array[ShaderMaterial] = []  ## drawn with the sea's shader, so they take all it gets (SeaCurls')
var ground: ShaderMaterial        ## the near ground's material: it shows how far the sea runs up
var sea: SeaWaves                 ## the sea's waves, once WaterDrawn has them
var wet: WetMap                   ## what water has touched, and how it dries. Wet a spot yourself with `wet.wet`
var wind := Vector3(1.0, 0.0, 0.4)   ## which way and how strong, as set_wind had it

var _kinds: Array = []     # the recipe's `look.standing`


func _init(look: Dictionary = {}) -> void:
	var ripples := ImageTexture.create_from_image(RIPPLES)
	for kind: Kind in PRIORITY:
		var material := ShaderMaterial.new()
		material.shader = FALL if kind == Kind.FALL else CLEAR
		material.render_priority = PRIORITY[kind]
		material.set_shader_parameter(&"ripple_tex", ripples)
		if kind == Kind.SEA:
			material.set_shader_parameter(&"ripple_soft_tex", ripples)
		material.set_shader_parameter(&"flows", kind == Kind.RIBBON or kind == Kind.JOIN)
		material.set_shader_parameter(&"is_sea", kind == Kind.SEA)
		material.set_shader_parameter(&"murk", 4.0 if kind == Kind.RIBBON or kind == Kind.JOIN else 1.0)
		materials[kind] = material
	mist = ShaderMaterial.new()
	mist.shader = MIST
	mist.set_shader_parameter(&"ripple_tex", ripples)
	for key: String in look:
		if key in WaterChecks.LOOK:
			set_all(key, _value(key, look[key]))
	wet = WetMap.new(look.get("wet", {}))
	_kinds = look.get("standing", [])
	for about: Dictionary in _kinds:
		var material: ShaderMaterial = materials[Kind.STANDING].duplicate()
		for key: String in about:
			if key in WaterChecks.LOOK:
				material.set_shader_parameter(key, _value(key, about[key]))
		standing.append(material)
	reflections = reflections


## Takes the water settings of a quality preset. WaterDrawn has the spray's.
func use(preset: QualityPreset) -> void:
	reflections = preset.water_reflections
	set_all(&"caustics_on", preset.water_light)


static func _value(key: String, v: Variant) -> Variant:
	return Color(v[0], v[1], v[2]) if key == "deep_color" else (Vector3(v[0], v[1], v[2]) if v is Array else float(v))


## The material for one of WaterMap.bodies: the first of the recipe's kinds it fits, or the plain one.
func standing_for(body: Dictionary) -> ShaderMaterial:
	var kind := kind_of(_kinds, body)
	return standing[kind] if kind >= 0 else materials[Kind.STANDING]


## Which of `kinds` (the recipe's `look.standing`) a body is, -1 for none.
static func kind_of(kinds: Array, body: Dictionary) -> int:
	for i in kinds.size():
		var about: Dictionary = kinds[i]
		if body.area_m2 <= float(about.get("up_to_m2", INF)) and body.level >= float(about.get("above_m", -INF)) \
				and body.level <= float(about.get("below_m", INF)):
			return i
	return -1


func set_all(param: StringName, value: Variant) -> void:
	for kind in materials:
		materials[kind].set_shader_parameter(param, value)
	for material in standing + like_sea:
		material.set_shader_parameter(param, value)


## A material that's to look like the sea: it gets all the sea has now, and from here on what it gets.
func add_like_sea(material: ShaderMaterial) -> void:
	for about in material.shader.get_shader_uniform_list():
		var value: Variant = materials[Kind.SEA].get_shader_parameter(about.name)
		if value != null:
			material.set_shader_parameter(about.name, value)
	like_sea.append(material)


## Where the sun is (a unit vector toward it) and how bright, 0 to 1: for the light on shallow beds.
func set_sun(toward: Vector3, bright: float) -> void:
	set_all(&"sun", Vector4(toward.x, toward.y, toward.z, clampf(bright, 0.0, 1.0)))


func set_wind(direction: Vector2, strength: float) -> void:
	if sea:
		sea.set_weather(direction, strength)
		refresh_sea()
	wind = Vector3(direction.x, direction.y, strength)
	set_all(&"wind_direction", direction)
	set_all(&"wind_strength", strength)


## What the land looks like from above (WaterSurfaces.land_picture), for what the screen doesn't show.
func set_land(picture: Texture2D, corner: Vector2, wide: float) -> void:
	set_all(&"land_map", picture)
	set_all(&"land_at", Vector3(corner.x, corner.y, wide))


## Gives the sea's material its waves and the pictures they're made with.
func set_sea(waves: SeaWaves, corner: Vector2, wide: float) -> void:
	sea = waves
	waves.make_textures()
	for i in 3:
		# the first and last texel's middles are the map's edges
		var texel := wide / (waves.textures[i].get_width() - 1)
		for to: ShaderMaterial in [materials[Kind.SEA]] + sea_too + like_sea:
			to.set_shader_parameter([&"sea_map", &"sea_open_a", &"sea_open_b"][i], waves.textures[i])
			to.set_shader_parameter(&"sea_at" if i == 0 else &"sea_open_at", Vector3(corner.x - texel * 0.5, corner.y - texel * 0.5, wide + texel))
	waves.set_weather(Vector2(wind.x, wind.y), wind.z)
	if ground:
		ground.set_shader_parameter(&"sea_open_a", waves.textures[1])
		ground.set_shader_parameter(&"sea_open_b", waves.textures[2])
		ground.set_shader_parameter(&"sea_open_at", materials[Kind.SEA].get_shader_parameter(&"sea_open_at"))
	refresh_sea()


## After a change to the sea's own settings (SeaWaves).
func refresh_sea() -> void:
	if sea:
		for to: ShaderMaterial in [materials[Kind.SEA]] + sea_too + like_sea:
			sea.push_weather(to)
		if ground:
			sea.push_coast(ground)
