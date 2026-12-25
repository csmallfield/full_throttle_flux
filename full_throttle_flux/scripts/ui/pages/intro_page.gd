class_name IntroPage
extends MenuPage
## The logo on pink, once per launch. Any key or button skips it.

const LENGTH := 2.4

var _on_done: Callable
var _done := false


func _init(on_done: Callable) -> void:
	_on_done = on_done


func prompts() -> Array:
	return [["any", "Skip"]]


func back() -> void:
	_finish()


func _build() -> void:
	add_background(MenuStyle.LOGO_PINK)
	var logo := TextureRect.new()
	logo.texture = preload("res://ui/FTF_logo_pink_v1.svg")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.position = Vector2(460, 360)
	logo.size = Vector2(1000, 280)
	logo.pivot_offset = logo.size / 2.0
	frame.add_child(logo)
	var t := logo.create_tween()
	if Settings.get_value("look/motion"):
		# Slides in fast, brakes hard, then drifts on.
		t.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
		t.tween_property(logo, "position:x", 460.0, 0.55).from(-1300.0)
		t.parallel().tween_property(logo, "scale", Vector2.ONE, 0.7).from(Vector2(1.35, 0.8))
		t.tween_property(logo, "scale", Vector2.ONE * 1.04, LENGTH - 0.7).set_trans(Tween.TRANS_LINEAR)
	else:
		t.tween_interval(LENGTH)
	t.tween_callback(_finish)


func _input(event: InputEvent) -> void:
	var pressed: bool = event.is_pressed() and not event.is_echo() \
			and (event is InputEventKey or event is InputEventJoypadButton or event is InputEventMouseButton)
	if pressed:
		get_viewport().set_input_as_handled()
		_finish()


func _finish() -> void:
	if _done:
		return
	_done = true
	# Not while the tween or the event that ended it is still running.
	_on_done.call_deferred()
