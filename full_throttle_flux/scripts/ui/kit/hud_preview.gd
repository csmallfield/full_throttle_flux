class_name HudPreview
extends Control
## Small picture of a race with the HUD as the "HUD" setting shows it, for the
## help panel. A sketch, not the real HUD: see HUDRace.

const SIZE := Vector2(458, 258)

var _picture: Texture2D = load("res://ui/menu/swoopy.jpg")


func _init() -> void:
	custom_minimum_size = SIZE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS


func _draw() -> void:
	draw_texture_rect(_picture, Rect2(Vector2.ZERO, SIZE), false)
	var level: int = Settings.get_value("hud/level")
	if level == HUDRace.Level.OFF:
		return
	_chip("Lap 2 of 3", 229, 10, 0.5)
	_chip("3 of 8", 448, 10, 1.0)
	_chip("421 km/h", 229, 222, 0.5)
	if level == HUDRace.Level.STANDARD:
		_chip("1:21.406", 448, 42, 1.0)
		_chip("Best 0:50.914", 10, 10, 0.0)
		draw_arc(Vector2(229, 248), 62, PI, TAU, 32, Color(1, 1, 1, 0.35), 5, true)
		draw_arc(Vector2(229, 248), 62, PI, PI * 1.6, 32, Color.WHITE, 5, true)


## Text on a dark plate; `align` 0 = x is the left edge, 1 = the right edge.
func _chip(text: String, x: float, y: float, align: float) -> void:
	var font := MenuStyle.font(600)
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x + 16
	var at := Vector2(x - w * align, y)
	draw_style_box(MenuStyle.box(Color(MenuStyle.DARK, 0.8), 8), Rect2(at, Vector2(w, 27)))
	draw_string(font, at + Vector2(8, 20), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 17)
