class_name LoadingScreen
extends CanvasLayer
## Covers the screen while a race is made ready: the track's picture, its name
## and a bar that fills. RaceLauncher shows it for every race; on a computer
## that has loaded the track before it is only there for a few seconds.
##
##   LoadingScreen.open_race(get_tree())     covers the screen and starts the race scene
##
## RaceLauncher then reports to it: progress(0.4), and leave() at the end.

const FADE := 0.35
## After this long the screen says why it takes time.
const PATIENCE := 7.0
const RACE := "res://scenes/race_launcher.tscn"
## How full the bar is once the race's code is loaded.
const CODE_PART := 0.2

static var _current: LoadingScreen

var _track: TrackProfile
var _root: Control
var _fill: Panel
var _note: Label
var _goal := 0.0
var _shown := 0.0
var _since := Time.get_ticks_msec()
var _leaving := false


## Changes to the race scene with the selections in GameManager.
static func open_race(tree: SceneTree) -> void:
	if is_instance_valid(_current) and not _current._leaving:
		return      # a second press while it loads
	var s := cover(tree, GameManager.get_selected_track())
	await s.drawn()
	ResourceLoader.load_threaded_request(RACE)
	while ResourceLoader.load_threaded_get_status(RACE) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		s.progress(CODE_PART * (1.0 - exp(-s._age())))      # nothing tells how far scripts are
		await tree.process_frame
	s.progress(CODE_PART)
	tree.change_scene_to_packed(ResourceLoader.load_threaded_get(RACE))


## The screen on show, or a new one.
static func cover(tree: SceneTree, track: TrackProfile) -> LoadingScreen:
	if is_instance_valid(_current) and not _current._leaving:
		return _current
	var s := LoadingScreen.new()
	_current = s
	s._track = track
	tree.root.add_child(s)
	return s


func _ready() -> void:
	name = "LoadingScreen"
	layer = 90
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = Control.new()
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var back := ColorRect.new()
	back.color = MenuStyle.DARK
	_root.add_child(back)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if _track and _track.menu_picture != "" and ResourceLoader.exists(_track.menu_picture):
		var picture := TextureRect.new()
		picture.texture = load(_track.menu_picture)
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		_root.add_child(picture)
		picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var plate := MenuPlate.create(Rect2(60, 0, MenuStyle.wide_px(860), 0), _track.display_name if _track else "Loading")
	var area := plate.add_area(30)
	area.add_theme_constant_override("separation", 18)
	_note = MenuStyle.paragraph("Loading", 32, MenuStyle.colour(&"ink"))
	area.add_child(_note)
	var bar := Panel.new()
	bar.custom_minimum_size.y = 22
	bar.add_theme_stylebox_override("panel", MenuStyle.box(MenuStyle.colour(&"track"), 11))
	area.add_child(bar)
	_fill = Panel.new()
	_fill.add_theme_stylebox_override("panel", MenuStyle.box(MenuStyle.PINK, 11))
	bar.add_child(_fill)
	_fill.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	_fill.anchor_right = 0.0
	_root.add_child(plate)
	plate.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	plate.grow_vertical = Control.GROW_DIRECTION_BEGIN
	plate.offset_left = 60
	plate.offset_top = -60
	plate.offset_bottom = -60


## Waits until the screen is really on the display: what comes next may block.
## Counted in frames, because without a window, or minimised, nothing is ever drawn.
func drawn() -> void:
	for i in 3:
		await get_tree().process_frame


## How far the loading is, 0 to 1. It never goes back.
func progress(part: float) -> void:
	_goal = maxf(_goal, clampf(part, 0.0, 1.0))


## Fades out and removes itself.
func leave() -> void:
	if _leaving:
		return
	_leaving = true
	progress(1.0)
	var t := create_tween()
	t.tween_property(_root, "modulate:a", 0.0, FADE)
	t.tween_callback(queue_free)


## Nothing behind the screen may take a key or a button: not the menu page that
## opened it, and no pausing of a race that isn't ready.
func _input(_event: InputEvent) -> void:
	if not _leaving:
		get_viewport().set_input_as_handled()


## Seconds on show. By the clock: the engine shortens the delta of a blocked frame.
func _age() -> float:
	return (Time.get_ticks_msec() - _since) / 1000.0


func _process(delta: float) -> void:
	# A blocked frame must not make the bar jump.
	delta = minf(delta, 0.05)
	_shown = 1.0 if _leaving else lerpf(_shown, _goal, 1.0 - exp(-6.0 * delta))
	_fill.anchor_right = _shown
	if _age() > PATIENCE and not _leaving:
		_note.text = "Loading. The first time on this computer takes longer."
