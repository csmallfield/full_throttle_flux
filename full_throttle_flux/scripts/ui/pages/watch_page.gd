class_name WatchPage
extends MenuPage
## Nothing but the race, filmed by the CinematicDirector. The button names at the
## bottom fade out; any button brings them back.

const SHOW_TIME := 4.0

var _director: CinematicDirector


func _init(director: CinematicDirector) -> void:
	_director = director


func prompts() -> Array:
	var list := [["view", "Next camera"]]
	if RaceManager.is_race_mode():
		list.append(["sides", "Other ship"])
	list.append(["back", "Results"])
	return list


func _build() -> void:
	pass


func _enter_tree() -> void:
	_show_songs(false)


func _exit_tree() -> void:
	_show_songs(true)


## The name of the next song would pop up in the picture.
func _show_songs(on: bool) -> void:
	if not is_instance_valid(_director) or not _director.is_inside_tree():
		return
	for d: CanvasLayer in _director.get_parent().find_children("*", "NowPlayingDisplay", true, false):
		d.visible = on


func take_focus() -> void:
	_show_names.call_deferred()


func back() -> void:
	# Back to the director's own choice of ships.
	_director.wanted = null
	super()


func _show_names() -> void:
	host.fade_prompts(SHOW_TIME)


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_pressed() or event.is_echo() or event is InputEventMouseMotion:
		return
	if event.is_action("ui_cancel"):
		return   # the host goes back
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			back()
			get_viewport().set_input_as_handled()
		return
	var step := 0
	if event is InputEventJoypadButton:
		step = int(event.button_index == JOY_BUTTON_RIGHT_SHOULDER) - int(event.button_index == JOY_BUTTON_LEFT_SHOULDER)
	elif event is InputEventKey:
		step = int(event.is_action("ui_right")) - int(event.is_action("ui_left"))
	if step != 0:
		_director.next_ship(step)
	elif event.is_action("change_view"):
		_director.next_camera()
	_show_names()
	get_viewport().set_input_as_handled()
