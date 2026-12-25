class_name AccessibilityPage
extends MenuPage
## More accessibility: reading, motion and driving.

const TEXT_SIZES := [100, 125, 150, 200]


func _build() -> void:
	build_list("Accessibility", "in Settings", [
		MenuRow.setting("Text size", "look/text_size", ["100%", "125%", "150%", "200%"], TEXT_SIZES).with_group("Reading")
				.with_help("For every menu, the HUD and subtitles. Long pages scroll."),
		MenuRow.setting("Menu colours", "look/dark", ["Light", "Dark"]).with_group("")
				.with_help("Light or dark plates. Both are easy to read."),
		MenuRow.on_off("Subtitles", "hud/captions").with_group("")
				.with_help("Shows important race sounds as text."),
		MenuRow.setting("Camera shake", "access/shake").with_group("Motion").separated()
				.with_help("How much the camera jolts when you hit something. 0 turns it off."),
		MenuRow.on_off("Motion blur", "graphics/blur").with_group("")
				.with_help("Blurs fast movement. Turn it off if it makes you feel unwell."),
		MenuRow.setting("Flashing effects", "access/less_flashing", ["Full", "Reduced"]).with_group("")
				.with_help("Reduced softens the flashes of boost pads and hard hits."),
		MenuRow.on_off("Moving menus", "look/motion").with_group("")
				.with_help("Pages that slide in, and the turning ship on the ship screen."),
		MenuRow.setting("Accelerate", "controls/throttle", ["Hold", "Toggle", "Automatic"]).with_group("Driving").separated()
				.with_help("Toggle: press once to go, again to stop. Automatic: always on. Brake cuts it in both, and appears in Controls."),
		SettingsPage.assist_row().with_group(""),
	], 66)
