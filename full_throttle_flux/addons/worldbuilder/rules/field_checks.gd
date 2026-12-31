class_name FieldChecks
## Checks a recipe's baked field files (`fields/*.json`, G7, TDD 5 "Noise Lab as a field source")
## and loads their images, like EditChecks does for edits: every problem goes into the recipe's
## `errors` as "<file>: <key path>: <what's wrong>". A field's name is its file name (moisture.json
## -> "moisture"); rules filter on it like an analytic field and GroundFields.sample reads it.
##
## A field file:
##   generator   {backend: "noiselab", noise: "<Noise Lab noise name>", seed: whole, settings: {...}}:
##               what the field baker (tools/bake_fields, needs a window and the Noise Lab junction)
##               renders. The bake itself never reads this: it reads the image. Noise names and
##               settings are Noise Lab's own (its list of standalone noises), so they can't be checked here.
##               (G18) Or {backend: "image", source: "<file it came from>", found_min, found_max, tool}:
##               an image converted by tools/heightmaps/convert_heightmap.py (a heightmap), which
##               writes this block: the source's lowest and highest values, which the image's 0 and 1 are
##   size_px     the image's side in pixels (square, 16 to 4096), or (G18) [width, height]
##   m_per_px    metres per pixel on the ground; the image tiles every size_px * m_per_px metres
##   origin_m    optional [x, z]: where a pixel corner sits (default [0, 0])
##   units       "0-1", or "m" / "degrees" with range [low, high] (what 0 and 1 mean)
##   levels      optional [low, high]: v = clamp((v - low) / (high - low), 0, 1), after the image is
##               read (the baker normalises the noise to 0..1) and before the units range. Tuning
##               the levels needs no re-bake
##   edge        (G18) optional "wrap" (default: the image tiles) or "clamp" (outside the image its
##               outer pixels carry on: a heightmap that doesn't tile)
##   filter      (G18) optional "bilinear" (default) or "bicubic" (Catmull-Rom over 4 x 4 pixels:
##               smooth slopes when a heightmap is read at or below its pixel size)
##   image       the image file beside this one: raw R16 (".r16", little-endian unsigned 16-bit, row
##               after row, width * height values, no header), or (G18) raw R32 (".r32", little-endian
##               32-bit floats, 0..1 like R16, for heights needing finer steps). Hashed by its bytes
##               with the recipe. It may be another recipe's: "../../mountains/fields/terrain.r16"
##
## Derived fields (DerivedFields works them out from the finished heights, roads and edits): entries of
## recipe.json's `fields` with a "derived" kind instead of a noise. Rules (filters, density_by), layers,
## sample() and other derived fields read them by name; height terms can't (they come from the heights).
##   {"derived": "landform", "radius_m": 150}    height minus the mean height within radius_m, in metres
##                                               (a layer's term writes smoothstep_m): above 0 a ridge,
##                                               below 0 a hollow. Default radius 150
##   {"derived": "northness", "radius_m": 24}    1 where the hillside faces north (-z), -1 south, 0 on
##                                               flat ground. "eastness" the same for east (+x). The
##                                               hillside is the ground averaged over radius_m (default 24)
##   {"derived": "slope", "radius_m": 24}        that hillside's slope in degrees, without its bumps
##                                               (slope_degrees is the ground's own, from 2 m samples)
##   {"derived": "combine", "base": 0, "terms": [...]}   any fields mixed into one 0..1 value: base, then
##                                               the terms in order, exactly a layer weight's terms
##                                               (LayerChecks: of, smoothstep, invert, op, amount), clamped
##                                               to 0..1. `of` may be another derived field, another
##                                               combine too (no loops); not an influence (made later)
##   {"derived": "distance", "of": "meadow", "at": 0.5, "reach_m": 64}   metres from the line where another
##                                               field (a noise, image, mask or derived field) crosses `at`:
##                                               above 0 where the field is lower (outside a mask's blob),
##                                               below 0 where it's higher. Held at reach_m (default 64,
##                                               at most 400) either way. For an edge band, on either side
## radius_m is 16 to 400. Everything sits on an 8 m grid.
##
## A field the rules or height terms name but no file (or recipe.json field, or mask) defines fails validation.

const BACKENDS: Array[String] = ["noiselab", "image"]
const EDGES: Array[String] = ["wrap", "clamp"]
const FILTERS: Array[String] = ["bilinear", "bicubic"]
const UNITS: Array[String] = ["0-1", "m", "degrees"]
const MIN_SIDE := 16
const MAX_SIDE := 4096
const KEYS: Array[String] = ["generator", "size_px", "m_per_px", "origin_m", "units", "range", "levels", "edge",
		"filter", "image"]
