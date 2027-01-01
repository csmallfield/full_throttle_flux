@tool
extends Resource
## Where a storm blows snow off The Drop's land. Made by tools/the_drop/make_plumes.py, never by hand.

@export var places := PackedVector4Array()      ## x, y, z of a crest, how long its plume is, metres.
@export var kinds := PackedByteArray()          ## For each of them 0 a mountain's ridge, 1 the top of a cliff, 2 treetops.
