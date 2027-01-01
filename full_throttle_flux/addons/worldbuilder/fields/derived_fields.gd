class_name DerivedFields
## Fields worked out from the ground itself: where a point sits in the land (hollow or ridge), which
## way its hillside faces and how steep that hillside is, and mixes of any fields into one 0..1 value.
## The format is in FieldChecks' header ("Derived fields"). GroundFields makes them once, right after
## its roads and hand edits, and keeps each as a FieldImage: rules, density curves, layers and gameplay
## then read them like any baked image field, and every thread copy shares the numbers.
##
## All of them live on one grid GRID_M apart, read bilinearly. The heights come from
## GroundFields.height (program plus hand edits) at the grid points, never from the baked map, so the
## values are the same in a bake, a partial remake and at play time, whatever the thread count.
## The grid reaches past the map's edge by the largest radius, so averages near the edge see the ground
## the height program gives there, not a cut-off one.
##
##   mean height   h averaged over radius_m: two box averages, each half the radius to either side, in x
##                 and in z, so near ground counts most and nothing beyond the radius counts at all
##   landform      h - mean height, metres: above 0 a ridge or knoll, below 0 a hollow or valley floor
##   slope         the mean height's slope in degrees (the hillside's, without its bumps)
##   northness     the mean height's downhill direction: 1 faces north (-z), -1 south; eastness the same
##                 for east (+x). Both fade to 0 as the hillside flattens (times smoothstep(0,
##                 FACING_DEGREES, slope)): flat ground faces nowhere
##   distance      metres to the line where another field crosses `at`, read at the grid points and joined
##                 up by straight pieces across each square: good to about a metre, for lines that don't
##                 wiggle within GRID_M. Above 0 where the field is lower than `at`, below 0 where higher
##   combine       base, then each term added or multiplied in order, as a layer's weight; kept in 0..1

## Metres between grid points.
const GRID_M := 8.0
## A hillside this steep (degrees) has its full aspect.
const FACING_DEGREES := 5.0


## The fields `data` (name -> declaration) asks for, as name -> FieldImage. `fields` must already have
## its height program, roads and edits; combine terms read it, and each field made so far is put into
## `into` (GroundFields' own images) as soon as it's ready, so later ones can read it.
static func make(data: Dictionary, fields: GroundFields, into: Dictionary[StringName, FieldImage]) -> void:
	var reach := 0.0
	for field_name: String in data:
		reach = maxf(reach, float(data[field_name].get("radius_m", 0.0)))
	var inner := ceili(fields.size / GRID_M) + 1          # points across the map
	var margin := ceili(reach / GRID_M) + 2               # points beyond each edge
	var side := inner + margin * 2
	var low := -fields.size * 0.5 - margin * GRID_M       # the first point
	var heights := PackedFloat64Array()
	if reach > 0.0:
		heights.resize(side * side)
		for j in side:
			for i in side:
				heights[j * side + i] = fields.height(Vector2(low + i * GRID_M, low + j * GRID_M))
	var means := {}   # half width in points -> mean heights
	for field_name in order(data):
		var about: Dictionary = data[field_name]
		var values := PackedFloat32Array()
		values.resize(inner * inner)
		if about.derived == "distance":
			values = _distance(about, fields, inner, low + margin * GRID_M)
		elif about.derived == "combine":
			var start := low + margin * GRID_M
			var terms := _terms(about)
			for j in inner:
				for i in inner:
					values[j * inner + i] = _combine(float(about.base), terms, fields, Vector2(start + i * GRID_M, start + j * GRID_M))
		else:
			var half := maxi(1, roundi(float(about.radius_m) * 0.5 / GRID_M))
			if not means.has(half):
				means[half] = _mean(heights, side, half)
			var mean: PackedFloat64Array = means[half]
			for j in inner:
				for i in inner:
					var at := (j + margin) * side + i + margin
					values[j * inner + i] = heights[at] - mean[at] if about.derived == "landform" \
							else _facing(mean, at, side, about.derived)
		into[StringName(field_name)] = _image(values, fields.size)


## The grids a bake saved (StreamedMap.derived: name -> values) as images into `into`. False, and nothing
## done, if they aren't all there or aren't this map's size.
static func from_saved(saved: Dictionary, data: Dictionary, size: float, into: Dictionary[StringName, FieldImage]) -> bool:
	var inner := ceili(size / GRID_M) + 1
	for field_name: String in data:
		if not saved.has(field_name) or saved[field_name].size() != inner * inner:
			return false
	for field_name: String in data:
		into[StringName(field_name)] = _image(saved[field_name], size)
	return true


static func _image(values: PackedFloat32Array, size: float) -> FieldImage:
	var image := FieldImage.new()
	image.width = ceili(size / GRID_M) + 1
	image.height = image.width
	image.values = values
	image.m_per_px = GRID_M
	image.origin = Vector2.ONE * (-size * 0.5 - 0.5 * GRID_M)   # pixel centres on the points
	image.clamp_outside = true
	return image


