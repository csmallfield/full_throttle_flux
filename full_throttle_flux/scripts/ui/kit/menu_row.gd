class_name MenuRow
extends PanelContainer
## One line of a menu. Five kinds, all driven by the same few controls:
##
##   MenuRow.action("Quit", quit)                       A runs it
##   MenuRow.link("Settings", open_settings)            A opens a page
##   MenuRow.choice("Laps", ["3 laps", "Endless"], 0, picked)   left / right change it
##   MenuRow.slider("Music", 80, changed)               left / right, 0-100
##   MenuRow.control("Brake", ["S", ""], 0, picked, change)     left / right pick a slot,
##                                                              A changes it
##
## setting() makes a choice or slider that reads and writes a Settings key.
## Any row can be greyed out with not_yet(); it can still be focused, so the
## help panel can say why.

## After the player changed the value.
signal value_changed

enum Kind { ACTION, LINK, CHOICE, SLIDER, CONTROL }

const REPEAT_DELAY := 0.4
const REPEAT_EVERY := 0.09
const SLIDER_STEP := 5

## Shown in the help panel while this row has the focus.
var help := ""
## Optional: returns a Control to show under the help text.
var help_extra := Callable()
var kind := Kind.ACTION
var value := 0
var options: Array[String] = []
var disabled := false

var _text := ""
var _tag := ""
var _group := ""
var _height := 60
var _text_size := 30
var _value_width := 430.0
var _group_width := 0.0
var _separator := false
var _button := false
var _shown_as := Callable()
var _on_accept := Callable()
var _on_change := Callable()

var _labels: Array[Label] = []       # follow the ink colour
var _soft_labels: Array[Label] = []  # group and tag
var _arrows: Array[Label] = []
var _chips: Array[Label] = []
var _value_label: Label
var _bar: Control
var _held := 0
var _held_time := 0.0


static func action(text: String, on_accept: Callable) -> MenuRow:
	return _create(Kind.ACTION, text, on_accept, Callable())


static func link(text: String, on_accept: Callable) -> MenuRow:
	return _create(Kind.LINK, text, on_accept, Callable())


## `on_change` gets the new position in `names`. A takes the next one, unless
## accepts() gives A something else to do.
static func choice(text: String, names: Array[String], selected: int, on_change: Callable) -> MenuRow:
	var r := _create(Kind.CHOICE, text, Callable(), on_change)
	r.options = names
	r.value = clampi(selected, 0, maxi(names.size() - 1, 0))
	return r


static func slider(text: String, percent: int, on_change: Callable) -> MenuRow:
	var r := _create(Kind.SLIDER, text, Callable(), on_change)
	r.value = percent
	return r


## `names` is what is in each slot, "" for an empty one. `value` is the slot the
## player is on; `on_accept` changes what is in it.
static func control(text: String, names: Array[String], slot: int, on_change: Callable, on_accept: Callable) -> MenuRow:
	var r := _create(Kind.CONTROL, text, on_accept, on_change)
	r.options = names
	r.value = slot
	return r


## A row for a saved setting: a choice when `names` is given, else a slider.
## `values` is what each name stands for; without it that is 0, 1, 2 and so on.
static func setting(text: String, key: String, names: Array[String] = [], values: Array = []) -> MenuRow:
	if names.is_empty():
		return slider(text, Settings.get_value(key), func(v: int) -> void: Settings.put(key, v))
	if values.is_empty():
		values = [false, true] if Settings.get_value(key) is bool else range(names.size())
	return choice(text, names, values.find(Settings.get_value(key)),
			func(i: int) -> void: Settings.put(key, values[i]))


static func on_off(text: String, key: String) -> MenuRow:
	return setting(text, key, ["Off", "On"])


static func _create(kind_: Kind, text: String, on_accept: Callable, on_change: Callable) -> MenuRow:
	var r := MenuRow.new()
	r.kind = kind_
	r._text = text
	r._on_accept = on_accept
	r._on_change = on_change
	r.focus_mode = Control.FOCUS_ALL
	return r


# --- Optional extras, chainable, before the row is added -----------------------

func with_help(text: String) -> MenuRow:
	help = text
	return self


func with_extra(make: Callable) -> MenuRow:
	help_extra = make
	return self


## For a slider: what to write for a value, instead of the bare number.
func shown_as(text_of: Callable) -> MenuRow:
	_shown_as = text_of
	return self


func with_tag(text: String) -> MenuRow:
	_tag = text
	return self


## Heading in the left column. A row with one starts a new group.
func with_group(text: String, width := 210.0) -> MenuRow:
	_group = text
	_group_width = width
	return self


func sized(height: int, text_size := 30, value_width := 430.0) -> MenuRow:
	_height = height
	_text_size = text_size
	_value_width = value_width
	return self


