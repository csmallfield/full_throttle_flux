class_name LeaderboardPage
extends MenuPage
## The best times on this computer. The rows on the left choose the board on the
## right. Opens on the track and mode that were played last.

const MODES: Array[String] = ["Time trial", "Easy race", "Medium race", "Hard race"]
const TIMES: Array[String] = ["Best lap", "3-lap total"]
const CATEGORIES: Array[String] = ["best_lap", "total_time"]
const PLACES := 10
const ROW_HEIGHT := 60
const MAP_SIZE := 260.0
const SAVED_HERE := "Saved on this PC."

var _tracks: Array[TrackProfile] = []
var _ships: Array[ShipProfile] = []
# Positions in the rows. The ship row starts with "All ships".
var _track := 0
var _mode := 0
var _time := 0
var _ship := 0

var _picture: TextureRect
var _outline: Line2D
var _table: VBoxContainer
var _note: Label
var _small_note: Label


func _init() -> void:
	_tracks = GameManager.available_tracks
	_ships = GameManager.available_ships
	_track = maxi(_tracks.find_custom(func(t: TrackProfile) -> bool:
		return t.track_id == Settings.get_value("last/track")), 0)
	if Settings.get_value("last/mode") == "race":
		_mode = 1 + int(Settings.get_value("game/difficulty"))


func _build() -> void:
	_picture = add_picture("")
	add_background(Color(MenuStyle.DARK, 0.5))
	_build_choices()
	_build_board()
	_show_track()


func _build_choices() -> void:
	var track_names: Array[String] = []
	for t in _tracks:
		track_names.append(t.display_name)
	var ship_names: Array[String] = ["All ships"]
	for s in _ships:
		ship_names.append(s.display_name)
	var list: Array[MenuRow] = [
		MenuRow.choice("Track", track_names, _track, func(i: int) -> void:
			_track = i
			_show_track()),
		MenuRow.choice("Mode", MODES, _mode, func(i: int) -> void:
			_mode = i
			_show_board()),
		MenuRow.choice("Time", TIMES, _time, func(i: int) -> void:
			_time = i
			_show_board()),
		MenuRow.choice("Ship", ship_names, _ship, func(i: int) -> void:
			_ship = i
			_show_board()),
		MenuRow.action("Players", Callable()).not_yet("This PC")
				.with_help("Online boards come later, with Steam."),
		MenuRow.action("Race this track", _race),
	]
	var plate := MenuPlate.create(Rect2(60, _top(), 830, 930 - _top()), "Leaderboards")
	var area := plate.add_area()
	for r in list:
		area.add_child(r.sized(68))
	var centre := CenterContainer.new()
	centre.size_flags_vertical = Control.SIZE_EXPAND_FILL
	plate.body.add_child(centre)
	var map := Control.new()
	map.custom_minimum_size = Vector2(MAP_SIZE, MAP_SIZE)
	centre.add_child(map)
	centre.visible = not MenuStyle.is_wide()
	_outline = TrackPage.create_outline()
	map.add_child(_outline)
	frame.add_child(plate)
	use_rows(list)


func _build_board() -> void:
	var plate := MenuPlate.create(Rect2(930, _top(), 930, 930 - _top()))
	_table = VBoxContainer.new()
	_table.add_theme_constant_override("separation", 0)
	_table.size_flags_vertical = Control.SIZE_EXPAND_FILL
	plate.body.add_child(_table)
	var notes := plate.add_area(30)
	_note = MenuStyle.cap(MenuStyle.label("", 32, 500, MenuStyle.colour(&"ink")), 38)
	notes.add_child(_note)
	_small_note = MenuStyle.label(SAVED_HERE, 28, 500, MenuStyle.colour(&"soft"))
	_small_note.visible = not MenuStyle.is_wide()
	notes.add_child(_small_note)
	frame.add_child(plate)


## The help of a row goes under the board; there is no room for a help panel.
func _on_row_focused(i: int) -> void:
	super(i)
	_small_note.text = SAVED_HERE if rows[i].help == "" else rows[i].help


