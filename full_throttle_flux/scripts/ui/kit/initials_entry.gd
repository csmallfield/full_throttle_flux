class_name InitialsEntry
extends VBoxContainer
## Three letters for the records. Up and down change the letter, left and right
## move, and typing works too. Accept calls `on_done` with the three letters.

const LETTERS := "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
const REPEAT_DELAY := 0.4
const REPEAT_EVERY := 0.09

var _on_done: Callable
var _picked := [0, 0, 0]      # positions in LETTERS
var _slot := 0
var _slots: Array[Label] = []
var _plates: Array[PanelContainer] = []
var _held := ""
var _held_time := 0.0


func _init(start: String, on_done: Callable) -> void:
	_on_done = on_done
	focus_mode = Control.FOCUS_ALL
	add_theme_constant_override("separation", 10)
	for i in 3:
		_picked[i] = maxi(LETTERS.find(start.substr(i, 1)), 0) if i < start.length() else 0


func _enter_tree() -> void:
	DebugKeys.suspended = true   # keys are letters here


func _exit_tree() -> void:
	DebugKeys.suspended = false


func _ready() -> void:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	for i in 3:
		var p := PanelContainer.new()
		p.custom_minimum_size = Vector2(130, 0)
		p.mouse_filter = Control.MOUSE_FILTER_STOP
		p.gui_input.connect(_on_slot_mouse.bind(i))
		row.add_child(p)
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", -14)
		column.mouse_filter = Control.MOUSE_FILTER_IGNORE
		p.add_child(column)
		for text: String in ["▲", "", "▼"]:
			var l := MenuStyle.label(text, 30 if text != "" else 72, 700)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			column.add_child(l)
			if text == "":
				_slots.append(l)
		_plates.append(p)
	var hint := MenuStyle.label("Up and down change the letter. Or just type.", 27, 500, MenuStyle.colour(&"ink"))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.visible = not MenuStyle.is_wide()
	add_child(hint)
	set_process(false)
	_refresh()


func _refresh() -> void:
	for i in 3:
		_slots[i].text = LETTERS[_picked[i]]
		var on := i == _slot
		_plates[i].add_theme_stylebox_override("panel", MenuStyle.pad(
				MenuStyle.box(MenuStyle.PINK if on else MenuStyle.colour(&"plate"), 20), 8, 2, 8, 6))
		for l: Label in _plates[i].get_child(0).get_children():
			l.add_theme_color_override("font_color", Color.WHITE if on else MenuStyle.colour(&"ink"))


func _gui_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key and key.pressed and _type(key):
		accept_event()
		return
	if event.is_action_pressed("ui_accept") and not event.is_echo():
		accept_event()
		_finish()
		return
	for act: String in ["ui_up", "ui_down", "ui_left", "ui_right"]:
		if event.is_action(act):
			accept_event()
			# A stick sends many events while it moves; only the first counts.
			if event.is_action_pressed(act) and _held != act:
				_held = act
				_held_time = -REPEAT_DELAY
				set_process(true)
				_do(act)


func _process(delta: float) -> void:
	if not Input.is_action_pressed(_held):
		_held = ""
		set_process(false)
		return
	_held_time += delta
	if _held_time >= REPEAT_EVERY:
		_held_time = 0.0
		_do(_held)


func _do(act: String) -> void:
	match act:
		"ui_up": _turn(1)
		"ui_down": _turn(-1)
		"ui_left": _move(-1)
		"ui_right": _move(1)


func _turn(by: int) -> void:
	_picked[_slot] = wrapi(_picked[_slot] + by, 0, LETTERS.length())
	AudioManager.play_hover()
	_refresh()


func _move(by: int) -> void:
	_slot = clampi(_slot + by, 0, 2)
	AudioManager.play_hover()
	_refresh()


func _type(key: InputEventKey) -> bool:
	if key.keycode == KEY_BACKSPACE:
		_move(-1)
		return true
	var at := LETTERS.find(char(key.unicode).to_upper()) if key.unicode > 32 else -1
	if at < 0:
		return false
	_picked[_slot] = at
	_slot = mini(_slot + 1, 2)
	AudioManager.play_keystroke()
	_refresh()
	return true


func _on_slot_mouse(event: InputEvent, i: int) -> void:
	var click := event as InputEventMouseButton
	if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		_slot = i
		_turn(1 if click.position.y < _plates[i].size.y / 2.0 else -1)


func _finish() -> void:
	AudioManager.play_select()
	_on_done.call(LETTERS[_picked[0]] + LETTERS[_picked[1]] + LETTERS[_picked[2]])
