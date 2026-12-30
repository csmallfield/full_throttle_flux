class_name PausePage
extends MenuPage
## The pause menu. Covers the left side only, so HUD and graphics changes show
## at once. The race stays paused behind every page opened from here.

var _menu: PauseMenu


func _init(menu: PauseMenu) -> void:
	_menu = menu


func prompts() -> Array:
	return [["move", "Move"], ["accept", "Select"], ["back", "Resume"]]


func back() -> void:
	_menu.resume()


func _build() -> void:
	var endless := RaceManager.is_endless_mode()
	var list: Array[MenuRow] = [
		MenuRow.action("Resume", _menu.resume),
		MenuRow.action("Restart", RaceManager.restart_race),
		SettingsPage.quality_row(),
		MenuRow.setting("HUD", "hud/level", SettingsPage.HUD_LEVELS),
		MenuRow.setting("View", "view/camera", SettingsPage.VIEWS),
		SettingsPage.fov_row(),
		MenuRow.setting("Music", "audio/music"),
		MenuRow.setting("Sound effects", "audio/effects"),
	]
	list.append(MenuRow.link("Controls", func() -> void: host.open(ControlsPage.new())))
	if OS.is_debug_build():
		list.append(MenuRow.link("Debug", func() -> void: host.open(DebugPage.new())).with_tag("Test builds"))
	if endless:
		list.append(MenuRow.action("Finish and see results", _menu.finish_endless))
	else:
		list.append(MenuRow.action("Quit to menu", _ask_quit))
	build_side_list("Paused", "", list, 64)


func _ask_quit() -> void:
	host.ask("Quit to menu", "You will lose this race.", ["Quit race", "Keep racing"], func(answer: int) -> void:
		if answer == 0:
			RaceManager.leave_race(), 1)
