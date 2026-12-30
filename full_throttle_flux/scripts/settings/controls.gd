extends Node
## Who does what: the player's controls (autoload "Controls").
##
##   Controls.strength("steer_left")   0..1, from every device at once
##   Controls.throttle()               the same for Accelerate, after the Hold /
##                                     Toggle / Automatic setting
##   event.is_action_pressed("pause")  still works for the on/off actions
##
## Every device has its own two slots per action and its own tuning. A device is
## KEYBOARD or the GUID of a controller, so each kind of controller keeps its
## setup when it is unplugged. The defaults are the events in project.godot.
##
## Keys and buttons go into Godot's InputMap. Axes are read here instead,
## because an InputMap axis always rests at zero and pedals often don't, and
## because its dead zone belongs to the action and not to the device.
##
## The ui_ actions are never touched, so the menus can't be locked.

## A binding, the tuning, or the list of devices changed.
signal changed

const FILE := "user://controls.cfg"
const KEYBOARD := "keyboard"
const ACTIONS: Array[String] = ["accelerate", "brake", "steer_left", "steer_right",
	"airbrake_left", "airbrake_right", "pitch_up", "pitch_down", "change_view", "pause", "quick_restart"]
const ACTION_NAMES: Array[String] = ["Accelerate", "Brake", "Steer left", "Steer right",
	"Airbrake left", "Airbrake right", "Pitch up", "Pitch down", "Change view", "Pause", "Quick restart"]
const SLOTS := 2

## Per device. Percent, except the switch. 20 is the dead zone the game was
## tuned with; sensitivity 50 leaves the stick as it is.
const TUNING := {"steer_start": 20, "steer_sensitivity": 50, "pedal_start": 20, "flip_pitch": false}

const STICK_ACTIONS: Array[String] = ["steer_left", "steer_right", "pitch_up", "pitch_down"]
## Actions the game takes from events. An axis can stand in for a button here.
const EVENT_ACTIONS: Array[String] = ["change_view", "pause", "quick_restart"]
## Added after players had setups of their own: the default control is left out
## on a device that already uses it for something else.
const LATER_ACTIONS: Array[String] = ["change_view"]
const PRESS_AT := 0.5
const RELEASE_AT := 0.4

const SAVE_DELAY := 0.5


## One axis binding of one connected controller.
class AxisFeed:
	var device: int
	var axis: int
	var direction: float
	var rest: float
	var action: int
	var start: float
	var curve: float
	var strength := 0.0


	## 0..1 for a raw axis value. Vector2 because it calculates in 32 bits, as
	## the engine's own dead zone does: the defaults give the very same numbers.
	func read(raw: float) -> float:
		var travel := (raw - rest) * direction / absf(direction - rest)
		var above := Vector2(travel, 1.0) - Vector2(start, start)
		return pow(clampf(above.x / above.y, 0.0, 1.0), curve)


## Controllers by joypad id: {guid, name, known}. `known` = Godot has a button
## layout for it, so its sticks and triggers rest at zero.
var pads := {}

## Device -> {action: [slot 1, slot 2], tuning key: value}, complete.
var _setups := {}
var _mapped := {}   # joypad id -> device whose setup is in the input map for it
var _defaults := {}   # KEYBOARD and "" (any controller), same shape
var _axis_values := {}   # Vector2i(joypad id, axis) -> last value it sent
var _feeds: Array[AxisFeed] = []
var _axis_strength := PackedFloat32Array()   # by action; 32 bits like the engine
var _axis_down := {}   # EVENT_ACTIONS an axis is holding down
var _file := ConfigFile.new()
var _dirty := false
var _save_in := 0.0

var _throttle_on := false
var _accelerate_was_down := false
var _throttle_frame := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	_axis_strength.resize(ACTIONS.size())
	_read_defaults()
	load_all()
	# Id 0 is always there, so a controller that never announced itself works.
	_find_pad(0)
	for id in Input.get_connected_joypads():
		_find_pad(id)
	Input.joy_connection_changed.connect(_on_pad_connection_changed)
	# Before any node can swallow the event, and also while the game is paused.
	get_window().window_input.connect(_on_window_input)


func _process(delta: float) -> void:
	_save_in -= delta
	if _save_in <= 0.0:
		flush()


func _exit_tree() -> void:
	flush()


func _notification(what: int) -> void:
	# Godot lets go of all keys and buttons here; do the same for axes.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and not _feeds.is_empty():
		for f in _feeds:
			f.strength = 0.0
		_add_up()


# --- For the game -------------------------------------------------------------

## How far the player presses `action`, 0..1: the strongest of all devices.
func strength(action: String) -> float:
	return maxf(Input.get_action_strength(action), _axis_strength[ACTIONS.find(action)])


