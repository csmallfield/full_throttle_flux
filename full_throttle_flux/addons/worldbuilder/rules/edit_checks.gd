class_name EditChecks
## Checks a recipe's hand edits (`edits/*.json`, TDD 12) before anything bakes, like RuleChecks does
## for rules: every problem goes into the recipe's `errors` as "<file>: <key path>: <what's wrong>".
## Edits are data on top of the procedural result; every rebuild applies them again, each at its stage.
##
## One edit per file, `kind` says which (files are applied in file-name order):
##   stamp   (heights, after the height program)  shape: "flatten" | "raise" | "crater";
##           centre_m [x, z]; radius_m (full effect inside); falloff_m (blend outside it);
##           height_m: flatten = the absolute height to flatten to (optional: without it, the ground's
##           height at the centre before this stamp); raise = metres added (negative lowers);
##           crater = the bowl's depth (required for raise and crater)
##   spline  (heights, after the height program; and a distance field for rules)  profile: "carve"
##           (lowers) | "raise" (a ridge); tag (the name rules read its distance by); points_m
##           [[x, z], ...] at least 2 (a smooth curve through them); width_m (full depth across);
##           depth_m (metres lowered or raised); falloff_m (the banks, beyond half the width);
##           road_fade_m (optional: the change fades out this far from the road surface, so a road
##           crossing it stays level)
##   mask    (any stage that names it)  name (a field name rules can filter on, GroundFields.sample);
##           image (a PNG beside this file, read as grey 0..1); m_per_px; origin_m [x, z] (the world
##           position of the image's top-left corner; columns go +x, rows +z); meaning (optional
##           text); exclude_scatter_above (optional 0..1: no rule places anything where the mask is
##           above this; masks beat fields)
##   pins    (scatter, right after the rule that made the ID)  pins: a list of
##           {id: "g_<rule>_<16 hex>", and exactly one of: move {to_m [x, z], turn_degrees, scale}
##           (any of them), delete: true, replace: "<asset>"}
##           or {add: "<name>", rule, asset, at_m [x, z], turn_degrees, scale}: a hand-placed
##           instance with ID p_<name>, filed as one of `rule`'s records (so its dependents see it)
##   water_line, water_area, water_spring, water_dry   (before the water solve) WaterEditChecks has their format
## A pin on an ID its rule no longer makes is an orphan: reported by the bake, never dropped silently
## (RuleEngine.orphans). Validation can't know which IDs exist; it checks their shape and rule.

const WaterEditChecks := preload("res://addons/worldbuilder/rules/water_edit_checks.gd")
const KINDS: Array[String] = ["stamp", "spline", "mask", "pins", "water_line", "water_area", "water_spring", "water_dry"]
const STAMP_SHAPES: Array[String] = ["flatten", "raise", "crater"]
const SPLINE_PROFILES: Array[String] = ["carve", "raise"]
const MAX_MASK_SIDE := 4096
const ID_SHAPE := "^g_([a-z0-9_.]+)_([0-9a-f]{16})$"
const NAME_SHAPE := "^[a-z0-9_.]+$"


## Checks the stamp, spline and mask files (path -> parsed JSON) and fills `recipe.height_edits`
## (stamps and splines, file order), `recipe.masks` and `recipe.spline_tags`. `fields` are the
## recipe's field names (a mask may not take one). Pins wait for check_pins (they need the rules).
static func check(recipe: GroundRecipe, edit_files: Dictionary, fields: Dictionary) -> void:
	var paths := edit_files.keys()
	paths.sort()
	for path: String in paths:
		recipe._source = path
		var edit: Variant = edit_files[path]
		if not edit is Dictionary:
			recipe._fail("", "an edit must be an object")
			continue
		var kind: Variant = edit.get("kind")
		if not kind in KINDS:
			recipe._fail("kind", "unknown edit kind %s (known: %s)" % [JSON.stringify(kind), ", ".join(KINDS)])
			continue
		match kind:
			"stamp":
				if _stamp(recipe, edit):
					recipe.height_edits.append(edit.merged({"file": path}))
			"spline":
				if _spline(recipe, edit):
					recipe.height_edits.append(edit.merged({"file": path}))
					if not edit.tag in recipe.spline_tags:
						recipe.spline_tags.append(edit.tag)
			"mask":
				_mask(recipe, edit, path, fields)
			_ when kind in WaterEditChecks.KINDS:
				WaterEditChecks.check(recipe, edit, path)
	recipe.spline_tags.sort()


