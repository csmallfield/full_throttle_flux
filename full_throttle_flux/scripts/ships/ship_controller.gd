extends CharacterBody3D
class_name ShipController

## WipEout 2097 Style Anti-Gravity Ship Controller
## Based on BallisticNG "2159 Mode" physics specifications
## Refactored to use ShipProfile for data-driven configuration.
## v7: Ship-to-ship collisions via symmetric impulse exchange (momentum-
##     conserving), feedback driven by relative closing speed with cooldown
## v8: TIME NORMALISATION + HANDLING/AESTHETIC REWORK
##     - All decay rates are per-second; behaviour is now tick-rate independent
##     - _apply_grip() runs every frame, not only while steering
##     - grip rotates velocity (magnitude preserving); scrub is the speed cost
##     - max_speed is authoritative via a soft limiter; speed_ratio is 0..1
##     - visual roll is a spring driven by MEASURED yaw rate and slip angle

# ============================================================================
# SIGNALS
# ============================================================================

signal ship_respawned()
signal ship_collision(other_ship: ShipController, impact_speed: float)

## v35 (environment FX): first tick of a wall contact. `point` is the contact
## point, `normal` the wall normal (pointing back at the ship), `speed` the
## ship's speed at the hit and `closing_speed` how fast it was moving INTO the
## wall just before it (what a spark burst should scale with). Emitted after
## the wall response; no effect on handling.
signal wall_hit(point: Vector3, normal: Vector3, speed: float, closing_speed: float)
## v35: every following tick of the same contact (a scrape), same arguments.
signal wall_scrape(point: Vector3, normal: Vector3, speed: float, closing_speed: float)

# ============================================================================
# PROFILE
# ============================================================================

## Ship profile containing all gameplay attributes
@export var profile: ShipProfile

# ============================================================================
# EXTERNAL REFERENCES (set at runtime or via editor)
# ============================================================================

## Reference to the camera for shake effects
@export var camera: Node3D

## Reference to audio controller
@export var audio_controller: ShipAudioController

# ============================================================================
# RESPAWN SETTINGS
# ============================================================================

@export_group("Respawn")

## Y position below which the ship will respawn. v33: a backstop only; with a
## respawn manager (every mode, every track) a ship that leaves the track is
## caught much sooner by TrackRespawnManager.off_track_reason().
@export var respawn_y_threshold: float = -100.0

## How often to save safe position while grounded (seconds)
@export var safe_position_save_interval: float = 0.3

# ============================================================================
# NODE REFERENCES (found automatically)
# ============================================================================

var ship_mesh: Node3D
var hover_ray: RayCast3D

# ============================================================================
# STATE VARIABLES
# ============================================================================

# Physics state
var is_grounded := false
var time_since_grounded := 0.0
var current_track_normal := Vector3.UP
var smoothed_track_normal := Vector3.UP
var ground_distance := 0.0
var _bottomed_query: PhysicsRayQueryParameters3D
## Tow from the ship ahead, 0..1. Written by ShipSlipstream every tick.
var slipstream := 0.0

# Input state
var throttle_input := 0.0
var steer_input := 0.0
var pitch_input := 0.0
var airbrake_left := 0.0
var airbrake_right := 0.0

# Airbrake state
var current_grip: float
var is_airbraking := false

## Vertical velocity retained per second while airborne (was 0.995/frame)
const AIRBORNE_VERTICAL_RETAIN := 0.74
## How far above the origin _road_above_origin() looks; the hull's top is at 1.3.
const BOTTOMED_PROBE_HEIGHT := 1.2
## How fast the drawn hull takes up what the flying body lags behind the road's
## slope (1/s), and the most it takes up.
const ROAD_PITCH_RATE := 10.0
const ROAD_PITCH_MAX := deg_to_rad(12.0)

# Visual state (applied to mesh, not physics)
var visual_pitch := 0.0
var visual_roll := 0.0
var visual_roll_velocity := 0.0
var visual_yaw := 0.0
var visual_accel_pitch := 0.0
var visual_road_pitch := 0.0   ## levels the drawn hull with the road, see _update_visuals

# Measured motion state (drives the aesthetic rotations)
var measured_yaw_rate := 0.0   ## rad/s about the ship's own up axis, + = left
var slip_angle := 0.0          ## rad between velocity and facing, + = vel left
var longitudinal_accel := 0.0  ## u/s^2 along facing, for the camera FOV kick and accel pitch
var _road_up := Vector3.ZERO   ## the road's own normal this tick, zero in the air
var _prev_forward := Vector3.FORWARD
var _prev_forward_speed := 0.0

# Cornering scrub (lateral speed loss), mirrors current_grip
var current_scrub: float = 0.0

# Overspeed headroom granted by boost; decays back to zero
var _boost_overspeed := 0.0

# Hover animation state
var hover_time_accumulator := 0.0
var hover_yaw_accumulator := 0.0
var hover_roll_accumulator := 0.0
var rumble_time := 0.0

# Wall scraping state for audio
var _is_scraping_wall := false
var _scrape_timer := 0.0
## v35: seconds since the last wall contact; a gap shorter than
## WALL_CONTACT_GRACE still counts as the same contact (move_and_slide does not
## report a sliding contact on every tick).
var _wall_contact_age := INF
const WALL_CONTACT_GRACE := 0.1
const SCRAPE_TIMEOUT := 0.1

# Control lock state (for race end)
var controls_locked := false

# Respawn state
var last_safe_position := Vector3.ZERO
var last_safe_rotation := Basis.IDENTITY
var _safe_position_timer := 0.0
var _respawn_reason := ""  # v33: printed with the next respawn

# AI control state
var ai_controlled: bool = false

## Reference to track respawn manager (set by mode)
var respawn_manager: TrackRespawnManager = null

# ============================================================================
# MAGNETIC LOCK STATE (v30)
# ============================================================================
# Tracks with a MagneticTrack node can hold ships to the road through loops and
# barrel rolls. Everything below is inert (weight 0) on tracks without one, and
# every code path that consults it reduces to the pre-v30 maths at weight 0.

var _mag_track: MagneticTrack = null
var _mag: MagneticTrack.Tracker = null
var _mag_lookup_done := false
## 0 outside any zone, ramps to 1 inside. Read by the camera.
var magnet_weight := 0.0
## Effective magnet strength of the current zone (0 = momentum, 1 = magnetic).
var magnet_strength := 0.0
## True when the ground this tick came from the spline, not the hover ray.
var magnet_contact_recovered := false

# ============================================================================
# JUMP FLIGHT STATE (v31)
# ============================================================================
# Tracks with a TrackGraph can have designed jumps (TrackJump). A flight that
# takes off from one gets that jump's air drag and landing spring until the
# ship has settled after touchdown. Inert (jump == null) on tracks without
# jumps and for any takeoff that isn't from a jump.

var _graph: TrackGraph = null
var _graph_lookup_done := false
## The jump this ship is flying from (null = not on a designed jump).
var jump: TrackJump = null
## Seconds grounded since touchdown on the current jump.
var jump_landed_time := 0.0

# ============================================================================
# SHIP COLLISION STATE (v7 - Impulse Exchange)
# ============================================================================

# Pre-collision velocity (captured before move_and_slide modifies it)
var _pre_collision_velocity: Vector3 = Vector3.ZERO
var _pre_collision_speed: float = 0.0

# Cooldown so sustained pushing doesn't retrigger collision SFX every frame
var _ship_collision_feedback_cooldown: float = 0.0
const SHIP_COLLISION_FEEDBACK_INTERVAL := 0.25

# Debug collision system (set to true to see collision details)
var debug_collisions: bool = false

## v34: yaw rate (rad/s, + = left) induced by ship-to-ship hits. Set by
## ShipContactRules, integrated in _apply_contact_yaw(), decays per profile.
var contact_yaw_rate: float = 0.0

# ============================================================================
# CACHED PROFILE VALUES (for performance)
# ============================================================================

var max_speed: float:
	get:
		return _max_speed

var _max_speed: float
var _thrust_power: float
var _drag_coefficient: float
var _air_drag: float
var _overspeed_damping: float
var _steer_speed: float
var _grip: float
var _steer_curve_power: float
var _lateral_scrub: float
var _airbrake_turn_rate: float
var _airbrake_grip: float
var _airbrake_drag: float
var _airbrake_lateral_scrub: float
var _dual_airbrake_drag: float
var _airbrake_slip_falloff: float
var _hover_height: float
var _hover_stiffness: float
var _hover_damping: float
var _hover_force_max: float
var _track_align_speed: float
var _track_normal_smoothing: float
var _pitch_speed: float
var _pitch_return_speed: float
var _max_pitch_angle: float
var _roll_max_angle: float
var _roll_from_yaw_rate: float
var _roll_from_slip: float
var _roll_from_input: float
var _roll_frequency: float
var _roll_damping_ratio: float
var _visual_yaw_from_slip: float
var _visual_yaw_max: float
var _accel_pitch_max: float
var _accel_pitch_full_accel: float
var _wall_scrape_min_speed: float
var _wall_bounce_retain: float
var _wall_rotation_force: float
var _ship_collision_restitution: float
var _ship_collision_max_impulse: float
var _ship_collision_feedback_min_speed: float
var _contact_yaw_decay: float
var _gravity: float
var _slope_gravity_factor: float
var _collision_shake_enabled: bool
var _shake_intensity: float
var _shake_speed_threshold: float

