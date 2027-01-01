class_name GroundEdits
extends RefCounted
## The recipe's hand edits as GroundFields reads them (G6, TDD 12; the file format is in EditChecks).
## Plain data, read-only once made, so bake threads may read it at once (each GroundFields thread copy
## has its own copy all the same, like the noises).
##
## Heights: stamps and splines change the height program's result, in file order, inside
## GroundFields.height_at. So the analytic height(), the baked grid, slope and every rule read the
## same edited ground (downward only: everything after the height stage sees them).
##   stamp flatten   h = lerp(h, target, w), w = 1 - smoothstep(radius, radius + falloff, d)
##   stamp raise     h += height_m * w
##   stamp crater    h -= height_m * (1 - (d / radius)^2) inside the radius, plus a low rim of
##                   0.2 * height_m * (1 - smoothstep(0, falloff, |d - radius|))
##   spline          h -= depth_m * w (carve) or += (raise), w = 1 - smoothstep(width/2, width/2 +
##                   falloff, distance to the curve), times smoothstep(road surface, road surface +
##                   road_fade_m, road distance) when road_fade_m is given
## The curve is a Catmull-Rom spline through the points, cut into pieces at most SEGMENT_M long.
## Distances to it are exact within EXACT_M (pieces kept in BUCKET_M squares); further away they read
## as EXACT_M. A second, smaller table keeps only the pieces within NEAR_M, for the height change
## and for filters that only ask about distances under NEAR_M (much faster near the curve).
##
## Masks: a grey image (0..1) sampled bilinearly between pixel centres, 0 outside the image
## (FieldImage, the same sampler as G7's baked field images, without wrapping).
## `excluded(xz)` is true where any mask with exclude_scatter_above is above it (RuleEngine's hard
## filter: masks beat fields).

const EXACT_M := 64.0
const BUCKET_M := 32.0
const SEGMENT_M := 4.0
const NEAR_M := 12.0

enum { FLATTEN, RAISE, CRATER, SPLINE }


class Edit:
	var kind: int
	var rect: Rect2            ## Nothing changes outside it.
	var centre: Vector2
	var radius: float
	var falloff: float
	var height: float          ## flatten: the target; raise: metres; crater: depth.
	var spline: Spline


class Spline:
	var tag: StringName
	var points := PackedVector2Array()   ## The tessellated curve.
	var buckets: Dictionary = {}         ## Vector2i -> PackedInt32Array of segment starts within EXACT_M.
	var near: Dictionary = {}            ## The same within NEAR_M.
	var half: float
	var falloff: float
	var change: float                    ## Signed metres: negative carves.
	var road_fade: float = 0.0

	## Metres to the curve, exact up to EXACT_M, EXACT_M beyond; with `close`, exact up to NEAR_M and
	## NEAR_M beyond.
	func distance(p: Vector2, close: bool = false) -> float:
		var table := near if close else buckets
		var list: PackedInt32Array = table.get(Vector2i((p / BUCKET_M).floor()), PackedInt32Array())
		var cap := NEAR_M if close else EXACT_M
		var least := cap * cap
		for i in list:
			least = minf(least, p.distance_squared_to(Geometry2D.get_closest_point_to_segment(p, points[i], points[i + 1])))
		return sqrt(least)


## A mask image (FieldImage without wrapping: 0 outside, L8 values / 255).
class Mask extends FieldImage:
	var exclude_above: float = INF


var edits: Array[Edit] = []
var masks: Dictionary = {}          ## StringName -> Mask
var excluding: Array[Mask] = []     ## Masks with exclude_scatter_above.
var splines_by_tag: Dictionary = {} ## StringName -> Array[Spline]
var road_surface: float = 0.0


