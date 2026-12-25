class_name ControlsPage
extends MenuPage
## Every action with its two slots, for one device at a time. A on a slot listens
## for the new control. Works over a paused race too.

## Empty until the first build, which opens on the device in use.
var device := ""

var _slot := 0
var _actions: Array[String] = []
var _listener: ControlListener


func prompts() -> Array:
	if is_instance_valid(_listener):
		return []
	return [["move", "Move"], ["accept", "Change control"], ["clear", "Clear"], ["back", "Back"]]


func _enter_tree() -> void:
	Controls.changed.connect(_on_controls_changed)


func _exit_tree() -> void:
	Controls.changed.disconnect(_on_controls_changed)


## A new binding, or a controller was plugged in or out.
func _on_controls_changed() -> void:
	# Not while a row or dialog is still handling its input.
	(func() -> void:
		if is_inside_tree():
			rebuild()
			if host._dialog == null:
				take_focus()).call_deferred()


func _build() -> void:
	var devices := Controls.devices()
	if device == "" and MenuHost.using_pad:
		device = Controls.device_of(MenuHost._device)
	if device not in devices:
		device = Controls.KEYBOARD
	var names: Array[String] = []
	for d in devices:
		names.append(Controls.device_name(d))

	var list: Array[MenuRow] = [MenuRow.choice("Device", names, devices.find(device), func(i: int) -> void:
		device = devices[i]
		_on_controls_changed())]
	_actions = Controls.actions_in_use()
	for action in _actions:
		var held_by: Array[String] = []
		for slot in Controls.SLOTS:
			held_by.append(Controls.binding_name(device, Controls.binding(device, action, slot)))
		list.append(MenuRow.control(Controls.action_name(action), held_by, _slot, _pick_slot, _listen.bind(action)))
	list.append(MenuRow.link("Set up step by step", func() -> void:
		host.open(ControlsWizardPage.new(func(d: String) -> void: device = d))))
	var tuning := MenuRow.link("Sticks and pedals", func() -> void: host.open(TuningPage.new(device)))
	list.append(tuning.not_yet("Controllers only") if device == Controls.KEYBOARD else tuning)
	list.append(MenuRow.action("Reset this device", _ask_reset))

	add_backdrop()
	# With large text the list takes the whole screen and scrolls.
	var wide := MenuStyle.is_wide()
	var plate := MenuPlate.create(Rect2(60, 40, 1800 if wide else 1190, 880 if wide else 0), "Controls")
	var area := plate.add_scroll() if wide else plate.add_area()
	for r in list:
		area.add_child(r.sized(54, 30, MenuRow.chip_size().x * 2.0 + 20.0))
	frame.add_child(plate)
	use_rows(list)
	if wide:
		return

	var side := add_dark_panel(Rect2(1290, 40, 570, 0))
	side.add_child(MenuStyle.label("Try it", 38, 600))
	side.add_child(MenuStyle.paragraph("Move your controls. The bars show what the game receives.", 30))
	side.add_child(LiveBar.game_input())
	side.add_child(MenuStyle.paragraph("%s always work in menus, so you can’t lock yourself out." % (
			"Arrows, Enter and Esc" if device == Controls.KEYBOARD else "D-pad, %s and %s" % [
			Controls.binding_name(device, "button 0"), Controls.binding_name(device, "button 1")]), 30))
	if devices.size() == 1:
		side.add_child(MenuStyle.paragraph("Connect a controller to change its controls here.", 30))


## Every row shows the same slot, so up and down stay in one column.
func _pick_slot(slot: int) -> void:
	_slot = slot
	for r in rows:
		if r.kind == MenuRow.Kind.CONTROL:
			r.value = slot


func _unhandled_input(event: InputEvent) -> void:
	var clear: bool = (event is InputEventKey and event.keycode in [KEY_DELETE, KEY_BACKSPACE] and not event.is_echo()) \
			or (event is InputEventJoypadButton and event.button_index == JOY_BUTTON_X)
	if clear and event.is_pressed() and host._dialog == null and rows[focused].kind == MenuRow.Kind.CONTROL:
		get_viewport().set_input_as_handled()
		_clear(_actions[focused - 1])


# --- Changing one control -------------------------------------------------------

func _listen(action: String) -> void:
	var keyboard := device == Controls.KEYBOARD
	_listener = ControlListener.new()
	_listener.device = device
	# Esc is what most people want back on Pause.
	_listener.esc_gives_up = not (keyboard and action == "pause")
	_listener.heard.connect(func(_d: String, value: String) -> void:
		_listener = null
		host._close_dialog(false)
		_assign(action, value))
	_listener.gave_up.connect(func() -> void:
		_listener = null
		host._close_dialog())
	var text := "Press the key you want to use." if keyboard \
			else "Press or move the control you want to use, then let go."
	text += " This closes by itself after %d seconds if you do nothing." % _listener.seconds
	if _listener.esc_gives_up:
		text += " Esc cancels."
	var answers: Array[String] = ["Cancel"]
	if Controls.binding(device, action, _slot) != "":
		answers.push_front("Clear this slot")
	host.add_child(_listener)
	host.ask(Controls.action_name(action), text, answers, func(answer: int) -> void:
		_listener.free()
		if answers[answer] != "Cancel":
			_clear(action))
	# The answers are for the mouse: keys and buttons go to the listener.
	get_viewport().gui_release_focus()


func _clear(action: String) -> void:
	if not Controls.set_binding(device, action, _slot, ""):
		host.ask("Pause", "Pause always needs at least one control on every device.", ["OK"])


func _assign(action: String, value: String) -> void:
	var old := Controls.binding(device, action, _slot)
	var other_uses := Controls.uses_of(device, value).filter(func(u: Array) -> bool:
		return u[0] != action and u[0] in _actions)
	# Already on this action: put it in this slot, and what was here in the other.
	if Controls.same_control(Controls.binding(device, action, 1 - _slot), value):
		var both: Array = [old, old]
		both[_slot] = value
		Controls.set_bindings(device, {action: both})
		return
	if other_uses.is_empty() or Controls.same_control(old, value):
		Controls.set_binding(device, action, _slot, value)
		return

	var swapped := {}
	var used_for: Array[String] = []
	for u: Array in other_uses:
		if not swapped.has(u[0]):
			swapped[u[0]] = [Controls.binding(device, u[0], 0), Controls.binding(device, u[0], 1)]
			used_for.append(Controls.action_name(u[0]).to_lower())
		swapped[u[0]][u[1]] = old
	var text := "%s is used for %s." % [Controls.binding_name(device, value), " and ".join(used_for)]
	var answers: Array[String] = ["Use for both", "Cancel"]
	if swapped.has("pause") and swapped["pause"].count("") == Controls.SLOTS:
		text += " Pause always needs a control, so give it another one first if you want to move this."
	else:
		answers.push_front("Swap them" if old != "" else "Move it here")
	host.ask("Already in use", text, answers, func(answer: int) -> void:
		if answers[answer] == "Use for both":
			Controls.set_binding(device, action, _slot, value)
		elif answers[answer] != "Cancel":
			swapped[action] = [Controls.binding(device, action, 0), Controls.binding(device, action, 1)]
			swapped[action][_slot] = value
			Controls.set_bindings(device, swapped))


func _ask_reset() -> void:
	host.ask("Reset this device", "Put the keyboard controls back to their defaults?" if device == Controls.KEYBOARD
			else "Put the controls of this controller back to their defaults? This includes Sticks and pedals.",
			["Reset", "Cancel"], func(answer: int) -> void:
		if answer == 0:
			Controls.reset_device(device), 1)
