@tool
extends Resource
class_name BakedRacingLine

## Baked Racing Line
## Precomputed racing line + speed profile for one (track, ship profile) pair.
## Produced by AIRacingLineBaker, consumed by AILineFollower.
##
## Sample i corresponds to spline offset i / sample_count. Samples are uniform
## in spline offset and wrap around (closed track). All lateral offsets are in
## meters from the track centerline (positive = right, matching
## TrackSplineHelper.calculate_lateral_offset). All speeds are in
## velocity units per second and are DISTANCE-AWARE: the two-pass profile
## already encodes where braking must begin, so "speed at my current offset"
## is a complete instruction -- no separate corner-distance logic needed.

const CURRENT_BAKE_VERSION := 4

@export var bake_version: int = CURRENT_BAKE_VERSION

## Hash of the inputs (spline points, profile params, baker config) used to
## detect stale caches.
@export var source_hash: int = 0

@export var track_id: String = ""
@export var ship_id: String = ""
@export var track_length: float = 0.0
@export var sample_count: int = 0

## Optimized racing line: lateral offset from centerline per sample (meters).
@export var lateral_offsets: PackedFloat32Array = PackedFloat32Array()

## Target speed per sample (already includes braking/acceleration passes).
@export var target_speeds: PackedFloat32Array = PackedFloat32Array()

## True geometric curvature (1/m) of the optimized line per sample.
@export var curvatures: PackedFloat32Array = PackedFloat32Array()

## True when target_speeds came from AILineTrainer measuring the real ship
## against this line, rather than from the analytic model alone.
@export var is_trained: bool = false

## Best lap time the trainer actually achieved with this profile, in seconds.
@export var trained_lap_time: float = 0.0

## Iterations the trainer ran to reach it.
@export var trained_iterations: int = 0

## ShipProfile.handling_hash() of the profile this line was trained against.
## Empty on lines made before v17. AIShipController compares it at load and
## flags the line as stale if the ship's handling has changed since.
@export var profile_hash: String = ""

# ============================================================================
# PER-SAMPLE STYLE GAINS
# ============================================================================
#
# A strong driver does not use one technique for a whole lap. These arrays let
# the controller vary its behaviour around the track: the style search times
# several driving styles per track segment and splices the winner of each into
# these arrays.
#
# Empty arrays mean "no style data", and the controller keeps its own defaults.
# Values are ABSOLUTE parameter values, not multipliers, so a line authored by
# one version of the tool cannot be silently rescaled by another.

## AIControlDecider.max_corner_airbrake per sample.
@export var style_airbrake: PackedFloat32Array = PackedFloat32Array()

## AIControlDecider.corner_steer_reserve per sample.
@export var style_reserve: PackedFloat32Array = PackedFloat32Array()

## AILineFollower.baked_steer_lookahead_max per sample (meters).
@export var style_lookahead: PackedFloat32Array = PackedFloat32Array()

## AIControlDecider.steering_sensitivity per sample.
@export var style_sensitivity: PackedFloat32Array = PackedFloat32Array()

## Drive this line with the ship's exact lap position and only the per-sample
## lookahead. Lines from the corner search are tuned that way; older lines are
## tuned around the stepped position and the automatic lookahead cut, and get
## slower or touch walls without them.
@export var precise_tracking: bool = false

## Human-readable record of which style won which segment, for debugging.
@export var style_log: PackedStringArray = PackedStringArray()

func has_style_gains() -> bool:
	return style_airbrake.size() == sample_count and sample_count > 0

func get_style_airbrake_at(offset: float) -> float:
	return _interp(style_airbrake, offset)

func get_style_reserve_at(offset: float) -> float:
	return _interp(style_reserve, offset)

func get_style_lookahead_at(offset: float) -> float:
	return _interp(style_lookahead, offset)

func get_style_sensitivity_at(offset: float) -> float:
	return _interp(style_sensitivity, offset)

## Usable corridor per sample as BOUNDS IN SPLINE-FRAME LATERAL COORDINATES
## (min = leftmost allowed lateral, max = rightmost), ship clearance already
## subtracted. These are anchored to the MEASURED surface center, so they
## remain correct even when the physical geometry is offset from the spline
## (e.g. transforms on CSG geometry nodes). Kept for validation, debugging,
## and future per-pilot line variation.
@export var corridor_min: PackedFloat32Array = PackedFloat32Array()
@export var corridor_max: PackedFloat32Array = PackedFloat32Array()

# ============================================================================
# DRIVEN PATH
# ============================================================================
#
# The line is what the ship is told to aim at. The trained lines count on it
# sliding, so in corners the ship itself runs metres beside them, by the same
# amount every lap. Whoever plans to drive beside another ship has to start from
# the path, not from the line. Recorded by tools/dev/corner_search/driven.gd.

