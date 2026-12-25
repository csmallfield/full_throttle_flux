class_name LiveBar
extends HBoxContainer
## A name and a bar that follows an input while the player moves it.

var _read: Callable
var _two_sided := false
var _colours: Array[Color] = []   # ink, track, fill
var _bar: Control
var _value := 0.0


## `read` returns 0..1, or -1..1 for a two-sided bar, which fills from the middle.
static func create(text: String, read: Callable, two_sided: bool, name_width: float,
		ink: Color, track: Color, fill: Color) -> LiveBar:
	var b := LiveBar.new()
	b._read = read
	b._two_sided = two_sided
	b._colours = [ink, track, fill]
	b.custom_minimum_size.y = 52
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_constant_override("separation", 16)
	var name_label := MenuStyle.label(text, 28, 500, ink)
	name_label.custom_minimum_size.x = name_width
	b.add_child(name_label)
	b._bar = Control.new()
	b._bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b._bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b._bar.draw.connect(b._draw_bar)
	b.add_child(b._bar)
	return b


## What the game receives from all devices together, for a dark panel.
static func game_input() -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	for line: Array in [
		["Steer", "steer_right", "steer_left"], ["Accelerate", "accelerate"], ["Brake", "brake"],
		["Airbrake left", "airbrake_left"], ["Airbrake right", "airbrake_right"], ["Pitch", "pitch_up", "pitch_down"],
	]:
		if line[1] not in Controls.actions_in_use():
			continue
		var two := line.size() == 3
		v.add_child(create(line[0], func() -> float:
			return Controls.strength(line[1]) - (Controls.strength(line[2]) if two else 0.0),
			two, 200, Color.WHITE, Color("4a3d55"), Color.WHITE))
	return v


func _process(_delta: float) -> void:
	var now: float = _read.call()
	if now != _value:
		_value = now
		_bar.queue_redraw()


func _draw_bar() -> void:
	var r := 9.0
	var y := _bar.size.y / 2.0
	var left := Vector2(r, y)
	var right := Vector2(_bar.size.x - r, y)
	_capsule(left, right, r, _colours[1])
	if _two_sided:
		_capsule(left.lerp(right, 0.5), left.lerp(right, 0.5 + _value / 2.0), r, _colours[2])
	elif _value > 0.0:
		_capsule(left, left.lerp(right, _value), r, _colours[2])


func _capsule(from: Vector2, to: Vector2, r: float, c: Color) -> void:
	_bar.draw_circle(from, r, c, true, -1.0, true)
	_bar.draw_circle(to, r, c, true, -1.0, true)
	_bar.draw_line(from, to, c, r * 2.0)