## Checks the pins files against the valid rules and assets, and fills `recipe.pins` (file order,
## each pin with its "file").
static func check_pins(recipe: GroundRecipe, edit_files: Dictionary) -> void:
	var rule_ids := {}
	for rule in recipe.rules:
		rule_ids[rule.id] = true
	var id_shape := RegEx.create_from_string(ID_SHAPE)
	var name_shape := RegEx.create_from_string(NAME_SHAPE)
	var seen := {}
	var paths := edit_files.keys()
	paths.sort()
	for path: String in paths:
		var edit: Variant = edit_files[path]
		if not edit is Dictionary or edit.get("kind") != "pins":
			continue
		recipe._source = path
		recipe._only_keys(edit, "", ["kind", "pins"])
		var pins: Variant = edit.get("pins")
		if not pins is Array or pins.is_empty():
			recipe._fail("pins", "required: a list of pins")
			continue
		for i in pins.size():
			var pin: Variant = pins[i]
			var at := "pins[%d]" % i
			var before := recipe.errors.size()
			if not pin is Dictionary:
				recipe._fail(at, "a pin must be an object")
				continue
			var id := ""
			if pin.has("add"):
				recipe._only_keys(pin, at, ["add", "rule", "asset", "at_m", "turn_degrees", "scale"])
				if not pin.add is String or name_shape.search(pin.add) == null:
					recipe._fail(at + ".add", "the new instance's name: lowercase letters, digits, '_' and '.' (its ID is p_<name>)")
				else:
					id = "p_" + pin.add
				if not pin.get("rule") in rule_ids:
					recipe._fail(at + ".rule", "no rule called %s (rules: %s)" % [JSON.stringify(pin.get("rule")), ", ".join(rule_ids.keys())])
				_asset_name(recipe, pin.get("asset"), at + ".asset")
				_xz(recipe, pin.get("at_m"), at + ".at_m", true)
				recipe._number(pin, "turn_degrees", at)
				recipe._number(pin, "scale", at, 0.001)
			else:
				recipe._only_keys(pin, at, ["id", "move", "delete", "replace"])
				var found: RegExMatch = id_shape.search(str(pin.get("id", ""))) if pin.get("id") is String else null
				if found == null:
					recipe._fail(at + ".id", "a generated ID looks like g_<rule>_<16 hex digits>, not %s" % JSON.stringify(pin.get("id")))
				else:
					id = pin.id
					if not rule_ids.has(found.get_string(1)):
						recipe._fail(at + ".id", "no rule called '%s' makes this ID (rules: %s)" % [found.get_string(1), ", ".join(rule_ids.keys())])
				var actions: Array = ["move", "delete", "replace"].filter(func(k: String) -> bool: return pin.has(k))
				if actions.size() != 1:
					recipe._fail(at, "give exactly one of move {to_m, turn_degrees, scale}, delete: true, replace: \"<asset>\"")
				elif pin.has("move"):
					var move: Variant = pin.move
					if not move is Dictionary or move.is_empty():
						recipe._fail(at + ".move", "required: {to_m: [x, z], turn_degrees, scale}, any of them")
					else:
						recipe._only_keys(move, at + ".move", ["to_m", "turn_degrees", "scale"])
						if move.has("to_m"):
							_xz(recipe, move.to_m, at + ".move.to_m", true)
						if move.has("turn_degrees"):
							recipe._number(move, "turn_degrees", at + ".move")
						if move.has("scale"):
							recipe._number(move, "scale", at + ".move", 0.001)
				elif pin.has("delete"):
					if pin.delete != true:
						recipe._fail(at + ".delete", "write delete: true")
				else:
					_asset_name(recipe, pin.replace, at + ".replace")
			if id != "":
				if seen.has(id):
					recipe._fail(at, "%s is already pinned in %s" % [id, seen[id]])
				else:
					seen[id] = path
			if recipe.errors.size() == before:
				recipe.pins.append(pin.merged({"file": path, "pin_id": id}))


static func _stamp(r: GroundRecipe, edit: Dictionary) -> bool:
	var before := r.errors.size()
	r._only_keys(edit, "", ["kind", "shape", "centre_m", "radius_m", "falloff_m", "height_m"])
	var shape: Variant = edit.get("shape")
	if not shape in STAMP_SHAPES:
		r._fail("shape", "unknown stamp shape %s (known: %s)" % [JSON.stringify(shape), ", ".join(STAMP_SHAPES)])
	_xz(r, edit.get("centre_m"), "centre_m")
	r._number(edit, "radius_m", "", 0.01)
	r._number(edit, "falloff_m", "", 0.0)
	if edit.has("height_m") or shape != "flatten":
		r._number(edit, "height_m", "")
	return r.errors.size() == before


