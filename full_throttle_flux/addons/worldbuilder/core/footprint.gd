class_name Footprint
extends RefCounted
## Ground the host has built on, which scatter keeps off: a polygon in world XZ, or a turned box.
## Used from G3 (exclusions). If `polygon` is empty, the box (`centre`, `size`, `turn`) is used.

var polygon: PackedVector2Array
var centre: Vector2
var size: Vector2
var turn: float = 0.0    ## Radians, around +Y.
var margin: float = 0.0  ## Extra metres kept clear around it.
