extends ModeBase
class_name EndlessMode

## Endless Mode
## Race continuously until player quits. Tracks lap count and best lap time.
## Player ends session via pause menu.

# ============================================================================
# OVERRIDES
# ============================================================================

func get_mode_id() -> String:
	return "endless"

# ============================================================================
# SETUP
# ============================================================================

func setup_race() -> void:
	# Configure RaceManager for endless mode
	RaceManager.set_mode(RaceManager.RaceMode.ENDLESS)
	RaceManager.total_laps = 999999  # Effectively infinite
	RaceManager.reset_race()
	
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
	if RaceManager.lap_completed.is_connected(_on_lap_completed):
		RaceManager.lap_completed.disconnect(_on_lap_completed)
	if RaceManager.endless_finished.is_connected(_on_endless_finished):
		RaceManager.endless_finished.disconnect(_on_endless_finished)
	
	# Connect signals
	RaceManager.race_started.connect(_on_race_manager_started)
	RaceManager.countdown_tick.connect(_on_countdown_tick)
	RaceManager.lap_completed.connect(_on_lap_completed)
	RaceManager.endless_finished.connect(_on_endless_finished)

# ============================================================================
# RACE FLOW
# ============================================================================

func start_countdown() -> void:
	print("EndlessMode: Starting countdown via RaceManager")
	RaceManager.start_countdown()

func _do_countdown() -> void:
	# Override to do nothing - RaceManager handles countdown
	pass

func _on_countdown_tick(number: int) -> void:
	print("EndlessMode: Countdown %d" % number)
	
	# Keep ship locked during countdown
	if ship_instance and ship_instance.has_method("lock_controls"):
		if number > 0:
			ship_instance.lock_controls()
			ship_instance.velocity = Vector3.ZERO

func _on_race_manager_started() -> void:
	print("EndlessMode: Race started!")
	is_race_active = true
	
	# Unlock ship
	if ship_instance and ship_instance.has_method("unlock_controls"):
		ship_instance.unlock_controls()
	
	# Start music
	MusicPlaylistManager.start_race_music()
	
	race_started.emit()

func _on_lap_completed(lap_number: int, lap_time: float) -> void:
	print("EndlessMode: Lap %d completed in %.3f" % [lap_number, lap_time])
	
	# Play lap complete sound
	AudioManager.play_lap_complete()

func _on_endless_finished(total_laps: int, total_time: float, best_lap: float) -> void:
	print("EndlessMode: Session ended! Laps: %d, Total: %.3f, Best lap: %.3f" % [total_laps, total_time, best_lap])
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
		"total_laps": total_laps,
		"total_time": total_time,
		"best_lap": best_lap,
		"all_lap_times": RaceManager.endless_all_lap_times.duplicate()
	})

# ============================================================================
# PUBLIC API
# ============================================================================

func end_session() -> void:
	"""Called when player wants to end their endless session (from pause menu)."""
	RaceManager.finish_endless()

# ============================================================================
# CLEANUP
# ============================================================================

func cleanup() -> void:
	# Disconnect signals
	if RaceManager.race_started.is_connected(_on_race_manager_started):
		RaceManager.race_started.disconnect(_on_race_manager_started)
	if RaceManager.countdown_tick.is_connected(_on_countdown_tick):
		RaceManager.countdown_tick.disconnect(_on_countdown_tick)
	if RaceManager.lap_completed.is_connected(_on_lap_completed):
		RaceManager.lap_completed.disconnect(_on_lap_completed)
	if RaceManager.endless_finished.is_connected(_on_endless_finished):
		RaceManager.endless_finished.disconnect(_on_endless_finished)
	
	# Call parent cleanup
	super.cleanup()
