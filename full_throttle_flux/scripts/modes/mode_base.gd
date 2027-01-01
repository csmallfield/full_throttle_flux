extends Node
class_name ModeBase

## Mode Base Class
## Abstract base for game modes. Handles loading track, spawning ship,
## setting up camera and HUD. Subclasses implement mode-specific logic.

# ============================================================================
# SIGNALS
# ============================================================================

signal mode_ready
signal race_started
signal race_finished(results: Dictionary)

# ============================================================================
# SCENE REFERENCES (set after assembly)
# ============================================================================

var track_instance: Node3D
var ship_instance: Node3D
var camera_instance: Node3D

## Debug watch mode: F9 to spectate AI ships through the chase camera.
## Set false for release builds.
@export var debug_spectator_enabled: bool = true
var hud: HUDRace
var director: CinematicDirector
## Files needed at the finish, loaded beforehand: reading them there is a dropped frame.
var _kept: Array[Resource] = []
## Flies the player's ship once they have finished.
var player_takeover_ai: AIShipController
var starting_grid: StartingGrid
var respawn_manager: TrackRespawnManager

# ============================================================================
# STATE
# ============================================================================

var is_race_active := false
var race_time := 0.0

# ============================================================================
# PACKED SCENES (assign in subclass or inspector)
# ============================================================================

@export var camera_scene: PackedScene

# ============================================================================
# VIRTUAL METHODS (override in subclasses)
# ============================================================================

## Return unique mode identifier
func get_mode_id() -> String:
	return "base"

## Called when race countdown finishes
func _on_race_start() -> void:
	pass

## Called every frame during active race
func _on_race_update(delta: float) -> void:
	pass

## Called when race ends
func _on_race_end() -> void:
	pass

# ============================================================================
# SETUP FLOW
# ============================================================================

func setup_race() -> void:
	"""Main setup entry point. Call after adding mode to scene tree."""
	print("ModeBase: Setting up race...")
	
	if not _validate_selections():
		push_error("ModeBase: Invalid selections, cannot setup race")
		return
	
	await _load_track()
	await _setup_respawn_manager()  # CHANGE: Add await
	await _spawn_ship()
	_setup_camera()
	_setup_hud()
	
	mode_ready.emit()
	print("ModeBase: Race setup complete")

func _validate_selections() -> bool:
	if not GameManager.has_valid_selection():
		push_error("ModeBase: GameManager missing selection")
		return false
	return true

# ============================================================================
# TRACK LOADING
# ============================================================================

func _load_track() -> void:
	var track_profile = GameManager.get_selected_track()
	
	# Check if track_scene is set in profile
	if track_profile.track_scene:
		track_instance = track_profile.track_scene.instantiate()
	else:
		# Fallback: try to load by convention
		var track_path = "res://scenes/tracks/%s.tscn" % track_profile.track_id
		if ResourceLoader.exists(track_path):
			var scene = load(track_path)
			track_instance = scene.instantiate()
		else:
			push_error("ModeBase: Could not find track scene for %s" % track_profile.track_id)
			return
	
	add_child(track_instance)

	# v37: shared shadow settings on the track's lights
	var gs := get_node_or_null("/root/GraphicsSettings")
	if gs:
		gs.apply_track(track_instance, track_profile.get("shadow_profile"))

	# v35: weather / surface state for the environment FX. Before the ships
	# spawn, so their ShipEnvProbes find it in _ready.
	EnvironmentState.install(self, track_instance, track_profile, true)

	# Find starting grid
	starting_grid = _find_starting_grid(track_instance)
	if not starting_grid:
		push_warning("ModeBase: No StartingGrid found in track")
	
	print("ModeBase: Loaded track - %s" % track_profile.display_name)

func _find_starting_grid(node: Node) -> StartingGrid:
	if node is StartingGrid:
		return node
	for child in node.get_children():
		var found = _find_starting_grid(child)
		if found:
			return found
	return null



# ============================================================================
# SHIP SPAWNING
# ============================================================================

