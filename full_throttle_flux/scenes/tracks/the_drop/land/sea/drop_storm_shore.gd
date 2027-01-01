extends Resource
## What the storm's sound has to know of the shore (drop_storm_sound.gd). Made by tools/the_drop/bake_storm_shore.gd from drop_storm_sea.res, never
## by hand, so that the game needn't read that map back from the graphics card.

@export var turns: PackedFloat32Array      ## For each of drop_storm_sea.res' steep places: how far ahead its waves are, in waves (sea_angle with a beat of 0).
@export var high: PackedFloat32Array       ## And how high they come in there, metres (sea_high).
@export var shore: PackedVector3Array      ## The whole shore in pieces: x, z, and how many metres of it.