## Derived kinds and the units of what they give ("" = none).
const DERIVED_UNITS := {"landform": "m", "northness": "", "eastness": "", "slope": "degrees", "combine": "", "distance": "m"}
const DERIVED_RADIUS_M := {"landform": 150.0, "northness": 24.0, "eastness": 24.0, "slope": 24.0}
const RESERVED: Array[String] = ["height", "slope_degrees"]


## Checks the field files (path -> parsed JSON) and fills `recipe.image_fields` (name -> FieldImage).
## `fields` are the recipe's analytic field names (an image field may not take one).
static func check(recipe: GroundRecipe, field_files: Dictionary, fields: Dictionary) -> void:
	var paths := field_files.keys()
	paths.sort()
	for path: String in paths:
		recipe._source = path
		var field_name := path.get_file().get_basename()
		var made := _field(recipe, field_files[path], path, field_name, fields)
		if made:
			recipe.image_fields[field_name] = made


## Checks the derived entries of recipe.json's `fields` and fills `recipe.derived` (name -> declaration
## with its radius_m filled in). `source` is recipe.json's path; `fields` every field a combine may read.
static func check_derived(r: GroundRecipe, source: String, fields: Dictionary, units: Dictionary) -> void:
	var entries: Variant = r.data.get("fields")
	if not entries is Dictionary:
		return
	var before := r.errors.size()
	var found := {}
	var known_units := units.duplicate()
	r._source = source
	for field_name: Variant in entries:
		var about: Variant = entries[field_name]
		if not about is Dictionary or not about.has("derived"):
			continue
		var path := "fields.%s" % field_name
		if not DERIVED_UNITS.has(about.derived):
			r._fail(path + ".derived", "unknown derived field %s (known: %s)" % [JSON.stringify(about.derived), ", ".join(DERIVED_UNITS.keys())])
			continue
		if field_name in RESERVED:
			r._fail(path, "'%s' is built in; pick another name" % field_name)
		known_units[field_name] = DERIVED_UNITS[about.derived]
		found[field_name] = about.duplicate()
	for field_name: String in found:
		var path := "fields.%s" % field_name
		var about: Dictionary = found[field_name]
		if about.derived == "distance":
			r._only_keys(about, path, ["derived", "of", "at", "reach_m"])
			if not about.get("of") is String or not fields.has(about.of):
				r._fail(path + ".of", "no field called %s (fields: %s)" % [JSON.stringify(about.get("of")), ", ".join(fields.keys())])
			r._number(about, "at", path)
			if not about.has("reach_m"):
				about.reach_m = 64.0
			elif r._number(about, "reach_m", path, 8.0) > 400.0:
				r._fail(path + ".reach_m", "at most 400 m")
			continue
		if about.derived != "combine":
			r._only_keys(about, path, ["derived", "radius_m"])
			if not about.has("radius_m"):
				about.radius_m = DERIVED_RADIUS_M[about.derived]
			elif r._number(about, "radius_m", path, 16.0) > 400.0:
				r._fail(path + ".radius_m", "at most 400 m")
			continue
		r._only_keys(about, path, ["derived", "base", "terms"])
		r._number(about, "base", path)
		if not about.get("terms") is Array or about.terms.is_empty():
			r._fail(path + ".terms", "required: a list of terms")
			continue
		for k in about.terms.size():
			var at := "%s.terms[%d]" % [path, k]
			var tags := {}
			LayerChecks._term(r, about.terms[k], at, fields, known_units, tags)
			if not tags.is_empty():
				r._fail(at + ".of", "a derived field can't read influence (it's made before anything is scattered)")
	if r.errors.size() == before and DerivedFields.order(found).size() < found.size():
		r._fail("fields", "derived fields read each other in a loop: %s" % ", ".join(found.keys().filter(
				func(each: String) -> bool: return not each in DerivedFields.order(found))))
	if r.errors.size() == before:
		r.derived = found


