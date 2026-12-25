class_name WelcomePage
extends MenuPage
## Asked once, the first time the game starts: the three settings that matter
## most before a first race. Start is selected, so one press is enough.


func _init() -> void:
	focused = 3


func prompts() -> Array:
	return [["move", "Move"], ["accept", "Start"]]


func back() -> void:
	_start()


func _build() -> void:
	add_picture("res://ui/menu/main.jpg")
	add_background(Color(MenuStyle.DARK, 0.4))
	var list: Array[MenuRow] = [
		MenuRow.setting("Difficulty", "game/difficulty", TrackPage.DIFFICULTIES),
		MenuRow.on_off("Subtitles", "hud/captions"),
		MenuRow.setting("Text size", "look/text_size", ["100%", "125%", "150%", "200%"], AccessibilityPage.TEXT_SIZES),
		MenuRow.action("Start", _start).separated(),
	]
	var width := minf(MenuStyle.wide_px(900), 1500.0)
	var plate := MenuPlate.create(Rect2((1920 - width) / 2.0, 220, width, 0), "Welcome")
	plate.add_area(34).add_child(MenuStyle.paragraph(
			"You can change these at any time in Settings.", 32, MenuStyle.colour(&"ink")))
	var area := plate.add_area()
	for r in list:
		area.add_child(r.sized(76, 32, 360.0 * MenuStyle.text_scale()))
	frame.add_child(plate)
	use_rows(list)


func _start() -> void:
	Settings.put("game/welcomed", true)
	host.back()
