class_name MenuHost
extends Control
## Shows MenuPages: a stack with the open page on top. Handles what every page
## shares: back, dialogs, and the button names at the bottom right, which follow
## the device in use.
##
##   host.open(SettingsPage.new())     B on that page returns here
##   host.ask("Quit", "Leave the game?", ["Quit", "Stay"], quit_or_stay, 1)

## True while the player's last input came from a controller. Shared by every
## host, so a new scene starts with the right button names.
static var using_pad := false
static var _device := 0
static var _device_known := false

## Set before opening a page when the menu lies over a race: pages then show
## the race behind them instead of a picture.
var over_game := false

var _stack: Array[MenuPage] = []
var _prompt_bar: PanelContainer
var _prompt_row: HBoxContainer
var _prompt_fade: Tween
var _dialog: Control
var _dialog_rows: Array[MenuRow] = []
var _dialog_cancel := Callable()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not _device_known:
		_device_known = true
		var pads := Input.get_connected_joypads()
		using_pad = not pads.is_empty()
		_device = pads[0] if using_pad else 0
	_build_prompt_bar()
	Settings.changed.connect(_on_setting_changed)


func current() -> MenuPage:
	return _stack[-1] if not _stack.is_empty() else null


func open(page: MenuPage) -> void:
	if current():
		remove_child(current())
	page.host = self
	_stack.append(page)
	_show_top()


## Opens `page` in place of the current one, so back never returns to that.
func replace(page: MenuPage) -> void:
	var old: MenuPage = _stack.pop_back()
	if old:
		remove_child(old)
		old.queue_free()
	open(page)


## Closes the top page. The first page stays.
func back() -> void:
	if _stack.size() < 2:
		return
	AudioManager.play_back()
	var page: MenuPage = _stack.pop_back()
	remove_child(page)
	page.queue_free()
	_show_top()


func _show_top() -> void:
	var page := current()
	if page.is_node_ready():
		# Settings may have changed on the page that was on top.
		page.rebuild()
	add_child(page)
	move_child(page, 0)
	page.take_focus()
	_show_prompts()
	if Settings.get_value("look/motion"):
		# Two tweens: a page that redraws itself gets a new frame, which ends the
		# slide but must not end the fade.
		page.create_tween().tween_property(page, "modulate:a", 1.0, 0.12).from(0.0)
		var x := page.frame.position.x
		page.frame.create_tween().set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC) \
				.tween_property(page.frame, "position:x", x, 0.18).from(x - 40.0)


func _exit_tree() -> void:
	# Pages under the top one aren't in the tree, so nothing else frees them.
	for page in _stack:
		if not page.is_inside_tree():
			page.queue_free()


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key in ["look/dark", "look/text_size"] and current():
		# Not while the row that changed it is still handling its input.
		(func() -> void:
			current().refresh()
			_show_prompts()).call_deferred()


# --- Input --------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	var pad := event is InputEventJoypadButton \
			or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.5)
	var other := event is InputEventKey or event is InputEventMouseButton
	if (pad and (not using_pad or event.device != _device)) or (other and using_pad):
		note_device(event)
		_show_prompts()


## Remembers which device the player is using. Outside menus the race calls it.
static func note_device(event: InputEvent) -> void:
	using_pad = event is InputEventJoypadButton or event is InputEventJoypadMotion
	_device = event.device if using_pad else 0


static func device() -> int:
	return _device


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel") or event.is_echo() or current() == null:
		return
	get_viewport().set_input_as_handled()
	if _dialog:
		_close_dialog()
	else:
		current().back()


# --- Dialogs ------------------------------------------------------------------