## The recipe's edits. `fields` gives the height program, for a flatten stamp without height_m (its
## target is the ground at its centre before it, earlier edits included).
static func make(recipe: GroundRecipe, fields: GroundFields) -> GroundEdits:
	var made := GroundEdits.new()
	made.road_surface = float(recipe.data.paint.road_half_width_m)
	for data in recipe.height_edits:
		var edit := Edit.new()
		if data.kind == "stamp":
			edit.kind = {"flatten": FLATTEN, "raise": RAISE, "crater": CRATER}[data.shape]
			edit.centre = Vector2(data.centre_m[0], data.centre_m[1])
			edit.radius = float(data.radius_m)
			edit.falloff = float(data.falloff_m)
			var reach := edit.radius + edit.falloff
			edit.rect = Rect2(edit.centre - Vector2.ONE * reach, Vector2.ONE * reach * 2.0)
			if data.has("height_m"):
				edit.height = float(data.height_m)
			else:
				var c := edit.centre
				var road := fields.road_distance_at(c.x, c.y)
				edit.height = made.apply(c.x, c.y, road, fields.program_height(c.x, c.y, road))
		else:
			edit.kind = SPLINE
			edit.spline = _make_spline(data)
			var points := edit.spline.points
			var bounds := Rect2(points[0], Vector2.ZERO)
			for p in points:
				bounds = bounds.expand(p)
			edit.rect = bounds.grow(edit.spline.half + edit.spline.falloff)
			var tag := edit.spline.tag
			if not made.splines_by_tag.has(tag):
				made.splines_by_tag[tag] = []
			made.splines_by_tag[tag].append(edit.spline)
		made.edits.append(edit)
	var names := recipe.masks.keys()
	names.sort()
	for mask_name: String in names:
		var data: Dictionary = recipe.masks[mask_name]
		var mask := Mask.new()
		mask.width = data.width
		mask.height = data.height
		mask.values = FieldImage.from_bytes(data.values)
		mask.divisor = 255.0
		mask.m_per_px = data.m_per_px
		mask.origin = data.origin
		mask.exclude_above = data.exclude_above
		made.masks[StringName(mask_name)] = mask
		if mask.exclude_above != INF:
			made.excluding.append(mask)
	return made


## A copy with its own objects, for one bake thread (the arrays are copied on write, so it's cheap).
func copy() -> GroundEdits:
	var other := GroundEdits.new()
	other.road_surface = road_surface
	for edit in edits:
		var e := Edit.new()
		e.kind = edit.kind
		e.rect = edit.rect
		e.centre = edit.centre
		e.radius = edit.radius
		e.falloff = edit.falloff
		e.height = edit.height
		if edit.spline:
			var s := Spline.new()
			s.tag = edit.spline.tag
			s.points = edit.spline.points.duplicate()
			s.buckets = edit.spline.buckets.duplicate(true)
			s.near = edit.spline.near.duplicate(true)
			s.half = edit.spline.half
			s.falloff = edit.spline.falloff
			s.change = edit.spline.change
			s.road_fade = edit.spline.road_fade
			e.spline = s
			if not other.splines_by_tag.has(s.tag):
				other.splines_by_tag[s.tag] = []
			other.splines_by_tag[s.tag].append(s)
		other.edits.append(e)
	for mask_name: StringName in masks:
		var m: Mask = masks[mask_name]
		var c := Mask.new()
		c.width = m.width
		c.height = m.height
		c.values = m.values
		c.divisor = m.divisor
		c.m_per_px = m.m_per_px
		c.origin = m.origin
		c.exclude_above = m.exclude_above
		other.masks[mask_name] = c
		if c.exclude_above != INF:
			other.excluding.append(c)
	return other


func changes_heights() -> bool:
	return not edits.is_empty()


## The height `h` (the program's, at x, z with road distance `road`) after every height edit.
func apply(x: float, z: float, road: float, h: float) -> float:
	var p := Vector2(x, z)
	for edit in edits:
		if not edit.rect.has_point(p):
			continue
		match edit.kind:
			FLATTEN:
				var w := 1.0 - smoothstep(edit.radius, edit.radius + edit.falloff, p.distance_to(edit.centre))
				h = lerpf(h, edit.height, w)
			RAISE:
				h += edit.height * (1.0 - smoothstep(edit.radius, edit.radius + edit.falloff, p.distance_to(edit.centre)))
			CRATER:
				var d := p.distance_to(edit.centre)
				if d < edit.radius:
					var t := d / edit.radius
					h -= edit.height * (1.0 - t * t)
				if edit.falloff > 0.0:
					h += 0.2 * edit.height * (1.0 - smoothstep(0.0, edit.falloff, absf(d - edit.radius)))
			SPLINE:
				var s := edit.spline
				var w := 1.0 - smoothstep(s.half, s.half + s.falloff, s.distance(p, true))
				if w > 0.0 and s.road_fade > 0.0:
					w *= smoothstep(road_surface, road_surface + s.road_fade, road)
				h += s.change * w
	return h


