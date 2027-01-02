extends RefCounted
class_name TrackSplineHelper

## Track Spline Helper
## Utility class for working with track splines.
## Provides world-to-spline and spline-to-world conversions.

# ============================================================================
# CONFIGURATION
# ============================================================================

## Names to search for when finding the track spline
const SPLINE_NODE_NAMES: Array[String] = ["MainSpline", "Track", "RacingLine", "AISpline", "Spline"]

## How many samples to use when searching for closest point
const SEARCH_RESOLUTION: int = 200

## Cache resolution for baked points
const CACHE_RESOLUTION: int = 500

# ============================================================================
# STATE
# ============================================================================

var track_path: Path3D
var curve: Curve3D
var total_length: float = 0.0
var is_valid: bool = false

## Cached baked points for fast lookups
var cached_points: PackedVector3Array
var cached_offsets: PackedFloat32Array  # Corresponding spline offsets (0-1)

## v30: the track's magnetic lock zones, if it has any. Inside a zone the road
## can be vertical or upside down, so every "flatten onto the ground plane"
## the AI does must flatten onto the ROAD plane instead. Outside zones (and on
## every track without a MagneticTrack) all of that stays world-Y, exactly as
## before.
var magnetic: MagneticTrack = null

## v31: the track's TrackGraph, if it has branches (forks). A position on a
## branch is then given the MAIN-lap offset its branch distance maps to, so
## lap progress, race positions and respawns keep working across the fork.
## null on every track without branches (all queries exactly as before).
var graph: TrackGraph = null
## v34: the TrackGraph of a track with jumps but no branches (graph stays null
## there: nothing to map). null everywhere else.
var jump_graph: TrackGraph = null

## v32: [start, end] distances (metres along this helper's spline) of designed
## jumps, kicker to landing end. Set by whoever builds a route-lap helper for
## the AI (empty everywhere else). The baker plans only in-road curvature there
## (a kicker's vertical bend needs no steering and must not cost lip speed) and
## the trainer doesn't tune speeds there (the ship is in the air).
var jump_spans: PackedVector2Array = PackedVector2Array()

func set_jump_spans(graph_: TrackGraph, route: int) -> void:
	jump_spans = PackedVector2Array()
	for e in graph_.route_jumps(route):
		jump_spans.append(Vector2(float(e.kicker) - 10.0, float(e.end) + 10.0))

func in_jump_span(d: float) -> bool:
	for sp in jump_spans:
		if d >= sp.x and d <= sp.y:
			return true
	return false

# ============================================================================
# INITIALIZATION
# ============================================================================

func _init(track_root: Node = null) -> void:
	if track_root:
		initialize(track_root)

func initialize(track_root: Node) -> bool:
	"""Initialize with a track scene root. Searches for Path3D node."""
	track_path = _find_track_spline(track_root)
	
	if not track_path or not track_path.curve:
		push_warning("TrackSplineHelper: Could not find valid track spline in scene")
		is_valid = false
		return false
	
	curve = track_path.curve
	total_length = curve.get_baked_length()
	
	_build_point_cache()
	
	magnetic = _find_magnetic(track_root)
	graph = _find_graph(track_root)
	if graph and not graph.has_branches():
		# v34: jumps on a track without a fork: no branch mapping, but the
		# baker, trainer and AI still need to know where the jumps are.
		if not graph.jumps.is_empty() and graph.is_valid():
			jump_graph = graph
			set_jump_spans(graph, -1)
		graph = null
	
	is_valid = true
	print("TrackSplineHelper: Initialized with spline '%s', length: %.1f units" % [track_path.name, total_length])
	return true

## v32: a helper on one specific lap spline (e.g. a TrackBranch route lap),
## for the AI and the cinematic rig. Plain closest-point queries on that curve:
## no branch mapping (graph stays null), because the curve IS the route.
static func for_path(path: Path3D, track_root: Node = null) -> TrackSplineHelper:
	var h := TrackSplineHelper.new()
	if path == null or path.curve == null:
		return h
	h.track_path = path
	h.curve = path.curve
	h.total_length = h.curve.get_baked_length()
	h._build_point_cache()
	if track_root:
		h.magnetic = h._find_magnetic(track_root)
	h.is_valid = true
	return h

