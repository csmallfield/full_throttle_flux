extends CanvasLayer
class_name NowPlayingDisplay

## UI component that displays "Now Playing" information when a track starts
## Shows track name and artist in the lower-left corner with fade in/out

@export_group("Display Settings")
## How long the display stays visible (seconds)
@export var display_duration := 5.0

## Fade in duration (seconds)
@export var fade_in_time := 0.5

## Fade out duration (seconds)
@export var fade_out_time := 1.0

# UI Elements
var _container: PanelContainer
var _track_name_label: Label
var _artist_label: Label

var _display_timer: float = 0.0
var _is_showing := false
var _current_tween: Tween = null

func _ready() -> void:
	print("NowPlayingDisplay: _ready() called")
	# Process even when game is paused
	process_mode = Node.PROCESS_MODE_ALWAYS
	
	_create_ui()
	_hide_immediately()
	
	# Connect to playlist manager signal
	# We need to wait a frame for autoloads to be ready
	call_deferred("_connect_signals")

func _connect_signals() -> void:
	if MusicPlaylistManager:
		MusicPlaylistManager.track_started.connect(_on_track_started)
		MusicPlaylistManager.music_stopped.connect(_on_music_stopped)
		print("NowPlayingDisplay: Connected to MusicPlaylistManager signals")
		
		# Check if a track is already playing (we may have missed the signal)
		if MusicPlaylistManager.is_playing():
			var current = MusicPlaylistManager.get_current_track()
			print("NowPlayingDisplay: Music already playing, current track: ", current)
			if current:
				_show_track_info(current)
		else:
			print("NowPlayingDisplay: No music currently playing")
	else:
		print("NowPlayingDisplay: MusicPlaylistManager not found!")

func _create_ui() -> void:
	_container = PanelContainer.new()
	_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_container.add_theme_stylebox_override("panel", MenuStyle.pad(
			MenuStyle.box(Color(MenuStyle.DARK, 0.9), 20), 24, 8, 24, 8))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	_container.add_child(row)
	_track_name_label = MenuStyle.label("", 27, 600)
	row.add_child(_track_name_label)
	_artist_label = MenuStyle.label("", 27, 500, Color(1, 1, 1, 0.75))
	row.add_child(_artist_label)
	ScreenFit.pin(_container, Vector2(0, 1), Rect2(60, 1050, 0, 0))
	_container.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_container)

func _process(delta: float) -> void:
	if _is_showing:
		_display_timer -= delta
		if _display_timer <= 0:
			_fade_out()

func _on_track_started(track: MusicTrack) -> void:
	if track == null:
		return
	
	_show_track_info(track)

func _on_music_stopped() -> void:
	_fade_out()

func _show_track_info(track: MusicTrack) -> void:
	if not Settings.get_value("audio/song_name"):
		return
	print("NowPlayingDisplay: Showing track - ", track.track_name, " by ", track.artist)
	
	# Update text
	_track_name_label.text = track.track_name
	_artist_label.text = track.artist
	_artist_label.visible = track.artist != "" and track.artist != "Unknown Artist"
	
	# Reset timer
	_display_timer = display_duration
	_is_showing = true
	
	# Cancel any existing tween
	if _current_tween and _current_tween.is_valid():
		_current_tween.kill()
	
	# Fade in
	_container.modulate.a = 0.0
	_container.visible = true
	
	_current_tween = create_tween()
	_current_tween.tween_property(_container, "modulate:a", 1.0, fade_in_time)

func _fade_out() -> void:
	if not _is_showing:
		return
	
	_is_showing = false
	
	# Cancel any existing tween
	if _current_tween and _current_tween.is_valid():
		_current_tween.kill()
	
	_current_tween = create_tween()
	_current_tween.tween_property(_container, "modulate:a", 0.0, fade_out_time)
	_current_tween.tween_callback(func(): _container.visible = false)

func _hide_immediately() -> void:
	_container.visible = false
	_container.modulate.a = 0.0
	_is_showing = false

## Manually show track info (for testing or manual triggers)
func show_track(track: MusicTrack) -> void:
	_show_track_info(track)

## Force hide the display
func hide_display() -> void:
	_fade_out()