func _setup_respawn_manager() -> void:
	"""Initialize the track respawn manager."""
	if not track_instance:
		return
	
	# Create respawn manager
	respawn_manager = TrackRespawnManager.new()
	respawn_manager.name = "RespawnManager"
	
	# Add as child of mode (will be cleaned up with mode)
	add_child(respawn_manager)
	
	# Initialize with track root (await because initialize is now async)
	if await respawn_manager.initialize(track_instance):
		print("ModeBase: Respawn manager initialized")
	else:
		push_warning("ModeBase: Failed to initialize respawn manager")


func _spawn_ship() -> void:
	var ship_profile = GameManager.get_selected_ship()
	
	# Load ship scene
	var ship_scene_path = "res://scenes/ships/%s.tscn" % ship_profile.ship_id
	if not ResourceLoader.exists(ship_scene_path):
		push_warning("ModeBase: Ship scene not found at %s, trying default" % ship_scene_path)
		ship_scene_path = "res://scenes/ships/default_racer.tscn"
	
	if not ResourceLoader.exists(ship_scene_path):
		push_error("ModeBase: Could not find any ship scene!")
		return
	
	var ship_scene = load(ship_scene_path)
	ship_instance = ship_scene.instantiate()
	
	# Ensure ship has the correct profile (override what's in scene)
	if ship_instance is ShipController:
		ship_instance.profile = ship_profile
		ship_instance.respawn_manager = respawn_manager  # ADD THIS LINE
	elif ship_instance.has_method("initialize_with_profile"):
		ship_instance.initialize_with_profile(ship_profile)
	
	# TEMPORARY: random model from the profile's visual pool (before add_child)
	_apply_visual_variant(ship_instance, ship_profile)
	
	add_child(ship_instance)
	
	# Position at starting grid
	if starting_grid:
		var start_transform = starting_grid.get_pole_position()
		ship_instance.global_transform = start_transform
		print("ModeBase: Ship placed at starting grid")
	else:
		push_warning("ModeBase: No starting grid, ship at default position")
	
	# Lock controls until race starts
	if ship_instance.has_method("lock_controls"):
		ship_instance.lock_controls()
	
	print("ModeBase: Spawned ship - %s" % ship_profile.display_name)

# ============================================================================
# CAMERA SETUP
# ============================================================================

func _setup_camera() -> void:
	if camera_scene:
		camera_instance = camera_scene.instantiate()
		add_child(camera_instance)
	else:
		# Load the AG camera script
		var cam_script = load("res://scripts/ag_camera_2097.gd")
		
		if cam_script:
			# Create camera and set script BEFORE adding to tree
			camera_instance = Camera3D.new()
			camera_instance.set_script(cam_script)
			add_child(camera_instance)
		else:
			# Fallback: create basic follow camera
			push_warning("ModeBase: AG camera script not found, using basic camera")
			camera_instance = Camera3D.new()
			add_child(camera_instance)
			camera_instance.global_position = Vector3(0, 10, 20)
	
	# Point camera at ship
	if ship_instance and camera_instance:
		if "ship" in camera_instance:
			camera_instance.ship = ship_instance
			print("ModeBase: Camera assigned to ship")
		else:
			push_warning("ModeBase: Camera has no 'ship' property")

		# v35: the chase camera leads its aim down the upcoming track
		if camera_instance.has_method("set_track") and track_instance:
			camera_instance.set_track(track_instance)

		# Give ship reference to camera for shake effects
		if ship_instance is ShipController:
			ship_instance.camera = camera_instance
	
	_setup_spectator()
	_setup_director()
	_setup_recorder()
	
	print("ModeBase: Camera setup complete")

## Records every player lap (LapRecorder). Inert unless the ship profile is
## marked recordable.
func _setup_recorder() -> void:
	if not (ship_instance is ShipController) or track_instance == null:
		return
	var recorder := LapRecorder.new()
	recorder.name = "LapRecorder"
	recorder.ship = ship_instance
	recorder.track_root = track_instance
	var script_path: String = get_script().resource_path if get_script() else ""
	recorder.mode_name = script_path.get_file().get_basename().trim_suffix("_mode")
	add_child(recorder)

