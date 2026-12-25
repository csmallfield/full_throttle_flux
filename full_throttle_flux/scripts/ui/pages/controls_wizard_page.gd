class_name ControlsWizardPage
extends MenuPage
## Step by step setup: names one action at a time and takes whatever moves, on
## any device. Nothing changes until Save at the end.
##
## While it listens, every key and button is a possible answer, so only the mouse
## can reach the choices. Esc, or doing nothing for a while, hands them back.

const SECONDS := 6.0
const AXES := 6

var _on_saved: Callable
var _step := 0
var _actions := Controls.actions_in_use()
var _chosen := []   # per action [device, binding], empty = skipped
var _message := ""
var _listener: ControlListener
var _last_pad := -1


## `on_saved` gets the first device that was used.
func _init(on_saved: Callable) -> void:
	_on_saved = on_saved
	_chosen.resize(_actions.size())
	_chosen.fill([])


func prompts() -> Array:
	if not is_instance_valid(_listener):
		return super()
	return [] if MenuHost.using_pad else [["back", "Skip or go back"]]


func _ready() -> void:
	super()
	get_window().window_input.connect(_on_window_input)
	_go_to(0)


func _exit_tree() -> void:
	if is_instance_valid(_listener):
		_listener.queue_free()


func take_focus() -> void:
	if not is_instance_valid(_listener):
		super()


func back() -> void:
	if _chosen.all(func(c: Array) -> bool: return c.is_empty()):
		host.back()
		return
	host.ask("Stop setup", "Your new controls are not saved yet.", ["Stop", "Carry on"], func(answer: int) -> void:
		if answer == 0:
			host.back(), 1)


# --- Steps ----------------------------------------------------------------------

func _go_to(step: int, message := "") -> void:
	_step = step
	_message = message
	focused = 0
	_stop_listening()
	if _step < _actions.size():
		_listener = ControlListener.new()
		_listener.seconds = SECONDS
		_listener.heard.connect(_on_heard)
		_listener.gave_up.connect(_show_choices)
		host.add_child(_listener)
	_redraw()


func _stop_listening() -> void:
	if is_instance_valid(_listener):
		_listener.free()


func _show_choices() -> void:
	_listener = null
	_redraw()


func _redraw() -> void:
	# Not while a row is still handling the click that brought us here.
	(func() -> void:
		if is_inside_tree():
			rebuild()
			take_focus()
			host._show_prompts()).call_deferred()


func _on_heard(device: String, value: String) -> void:
	for i in _chosen.size():
		if i != _step and _chosen[i] and _chosen[i][0] == device and Controls.same_control(_chosen[i][1], value):
			_next(_step, "%s is already used for %s. Use something else." % [
					Controls.binding_name(device, value), Controls.action_name(_actions[i]).to_lower()])
			return
	_chosen[_step] = [device, value]
	_next(_step + 1)


## A listener that is done frees itself; it is still busy with the last event here.
func _next(step: int, message := "") -> void:
	_listener = null
	_go_to(step, message)


func _skip() -> void:
	_chosen[_step] = []
	_go_to(_step + 1)


## A device that was used gets exactly what was chosen. Its skipped actions stay
## as they were, except for controls that have a new job now.
func _save() -> void:
	var devices := {}
	for c: Array in _chosen:
		if c:
			devices[c[0]] = true
	for device: String in devices:
		var mine := _chosen.filter(func(c: Array) -> bool: return c and c[0] == device)
		var changes := {}
		for i in _chosen.size():
			var action := _actions[i]
			if _chosen[i] in mine:
				changes[action] = [_chosen[i][1], ""]
				continue
			var before := [Controls.binding(device, action, 0), Controls.binding(device, action, 1)]
			var slots := before.duplicate()
			for slot in slots.size():
				if mine.any(func(c: Array) -> bool: return Controls.same_control(c[1], slots[slot])):
					slots[slot] = ""
			if slots != before and (action != "pause" or slots.count("") < slots.size()):
				changes[action] = slots
		Controls.set_bindings(device, changes)
	if not devices.is_empty():
		_on_saved.call(devices.keys()[0])
	host.back()


# --- Drawing --------------------------------------------------------------------

