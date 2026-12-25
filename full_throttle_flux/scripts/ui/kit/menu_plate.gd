class_name MenuPlate
extends PanelContainer
## The white plate with the pink border that every menu list sits on. Add
## content to `body`; add_row() is for MenuRows.

const BORDER := 5
const RADIUS := 46

var body: VBoxContainer


## `heading` empty = no pink title bar. `note` is the small text beside it.
## `large` makes the title bar taller with bigger letters, for results.
static func create(rect: Rect2, heading := "", note := "", large := false) -> MenuPlate:
	var p := MenuPlate.new()
	p.position = rect.position
	p.custom_minimum_size = rect.size
	p.size = rect.size
	p.add_theme_stylebox_override("panel", MenuStyle.pad(
			MenuStyle.box(MenuStyle.colour(&"plate"), RADIUS, BORDER), BORDER, BORDER, BORDER, BORDER))
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	p.add_child(column)
	if heading != "":
		column.add_child(_title_bar(heading, note, large))
	p.body = VBoxContainer.new()
	p.body.add_theme_constant_override("separation", 0)
	p.body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(p.body)
	return p


## An inner area with its own margins and, optionally, the pale pink tint.
## `last` rounds the tint off at the bottom of the plate.
func add_area(margin := 16, tinted := false, last := false) -> VBoxContainer:
	var area := PanelContainer.new()
	var fill := MenuStyle.colour(&"tint") if tinted else Color.TRANSPARENT
	var s := MenuStyle.box(fill)
	# The plate has a square corner only at the top left.
	s.corner_radius_top_right = RADIUS - BORDER if tinted and body.get_child_count() == 0 else 0
	if last:
		s.corner_radius_bottom_left = RADIUS - BORDER
		s.corner_radius_bottom_right = RADIUS - BORDER
	area.add_theme_stylebox_override("panel", MenuStyle.pad(s, margin, margin, margin, margin))
	body.add_child(area)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	area.add_child(v)
	return v


## Like add_area(), but scrolls when there is more than fits.
func add_scroll(margin := 16) -> VBoxContainer:
	var edge := MarginContainer.new()
	edge.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "top", "right", "bottom"]:
		edge.add_theme_constant_override("margin_" + side, margin)
	body.add_child(edge)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	edge.add_child(scroll)
	var bar := scroll.get_v_scroll_bar()
	bar.custom_minimum_size.x = 10
	bar.add_theme_stylebox_override("scroll", MenuStyle.box(MenuStyle.colour(&"track"), 5))
	for state: String in ["grabber", "grabber_highlight", "grabber_pressed"]:
		bar.add_theme_stylebox_override(state, MenuStyle.box(MenuStyle.PINK, 5))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(v)
	return v


static func _title_bar(heading: String, note: String, large: bool) -> Control:
	var bar := PanelContainer.new()
	bar.custom_minimum_size.y = 170 if large else 87
	var s := MenuStyle.box(MenuStyle.PINK)
	s.corner_radius_top_right = RADIUS - BORDER
	bar.add_theme_stylebox_override("panel", MenuStyle.pad(s, 30, 0, 30, 5))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 24)
	bar.add_child(h)
	# Only a place ("3rd") is short enough for the biggest letters.
	h.add_child(MenuStyle.title(heading, 38 if not large else 88 if heading.length() < 5 else 46))
	if note != "":
		h.add_child(MenuStyle.label(note, 28))
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(gap)
	var checker := Control.new()
	checker.custom_minimum_size = Vector2(120, 48)
	checker.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	checker.draw.connect(func() -> void:
		for i in 10:
			var cell := Vector2i(i % 5, i / 5)
			if (cell.x + cell.y) % 2 == 0:
				checker.draw_rect(Rect2(cell * 24, Vector2(24, 24)), Color.WHITE))
	h.add_child(checker)
	return bar