func separated() -> MenuRow:
	_separator = true
	return self


## Centred text and an outline, for answers that stand side by side.
func as_button() -> MenuRow:
	_button = true
	return self


func accepts(on_accept: Callable) -> MenuRow:
	_on_accept = on_accept
	return self


## Greys the row out: visible and explained, but it does nothing.
func not_yet(tag := "Coming later") -> MenuRow:
	disabled = true
	_tag = tag
	return self


## How tall the row will be, with the chosen text size.
func height() -> int:
	return maxi(_height, roundi(MenuStyle.px(_text_size) * 1.8))


# --- Building -----------------------------------------------------------------

func _ready() -> void:
	custom_minimum_size.y = height()
	# Lets the mouse wheel reach a scrolling list.
	mouse_filter = Control.MOUSE_FILTER_PASS
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	set_process(false)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 20)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(h)
	if _group_width > 0.0:
		var g := _soft(_group, 28)
		g.custom_minimum_size.x = _group_width * MenuStyle.text_scale()
		h.add_child(g)
	var name_label := MenuStyle.label(_text, _text_size, 600 if _text_size >= 40 else 500)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if _button:
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_labels.append(name_label)
	h.add_child(name_label)
	if _tag != "":
		h.add_child(_soft(_tag, 26))
	if not disabled:
		match kind:
			Kind.LINK: h.add_child(_arrow("›"))
			Kind.CHOICE: _build_choice(h)
			Kind.SLIDER: _build_slider(h)
			Kind.CONTROL: _build_chips(h)
	focus_entered.connect(_refresh)
	focus_exited.connect(func() -> void:
		_held = 0
		set_process(false)
		_refresh())
	_refresh()


func _build_choice(h: HBoxContainer) -> void:
	var v := HBoxContainer.new()
	v.custom_minimum_size.x = _value_width
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	v.add_child(_arrow("‹"))
	_value_label = MenuStyle.label("", 30, 600)
	_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_value_label.clip_text = true
	_value_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_labels.append(_value_label)
	v.add_child(_value_label)
	v.add_child(_arrow("›"))


func _build_slider(h: HBoxContainer) -> void:
	var v := HBoxContainer.new()
	v.custom_minimum_size.x = _value_width
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	_bar = Control.new()
	_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar.draw.connect(_draw_bar)
	v.add_child(_bar)
	_value_label = MenuStyle.label("", 30, 600)
	_value_label.custom_minimum_size.x = 86 * MenuStyle.text_scale()
	_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_labels.append(_value_label)
	v.add_child(_value_label)


## One slot of a control row.
static func chip_size() -> Vector2:
	return Vector2(260, 44) * minf(MenuStyle.text_scale(), 1.8)


func _build_chips(h: HBoxContainer) -> void:
	for n in options:
		var chip := MenuStyle.label(n if n != "" else "–", 27, 600)
		chip.custom_minimum_size = chip_size()
		chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		chip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		chip.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		chip.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		chip.clip_text = true
		_chips.append(chip)
		h.add_child(chip)


func _soft(text: String, size_: int) -> Label:
	var l := MenuStyle.label(text, size_)
	_soft_labels.append(l)
	return l


## In a holder, because a label this size is taller than a 54 px row.
func _arrow(glyph: String) -> Control:
	var holder := Control.new()
	holder.custom_minimum_size.x = 36
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := MenuStyle.label(glyph, 40)
	l.custom_minimum_size.x = 36
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	holder.add_child(l)
	l.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	l.grow_horizontal = Control.GROW_DIRECTION_BOTH
	l.grow_vertical = Control.GROW_DIRECTION_BOTH
	_arrows.append(l)
	return holder


func _draw_bar() -> void:
	var y := _bar.size.y / 2.0
	var from := Vector2(7, y)
	var to := Vector2(_bar.size.x - 7, y)
	var back := MenuStyle.BAR_ON_PINK if has_focus() else MenuStyle.colour(&"track")
	var fill := Color.WHITE if has_focus() else MenuStyle.PINK
	_draw_capsule(from, to, back)
	if value > 0:
		_draw_capsule(from, from.lerp(to, value / 100.0), fill)


func _draw_capsule(from: Vector2, to: Vector2, c: Color) -> void:
	_bar.draw_circle(from, 7, c, true, -1.0, true)
	_bar.draw_circle(to, 7, c, true, -1.0, true)
	_bar.draw_line(from, to, c, 14.0)