# Hover animation cached values
var _hover_animation_enabled: bool
var _hover_pulse_amplitude: float
var _hover_pulse_speed: float
var _hover_pulse_min_intensity: float
var _hover_wobble_yaw: float
var _hover_wobble_roll: float
var _hover_wobble_speed_yaw: float
var _hover_wobble_speed_roll: float
var _rumble_speed_threshold: float
var _rumble_position_intensity: float
var _rumble_rotation_intensity: float
var _rumble_frequency: float

# ============================================================================
# INITIALIZATION
# ============================================================================

func _ready() -> void:
	# v37.1: the ship moves only on physics ticks, so it is drawn interpolated
	# between them (the rest of the scene opts out; see GraphicsSettings).
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON
	_find_child_nodes()
	_apply_profile()
	_setup_hover_ray()
	_setup_audio_controller()
	_setup_ship_collision_layer()
	add_to_group(ShipContactResolver.GROUP)
	ShipContactResolver.ensure(get_tree())
	ShipSlipstream.ensure(get_tree())
	# v35: environment FX probe (idle when there is no EnvironmentState, e.g.
	# in the AI trainer and the dev sims).
	ShipEnvProbe.attach(self)
	ShipFx.attach(self)   # v35: trails etc., idle without an EnvironmentState

	# Initialize safe position to starting position
	last_safe_position = global_position
	last_safe_rotation = global_transform.basis
	_prev_forward = -global_transform.basis.z
	# Deferred: the ship is usually positioned by the race mode AFTER _ready(),
	# so settling here directly would settle at the wrong place.
	call_deferred("settle_on_surface")

func _find_child_nodes() -> void:
	ship_mesh = get_node_or_null("ShipMesh")
	hover_ray = get_node_or_null("HoverRay") as RayCast3D
	
	if not ship_mesh:
		push_warning("ShipController: No ShipMesh child found - visuals will be limited")
	if not hover_ray:
		push_warning("ShipController: No HoverRay child found - creating one")
		hover_ray = RayCast3D.new()
		hover_ray.name = "HoverRay"
		add_child(hover_ray)

func _apply_profile() -> void:
	if not profile:
		push_error("ShipController: No profile assigned!")
		_set_default_values()
		return
	
	_max_speed = profile.max_speed
	_thrust_power = profile.thrust_power
	_drag_coefficient = _migrate_rate(profile.drag_coefficient, "drag_coefficient")
	_air_drag = _migrate_rate(profile.air_drag, "air_drag")
	_overspeed_damping = profile.overspeed_damping
	_steer_speed = profile.steer_speed
	_grip = profile.grip
	_steer_curve_power = profile.steer_curve_power
	_lateral_scrub = profile.lateral_scrub
	_airbrake_turn_rate = profile.airbrake_turn_rate
	_airbrake_grip = profile.airbrake_grip
	_airbrake_drag = _migrate_rate(profile.airbrake_drag, "airbrake_drag")
	_airbrake_lateral_scrub = profile.airbrake_lateral_scrub
	_dual_airbrake_drag = _migrate_rate(profile.dual_airbrake_drag, "dual_airbrake_drag")
	_airbrake_slip_falloff = profile.airbrake_slip_falloff
	_hover_height = profile.hover_height
	_hover_stiffness = profile.hover_stiffness
	_hover_damping = profile.hover_damping
	_hover_force_max = profile.hover_force_max
	_track_align_speed = profile.track_align_speed
	_track_normal_smoothing = profile.track_normal_smoothing
	_pitch_speed = profile.pitch_speed
	_pitch_return_speed = profile.pitch_return_speed
	_max_pitch_angle = profile.max_pitch_angle
	_roll_max_angle = profile.roll_max_angle
	_roll_from_yaw_rate = profile.roll_from_yaw_rate
	_roll_from_slip = profile.roll_from_slip
	_roll_from_input = profile.roll_from_input
	_roll_frequency = profile.roll_frequency
	_roll_damping_ratio = profile.roll_damping_ratio
	_visual_yaw_from_slip = profile.visual_yaw_from_slip
	_visual_yaw_max = profile.visual_yaw_max
	_accel_pitch_max = profile.accel_pitch_max
	_accel_pitch_full_accel = profile.accel_pitch_full_accel
	_wall_scrape_min_speed = profile.wall_scrape_min_speed
	_wall_bounce_retain = profile.wall_bounce_retain
	_wall_rotation_force = profile.wall_rotation_force
	_ship_collision_restitution = profile.ship_collision_restitution
	_ship_collision_max_impulse = profile.ship_collision_max_impulse
	_ship_collision_feedback_min_speed = profile.ship_collision_feedback_min_speed
	_contact_yaw_decay = profile.ship_collision_yaw_decay
	_gravity = profile.gravity
	_slope_gravity_factor = profile.slope_gravity_factor
	_collision_shake_enabled = profile.collision_shake_enabled
	_shake_intensity = profile.shake_intensity
	_shake_speed_threshold = profile.shake_speed_threshold
	
	# Hover animation parameters
	_hover_animation_enabled = profile.hover_animation_enabled
	_hover_pulse_amplitude = profile.hover_pulse_amplitude
	_hover_pulse_speed = profile.hover_pulse_speed
	_hover_pulse_min_intensity = profile.hover_pulse_min_intensity
	_hover_wobble_yaw = profile.hover_wobble_yaw
	_hover_wobble_roll = profile.hover_wobble_roll
	_hover_wobble_speed_yaw = profile.hover_wobble_speed_yaw
	_hover_wobble_speed_roll = profile.hover_wobble_speed_roll
	_rumble_speed_threshold = profile.rumble_speed_threshold
	_rumble_position_intensity = profile.rumble_position_intensity
	_rumble_rotation_intensity = profile.rumble_rotation_intensity
	_rumble_frequency = profile.rumble_frequency
	
	current_grip = _grip
	current_scrub = _lateral_scrub
	_warn_if_track_normal_smoothing_legacy(profile.track_normal_smoothing)

## v8: retention coefficients moved from per-frame to per-second. A legacy
## per-frame value (0.95-1.0) would mean almost no drag at all under the new
## interpretation, so convert it and say so rather than failing silently.
func _migrate_rate(value: float, field_name: String) -> float:
	if value > 0.95 and value < 1.0:
		var converted: float = pow(value, 60.0)
		push_warning("ShipProfile '%s': %s = %.4f looks like a legacy per-frame value; using %.4f per second. Update the .tres." % [
			profile.ship_id if profile else "?", field_name, value, converted])
		return converted
	return clampf(value, 0.0, 1.0)

func _warn_if_track_normal_smoothing_legacy(value: float) -> void:
	if value > 0.0 and value <= 1.0:
		push_warning("ShipProfile '%s': track_normal_smoothing = %.3f looks like a legacy per-frame weight. It is now a per-second rate (try 9.0)." % [
			profile.ship_id if profile else "?", value])

func _set_default_values() -> void:
	_max_speed = 120.0
	_thrust_power = 65.0
	_drag_coefficient = 0.617
	_air_drag = 0.161
	_overspeed_damping = 2.5
	_steer_speed = 1.345
	_grip = 4.0
	_steer_curve_power = 2.5
	_lateral_scrub = 0.8
	_airbrake_turn_rate = 1.0
	_airbrake_grip = 0.35
	_airbrake_drag = 0.90
	_airbrake_lateral_scrub = 1.8
	_dual_airbrake_drag = 0.30
	_airbrake_slip_falloff = 6.0
	_hover_height = 2.0
	_hover_stiffness = 65.0
	_hover_damping = 5.5
	_hover_force_max = 200.0
	_track_align_speed = 8.0
	_track_normal_smoothing = 9.0
	_pitch_speed = 1.0
	_pitch_return_speed = 2.0
	_max_pitch_angle = 10.0
	_roll_max_angle = 32.0
	_roll_from_yaw_rate = 16.0
	_roll_from_slip = 30.0
	_roll_from_input = 7.0
	_roll_frequency = 2.2
	_roll_damping_ratio = 0.62
	_visual_yaw_from_slip = 0.40
	_visual_yaw_max = 9.0
	_accel_pitch_max = 4.0
	_accel_pitch_full_accel = 60.0
	_wall_scrape_min_speed = 20.0
	_wall_bounce_retain = 0.9
	_wall_rotation_force = 1.5
	_ship_collision_restitution = 0.35
	_ship_collision_max_impulse = 40.0
	_ship_collision_feedback_min_speed = 5.0
	_contact_yaw_decay = 4.0
	_gravity = 25.0
	_slope_gravity_factor = 0.8
	_collision_shake_enabled = true
	_shake_intensity = 0.3
	_shake_speed_threshold = 20.0
	
	# Hover animation defaults
	_hover_animation_enabled = true
	_hover_pulse_amplitude = 0.15
	_hover_pulse_speed = 0.5
	_hover_pulse_min_intensity = 0.2
	_hover_wobble_yaw = 3.0
	_hover_wobble_roll = 2.0
	_hover_wobble_speed_yaw = 0.3
	_hover_wobble_speed_roll = 0.4
	_rumble_speed_threshold = 0.6
	_rumble_position_intensity = 0.03
	_rumble_rotation_intensity = 0.8
	_rumble_frequency = 20.0
	
	current_grip = _grip
	current_scrub = _lateral_scrub