static func _spline(r: GroundRecipe, edit: Dictionary) -> bool:
	var before := r.errors.size()
	r._only_keys(edit, "", ["kind", "profile", "tag", "points_m", "width_m", "depth_m", "falloff_m", "road_fade_m"])
	if not edit.get("profile") in SPLINE_PROFILES:
		r._fail("profile", "unknown spline profile %s (known: %s)" % [JSON.stringify(edit.get("profile")), ", ".join(SPLINE_PROFILES)])
	var tag: Variant = edit.get("tag")
	if not tag is String or RegEx.create_from_string(NAME_SHAPE).search(tag) == null:
		r._fail("tag", "required: lowercase letters, digits, '_' and '.' (rules read the distance by it)")
	var points: Variant = edit.get("points_m")
	if not points is Array or points.size() < 2:
		r._fail("points_m", "required: at least two points [[x, z], ...]")
	else:
		for i in points.size():
			_xz(r, points[i], "points_m[%d]" % i)
	r._number(edit, "width_m", "", 0.01)
	r._number(edit, "depth_m", "", 0.0)
	r._number(edit, "falloff_m", "", 0.0)
	if edit.has("road_fade_m"):
		r._number(edit, "road_fade_m", "", 0.01)
	if r.errors.size() == before and float(edit.width_m) * 0.5 + float(edit.falloff_m) > GroundEdits.NEAR_M:
		r._fail("width_m", "half the width plus falloff_m must be at most %s m" % GroundEdits.NEAR_M)
	return r.errors.size() == before


static func _mask(r: GroundRecipe, edit: Dictionary, path: String, fields: Dictionary) -> void:
	var before := r.errors.size()
	r._only_keys(edit, "", ["kind", "name", "image", "m_per_px", "origin_m", "meaning", "exclude_scatter_above"])
	var mask_name: Variant = edit.get("name")
	if not mask_name is String or RegEx.create_from_string(NAME_SHAPE).search(mask_name) == null:
		r._fail("name", "required: lowercase letters, digits, '_' and '.' (rules filter on it like a field)")
	elif fields.has(mask_name) or GroundRecipe.BUILT_IN.has(mask_name) or mask_name in ["height", "slope_degrees"]:
		r._fail("name", "'%s' is already a field; pick another name" % mask_name)
	elif r.masks.has(mask_name):
		r._fail("name", "a mask called '%s' is also in %s" % [mask_name, r.masks[mask_name].file])
	r._number(edit, "m_per_px", "", 0.001)
	_xz(r, edit.get("origin_m"), "origin_m")
	if edit.has("meaning") and not edit.meaning is String:
		r._fail("meaning", "must be text")
	if edit.has("exclude_scatter_above"):
		var limit := r._number(edit, "exclude_scatter_above", "", 0.0)
		if limit > 1.0:
			r._fail("exclude_scatter_above", "must be 0 to 1")
	var image := _grey_image(r, edit, path)
	if r.errors.size() != before or image == null:
		return
	r.masks[mask_name] = {"file": path, "width": image.get_width(), "height": image.get_height(),
			"values": image.get_data(), "m_per_px": float(edit.m_per_px),
			"origin": Vector2(edit.origin_m[0], edit.origin_m[1]),
			"exclude_above": float(edit.get("exclude_scatter_above", INF))}


## The PNG an edit names in `image`, as grey, or null after reporting what's wrong with it.
static func _grey_image(r: GroundRecipe, edit: Dictionary, path: String) -> Image:
	var image_name: Variant = edit.get("image")
	var image: Image = null
	if not image_name is String or not str(image_name).to_lower().ends_with(".png"):
		r._fail("image", "required: the name of a PNG file beside this one")
	else:
		var file := path.get_base_dir().path_join(image_name)
		if not FileAccess.file_exists(file):
			r._fail("image", "no image at %s" % file)
		else:
			image = Image.new()
			# From the bytes, not load_from_file: the same bytes the recipe hash reads, and no import needed.
			if image.load_png_from_buffer(FileAccess.get_file_as_bytes(file)) != OK:
				r._fail("image", "%s isn't a readable PNG" % file)
				image = null
			elif image.get_width() > MAX_MASK_SIDE or image.get_height() > MAX_MASK_SIDE:
				r._fail("image", "at most %d pixels a side" % MAX_MASK_SIDE)
	if image:
		image.convert(Image.FORMAT_L8)
	return image


static func _xz(r: GroundRecipe, value: Variant, path: String, inside_map: bool = false) -> void:
	if inside_map and value is Array and value.size() == 2 and GroundRecipe._is_finite_number(value[0]) \
			and GroundRecipe._is_finite_number(value[1]) and GroundRecipe._is_finite_number(r.data.get("size_m")) \
			and maxf(absf(value[0]), absf(value[1])) >= float(r.data.size_m) * 0.5:
		r._fail(path, "must be inside the map (within %s m of the middle)" % (float(r.data.size_m) * 0.5))
	if not value is Array or value.size() != 2 or not GroundRecipe._is_finite_number(value[0]) \
			or not GroundRecipe._is_finite_number(value[1]):
		r._fail(path, "required: [x, z], two finite numbers in metres")


static func _asset_name(r: GroundRecipe, value: Variant, path: String) -> void:
	if not value is String or not r.assets.has(value):
		var known: Array = r.assets.keys()
		known.sort()
		r._fail(path, "no asset called %s (assets: %s)" % [JSON.stringify(value), ", ".join(known)])