static func _field(r: GroundRecipe, field: Variant, path: String, field_name: String, fields: Dictionary) -> FieldImage:
	var before := r.errors.size()
	if not field is Dictionary:
		r._fail("", "a field file must be an object")
		return null
	if RegEx.create_from_string(EditChecks.NAME_SHAPE).search(field_name) == null:
		r._fail("", "the file name is the field's name: lowercase letters, digits, '_' and '.'")
	elif fields.has(field_name) or GroundRecipe.BUILT_IN.has(field_name) or field_name in RESERVED:
		r._fail("", "'%s' is already a field in recipe.json or built in; rename the file" % field_name)
	r._only_keys(field, "", KEYS)
	var generator: Variant = field.get("generator")
	if not generator is Dictionary:
		r._fail("generator", "required: {backend, noise, seed, settings} or {backend: \"image\", source}")
	elif generator.get("backend") == "image":
		r._only_keys(generator, "generator", ["backend", "source", "found_min", "found_max", "tool"])
		if not generator.get("source") is String or str(generator.get("source")) == "":
			r._fail("generator.source", "required: the file the image was converted from")
		for key: String in ["found_min", "found_max"]:
			if generator.has(key):
				r._number(generator, key, "generator")
	else:
		r._only_keys(generator, "generator", ["backend", "noise", "seed", "settings"])
		if not generator.get("backend") in BACKENDS:
			r._fail("generator.backend", "unknown backend %s (known: %s)" % [JSON.stringify(generator.get("backend")), ", ".join(BACKENDS)])
		if not generator.get("noise") is String or str(generator.get("noise")) == "":
			r._fail("generator.noise", "required: the noise's name")
		r._whole(generator, "seed", "generator")
		if generator.has("settings") and not generator.settings is Dictionary:
			r._fail("generator.settings", "must be an object")
	var w := 0
	var h := 0
	var sides: Variant = field.get("size_px")
	if sides is Array:
		if sides.size() != 2 or not GroundRecipe._is_finite_number(sides[0]) or not GroundRecipe._is_finite_number(sides[1]) or float(sides[0]) != floorf(float(sides[0])) or float(sides[1]) != floorf(float(sides[1])):
			r._fail("size_px", "must be a whole number or [width, height], two whole numbers")
		else:
			w = int(sides[0])
			h = int(sides[1])
	else:
		w = r._whole(field, "size_px", "")
		h = w
	if field.has("size_px") and (mini(w, h) < MIN_SIDE or maxi(w, h) > MAX_SIDE):
		r._fail("size_px", "each side must be %d to %d" % [MIN_SIDE, MAX_SIDE])
	if field.has("edge") and not field.edge in EDGES:
		r._fail("edge", "must be one of %s" % ", ".join(EDGES))
	if field.has("filter") and not field.filter in FILTERS:
		r._fail("filter", "must be one of %s" % ", ".join(FILTERS))
	r._number(field, "m_per_px", "", 0.001)
	if field.has("origin_m"):
		EditChecks._xz(r, field.origin_m, "origin_m")
	var units: Variant = field.get("units")
	if not units in UNITS:
		r._fail("units", "required: one of %s" % ", ".join(UNITS))
	elif units == "0-1":
		if field.has("range"):
			r._fail("range", "a 0-1 field has no range")
	else:
		r._pair(field, "range", "", true)
	if field.has("levels"):
		r._pair(field, "levels", "", true)
	var image_name: Variant = field.get("image")
	var bytes := PackedByteArray()
	var extension := str(image_name).get_extension().to_lower() if image_name is String else ""
	var per_px := 4 if extension == "r32" else 2
	if not extension in ["r16", "r32"]:
		r._fail("image", "required: the name of a raw R16 (.r16) or R32 (.r32) file beside this one")
	else:
		var file := path.get_base_dir().path_join(image_name).simplify_path()
		if not FileAccess.file_exists(file):
			r._fail("image", "no image at %s (bake it with tools/bake_fields, or convert a heightmap with tools/heightmaps; see the README)" % file)
		else:
			bytes = FileAccess.get_file_as_bytes(file)
			if mini(w, h) >= MIN_SIDE and bytes.size() != w * h * per_px:
				r._fail("image", "%s has %d bytes; %d x %d pixels of %s need %d" % [file, bytes.size(), w, h,
						extension.to_upper(), w * h * per_px])
	if r.errors.size() != before:
		return null
	var made := FieldImage.new()
	made.width = w
	made.height = h
	if per_px == 4:
		made.values = FieldImage.decode_r32(bytes)
		made.divisor = 1.0
		for k in [0, made.values.size() - 1, made.values.size() / 2]:
			if not is_finite(made.values[k]):
				r._fail("image", "%s holds values that aren't finite numbers" % image_name)
				return null
	else:
		made.values = FieldImage.decode_r16(bytes)
		made.divisor = 65535.0
	made.m_per_px = float(field.m_per_px)
	if field.has("origin_m"):
		made.origin = Vector2(field.origin_m[0], field.origin_m[1])
	made.wrap = field.get("edge", "wrap") == "wrap"
	made.clamp_outside = not made.wrap
	made.cubic = field.get("filter", "bilinear") == "bicubic"
	if field.has("levels"):
		made.leveled = true
		made.level_low = float(field.levels[0])
		made.level_high = float(field.levels[1])
	if units != "0-1":
		made.ranged = true
		made.range_low = float(field.range[0])
		made.range_high = float(field.range[1])
	return made