## Debug watch mode. Dormant until F9, costs nothing until then, and finds
## ships by scanning the tree so no mode has to register anything with it.
func _setup_spectator() -> void:
	if not debug_spectator_enabled or camera_instance == null:
		return
	var script := load("res://scripts/debug/ai_spectator.gd")
	if script == null:
		return
	var spectator := Node.new()
	spectator.name = "AISpectator"
	spectator.set_script(script)
	add_child(spectator)
	spectator.camera = camera_instance

## Films the race after the finish.
func _setup_director() -> void:
	if not (ship_instance is ShipController) or track_instance == null:
		return
	director = CinematicDirector.new()
	director.name = "CinematicDirector"
	director.track = track_instance
	director.player = ship_instance
	director.spectator = get_node_or_null("AISpectator")
	add_child(director)
	var track_id := AILineTrainer.track_id_for(track_instance)
	_kept.append(AILineTrainer.load_trained_line(track_id, ship_instance.profile.ship_id if ship_instance.profile else ""))
	_kept.append(TrackCameras.load_for(track_id))

## The player has finished: an AI flies their ship on and the cameras take over.
func _finish_flying() -> void:
	_hand_player_to_ai()
	if player_takeover_ai and director:
		director.start()

## Attach an AI to the player's ship. `line` is only used without a trained one.
func _hand_player_to_ai(line: BakedRacingLine = null, avoidance := false) -> void:
	if player_takeover_ai != null or not (ship_instance is ShipController):
		return
	
	# Stop recording first: everything from here is the AI driving, and it
	# must never be filed as a player lap.
	var recorder := get_node_or_null("LapRecorder")
	if recorder and recorder.has_method("stop"):
		recorder.stop()
	
	player_takeover_ai = AIShipController.new()
	player_takeover_ai.name = "AIController_PlayerTakeover"
	player_takeover_ai.ship = ship_instance
	player_takeover_ai.skill_level = 1.0
	player_takeover_ai.debug_draw_enabled = false
	player_takeover_ai.avoidance_enabled = avoidance
	ship_instance.add_child(player_takeover_ai)
	player_takeover_ai.initialize(track_instance, line)
	
	if not player_takeover_ai.is_initialized:
		push_warning("%s: player takeover AI failed to initialize" % name)
		player_takeover_ai.queue_free()
		player_takeover_ai = null
		return
	
	# Only now stop reading the pad: _read_input() returns early on this.
	ship_instance.ai_controlled = true
	player_takeover_ai.ai_active = true
	print("%s: player ship handed over to AI" % name)

# ============================================================================
# HUD SETUP
# ============================================================================

## Everything on screen in a race, the same for every mode: HUD, debug readout,
## results, pause menu and the song display.
func _setup_hud() -> void:
	hud = HUDRace.new()
	hud.name = "HUD"
	hud.ship = ship_instance
	add_child(hud)
	var debug := DebugHUD.new()
	debug.name = "DebugHUD"
	debug.ship = ship_instance as ShipController
	add_child(debug)
	add_child(ResultsScreen.new())
	add_child(PauseMenu.new())
	add_child(preload("res://scenes/now_playing_display.tscn").instantiate())


# ============================================================================
# RACE FLOW
# ============================================================================

func start_countdown() -> void:
	"""Begin pre-race countdown."""
	print("ModeBase: Starting countdown...")
	# Subclass implements countdown logic
	await _do_countdown()
	_begin_race()

func _do_countdown() -> void:
	"""Override in subclass for countdown implementation."""
	# Default: 3 second countdown
	for i in range(3, 0, -1):
		print("ModeBase: %d..." % i)
		await get_tree().create_timer(1.0).timeout
	print("ModeBase: GO!")

func _begin_race() -> void:
	"""Called after countdown, starts the race."""
	is_race_active = true
	race_time = 0.0
	
	# Unlock ship controls
	if ship_instance and ship_instance.has_method("unlock_controls"):
		ship_instance.unlock_controls()
	
	race_started.emit()
	_on_race_start()
	print("ModeBase: Race started!")

func end_race(results: Dictionary = {}) -> void:
	"""End the race and show results."""
	is_race_active = false
	
	# Lock ship controls
	if ship_instance and ship_instance.has_method("lock_controls"):
		ship_instance.lock_controls()
	
	_on_race_end()
	race_finished.emit(results)
	print("ModeBase: Race finished!")

