extends CanvasLayer
class_name HUDRace
## What is on screen while you race. The "HUD" setting picks how much:
##   Standard   position, lap, speed, lap time, earlier laps, speed dial
##   Minimal    position, lap, speed
##   Off        nothing
## The countdown, the wrong way warning and the subtitles show at every level
## (subtitles have their own setting). The frame rate is in the debug readout.

enum Level { STANDARD, MINIMAL, OFF }

const KMH := 3.6            # speed units are metres per second
const DIAL_MAX := 1000.0    # km/h at the end of the dial
const CAPTION_TIME := 2.5
const WARNING_TIME := 3.0

var ship: Node3D
## Set by RaceMode, the only mode with opponents.
var position_tracker: RacePositionTracker
var total_racers := 1

var _laps_plate: PanelContainer
var _laps: Label
var _lap_plate: PanelContainer
var _lap: Label
var _right_plate: PanelContainer
var _place_row: HBoxContainer
var _place: Label
var _place_of: Label
var _time: Label
var _dial: Dial
var _speed_plate: PanelContainer
var _speed: Label
var _countdown: Label
var _warning: PanelContainer
var _caption: PanelContainer
var _caption_text: Label
var _caption_left := 0.0
var _warning_left := 0.0
var _finished := false


func _ready() -> void:
	_build()
	RaceManager.countdown_tick.connect(_on_countdown_tick)
	RaceManager.race_started.connect(_show_laps)
	RaceManager.lap_completed.connect(func(_n: int, _t: float) -> void:
		# Time trials count the lap up only after this signal.
		_show_laps.call_deferred())
	# The results take over. They say in text what the finish sounds mean.
	RaceManager.race_finished.connect(func(_t: float, _b: float) -> void: _finish())
	RaceManager.endless_finished.connect(func(_n: int, _t: float, _b: float) -> void: _finish())
	RaceManager.wrong_way_warning.connect(func() -> void: _warning_left = WARNING_TIME)
	AudioManager.captioned.connect(_on_captioned)
	Settings.changed.connect(func(key: String, _v: Variant) -> void:
		if key == "look/text_size":
			_build()
		elif key.begins_with("hud/"):
			_apply_level())


func _build() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_laps_plate = _plate(Vector2(0, 0), Vector2(60, 40))
	_laps = MenuStyle.label("", 30, 600)
	_laps_plate.add_child(_laps)

	_lap_plate = _plate(Vector2(0.5, 0), Vector2(960, 40))
	_lap = MenuStyle.label("", 38, 600)
	_lap_plate.add_child(_lap)

	_right_plate = _plate(Vector2(1, 0), Vector2(1860, 40))
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", -4)
	_right_plate.add_child(column)
	_place_row = HBoxContainer.new()
	_place_row.alignment = BoxContainer.ALIGNMENT_END
	_place_row.add_theme_constant_override("separation", 12)
	column.add_child(_place_row)
	_place = MenuStyle.title("", 64)
	_place_row.add_child(_place)
	_place_of = MenuStyle.label("", 38, 600)
	_place_of.size_flags_vertical = Control.SIZE_SHRINK_END
	_place_row.add_child(_place_of)
	_time = MenuStyle.label("", 38, 600)
	_time.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	column.add_child(_time)

	_dial = Dial.new()
	ScreenFit.pin(_dial, Vector2(0.5, 1), Rect2(960, 1034, 0, 0))
	add_child(_dial)
	_speed_plate = _plate(Vector2(0.5, 1), Vector2(960, 1040))
	_speed_plate.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var speed_column := VBoxContainer.new()
	speed_column.add_theme_constant_override("separation", -12)
	_speed_plate.add_child(speed_column)
	_speed = MenuStyle.label("0", 60, 700)
	_speed.custom_minimum_size.x = 130
	_speed.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	speed_column.add_child(_speed)
	var unit := MenuStyle.label("km/h", 28)
	unit.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	speed_column.add_child(unit)

	# Between the lap count and the start lights, which it must not cover.
	_countdown = MenuStyle.title("", 150)
	_countdown.add_theme_color_override("font_outline_color", MenuStyle.DARK)
	_countdown.add_theme_constant_override("outline_size", 24)
	_countdown.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ScreenFit.pin(_countdown, Vector2(0.5, 0), Rect2(460, 68 + 50 * (MenuStyle.text_scale() - 1.0), 1000, 200))
	_countdown.visible = false
	add_child(_countdown)

	_warning = _plate(Vector2(0.5, 0), Vector2(960, 200), MenuStyle.PINK)
	_warning.add_child(MenuStyle.title("Wrong way", 56))
	_caption = _plate(Vector2(0.5, 1), Vector2(960, 800))
	_caption_text = MenuStyle.label("", 36, 600)
	_caption.add_child(_caption_text)
	_apply_level()
	_show_laps()


