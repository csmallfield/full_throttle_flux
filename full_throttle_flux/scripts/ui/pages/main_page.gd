class_name MainPage
extends MenuPage
## The first screen: what do you want to do?

## The recordings export is for testers. Turn off for the release.
const SEND_RACE_DATA := true


func prompts() -> Array:
	return [["move", "Move"], ["accept", "Select"]]


## Nothing to go back to: move to Quit instead of leaving by surprise.
func back() -> void:
	rows[-1].grab_focus()


func _build() -> void:
	add_picture("res://ui/menu/main.jpg")
	var logo := TextureRect.new()
	logo.texture = preload("res://ui/FTF_logo_pink_v1.svg")
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	logo.position = Vector2(60, 56)
	logo.size = Vector2(760, 210)
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(logo)

	var list: Array[MenuRow] = [
		MenuRow.action("Race", _choose_ship.bind(false)),
		MenuRow.action("Time trial", _choose_ship.bind(true)),
		MenuRow.link("Leaderboards", func() -> void: host.open(LeaderboardPage.new())),
		MenuRow.link("Settings", func() -> void: host.open(SettingsPage.new())),
	]
	if SEND_RACE_DATA:
		list.append(MenuRow.action("Send race data", _ask_send).with_tag("Test builds"))
	list.append(MenuRow.action("Quit", _ask_quit))
	var plate := MenuPlate.create(Rect2(60, 290, 760, list.size() * 92 + 42))
	var area := plate.add_area()
	for r in list:
		area.add_child(r.sized(92, 40))
	frame.add_child(plate)
	use_rows(list)


func _choose_ship(time_trial: bool) -> void:
	host.open(ShipPage.new(time_trial))


func _ask_send() -> void:
	var laps := RecordingStore.all_files(RecordingStore.LOCAL_ROOT).size()
	if laps == 0:
		host.ask("Send race data", "There are no recorded laps yet. The game records your laps while you race.", ["OK"])
		return
	host.ask("Send race data", "This saves your %d recorded laps as one file on your desktop. Please send that file to the developer." % laps,
			["Save file", "Cancel"], func(answer: int) -> void:
		if answer != 0:
			return
		var path := RecordingStore.export_package()
		if path.is_empty():
			host.ask("Send race data", "The file could not be saved. The log has the details.", ["OK"])
		else:
			host.ask("Send race data", "Saved to:\n%s" % path, ["OK"]))


func _ask_quit() -> void:
	host.ask("Quit", "Leave the game?", ["Quit", "Stay"], func(answer: int) -> void:
		if answer == 0:
			get_tree().quit(), 1)