## Place the ship at its hover equilibrium and kill vertical motion.
##
## v10: starting grid markers sit near the track surface, not at hover height.
## Measured on the grid: the ship spawned at a hover ray distance of 1.59
## against a hover_height of 2.0, the spring fired to +12.7 u/s of vertical
## velocity, and the ring took several seconds to damp -- which the chase
## camera faithfully reported as an 18-degree pitch nod at every race start.
## Snapping to equilibrium removes the impulse rather than hiding it.
func settle_on_surface() -> void:
	if not hover_ray:
		return
	hover_ray.force_raycast_update()
	if not hover_ray.is_colliding():
		return
	
	var surface: Vector3 = hover_ray.get_collision_point()
	var normal: Vector3 = hover_ray.get_collision_normal().normalized()
	if normal.length() < 0.5:
		normal = Vector3.UP
	
	global_position = surface + normal * _hover_height
	velocity.y = 0.0
	# v33: the hover spring reads ground_distance before the next ray update
	# when this runs mid-tick (a respawn from _check_respawn_needed()); a stale
	# airborne value there kicked the ship off its equilibrium.
	ground_distance = _hover_height
	
	current_track_normal = normal
	smoothed_track_normal = normal
	is_grounded = true
	time_since_grounded = 0.0

	hover_ray.force_raycast_update()
	# v37.1: this runs after every placement (grid, respawn, the trainer's
	# lap restart), so the interpolated ship starts here instead of gliding
	# over from wherever it was.
	reset_physics_interpolation()

func _setup_hover_ray() -> void:
	if hover_ray:
		hover_ray.target_position = Vector3.DOWN * (_hover_height * 3.0)
		# Detect both ground (Layer 1) and ships (Layer 2)
		# Prevents hovering on top of another ship
		hover_ray.collision_mask = 3  # 1 (ground) + 2 (ships)
		if not ShipContactResolver.legacy_mode():
			hover_ray.collision_mask = 1  # v34: ships never block the hover ray

func _setup_audio_controller() -> void:
	if not audio_controller:
		audio_controller = get_node_or_null("ShipAudioController")
	
	if audio_controller:
		audio_controller.ship = self

func _setup_ship_collision_layer() -> void:
	"""Enable ship-to-ship collisions via CharacterBody3D."""
	# Ships are on layer 2, walls on layer 4
	# Mask needs ground (1) + ships (2) + walls (4) = 7
	if ShipContactResolver.legacy_mode():
		if collision_mask & 2 == 0:
			collision_mask = collision_mask | 2
	else:
		# v34: ship-to-ship contact is resolved centrally by ShipContactResolver;
		# move_and_slide() must not see other ships at all.
		collision_mask = collision_mask & ~2

# ============================================================================
# MAIN PHYSICS LOOP
# ============================================================================

func _physics_process(delta: float) -> void:
	# Capture velocity before move_and_slide modifies it
	_pre_collision_velocity = velocity
	_pre_collision_speed = velocity.length()
	
	_read_input()
	_update_magnetic()
	var was_grounded := is_grounded
	_update_ground_detection()
	_update_jump(was_grounded, delta)
	_update_safe_position(delta)
	_check_respawn_needed()
	_apply_hover_force(delta)
	_apply_thrust(delta)
	_apply_steering(delta)
	_apply_contact_yaw(delta)
	_apply_airbrakes(delta)
	_apply_grip(delta)          # v8: every frame, not only while steering
	_apply_pitch(delta)
	_apply_drag(delta)
	_apply_speed_limit(delta)
	_align_to_track(delta)
	
	# v30: floor/wall/ceiling classification relative to the road, so the
	# track counts as floor on a loop wall or upside down.
	up_direction = current_track_normal.normalized() if magnet_weight > 0.0 else Vector3.UP
	
	move_and_slide()
	
	_ship_collision_feedback_cooldown = maxf(0.0, _ship_collision_feedback_cooldown - delta)
	_handle_collisions()
	_update_motion_state(delta)
	_update_visuals(delta)
	_update_scrape_audio(delta)

# ============================================================================
# TIME NORMALISATION HELPERS
# ============================================================================

## Frame-rate independent smoothing weight. Use in place of `rate * delta`
## as a lerp weight: lerpf(a, b, _smooth(rate, delta)).
static func _smooth(rate: float, delta: float) -> float:
	return 1.0 - exp(-maxf(rate, 0.0) * delta)

## Frame-rate independent retention. `retain_per_second` is the fraction of a
## quantity surviving one full second.
static func _decay(retain_per_second: float, delta: float) -> float:
	return pow(clampf(retain_per_second, 0.0, 1.0), delta)

## Split a vector into the component along `axis` and the component in the
## plane perpendicular to it. Returns [planar, along_axis_scalar].
static func _split_on_axis(v: Vector3, axis: Vector3) -> Array:
	var along: float = v.dot(axis)
	return [v - axis * along, along]

# ============================================================================
# INPUT HANDLING
# ============================================================================

## Autoload "Controls". Fetched by path: tools started with -s compile this
## script before autoloads have names.
@onready var _controls: Node = get_node(^"/root/Controls")

func _read_input() -> void:
	# AI sets inputs directly, skip reading from hardware
	if ai_controlled:
		return
	
	if controls_locked:
		throttle_input = 0.0
		steer_input = 0.0
		pitch_input = 0.0
		airbrake_left = 0.0
		airbrake_right = 0.0
		_controls.release_throttle()
		return
	
	throttle_input = _controls.throttle()
	steer_input = _controls.strength("steer_left") - _controls.strength("steer_right")
	pitch_input = _controls.strength("pitch_up") - _controls.strength("pitch_down")
	airbrake_left = _controls.strength("airbrake_left")
	airbrake_right = _controls.strength("airbrake_right")

# ============================================================================
# RESPAWN SYSTEM
# ============================================================================

func _update_safe_position(delta: float) -> void:
	"""Periodically save position while grounded for respawn."""
	if not is_grounded:
		return
	# v30: never remember a spot on a loop or roll (it may be upside down).
	if magnet_weight > 0.0:
		return
	# v31: nor on a jump's ramps.
	if jump:
		return
	
	_safe_position_timer += delta
	if _safe_position_timer >= safe_position_save_interval:
		_safe_position_timer = 0.0
		last_safe_position = global_position
		last_safe_rotation = global_transform.basis

func _check_respawn_needed() -> void:
	"""Check if ship has fallen below threshold and needs respawn."""
	if global_position.y < respawn_y_threshold:
		respawn()
		return
	# v33: off the track (fallen below the road it left, or airborne too long).
	if respawn_manager and respawn_manager.is_initialized:
		var why := respawn_manager.off_track_reason(self, get_physics_process_delta_time())
		if why != "":
			_respawn_reason = why
			respawn()