## Lateral of the ship on the trained line, per sample. Empty = not recorded.
@export var driven: PackedFloat32Array = PackedFloat32Array()
## The same for the slower levels: cornering limit (see eased()) -> path.
@export var driven_eased: Dictionary = {}

func get_driven_at(offset: float) -> float:
	return _interp(driven if driven.size() == sample_count else lateral_offsets, offset)

## The path on another line that runs beside this one.
func _driven_beside(laterals: PackedFloat32Array) -> PackedFloat32Array:
	var out := driven.duplicate()
	if out.size() == sample_count:
		for i in sample_count:
			out[i] += laterals[i] - lateral_offsets[i]
	return out

# ============================================================================
# ALTERNATE LINES
# ============================================================================
#
# Second ways through a braking zone, a pass-width beside the main line. Each
# is stored as differences from the main line over a range of samples and fades
# to zero at both ends, so a ship can switch outside the range without a step.

## First sample of each alternate's range.
@export var variant_starts: PackedInt32Array = PackedInt32Array()
## Braking zone each alternate belongs to (a zone may have one on each side).
@export var variant_zones: PackedInt32Array = PackedInt32Array()
## Side of the main line it runs on (+1 = right).
@export var variant_sides: PackedInt32Array = PackedInt32Array()
## Seconds it loses against the main line.
@export var variant_costs: PackedFloat32Array = PackedFloat32Array()
## Per alternate: lateral, speed, airbrake, reserve, lookahead and sensitivity
## differences, one block of samples after the other.
@export var variant_deltas: Array[PackedFloat32Array] = []

const VARIANT_CHANNELS := ["lateral_offsets", "target_speeds", "style_airbrake",
		"style_reserve", "style_lookahead", "style_sensitivity"]
var _variant_lines: Dictionary = {}   # index -> BakedRacingLine, built on first use

func variant_count() -> int:
	return variant_deltas.size()

## Lap position (0-1) where alternate `i` begins and ends.
func variant_range(i: int) -> Vector2:
	var length: int = variant_deltas[i].size() / VARIANT_CHANNELS.size()
	return Vector2(variant_starts[i], variant_starts[i] + length) / float(sample_count)

## The whole lap with alternate `i` in place of the main line.
func variant_line(i: int) -> BakedRacingLine:
	if _variant_lines.has(i):
		return _variant_lines[i]
	var line := BakedRacingLine.new()
	for key in ["track_id", "ship_id", "track_length", "sample_count", "curvatures", "is_trained",
			"profile_hash", "corridor_min", "corridor_max", "precise_tracking"]:
		line.set(key, get(key))
	var deltas := variant_deltas[i]
	var length: int = deltas.size() / VARIANT_CHANNELS.size()
	for c in VARIANT_CHANNELS.size():
		var values: PackedFloat32Array = get(VARIANT_CHANNELS[c]).duplicate()
		for k in length:
			values[(variant_starts[i] + k) % sample_count] += deltas[c * length + k]
		line.set(VARIANT_CHANNELS[c], values)
	line.driven = _driven_beside(line.lateral_offsets)
	_variant_lines[i] = line
	return line

# ============================================================================
# CAUTIOUS CORNERING (easier opponents)
# ============================================================================

## Bends where a cautious driver has to arrive slower than the grip limit says,
## because keeping off the walls tightens them: start (m), length (m), speed,
## one triple after the other. Found by tools/dev/corner_search/spots.py.
@export var careful_spots: PackedFloat32Array = PackedFloat32Array()

## Cornering limit this copy was made with (see eased()), 0 = as trained.
var corner_grip: float = 0.0

## Curvature is averaged over this many metres each way before it limits speed.
const EASE_SMOOTH := 24.0
## How hard a cautious driver slows for a bend, m/s^2.
const EASE_BRAKE := 25.0
## Metres it stays inside the corridor. The trained line counts on ships
## sliding wide at full speed; slower ones follow it exactly and clip walls.
const EASE_ROOM := 5.0
var _eased_lines: Dictionary = {}   # grip -> BakedRacingLine, shared by the field

## A copy of the line that takes bends at no more than `grip` m/s^2 of lateral
## acceleration and stays flat out on the straights, which is how people are
## slower than the trained line.
func eased(grip: float) -> BakedRacingLine:
	if _eased_lines.has(grip):
		return _eased_lines[grip]
	var line: BakedRacingLine = duplicate()
	_eased_lines[grip] = line
	line.corner_grip = grip
	line.target_speeds = _ease(target_speeds, grip)
	line.lateral_offsets = _keep_room(lateral_offsets)
	line.driven = driven_eased.get(grip, PackedFloat32Array())
	for i in line.variant_count():
		# From the trained speeds: the alternates store differences to those.
		line._variant_lines[i] = _eased_variant(i, grip)
		line._variant_lines[i].driven = line._driven_beside(line._variant_lines[i].lateral_offsets)
	return line

