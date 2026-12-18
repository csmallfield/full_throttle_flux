@tool
extends Node3D
## Per-placement settings for a kit component: every placement shares the
## component's meshes, so what differs between them (neon and screen colour,
## arrow direction, the ad pattern) is set here and passed to the shaders as
## instance parameters. Unused parameters are ignored by materials that don't
## declare them.

## Neon and screen colour. Black switches a neon line off.
@export var color := Color(0.2, 0.9, 1.0):
	set(v):
		color = v
		_apply()
## Screens: -1 arrows point left, +1 right, 0 shows the ad pattern.
@export var arrow := 0.0:
	set(v):
		arrow = v
		_apply()
## Screens: which ad pattern.
@export var pattern_seed := 0.0:
	set(v):
		pattern_seed = v
		_apply()

func _ready() -> void:
	_apply()

func _apply() -> void:
	if not is_inside_tree():
		return
	for n in find_children("*", "GeometryInstance3D", true, false):
		var gi := n as GeometryInstance3D
		gi.set_instance_shader_parameter("neon_color", color)
		gi.set_instance_shader_parameter("screen_color", color)
		gi.set_instance_shader_parameter("arrow_dir", arrow)
		gi.set_instance_shader_parameter("pattern_seed", pattern_seed)
