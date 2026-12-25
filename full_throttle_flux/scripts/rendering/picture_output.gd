extends Node
## Brightness and HDR output (autoload "PictureOutput").
##
## HDR is asked for only while the screen and the system offer it, because
## asking for it changes how the normal picture is mixed. Looking again every
## second covers a window that moves to another screen and a player who switches
## HDR on in the system settings.
##
## Some tracks use a glow mode or tonemapper that only works in the normal
## range. They get another one while HDR runs; without HDR a track looks exactly
## as it was made.
##
## FTF_HDR=1 draws the HDR look on a normal screen, for tests.

## HDR started or stopped.
signal hdr_changed

const LOOK_EVERY := 1.0
## Brightness 0 and 100 are this many stops darker and brighter than 50.
const BRIGHTNESS_STOPS := 1.0

## Stand-ins while HDR runs, matched to the originals by eye and measurement
## (screenshots of the four circuits). Soft light glow -> screen, at this share
## of the track's intensity.
const GLOW_SHARE := 0.1
## Filmic and ACES -> AgX, with this much more exposure.
const AGX_EXPOSURE := 1.65

## True while the picture is really drawn for HDR.
var hdr := false

var _simulated := OS.get_environment("FTF_HDR") == "1"
var _look_in := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Settings.changed.connect(_on_setting_changed)
	# Tools choose their own window and picture.
	set_process(not _simulated and DisplayServer.get_name() != "headless" and get_tree().get_script() == null)
	if _simulated:
		get_window().use_hdr_2d = true
		hdr = true


func _process(delta: float) -> void:
	_look_in -= delta
	if _look_in <= 0.0:
		_look_in = LOOK_EVERY
		_look()


func _look() -> void:
	var wanted: bool = Settings.get_value("graphics/hdr") and is_supported()
	if get_window().hdr_output_requested != wanted:
		if wanted:
			_apply_levels()
		get_window().hdr_output_requested = wanted
	var runs := DisplayServer.window_is_hdr_output_enabled()
	if runs != hdr:
		hdr = runs
		_adapt_all()
		hdr_changed.emit()


func is_supported() -> bool:
	return DisplayServer.window_is_hdr_output_supported()


## Mac follows its own brightness setting for white; Linux for both.
func can_set_white() -> bool:
	return hdr and OS.get_name() == "Windows"


func can_set_peak() -> bool:
	return hdr and OS.get_name() in ["Windows", "macOS"]


## Scene brightness for the brightness setting; 1.0 = as made.
func exposure() -> float:
	return pow(2.0, (Settings.get_value("graphics/brightness") - 50) / 50.0 * BRIGHTNESS_STOPS)


## Call for every WorldEnvironment that comes into the game.
func adapt(world: WorldEnvironment) -> void:
	var env := world.environment
	if env == null:
		return
	# The Environment is shared with the cached scene, so it may come back
	# changed the next time the track loads.
	if not env.has_meta("as_made"):
		env.set_meta("as_made", [env.tonemap_exposure, env.tonemap_mode, env.glow_blend_mode, env.glow_intensity])
	var made: Array = env.get_meta("as_made")
	env.tonemap_exposure = made[0] * exposure()
	env.tonemap_mode = made[1]
	env.glow_blend_mode = made[2]
	env.glow_intensity = made[3]
	if not hdr:
		return
	if made[1] in [Environment.TONE_MAPPER_FILMIC, Environment.TONE_MAPPER_ACES]:
		env.tonemap_mode = Environment.TONE_MAPPER_AGX
		env.tonemap_exposure *= AGX_EXPOSURE
	if made[2] == Environment.GLOW_BLEND_MODE_SOFTLIGHT:
		env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
		env.glow_intensity *= GLOW_SHARE


func adapt_tree(from: Node) -> void:
	for world: WorldEnvironment in from.find_children("*", "WorldEnvironment", true, false):
		adapt(world)


func _adapt_all() -> void:
	adapt_tree(get_tree().root)


## 0 = automatic: the values the system reports for the screen.
func _apply_levels() -> void:
	var white: int = Settings.get_value("graphics/hdr_white")
	var peak: int = Settings.get_value("graphics/hdr_peak")
	if OS.get_name() == "Windows":
		DisplayServer.window_set_hdr_output_reference_luminance(white if white > 0 else -1)
	if OS.get_name() in ["Windows", "macOS"]:
		DisplayServer.window_set_hdr_output_max_luminance(peak if peak > 0 else -1)


func _on_setting_changed(key: String, _value: Variant) -> void:
	match key:
		"graphics/brightness": _adapt_all()
		"graphics/hdr": _look_in = 0.0
		"graphics/hdr_white", "graphics/hdr_peak":
			if hdr and not _simulated:
				_apply_levels()
