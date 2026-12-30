class_name SettingsPage
extends MenuPage
## Settings: what most people change, with a page behind it for everything else.
## The list of rows here is the design; what a setting does lives with its owner
## (GraphicsSettings, AudioManager, HUDRace and so on).

const HUD_LEVELS: Array[String] = ["Standard", "Minimal", "Off"]
const VIEWS: Array[String] = ["Standard", "Close", "Nose"]


func _build() -> void:
	build_list("Settings", "", [
		MenuRow.setting("Difficulty", "game/difficulty", TrackPage.DIFFICULTIES).with_group("Game")
				.with_help("How fast the other ships are. You can also change this on the track screen."),
		MenuRow.setting("HUD", "hud/level", HUD_LEVELS).with_group("").with_extra(HudPreview.new)
				.with_help("How much is on screen while you race. The countdown and the wrong way warning always show."),
		MenuRow.setting("View", "view/camera", VIEWS).with_group("")
				.with_help("Where you see the race from: behind the ship, closer and lower behind it, or from its nose. You can also change it while racing; see Change controls."),
		fov_row().with_group("")
				.with_help("How much you see to the sides. The middle is the view the game is made for. Wider feels faster and makes everything ahead smaller. The far right is just for fun."),
		quality_row().with_group("Graphics").separated().with_extra(_preset_facts)
				.with_help("Standard is the look the game is tuned for. Low is for older PCs. High adds sharper shadows and full resolution."),
		MenuRow.link("Advanced graphics", func() -> void: host.open(GraphicsPage.new())).with_group("")
				.with_help("Resolution, anti-aliasing, shadows, effects and display options."),
		MenuRow.setting("Music", "audio/music").with_group("Sound").separated()
				.with_help("Menu and race music."),
		MenuRow.setting("Sound effects", "audio/effects").with_group("")
				.with_help("Ships, impacts, boosts and menu sounds."),
		MenuRow.link("Advanced sound", func() -> void: host.open(SoundPage.new())).with_group("")
				.with_help("Separate engine volume, output device, night mode, mono and the music list."),
		assist_row().with_group("Accessibility").separated(),
		MenuRow.on_off("Subtitles", "hud/captions").with_group("")
				.with_help("Shows important race sounds as text, such as “Final lap” and “New record”."),
		MenuRow.link("More accessibility", func() -> void: host.open(AccessibilityPage.new())).with_group("")
				.with_help("Text size, menu colours, camera shake, flashing effects, and hold or toggle for the throttle."),
		MenuRow.link("Change controls", func() -> void: host.open(ControlsPage.new())).with_group("Controls").separated()
				.with_help("Change any control on any keyboard, controller, wheel or pedals."),
		MenuRow.link("Reset", func() -> void: host.open(ResetPage.new())).with_group(" ").separated()
				.with_help("Choose what to reset: settings, controls or records. Nothing is erased until you confirm."),
	], 54)


## The quality presets. "Custom" is only offered while it is the case. Also used
## by the pause menu.
static func quality_row() -> MenuRow:
	var now: int = GraphicsSettings.preset()
	var names: Array[String] = GraphicsSettings.PRESET_NAMES.slice(0, maxi(now + 1, GraphicsSettings.CUSTOM))
	var row := MenuRow.choice("Quality", names, now, Callable())
	row._on_change = func(i: int) -> void:
		GraphicsSettings.use_preset(i)
		row.options.resize(GraphicsSettings.CUSTOM)
	return row


## In degrees from side to side on a 16:9 screen. Also used by the pause menu.
static func fov_row() -> MenuRow:
	return MenuRow.setting("Field of view", "view/fov").shown_as(
			func(v: int) -> String: return "%d°" % AGCamera2097.fov_degrees(v))


static func assist_row() -> MenuRow:
	return MenuRow.action("Driving assist", Callable()).not_yet() \
			.with_help("Will steer you away from walls. Planned for a later version of the game.")


func _preset_facts() -> Control:
	return facts([
		["3D resolution", GraphicsPage.pick_name(GraphicsPage.RESOLUTIONS, "graphics/render_scale")],
		["Anti-aliasing", GraphicsPage.AA_NAMES[GraphicsPage.AA_VALUES.find(Settings.get_value("graphics/aa"))]],
		["Shadows", GraphicsPage.pick_name(GraphicsPage.SHADOWS, "graphics/shadows")],
		["Effects", GraphicsPage.EFFECTS[GraphicsPage.EFFECT_VALUES.find(Settings.get_value("graphics/fx"))]],
		["Motion blur", "On" if Settings.get_value("graphics/blur") else "Off"],
	])
