class_name ControlNames
## What the player calls a control: the letter printed on their own keyboard, or
## the name on their kind of controller. Bindings are written as in Controls.

enum Style { XBOX, PLAYSTATION, NINTENDO }

## By JoyButton: 0 to 14, as they sit on an Xbox controller.
const BUTTONS := {
	Style.XBOX: ["A", "B", "X", "Y", "View", "Xbox", "Menu", "Left stick press", "Right stick press",
			"LB", "RB", "D-pad up", "D-pad down", "D-pad left", "D-pad right"],
	Style.PLAYSTATION: ["Cross", "Circle", "Square", "Triangle", "Share", "PS", "Options", "L3", "R3",
			"L1", "R1", "D-pad up", "D-pad down", "D-pad left", "D-pad right"],
	# Nintendo prints B on the bottom button and A on the right one.
	Style.NINTENDO: ["B", "A", "Y", "X", "Minus", "Home", "Plus", "Left stick press", "Right stick press",
			"L", "R", "D-pad up", "D-pad down", "D-pad left", "D-pad right"],
}
const TRIGGERS := {
	Style.XBOX: ["LT", "RT"], Style.PLAYSTATION: ["L2", "R2"], Style.NINTENDO: ["ZL", "ZR"],
}
## By axis: towards -1, towards +1.
const STICKS := [["Left stick left", "Left stick right"], ["Left stick up", "Left stick down"],
	["Right stick left", "Right stick right"], ["Right stick up", "Right stick down"]]


static func style_of(pad_name: String) -> Style:
	var pad := pad_name.to_lower()
	for word: String in ["ps3", "ps4", "ps5", "dualshock", "dualsense", "playstation"]:
		if pad.contains(word):
			return Style.PLAYSTATION
	for word: String in ["nintendo", "switch", "joy-con"]:
		if pad.contains(word):
			return Style.NINTENDO
	return Style.XBOX


## `known` = Godot has a layout for this controller. On other devices the
## numbers mean nothing in particular, so they stay numbers.
static func of(binding: String, pad_name := "", known := true) -> String:
	var part := binding.split(" ")
	match part[0]:
		"key":
			return key(int(part[1]) as Key)
		"button":
			return button(int(part[1]), pad_name) if known else "Button " + part[1]
		"axis":
			var number := int(part[1])
			var positive := int(part[2]) > 0
			if known and number < 4:
				return STICKS[number][int(positive)]
			if known and number < 6:
				return TRIGGERS[style_of(pad_name)][number - 4]
			return "Axis %d %s" % [number, "+" if positive else "−"]
	return ""


static func button(number: int, pad_name: String) -> String:
	var names: Array = BUTTONS[style_of(pad_name)]
	return names[number] if number < names.size() else "Button %d" % number


## `physical` is a place on the keyboard; the answer is what is printed there.
static func key(physical: Key) -> String:
	var printed := physical
	if physical & KEY_SPECIAL == 0 and DisplayServer.get_name() != "headless":
		printed = DisplayServer.keyboard_get_label_from_physical(physical)
		# Accent keys have no label; their key code is the accent.
		if printed == physical:
			printed = DisplayServer.keyboard_get_keycode_from_physical(physical)
	if printed > KEY_SPACE and printed & KEY_SPECIAL == 0:
		return char(printed).to_upper()
	var text := OS.get_keycode_string(printed)
	if text.begins_with("Kp "):
		return "Numpad " + text.trim_prefix("Kp ")
	return {"Escape": "Esc", "PageUp": "Page up", "PageDown": "Page down", "CapsLock": "Caps Lock"}.get(text, text)