func _build() -> void:
	add_backdrop()
	if _step >= _actions.size():
		_build_summary()
		return
	var plate := MenuPlate.create(_plate_rect(), "Step %d of %d" % [_step + 1, _actions.size()])
	var area := plate.add_area(44)
	area.add_theme_constant_override("separation", 20)
	var ink := MenuStyle.colour(&"ink")
	var soft := MenuStyle.colour(&"soft")
	area.add_child(MenuStyle.title(Controls.action_name(_actions[_step]), 64, ink))
	var listening := is_instance_valid(_listener)
	if listening:
		area.add_child(MenuStyle.paragraph("Move or press whatever you want to use, then let go. Any wheel, pedal, stick, switch or button works.", 34, ink))
		area.add_child(MenuStyle.paragraph(_message if _message != "" \
				else "To skip this one or go back, press Esc or do nothing for %d seconds." % SECONDS, 28,
				MenuStyle.colour(&"accent") if _message != "" else soft))
	else:
		area.add_child(MenuStyle.paragraph("Not listening right now. What would you like to do?", 34, ink))
		var before: Array = _chosen[_step]
		area.add_child(MenuStyle.paragraph("Chosen before: %s." % Controls.binding_name(before[0], before[1]) \
				if before else "Skip leaves this action as it is.", 28, soft))
	# With large text there is no room for the raw signals.
	if Controls.devices().size() > 1 and not MenuStyle.is_wide():
		_build_raw(area)
	var list: Array[MenuRow] = []
	if not listening:
		list.append(MenuRow.action("Listen again", _go_to.bind(_step)))
	list.append(MenuRow.action("Skip this one", _skip))
	if _step > 0:
		list.append(MenuRow.action("Go back a step", _go_to.bind(_step - 1)))
	_add_buttons(area, list)
	frame.add_child(plate)


func _plate_rect() -> Rect2:
	return Rect2(60, 40, 1800, 0) if MenuStyle.is_wide() else Rect2(360, 130, 1200, 0)


## The bare signals, so that someone with an unusual device can see it works.
func _build_raw(area: VBoxContainer) -> void:
	var name_ := Controls.pad_name(_last_pad)
	area.add_child(MenuStyle.paragraph("What your %s is sending" % (name_ if name_ != "" else "controller"), 28, MenuStyle.colour(&"soft")))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 40)
	grid.add_theme_constant_override("v_separation", 0)
	area.add_child(grid)
	for axis in AXES:
		grid.add_child(LiveBar.create("Axis %d" % axis, func() -> float:
			var v: Variant = Controls.axis_value(_last_pad, axis)
			return v if v != null else 0.0,
			true, 100, MenuStyle.colour(&"ink"), MenuStyle.colour(&"track"), MenuStyle.PINK))


func _on_window_input(event: InputEvent) -> void:
	if event is InputEventJoypadMotion and event.device != _last_pad and absf(event.axis_value) > 0.2:
		_last_pad = event.device
		_redraw()


func _build_summary() -> void:
	var plate := MenuPlate.create(_plate_rect(), "All done")
	var area := plate.add_area(44)
	area.add_theme_constant_override("separation", 20)
	var ink := MenuStyle.colour(&"ink")
	area.add_child(MenuStyle.title("Check your controls", 46, ink))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 60)
	grid.add_theme_constant_override("v_separation", 4)
	area.add_child(grid)
	for i in _chosen.size():
		var c: Array = _chosen[i]
		var line := HBoxContainer.new()
		line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name_label := MenuStyle.label(Controls.action_name(_actions[i]), 30, 500, ink)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(name_label)
		line.add_child(MenuStyle.label(Controls.binding_name(c[0], c[1]) if c else "Not changed", 30,
				600 if c else 500, ink if c else MenuStyle.colour(&"soft")))
		grid.add_child(line)
	area.add_child(MenuStyle.paragraph("Nothing is saved until you choose Save.", 28, MenuStyle.colour(&"soft")))
	_add_buttons(area, [MenuRow.action("Save", _save), MenuRow.action("Go back a step", _go_to.bind(_step - 1))])
	frame.add_child(plate)


func _add_buttons(area: VBoxContainer, list: Array[MenuRow]) -> void:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	area.add_child(h)
	for r in list:
		h.add_child(r.sized(66, 32).as_button())
	use_rows(list)


## The choices stand side by side, so left and right move between them too.
func _link_rows() -> void:
	super()
	for r in rows:
		r.focus_neighbor_left = r.focus_neighbor_top
		r.focus_neighbor_right = r.focus_neighbor_bottom