## The actions that do something now. Letting go of Accelerate slows the ship, so
## Brake only has a job when there is nothing to let go of: Toggle and Automatic.
func actions_in_use() -> Array[String]:
	return ACTIONS.filter(func(a: String) -> bool: return a != "brake" or Settings.get_value("controls/throttle") != 0)


func action_name(action: String) -> String:
	return ACTION_NAMES[ACTIONS.find(action)]


## The player's throttle, 0..1. The ship calls this every physics frame while it
## can be driven, and release_throttle() while it can't.
func throttle() -> float:
	var mode: int = Settings.get_value("controls/throttle")
	var pressed := strength("accelerate")
	if mode == 0:
		return pressed
	var down := pressed > PRESS_AT
	var frame := Engine.get_physics_frames()
	# After a pause the button may still be down from choosing Resume.
	if frame - _throttle_frame > 1:
		_accelerate_was_down = down
	_throttle_frame = frame
	if down and not _accelerate_was_down:
		_throttle_on = not _throttle_on
	_accelerate_was_down = down
	# There is no button to let go of here, so the brake has to do it.
	return (1.0 - strength("brake")) if mode == 2 or _throttle_on else 0.0


## Toggle starts every race switched off. A button held through the countdown
## counts as pressed when the race starts.
func release_throttle() -> void:
	_throttle_on = false
	_accelerate_was_down = false
	_throttle_frame = Engine.get_physics_frames()


# --- Devices --------------------------------------------------------------------

## The keyboard and every kind of controller that is connected.
func devices() -> Array[String]:
	var list: Array[String] = [KEYBOARD]
	for id: int in pads:
		if pads[id].name != "" and pads[id].guid not in list:
			list.append(pads[id].guid)
	return list


func device_name(device: String) -> String:
	if device == KEYBOARD:
		return "Keyboard"
	var names: Array[String] = []
	for d in devices():
		if d == KEYBOARD:
			continue
		var n: String = _pad_of(d).name
		# Two kinds of controller can carry the same name.
		names.append(n)
		if d == device:
			return n if names.count(n) == 1 else "%s %d" % [n, names.count(n)]
	return "Controller"


## What a binding is called on this device, "" for an empty slot.
func binding_name(device: String, value: String) -> String:
	var pad := _pad_of(device)
	return ControlNames.of(value, pad.name, pad.known)


## Which device a joypad id is. Unknown ids get the default controls.
func device_of(id: int) -> String:
	return pads[id].guid if pads.has(id) else ""


func pad_name(id: int) -> String:
	return pads[id].name if pads.has(id) else ""


func is_known(id: int) -> bool:
	return pads.has(id) and pads[id].known


## Last value this axis sent, or null: a pedal says nothing until it moves.
func axis_value(id: int, joy_axis: int) -> Variant:
	return _axis_values.get(Vector2i(id, joy_axis))


func add_pad(id: int, guid: String, name_: String, known: bool) -> void:
	pads[id] = {guid = guid, name = name_, known = known}
	if not _mapped.has(id):
		_apply_device(guid, id)
	elif _setup(_mapped[id]) != _setup(guid):
		_apply()
	_mapped[id] = guid
	changed.emit()


## Its buttons stay in the input map: taking them out would also let go of what
## the player is holding on another device, in the middle of a race.
func remove_pad(id: int) -> void:
	pads.erase(id)
	for key: Vector2i in _axis_values.keys():
		if key.x == id:
			_axis_values.erase(key)
	if id == 0:
		pads[0] = {guid = "", name = "", known = true}
	_read_feeds()
	changed.emit()


func _on_pad_connection_changed(id: int, connected: bool) -> void:
	if connected:
		_find_pad(id)
	else:
		remove_pad(id)


## Asks Godot what is connected as `id`. A controller it knows nothing about has
## no GUID and no name, and gets the default controls.
func _find_pad(id: int) -> void:
	if id not in Input.get_connected_joypads():
		add_pad(id, "", "", true)
		return
	var n := Input.get_joy_name(id)
	# Windows hides the real name of Xbox style controllers behind this one.
	if n.begins_with("XInput"):
		n = Input.get_joy_info(id).get("raw_name", n)
	add_pad(id, Input.get_joy_guid(id), n, Input.is_joy_known(id))


func _pad_of(device: String) -> Dictionary:
	for id: int in pads:
		if pads[id].guid == device:
			return pads[id]
	return {guid = device, name = "", known = true}


# --- Setups ---------------------------------------------------------------------
# A binding is text, as it stands in the file:
#   ""             nothing
#   "key 87"       physical key
#   "button 0"     controller button
#   "axis 4 1 0"   axis 4, towards +1, resting at 0 (-1, 0 or 1)

