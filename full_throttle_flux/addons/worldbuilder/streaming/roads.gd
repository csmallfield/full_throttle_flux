# Copied from godot-ai-playground @ 12c8411 (world/roads.gd); owned by this repo now.
# Changed on the way in: it no longer reads WorldFiles.map, Definition or the recipe file. Make one
# with the road stops, a resolver for named stops (WorldHost.resolve_stop) and the ground height
# (StreamedMap.height_at). The playground kept one static net; here whoever owns the map owns one.
class_name Roads
extends RefCounted
## The roads of the open map, as a net that can be asked the way. Whoever drives uses it, near and far alike, so both go the same way.

const EVERY := 12.0                      ## Metres from one point to the next.
const JOINS := 15.0                      ## Roads whose points are this near to each other meet there.

var _net: AStar3D
var _height_at: Callable                 ## (x, z) -> float, or empty to leave heights at 0.


## `roads` is a list of stop lists, as in a recipe. `resolve_stop` turns a named stop into [x, z]
## (WorldHost.resolve_stop). `height_at` is (x, z) -> float.
func _init(roads: Array, resolve_stop: Callable, height_at: Callable = Callable()) -> void:
	_height_at = height_at
	_net = AStar3D.new()
	for stops: Array in roads:
		var before := -1
		for p in bend(stops, resolve_stop).get_baked_points():
			var at := Vector3(p.x, 0, p.y)
			var number := _net.get_available_point_id()
			var near := _net.get_closest_point(at) if number > 0 else -1
			_net.add_point(number, at)
			if near >= 0 and near != before and _net.get_point_position(near).distance_to(at) < JOINS:
				_net.connect_points(near, number)
			if before >= 0:
				_net.connect_points(before, number)
			before = number


## Gently through all the stops, which are names (resolved by `resolve_stop`, a String -> Vector2) or [x, z].
static func bend(stops: Array, resolve_stop: Callable) -> Curve2D:
	var curve := Curve2D.new()
	var at: Array[Vector2] = []
	for stop: Variant in stops:
		if stop is String:
			at.append(resolve_stop.call(stop) if resolve_stop.is_valid() else Vector2.ZERO)
		else:
			at.append(Vector2(stop[0], stop[1]))
	for i in at.size():
		var along := (at[mini(i + 1, at.size() - 1)] - at[maxi(i - 1, 0)]) / 6.0
		curve.add_point(at[i], -along, along)
	curve.bake_interval = EVERY
	return curve


## Along the roads, as points to drive through, with the place itself at the end. Where there's no road, straight across.
func way(from: Vector3, to: Vector3) -> PackedVector3Array:
	if _net.get_point_count() == 0:
		return [to]
	var first := _net.get_closest_point(Vector3(from.x, 0, from.z))
	var last := _net.get_closest_point(Vector3(to.x, 0, to.z))
	var found := _net.get_point_path(first, last)
	while found.size() > 1 and _is_past(from, found[0], found[1]):
		found = found.slice(1)
	while found.size() > 1 and _is_past(to, found[-1], found[-2]):
		found = found.slice(0, -1)
	if _flat(to - from) < JOINS * 1.5 or _flat(to - from) < _flat(found[0] - from):
		found.clear()
	for i in found.size():
		found[i].y = _height_at.call(found[i].x, found[i].z) if _height_at.is_valid() else 0.0
	found.append(to)
	return found


## The nearest place on a road.
func nearest(to: Vector3) -> Vector3:
	var found := _net.get_closest_position_in_segment(Vector3(to.x, 0, to.z)) if _net.get_point_count() > 1 else to
	return Vector3(found.x, _height_at.call(found.x, found.z) if _height_at.is_valid() else to.y, found.z)


## Whether somebody on their way from a to b has no reason to go to a first.
static func _is_past(where: Vector3, a: Vector3, b: Vector3) -> bool:
	return ((where - a) * Vector3(1, 0, 1)).dot((b - a) * Vector3(1, 0, 1)) > 0.0


static func _flat(off: Vector3) -> float:
	return Vector2(off.x, off.z).length()