func respawn(custom_position: Vector3 = Vector3.ZERO, custom_rotation: Basis = Basis.IDENTITY) -> void:
	"""Respawn the ship at the last safe position or a custom location."""
	var target_position: Vector3
	var target_rotation: Basis
	
	if custom_position != Vector3.ZERO:
		target_position = custom_position
		target_rotation = custom_rotation if custom_rotation != Basis.IDENTITY else last_safe_rotation
	elif respawn_manager and respawn_manager.is_initialized:
		# v32: on tracks with jumps, look up the respawn point from where the
		# ship last had road under it, not from where it fell to: a ship
		# knocked off the side can drop nearer another route (measured: one
		# fell beside the branch's landing and came back on the main route,
		# ahead of where it left). v33: on every track; a ship that fell
		# hundreds of metres is nearest some unrelated part of the lap.
		var respawn_data := respawn_manager.get_nearest_respawn_point(last_safe_position, get_rid())
		if respawn_data.found:
			target_position = respawn_data.position
			target_rotation = respawn_data.rotation
		else:
			target_position = last_safe_position
			target_rotation = last_safe_rotation
	else:
		target_position = last_safe_position
		target_rotation = last_safe_rotation
	
	global_position = target_position
	global_transform.basis = target_rotation
	velocity = Vector3.ZERO
	
	# Reset visual states
	visual_pitch = 0.0
	visual_roll = 0.0
	visual_roll_velocity = 0.0
	visual_yaw = 0.0
	visual_accel_pitch = 0.0
	visual_road_pitch = 0.0
	_road_up = Vector3.ZERO
	measured_yaw_rate = 0.0
	slip_angle = 0.0
	longitudinal_accel = 0.0
	_prev_forward = -global_transform.basis.z
	_prev_forward_speed = 0.0
	_boost_overspeed = 0.0
	slipstream = 0.0
	contact_yaw_rate = 0.0
	hover_time_accumulator = 0.0
	hover_yaw_accumulator = 0.0
	hover_roll_accumulator = 0.0
	rumble_time = 0.0
	
	# Reset airbrake state
	current_grip = _grip
	current_scrub = _lateral_scrub
	is_airbraking = false
	
	# Reset track normal
	current_track_normal = Vector3.UP
	smoothed_track_normal = Vector3.UP
	
	# v30: re-acquire the spline position from scratch after a teleport.
	if _mag:
		_mag.reset()
	magnet_weight = 0.0
	magnet_contact_recovered = false
	jump = null
	jump_landed_time = 0.0
	
	# Stop any wall scraping audio
	if _is_scraping_wall:
		_is_scraping_wall = false
		if audio_controller:
			audio_controller.stop_wall_scrape()
	
	settle_on_surface()
	reset_physics_interpolation()   # v37.1: appear here, don't glide here

	# Re-snap the camera so it does not sweep across the level after a
	# respawn (v2 camera has no large world-space lag to absorb the jump).
	if camera and camera.has_method("reset_to_ship"):
		camera.reset_to_ship()
	
	ship_respawned.emit()
	
	var source := "last_safe"
	if custom_position != Vector3.ZERO:
		source = "custom"
	elif respawn_manager and respawn_manager.is_initialized:
		source = "respawn_manager"
	
	if _respawn_reason != "":
		source += ", " + _respawn_reason
		_respawn_reason = ""
	if ai_controlled:
		print("AI Ship respawned at: %s (source: %s)" % [target_position, source])
	else:
		print("Ship respawned at: %s (source: %s)" % [target_position, source])

func set_safe_position(position: Vector3, rotation: Basis) -> void:
	"""Manually set the safe respawn position."""
	last_safe_position = position
	last_safe_rotation = rotation

# ============================================================================
# MAGNETIC LOCK (v30)
# ============================================================================

func _update_magnetic() -> void:
	magnet_contact_recovered = false
	if not _mag_lookup_done:
		_mag_lookup_done = true
		if is_inside_tree():
			_mag_track = get_tree().get_first_node_in_group(MagneticTrack.GROUP) as MagneticTrack
			if _mag_track and _mag_track.is_valid():
				_mag = _mag_track.make_tracker()
	if _mag == null:
		magnet_weight = 0.0
		magnet_strength = 0.0
		return
	_mag.update(global_position)
	magnet_weight = _mag.weight
	magnet_strength = _mag.magnet if _mag.zone else 0.0

## Reference "up" for airborne maths: world UP outside zones, the road's up
## once a zone is at least half blended in.
func _air_up() -> Vector3:
	if magnet_weight >= 0.5:
		return _mag.surface_up
	return Vector3.UP

## Up axis that separates walls from road in collision handling.
func _wall_reference_up() -> Vector3:
	if magnet_weight > 0.0:
		return current_track_normal.normalized()
	return Vector3.UP

func _normal_smoothing_rate() -> float:
	if magnet_weight > 0.0 and _mag.zone:
		return lerpf(_track_normal_smoothing,
				maxf(_track_normal_smoothing, _mag.zone.normal_smoothing), magnet_weight)
	return _track_normal_smoothing

## Hover ray missed. Inside a zone with contact recovery, take the ground from
## the spline's surface frame instead. Returns true if it did.
func _try_magnetic_contact() -> bool:
	if magnet_weight <= 0.0 or _mag.zone == null or not _mag.zone.contact_recovery:
		return false
	var z: MagneticZone = _mag.zone
	if _mag.height < -1.0 or _mag.height > _hover_height * z.recovery_range:
		return false
	if absf(_mag.lateral) > z.recovery_half_width:
		return false
	is_grounded = true
	time_since_grounded = 0.0
	ground_distance = maxf(_mag.height, 0.0)
	magnet_contact_recovered = true
	_road_up = _mag.surface_up
	var dt: float = get_physics_process_delta_time()
	smoothed_track_normal = smoothed_track_normal.lerp(
			_mag.surface_up, _smooth(_normal_smoothing_rate(), dt)).normalized()
	current_track_normal = smoothed_track_normal
	return true

func get_magnet_weight() -> float:
	return magnet_weight

## v30: Vector3.slerp() normalises cross(a, b) to get its rotation axis. When
## a and b are parallel to float precision (a level ship on perfectly flat
## road) that axis comes out non-unit and Basis rejects it ("axis must be
## normalized", every frame on Loop Lab's grid). This detects exactly that
## case -- same float32 maths as the engine -- and lerps instead, which at
## those angles is slerp to float precision. Everywhere slerp works it IS
## slerp, so existing tracks stay bit-identical (verified on circuit 7).
static func slerp_safe(a: Vector3, b: Vector3, weight: float) -> Vector3:
	var axis := a.cross(b)
	if axis.length_squared() != 0.0 and not axis.normalized().is_normalized():
		return a.lerp(b, weight)
	return a.slerp(b, weight)

# ============================================================================
# JUMP FLIGHT (v31)
# ============================================================================

func _update_jump(was_grounded: bool, delta: float) -> void:
	if not _graph_lookup_done:
		_graph_lookup_done = true
		if is_inside_tree():
			_graph = get_tree().get_first_node_in_group(TrackGraph.GROUP) as TrackGraph
			if _graph and (_graph.jumps.is_empty() or not _graph.is_valid()):
				_graph = null
	if jump:
		# Landed = grounded at (about) hover height for landing_settle_time.
		if is_grounded and ground_distance <= _hover_height + 0.5:
			jump_landed_time += delta
			if jump_landed_time >= jump.landing_settle_time:
				jump = null
		return
	if _graph and was_grounded and not is_grounded:
		begin_jump_flight(_graph.jump_at(global_position))

## Starts jump-flight physics for `j` (null clears it). Called on takeoff; the
## jump simulator also calls it directly.
func begin_jump_flight(j: TrackJump) -> void:
	jump = j
	jump_landed_time = 0.0

## Air drag for this flight: the profile's, unless flying from a jump.
func _flight_air_drag() -> float:
	if jump == null:
		return _air_drag
	return _drag_coefficient if jump.air_drag < 0.0 else jump.air_drag

# ============================================================================
# GROUND DETECTION & HOVER
# ============================================================================

func _update_ground_detection() -> void:
	_road_up = Vector3.ZERO
	if not hover_ray:
		is_grounded = false
		return
	
	hover_ray.force_raycast_update()
	
	var sunk := _road_above_origin()
	if not sunk.is_empty():
		is_grounded = true
		time_since_grounded = 0.0
		ground_distance = -global_position.distance_to(sunk.position)
		_road_up = sunk.normal
		smoothed_track_normal = smoothed_track_normal.lerp(sunk.normal,
				_smooth(_normal_smoothing_rate(), get_physics_process_delta_time())).normalized()
		current_track_normal = smoothed_track_normal
	elif hover_ray.is_colliding():
		# --- v7 fix: another ship's hull is NOT track surface ---
		# Previously, riding over another ship fed its hull normal into
		# smoothed_track_normal, so the hover spring (+ _align_to_track)
		# fired along the other ship's hull and launched/spun both craft.
		# Instead: treat as airborne and gently drift off sideways.
		var ray_collider := hover_ray.get_collider()
		if ray_collider is ShipController:
			is_grounded = false
			time_since_grounded += get_physics_process_delta_time()
			var away: Vector3 = global_position - (ray_collider as Node3D).global_position
			away = away.slide(_air_up())
			if away.length() > 0.01:
				velocity += away.normalized() * 15.0 * get_physics_process_delta_time()
			return
		
		is_grounded = true
		time_since_grounded = 0.0
		ground_distance = global_position.distance_to(hover_ray.get_collision_point())
		
		var new_normal = hover_ray.get_collision_normal()
		_road_up = new_normal
		var dt: float = get_physics_process_delta_time()
		smoothed_track_normal = smoothed_track_normal.lerp(
				new_normal, _smooth(_normal_smoothing_rate(), dt)).normalized()
		current_track_normal = smoothed_track_normal
	elif _try_magnetic_contact():
		pass
	else:
		is_grounded = false
		var dt_air: float = get_physics_process_delta_time()
		time_since_grounded += dt_air
		current_track_normal = current_track_normal.lerp(_air_up(), _smooth(2.0, dt_air))

