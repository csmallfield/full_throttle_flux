class_name DropForestDrawn
extends Resource
## What DropForest draws: which trees and rocks, in which looks, and in which squares. Made by tools/the_drop/forest/see_forest.gd
## from the places (DropForestMap), which the game itself doesn't load.
## Only what a camera can see is in here. That was counted once for each tree and each look of it, from thousands of places along the lap.

## Texels in a row of `places`. TD_WIDE in td_places.gdshaderinc.
const WIDE := 1024
## RACE: seen from the player's own cameras. FILM: only from the cameras after the finish, which stand higher and wider.
enum {RACE, FILM}

@export var kinds: Array[DropTree] = []
@export var tree_kinds := 0                       ## The first so many kinds are trees, the rest rocks.
## Where they stand, two texels a tree and four a rock (td_places.gdshaderinc). A tree is in here once for each look it is seen in.
@export var places: Image
## Seven numbers a square: kind, look (-1 - k: shadow k), RACE or FILM, whether the look has no start, first texel, how many, how many of
## those are real (the rest fill it up to a size that others share, and have no size of their own).
@export var squares := PackedInt32Array()
@export var boxes := PackedFloat32Array()         ## Seven numbers a square: position, size, the largest scale in it.
@export var trees := 0
@export var rocks := 0
@export var made_from := ""                       ## Hash of the places, for check_forest.gd.


static func hash_of(map: DropForestMap) -> String:
	var all := HashingContext.new()
	all.start(HashingContext.HASH_MD5)
	for buffer in map.buffers:
		all.update(buffer.to_byte_array())
	return all.finish().hex_encode()
