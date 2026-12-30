extends Node
## Saved settings (autoload "Settings"). First in the autoload list, so every
## other autoload can read its values in _ready().
##
##   Settings.get_value("audio/music")        the saved value, or its default
##   Settings.put("audio/music", 60)          change it; saved shortly after
##   Settings.changed.connect(...)            (key, value) after every change
##
## Two files, because graphics belong to one computer while everything else can
## follow the player (Steam Cloud later):
##   user://settings.cfg   the player: sound, menu look, last choices
##   user://graphics.cfg   this computer: sections in DEVICE_SECTIONS
##
## A new setting is one line in DEFAULTS, and one in LIMITS if it is a number.
## Values that don't fit (wrong type, out of range) fall back or are clamped on
## load. Keys this version doesn't know are kept in the file.

signal changed(key: String, value: Variant)

const PLAYER_FILE := "user://settings.cfg"
const DEVICE_FILE := "user://graphics.cfg"
const DEVICE_SECTIONS: Array[String] = ["graphics"]
const SAVE_DELAY := 0.5

const DEFAULTS := {
	# Percent. 80 is the mix as it was made, see AudioManager.percent_to_db().
	"audio/master": 100,
	"audio/music": 80,
	"audio/effects": 80,
	"audio/engine": 80,
	"audio/menu": 80,
	# Name of the output device, or "" for the system's own choice.
	"audio/device": "",
	# AudioManager.Loudness: full, reduced, night.
	"audio/range": 0,
	"audio/mono": false,
	"audio/quiet_in_background": true,
	# File names of songs the player switched off.
	"audio/songs_off": [],
	"audio/song_name": true,
	"look/dark": false,
	# Percent: 100, 125, 150 or 200.
	"look/text_size": 100,
	"look/motion": true,
	# HUDRace.Level: standard, minimal, off.
	"hud/level": 0,
	"hud/captions": true,
	# AGCamera2097.View: standard, close, nose.
	"view/camera": 0,
	# Position on the slider; 50 = the view as it was made, see
	# AGCamera2097.fov_degrees().
	"view/fov": 50,
	"access/shake": 100,
	"access/less_flashing": false,
	"game/difficulty": 1,
	# The first-start questions have been answered.
	"game/welcomed": false,
	# 0 hold, 1 toggle, 2 automatic; see Controls.throttle().
	"controls/throttle": 0,
	# What was used last, so the menus open on it. Ids, not list positions.
	"last/mode": "race",
	"last/ship": "",
	"last/track": "",
	"last/initials": "",
	# The debug readout (F2): one switch for all, one per group.
	"debug/on": false,
	"debug/frame_rate": true,
	"debug/speed": true,
	"debug/hover": false,
	"debug/track": false,
	"debug/handling": false,
	"debug/input": false,
	"debug/visuals": false,
	"debug/orientation": false,
	"debug/position": false,
	"debug/respawn": false,
	"debug/weather": false,
	# Use HDR when the screen and system offer it; see PictureOutput.
	"graphics/hdr": true,
	# 50 = as the tracks were made.
	"graphics/brightness": 50,
	# Candelas per square metre; 0 = what the system reports.
	"graphics/hdr_white": 0,
	"graphics/hdr_peak": 0,
	# Values are the enums in GraphicsSettings and FxSettings.
	"graphics/aa": 1,
	"graphics/shadows": 1,
	"graphics/surface_tier": 1,
	"graphics/render_scale": 2,
	"graphics/fx": 2,
	"graphics/blur": true,
	"graphics/windowed": false,
	# Position in the system's list of screens; -1 = wherever the game opens.
	"graphics/screen": -1,
	# Frames per second; 0 = no limit.
	"graphics/fps_limit": 0,
	# DisplayServer.VSyncMode: off, on, adaptive.
	"graphics/vsync": 1,
}