func _show_track() -> void:
	var t := _tracks[_track]
	_picture.texture = load(t.menu_picture) if t.menu_picture != "" else null
	_outline.points = TrackPage.outline_points(t, MAP_SIZE)
	_show_board()


func _show_board() -> void:
	for c in _table.get_children():
		_table.remove_child(c)
		c.queue_free()
	var mode: String = "time_trial" if _mode == 0 else RaceManager.RACE_BOARDS[_mode - 1]
	var ship_id := "" if _ship == 0 else _ships[_ship - 1].ship_id
	var board := RaceManager.get_leaderboard(_tracks[_track].track_id, mode, CATEGORIES[_time], ship_id)
	_note.visible = not board.is_empty()
	_table.alignment = BoxContainer.ALIGNMENT_CENTER if board.is_empty() else BoxContainer.ALIGNMENT_BEGIN
	if board.is_empty():
		_show_empty()
		return
	var initials: String = Settings.get_value("last/initials")
	var mine := -1
	if initials != "":
		mine = board.find_custom(func(e: Dictionary) -> bool: return e.initials == initials)
	_note.text = _note_about(board, mine)
	if not MenuStyle.is_wide():
		_add_row(["Rank", "Name", "Ship", "Time", "Gap"], 28, &"soft")
	for i in PLACES:
		if i < board.size():
			var gap := "" if i == 0 else "+%.3f" % (board[i].time - board[0].time)
			_add_row([str(i + 1), board[i].initials, board[i].ship, RaceManager.format_time(board[i].time), gap],
					30, &"ink", i == mine)
		else:
			_add_row([str(i + 1), "", "", "", ""], 30, &"soft")


## `mine` is the place of the player's best time, or -1.
func _note_about(board: Array, mine: int) -> String:
	if mine == 0:
		return "You hold the record here."
	if mine > 0:
		return "Next to beat: %s, %.3f s faster than you." % [
				board[mine - 1].initials, board[mine].time - board[mine - 1].time]
	if board.size() < PLACES:
		return "You are not on this board yet. There is still room."
	return "You are not on this board yet. Time to beat: %s." % RaceManager.format_time(board[-1].time)


func _show_empty() -> void:
	var what := "No times here yet"
	if _ship > 0:
		what = "No times with the %s here yet" % _ships[_ship - 1].display_name
	for l: Label in [MenuStyle.label(what, 40, 600, MenuStyle.colour(&"ink")),
			MenuStyle.label("Race this track and first place is yours.", 32, 500, MenuStyle.colour(&"soft"))]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_table.add_child(l)


func _add_row(cells: Array[String], text_size: int, ink: StringName, highlight := false) -> void:
	var line := PanelContainer.new()
	line.custom_minimum_size.y = 74 if MenuStyle.is_wide() else ROW_HEIGHT
	var s := MenuStyle.box(MenuStyle.colour(&"tint") if highlight else Color.TRANSPARENT, 0, 0, MenuStyle.colour(&"line"))
	s.border_width_bottom = 2
	line.add_theme_stylebox_override("panel", MenuStyle.pad(s, 24, 0, 30, 0))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 24)
	line.add_child(h)
	for i in cells.size():
		var l := MenuStyle.cap(MenuStyle.label(cells[i], text_size, 700 if highlight else 500, MenuStyle.colour(ink)), 48)
		# Large text has no room for the ship; its own row can still pick one.
		l.visible = i != 2 or MenuStyle.text_scale() < 1.25
		l.custom_minimum_size.x = [76, 0, 0, 170, 140][i]
		if i == 1 or i == 2:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		else:
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		h.add_child(l)
	_table.add_child(line)


func _top() -> int:
	return 30 if MenuStyle.is_wide() else 80


## To the ship page, and from there to the track page with this board's choices.
func _race() -> void:
	Settings.put("last/track", _tracks[_track].track_id)
	Settings.put("last/mode", "time_trial" if _mode == 0 else "race")
	if _mode > 0:
		Settings.put("game/difficulty", _mode - 1)
	host.open(ShipPage.new(_mode == 0))
