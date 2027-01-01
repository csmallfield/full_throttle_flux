# Copied from godot-ai-playground @ 12c8411 (streaming/far_paths.gd); owned by this repo now.
class_name FarPaths
extends RefCounted
## Coarse routes across the whole map, whatever is loaded. For people too far away to have a body,
## and for planning long trips, which are then walked with detailed paths a stretch at a time.

const CELL: float = 16.0
const TOO_STEEP: float = 0.7   ## Metres up for each metre along.

var _map: StreamedMap
var _grid := AStarGrid2D.new()


func _init(map: StreamedMap) -> void:
	_map = map
	var side := roundi(map.size() / CELL)
	_grid.region = Rect2i(0, 0, side, side)
	_grid.cell_size = Vector2.ONE * CELL
	_grid.offset = map.corner() + Vector2.ONE * CELL * 0.5
	_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_grid.update()
	# Read straight from the heights, because this looks at every bit of the map.
	var n := map.samples()
	var step := roundi(CELL / map.cell)
	var h := map.heights
	for j in side:
		for i in side:
			var a := (j * n + i) * step
			var b := a + step
			var c := a + step * n
			var slope := maxf(absf(h[b] - h[a]) + absf(h[c + step] - h[c]), absf(h[c] - h[a]) + absf(h[c + step] - h[b])) / (2.0 * CELL)
			if slope > TOO_STEEP:
				_grid.set_point_solid(Vector2i(i, j))
			else:
				_grid.set_point_weight_scale(Vector2i(i, j), 1.0 + 4.0 * slope)


## Points every 16 m or so, on the ground. Empty if there's no way.
func route(from: Vector3, to: Vector3) -> PackedVector3Array:
	var points := PackedVector3Array()
	for p in _grid.get_point_path(_cell_at(from), _cell_at(to)):
		points.append(Vector3(p.x, _map.height_at(p.x, p.y), p.y))
	return points


func _cell_at(p: Vector3) -> Vector2i:
	var cell := Vector2i(((Vector2(p.x, p.z) - _map.corner()) / CELL).floor())
	return cell.clamp(Vector2i.ZERO, _grid.region.size - Vector2i.ONE)