func binding(device: String, action: String, slot: int) -> String:
	return _setup(device)[action][slot]


## False when refused: Pause always keeps a control.
func set_binding(device: String, action: String, slot: int, value: String) -> bool:
	var slots: Array = _setup(device)[action].duplicate()
	slots[slot] = value
	return set_bindings(device, {action: slots})


## Changes several actions in one go: {action: [slot 1, slot 2]}.
func set_bindings(device: String, actions: Dictionary) -> bool:
	if actions.has("pause") and actions["pause"].count("") == SLOTS:
		return false
	for action: String in actions:
		_store(device, action, actions[action])
	_apply()
	return true


## [action, slot] of every place on this device that uses the same control.
func uses_of(device: String, value: String) -> Array:
	var list := []
	for action in ACTIONS:
		for slot in SLOTS:
			if same_control(binding(device, action, slot), value):
				list.append([action, slot])
	return list


## The same key, button or half of an axis, whatever rest position was measured.
static func same_control(a: String, b: String) -> bool:
	if a.begins_with("axis") and b.begins_with("axis"):
		return a.get_slice(" ", 1) == b.get_slice(" ", 1) and a.get_slice(" ", 2) == b.get_slice(" ", 2)
	return a != "" and a == b


func tuning(device: String, key: String) -> Variant:
	return _setup(device)[key]


func set_tuning(device: String, key: String, value: Variant) -> void:
	_store(device, key, value)
	_apply()


func reset_device(device: String) -> void:
	_setups.erase(device)
	if _file.has_section(_section(device)):
		_file.erase_section(_section(device))
	_save_soon()
	_apply()


## Every device, also those that aren't connected.
func reset_all() -> void:
	_setups.clear()
	_file.clear()
	_save_soon()
	_apply()


func _setup(device: String) -> Dictionary:
	if not _setups.has(device):
		_setups[device] = _load_setup(device)
	return _setups[device]


func _store(device: String, key: String, value: Variant) -> void:
	_setup(device)[key] = value
	_file.set_value(_section(device), key, value)
	_save_soon()


func _defaults_of(device: String) -> Dictionary:
	return _defaults[KEYBOARD if device == KEYBOARD else ""]


## Defaults from the project's input map, before _apply() replaces it.
func _read_defaults() -> void:
	for kind: String in [KEYBOARD, ""]:
		_defaults[kind] = TUNING.duplicate()
		for action in ACTIONS:
			var slots := []
			for e in InputMap.action_get_events(action):
				var b := ""
				if e is InputEventKey and kind == KEYBOARD:
					b = "key %d" % (e.physical_keycode if e.physical_keycode else e.keycode)
				elif e is InputEventJoypadButton and kind == "":
					b = "button %d" % e.button_index
				elif e is InputEventJoypadMotion and kind == "":
					b = "axis %d %d 0" % [e.axis, signi(int(e.axis_value))]
				if b != "" and slots.size() < SLOTS:
					slots.append(b)
			while slots.size() < SLOTS:
				slots.append("")
			_defaults[kind][action] = slots


# --- Applying -------------------------------------------------------------------

func _apply() -> void:
	_feeds.clear()
	_mapped.clear()
	for action in ACTIONS:
		# Also lets go of the action, so nothing stays pressed that lost its button.
		InputMap.action_erase_events(action)
	_apply_device(KEYBOARD, -1)
	for id: int in pads:
		_apply_device(pads[id].guid, id)
		_mapped[id] = pads[id].guid
	_read_feeds()
	changed.emit()


func _read_feeds() -> void:
	for f in _feeds:
		var raw: Variant = axis_value(f.device, f.axis)
		f.strength = f.read(raw) if raw != null else 0.0
	_add_up()


func _apply_device(device: String, id: int) -> void:
	var setup := _setup(device)
	for i in ACTIONS.size():
		var target := i
		if setup.flip_pitch and ACTIONS[i].begins_with("pitch"):
			target = ACTIONS.find("pitch_down" if ACTIONS[i] == "pitch_up" else "pitch_up")
		for b: String in setup[ACTIONS[i]]:
			var event: InputEvent
			match b.get_slice(" ", 0):
				"key":
					event = InputEventKey.new()
					event.physical_keycode = int(b.get_slice(" ", 1))
				"button":
					event = InputEventJoypadButton.new()
					event.button_index = int(b.get_slice(" ", 1))
				"axis":
					_add_feed(setup, b, id, target)
			if event:
				event.device = id
				InputMap.action_add_event(ACTIONS[target], event)


