extends ModeBase
class_name TimeTrialMode

## Time Trial Mode
## Assembles track and ship, then coordinates with RaceManager for race flow.

# ============================================================================
# MODE CONFIGURATION
# ============================================================================

@export var num_laps: int = 3

# ============================================================================
# OVERRIDES
# ============================================================================

func get_mode_id() -> String:
	return "time_trial"

# ============================================================================
# SETUP
# ============================================================================

func setup_race() -> void:
	# Configure RaceManager for time trial
	RaceManager.set_mode(RaceManager.RaceMode.TIME_TRIAL)
	RaceManager.total_laps = num_laps
	RaceManager.reset_race()
	
	# Get lap count from track profile if available
	var track_profile = GameManager.get_selected_track()
	if track_profile:
		num_laps = track_profile.default_laps
		RaceManager.total_laps = num_laps
	
	# Call parent setup (loads track, spawns ship, camera)
	await super.setup_race()
	
	# Connect RaceManager signals
	_connect_race_signals()

func _connect_race_signals() -> void:
	# Disconnect any existing connections first
	if RaceManager.race_started.is_connected(_on_race_manager_started):
		RaceManager.race_started.disconnect(_on_race_manager_started)
	if RaceManager.countdown_tick.is_connected(_on_countdown_tick):
		RaceManager.countdown_tick.disconnect(_on_countdown_tick)
	if RaceManager.race_finished.is_connected(_on_race_manager_finished):
		RaceManager.race_finished.disconnect(_on_race_manager_finished)
	if RaceManager.lap_completed.is_connected(_on_lap_completed):
		RaceManager.lap_completed.disconnect(_on_lap_completed)
	
	# Connect signals
	RaceManager.race_started.connect(_on_race_manager_started)
	RaceManager.countdown_tick.connect(_on_countdown_tick)
	RaceManager.race_finished.connect(_on_race_manager_finished)
	RaceManager.lap_completed.connect(_on_lap_completed)

# ============================================================================
# RACE FLOW
# ============================================================================

func start_countdown() -> void:
	print("TimeTrialMode: Starting countdown via RaceManager")
	# Use RaceManager's countdown instead of our own
	RaceManager.start_countdown()

func _do_countdown() -> void:
	# Override to do nothing - RaceManager handles countdown
	pass

func _on_countdown_tick(number: int) -> void:
	print("TimeTrialMode: Countdown %d" % number)
	
	# Keep ship locked during countdown
	if ship_instance and ship_instance.has_method("lock_controls"):
		if number > 0:
			ship_instance.lock_controls()
			# Hold ship in place
			ship_instance.velocity = Vector3.ZERO

func _on_race_manager_started() -> void:
	print("TimeTrialMode: Race started!")
	is_race_active = true
	
	# Unlock ship
	if ship_instance and ship_instance.has_method("unlock_controls"):
		ship_instance.unlock_controls()
	
	# Start music
	MusicPlaylistManager.start_race_music()
	
	race_started.emit()

func _on_lap_completed(lap_number: int, lap_time: float) -> void:
	print("TimeTrialMode: Lap %d completed in %.3f" % [lap_number, lap_time])
	
	# Play lap complete sound
	if lap_number < num_laps:
		AudioManager.play_lap_complete()
	
	# Final lap warning
	if lap_number == num_laps - 1:
		AudioManager.play_final_lap()

func _on_race_manager_finished(total_time: float, best_lap: float) -> void:
	print("TimeTrialMode: Race finished! Total: %.3f, Best lap: %.3f" % [total_time, best_lap])
	is_race_active = false
	
	# Lock ship, and let an AI fly it on
	if ship_instance and ship_instance.has_method("lock_controls"):
		ship_instance.lock_controls()
	_finish_flying()
	
	# Play finish sound
	AudioManager.play_race_finish()
	
	# The song plays on to its end
	MusicPlaylistManager.finish_song()
	
	# Results are handled by ResultsScreen listening to RaceManager
	
	race_finished.emit({
		"total_time": total_time,
		"best_lap": best_lap,
		"lap_times": RaceManager.lap_times.duplicate()
	})

# ============================================================================
# CLEANUP
# ============================================================================

func cleanup() -> void:
	# Disconnect signals
	if RaceManager.race_started.is_connected(_on_race_manager_started):
		RaceManager.race_started.disconnect(_on_race_manager_started)
	if RaceManager.countdown_tick.is_connected(_on_countdown_tick):
		RaceManager.countdown_tick.disconnect(_on_countdown_tick)
	if RaceManager.race_finished.is_connected(_on_race_manager_finished):
		RaceManager.race_finished.disconnect(_on_race_manager_finished)
	if RaceManager.lap_completed.is_connected(_on_lap_completed):
		RaceManager.lap_completed.disconnect(_on_lap_completed)
	
	# Call parent cleanup
	super.cleanup()
