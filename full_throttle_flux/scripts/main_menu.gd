extends MenuHost
class_name MainMenu
## The main menu scene: intro, first-start questions, then the first page, and
## the menu music. The pages are in scripts/ui/pages/, the parts they share in
## scripts/ui/kit/.

## Set before changing to this scene to land on the track screen.
static var open_tracks := false
## The intro plays once per launch.
static var _intro_done := false


func _ready() -> void:
	super()
	if _intro_done or open_tracks:
		_open_menu()
	else:
		open(IntroPage.new(_after_intro))
	_intro_done = true
	if not MusicPlaylistManager.is_playing():
		MusicPlaylistManager.start_menu_music()


func _after_intro() -> void:
	replace(_main_page())
	_show_song_names()
	if not Settings.get_value("game/welcomed"):
		open(WelcomePage.new())


func _open_menu() -> void:
	open(_main_page())
	_show_song_names()
	if open_tracks:
		open_tracks = false
		var time_trial: bool = Settings.get_value("last/mode") != "race"
		open(ShipPage.new(time_trial))
		open(TrackPage.new(time_trial))


func _show_song_names() -> void:
	add_child(preload("res://scenes/now_playing_display.tscn").instantiate())


func _main_page() -> MainPage:
	var page := MainPage.new()
	# Open on what was played last, so a rematch is A, A, A.
	page.focused = 0 if Settings.get_value("last/mode") == "race" else 1
	return page