## A question over the page. `on_answer` gets the position of the chosen answer;
## back closes the dialog without calling it. For anything that can't be undone,
## make `preselected` the safe answer.
func ask(heading: String, text: String, answers: Array[String], on_answer := Callable(), preselected := 0) -> void:
	_close_dialog(false)
	_dialog = Control.new()
	add_child(_dialog)
	_dialog.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(0.07, 0.047, 0.086, 0.72)
	_dialog.add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var centre := CenterContainer.new()
	_dialog.add_child(centre)
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var plate := MenuPlate.create(Rect2(0, 0, 1040, 0), heading)
	centre.add_child(plate)
	var words := plate.add_area(34)
	words.add_child(MenuStyle.paragraph(text, 34, MenuStyle.colour(&"ink")))
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 16)
	plate.add_area(28).add_child(buttons)
	_dialog_rows.clear()
	for i in answers.size():
		var r := MenuRow.action(answers[i], func() -> void:
			_close_dialog(false)
			if on_answer.is_valid():
				on_answer.call(i)).sized(70, 32).as_button()
		buttons.add_child(r)
		_dialog_rows.append(r)
	for i in answers.size():
		var r := _dialog_rows[i]
		var before := r.get_path_to(_dialog_rows[i - 1])
		var after := r.get_path_to(_dialog_rows[(i + 1) % answers.size()])
		r.focus_neighbor_left = before
		r.focus_neighbor_top = before
		r.focus_neighbor_right = after
		r.focus_neighbor_bottom = after
	_dialog_rows[preselected].grab_focus()
	for r in _dialog_rows:
		r.focus_entered.connect(AudioManager.play_hover)
	_show_prompts()


func _close_dialog(sound := true) -> void:
	if _dialog == null:
		return
	if sound:
		AudioManager.play_back()
	remove_child(_dialog)
	_dialog.queue_free()
	_dialog = null
	current().take_focus()
	_show_prompts()


# --- Button names -------------------------------------------------------------

func _build_prompt_bar() -> void:
	_prompt_bar = PanelContainer.new()
	_prompt_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_bar.add_theme_stylebox_override("panel", MenuStyle.pad(
			MenuStyle.box(Color(MenuStyle.DARK, 0.9), 20), 26, 8, 26, 8))
	ScreenFit.pin(_prompt_bar, Vector2(1, 1), Rect2(1860, 1050, 0, 0))
	_prompt_bar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_prompt_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_prompt_row = HBoxContainer.new()
	_prompt_row.add_theme_constant_override("separation", 34)
	_prompt_bar.add_child(_prompt_row)
	add_child(_prompt_bar)


func _show_prompts() -> void:
	if _prompt_row == null or current() == null:
		return
	if _prompt_fade:
		_prompt_fade.kill()
	_prompt_bar.modulate.a = 1.0
	for c in _prompt_row.get_children():
		_prompt_row.remove_child(c)
		c.queue_free()
	for p: Array in current().prompts():
		var pair := HBoxContainer.new()
		pair.add_theme_constant_override("separation", 10)
		var key := MenuStyle.label(control_name(p[0]), 27, 700, MenuStyle.DARK)
		key.add_theme_stylebox_override("normal", MenuStyle.pad(MenuStyle.box(Color.WHITE, 9), 13, 0, 13, 0))
		(key.get_theme_stylebox("normal") as StyleBoxFlat).corner_radius_top_left = 9
		pair.add_child(key)
		pair.add_child(MenuStyle.label(p[1], 27))
		_prompt_row.add_child(pair)
	_prompt_bar.visible = _prompt_row.get_child_count() > 0


## Shows the button names, then fades them out after `seconds`.
func fade_prompts(seconds: float) -> void:
	_show_prompts()
	_prompt_fade = create_tween()
	_prompt_fade.tween_interval(seconds)
	_prompt_fade.tween_property(_prompt_bar, "modulate:a", 0.0, 0.6)


## What "accept", "back", "clear", "move", "view" or "sides" is called on the device in use.
static func control_name(control: String) -> String:
	if control == "any":
		return "Any button" if using_pad else "Any key"
	if control == "view":
		var on := Controls.device_of(_device) if using_pad else Controls.KEYBOARD
		return Controls.binding_name(on, Controls.binding(on, "change_view", 0))
	if control == "sides" and using_pad:
		var pad := Controls.pad_name(_device)
		return "%s / %s" % [ControlNames.button(JOY_BUTTON_LEFT_SHOULDER, pad), ControlNames.button(JOY_BUTTON_RIGHT_SHOULDER, pad)]
	if not using_pad:
		return {"sides": "Left / Right", "accept": "Enter", "back": "Esc", "clear": "Delete", "move": "Arrows"}[control]
	if control == "move":
		return "D-pad"
	var button: JoyButton = {"accept": JOY_BUTTON_A, "back": JOY_BUTTON_B, "clear": JOY_BUTTON_X}[control]
	return ControlNames.button(button, Controls.pad_name(_device))