func _find_graph(node: Node) -> TrackGraph:
	if node is TrackGraph:
		return node
	# The engine's own search, in the same order as a walk from here: a walk in
	# GDScript takes 2 to 4 ms on a track with a few thousand nodes.
	var found := node.find_children("*", "TrackGraph", true, false)
	return found[0] if not found.is_empty() else null

func _find_magnetic(node: Node) -> MagneticTrack:
	if node is MagneticTrack:
		return node
	var found := node.find_children("*", "MagneticTrack", true, false)
	return found[0] if not found.is_empty() else null

## v30: magnetic zone weight (0..1) at a spline offset (0-1). 0 on tracks
## without zones.
func zone_weight_at_offset(offset: float) -> float:
	if magnetic == null or not magnetic.is_valid():
		return 0.0
	offset = fmod(offset, 1.0)
	if offset < 0.0:
		offset += 1.0
	return magnetic.zone_at(offset * total_length)[0]

## v30: the "up" the AI should measure headings and turns about at `offset`:
## world UP outside magnetic zones (bit-identical to the pre-v30 XZ-plane
## maths: v.slide(UP) == v with y zeroed, cross.dot(UP) == cross.y), and the
## banked/rolled road up inside them.
func steering_up_at_offset(offset: float) -> Vector3:
	if zone_weight_at_offset(offset) > 0.0:
		return get_up_at_offset(offset, true).normalized()
	return Vector3.UP

func _find_track_spline(root: Node) -> Path3D:
	"""Search for Path3D node by known names, then by type."""
	# First, search by name
	for search_name in SPLINE_NODE_NAMES:
		var found := _find_node_by_name(root, search_name)
		if found and found is Path3D:
			return found as Path3D
	
	# Fallback: find any Path3D
	var any_path := _find_node_by_type(root, "Path3D")
	if any_path:
		return any_path as Path3D
	
	return null

func _find_node_by_name(node: Node, search_name: String) -> Node:
	if node.name == search_name:
		return node
	return node.find_child(search_name, true, false)

func _find_node_by_type(node: Node, type_name: String) -> Node:
	if node.get_class() == type_name:
		return node
	for child in node.get_children():
		var found := _find_node_by_type(child, type_name)
		if found:
			return found
	return null

func _build_point_cache() -> void:
	"""Pre-compute points along the spline for fast lookups."""
	cached_points = PackedVector3Array()
	cached_offsets = PackedFloat32Array()
	
	for i in range(CACHE_RESOLUTION):
		var offset := float(i) / float(CACHE_RESOLUTION - 1)
		var distance := offset * total_length
		var point := curve.sample_baked(distance)
		
		# Transform to world space
		point = track_path.global_transform * point
		
		cached_points.append(point)
		cached_offsets.append(offset)

# ============================================================================
# POSITION QUERIES
# ============================================================================

func world_to_spline_offset(world_position: Vector3) -> float:
	"""Convert a world position to a spline offset (0.0 - 1.0)."""
	if not is_valid:
		return 0.0
	var main: Array = _main_closest(world_position)
	if graph == null:
		return main[0]
	# v31: nearest of the main and branch centre lines; branch distance is
	# mapped onto main distance (TrackBranch).
	var loc := graph.locate(world_position, (main[0] as float) * total_length)
	return (loc.main_distance as float) / total_length

## Metres along the main spline of the point beside `world_position`, without the
## steps of about 15 m that world_to_spline_offset() moves in. For things that must
## move as smoothly as the ship; the AI is trained with the other one.
func smooth_distance(world_position: Vector3) -> float:
	var d := world_to_spline_offset(world_position) * total_length
	for i in 6:
		var here := spline_offset_to_world(d / total_length)
		var ahead := spline_offset_to_world((d + 1.0) / total_length) - spline_offset_to_world((d - 1.0) / total_length)
		var off := (world_position - here).dot(ahead.normalized())
		d += clampf(off, -10.0, 10.0)
		if absf(off) < 0.01:
			break
	return fposmod(d, total_length)

