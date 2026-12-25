class_name SoundPage
extends MenuPage
## Advanced sound: one volume per kind of sound, where it comes out, and how.


func _build() -> void:
	var devices := AudioServer.get_output_device_list()
	var names: Array[String] = ["System default"]
	var values: Array = [""]
	for d in devices:
		if d != "Default":
			names.append(d)
			values.append(d)
	build_list("Advanced sound", "in Settings", [
		MenuRow.setting("Overall volume", "audio/master").with_group("Volume")
				.with_help("Everything at once."),
		MenuRow.setting("Music", "audio/music").with_group("")
				.with_help("Menu and race music."),
		MenuRow.setting("Sound effects", "audio/effects").with_group("")
				.with_help("Every sound that isn’t music. Engines and menu sounds also have their own volume below."),
		MenuRow.setting("Engines", "audio/engine").with_group("")
				.with_help("Only the engines, on top of the sound effects volume."),
		MenuRow.setting("Menu sounds", "audio/menu").with_group("")
				.with_help("Clicks and moves in the menus, on top of the sound effects volume."),
		MenuRow.setting("Speakers", "audio/device", names, values).with_group("Output").separated()
				.with_help("Which speakers or headphones to use."),
		MenuRow.setting("Loudness range", "audio/range", ["Full", "Reduced", "Night"]).with_group("")
				.with_help("Night makes quiet sounds louder and loud sounds quieter. Useful for small speakers and late evenings."),
		MenuRow.on_off("Mono", "audio/mono").with_group("")
				.with_help("Plays the same sound in both ears."),
		MenuRow.on_off("Mute in background", "audio/quiet_in_background").with_group("")
				.with_help("Silences the game when you switch to another window."),
		MenuRow.link("Music list", func() -> void: host.open(MusicPage.new())).with_group("Music").separated()
				.with_help("Choose which songs can play."),
		MenuRow.on_off("Show song name", "audio/song_name").with_group("")
				.with_help("Shows the title and artist when a new song starts."),
	], 66)
