extends Node3D
## What the camera sees when it's in the water (water_under.gdshaderinc): WaterDrawn has one and moves it along each frame. Hidden, and
## without any cost, while the camera is well out of the water.

const DIM := preload("res://addons/worldbuilder/water/water_under_dim.gdshader")
const HAZE := preload("res://addons/worldbuilder/water/water_under_haze.gdshader")
const NEAR_M := 0.25         ## Drawn from this far over the surface on: the picture's lower edge dips in first.
const TILT_M := 0.4          ## The surface's tilt is measured over this distance, near the surface only.
const LAST := 100            ## Drawn after every other see-through thing.

const WaterLook := preload("res://addons/worldbuilder/water/water_look.gd")

var enabled: bool = true
var glow: float = 7.5:       ## How bright the water itself is, seen from within.
	set(v):
		glow = v
		_materials[1].set_shader_parameter(&"glow", v)
var depth: float = -INF      ## Metres the camera is under the surface, below 0 over it, -INF away from water.

var _materials: Array[ShaderMaterial] = []


func _init() -> void:
	name = "Under"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	for shader: Shader in [DIM, HAZE]:
		var material := ShaderMaterial.new()
		material.shader = shader
		material.render_priority = LAST + _materials.size()
		material.set_shader_parameter(&"ripple_tex", ImageTexture.create_from_image(WaterLook.RIPPLES) if _materials.is_empty() else _materials[0].get_shader_parameter(&"ripple_tex"))
		_materials.append(material)
		var node := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(2.0, 2.0)
		node.mesh = quad
		node.material_override = material
		node.custom_aabb = AABB(Vector3.ONE * -1e5, Vector3.ONE * 2e5)
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		add_child(node)
	visible = false


## Whether the camera at `eye` is in water, and if so sets everything up. `lower`: how much lower the sea is drawn there than it is (SeaCurls).
func follow(map: StreamedMap, look: WaterLook, eye: Vector3, lower: float = 0.0) -> void:
	depth = -INF
	var xz := Vector2(eye.x, eye.z)
	var ground := map.height_at(eye.x, eye.z)
	var n := map.water.body_at(xz, ground)
	var material: ShaderMaterial
	var level: float
	var rises := Vector2.ZERO
	var over := 0.0      # the sea's mesh cuts straight from point to point, some centimetres off in high waves: rather a little too much under water than a gap
	if n > 0:
		level = map.water.level_of(n)
		var at_sea: bool = map.water.bodies[n].kind == WaterMap.SEA
		material = look.materials[WaterLook.Kind.SEA] if at_sea else look.standing_for(map.water.bodies[n])
		if at_sea and look.sea and eye.y < level + 30.0:
			level = look.sea.height_at(xz) - lower
			over = 0.02 * look.sea.strength()
			if absf(eye.y - level) < 0.3:
				rises = Vector2(look.sea.height_at(xz + Vector2(TILT_M, 0.0)) - level, look.sea.height_at(xz + Vector2(0.0, TILT_M)) - level) / TILT_M
	elif eye.y < ground + 8.0:
		level = map.water.channel_level(xz)
		if level <= ground:
			visible = false
			return
		material = look.materials[WaterLook.Kind.RIBBON]
	else:
		visible = false
		return
	depth = level - eye.y
	visible = enabled and depth > -NEAR_M
	if not visible:
		return
	for to in _materials:
		to.set_shader_parameter(&"surface", Vector3(level + over, rises.x, rises.y))
		for param: StringName in [&"clear_per_m", &"deep_color", &"murk", &"cloudy", &"caustics", &"sun", &"land_light", &"land_haze"]:
			to.set_shader_parameter(param, material.get_shader_parameter(param))   # null: the shaders' defaults are the same
