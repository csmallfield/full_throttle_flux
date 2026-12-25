class_name ShipPage
extends MenuPage
## Ship select. One row, so left and right change the ship from anywhere.
## Opens on the ship used last.

const FULL_SPEED := 560.0   # km/h, thrust and grip that fill a bar
const FULL_THRUST := 100.0
const FULL_GRIP := 7.0

var _time_trial: bool
var _ships: Array[ShipProfile] = []
var _index := 0

var _title: Label
var _about: Label
var _maker: Label
var _bars: Array[Control] = []
var _numbers: Array[Label] = []
var _stage: ShipStage


func _init(time_trial: bool) -> void:
	_time_trial = time_trial


func prompts() -> Array:
	return [["move", "Change ship"], ["accept", "Choose track"], ["back", "Back"]]


func _build() -> void:
	_ships = GameManager.available_ships
	_index = maxi(_ships.find_custom(func(s: ShipProfile) -> bool:
		return s.ship_id == Settings.get_value("last/ship")), 0)
	_bars.clear()
	_numbers.clear()
	add_background(MenuStyle.colour(&"stage"))
	_stage = ShipStage.new()
	frame.add_child(_stage)
	_stage.position = Vector2(700, 130)
	_stage.size = Vector2(1220, 820)

	var ink := MenuStyle.colour(&"ink")
	_title = MenuStyle.title("", 104, ink)
	_title.position = Vector2(60, 50)
	frame.add_child(_title)

	var names: Array[String] = []
	for s in _ships:
		names.append(s.display_name)
	var row := MenuRow.choice("Ship", names, _index, _pick).sized(76, 30, 400).accepts(_go_on)
	var plate := MenuPlate.create(Rect2(60, 240, 640, 470))
	plate.add_area(14, true).add_child(row)
	var info := plate.add_area(34)
	info.add_theme_constant_override("separation", 14)
	_about = MenuStyle.paragraph("", 30, ink)
	_about.custom_minimum_size.y = 84
	# With the largest text only the numbers fit.
	_about.visible = MenuStyle.text_scale() < 2.0
	info.add_child(_about)
	for stat: String in ["Top speed", "Thrust", "Grip"]:
		info.add_child(_stat_line(stat, ink))
	_maker = MenuStyle.label("", 28, 500, MenuStyle.colour(&"soft"))
	info.add_child(_maker)
	frame.add_child(plate)
	use_rows([row])
	_show_ship()


func _stat_line(text: String, ink: Color) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	var l := MenuStyle.label(text, 30, 500, ink)
	l.custom_minimum_size.x = 150
	h.add_child(l)
	var bar := Panel.new()
	bar.custom_minimum_size.y = 16
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_theme_stylebox_override("panel", _round(MenuStyle.colour(&"track")))
	h.add_child(bar)
	var fill := Panel.new()
	fill.add_theme_stylebox_override("panel", _round(ink))
	fill.anchor_bottom = 1.0
	bar.add_child(fill)
	_bars.append(fill)
	var n := MenuStyle.label("", 30, 600, ink)
	n.custom_minimum_size.x = 140
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	h.add_child(n)
	_numbers.append(n)
	return h


func _round(c: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = c
	s.set_corner_radius_all(8)
	return s


func _pick(i: int) -> void:
	_index = i
	Settings.put("last/ship", _ships[i].ship_id)
	_show_ship()


func _show_ship() -> void:
	var s := _ships[_index]
	_title.text = s.display_name.to_upper()
	_about.text = s.description
	_maker.text = "Ship %d of %d, by %s" % [_index + 1, _ships.size(), s.manufacturer]
	var kmh := s.max_speed * 3.6
	var shares := [kmh / FULL_SPEED, s.thrust_power / FULL_THRUST, s.grip / FULL_GRIP]
	var texts := ["%d km/h" % roundi(kmh), "%d" % roundi(s.thrust_power), String.num(s.grip, 1).trim_suffix(".0")]
	for i in 3:
		_bars[i].anchor_right = clampf(shares[i], 0.0, 1.0)
		_numbers[i].text = texts[i]
	_stage.show_ship(s)


func _go_on() -> void:
	Settings.put("last/ship", _ships[_index].ship_id)
	GameManager.select_ship(_ships[_index])
	host.open(TrackPage.new(_time_trial))
