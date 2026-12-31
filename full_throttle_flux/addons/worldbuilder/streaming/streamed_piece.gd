# Copied from godot-ai-playground @ 12c8411 (streaming/streamed_piece.gd); owned by this repo now.
class_name StreamedPiece
extends RefCounted
## One square of the map, from the moment a loading thread starts loading it until it's gone.
## It arrives as a list of steps, each adding one node, so the streamer can spread them out.

enum State { LOADING, ENTERING, READY, LEAVING }

var at: Vector2i
var state := State.LOADING
var root: Node3D                 ## Added empty, then filled one step at a time.
## Each is [parent, child]. Collision comes first and the visible ground last.
var steps: Array[Array] = []
var collision_steps: int = 0     ## How many of the first steps the ground can't do without.
var done: int = 0                ## Steps taken so far.
var worker_ms: float = 0.0


## The thing with this "id" metadata among what was placed here by hand, or null. Works before it's in
## the world too, so it can be changed or freed on the way in.
func find_thing(id: String) -> Node:
	for step in steps:
		if is_instance_valid(step[1]) and step[1].get_meta(&"id", "") == id:
			return step[1]
	return null


## True once nothing can fall through the ground here.
func is_solid() -> bool:
	return state == State.READY or (state == State.ENTERING and done >= collision_steps)