## [offset 0-1, squared distance] of the closest MainSpline point.
func _main_closest(world_position: Vector3) -> Array:
	# Find closest cached point
	var closest_idx := 0
	var closest_dist := INF
	
	for i in range(cached_points.size()):
		var dist := world_position.distance_squared_to(cached_points[i])
		if dist < closest_dist:
			closest_dist = dist
			closest_idx = i
	
	# Refine search around closest point
	var search_start := maxf(0.0, cached_offsets[closest_idx] - 0.02)
	var search_end := minf(1.0, cached_offsets[closest_idx] + 0.02)
	
	var best_offset := cached_offsets[closest_idx]
	var best_dist := closest_dist
	
	var steps := 20
	for i in range(steps):
		var offset := search_start + (search_end - search_start) * (float(i) / float(steps - 1))
		var point := spline_offset_to_world(offset)
		var dist := world_position.distance_squared_to(point)
		if dist < best_dist:
			best_dist = dist
			best_offset = offset
	
	return [best_offset, best_dist]

func spline_offset_to_world(offset: float) -> Vector3:
	"""Convert a spline offset (0.0 - 1.0) to world position."""
	if not is_valid:
		return Vector3.ZERO
	
	# Wrap offset to valid range
	offset = fmod(offset, 1.0)
	if offset < 0:
		offset += 1.0
	
	var distance := offset * total_length
	var local_point := curve.sample_baked(distance)
	return track_path.global_transform * local_point

func spline_offset_to_world_with_lateral(offset: float, lateral: float, apply_tilt: bool = false) -> Vector3:
	"""Get world position at spline offset with lateral offset from centerline.

	apply_tilt = true computes the lateral in the BANKED track frame (curve
	tilts applied), matching how CSGPolygon3D PATH_FOLLOW extrudes the track
	geometry. Default false preserves the legacy unbanked frame that existing
	recorded-lap data was captured in (recording and playback are
	self-consistent either way, but must use the SAME frame).
	The baked racing line pipeline always uses the tilted frame."""
	if not is_valid:
		return Vector3.ZERO
	
	var center := spline_offset_to_world(offset)
	var tangent := get_tangent_at_offset(offset)
	var up := get_up_at_offset(offset, apply_tilt)
	
	# Calculate right vector - perpendicular to forward, in the track plane
	# tangent.cross(up) gives RIGHT in Godot's coordinate system
	var right := tangent.cross(up).normalized()  # FIXED: was up.cross(tangent)
	
	return center + right * lateral

func get_tangent_at_offset(offset: float) -> Vector3:
	"""Get the forward direction at a spline offset."""
	if not is_valid:
		return Vector3.FORWARD
	
	# Sample two nearby points to get tangent
	var delta := 0.001
	var pos_before := spline_offset_to_world(offset - delta)
	var pos_after := spline_offset_to_world(offset + delta)
	
	return (pos_after - pos_before).normalized()

func get_up_at_offset(offset: float, apply_tilt: bool = false) -> Vector3:
	"""Get the up vector at a spline offset.

	apply_tilt = true includes the curve's per-point tilt (track banking) --
	this matches the actual extruded track geometry (CSGPolygon3D
	PATH_FOLLOW applies tilt). Default false is the legacy behavior:
	sample_baked_up_vector() does NOT apply tilt unless asked."""
	if not is_valid:
		return Vector3.UP
	
	offset = fmod(offset, 1.0)
	if offset < 0:
		offset += 1.0
	
	var distance := offset * total_length
	var up := curve.sample_baked_up_vector(distance, apply_tilt)
	
	# Transform to world space
	return track_path.global_transform.basis * up