func _refresh() -> void:
	var on := has_focus()
	var fill := MenuStyle.PINK if on else Color.TRANSPARENT
	if on and disabled:
		fill = MenuStyle.colour(&"track")
	var s := MenuStyle.box(fill, 20)
	if _separator and not on:
		s = MenuStyle.box(fill, 0)
		s.border_width_top = 2
		s.border_color = MenuStyle.colour(&"line")
		s.draw_center = false
	if _button and not on:
		s = MenuStyle.box(fill, 20, 3, MenuStyle.colour(&"track"))
	add_theme_stylebox_override("panel", MenuStyle.pad(s, 24, 0, 24, 0))
	var ink := MenuStyle.colour(&"soft" if disabled else &"ink")
	if on:
		ink = MenuStyle.colour(&"ink") if disabled else Color.WHITE
	for l in _labels:
		l.add_theme_color_override("font_color", ink)
	for l in _soft_labels:
		l.add_theme_color_override("font_color", ink if on else MenuStyle.colour(&"soft"))
	for l in _arrows:
		l.add_theme_color_override("font_color", Color.WHITE if on else MenuStyle.colour(&"accent"))
	if _value_label:
		if kind != Kind.SLIDER:
			_value_label.text = options[value] if value < options.size() else ""
		else:
			_value_label.text = _shown_as.call(value) if _shown_as.is_valid() else str(value)
	if _bar:
		_bar.queue_redraw()
	for i in _chips.size():
		var picked := on and i == value
		var edge := MenuStyle.colour(&"track")
		if on:
			edge = Color.WHITE if picked else Color(Color.WHITE, 0.5)
		var chip := MenuStyle.box(Color.WHITE if picked else Color.TRANSPARENT, 10, 2, edge)
		chip.corner_radius_top_left = 10
		_chips[i].add_theme_stylebox_override("normal", MenuStyle.pad(chip, 12, 0, 12, 0))
		_chips[i].add_theme_color_override("font_color", MenuStyle.DARK if picked else ink)


# --- Input --------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouse:
		_mouse(event)
		return
	# A key's own repeat is ignored; _process repeats for keys and buttons alike.
	if event.is_action_pressed("ui_accept") and not event.is_echo():
		accept_event()
		accept()
		return
	for d: int in [-1, 1]:
		var act := "ui_left" if d < 0 else "ui_right"
		if not event.is_action(act):
			continue
		if kind == Kind.CHOICE or kind == Kind.SLIDER or kind == Kind.CONTROL:
			accept_event()
			# A stick sends many events while it moves; only the first counts.
			if event.is_action_pressed(act) and _held != d:
				_held = d
				_held_time = -REPEAT_DELAY
				set_process(true)
				step(d)


func _process(delta: float) -> void:
	if not Input.is_action_pressed("ui_left" if _held < 0 else "ui_right"):
		_held = 0
		set_process(false)
		return
	_held_time += delta
	if _held_time >= REPEAT_EVERY:
		_held_time = 0.0
		step(_held)


func _mouse(event: InputEventMouse) -> void:
	var click := event as InputEventMouseButton
	var drag := event as InputEventMouseMotion
	# Only a moving mouse selects. A page that opens under a resting one keeps
	# its own selection.
	if drag and drag.relative != Vector2.ZERO and not has_focus():
		grab_focus()
	if kind == Kind.SLIDER and _bar and ((click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT)
			or (drag and drag.button_mask & MOUSE_BUTTON_MASK_LEFT)):
		var x := event.global_position.x - _bar.global_position.x
		if click == null or x >= -20.0:
			_set_value(clampi(roundi(x / _bar.size.x * 100.0 / SLIDER_STEP) * SLIDER_STEP, 0, 100))
		accept_event()
	elif click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		if kind == Kind.CHOICE and not disabled:
			for i in 2:
				if _arrows[i].get_global_rect().grow(12).has_point(click.global_position):
					step(-1 if i == 0 else 1)
					return
		for i in _chips.size():
			if _chips[i].get_global_rect().has_point(click.global_position):
				_set_value(i)
		accept()


func accept() -> void:
	if disabled:
		return
	if _on_accept.is_valid():
		AudioManager.play_select()
		_on_accept.call()
	elif kind == Kind.CHOICE:
		step(1)


## Choices go round; sliders and slots stop at the ends.
func step(direction: int) -> void:
	if disabled:
		return
	if kind == Kind.CHOICE and options.size() > 1:
		_set_value(wrapi(value + direction, 0, options.size()))
	elif kind == Kind.SLIDER:
		_set_value(clampi(value + direction * SLIDER_STEP, 0, 100))
	elif kind == Kind.CONTROL:
		_set_value(clampi(value + direction, 0, options.size() - 1))


func _set_value(v: int) -> void:
	if disabled or v == value:
		return
	value = v
	_refresh()
	_on_change.call(v)
	value_changed.emit()
	AudioManager.play_hover()