func _add_feed(setup: Dictionary, b: String, id: int, action: int) -> void:
	var f := AxisFeed.new()
	f.device = id
	f.axis = int(b.get_slice(" ", 1))
	f.direction = float(b.get_slice(" ", 2))
	f.rest = float(b.get_slice(" ", 3))
	f.action = action
	var stick := ACTIONS[action] in STICK_ACTIONS
	f.start = minf(setup["steer_start" if stick else "pedal_start"] / 100.0, 0.95)
	# Bends the response instead of scaling it, so full lock stays full lock.
	f.curve = pow(2.0, (50 - setup.steer_sensitivity) / 50.0) if ACTIONS[action].begins_with("steer") else 1.0
	_feeds.append(f)


func _on_window_input(event: InputEvent) -> void:
	if not (event is InputEventJoypadMotion or event is InputEventJoypadButton):
		return
	if not pads.has(event.device):
		_find_pad(event.device)
	if event is InputEventJoypadMotion:
		_axis_values[Vector2i(event.device, event.axis)] = event.axis_value
		var used := false
		for f in _feeds:
			if f.device == event.device and f.axis == event.axis:
				f.strength = f.read(event.axis_value)
				used = true
		if used:
			_add_up()


## Strongest feed per action, and presses for the actions that are events.
func _add_up() -> void:
	_axis_strength.fill(0.0)
	for f in _feeds:
		_axis_strength[f.action] = maxf(_axis_strength[f.action], f.strength)
	for action in EVENT_ACTIONS:
		var i := ACTIONS.find(action)
		var was_down := _axis_down.has(action)
		var down := _axis_strength[i] > (RELEASE_AT if was_down else PRESS_AT)
		if down == was_down:
			continue
		if down:
			_axis_down[action] = true
		else:
			_axis_down.erase(action)
		var press := InputEventAction.new()
		press.action = action
		press.pressed = down
		Input.parse_input_event(press)


# --- File -----------------------------------------------------------------------

func load_all() -> void:
	_setups.clear()
	_file = ConfigFile.new()
	if FileAccess.file_exists(FILE) and _file.load(FILE) != OK:
		push_warning("Controls: %s is damaged; kept as .bad, using defaults" % FILE)
		DirAccess.rename_absolute(FILE, FILE + ".bad")
		_file = ConfigFile.new()
	_apply()


## Writes pending changes now. Runs by itself after a change and on quit.
func flush() -> void:
	set_process(false)
	if not _dirty:
		return
	_dirty = false
	# Write beside the real file and swap, so a crash can't leave half a file.
	var tmp := FILE + ".tmp"
	var err := _file.save(tmp)
	if err == OK:
		err = DirAccess.rename_absolute(tmp, FILE)
	if err != OK:
		push_error("Controls: could not save %s (%s)" % [FILE, error_string(err)])


func _save_soon() -> void:
	_dirty = true
	_save_in = SAVE_DELAY
	set_process(true)


static func _section(device: String) -> String:
	return device if device != "" else "controller"


## The device's setup from the file. Whatever doesn't fit becomes the default.
func _load_setup(device: String) -> Dictionary:
	var setup := _defaults_of(device).duplicate(true)
	for action in ACTIONS:
		var saved: Variant = _file.get_value(_section(device), action, setup[action])
		if saved is Array and saved.size() == SLOTS \
				and saved.all(func(b: Variant) -> bool: return b is String and _is_valid(device, b)) \
				and not (action == "pause" and saved.count("") == SLOTS):
			setup[action] = saved.duplicate()
	for action in LATER_ACTIONS:
		if _file.has_section_key(_section(device), action):
			continue
		for slot in SLOTS:
			for other in ACTIONS:
				if other != action and setup[other].any(same_control.bind(setup[action][slot])):
					setup[action][slot] = ""
	for key: String in TUNING:
		var saved: Variant = _file.get_value(_section(device), key, setup[key])
		if typeof(saved) == typeof(TUNING[key]):
			setup[key] = clampi(saved, 0, 100) if saved is int else saved
	return setup


static func _is_valid(device: String, b: String) -> bool:
	if b == "":
		return true
	var n := b.split_floats(" ")
	if device == KEYBOARD:
		return n.size() == 2 and b == "key %d" % n[1] and n[1] > 0
	if n.size() == 2:
		return b == "button %d" % n[1] and n[1] >= 0 and n[1] < JOY_BUTTON_MAX
	return n.size() == 4 and b == "axis %d %d %d" % [n[1], n[2], n[3]] \
			and n[1] >= 0 and n[1] < JOY_AXIS_MAX and absf(n[2]) == 1.0 and absf(n[3]) <= 1.0 and n[2] != n[3]