## A dark plate, as big as its content, that grows away from the point of the
## screen it is tied to. Setting its size would break that.
func _plate(anchor: Vector2, at: Vector2, colour := Color(MenuStyle.DARK, 0.75)) -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", MenuStyle.pad(MenuStyle.box(colour, 20), 24, 6, 24, 8))
	ScreenFit.pin(p, anchor, Rect2(at, Vector2.ZERO))
	p.grow_horizontal = [Control.GROW_DIRECTION_END, Control.GROW_DIRECTION_BOTH, Control.GROW_DIRECTION_BEGIN][int(anchor.x * 2)]
	add_child(p)
	return p


func _apply_level() -> void:
	var level: Level = Settings.get_value("hud/level")
	var on := level != Level.OFF and not _finished
	var all := on and level == Level.STANDARD
	_lap_plate.visible = on
	_speed_plate.visible = on
	_place_row.visible = position_tracker != null
	_right_plate.visible = on and (all or _place_row.visible)
	_time.visible = all
	_dial.visible = all
	_laps_plate.visible = all and _laps.text != ""


func _process(delta: float) -> void:
	var kmh := 0.0
	if is_instance_valid(ship):
		kmh = ship.velocity.length() * KMH
	_speed.text = str(int(kmh))
	_dial.turn_to(kmh / DIAL_MAX, delta)
	if RaceManager.is_racing():
		_time.text = RaceManager.format_time(RaceManager.get_current_lap_time())
	_warning_left -= delta
	_warning.visible = _warning_left > 0.0 and not _finished
	_caption_left -= delta
	_caption.visible = _caption_left > 0.0 and not _finished and Settings.get_value("hud/captions")
	if position_tracker:
		if not _place_row.visible:
			_apply_level()
		var place := position_tracker.get_player_position()
		_place.text = str(place) if place > 0 else "–"
		_place_of.text = "of %d" % total_racers


func _finish() -> void:
	_finished = true
	_apply_level()


func _show_laps() -> void:
	var done := RaceManager.lap_times.size()
	if RaceManager.is_endless_mode():
		_lap.text = "Lap %d" % maxi(RaceManager.current_lap, 1)
	else:
		_lap.text = "Lap %d of %d" % [clampi(RaceManager.current_lap, 1, RaceManager.total_laps), RaceManager.total_laps]
	_time.text = RaceManager.format_time(0.0)
	var lines := PackedStringArray()
	# Endless keeps only the last laps in lap_times.
	var first := (RaceManager.endless_all_lap_times.size() - done + 1) if RaceManager.is_endless_mode() else 1
	for i in done:
		lines.append("Lap %d   %s" % [first + i, RaceManager.format_time(RaceManager.lap_times[i])])
	if done > 0:
		lines.append("Best   %s" % RaceManager.format_time(RaceManager.best_lap_time))
	_laps.text = "\n".join(lines)
	_apply_level()


func _on_countdown_tick(number: int) -> void:
	_countdown.text = str(number) if number > 0 else "GO!"
	_countdown.visible = true
	await get_tree().create_timer(0.8).timeout
	_countdown.visible = false


func _on_captioned(text: String) -> void:
	# The finish line reports every lap after the mode has said "Final lap".
	if text == "Lap complete" and _caption_left > 0.0:
		return
	_caption_text.text = text
	_caption_left = CAPTION_TIME


## Half a circle around the speed, filled up to the current speed.
class Dial extends Control:
	const RADIUS := 170.0
	var _share := 0.0

	func turn_to(share: float, delta: float) -> void:
		_share = lerpf(_share, clampf(share, 0.0, 1.0), 1.0 - exp(-8.0 * delta))
		queue_redraw()

	func _draw() -> void:
		draw_arc(Vector2.ZERO, RADIUS, PI, TAU, 64, Color(MenuStyle.DARK, 0.6), 20.0, true)
		draw_arc(Vector2.ZERO, RADIUS, PI, TAU, 64, Color(1, 1, 1, 0.3), 10.0, true)
		if _share > 0.002:
			draw_arc(Vector2.ZERO, RADIUS, PI, PI * (1.0 + _share), 64, Color.WHITE, 10.0, true)
