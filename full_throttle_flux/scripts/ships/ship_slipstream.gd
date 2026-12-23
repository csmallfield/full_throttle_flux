extends Node
class_name ShipSlipstream
## Slipstream: a ship close behind another on a straight gets a tow, a little
## more thrust and a higher top speed. The player and the AI get the same.
##
## Runs once per physics tick BEFORE the ships move and writes
## ShipController.slipstream (0..1) on every ship in the "ship_contacts" group;
## ShipController turns that into thrust and top speed. A ship alone on the
## track always has 0, so solo laps and trained lines are unaffected.
##
## The tow is measured along the leader's direction of travel, so it fades by
## itself in corners. It builds up in half a second and takes 2.5 s to fade, so
## a ship that pulls out to pass carries the extra speed past the leader.
##
## Self-installing like ShipContactResolver. FTF_SLIPSTREAM in the environment
## scales the effect for A/B runs of the probes (0 = off).

## Extra top speed at full tow, as a fraction of max_speed.
const SPEED_GAIN := 0.05
## Extra thrust at full tow, as a fraction of thrust.
const THRUST_GAIN := 0.18
## Metres behind the leader (centre to centre): full tow up to FULL_DISTANCE,
## none beyond MAX_DISTANCE, none closer than MIN_DISTANCE (alongside).
const MIN_DISTANCE := 4.0
const FULL_DISTANCE := 22.0
const MAX_DISTANCE := 60.0
## Metres to the side of the leader's path: full tow within FULL_WIDTH, none
## beyond MAX_WIDTH. The hull is 3.8 m wide.
const FULL_WIDTH := 2.5
const MAX_WIDTH := 5.5
## Ships further apart vertically than this are on different roads.
const MAX_HEIGHT := 4.0
## The leader has to move at least this fast, as a fraction of its max_speed.
const MIN_LEADER_SPEED := 0.5
## Per second.
const RISE_RATE := 2.0
const FALL_RATE := 0.4

const NODE_NAME := "ShipSlipstream"

static var _instance: ShipSlipstream = null
static var _scale: float = -1.0


static func ensure(tree: SceneTree) -> void:
	if tree == null or is_instance_valid(_instance) or strength_scale() <= 0.0:
		return
	_instance = ShipSlipstream.new()
	_instance.name = NODE_NAME
	tree.root.add_child.call_deferred(_instance)


static func strength_scale() -> float:
	if _scale < 0.0:
		var v := OS.get_environment("FTF_SLIPSTREAM")
		_scale = maxf(v.to_float(), 0.0) if v != "" else 1.0
	return _scale


func _ready() -> void:
	process_physics_priority = -100


func _physics_process(delta: float) -> void:
	var ships: Array[ShipController] = []
	for n in get_tree().get_nodes_in_group(ShipContactResolver.GROUP):
		if n is ShipController and n.is_inside_tree() and n.profile != null:
			ships.append(n)
	for s in ships:
		var target := 0.0
		# Never on a designed jump: its landing is sized for normal speed.
		if s.jump == null and s.is_grounded:
			for leader in ships:
				if leader != s:
					target = maxf(target, tow_behind(s, leader))
		if target > s.slipstream:
			s.slipstream = minf(s.slipstream + RISE_RATE * delta, target)
		else:
			s.slipstream = maxf(s.slipstream - FALL_RATE * delta, target)


## Tow (0..1) that `s` gets from `leader` where they are now.
static func tow_behind(s: ShipController, leader: ShipController) -> float:
	var rel := leader.global_position - s.global_position
	if rel.length_squared() > MAX_DISTANCE * MAX_DISTANCE:
		return 0.0
	var speed := leader.velocity.length()
	if speed < leader.get_max_speed() * MIN_LEADER_SPEED:
		return 0.0
	var dir := leader.velocity / speed
	var ahead := rel.dot(dir)
	if ahead < MIN_DISTANCE or s.velocity.dot(dir) < speed * 0.5:
		return 0.0
	var up := leader.global_basis.y.normalized()
	var off := rel - dir * ahead
	var height := off.dot(up)
	if absf(height) > MAX_HEIGHT:
		return 0.0
	var side := (off - up * height).length()
	return (1.0 - smoothstep(FULL_DISTANCE, MAX_DISTANCE, ahead)) \
			* (1.0 - smoothstep(FULL_WIDTH, MAX_WIDTH, side))
