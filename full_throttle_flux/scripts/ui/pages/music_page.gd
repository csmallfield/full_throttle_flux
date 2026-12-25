class_name MusicPage
extends MenuPage
## Which songs can play. A song that is switched off finishes if it is playing.


func _build() -> void:
	var list: Array[MenuRow] = []
	for song in MusicPlaylistManager.all_songs():
		var where := "Plays in menus and races."
		if not song.use_in_race:
			where = "Plays in menus."
		elif not song.use_in_menu:
			where = "Plays in races."
		var by := "By %s. " % song.artist if song.artist != "" and song.artist != "Unknown Artist" else ""
		var id := MusicPlaylistManager.song_id(song)
		var on: bool = not id in Settings.get_value("audio/songs_off")
		list.append(MenuRow.choice(song.track_name, ["Off", "On"], int(on), _switch.bind(id))
				.with_help(by + where + " With every song off there is no music."))
	build_list("Music list", "in Advanced sound", list, 66)


func _switch(on: int, id: String) -> void:
	# A copy: the saved array itself must not change behind Settings' back.
	var off: Array = Settings.get_value("audio/songs_off").duplicate()
	if on == 1:
		off.erase(id)
	else:
		off.append(id)
	Settings.put("audio/songs_off", off)
