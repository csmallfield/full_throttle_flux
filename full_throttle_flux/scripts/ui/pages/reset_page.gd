class_name ResetPage
extends MenuPage
## Everything that can be put back or erased. Each asks first, with the safe
## answer selected.

const SETTINGS: Array[String] = ["audio/", "look/", "hud/", "view/", "access/", "graphics/", "game/difficulty"]


func _build() -> void:
	build_list("Reset", "in Settings", [
		MenuRow.action("Reset settings", _ask.bind("Reset settings",
				"Put all settings back to their defaults? Controls and records stay as they are.", "Reset",
				func() -> void: Settings.reset(SETTINGS)))
				.with_help("Everything except your controls and records."),
		MenuRow.action("Reset controls", _ask.bind("Reset controls",
				"Put the controls of every device back to their defaults?", "Reset",
				func() -> void:
					Controls.reset_all()
					Settings.reset(["controls/"])))
				.with_help("Keyboard, controllers, and whether you hold the throttle."),
		MenuRow.action("Erase records on this PC", _ask.bind("Erase records",
				"Delete every time saved on this PC? This cannot be undone.", "Erase",
				RaceManager.erase_all_leaderboards))
				.with_help("Deletes all lap and race times saved on this PC."),
	], 78)


func _ask(heading: String, text: String, yes: String, do_it: Callable) -> void:
	host.ask(heading, text, [yes, "Cancel"], func(answer: int) -> void:
		if answer == 0:
			do_it.call(), 1)