# ============================================================================
# DISTANCE / LOOKAHEAD
# ============================================================================

func distance_to_offset(distance: float) -> float:
	"""Convert a distance in units to a spline offset delta."""
	if total_length <= 0:
		return 0.0
	return distance / total_length

func offset_to_distance(offset: float) -> float:
	"""Convert a spline offset to distance in units."""
	return offset * total_length

func get_lookahead_offset(current_offset: float, lookahead_distance: float) -> float:
	"""Get the spline offset that is lookahead_distance units ahead."""
	var delta := distance_to_offset(lookahead_distance)
	var target := current_offset + delta
	
	# Wrap around for closed tracks
	if target > 1.0:
		target -= 1.0
	
	return target

# ============================================================================
# CURVATURE ANALYSIS
# ============================================================================

func get_curvature_at_offset(offset: float, sample_distance: float = 20.0) -> float:
	"""
	Estimate track curvature at a given offset.
	Returns 0.0 for straight, higher values for tighter curves.
	Useful for AI speed estimation on tracks without recorded data.
	"""
	if not is_valid:
		return 0.0
	
	var delta := distance_to_offset(sample_distance)
	
	var pos_current := spline_offset_to_world(offset)
	var pos_ahead := spline_offset_to_world(offset + delta)
	var pos_further := spline_offset_to_world(offset + delta * 2.0)
	
	var dir1 := (pos_ahead - pos_current).normalized()
	var dir2 := (pos_further - pos_ahead).normalized()
	
	# v30: in a magnetic zone only the turn WITHIN the road plane is a corner;
	# a loop's vertical curvature needs no steering at all.
	if zone_weight_at_offset(offset) > 0.0:
		var up := get_up_at_offset(offset + delta, true).normalized()
		var f1 := dir1.slide(up)
		var f2 := dir2.slide(up)
		if f1.length_squared() < 1e-6 or f2.length_squared() < 1e-6:
			return 0.0
		dir1 = f1.normalized()
		dir2 = f2.normalized()
	
	# Dot product: 1.0 = straight, 0.0 = 90 degree turn, -1.0 = hairpin
	var dot := dir1.dot(dir2)
	
	# Convert to curvature value (0 = straight, ~2 = hairpin)
	return 1.0 - dot

func estimate_safe_speed(offset: float, max_speed: float, min_speed_ratio: float = 0.4) -> float:
	"""
	Estimate a safe speed based on upcoming track curvature.
	Used as fallback when no recorded data exists.
	"""
	var curvature := get_curvature_at_offset(offset)
	var min_speed := max_speed * min_speed_ratio
	
	# Map curvature to speed (adjust multiplier based on handling)
	var speed_factor: float = 1.0 - clamp(curvature * 2.5, 0.0, 1.0 - min_speed_ratio)
	
	return max_speed * speed_factor

# ============================================================================
# LATERAL OFFSET CALCULATION
# ============================================================================

func calculate_lateral_offset(world_position: Vector3, spline_offset: float, apply_tilt: bool = false) -> float:
	"""
	Calculate how far a position is from the track centerline.
	Negative = left of center, Positive = right of center.
	apply_tilt = true measures in the banked track frame (see
	spline_offset_to_world_with_lateral). Keep recording and playback on the
	same setting.
	"""
	if not is_valid:
		return 0.0
	
	var center := spline_offset_to_world(spline_offset)
	var tangent := get_tangent_at_offset(spline_offset)
	var up := get_up_at_offset(spline_offset, apply_tilt)
	var right := tangent.cross(up).normalized()  # FIXED: was up.cross(tangent)
	
	var to_position := world_position - center
	return to_position.dot(right)

# ============================================================================
# DEBUG
# ============================================================================

func get_debug_info() -> String:
	if not is_valid:
		return "TrackSplineHelper: Invalid (no spline found)"
	return "TrackSplineHelper: '%s', Length: %.1f, Points cached: %d" % [
		track_path.name, total_length, cached_points.size()
	]
