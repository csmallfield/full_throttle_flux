class_name DropTree
extends Resource
## One of The Drop's trees (or rocks: assets/rocks) as the forest needs it: its meshes for each distance, its flat picture and what it casts.
## Made by tools/the_drop/trees/build_trees.gd. DropForest plants it by the thousand; <id>.tscn is a single one.

@export var height := 25.0            ## metres, at scale 1
@export var radius := 3.0             ## widest reach from the trunk's foot
@export var looks: Array[Mesh] = []   ## nearest first; the last is the flat picture
@export var ends := PackedFloat32Array()   ## metres where each look but the last hands on (as in the materials' lod_to)
@export var end := 0.0                ## metres where the last look stops too (0: never)
@export var shadows: Array[Mesh] = [] ## near, far
@export var shadow_ends := PackedFloat32Array()   ## metres where each stops casting
## Everything a look may still show beyond its end, or before its start: half the cross and half the spread.
@export var slack := 25.0


## [from, to] metres between which look `i` can show anything of a tree (to 0: no end).
func band(i: int) -> Vector2:
	return Vector2(maxf(ends[i - 1] - slack, 0.0) if i > 0 else 0.0, ends[i] + slack if i < ends.size() else end)
