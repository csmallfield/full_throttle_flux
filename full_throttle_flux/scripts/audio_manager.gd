extends Node

## Global Audio Manager Singleton
## Handles UI sounds, sound effects, and the volume of each channel
## The volumes themselves live in Settings ("audio/...")
## NOTE: Music playback is handled by MusicPlaylistManager

# ============================================================================
# CHANNELS (audio buses, default_bus_layout.tres)
#   Master
#     Music
#     SFX          impacts, boosts, wind, race sounds
#       Engine     every ship's engine
#       UI         menu clicks
# Engine and UI run through SFX, so "Sound effects" turns all of them down.
# Volume belongs to the channel: players only set their own mix level.
# ============================================================================

const BUS_MASTER := &"Master"
const BUS_MUSIC := &"Music"
const BUS_SFX := &"SFX"
const BUS_ENGINE := &"Engine"
const BUS_UI := &"UI"

## The "Loudness range" setting. Night makes quiet sounds louder and loud
## sounds quieter; Reduced does half of that.
enum Loudness { FULL, REDUCED, NIGHT }

## An important sound, as text for the subtitles.
signal captioned(text: String)

const VOLUME_BUSES := {
	"audio/master": BUS_MASTER,
	"audio/music": BUS_MUSIC,
	"audio/effects": BUS_SFX,
	"audio/engine": BUS_ENGINE,
	"audio/menu": BUS_UI,
}

# ============================================================================
# UI SOUND PATHS
# ============================================================================

const SFX_UI_HOVER := "res://sounds/ui/ui_hover.wav"
const SFX_UI_SELECT := "res://sounds/ui/ui_select.wav"
const SFX_UI_BACK := "res://sounds/ui/ui_back.wav"
const SFX_UI_PAUSE := "res://sounds/ui/ui_pause.wav"
const SFX_UI_RESUME := "res://sounds/ui/ui_resume.wav"
const SFX_UI_KEYSTROKE := "res://sounds/ui/ui_keystroke.wav"

# ============================================================================
# RACE SOUND PATHS
# ============================================================================

const SFX_COUNTDOWN_BEEP := "res://sounds/race/countdown_beep.wav"
const SFX_COUNTDOWN_GO := "res://sounds/race/countdown_go.wav"
const SFX_LAP_COMPLETE := "res://sounds/race/lap_complete.wav"
const SFX_FINAL_LAP := "res://sounds/race/final_lap.wav"
const SFX_RACE_FINISH := "res://sounds/race/race_finish.wav"
const SFX_WRONG_WAY := "res://sounds/race/wrong_way.wav"
const SFX_NEW_RECORD := "res://sounds/race/new_record.wav"
const SFX_LINE_CROSS := "res://sounds/ambient/line_cross.wav"

# ============================================================================
# AUDIO PLAYERS
# ============================================================================

var _ui_player_pool: Array[AudioStreamPlayer] = []
var _sfx_player_pool: Array[AudioStreamPlayer] = []

const UI_POOL_SIZE := 4
const SFX_POOL_SIZE := 8

# Preloaded sounds cache
var _sound_cache: Dictionary = {}

var _squeeze: AudioEffectCompressor
var _limit: AudioEffectHardLimiter
var _mono: AudioEffectStereoEnhance
var _in_background := false

# ============================================================================
# INITIALIZATION
# ============================================================================

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # Audio works even when paused
	_create_sound_pools()
	_preload_ui_sounds()
	_mono = AudioEffectStereoEnhance.new()
	_mono.pan_pullout = 0.0
	_squeeze = AudioEffectCompressor.new()
	_limit = AudioEffectHardLimiter.new()
	_limit.ceiling_db = -0.5
	for effect: AudioEffect in [_squeeze, _limit, _mono]:
		AudioServer.add_bus_effect(0, effect)
	for key: String in VOLUME_BUSES:
		_apply_volume(key)
	_apply_output()
	Settings.changed.connect(func(key: String, _value: Variant) -> void:
		if VOLUME_BUSES.has(key):
			_apply_volume(key)
		elif key.begins_with("audio/"):
			_apply_output())


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_in_background = what == NOTIFICATION_APPLICATION_FOCUS_OUT
		_apply_volume("audio/master")

func _create_sound_pools() -> void:
	# UI sound pool
	for i in range(UI_POOL_SIZE):
		var player = AudioStreamPlayer.new()
		player.name = "UIPlayer_%d" % i
		player.bus = BUS_UI
		add_child(player)
		_ui_player_pool.append(player)
	
	# SFX sound pool (for non-positional sounds)
	for i in range(SFX_POOL_SIZE):
		var player = AudioStreamPlayer.new()
		player.name = "SFXPlayer_%d" % i
		player.bus = BUS_SFX
		add_child(player)
		_sfx_player_pool.append(player)

func _preload_ui_sounds() -> void:
	# Preload commonly used UI sounds
	_preload_sound(SFX_UI_HOVER)
	_preload_sound(SFX_UI_SELECT)
	_preload_sound(SFX_UI_BACK)
	_preload_sound(SFX_UI_PAUSE)
	_preload_sound(SFX_UI_RESUME)
	_preload_sound(SFX_UI_KEYSTROKE)