func _eased_variant(i: int, grip: float) -> BakedRacingLine:
	var line: BakedRacingLine = variant_line(i).duplicate()
	line.corner_grip = grip
	line.target_speeds = _ease(line.target_speeds, grip)
	line.lateral_offsets = _keep_room(line.lateral_offsets)
	return line

## The line, at least EASE_ROOM metres inside the corridor.
func _keep_room(laterals: PackedFloat32Array) -> PackedFloat32Array:
	var n := sample_count
	if corridor_min.size() != n or corridor_max.size() != n:
		return laterals
	var held := PackedFloat32Array()
	held.resize(n)
	for i in n:
		var middle := (corridor_min[i] + corridor_max[i]) * 0.5
		held[i] = clampf(laterals[i], minf(corridor_min[i] + EASE_ROOM, middle), maxf(corridor_max[i] - EASE_ROOM, middle))
	# Round off where the clamp starts and ends.
	var out := held.duplicate()
	for i in n:
		var total := 0.0
		for k in range(-4, 5):
			total += held[posmod(i + k, n)]
		out[i] = total / 9.0
	return out

func _ease(speeds: PackedFloat32Array, grip: float) -> PackedFloat32Array:
	var n := sample_count
	var out := speeds.duplicate()
	if curvatures.size() != n or track_length <= 0.0:
		return out
	var ds := track_length / n
	var reach := maxi(int(EASE_SMOOTH / ds), 1)
	var total := 0.0
	for k in range(-reach, reach + 1):
		total += curvatures[posmod(k, n)]
	for i in n:
		out[i] = minf(out[i], sqrt(grip / maxf(total / (2 * reach + 1), 0.0001)))
		total += curvatures[(i + reach + 1) % n] - curvatures[posmod(i - reach, n)]
	for s in range(0, careful_spots.size() - 2, 3):
		var first := int(careful_spots[s] / ds)
		for k in int(careful_spots[s + 1] / ds) + 1:
			var j := (first + k) % n
			out[j] = minf(out[j], careful_spots[s + 2])
	# Slow down before the bend, not in it. Twice round, so it also holds
	# across the start line.
	for j in range(2 * n - 1, -1, -1):
		var next: float = out[(j + 1) % n]
		out[j % n] = minf(out[j % n], sqrt(next * next + 2.0 * EASE_BRAKE * ds))
	return out

# ============================================================================
# VALIDITY
# ============================================================================

func is_usable() -> bool:
	return sample_count > 8 \
		and lateral_offsets.size() == sample_count \
		and target_speeds.size() == sample_count

# ============================================================================
# SAMPLING (wrap-around linear interpolation)
# ============================================================================

func _interp(arr: PackedFloat32Array, offset: float) -> float:
	if arr.is_empty() or sample_count <= 0:
		return 0.0
	offset = fposmod(offset, 1.0)
	var f := offset * float(sample_count)
	var i0 := int(floorf(f)) % sample_count
	var i1 := (i0 + 1) % sample_count
	var t := f - floorf(f)
	return lerpf(arr[i0], arr[i1], t)

func get_lateral_at(offset: float) -> float:
	return _interp(lateral_offsets, offset)

func get_speed_at(offset: float) -> float:
	return _interp(target_speeds, offset)

func get_curvature_at(offset: float) -> float:
	return _interp(curvatures, offset)

## Minimum profile speed over a window ahead of `offset`. The follower uses
## this so the controller leads the profile slightly (starts slowing a beat
## early) instead of chasing it sample-by-sample. Window is in meters.
func get_min_speed_ahead(offset: float, window_meters: float) -> float:
	if track_length <= 0.0 or sample_count <= 0 or target_speeds.is_empty():
		return get_speed_at(offset)
	var spacing := track_length / float(sample_count)
	var samples_ahead := clampi(int(ceil(window_meters / maxf(spacing, 0.1))), 1, sample_count)
	var start := int(floorf(fposmod(offset, 1.0) * float(sample_count)))
	var min_v := INF
	for k in range(samples_ahead + 1):
		min_v = minf(min_v, target_speeds[(start + k) % sample_count])
	return min_v

func get_debug_info() -> String:
	if not is_usable():
		return "BakedRacingLine: NOT USABLE"
	var min_v := INF
	var max_v := 0.0
	for v in target_speeds:
		min_v = minf(min_v, v)
		max_v = maxf(max_v, v)
	return "BakedRacingLine: %d samples, %.0fm, speeds %.0f-%.0f (%s / %s)" % [
		sample_count, track_length, min_v, max_v, track_id, ship_id
	]
