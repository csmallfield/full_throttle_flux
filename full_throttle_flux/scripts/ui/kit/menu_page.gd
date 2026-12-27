@abstract
class_name MenuPage
extends Control
## One screen inside a MenuHost. Override _build(): put a background on the page
## itself (it fills any screen shape) and everything else in `frame`, which is
## 1920x1080 in the middle of the screen. Pass the rows to use_rows() so that
## up and down go round and the focus comes back to the row you left.

var host: MenuHost
var frame: Control
var rows: Array[MenuRow] = []
## Which row has the focus; kept when a page is opened on top of this one.
var focused := 0

var _help_panel: PanelContainer
var _help_title: Label
var _help_text: Label
var _help_extra: MarginContainer
## Show the extras of the rows with very large text too. For short lists.
var _room_for_extra := false


@abstract func _build() -> void


## The host calls this for back (B / Esc).
func back() -> void:
	host.back()


## [control, what it does], shown at the bottom right. Controls: "move",
## "accept", "back", "clear", "view", "sides".
func prompts() -> Array:
	return [["move", "Move"], ["accept", "Select"], ["back", "Back"]]


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rebuild()


## Draws the page again from nothing, keeping the focused row.
func rebuild() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	rows.clear()
	_help_panel = null
	frame = Control.new()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ScreenFit.pin(frame, Vector2(0.5, 0.5), Rect2(Vector2.ZERO, ScreenFit.DESIGN))
	_build()
	add_child(frame)


## Redraws the page after something outside its rows changed.
func refresh() -> void:
	rebuild()
	take_focus()


func use_rows(list: Array[MenuRow]) -> void:
	rows = list
	for i in list.size():
		list[i].focus_entered.connect(_on_row_focused.bind(i))
		list[i].value_changed.connect(_show_help.bind(list[i]))
	# Paths need the rows in the tree, which happens after _build().
	_link_rows.call_deferred()


func _link_rows() -> void:
	for i in rows.size():
		var r := rows[i]
		r.focus_neighbor_top = r.get_path_to(rows[i - 1])
		r.focus_neighbor_bottom = r.get_path_to(rows[(i + 1) % rows.size()])
		# Left and right belong to the row, never to another control.
		r.focus_neighbor_left = NodePath(".")
		r.focus_neighbor_right = NodePath(".")


func take_focus() -> void:
	if not rows.is_empty():
		rows[clampi(focused, 0, rows.size() - 1)].grab_focus()


func _on_row_focused(i: int) -> void:
	if i != focused:
		AudioManager.play_hover()
	focused = i
	_show_help(rows[i])
	if i == 0:
		_scroll_to_top()


## Following the focus stops short of the margin and group name above the first
## row, and guesses wrong while a new page is still being laid out.
func _scroll_to_top() -> void:
	await get_tree().process_frame
	for scroll: ScrollContainer in frame.find_children("*", "ScrollContainer", true, false):
		if focused == 0:
			scroll.scroll_vertical = 0


func _show_help(row: MenuRow) -> void:
	if _help_panel == null:
		return
	_help_title.text = row._text
	_help_text.text = row.help
	_help_panel.visible = row.help != ""
	for c in _help_extra.get_children():
		_help_extra.remove_child(c)
		c.queue_free()
	_help_extra.visible = row.help_extra.is_valid() and (_room_for_extra or not MenuStyle.is_wide())
	if _help_extra.visible:
		_help_extra.add_child(row.help_extra.call())
	# Containers only grow by themselves.
	_help_panel.set_deferred("size", Vector2(_help_panel.size.x, 0))


# --- Common pieces ------------------------------------------------------------

func add_background(colour_: Color) -> void:
	var r := ColorRect.new()
	r.color = colour_
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(r)
	r.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## A picture that covers the whole screen, cropped rather than stretched.
func add_picture(path: String) -> TextureRect:
	add_background(MenuStyle.DARK)
	var t := TextureRect.new()
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	t.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if path != "" and ResourceLoader.exists(path):
		t.texture = load(path)
	add_child(t)
	t.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return t


