class_name TestPicture
extends PanelContainer
## The logo on a plain field, for setting brightness, HDR white and HDR peak.
## It uses the light levels a race would, so it tells the truth about the screen.

enum Kind { BRIGHTNESS, WHITE, PEAK }

## Light of the dark logo at normal brightness; 1.0 = white.
const DARK_LOGO := 0.004
## Far over what any screen shows, so the screen's own limit is the field.
const OVER_PEAK := 100.0

var _kind: Kind
var _logo: Label


func _init(kind: Kind, height := 220.0) -> void:
	_kind = kind
	custom_minimum_size.y = height
	clip_contents = true
	_logo = MenuStyle.cap(MenuStyle.title("Flux", 90), 90)
	_logo.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_logo.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(_logo)


func _process(_delta: float) -> void:
	# The screen's range can change at any time.
	var field := 0.0
	var logo := DARK_LOGO * PictureOutput.exposure()
	if _kind == Kind.WHITE:
		field = 1.0
		logo = 0.6
	elif _kind == Kind.PEAK:
		field = OVER_PEAK
		logo = get_window().get_output_max_linear_value()
	_logo.modulate = _light(logo)
	add_theme_stylebox_override("panel", MenuStyle.box(_light(field), 16))


static func _light(v: float) -> Color:
	return Color(v, v, v).linear_to_srgb()
