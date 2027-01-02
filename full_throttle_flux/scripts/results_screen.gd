extends CanvasLayer
class_name ResultsScreen
## Shows ResultsPage as soon as the player finishes. The race goes on behind it.

## Buttons do nothing for this long, because A is also the throttle.
const DEAF_TIME := 0.8

var _deaf := 0.0


func _ready() -> void:
	layer = 5
	RaceManager.race_finished.connect(func(total: float, best: float) -> void:
		_open(total, best, RaceManager.lap_times.duplicate()))
	RaceManager.endless_finished.connect(func(_n: int, total: float, best: float) -> void:
		_open(total, best, RaceManager.endless_all_lap_times.duplicate()))


func _open(total: float, best: float, laps: Array) -> void:
	_deaf = DEAF_TIME
	# In this frame the ship goes to an AI and the lap is filed. The page is the
	# dearest of the three, so it gets a frame of its own.
	for i in 2:
		await get_tree().process_frame
	var host := MenuHost.new()
	host.over_game = true
	add_child(host)
	host.open(ResultsPage.new(total, best, laps))


func _process(delta: float) -> void:
	_deaf -= delta


func _input(event: InputEvent) -> void:
	if _deaf > 0.0 and not event is InputEventMouseMotion:
		get_viewport().set_input_as_handled()
