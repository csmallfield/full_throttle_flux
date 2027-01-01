class_name TagSource
extends RefCounted
## A tagged place from the host (a den, a camp) that spreads influence for rules to read (G4):
## `strength` at `position`, falling smoothly to 0 at `radius` metres (GroundFields.influence).

var position: Vector2    ## World XZ.
var tag: StringName
var radius: float = 0.0
var strength: float = 1.0


func _init(at: Vector2 = Vector2.ZERO, with_tag: StringName = &"", reach: float = 0.0, how_strong: float = 1.0) -> void:
	position = at
	tag = with_tag
	radius = reach
	strength = how_strong
