class_name PicturePage
extends MenuPage
## Brightness setup. The HDR rows are only there while HDR runs.

## Candelas per square metre ("nits"); 0 = automatic.
const WHITES := [0, 100, 150, 203, 250, 300, 400, 480]
const PEAKS := [0, 400, 500, 600, 800, 1000, 1200, 1500, 2000, 3000, 4000]


func _enter_tree() -> void:
	PictureOutput.hdr_changed.connect(_on_hdr_changed)


func _exit_tree() -> void:
	PictureOutput.hdr_changed.disconnect(_on_hdr_changed)


func _on_hdr_changed() -> void:
	focused = 0
	refresh()


func _build() -> void:
	var list: Array[MenuRow] = [
		MenuRow.setting("Brightness", "graphics/brightness").with_extra(_picture.bind(TestPicture.Kind.BRIGHTNESS))
				.with_help("Adjust until the dark logo is only just visible. 50 is how the tracks were made."),
	]
	if PictureOutput.can_set_white():
		list.append(MenuRow.setting("HDR white level", "graphics/hdr_white", _names(WHITES), WHITES)
				.with_extra(_picture.bind(TestPicture.Kind.WHITE))
				.with_help("How bright menus and ordinary white areas are. Automatic follows your system’s own setting."))
	if PictureOutput.can_set_peak():
		list.append(MenuRow.setting("HDR peak brightness", "graphics/hdr_peak", _names(PEAKS), PEAKS)
				.with_extra(_picture.bind(TestPicture.Kind.PEAK))
				.with_help("How bright the sun, engines and boosts can get. Raise it until the logo disappears into the white, then go back one step."))
	list.append(MenuRow.action("Reset this page", _reset).separated()
			.with_help("Puts brightness and the HDR levels back to their defaults."))
	_room_for_extra = true
	build_list("Brightness setup", "", list, 78)


func _picture(kind: TestPicture.Kind) -> Control:
	return TestPicture.new(kind, 130.0 if MenuStyle.is_wide() else 220.0)


func _names(values: Array) -> Array[String]:
	var names: Array[String] = []
	for v: int in values:
		names.append("Automatic" if v == 0 else "%d nits" % v)
	return names


func _reset() -> void:
	Settings.reset(["graphics/brightness", "graphics/hdr_white", "graphics/hdr_peak"])
	refresh()