## [lowest, highest] for whole-number settings.
const LIMITS := {
	"audio/master": [0, 100],
	"audio/music": [0, 100],
	"audio/effects": [0, 100],
	"audio/engine": [0, 100],
	"audio/menu": [0, 100],
	"audio/range": [0, 2],
	"look/text_size": [100, 200],
	"hud/level": [0, 2],
	"view/camera": [0, 2],
	"view/fov": [0, 100],
	"access/shake": [0, 100],
	"game/difficulty": [0, 2],
	"graphics/brightness": [0, 100],
	"graphics/hdr_white": [0, 1000],
	"graphics/hdr_peak": [0, 10000],
	"graphics/aa": [0, 4],
	"controls/throttle": [0, 2],
	"graphics/shadows": [0, 2],
	"graphics/surface_tier": [0, 1],
	"graphics/render_scale": [0, 3],
	"graphics/fx": [0, 3],
	"graphics/screen": [-1, 15],
	"graphics/fps_limit": [0, 1000],
	"graphics/vsync": [0, 2],
}

var _values := {}
## Path -> ConfigFile as loaded, so unknown keys survive a save.
var _files := {}
var _dirty := {}
var _save_in := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_all()


func _process(delta: float) -> void:
	_save_in -= delta
	if _save_in <= 0.0:
		flush()


func _exit_tree() -> void:
	flush()


func get_value(key: String) -> Variant:
	assert(DEFAULTS.has(key), "Settings: unknown key " + key)
	return _values.get(key, DEFAULTS.get(key))


func put(key: String, value: Variant) -> void:
	if not DEFAULTS.has(key):
		push_error("Settings: unknown key " + key)
		return
	value = _fit(key, value)
	if value == _values.get(key):
		return
	_values[key] = value
	var path := _path_of(key)
	_files[path].set_value(key.get_slice("/", 0), key.get_slice("/", 1), value)
	_dirty[path] = true
	_save_in = SAVE_DELAY
	set_process(true)
	changed.emit(key, value)


## Puts every setting whose key starts with one of `prefixes` back to default.
func reset(prefixes: Array[String]) -> void:
	for key: String in DEFAULTS:
		for p in prefixes:
			if key.begins_with(p):
				put(key, DEFAULTS[key])
				break


## Writes pending changes now. Runs by itself after a change and on quit.
func flush() -> void:
	set_process(false)
	for path: String in _dirty.keys():
		# Write beside the real file and swap, so a crash can't leave half a file.
		var tmp := path + ".tmp"
		var err: Error = _files[path].save(tmp)
		if err == OK:
			err = DirAccess.rename_absolute(tmp, path)
		if err != OK:
			push_error("Settings: could not save %s (%s)" % [path, error_string(err)])
	_dirty.clear()


func load_all() -> void:
	_values.clear()
	_dirty.clear()
	set_process(false)
	for path: String in [PLAYER_FILE, DEVICE_FILE]:
		var cf := ConfigFile.new()
		if FileAccess.file_exists(path) and cf.load(path) != OK:
			push_warning("Settings: %s is damaged; kept as .bad, using defaults" % path)
			DirAccess.rename_absolute(path, path + ".bad")
			cf = ConfigFile.new()
		_files[path] = cf
	for key: String in DEFAULTS:
		var cf: ConfigFile = _files[_path_of(key)]
		_values[key] = _fit(key, cf.get_value(key.get_slice("/", 0), key.get_slice("/", 1), DEFAULTS[key]))


## `value` made valid for `key`: the default's type, inside LIMITS.
func _fit(key: String, value: Variant) -> Variant:
	var fallback: Variant = DEFAULTS[key]
	if fallback is int and value is float:
		value = roundi(value)
	if typeof(value) != typeof(fallback):
		return fallback
	if LIMITS.has(key):
		return clampi(value, LIMITS[key][0], LIMITS[key][1])
	return value


func _path_of(key: String) -> String:
	return DEVICE_FILE if key.get_slice("/", 0) in DEVICE_SECTIONS else PLAYER_FILE
