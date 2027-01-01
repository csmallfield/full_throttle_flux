class_name DropForestMap
extends Resource
## Where every tree and rock of The Drop stands, ready for the renderer. Made by tools/the_drop/forest/bake_forest.gd; DropForest
## draws it. One entry a kind in each list. A buffer is a MultiMesh's own (12 numbers of transform, 4 of custom data) in world space,
## in order of large square, then sort, then small square, so that every square is a stretch of it.
## Sorts: NEAR the road and seen from it; DEEP, too far from a race camera (or hidden behind the walls) for the versions from close by; FAR,
## never near enough for any but the last.

enum {NEAR, DEEP, FAR}

@export var names := PackedStringArray()
@export var kinds: Array[DropTree] = []
@export var tree_kinds := 0                          ## The first so many kinds are trees, the rest rocks.
@export var buffers: Array[PackedFloat32Array] = []
## first, count, sort of each small square (what is seen from close by). A square is halved until it holds few enough: on D3D12 every
## MultiMesh takes at least 64 KB of video memory, so thousands of small ones cost more than a gigabyte.
@export var small: Array[PackedInt32Array] = []
@export var small_boxes: Array[PackedFloat32Array] = []   ## 7 numbers a square: position, size, the largest scale in it
## first, count, how many of them NEAR, how many DEEP of each large square (the last look and shadow)
@export var large: Array[PackedInt32Array] = []
@export var large_boxes: Array[PackedFloat32Array] = []
## Per kind the widest reach from the trunk in each of 16 equal bands from the foot up, at scale 1.
@export var outlines: Array[PackedFloat32Array] = []
@export var small_m := 48.0           ## No square is smaller.
@export var large_m := 384.0


func count(kind: int) -> int:
	@warning_ignore("integer_division")
	return buffers[kind].size() / 16


static func box_at(boxes: PackedFloat32Array, k: int) -> AABB:
	return AABB(Vector3(boxes[k * 7], boxes[k * 7 + 1], boxes[k * 7 + 2]), Vector3(boxes[k * 7 + 3], boxes[k * 7 + 4], boxes[k * 7 + 5]))
