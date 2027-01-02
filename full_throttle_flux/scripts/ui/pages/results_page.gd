class_name ResultsPage
extends MenuPage
## After the finish: your times on the left, and on the right the race order or
## the best laps on this track. Initials are asked for only after a record, and
## start with the ones used last.

var _total: float
var _best: float
var _laps: Array
var _record: Dictionary          # RaceManager.check_leaderboard_qualification()
var _asking: bool
var _saved_as := ""
var _opened := false
var _entry: InitialsEntry
var _table: GridContainer


func _init(total: float, best: float, laps: Array) -> void:
	_total = total
	_best = best
	_laps = laps
	_record = RaceManager.check_leaderboard_qualification()
	_asking = _record.total_time_qualified or _record.best_lap_qualified
	if RaceManager.is_race_mode():
		RaceManager.ship_finished_race.connect(_on_ship_finished)


func prompts() -> Array:
	if _asking:
		return [["move", "Letter"], ["accept", "Save"], ["back", "Skip"]]
	return [["move", "Move"], ["accept", "Select"]]


func back() -> void:
	if _asking:
		_stop_asking()
	else:
		rows[-1].grab_focus()


func take_focus() -> void:
	if _asking:
		_entry.grab_focus()
	else:
		super()


func _build() -> void:
	var race := RaceManager.is_race_mode()
	var track := GameManager.get_selected_track().display_name
	var ship := GameManager.get_selected_ship().display_name
	var heading := "Finished"
	if race:
		heading = _ordinal(RaceManager.get_ship_finish_position(RaceManager.player_ship))
	elif RaceManager.is_endless_mode():
		heading = "1 lap" if _laps.size() == 1 else "%d laps" % _laps.size()
	var note := "%s, %s\n%s" % [track, GameManager.get_race_difficulty_name(), ship] if race else "%s\n%s" % [track, ship]
	# With large text there is only room for the main things.
	var wide := MenuStyle.is_wide()
	var plate := MenuPlate.create(Rect2(60, 40 if wide else 60, MenuStyle.wide_px(760), 0), heading, track if wide else note, not wide)
	_add_times(plate.add_area(30))
	if _asking:
		var area := plate.add_area(24, true, true)
		var title_ := MenuStyle.paragraph(_record_text(), 32, MenuStyle.colour(&"ink"))
		title_.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		area.add_theme_constant_override("separation", 14)
		area.add_child(title_)
		_entry = InitialsEntry.new(Settings.get_value("last/initials"), _save)
		area.add_child(_entry)
	else:
		var list: Array[MenuRow] = [
			MenuRow.action("Race again", RaceManager.restart_race),
			MenuRow.action("Change track", _change_track),
			MenuRow.action("Quit to menu", RaceManager.leave_race),
		]
		if CinematicDirector.of(host.get_tree()):
			list.insert(1, MenuRow.action("Watch", _watch))
		var area := plate.add_area()
		if _saved_as != "":
			var note_ := MenuStyle.label("Record saved as %s." % _saved_as, 30, 500, MenuStyle.colour(&"soft"))
			note_.add_theme_stylebox_override("normal", MenuStyle.pad(StyleBoxEmpty.new(), 24, 0, 0, 12))
			area.add_child(note_)
		for r in list:
			area.add_child(r.sized(76, 34))
		use_rows(list)
	frame.add_child(plate)
	if MenuStyle.is_wide():
		return
	if _opened:
		_add_table(race)
		return
	# The first time the race goes on behind the page. Both halves in one frame
	# take longer than a frame has, so the table comes in the next.
	_opened = true
	var in_frame := frame
	await get_tree().process_frame
	if is_instance_valid(in_frame) and in_frame == frame:
		_add_table(race)


func _add_times(area: VBoxContainer) -> void:
	var grid := _grid(2)
	area.add_child(grid)
	_cell(grid, "Total", true, true)
	_cell(grid, RaceManager.format_time(_total), true)
	# An endless session can have hundreds of laps: the last few, then the best.
	var most := 5 if not MenuStyle.is_wide() else 0 if _asking else 3
	var first := maxi(_laps.size() - most, 0)
	for i in range(first, _laps.size()):
		var is_best: bool = _laps[i] == _best
		var text := "Lap %d" % (i + 1)
		if is_best and _record.best_lap_rank == 0:
			text += ", new record"
		elif is_best and _laps.size() > 1:
			text += ", your best"
		_cell(grid, text, is_best, true)
		_cell(grid, RaceManager.format_time(_laps[i]), is_best)
	if not _laps.is_empty() and _laps.find(_best) < first:
		_cell(grid, "Best lap", true, true)
		_cell(grid, RaceManager.format_time(_best), true)


