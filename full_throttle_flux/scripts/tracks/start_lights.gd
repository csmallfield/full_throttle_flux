@tool
class_name StartLights
extends MultiMeshInstance3D
## The lamps over a start line. They follow the countdown: red from the outside in
## on 3, 2 and 1, all green on GO, and dark again once the field is away.
##
## Put it where the middle lamp belongs, with +Z towards the ships on the grid.
## It is one draw call, and does nothing between two starts.

const DARK := Color(0.035, 0.012, 0.010)
const RED := Color(1.5, 0.008, 0.012)
const GREEN := Color(0.02, 1.4, 0.22)
## Green this long, in seconds: the last of the grid has passed under them by then.
const GREEN_TIME := 5.0

@export_range(3, 9, 2) var lamps := 5:
	set(v):
		lamps = v
		_build()
@export var spacing := 3.0:
	set(v):
		spacing = v
		_build()
@export var radius := 0.9:
	set(v):
		radius = v
		_build()


func _ready() -> void:
	_build()
	if Engine.is_editor_hint():
		return
	var race := get_node_or_null("/root/RaceManager")      # by path: tools load tracks without the autoloads
	if race:
		race.countdown_tick.connect(_on_countdown_tick)


func _build() -> void:
	if not is_node_ready():
		return
	var glass := CylinderMesh.new()
	glass.top_radius = radius
	glass.bottom_radius = radius
	glass.height = 0.1
	glass.radial_segments = 20
	glass.rings = 0
	glass.cap_bottom = false
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.vertex_color_use_as_albedo = true
	glass.material = paint
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = glass
	mm.instance_count = lamps
	for i in lamps:
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.RIGHT, PI / 2), Vector3((i - lamps / 2) * spacing, 0, 0)))
		mm.set_instance_color(i, DARK)
	multimesh = mm
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _on_countdown_tick(number: int) -> void:
	if number <= 0:
		_paint(lamps, GREEN)
		get_tree().create_timer(GREEN_TIME, false).timeout.connect(_paint.bind(0, DARK))
		return
	# 3: the outer pair, 1: all of them.
	_paint(lamps if number == 1 else mini(2 * (4 - number), lamps), RED)


## Lights the `count` outermost lamps.
func _paint(count: int, colour: Color) -> void:
	for i in lamps:
		var from_outside := mini(i, lamps - 1 - i)
		multimesh.set_instance_color(i, colour if from_outside * 2 < count else DARK)
