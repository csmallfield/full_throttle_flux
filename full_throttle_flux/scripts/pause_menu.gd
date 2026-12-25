extends CanvasLayer
class_name PauseMenu
## Pausing during a race: the pause button, pausing by itself when the
## controller disconnects or another window comes to the front, the quick
## restart button, and the menu itself (PausePage). Resuming counts 3, 2, 1, so
## nobody is dropped into a corner.

const COUNT_STEP := 0.55
## Quick restart has to be held, because it sits next to the driving controls.
const RESTART_HOLD := 0.6

var _host: MenuHost
var _count: Label
## The countdown that is running; 0 = none.
var _count_id := 0
var _over := false
var _pause_at_start := false
var _restart_held := -1.0
var _restart_hint: PanelContainer


func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	_count = MenuStyle.title("", 170)
	_count.add_theme_color_override("font_outline_color", MenuStyle.DARK)
	_count.add_theme_constant_override("outline_size", 24)
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ScreenFit.pin(_count, Vector2(0.5, 0), Rect2(460, 190, 1000, 220))
	_count.visible = false
	add_child(_count)
	_restart_hint = PanelContainer.new()
	_restart_hint.add_theme_stylebox_override("panel", MenuStyle.pad(
			MenuStyle.box(Color(MenuStyle.DARK, 0.75), 20), 24, 6, 24, 8))
	_restart_hint.add_child(MenuStyle.label("Keep holding to restart", 36, 600))
	ScreenFit.pin(_restart_hint, Vector2(0.5, 1), Rect2(960, 720, 0, 0))
	_restart_hint.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_restart_hint.visible = false
	add_child(_restart_hint)
	RaceManager.race_started.connect(func() -> void:
		if _pause_at_start:
			_pause_by_itself())
	RaceManager.race_finished.connect(func(_t: float, _b: float) -> void: _over = true)
	RaceManager.endless_finished.connect(func(_n: int, _t: float, _b: float) -> void: _over = true)
	Input.joy_connection_changed.connect(func(device: int, connected: bool) -> void:
		if not connected and MenuHost.using_pad and device == MenuHost.device():
			_pause_by_itself())


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_pause_at_start = RaceManager.is_countdown()
		_pause_by_itself()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_pause_at_start = false


func _input(event: InputEvent) -> void:
	if _host == null and (event is InputEventKey or event is InputEventJoypadButton):
		MenuHost.note_device(event)
	if event.is_action_pressed("quick_restart") and _host == null and not _over:
		_restart_held = 0.0
	if event.is_action_pressed("pause"):
		if _host == null:
			pause()
		elif event.is_action_pressed("ui_cancel"):
			return   # Esc goes back one page at a time; the host does that
		else:
			resume()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if _restart_held >= 0.0:
		_restart_held += delta
		if _host or _over or not Input.is_action_pressed("quick_restart"):
			_restart_held = -1.0
		elif _restart_held >= RESTART_HOLD:
			RaceManager.restart_race()
	_restart_hint.visible = _restart_held >= 0.0


func pause() -> void:
	if _over or _host or not (RaceManager.is_racing() or _count_id != 0):
		return
	_stop_count()
	RaceManager.pause_race()
	MusicPlaylistManager.pause_music()
	AudioManager.play_pause()
	_host = MenuHost.new()
	_host.over_game = true
	add_child(_host)
	_host.open(PausePage.new(self))


func resume() -> void:
	AudioManager.play_resume()
	_close()
	_count_id = Time.get_ticks_usec()
	var id := _count_id
	for n: int in [3, 2, 1]:
		_count.text = str(n)
		_count.visible = true
		await get_tree().create_timer(COUNT_STEP).timeout
		if _count_id != id:
			return   # paused again
	_stop_count()
	_run_on()


## Ends an endless session: the results come up as after a race.
func finish_endless() -> void:
	_close()
	_run_on()
	RaceManager.finish_endless()


func _run_on() -> void:
	RaceManager.resume_race()
	MusicPlaylistManager.resume_music()


func _close() -> void:
	_host.queue_free()
	_host = null


func _stop_count() -> void:
	_count_id = 0
	_count.visible = false


## Not in tools that run a race from a script: they must not stop when the
## window loses the focus.
func _pause_by_itself() -> void:
	if get_tree().get_script() == null:
		pause()