## Metres to the nearest spline with `tag` (EXACT_M or more reads as EXACT_M); EXACT_M if none.
## `upto`: the caller only needs to know distances below it (a filter's high end); under NEAR_M the
## near table answers, and anything at or past NEAR_M reads as NEAR_M (still above `upto`).
func spline_distance(tag: StringName, p: Vector2, upto: float = INF) -> float:
	var close := upto < NEAR_M
	var least := NEAR_M if close else EXACT_M
	for s: Spline in splines_by_tag.get(tag, []):
		least = minf(least, s.distance(p, close))
	return least


## Whether any spline with `tag` comes within EXACT_M of `rect` (else its distance is EXACT_M all over).
func spline_near(tag: StringName, rect: Rect2) -> bool:
	var low := Vector2i((rect.position / BUCKET_M).floor())
	var high := Vector2i((rect.end / BUCKET_M).floor())
	for s: Spline in splines_by_tag.get(tag, []):
		for bz in range(low.y, high.y + 1):
			for bx in range(low.x, high.x + 1):
				if s.buckets.has(Vector2i(bx, bz)):
					return true
	return false


func has_mask(mask_name: StringName) -> bool:
	return masks.has(mask_name)


func mask(mask_name: StringName, p: Vector2) -> float:
	return (masks[mask_name] as Mask).sample(p)


## Whether a mask keeps all scatter off this point.
func excluded(p: Vector2) -> bool:
	for m in excluding:
		if m.sample(p) > m.exclude_above:
			return true
	return false


static func _make_spline(data: Dictionary) -> Spline:
	var s := Spline.new()
	s.tag = StringName(data.tag)
	s.half = float(data.width_m) * 0.5
	s.falloff = float(data.falloff_m)
	s.change = -float(data.depth_m) if data.profile == "carve" else float(data.depth_m)
	s.road_fade = float(data.get("road_fade_m", 0.0))
	var given := PackedVector2Array()
	for each: Array in data.points_m:
		given.append(Vector2(each[0], each[1]))
	s.points = tessellate(given)
	for i in s.points.size() - 1:
		var a := s.points[i]
		var b := s.points[i + 1]
		var low := Vector2i(((a.min(b) - Vector2.ONE * EXACT_M) / BUCKET_M).floor())
		var high := Vector2i(((a.max(b) + Vector2.ONE * EXACT_M) / BUCKET_M).floor())
		for bz in range(low.y, high.y + 1):
			for bx in range(low.x, high.x + 1):
				var key := Vector2i(bx, bz)
				# Only buckets the segment really comes within EXACT_M of.
				var square := Rect2(Vector2(key) * BUCKET_M, Vector2.ONE * BUCKET_M)
				var gap := _segment_to_rect(a, b, square)
				if gap > EXACT_M:
					continue
				if not s.buckets.has(key):
					s.buckets[key] = PackedInt32Array()
				s.buckets[key].append(i)
				if gap <= NEAR_M:
					if not s.near.has(key):
						s.near[key] = PackedInt32Array()
					s.near[key].append(i)
	return s


## A Catmull-Rom curve through the points (the ends repeated), in pieces at most SEGMENT_M long.
static func tessellate(given: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array([given[0]])
	for i in given.size() - 1:
		var p0 := given[maxi(i - 1, 0)]
		var p1 := given[i]
		var p2 := given[i + 1]
		var p3 := given[mini(i + 2, given.size() - 1)]
		var steps := maxi(1, ceili(p1.distance_to(p2) * 1.2 / SEGMENT_M))
		for k in range(1, steps + 1):
			var t := float(k) / steps
			var t2 := t * t
			var t3 := t2 * t
			out.append(0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
					+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3))
	return out


## The shortest distance between a segment and a rectangle (0 if they touch).
static func _segment_to_rect(a: Vector2, b: Vector2, r: Rect2) -> float:
	if r.has_point(a) or r.has_point(b):
		return 0.0
	var corners := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	var least := INF
	for k in 4:
		var c: Vector2 = corners[k]
		var d: Vector2 = corners[(k + 1) % 4]
		if Geometry2D.segment_intersects_segment(a, b, c, d) != null:
			return 0.0
		least = minf(least, a.distance_to(Geometry2D.get_closest_point_to_segment(a, c, d)))
		least = minf(least, b.distance_to(Geometry2D.get_closest_point_to_segment(b, c, d)))
		least = minf(least, c.distance_to(Geometry2D.get_closest_point_to_segment(c, a, b)))
	return least