## The hull's underside is about 0.1 m above the ship's origin, so when it
## bottoms out on the road the hover ray starts below the surface and misses.
## The ship then counted as airborne and gravity held it there. This looks for
## road between the origin and BOTTOMED_PROBE_HEIGHT above it, inside the hull;
## it finds nothing unless the ship has bottomed out. Returns the hit or {}.
func _road_above_origin() -> Dictionary:
	if _bottomed_query == null:
		_bottomed_query = PhysicsRayQueryParameters3D.new()
		_bottomed_query.collision_mask = 1  # ground
		_bottomed_query.exclude = [get_rid()]
	var up := global_basis.y.normalized()
	_bottomed_query.from = global_position + up * BOTTOMED_PROBE_HEIGHT
	_bottomed_query.to = global_position
	var hit := get_world_3d().direct_space_state.intersect_ray(_bottomed_query)
	if hit.is_empty() or (hit.normal as Vector3).dot(up) < 0.5:
		return {}
	return hit

func _apply_hover_force(delta: float) -> void:
	if not is_grounded:
		var gravity_multiplier = 1.0 + clampf(time_since_grounded * 2.0, 0.0, 1.0)
		if magnet_weight > 0.0:
			_apply_magnetic_air_gravity(gravity_multiplier, delta)
			return
		velocity.y -= _gravity * gravity_multiplier * delta
		velocity.y *= _decay(AIRBORNE_VERTICAL_RETAIN, delta)
		return
	
	var w := magnet_weight
	var force_max: float = _hover_force_max
	if w > 0.0 and _mag.zone:
		force_max *= lerpf(1.0, _mag.zone.hover_force_scale, w)
	var damping: float = _hover_damping
	if jump:
		# v31: landing from a jump (see TrackJump).
		force_max *= jump.landing_force_scale
		damping *= jump.landing_damping_scale
	
	var height_error = _hover_height - ground_distance
	var vertical_velocity = velocity.dot(current_track_normal)
	var spring_force = height_error * _hover_stiffness
	var damping_force = -vertical_velocity * damping
	var total_force = clampf(spring_force + damping_force, -force_max, force_max)
	
	# v30: anti-grav hover is repulsive. Outside zones the spring has always
	# been allowed to pull the ship back down too (it's what keeps ships glued
	# over crests), so keep that; inside a zone the pull fades with the magnet,
	# so at magnet 0 a ship that's too slow at the top of a loop can drop off.
	if w > 0.0 and total_force < 0.0:
		total_force *= lerpf(1.0, magnet_strength, w)
	# v31: landing from a jump, the pull is capped at gravity (see TrackJump).
	if jump and total_force < 0.0 and jump.landing_pull_limit_g >= 0.0:
		total_force = maxf(total_force, -_gravity * jump.landing_pull_limit_g)
	
	velocity += current_track_normal * total_force * delta
	
	# Slope gravity
	var slope_accel := Vector3.ZERO
	var slope_dot = current_track_normal.dot(Vector3.UP)
	if slope_dot < 0.99:
		var slope_dir = Vector3.DOWN.slide(current_track_normal.normalized()).normalized()
		var slope_strength = (1.0 - slope_dot) * _gravity * _slope_gravity_factor
		slope_accel = slope_dir * slope_strength
	
	if w > 0.0:
		slope_accel = slope_accel.lerp(_magnetic_surface_gravity(), w)
	
	velocity += slope_accel * delta

## v30: gravity on a grounded ship inside a magnetic zone.
## Along the road: real gravity, scaled by the profile's slope factor and the
## zone's slope_gravity_scale (so climbing a loop costs speed).
## Into/out of the road: blends from real gravity (magnet 0; pulls the ship off
## a ceiling) to a fixed pull into the road (magnet 1).
func _magnetic_surface_gravity() -> Vector3:
	var n: Vector3 = current_track_normal.normalized()
	var g_world: Vector3 = Vector3.DOWN * _gravity
	var slope_scale: float = _mag.zone.slope_gravity_scale if _mag.zone else 1.0
	var along: Vector3 = g_world.slide(n) * _slope_gravity_factor * slope_scale
	var into: float = lerpf(g_world.dot(n), -_gravity, magnet_strength)
	return along + n * into

## v30: gravity on an airborne ship inside a magnetic zone. Points between world
## down (magnet 0) and into the road (magnet 1), so a magnetic zone pulls a
## ship that has come loose back onto the track instead of letting it fall.
func _apply_magnetic_air_gravity(multiplier: float, delta: float) -> void:
	var into_road: Vector3 = -_mag.surface_up
	var g_dir: Vector3 = Vector3.DOWN.lerp(into_road, magnet_strength * magnet_weight)
	if g_dir.length() < 0.01:
		g_dir = into_road
	g_dir = g_dir.normalized()
	velocity += g_dir * _gravity * multiplier * delta
	var split: Array = _split_on_axis(velocity, g_dir)
	velocity = (split[0] as Vector3) + g_dir * ((split[1] as float) * _decay(AIRBORNE_VERTICAL_RETAIN, delta))

# ============================================================================
# THRUST SYSTEM
# ============================================================================

func _apply_thrust(delta: float) -> void:
	if throttle_input <= 0:
		return
	
	var thrust_force = _thrust_power * throttle_input
	var pitch_efficiency = _calculate_pitch_efficiency()
	thrust_force *= pitch_efficiency
	thrust_force *= 1.0 + slipstream * ShipSlipstream.THRUST_GAIN * ShipSlipstream.strength_scale()
	
	var forward_dir = -global_transform.basis.z
	
	if is_grounded:
		forward_dir = forward_dir.slide(current_track_normal.normalized()).normalized()
	else:
		# v30: flatten against _air_up() (world UP outside magnetic zones,
		# identical to the old `forward_dir.y = 0`).
		forward_dir = forward_dir.slide(_air_up())
		if forward_dir.length() > 0.01:
			forward_dir = forward_dir.normalized()
		else:
			forward_dir = (-global_transform.basis.z).slide(_air_up()).normalized()
	
	velocity += forward_dir * thrust_force * delta

func _calculate_pitch_efficiency() -> float:
	var pitch_factor = absf(visual_pitch) / deg_to_rad(_max_pitch_angle)
	var efficiency = 1.0 - (pitch_factor * 0.3)
	return clampf(efficiency, 0.7, 1.0)

# ============================================================================
# STEERING SYSTEM
# ============================================================================

func _apply_steering(delta: float) -> void:
	if absf(steer_input) < 0.01:
		return
	
	var curved_input = signf(steer_input) * pow(absf(steer_input), _steer_curve_power)
	var speed_ratio = velocity.length() / _max_speed
	var steer_reduction = lerpf(1.0, 0.7, speed_ratio)
	var steer_torque = curved_input * _steer_speed * steer_reduction * delta
	
	rotate_object_local(Vector3.UP, steer_torque)

## v34: integrate and decay the yaw induced by ship-to-ship hits.
func _apply_contact_yaw(delta: float) -> void:
	if absf(contact_yaw_rate) < 0.001:
		contact_yaw_rate = 0.0
		return
	rotate_object_local(Vector3.UP, contact_yaw_rate * delta)
	contact_yaw_rate *= _decay(exp(-_contact_yaw_decay), delta)

## v8 rewrite. Two separate jobs that v1 conflated into one lerp:
##   grip  -- ROTATES the velocity toward the ship's facing, magnitude
##            preserving. This is the ship "biting".
##   scrub -- DESTROYS lateral velocity outright. This is the speed cost of
##            sliding, and it is what makes a corner feel like it costs
##            something. v1 had no such cost: the lerp preserved magnitude,
##            so cornering was free and all the speed loss came from the
##            airbrake's blunt isotropic drag instead.
## Called every physics frame. v1 only called it from _apply_steering(), which
## early-returned on zero stick, so an airbrake-only turn never redirected
## velocity at all (measured: 7.3 deg of slip still present 1.3s after
## release, i.e. the ship entered the next corner still crabbing).
func _apply_grip(delta: float) -> void:
	if not is_grounded:
		return
	
	var axis: Vector3 = current_track_normal.normalized()
	var split: Array = _split_on_axis(velocity, axis)
	var planar: Vector3 = split[0]
	var vertical: float = split[1]
	
	var planar_speed: float = planar.length()
	if planar_speed < 1.0:
		return
	
	var forward: Vector3 = -global_transform.basis.z
	forward = forward - axis * forward.dot(axis)
	if forward.length() < 0.01:
		return
	forward = forward.normalized()
	
	# --- grip: rotate velocity toward facing, preserving planar speed ---
	var dir: Vector3 = planar / planar_speed
	var misalignment: float = acos(clampf(dir.dot(forward), -1.0, 1.0))
	if misalignment > 0.0001:
		var max_rotation: float = current_grip * delta
		var t: float = clampf(max_rotation / misalignment, 0.0, 1.0)
		dir = dir.slerp(forward, t).normalized()
	planar = dir * planar_speed
	
	# --- scrub: destroy what lateral velocity remains ---
	var lateral_axis: Vector3 = axis.cross(forward).normalized()
	var lateral: float = planar.dot(lateral_axis)
	planar -= lateral_axis * (lateral * _smooth(current_scrub, delta))
	
	velocity = planar + axis * vertical