## The fields' names, each after the derived fields it reads (ties by name). Assumes no loops
## (FieldChecks refuses them; a field in one would be left out).
static func order(data: Dictionary) -> PackedStringArray:
	var left := data.keys()
	left.sort()
	var made := PackedStringArray()
	while not left.is_empty():
		var before := left.size()
		for field_name: String in left:
			if reads(data[field_name]).all(func(each: String) -> bool: return not data.has(each) or each in made):
				made.append(field_name)
				left.erase(field_name)
				break
		if left.size() == before:
			break
	return made


## The field names a declaration's terms read.
static func reads(about: Dictionary) -> Array:
	var found := [about.of] if about.get("of") is String else []
	for term: Variant in about.get("terms", []):
		if term is Dictionary and term.get("of") is String:
			found.append(term.of)
	return found


## Slope, northness or eastness of the mean heights at point `at`.
static func _facing(mean: PackedFloat64Array, at: int, side: int, what: String) -> float:
	var dx := (mean[at + 1] - mean[at - 1]) / (2.0 * GRID_M)
	var dz := (mean[at + side] - mean[at - side]) / (2.0 * GRID_M)
	var steep := sqrt(dx * dx + dz * dz)
	var degrees := rad_to_deg(atan(steep))
	if what == "slope":
		return degrees
	if steep < 1e-9:
		return 0.0
	# Downhill is (-dx, -dz); north is -z.
	return (dz if what == "northness" else -dx) / steep * smoothstep(0.0, FACING_DEGREES, degrees)


## Two box averages (2 * half + 1 points) along x, then two along z. Points off the grid repeat its edge.
static func _mean(heights: PackedFloat64Array, side: int, half: int) -> PackedFloat64Array:
	var out := heights.duplicate()
	for step: int in [1, 1, side, side]:
		var along := side if step == 1 else 1   # from one line to the next
		var line := PackedFloat64Array()
		line.resize(side)
		for l in side:
			var start := l * along
			for k in side:
				line[k] = out[start + k * step]
			var total := 0.0
			for k in range(-half, half + 1):
				total += line[clampi(k, 0, side - 1)]
			for k in side:
				out[start + k * step] = total / (2 * half + 1)
				total += line[mini(k + half + 1, side - 1)] - line[maxi(k - half, 0)]
	return out


static func _distance(about: Dictionary, fields: GroundFields, inner: int, start: float) -> PackedFloat32Array:
	var source := StringName(about.of)
	var reach := float(about.reach_m) / GRID_M   # everything below is in grid steps
	var over := PackedFloat64Array()
	over.resize(inner * inner)
	for j in inner:
		for i in inner:
			over[j * inner + i] = fields.sample(source, Vector2(start + i * GRID_M, start + j * GRID_M)) - float(about.at)
	var least := PackedFloat32Array()   # squared
	least.resize(inner * inner)
	least.fill(reach * reach)
	for j in inner - 1:
		for i in inner - 1:
			# Where the line cuts this square's sides, in order round it: 0, 2 or 4 points, joined in pairs.
			var cuts := PackedVector2Array()
			var corners: Array[Vector2i] = [Vector2i(i, j), Vector2i(i + 1, j), Vector2i(i + 1, j + 1), Vector2i(i, j + 1)]
			for k in 4:
				var a := corners[k]
				var b := corners[(k + 1) % 4]
				var va := over[a.y * inner + a.x]
				var vb := over[b.y * inner + b.x]
				if (va >= 0.0) != (vb >= 0.0):
					cuts.append(Vector2(a).lerp(Vector2(b), va / (va - vb)))
			for k in range(0, cuts.size(), 2):
				for y in range(maxi(floori(j - reach), 0), mini(ceili(j + 1 + reach), inner - 1) + 1):
					for x in range(maxi(floori(i - reach), 0), mini(ceili(i + 1 + reach), inner - 1) + 1):
						var p := Vector2(x, y)
						var d := p.distance_squared_to(Geometry2D.get_closest_point_to_segment(p, cuts[k], cuts[k + 1]))
						if d < least[y * inner + x]:
							least[y * inner + x] = d
	for k in least.size():
		least[k] = sqrt(least[k]) * GRID_M * (-1.0 if over[k] >= 0.0 else 1.0)
	return least


## A combine's terms as [source, spline tag, stepped, from, to, invert, add, amount].
static func _terms(about: Dictionary) -> Array[Array]:
	var terms: Array[Array] = []
	for term: Dictionary in about.terms:
		var step: Variant = term.get("smoothstep", term.get("smoothstep_m", term.get("smoothstep_degrees")))
		var spline: String = term.of.spline_distance if term.of is Dictionary else ""
		terms.append([StringName(term.of) if spline == "" else &"", StringName(spline), step != null,
				float(step[0]) if step != null else 0.0, float(step[1]) if step != null else 0.0,
				term.get("invert", false), term.op == "add", float(term.get("amount", 1.0))])
	return terms


static func _combine(base: float, terms: Array[Array], fields: GroundFields, xz: Vector2) -> float:
	var v := base
	for term in terms:
		var s := fields.sample(term[0], xz) if term[1] == &"" else fields.spline_distance(term[1], xz)
		if term[2]:
			s = smoothstep(term[3], term[4], s)
		if term[5]:
			s = 1.0 - s
		if term[6]:
			v += term[7] * s
		else:
			v *= s
	return clampf(v, 0.0, 1.0)
