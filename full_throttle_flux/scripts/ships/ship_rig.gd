extends Node3D
class_name ShipRig

## Moves a ship model's flaps and nozzles, and drives its lights, from the
## controls of the ShipController it hangs under. Goes on the root of a visual
## variant scene. The player's input and the AI write the same variables on the
## controller, so both kinds of ship animate the same way.
##
##   airbrake_left / right  that side's flap opens; the tail lights brighten
##   steer_input            both nozzles swing into the turn, and split up / down
##                          a little to bank the ship
##   pitch_input            both nozzles tilt (player only, the AI never pitches)
##   throttle_input         engine rings
##   boost overspeed        outer jets and engine rings flare
##
## Parts it looks for by name, all optional: Brake_L/R, NozzlePitch_L/R,
## NozzleYaw_L/R, and Barrel_L/R with Ram_L/R under the flap: a piston, whose two
## halves are kept pointing at each other as the flap opens. Purely visual: reads the ship, never writes to it.
##
## Runs on physics ticks, after the ship: ships are drawn interpolated between
## ticks, and parts moved at any other time would judder against the hull.

@export var livery: ShipLivery:
	set(v):
		livery = v
		if is_node_ready():
			_apply_livery()

@export_group("Travel (degrees)")
@export var flap_open: float = 54.0
@export var nozzle_yaw: float = 9.0
## The nozzles clear the hull up to 12 degrees of pitch at full yaw.
@export var nozzle_pitch_max: float = 12.0
@export var nozzle_pitch_from_pitch: float = 8.0
@export var nozzle_pitch_from_steer: float = 4.0

@export_group("Response (per second)")
@export var flap_open_rate: float = 16.0
@export var flap_close_rate: float = 9.0
@export var nozzle_rate: float = 11.0
@export var light_rate: float = 12.0
## Inputs smaller than this are ignored, so AI corrections don't twitch the flaps.
@export_range(0.0, 0.5) var deadzone: float = 0.06

@export_group("Lights (idle, full)")
@export var engine_light := Vector2(0.25, 1.0)
@export var boost_light := Vector2(0.15, 3.0)
@export var brake_light := Vector2(0.25, 2.5)
@export var lift_light: float = 1.0

const LIGHT_STEP := 0.01

var ship: ShipController

## Current pose, 0..1 or -1..1.
var flap_l: float = 0.0
var flap_r: float = 0.0
var steer: float = 0.0
var pitch: float = 0.0
var throttle: float = 0.0
var boost: float = 0.0

var _brake_l: Node3D
var _brake_r: Node3D
var _pitch_l: Node3D
var _pitch_r: Node3D
var _yaw_l: Node3D
var _yaw_r: Node3D
var _pistons: Array[Piston] = []
var _meshes: Array[MeshInstance3D] = []
var _lights := Vector4(-1.0, -1.0, -1.0, -1.0)


## The rig of a ship, or null if its model has none.
static func of(p_ship: Node) -> ShipRig:
	if p_ship == null:
		return null
	var pivot := p_ship.get_node_or_null("ShipMesh")
	if pivot == null:
		return null
	if pivot is ShipRig:
		return pivot
	for c in pivot.get_children():
		if c is ShipRig:
			return c
	return null


func _ready() -> void:
	_brake_l = _part("Brake_L")
	_brake_r = _part("Brake_R")
	_pitch_l = _part("NozzlePitch_L")
	_pitch_r = _part("NozzlePitch_R")
	_yaw_l = _part("NozzleYaw_L")
	_yaw_r = _part("NozzleYaw_R")
	for side: String in ["L", "R"]:
		var piston := Piston.new(_part("Brake_" + side), _part("Barrel_" + side), _part("Ram_" + side))
		if piston.is_complete():
			_pistons.append(piston)
	for m in find_children("*", "MeshInstance3D", true, false):
		_meshes.append(m as MeshInstance3D)
	_apply_livery()
	var n := get_parent()
	while n != null and not n is ShipController:
		n = n.get_parent()
	ship = n as ShipController
	_pose()
	if ship == null:
		set_physics_process(false)   # on show: a menu, a render tool
		return
	ship.ship_respawned.connect(reset)