# ============================================================================
# AIRBRAKE SYSTEM
# ============================================================================

func _apply_airbrakes(delta: float) -> void:
	var brake_amount = maxf(airbrake_left, airbrake_right)
	is_airbraking = brake_amount > 0.1
	
	if not is_airbraking:
		var recover: float = _smooth(_airbrake_slip_falloff, delta)
		current_grip = lerpf(current_grip, _grip, recover)
		current_scrub = lerpf(current_scrub, _lateral_scrub, recover)
		return
	
	var rotation_effectiveness = 1.0 if is_grounded else 0.3
	
	# v8: airbrake yaw authority now RISES with speed. v1 held it flat at
	# 0.5 rad/s while steering was cut to 0.7x at speed, so the airbrake was
	# weakest exactly where it is supposed to be the primary cornering tool.
	var authority: float = lerpf(0.55, 1.0, get_speed_ratio())
	var brake_rotation = (airbrake_left - airbrake_right) * _airbrake_turn_rate \
			* rotation_effectiveness * authority * delta
	rotate_object_local(Vector3.UP, brake_rotation)
	
	if is_grounded:
		current_grip = lerpf(_grip, _airbrake_grip, brake_amount)
		current_scrub = lerpf(_lateral_scrub, _airbrake_lateral_scrub, brake_amount)
		
		var is_opposite = (airbrake_left > 0.5 and steer_input < -0.3) or \
						  (airbrake_right > 0.5 and steer_input > 0.3)
		if is_opposite:
			current_grip *= 0.5
			current_scrub *= 1.4
	
	# Longitudinal braking only; lateral loss is handled by scrub in
	# _apply_grip(). Applied in the track plane so it never fights the hover.
	var axis: Vector3 = current_track_normal.normalized() if is_grounded else _air_up()
	var retain: float = _decay(lerpf(1.0, _airbrake_drag, brake_amount), delta)
	
	if is_grounded:
		if airbrake_left > 0.25 and airbrake_right > 0.25:
			var full_brake = minf(airbrake_left, airbrake_right)
			retain *= _decay(lerpf(1.0, _dual_airbrake_drag, full_brake), delta)
	else:
		retain = _decay(lerpf(1.0, _airbrake_drag, brake_amount * 0.3), delta)
	
	var split: Array = _split_on_axis(velocity, axis)
	velocity = (split[0] as Vector3) * retain + axis * (split[1] as float)

# ============================================================================
# PITCH SYSTEM (Visual Only)
# ============================================================================

func _apply_pitch(delta: float) -> void:
	var can_pitch = is_grounded or time_since_grounded < 0.3
	
	if can_pitch and absf(pitch_input) > 0.1:
		visual_pitch += pitch_input * _pitch_speed * delta
	else:
		var return_speed = _pitch_return_speed
		if not is_grounded:
			return_speed *= 2.0
		visual_pitch = lerpf(visual_pitch, 0.0, return_speed * delta)
	
	var max_pitch_rad = deg_to_rad(_max_pitch_angle)
	visual_pitch = clampf(visual_pitch, -max_pitch_rad, max_pitch_rad)

# ============================================================================
# DRAG SYSTEM
# ============================================================================

func _apply_drag(delta: float) -> void:
	var retain: float = _decay(_drag_coefficient if is_grounded else _flight_air_drag(), delta)
	var axis: Vector3 = current_track_normal.normalized() if is_grounded else _air_up()
	var split: Array = _split_on_axis(velocity, axis)
	velocity = (split[0] as Vector3) * retain + axis * (split[1] as float)

# ============================================================================
# SPEED LIMIT
# ============================================================================

## v8: makes profile.max_speed authoritative.
## v1 had no clamp, so the real top speed was the thrust/drag fixed point.
## Measured on default_racer: 134.2 against a declared max_speed of 120, i.e.
## speed_ratio peaked at 1.119. Everything keyed to speed_ratio (camera
## distance, FOV, roll scaling, rumble threshold, HUD, AI planning) was
## therefore mis-scaled, and Godot's lerp() does not clamp, so the camera ran
## at 116 degrees FOV against a declared max_fov of 110.
## Boost is still allowed to exceed the cap; the headroom decays back to zero.
func _apply_speed_limit(delta: float) -> void:
	if _overspeed_damping > 0.0:
		_boost_overspeed *= _decay(exp(-_overspeed_damping), delta)
		if _boost_overspeed < 0.01:
			_boost_overspeed = 0.0
	
	var limit: float = _max_speed + _boost_overspeed + get_slipstream_speed()
	var speed: float = velocity.length()
	if speed > limit and speed > 0.001:
		velocity *= limit / speed

# ============================================================================
# TRACK ALIGNMENT
# ============================================================================

## In a banked turn the road's normal swings round with the ship. The two
## smoothings after it ran 0.2 s late, and late in a banked turn is always nose
## down. Turning the smoothed normal and the ship's own up with its heading
## leaves only the changes of the bank itself to be smoothed.
func _turn_with_road() -> void:
	if magnet_weight > 0.0:
		return
	var was := _prev_forward.slide(Vector3.UP)
	var is_now := (-global_transform.basis.z).slide(Vector3.UP)
	if was.length_squared() < 0.01 or is_now.length_squared() < 0.01:
		return
	var turned := was.signed_angle_to(is_now, Vector3.UP)
	if absf(turned) < 0.00001 or absf(turned) > 0.2:
		return
	smoothed_track_normal = smoothed_track_normal.rotated(Vector3.UP, turned)
	current_track_normal = smoothed_track_normal
	var up := global_transform.basis.y.rotated(Vector3.UP, turned)
	var right := (-global_transform.basis.z).cross(up).normalized()
	global_transform.basis = Basis(right, up, -up.cross(right)).orthonormalized()

func _align_to_track(delta: float) -> void:
	if not is_grounded:
		return
	
	_turn_with_road()
	var current_up = global_transform.basis.y
	var target_up = current_track_normal
	var align_rate: float = _track_align_speed
	if magnet_weight > 0.0 and _mag.zone:
		align_rate = lerpf(_track_align_speed, maxf(_track_align_speed, _mag.zone.normal_smoothing), magnet_weight)
	# v30: see slerp_safe().
	var new_up = ShipController.slerp_safe(current_up, target_up, _smooth(align_rate, delta))
	
	var forward = -global_transform.basis.z
	var right = forward.cross(new_up).normalized()
	forward = new_up.cross(right).normalized()
	
	global_transform.basis = Basis(right, new_up, -forward).orthonormalized()

# ============================================================================
# COLLISION HANDLING
# ============================================================================

func _handle_collisions() -> void:
	var had_wall_collision := false
	var current_speed = velocity.length()
	
	# --- Pass 1: ship-to-ship contacts (impulse exchange) ---
	# move_and_slide() gives us correct positional separation but mangles our
	# velocity on ship contact (slides it along the other hull). We keep the
	# separation, discard the mangled velocity, and rebuild it ourselves:
	# start from the pre-contact velocity, then apply proper contact impulses.
	var ship_contacts: Array[KinematicCollision3D] = []
	for i in get_slide_collision_count():
		var collision = get_slide_collision(i)
		if collision.get_collider() is ShipController:
			ship_contacts.append(collision)
	
	if not ship_contacts.is_empty():
		velocity = _pre_collision_velocity
		var resolved_pairs: Dictionary = {}
		for collision in ship_contacts:
			var other := collision.get_collider() as ShipController
			var other_id := other.get_instance_id()
			if resolved_pairs.has(other_id):
				continue  # multiple contact points vs same ship = one impulse
			resolved_pairs[other_id] = true
			_resolve_ship_contact(other, collision.get_normal())
	
	# --- Pass 2: walls ---
	var fx_point := Vector3.ZERO     # v35: strongest wall contact, for the FX signals
	var fx_normal := Vector3.ZERO
	var fx_closing := -1.0
	for i in get_slide_collision_count():
		var collision = get_slide_collision(i)
		var collider = collision.get_collider()
		var normal = collision.get_normal()

		if collider is ShipController:
			continue  # handled in pass 1
		elif absf(normal.dot(_wall_reference_up())) < 0.5:
			var closing: float = maxf(0.0, -_pre_collision_velocity.dot(normal))
			if closing > fx_closing:
				fx_closing = closing
				fx_point = collision.get_position()
				fx_normal = normal
			_handle_wall_collision(normal)
			had_wall_collision = true

	_emit_wall_fx(had_wall_collision, fx_point, fx_normal, current_speed, fx_closing)

	if had_wall_collision and current_speed >= _wall_scrape_min_speed:
		_is_scraping_wall = true
		_scrape_timer = SCRAPE_TIMEOUT
		if audio_controller:
			audio_controller.start_wall_scrape()
			audio_controller.update_wall_scrape_intensity(current_speed)
	elif had_wall_collision and current_speed < _wall_scrape_min_speed:
		if _is_scraping_wall:
			_is_scraping_wall = false
			if audio_controller:
				audio_controller.stop_wall_scrape()

