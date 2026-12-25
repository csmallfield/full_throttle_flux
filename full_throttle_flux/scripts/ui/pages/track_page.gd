class_name TrackPage
extends MenuPage
## Track select. A starts the race from either row. The second row is what
## people change most often here: difficulty for a race, laps for a time trial.

const DIFFICULTIES: Array[String] = ["Easy", "Medium", "Hard"]
const LAPS: Array[String] = ["3 laps", "Endless"]
const MODES: Array[String] = ["time_trial", "endless"]

var _time_trial: bool
var _tracks: Array[TrackProfile] = []
var _index := 0

var _picture: TextureRect
var _title: Label
var _outline: Line2D
var _facts: Array[Label] = []
var _starting := false


func _init(time_trial: bool) -> void:
	_time_trial = time_trial


func prompts() -> Array:
	return [["move", "Change"], ["accept", "Start"], ["back", "Back"]]


func _build() -> void:
	_tracks = GameManager.get_tracks_for_mode("time_trial" if _time_trial else "race")
	_index = maxi(_tracks.find_custom(func(t: TrackProfile) -> bool:
		return t.track_id == Settings.get_value("last/track")), 0)
	_facts.clear()
	_picture = add_picture("")
	_title = MenuStyle.title("", 104)
	_title.position = Vector2(60, 60)
	_title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	_title.add_theme_constant_override("shadow_outline_size", 28)
	_title.add_theme_constant_override("shadow_offset_x", 0)
	_title.add_theme_constant_override("shadow_offset_y", 0)
	frame.add_child(_title)

	var names: Array[String] = []
	for t in _tracks:
		names.append(t.display_name)
	var track_row := MenuRow.choice("Track", names, _index, _pick)
	var second: MenuRow
	if _time_trial:
		second = MenuRow.choice("Laps", LAPS, int(Settings.get_value("last/mode") == "endless"), func(i: int) -> void:
			Settings.put("last/mode", MODES[i])
			_show_track())
	else:
		second = MenuRow.choice("Difficulty", DIFFICULTIES, Settings.get_value("game/difficulty"), func(i: int) -> void:
			Settings.put("game/difficulty", i)
			_show_track())
	var plate := MenuPlate.create(Rect2(60, 270, 640, 520))
	var area := plate.add_area(14, true)
	for r: MenuRow in [track_row, second]:
		area.add_child(r.sized(72, 30, 360).accepts(_start))

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 26)
	plate.add_area(34).add_child(h)
	var map := Control.new()
	map.custom_minimum_size = Vector2(290, 290)
	h.add_child(map)
	_outline = create_outline()
	map.add_child(_outline)
	# With large text the numbers need the whole width.
	map.visible = not MenuStyle.is_wide()
	var facts := VBoxContainer.new()
	facts.add_theme_constant_override("separation", 0)
	facts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(facts)
	facts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for name_: String in ["Length", "Best lap", "Ship"]:
		var pair: BoxContainer = HBoxContainer.new() if MenuStyle.is_wide() else VBoxContainer.new()
		pair.add_theme_constant_override("separation", 0)
		facts.add_child(pair)
		var what := MenuStyle.label(name_, 26, 500, MenuStyle.colour(&"soft"))
		what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pair.add_child(what)
		var value := MenuStyle.label("", 30, 600, MenuStyle.colour(&"ink"))
		pair.add_child(value)
		_facts.append(value)
	frame.add_child(plate)
	use_rows([track_row, second])
	_show_track()


func _pick(i: int) -> void:
	_index = i
	Settings.put("last/track", _tracks[i].track_id)
	_show_track()


func _show_track() -> void:
	var t := _tracks[_index]
	_title.text = t.display_name.to_upper()
	_picture.texture = load(t.menu_picture) if t.menu_picture != "" else null
	_outline.points = outline_points(t, 290.0)
	_facts[0].text = "%.1f km" % (t.length_m / 1000.0) if t.length_m > 0.0 else "Unknown"
	_facts[1].text = _best_lap(t)
	_facts[2].text = GameManager.selected_ship_profile.display_name


## The line that draws a circuit from above; outline_points() fills it.
static func create_outline() -> Line2D:
	var line := Line2D.new()
	line.width = 8.0
	line.closed = true
	line.joint_mode = Line2D.LINE_JOINT_ROUND
	line.antialiased = true
	line.default_color = MenuStyle.colour(&"ink")
	return line


## The circuit in a square of `size_` pixels, with room for the line itself.
static func outline_points(t: TrackProfile, size_: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for p in t.outline:
		points.append(p * (size_ - 14.0) + Vector2(7, 7))
	return points


func _best_lap(t: TrackProfile) -> String:
	var mode: String = "time_trial" if _time_trial else RaceManager.RACE_BOARDS[Settings.get_value("game/difficulty")]
	var board := RaceManager.get_leaderboard(t.track_id, mode, "best_lap")
	return "None yet" if board.is_empty() else RaceManager.format_time(board[0].time)


func _start() -> void:
	if _starting:
		return
	_starting = true
	Settings.put("last/track", _tracks[_index].track_id)
	var mode := "race"
	if _time_trial:
		mode = MODES[rows[1].value]
	Settings.put("last/mode", mode)
	GameManager.select_mode(mode)
	GameManager.select_race_difficulty(Settings.get_value("game/difficulty"))
	GameManager.select_track(_tracks[_index])
	MusicPlaylistManager.fade_out_for_race()
	get_tree().change_scene_to_file("res://scenes/race_launcher.tscn")
