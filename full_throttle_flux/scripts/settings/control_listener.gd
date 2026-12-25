class_name ControlListener
extends Node
## Waits for the player to press or move something and says what it was. While
## it is in the tree it swallows every key and controller event, so the menu
## behind it doesn't react. The mouse stays free for buttons on screen.
##
## A control counts once it is let go again. What is already held when listening
## starts, like the button that opened it, is ignored.

## `device` and `binding` as in Controls.
signal heard(device: String, binding: String)
## Nothing for `seconds`, or Esc.
signal gave_up

## Share of its way an axis must move to count, and to count as let go.
const MOVED_AT := 0.5
const BACK_AT := 0.3
## A lever without a spring never comes back; don't wait for it for ever.
const LET_GO_SECONDS := 1.5

## Only listen to this device. Leave out for any device.
var device := ANY
var seconds := 5.0
## Off while the player may want to choose Esc itself.
var esc_gives_up := true

const ANY := "any"

var _deadline := 0
var _rests := {}   # Vector2i(joypad id, axis) -> -1, 0 or 1
var _held := {}    # axes that were already away from rest
var _found := []   # [device, binding]
var _found_event: InputEvent


func _ready() -> void:
	_deadline = Time.get_ticks_msec() + roundi(seconds * 1000.0)
	for id: int in Controls.pads:
		for axis in JOY_AXIS_MAX:
			var value: Variant = Controls.axis_value(id, axis)
			if value != null:
				_travel(id, axis, value)
				if absf(value) > BACK_AT and Controls.is_known(id):
					_held[Vector2i(id, axis)] = true


## Clock time: the game may be paused or running in slow motion.
func _process(_delta: float) -> void:
	if Time.get_ticks_msec() < _deadline:
		return
	if _found.is_empty():
		_stop()
		gave_up.emit()
	else:
		_finish()


func _input(event: InputEvent) -> void:
	if event is InputEventMouse:
		return
	get_viewport().set_input_as_handled()
	if not _found.is_empty():
		if _is_let_go(event):
			_finish()
	elif event is InputEventKey and event.keycode == KEY_ESCAPE and esc_gives_up:
		if event.pressed and not event.is_echo():
			_stop()
			gave_up.emit()
	else:
		_listen(event)


func _listen(event: InputEvent) -> void:
	var from := Controls.KEYBOARD if event is InputEventKey else Controls.device_of(event.device)
	if event is InputEventAction or (device != ANY and device != from):
		return
	if event is InputEventKey:
		if event.pressed and not event.is_echo() and event.physical_keycode != 0:
			_found = [from, "key %d" % event.physical_keycode]
	elif event is InputEventJoypadButton:
		if event.pressed:
			_found = [from, "button %d" % event.button_index]
	elif event is InputEventJoypadMotion:
		var at := Vector2i(event.device, event.axis)
		var travel := _travel(event.device, event.axis, event.axis_value)
		if _held.has(at):
			if absf(travel) < BACK_AT:
				_held.erase(at)
		elif absf(travel) >= MOVED_AT:
			_found = [from, "axis %d %d %d" % [event.axis, signf(travel), _rests[at]]]
	if not _found.is_empty():
		_found_event = event
		_deadline = Time.get_ticks_msec() + roundi(LET_GO_SECONDS * 1000.0)


## How far an axis is from its rest position, -1..1. The first value seen while
## listening is the rest position: a pedal may rest at either end of its range.
func _travel(id: int, axis: int, value: float) -> float:
	var at := Vector2i(id, axis)
	if not _rests.has(at):
		_rests[at] = 0 if Controls.is_known(id) or absf(value) < 0.75 else signi(roundi(value))
	var rest: int = _rests[at]
	return (value - rest) / (2.0 if rest != 0 else 1.0)


func _is_let_go(event: InputEvent) -> bool:
	if event.get_class() != _found_event.get_class() or event.device != _found_event.device:
		return false
	if event is InputEventKey:
		return not event.pressed and event.physical_keycode == _found_event.physical_keycode
	if event is InputEventJoypadButton:
		return not event.pressed and event.button_index == _found_event.button_index
	return event is InputEventJoypadMotion and event.axis == _found_event.axis \
			and absf(_travel(event.device, event.axis, event.axis_value)) < BACK_AT


func _finish() -> void:
	_stop()
	heard.emit(_found[0], _found[1])


func _stop() -> void:
	set_process(false)
	set_process_input(false)
	queue_free()