func _update_scrape_audio(delta: float) -> void:
	if _is_scraping_wall:
		_scrape_timer -= delta
		if _scrape_timer <= 0:
			_is_scraping_wall = false
			if audio_controller:
				audio_controller.stop_wall_scrape()

## v35: wall_hit on the first tick of a contact, wall_scrape on the ticks after.
func _emit_wall_fx(contact: bool, point: Vector3, normal: Vector3, speed: float, closing: float) -> void:
	if not contact:
		_wall_contact_age += get_physics_process_delta_time()
		return
	if _wall_contact_age > WALL_CONTACT_GRACE:
		wall_hit.emit(point, normal, speed, closing)
	else:
		wall_scrape.emit(point, normal, speed, closing)
	_wall_contact_age = 0.0

func _handle_wall_collision(wall_normal: Vector3) -> void:
	var impact_speed = velocity.length()
	
	var reflected = velocity.bounce(wall_normal)
	velocity = reflected * _wall_bounce_retain
	
	if magnet_weight > 0.0:
		# v30: turn away from the wall about the ship's own up axis; world Y
		# is meaningless on a loop or mid-roll.
		var up: Vector3 = global_transform.basis.y.normalized()
		var turn: float = wall_normal.cross(up).dot(-global_transform.basis.z)
		rotate(up, turn * _wall_rotation_force * get_physics_process_delta_time())
	else:
		var rotate_away = wall_normal.cross(Vector3.UP).dot(-global_transform.basis.z)
		rotate_y(rotate_away * _wall_rotation_force * get_physics_process_delta_time())
	
	if _collision_shake_enabled and camera and impact_speed > _shake_speed_threshold:
		var speed_ratio = (impact_speed - _shake_speed_threshold) / (_max_speed - _shake_speed_threshold)
		speed_ratio = clampf(speed_ratio, 0.0, 1.0)
		var final_intensity = _shake_intensity * speed_ratio * 2.0
		if camera.has_method("apply_shake"):
			camera.apply_shake(final_intensity)
	
	if audio_controller and impact_speed > _shake_speed_threshold:
		audio_controller.play_wall_hit(impact_speed)

# ============================================================================
# SHIP-TO-SHIP COLLISION HANDLING (v7 - Impulse Exchange)
# ============================================================================
#
# Philosophy: momentum must be conserved. We control velocity on BOTH ships
# (they're CharacterBody3D), so we resolve contact ourselves with a symmetric
# equal-mass collision impulse along the contact normal:
#
#   - Positional separation: still handled by move_and_slide() (it's good at it)
#   - Velocity: rebuilt from _pre_collision_velocity + contact impulse
#
# Why this fixes the v6 "explosive rear-end shunt":
#   v6 restored the rear ship's full forward speed every frame, so it re-
#   penetrated the leader every frame forever; the leader was never given any
#   velocity, so Godot's depenetration recovery shoved it positionally each
#   frame in whatever direction the overlapping hulls happened to resolve.
#   With a real impulse, the rear ship *loses* its closing speed and the
#   leader *gains* it — one clean exchange, then they're separating and
#   subsequent frames are no-ops.
#
# Why no instance-id "primary" gate anymore:
#   In a rear-end, usually only the rear ship reports a slide collision. The
#   old gate dropped the event entirely whenever that ship had the higher id.
#   The impulse is self-deduplicating instead: after resolution the pair is
#   separating along the normal, so if the other ship detects the same contact
#   later this frame, relative velocity along its normal is >= 0 and it no-ops.

func _resolve_ship_contact(other_ship: ShipController, normal: Vector3) -> void:
	"""Resolve one ship-to-ship contact with a symmetric collision impulse.
	
	normal points from the other ship's surface toward us (KinematicCollision3D
	convention), so a negative relative velocity along it means we're closing.
	"""
	var rel_vel: Vector3 = velocity - other_ship.velocity
	var closing_speed: float = rel_vel.dot(normal)
	
	if closing_speed >= -0.01:
		return  # already separating or resting contact — nothing to resolve
	
	# Equal-mass impulse split between both ships, capped to avoid spikes
	var impulse_mag: float = -(1.0 + _ship_collision_restitution) * closing_speed * 0.5
	impulse_mag = minf(impulse_mag, _ship_collision_max_impulse)
	
	velocity += normal * impulse_mag
	other_ship.velocity -= normal * impulse_mag
	
	# --- Feedback: driven by relative closing speed (the physically ---
	# --- meaningful impact measure), not own-speed delta ---
	var impact_speed := absf(closing_speed)
	if impact_speed >= _ship_collision_feedback_min_speed:
		_play_ship_collision_feedback(impact_speed)
		other_ship._play_ship_collision_feedback(impact_speed)
		ship_collision.emit(other_ship, impact_speed)
		other_ship.ship_collision.emit(self, impact_speed)
	
	if debug_collisions and not ai_controlled:
		print("Ship contact: closing=%.1f impulse=%.1f normal=%s" % [
			closing_speed, impulse_mag, normal
		])

## v34: called by ShipContactResolver once per contact episode on a hit.
func notify_ship_contact(other_ship: ShipController, impact_speed: float) -> void:
	_play_ship_collision_feedback(impact_speed)
	ship_collision.emit(other_ship, impact_speed)

func _play_ship_collision_feedback(impact_speed: float) -> void:
	"""Play audio and camera shake for ship collision (rate-limited)."""
	if _ship_collision_feedback_cooldown > 0.0:
		return
	_ship_collision_feedback_cooldown = SHIP_COLLISION_FEEDBACK_INTERVAL
	
	# Camera shake
	if _collision_shake_enabled and camera and impact_speed > _shake_speed_threshold:
		var intensity_ratio := clampf((impact_speed - _shake_speed_threshold) / 50.0, 0.0, 1.0)
		var final_intensity := _shake_intensity * intensity_ratio
		if camera.has_method("apply_shake"):
			camera.apply_shake(final_intensity)
	
	# Audio
	if audio_controller:
		audio_controller.play_ship_collision(impact_speed)

# ============================================================================
# VISUAL FEEDBACK
# ============================================================================

## Measures what the ship is actually doing, so the aesthetic rotations can be
## driven by physical state instead of by button state.
func _update_motion_state(delta: float) -> void:
	if delta <= 0.0:
		return
	
	var up: Vector3 = global_transform.basis.y
	var forward: Vector3 = -global_transform.basis.z
	
	var flat_now: Vector3 = forward - up * forward.dot(up)
	var flat_prev: Vector3 = _prev_forward - up * _prev_forward.dot(up)
	
	if flat_now.length() > 0.01 and flat_prev.length() > 0.01:
		flat_now = flat_now.normalized()
		flat_prev = flat_prev.normalized()
		var turned: float = acos(clampf(flat_prev.dot(flat_now), -1.0, 1.0))
		var turn_sign: float = signf(flat_prev.cross(flat_now).dot(up))
		measured_yaw_rate = (turn_sign * turned) / delta
	else:
		measured_yaw_rate = 0.0
	_prev_forward = forward
	
	# Slip angle: signed angle from facing to velocity, positive = velocity
	# lies to the LEFT of the nose (i.e. the ship is crabbed to the right).
	var planar_velocity: Vector3 = velocity - up * velocity.dot(up)
	if planar_velocity.length() > 2.0 and flat_now.length() > 0.01:
		var vel_dir: Vector3 = planar_velocity.normalized()
		var offset: float = acos(clampf(flat_now.dot(vel_dir), -1.0, 1.0))
		var offset_sign: float = signf(flat_now.cross(vel_dir).dot(up))
		slip_angle = offset_sign * offset
	else:
		slip_angle = lerpf(slip_angle, 0.0, _smooth(8.0, delta))
	
	# Longitudinal acceleration, for the camera's FOV kick and the accel pitch.
	var forward_speed: float = velocity.dot(forward)
	longitudinal_accel = (forward_speed - _prev_forward_speed) / delta
	_prev_forward_speed = forward_speed