func _physics_process(delta: float) -> void:
	flap_l = _flap(flap_l, ship.airbrake_left, delta)
	flap_r = _flap(flap_r, ship.airbrake_right, delta)
	var k := ShipController._smooth(nozzle_rate, delta)
	steer = lerpf(steer, _dead(ship.steer_input), k)
	pitch = lerpf(pitch, _dead(ship.pitch_input), k)
	var kl := ShipController._smooth(light_rate, delta)
	throttle = lerpf(throttle, clampf(absf(ship.throttle_input), 0.0, 1.0), kl)
	boost = lerpf(boost, 1.0 if ship.get_boost_overspeed() > 0.5 else 0.0, kl)
	_pose()


## Everything back to rest at once.
func reset() -> void:
	flap_l = 0.0
	flap_r = 0.0
	steer = 0.0
	pitch = 0.0
	throttle = 0.0
	boost = 0.0
	_pose()


func _flap(from: float, input: float, delta: float) -> float:
	var target := _dead(clampf(input, 0.0, 1.0))
	var rate := flap_open_rate if target > from else flap_close_rate
	return lerpf(from, target, ShipController._smooth(rate, delta))


## Removes the deadzone and rescales, so full input is still full travel.
func _dead(v: float) -> float:
	return signf(v) * clampf((absf(v) - deadzone) / (1.0 - deadzone), 0.0, 1.0)


func _pose() -> void:
	# Hinges are at the flaps' front edge: negative X lifts the rear edge.
	_turn_x(_brake_l, -flap_open * flap_l)
	_turn_x(_brake_r, -flap_open * flap_r)
	for p in _pistons:
		p.follow_flap()
	# Steering left (+) points the exhaust left, which pushes the tail right.
	_turn_y(_yaw_l, -nozzle_yaw * steer)
	_turn_y(_yaw_r, -nozzle_yaw * steer)
	# Positive X points the exhaust down. Nose up wants it up; a left bank wants
	# the left one up and the right one down.
	var common := -nozzle_pitch_from_pitch * pitch
	var split := nozzle_pitch_from_steer * steer
	_turn_x(_pitch_l, clampf(common - split, -nozzle_pitch_max, nozzle_pitch_max))
	_turn_x(_pitch_r, clampf(common + split, -nozzle_pitch_max, nozzle_pitch_max))
	_set_lights(Vector4(
		lerpf(engine_light.x, engine_light.y, throttle) * (1.0 + boost),
		lerpf(boost_light.x, boost_light.y, boost),
		lerpf(brake_light.x, brake_light.y, maxf(flap_l, flap_r)),
		lift_light))


func _set_lights(v: Vector4) -> void:
	var d := (v - _lights).abs()
	if maxf(maxf(d.x, d.y), maxf(d.z, d.w)) < LIGHT_STEP:
		return
	_lights = v
	for m in _meshes:
		m.set_instance_shader_parameter(&"light_levels", v)


func _apply_livery() -> void:
	if livery == null:
		return
	for m in _meshes:
		m.set_instance_shader_parameter(&"shell_color", livery.shell)
		m.set_instance_shader_parameter(&"panel_color", livery.panels)
		m.set_instance_shader_parameter(&"trim_color", livery.trim)
		m.set_instance_shader_parameter(&"stripe_color", livery.stripes)
		m.set_instance_shader_parameter(&"band_color", livery.band)


func _part(part_name: String) -> Node3D:
	return find_child(part_name, true, false) as Node3D


static func _turn_x(n: Node3D, degrees: float) -> void:
	if n:
		n.rotation.x = deg_to_rad(degrees)


static func _turn_y(n: Node3D, degrees: float) -> void:
	if n:
		n.rotation.y = deg_to_rad(degrees)


## A flap's piston. The barrel turns on the hull, the ram on the flap, and both
## swing across the ship's side view only.
class Piston:
	var flap: Node3D
	var barrel: Node3D
	var ram: Node3D
	var _rest: float

	func _init(p_flap: Node3D, p_barrel: Node3D, p_ram: Node3D) -> void:
		flap = p_flap
		barrel = p_barrel
		ram = p_ram
		if is_complete():
			_rest = _angle()

	func is_complete() -> bool:
		return flap != null and barrel != null and ram != null

	func follow_flap() -> void:
		var turn := _angle() - _rest
		barrel.rotation.x = turn
		ram.rotation.x = turn - flap.rotation.x

	## Direction from the barrel's hinge to the ram's.
	func _angle() -> float:
		var d := flap.transform * ram.position - barrel.position
		return atan2(d.z, d.y)