func _preload_sound(path: String) -> void:
	if ResourceLoader.exists(path):
		_sound_cache[path] = load(path)

# ============================================================================
# VOLUME
# ============================================================================

## A volume setting (0-100) as decibels for its channel. On the master channel
## 100 is unchanged. On the others 80 is unchanged and 100 is 10 dB louder.
static func percent_to_db(percent: int, unity := 80) -> float:
	if percent <= unity:
		return lerpf(-40.0, 0.0, percent / float(unity))
	return lerpf(0.0, 10.0, (percent - unity) / float(100 - unity))


func _apply_volume(key: String) -> void:
	var bus := AudioServer.get_bus_index(VOLUME_BUSES[key])
	var percent: int = Settings.get_value(key)
	var quiet: bool = key == "audio/master" and _in_background and Settings.get_value("audio/quiet_in_background")
	AudioServer.set_bus_mute(bus, percent == 0 or quiet)
	AudioServer.set_bus_volume_db(bus, percent_to_db(percent, 100 if key == "audio/master" else 80))


func _apply_output() -> void:
	var range_: Loudness = Settings.get_value("audio/range")
	_squeeze.threshold = -26.0 if range_ == Loudness.NIGHT else -20.0
	_squeeze.ratio = 6.0 if range_ == Loudness.NIGHT else 3.0
	_squeeze.gain = 9.0 if range_ == Loudness.NIGHT else 5.0
	AudioServer.set_bus_effect_enabled(0, 0, range_ != Loudness.FULL)
	AudioServer.set_bus_effect_enabled(0, 1, range_ != Loudness.FULL)
	AudioServer.set_bus_effect_enabled(0, 2, Settings.get_value("audio/mono"))
	# A device that isn't plugged in now is kept in the settings, not used.
	var device: String = Settings.get_value("audio/device")
	if device == "" or not device in AudioServer.get_output_device_list():
		device = "Default"
	if AudioServer.output_device != device:
		AudioServer.output_device = device

# ============================================================================
# SOUND EFFECTS
# ============================================================================

func play_ui_sound(path: String, volume_db := 0.0, pitch := 1.0) -> void:
	_play_from_pool(_ui_player_pool, path, volume_db, pitch)

func play_sfx(path: String, volume_db := 0.0, pitch := 1.0) -> void:
	_play_from_pool(_sfx_player_pool, path, volume_db, pitch)

func _play_from_pool(pool: Array[AudioStreamPlayer], path: String, volume_db: float, pitch: float) -> void:
	var stream: AudioStream
	
	# Check cache first
	if path in _sound_cache:
		stream = _sound_cache[path]
	elif ResourceLoader.exists(path):
		stream = load(path)
		_sound_cache[path] = stream
	else:
		print("AudioManager: Sound file not found: ", path)
		return
	
	# Find available player in pool
	for player in pool:
		if not player.playing:
			player.stream = stream
			player.volume_db = volume_db
			player.pitch_scale = pitch
			player.play()
			return
	
	# All players busy, use first one (interrupting it)
	pool[0].stream = stream
	pool[0].volume_db = volume_db
	pool[0].pitch_scale = pitch
	pool[0].play()

# ============================================================================
# CONVENIENCE METHODS FOR UI SOUNDS
# ============================================================================

func play_hover() -> void:
	play_ui_sound(SFX_UI_HOVER, -6.0)

func play_select() -> void:
	play_ui_sound(SFX_UI_SELECT, -10.0)

func play_back() -> void:
	play_ui_sound(SFX_UI_BACK, -10.0)

func play_pause() -> void:
	play_ui_sound(SFX_UI_PAUSE, -10.0)

func play_resume() -> void:
	play_ui_sound(SFX_UI_RESUME, -10.0)

func play_keystroke() -> void:
	play_ui_sound(SFX_UI_KEYSTROKE, -3.0, randf_range(0.95, 1.05))

# ============================================================================
# CONVENIENCE METHODS FOR RACE SOUNDS
# ============================================================================

func play_countdown_beep() -> void:
	play_sfx(SFX_COUNTDOWN_BEEP, -6.0)

func play_countdown_go() -> void:
	play_sfx(SFX_COUNTDOWN_GO, -6.0)

func play_lap_complete() -> void:
	captioned.emit("Lap complete")
	play_sfx(SFX_LAP_COMPLETE)

func play_final_lap() -> void:
	captioned.emit("Final lap")
	play_sfx(SFX_FINAL_LAP, 3.0)

func play_race_finish() -> void:
	captioned.emit("Finish")
	play_sfx(SFX_RACE_FINISH)

func play_wrong_way() -> void:
	play_sfx(SFX_WRONG_WAY)

func play_new_record() -> void:
	captioned.emit("New record")
	play_sfx(SFX_NEW_RECORD)

func play_line_cross() -> void:
	play_sfx(SFX_LINE_CROSS, -3.0)