func _update_visuals(delta: float) -> void:
	if not ship_mesh:
		return
	
	# --- v8: bank is a spring driven by measured state ---
	# v1 set target_roll from raw input (steer * 45 + airbrake * 75, stacking
	# additively to a 120 degree request) and lerped at a fixed 8.0. Measured
	# result: 71-80 degrees of bank in corners, with a purely exponential rise
	# and fall and no overshoot, which reads as an animation clip rather than
	# a physical response.
	var max_roll: float = deg_to_rad(_roll_max_angle)
	var target_roll: float = 0.0
	target_roll += deg_to_rad(_roll_from_yaw_rate) * measured_yaw_rate
	target_roll -= deg_to_rad(_roll_from_slip) * slip_angle
	target_roll += deg_to_rad(_roll_from_input) * steer_input
	
	var speed_factor: float = clampf(get_speed_ratio(), 0.25, 1.0)
	target_roll = clampf(target_roll * speed_factor, -max_roll, max_roll)
	
	# Second-order spring. roll_damping_ratio below 1.0 gives the overshoot
	# and settle that a first-order lerp cannot produce.
	var omega: float = TAU * maxf(_roll_frequency, 0.01)
	var accel: float = (target_roll - visual_roll) * omega * omega \
			- visual_roll_velocity * (2.0 * _roll_damping_ratio * omega)
	visual_roll_velocity += accel * delta
	visual_roll += visual_roll_velocity * delta
	visual_roll = clampf(visual_roll, -max_roll * 1.35, max_roll * 1.35)
	
	# --- visual yaw: nose points further into the slide ---
	var target_yaw: float = clampf(
			-_visual_yaw_from_slip * slip_angle,
			-deg_to_rad(_visual_yaw_max), deg_to_rad(_visual_yaw_max))
	visual_yaw = lerpf(visual_yaw, target_yaw, _smooth(9.0, delta))
	
	# --- accel pitch: nose up under acceleration, down under braking ---
	# This used to be 5 degrees nose-DOWN times the throttle input. The throttle
	# is open nearly all the time, so every ship looked permanently tilted down.
	var target_accel_pitch: float = deg_to_rad(_accel_pitch_max) \
			* clampf(longitudinal_accel / maxf(_accel_pitch_full_accel, 0.01), -1.0, 1.0)
	visual_accel_pitch = lerpf(visual_accel_pitch, target_accel_pitch, _smooth(6.0, delta))
	
	# --- road pitch: the hull lies along the road ---
	# The flying body follows the road's slope with a delay. In a banked turn the
	# delay always points the nose down, by up to 10 degrees. Only the drawn hull
	# is levelled: the body steers the hover and grip the AI was trained with.
	var target_road_pitch := 0.0
	if _road_up != Vector3.ZERO:
		var local_up := global_transform.basis.inverse() * _road_up
		target_road_pitch = clampf(atan2(local_up.z, local_up.y), -ROAD_PITCH_MAX, ROAD_PITCH_MAX)
	visual_road_pitch = lerpf(visual_road_pitch, target_road_pitch, _smooth(ROAD_PITCH_RATE, delta))

	var total_pitch = visual_pitch + visual_accel_pitch + visual_road_pitch
	
	if _hover_animation_enabled:
		_apply_hover_animation(delta)
	else:
		ship_mesh.rotation = Vector3(total_pitch, visual_yaw, visual_roll)
		ship_mesh.position = Vector3.ZERO

# ============================================================================
# HOVER ANIMATION SYSTEM
# ============================================================================

func _apply_hover_animation(delta: float) -> void:
	var speed_ratio = get_speed_ratio()
	var intensity = lerpf(1.0, _hover_pulse_min_intensity, speed_ratio)
	
	# Vertical pulse
	hover_time_accumulator += delta * _hover_pulse_speed * TAU
	var vertical_offset = sin(hover_time_accumulator) * _hover_pulse_amplitude * intensity
	
	# Yaw wobble
	hover_yaw_accumulator += delta * _hover_wobble_speed_yaw * TAU
	var yaw_wobble = sin(hover_yaw_accumulator) * deg_to_rad(_hover_wobble_yaw) * intensity
	
	# Roll wobble
	hover_roll_accumulator += delta * _hover_wobble_speed_roll * TAU
	var roll_wobble = sin(hover_roll_accumulator) * deg_to_rad(_hover_wobble_roll) * intensity
	
	# High-speed rumble
	var rumble_offset := Vector3.ZERO
	var rumble_rotation := Vector3.ZERO
	
	if speed_ratio >= _rumble_speed_threshold:
		var rumble_intensity = (speed_ratio - _rumble_speed_threshold) / (1.0 - _rumble_speed_threshold)
		rumble_time += delta * _rumble_frequency * TAU
		
		var noise_x = sin(rumble_time * 1.73) * cos(rumble_time * 2.31)
		var noise_y = sin(rumble_time * 2.11) * cos(rumble_time * 1.89)
		var noise_z = sin(rumble_time * 1.97) * cos(rumble_time * 2.47)
		
		rumble_offset = Vector3(noise_x, noise_y, noise_z) * _rumble_position_intensity * rumble_intensity
		var rumble_yaw = noise_x * deg_to_rad(_rumble_rotation_intensity) * rumble_intensity
		var rumble_roll = noise_z * deg_to_rad(_rumble_rotation_intensity) * rumble_intensity
		rumble_rotation = Vector3(0, rumble_yaw, rumble_roll)
	
	# Combine all effects
	ship_mesh.position = Vector3(0, vertical_offset, 0) + rumble_offset
	
	var total_pitch = visual_pitch + visual_accel_pitch + visual_road_pitch
	var total_yaw = visual_yaw + yaw_wobble + rumble_rotation.y
	var total_roll = visual_roll + roll_wobble + rumble_rotation.z
	
	ship_mesh.rotation = Vector3(total_pitch, total_yaw, total_roll)

# ============================================================================
# PUBLIC API
# ============================================================================

func get_speed() -> float:
	return velocity.length()

## Normalised speed, clamped to 0..1. v8: max_speed is now enforced by
## _apply_speed_limit(), and every consumer (camera, FOV, HUD, roll scaling)
## can rely on this never exceeding 1.0. Use get_speed_ratio_raw() if you
## specifically want to detect boost overspeed.
func get_speed_ratio() -> float:
	return clampf(velocity.length() / _max_speed, 0.0, 1.0)

## Unclamped ratio. Exceeds 1.0 only while boost overspeed is active.
func get_speed_ratio_raw() -> float:
	return velocity.length() / _max_speed

## How far above max_speed the ship is currently allowed to run (boost).
func get_boost_overspeed() -> float:
	return _boost_overspeed

## Extra top speed from the slipstream right now (u/s).
func get_slipstream_speed() -> float:
	return _max_speed * slipstream * ShipSlipstream.SPEED_GAIN * ShipSlipstream.strength_scale()

func set_boost_overspeed(v: float) -> void:
	_boost_overspeed = maxf(v, 0.0)

func get_thrust_power() -> float:
	return _thrust_power

func get_max_speed() -> float:
	return _max_speed

func get_debug_info() -> String:
	var s := "Speed: %.0f / %.0f\nGrip: %.1f  Scrub: %.1f\nGrounded: %s\nAirbrake: %s\nYaw: %.0f deg/s  Slip: %.0f deg\nRoll: %.0f deg" % [
		velocity.length(), _max_speed, current_grip, current_scrub,
		is_grounded, is_airbraking,
		rad_to_deg(measured_yaw_rate), rad_to_deg(slip_angle), rad_to_deg(visual_roll)
	]
	if _mag:
		s += "\nMagnet: %.2f x %.2f%s  @ %.0f m" % [magnet_weight, magnet_strength,
				" (spline contact)" if magnet_contact_recovered else "", _mag.distance]
	return s

func lock_controls() -> void:
	controls_locked = true

func unlock_controls() -> void:
	controls_locked = false

func apply_boost(amount: float) -> void:
	var forward = -global_transform.basis.z
	
	if is_grounded:
		forward = forward.slide(current_track_normal).normalized()
	else:
		forward = forward.slide(_air_up())
		if forward.length() > 0.01:
			forward = forward.normalized()
		else:
			forward = (-global_transform.basis.z).slide(_air_up()).normalized()
	
	velocity += forward * amount
	
	# Let the boost carry the ship above max_speed; the headroom decays back
	# to zero at overspeed_damping (see _apply_speed_limit).
	_boost_overspeed = maxf(_boost_overspeed, amount)
	
	# Give the camera an explicit FOV kick rather than relying on the speed
	# ramp, which is what made the lens breathe constantly in v1.
	if camera and camera.has_method("apply_fov_kick"):
		camera.apply_fov_kick(1.0)
	
	if audio_controller:
		audio_controller.trigger_boost()