# ============================================================================
# PROCESS
# ============================================================================

func _process(delta: float) -> void:
	if is_race_active:
		race_time += delta
		_on_race_update(delta)

# ============================================================================
# CLEANUP
# ============================================================================

func cleanup() -> void:
	"""Clean up mode resources before switching."""
	# Release the takeover AI and give control back, in case the ship outlives
	# the mode (restart without respawning).
	if is_instance_valid(player_takeover_ai):
		player_takeover_ai.ai_active = false
		player_takeover_ai.queue_free()
	player_takeover_ai = null
	if is_instance_valid(ship_instance) and ship_instance is ShipController:
		ship_instance.ai_controlled = false
	if track_instance:
		track_instance.queue_free()
	if ship_instance:
		ship_instance.queue_free()
	if camera_instance:
		camera_instance.queue_free()
	
	track_instance = null
	ship_instance = null
	camera_instance = null
	starting_grid = null


# ============================================================================
# TEMPORARY: RANDOM VISUAL VARIANTS
# ============================================================================
# Every spawned ship (player and AI) draws a model from a shuffle bag built
# from the profile's ShipVisualPool, so a grid shows an even mix rather than
# whatever pure random happens to land on. A new mode is created per race,
# so each race starts with a fresh bag.
#
# No pool file, or pool disabled = no change in behaviour.
# Remove this section and the _apply_visual_variant() calls to retire it.

const VISUAL_POOL_PATH := "res://resources/ships/visual_pools/%s_visuals.tres"

var _visual_pool: ShipVisualPool
var _visual_pool_ship_id: String = ""
var _visual_bag: Array[int] = []
var _visual_last_index: int = -1
var _visual_rng := RandomNumberGenerator.new()

func _apply_visual_variant(ship: Node, ship_profile: ShipProfile) -> void:
	if ship == null or ship_profile == null:
		return
	if ship_profile.ship_id != _visual_pool_ship_id:
		_load_visual_pool(ship_profile.ship_id)
	if _visual_pool == null or not _visual_pool.is_usable():
		return
	
	if _visual_bag.is_empty():
		_refill_visual_bag()
	var index: int = _visual_bag.pop_back()
	_visual_last_index = index
	
	var variant: PackedScene = _visual_pool.variants[index]
	if ShipVisuals.swap_mesh(ship, variant):
		ship.set_meta("visual_variant", variant.resource_path)
		print("ModeBase: %s -> %s" % [ship.name, variant.resource_path.get_file()])

func _load_visual_pool(ship_id: String) -> void:
	_visual_pool_ship_id = ship_id
	_visual_pool = null
	_visual_bag.clear()
	_visual_last_index = -1
	
	var path := VISUAL_POOL_PATH % ship_id
	if not ResourceLoader.exists(path):
		return
	var res = load(path)
	if res is ShipVisualPool:
		_visual_pool = res
	else:
		push_warning("ModeBase: %s is not a ShipVisualPool" % path)
		return
	
	if _visual_pool.fixed_seed != 0:
		_visual_rng.seed = _visual_pool.fixed_seed
	else:
		_visual_rng.randomize()

func _refill_visual_bag() -> void:
	_visual_bag.clear()
	for i in _visual_pool.variants.size():
		if _visual_pool.variants[i] != null:
			_visual_bag.append(i)
	
	# Fisher-Yates on our own RNG so fixed_seed is actually reproducible
	for i in range(_visual_bag.size() - 1, 0, -1):
		var j := _visual_rng.randi_range(0, i)
		var tmp := _visual_bag[i]
		_visual_bag[i] = _visual_bag[j]
		_visual_bag[j] = tmp
	
	# Don't let a refill hand out the model that was just used (back of the
	# array is drawn first), which would put two identical ships in a row
	if _visual_bag.size() > 1 and _visual_bag.back() == _visual_last_index:
		var tmp := _visual_bag[0]
		_visual_bag[0] = _visual_bag[-1]
		_visual_bag[-1] = tmp