## Dark panel that explains the focused row.
func add_help(rect: Rect2) -> void:
	var v := add_dark_panel(rect)
	_help_panel = v.get_parent()
	_help_title = MenuStyle.label("", 38, 600)
	_help_title.visible = not MenuStyle.is_wide()
	v.add_child(_help_title)
	_help_text = MenuStyle.cap(MenuStyle.paragraph("", 30), 46)
	v.add_child(_help_text)
	_help_extra = MarginContainer.new()
	_help_extra.add_theme_constant_override("margin_top", 16)
	v.add_child(_help_extra)


## The dark panel beside a list. It grows with what you put in it.
func add_dark_panel(rect: Rect2) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.position = rect.position
	panel.custom_minimum_size = Vector2(rect.size.x, 0)
	panel.size = Vector2(rect.size.x, 0)
	panel.add_theme_stylebox_override("panel", MenuStyle.pad(
			MenuStyle.box(Color(MenuStyle.DARK, 0.95), MenuPlate.RADIUS), 36, 32, 36, 36))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	panel.add_child(v)
	frame.add_child(panel)
	return v


## Pairs of small text for the help panel: [name, value].
func facts(pairs: Array) -> Control:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	for pair: Array in pairs:
		grid.add_child(MenuStyle.cap(MenuStyle.label(pair[0], 28, 500, Color(1, 1, 1, 0.75)), 28))
		grid.add_child(MenuStyle.cap(MenuStyle.label(pair[1], 28, 600), 28))
	return grid


## Dark see-through layer over the menu picture, or over the race when paused.
func add_backdrop() -> void:
	if host.over_game:
		add_background(Color(MenuStyle.DARK, 0.6))
	else:
		add_picture("res://ui/menu/main.jpg")
		add_background(Color(MenuStyle.DARK, 0.4))


## A list on a plate with its help panel: the shape of every settings page.
## Scrolls when it doesn't fit. With very large text the list takes the full
## width, group names go above their rows and the help sits underneath.
func build_list(heading: String, note: String, list: Array[MenuRow], row_height: int) -> void:
	add_backdrop()
	var wide := MenuStyle.is_wide()
	var h := 129
	for r in list:
		r.sized(row_height, 30, 760.0 if wide else 430.0)
		h += r.height()
		if wide and r._group.strip_edges() != "":
			h += roundi(MenuStyle.px(28) * 1.7)
	var rect := Rect2(60, 40, 1800, mini(h, 600))
	if not wide:
		h = mini(h, 920)
		rect = Rect2(60, (980 - h) / 2.0, 1230, h)
	var plate := MenuPlate.create(rect, heading, note)
	var area := plate.add_scroll()
	for r in list:
		if wide and r._group.strip_edges() != "":
			var name_ := MenuStyle.label(r._group, 28, 500, MenuStyle.colour(&"soft"))
			name_.add_theme_stylebox_override("normal", MenuStyle.pad(StyleBoxEmpty.new(), 24, 0, 0, 0))
			area.add_child(name_)
		if wide:
			r.with_group("", 0.0)
		area.add_child(r)
	frame.add_child(plate)
	add_help(Rect2(60, rect.end.y + 16, 1800, 0) if wide else Rect2(1330, rect.position.y, 530, 0))
	use_rows(list)


## A list on the left with the race visible beside it: pause and debug.
func build_side_list(heading: String, note: String, list: Array[MenuRow], row_height: int) -> void:
	var h := 129
	for r in list:
		r.sized(row_height, 30, 330.0 * MenuStyle.text_scale())
		h += r.height()
	h = mini(h, 850)
	var plate := MenuPlate.create(Rect2(60, minf(90, 930 - h), MenuStyle.wide_px(700), h), heading, note)
	var area := plate.add_scroll()
	for r in list:
		area.add_child(r)
	frame.add_child(plate)
	use_rows(list)
