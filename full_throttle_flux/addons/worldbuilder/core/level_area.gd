class_name LevelArea
extends RefCounted
## A place the host wants level ground at: flat within `flat` metres of `centre`, blending back to
## the open ground over `slope` more metres. `clear` keeps scatter away (0 = only the flat part).

var id: String
var centre: Vector3      ## On the ground; y is the level's height.
var flat: float = 0.0
var slope: float = 220.0
var clear: float = 0.0


func _init(with_id: String = "", at: Vector3 = Vector3.ZERO, flat_radius: float = 0.0,
		slope_distance: float = 220.0, clear_radius: float = 0.0) -> void:
	id = with_id
	centre = at
	flat = flat_radius
	slope = slope_distance
	clear = clear_radius
