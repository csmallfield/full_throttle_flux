class_name GraphicsPage
extends MenuPage
## Advanced graphics: the display, then each part of the Quality setting.

const RESOLUTIONS: Array[String] = ["Match screen", "1440 lines", "1080 lines", "900 lines"]
const AA_NAMES: Array[String] = ["Off", "MSAA 2x + SMAA", "MSAA 4x + SMAA", "TAA", "FSR 2"]
const AA_VALUES := [4, 0, 1, 2, 3]              # GraphicsSettings.AA
const SHADOWS: Array[String] = ["Low", "High", "Ultra"]
const EFFECTS: Array[String] = ["Off", "Low", "Medium", "High"]
const EFFECT_VALUES := [3, 0, 1, 2]             # FxSettings.Quality
const LIMITS := [0, 144, 120, 60, 30]


func _build() -> void:
	var list: Array[MenuRow] = [
		# From the window itself: it can differ from what is saved.
		MenuRow.choice("Display mode", ["Full screen", "Windowed"], int(GraphicsSettings.is_windowed()), _set_windowed)
				.with_group("Display")
				.with_help("Full screen always uses your screen’s own resolution and shape."),
	]
	if DisplayServer.get_screen_count() > 1:
		list.append(_screen_row())
	list.append_array([
		MenuRow.setting("3D resolution", "graphics/render_scale", RESOLUTIONS).with_group("").with_extra(_resolution_facts)
				.with_help("How sharp the race itself is drawn. Menus and the HUD stay at full sharpness. Lower this first if the game runs slowly."),
		MenuRow.setting("Frame rate limit", "graphics/fps_limit", ["No limit", "144", "120", "60", "30"], LIMITS).with_group("")
				.with_help("Stops the game drawing more frames than you need. Lower limits mean less heat and noise."),
		MenuRow.setting("VSync", "graphics/vsync", ["Off", "On", "Adaptive"]).with_group("")
				.with_help("Stops the picture tearing. Turn it off for the quickest response. Adaptive turns itself off while the game can’t keep up."),
		_hdr_row(),
		MenuRow.link("Brightness setup", func() -> void: host.open(PicturePage.new())).with_group("")
				.with_help("Match the game to your screen with a test picture."),
		MenuRow.setting("Anti-aliasing", "graphics/aa", AA_NAMES, AA_VALUES).with_group("Quality").separated()
				.with_help("Smooths jagged edges. MSAA is the clearest at speed. TAA and FSR 2 are softer."),
		MenuRow.setting("Shadows", "graphics/shadows", SHADOWS).with_group("")
				.with_help("How sharp shadows are."),
		MenuRow.setting("Effects", "graphics/fx", EFFECTS, EFFECT_VALUES).with_group("")
				.with_help("Dust, spray, trails and impact sparks. Off leaves only the engine glow. How many particles there are changes from the next race."),
		MenuRow.setting("Road detail", "graphics/surface_tier", ["Low", "High"]).with_group("")
				.with_help("Panels, wear and markings on the road."),
		MenuRow.on_off("Motion blur", "graphics/blur").with_group("")
				.with_help("Blurs fast movement. Turn it off if it makes you feel unwell."),
		MenuRow.action("Reset this page", _reset).with_group(" ").separated()
				.with_help("Puts the graphics settings back to Standard. The display mode and screen stay as they are."),
	])
	build_list("Advanced graphics", "in Settings", list, 56)


func _enter_tree() -> void:
	PictureOutput.hdr_changed.connect(refresh)


func _exit_tree() -> void:
	PictureOutput.hdr_changed.disconnect(refresh)


func _hdr_row() -> MenuRow:
	return MenuRow.on_off("HDR", "graphics/hdr").with_group("").with_extra(_hdr_facts) \
			.with_help("Brighter lights and richer colour on screens that support it. It switches itself off on screens that don’t, so you can leave it on.")


func _hdr_facts() -> Control:
	return facts([
		["Your screen", "Offers HDR" if PictureOutput.is_supported() else "No HDR"],
		["In use now", "HDR" if PictureOutput.hdr else "Standard"],
	])


## The option a setting stands on, for settings whose values are 0, 1, 2...
static func pick_name(names: Array[String], key: String) -> String:
	return names[Settings.get_value(key)]


func _set_windowed(i: int) -> void:
	Settings.put("graphics/windowed", i == 1)
	# Again, for when the saved value was already this but the window wasn't.
	GraphicsSettings.set_windowed(i == 1)


func _screen_row() -> MenuRow:
	var names: Array[String] = []
	for i in DisplayServer.get_screen_count():
		var s := DisplayServer.screen_get_size(i)
		names.append("%d (%d × %d)" % [i + 1, s.x, s.y])
	return MenuRow.choice("Screen", names, get_window().current_screen,
			func(i: int) -> void: Settings.put("graphics/screen", i)).with_group("") \
			.with_help("Which monitor to use.")


func _resolution_facts() -> Control:
	var full := get_window().size
	var drawn := Vector2i(Vector2(full) * GraphicsSettings.scale_for_height(full.y))
	return facts([
		["Game window", "%d × %d" % [full.x, full.y]],
		["Race drawn at", "%d × %d" % [drawn.x, drawn.y]],
	])


func _reset() -> void:
	GraphicsSettings.use_preset(1)
	Settings.reset(["graphics/fps_limit", "graphics/vsync", "graphics/hdr"])
	refresh()