func _record_text() -> String:
	if _record.best_lap_rank == 0 and _record.total_time_rank == 0:
		return "Fastest lap and total time on this PC. Your initials?"
	var parts := PackedStringArray()
	for kind: Array in [["best_lap", "lap"], ["total_time", "total time"]]:
		if _record[kind[0] + "_qualified"]:
			var rank: int = _record[kind[0] + "_rank"]
			if rank == 0:
				parts.append("Fastest %s on this PC." % kind[1])
			elif rank > 0:
				parts.append("Number %d %s on this PC." % [rank + 1, kind[1]])
			else:
				parts.append("One of your ship’s ten best %ss." % kind[1])
	return " ".join(parts) + " Your initials?"


func _save(initials: String) -> void:
	Settings.put("last/initials", initials)
	RaceManager.add_to_leaderboard(initials, _record.total_time_qualified, _record.best_lap_qualified)
	AudioManager.play_new_record()
	_saved_as = initials
	_stop_asking()


func _stop_asking() -> void:
	_asking = false
	# Not while the entry is still handling its input.
	(func() -> void:
		refresh()
		host._show_prompts()).call_deferred()


func _watch() -> void:
	host.open(WatchPage.new(CinematicDirector.of(get_tree())))


func _change_track() -> void:
	MainMenu.open_tracks = true
	RaceManager.leave_race()


# --- The table on the right -----------------------------------------------------

func _add_table(race: bool) -> void:
	var plate := MenuPlate.create(Rect2(1130, 60, 730, 0), "" if race else "Best laps")
	var area := plate.add_area(24)
	_table = _grid(4 if race else 3)
	area.add_child(_table)
	if race:
		_fill_race_order()
	else:
		_fill_best_laps()
	frame.add_child(plate)


func _on_ship_finished(_ship: Node3D, _place: int, _time: float) -> void:
	if is_instance_valid(_table) and _table.is_inside_tree():
		_fill_race_order()


func _fill_race_order() -> void:
	_clear(_table)
	var results := RaceManager.get_race_results()
	for r in results:
		var me: bool = r.is_player
		var done: bool = r.position > 0
		_cell(_table, str(r.position) if done else "–", me)
		_cell(_table, "You" if me else str(r.ship.get_meta("racer_name", r.ship_name)), me, true)
		_cell(_table, RaceManager.format_time(r.total_time) if done else "Racing", me)
		_cell(_table, "+%.3f" % (r.total_time - results[0].total_time) if done and r.position > 1 else "", me)


func _fill_best_laps() -> void:
	_clear(_table)
	var board: Array = RaceManager.get_leaderboard(
			GameManager.get_selected_track().track_id, RaceManager.current_board_mode(), "best_lap")
	var mine := false
	for i in board.size():
		# Only one row is this lap, even if the same time was set before.
		var me: bool = not mine and _saved_as != "" and is_equal_approx(board[i].time, _best) and board[i].initials == _saved_as
		mine = mine or me
		_cell(_table, str(i + 1), me)
		_cell(_table, board[i].initials, me, true)
		_cell(_table, RaceManager.format_time(board[i].time), me)
	if board.is_empty():
		_cell(_table, "No laps saved yet.", false)


func _clear(grid: GridContainer) -> void:
	for c in grid.get_children():
		grid.remove_child(c)
		c.queue_free()


func _grid(columns: int) -> GridContainer:
	var g := GridContainer.new()
	g.columns = columns
	g.add_theme_constant_override("h_separation", 28)
	g.add_theme_constant_override("v_separation", 4)
	return g


func _cell(grid: GridContainer, text: String, strong: bool, stretch := false) -> void:
	var l := MenuStyle.label(text, 32, 700 if strong else 500, MenuStyle.colour(&"accent" if strong and grid == _table else &"ink"))
	if stretch:
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	else:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	grid.add_child(l)


static func _ordinal(n: int) -> String:
	if n < 1:
		return "Finished"
	var ending := "th"
	if n % 100 < 11 or n % 100 > 13:
		ending = ["th", "st", "nd", "rd", "th", "th", "th", "th", "th", "th"][n % 10]
	return str(n) + ending
