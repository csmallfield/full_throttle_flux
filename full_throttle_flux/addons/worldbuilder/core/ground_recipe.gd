class_name GroundRecipe
extends RefCounted
## A recipe folder (`recipes/<name>/`): loads `recipe.json`, the rule files (`rules/*.json`) and the
## asset files (`assets/*.json`), the hand edits (`edits/*.json` plus mask images), the baked
## field images (`fields/*.json` plus raw R16 images, G7), the ground layer set (`layers.json`,
## G8) and the detail kinds (`detail.json`, G12), checks them all (rules and assets: RuleChecks;
## edits: EditChecks; fields: FieldChecks; layers: LayerChecks; detail: DetailChecks), and computes the recipe hash, which covers every file in the folder (images
## by their bytes).
##
## An invalid recipe never bakes as zeros: `errors` lists every problem as
## "<file>: <key path>: <what's wrong>", and `is_valid()` is false.
##
## The hash is sha256 over the folder's files in sorted path order. JSON files are hashed in a
## canonical form (keys sorted, "about..." keys left out because they change nothing, whitespace and
## line endings ignored, numbers as integers when whole and as their IEEE-754 bits otherwise). Other
## files are hashed as bytes. What the height terms do is in GroundFields; recipes/wasteland/recipe.json
## is the worked example, with its "about" notes.

const FORMAT := 1
const FILE := "recipe.json"

## Term kinds for the height program. See GroundFields for what each does.
const TERM_KINDS: Array[String] = ["add", "flatten_levels", "heightmap"]
## (G18) How a heightmap term puts its heights in.
const HEIGHTMAP_MODES: Array[String] = ["replace", "add"]
## FastNoiseLite noise types by name.
const NOISE_TYPES := {
	"simplex_smooth": FastNoiseLite.TYPE_SIMPLEX_SMOOTH,
	"simplex": FastNoiseLite.TYPE_SIMPLEX,
	"perlin": FastNoiseLite.TYPE_PERLIN,
	"value": FastNoiseLite.TYPE_VALUE,
	"value_cubic": FastNoiseLite.TYPE_VALUE_CUBIC,
	"cellular": FastNoiseLite.TYPE_CELLULAR,
}
const LAYERS_FILE := "layers.json"
## Sources a mask can read besides the named fields, with their unit ("m" or "" for none).
const BUILT_IN := {"road_distance": "m", "edge_distance": "m", "level": "flag"}

var name: String
var folder: String
var data: Dictionary
var errors: PackedStringArray = []
var recipe_hash: String = ""
var rules: Array[Dictionary] = []   ## Valid rules, sorted by id (RuleChecks).
var assets: Dictionary = {}         ## Asset ID (its file name) -> valid asset data.
## (G6) Hand edits, valid ones only (EditChecks): stamps and splines in file order (each with its
## "file"), masks by name ({file, width, height, values (L8 bytes), m_per_px, origin, exclude_above}),
## the tags splines give their distance field, and pins in file order (each with "file" and "pin_id").
var height_edits: Array[Dictionary] = []
var masks: Dictionary = {}
var spline_tags: Array[String] = []
var pins: Array[Dictionary] = []
## (G7) Baked image fields by name (FieldChecks): FieldImage, wrapping, levels and units applied.
var image_fields: Dictionary = {}
## Derived fields by name: the `fields` entries with a "derived" kind, as data (FieldChecks has the
## format, DerivedFields works them out).
var derived: Dictionary = {}
## The `water` block with its defaults filled in (WaterChecks), or {}: this recipe has no water.
var water: Dictionary = {}
## Hand edits that make or stop water, valid ones in file order, each with its "file" and "name" (WaterEditChecks).
var water_edits: Array[Dictionary] = []
## (G8) The ground layers in splat order, valid ones only (LayerChecks), and the influence tags
## their weight recipes read (sorted).
var layers: Array[Dictionary] = []
var layer_tags := PackedStringArray()
## (G9) layers.json "macro" ({field, tint, breakup}) or {} (LayerChecks).
var layer_macro: Dictionary = {}
## (G18) layers.json "packed_from": a sibling recipe whose packed textures this one draws with, or "".
var layer_packed_from: String = ""
## (G9) layers.json "damp.near_m": metres of near-camera damp patches, 0 = off.
var layer_damp_m: float = 0.0
## (G12) The detail ring's kinds from detail.json, valid ones only (DetailChecks); empty without one.
var detail: Array[Dictionary] = []
## (G17) detail.json `near_m`: the detail ring's near band (DetailChecks.DEFAULT_NEAR_M without one).
var detail_near_m: float = 32.0

var map_seed: int
var size: float     ## Metres along a side of the map.
var piece: float    ## Metres along a side of a streamed piece.
var cell: float     ## Metres between height samples.

var _source: String


## Loads `folder/recipe.json`, `folder/rules/*.json` and `folder/assets/*.json`. Check `is_valid()`
## before using it. `overrides` replace top-level keys of recipe.json before checking (tests bake
## the committed recipes small with {"size_m": 512}); the hash then covers the changed data.
static func load_folder(path: String, overrides: Dictionary = {}) -> GroundRecipe:
	var recipe := GroundRecipe.new()
	recipe.folder = path
	recipe.name = path.trim_suffix("/").get_file()
	var file := path.path_join(FILE)
	if not FileAccess.file_exists(file):
		recipe.errors.append("%s: the file is missing" % file)
		return recipe
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(file)) != OK:
		recipe.errors.append("%s: line %d: %s" % [file, json.get_error_line(), json.get_error_message()])
		return recipe
	var value: Variant = json.data
	if value is Dictionary and not overrides.is_empty():
		value = value.merged(overrides, true)
	var rule_files := _json_files(recipe, path.path_join("rules"))
	var asset_files := _json_files(recipe, path.path_join("assets"))
	var edit_files := _json_files(recipe, path.path_join("edits"))
	var field_files := _json_files(recipe, path.path_join("fields"))
	var layers_path := path.path_join(LAYERS_FILE)
	var layers_value: Variant = null
	if FileAccess.file_exists(layers_path):
		var parsed := JSON.new()
		if parsed.parse(FileAccess.get_file_as_string(layers_path)) != OK:
			recipe.errors.append("%s: line %d: %s" % [layers_path, parsed.get_error_line(), parsed.get_error_message()])
		else:
			layers_value = parsed.data
	var detail_path := path.path_join(DetailChecks.FILE)
	var detail_value: Variant = null
	if FileAccess.file_exists(detail_path):
		var parsed := JSON.new()
		if parsed.parse(FileAccess.get_file_as_string(detail_path)) != OK:
			recipe.errors.append("%s: line %d: %s" % [detail_path, parsed.get_error_line(), parsed.get_error_message()])
		else:
			detail_value = parsed.data
	recipe._take(value, file, rule_files, asset_files, edit_files, field_files, layers_value, layers_path,
			detail_value, detail_path)
	if recipe.is_valid():
		recipe.recipe_hash = folder_hash(path)
		var borrowed := _borrowed(field_files)
		if not borrowed.is_empty():
			recipe.recipe_hash = (recipe.recipe_hash + "\n".join(borrowed)).sha256_text()
		if not overrides.is_empty():
			recipe.recipe_hash = (recipe.recipe_hash + canonical(overrides)).sha256_text()
	return recipe


## A recipe from data already parsed (tests). `rule_files` and `asset_files` map a file path (an
## asset's ID is its file name) to parsed JSON, and so does `edit_files` (a mask's image is looked for
## beside its path), and `field_files` (G7; a field's image beside its path). `layers_value` (G8) is
## parsed layers.json, or null for the default layer set. `detail_value` (G12) is parsed detail.json,
## or null for none. Its hash covers only this data, plus the images' bytes.
static func from_data(value: Variant, source: String = "recipe.json", recipe_name: String = "test",
		rule_files: Dictionary = {}, asset_files: Dictionary = {}, edit_files: Dictionary = {},
		field_files: Dictionary = {}, layers_value: Variant = null, detail_value: Variant = null) -> GroundRecipe:
	var recipe := GroundRecipe.new()
	recipe.name = recipe_name
	recipe._take(value, source, rule_files, asset_files, edit_files, field_files, layers_value, LAYERS_FILE,
			detail_value, DetailChecks.FILE)
	if recipe.is_valid():
		var images := PackedStringArray()
		for mask_name: String in recipe.masks:
			images.append(PackedByteArray(recipe.masks[mask_name].values).hex_encode().sha256_text())
		for edit in recipe.water_edits:
			if edit.has("pixels"):
				images.append(PackedByteArray(edit.pixels.values).hex_encode().sha256_text())
		var field_names := recipe.image_fields.keys()
		field_names.sort()
		for field_name: String in field_names:
			var ctx := HashingContext.new()
			ctx.start(HashingContext.HASH_SHA256)
			ctx.update((recipe.image_fields[field_name] as FieldImage).values.to_byte_array())
			images.append(ctx.finish().hex_encode())
		var hashed: Array = [value, rule_files, asset_files, edit_files, field_files, Array(images)]
		if layers_value != null:
			hashed.append(layers_value)
		recipe.recipe_hash = canonical(hashed).sha256_text()
	return recipe


## Every `*.json` in a folder (none if it's missing), parsed, by path. A parse error is a problem.
static func _json_files(recipe: GroundRecipe, folder: String) -> Dictionary:
	var found := {}
	if not DirAccess.dir_exists_absolute(folder):
		return found
	for file in DirAccess.get_files_at(folder):
		if file.get_extension() != "json":
			continue
		var full := folder.path_join(file)
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(full)) != OK:
			recipe.errors.append("%s: line %d: %s" % [full, json.get_error_line(), json.get_error_message()])
			continue
		found[full] = json.data
	return found


func is_valid() -> bool:
	return errors.is_empty()


## All the problems on one line each, for push_error.
func error_text() -> String:
	return "\n".join(errors)


func _take(value: Variant, source: String, rule_files: Dictionary = {}, asset_files: Dictionary = {},
		edit_files: Dictionary = {}, field_files: Dictionary = {}, layers_value: Variant = null,
		layers_path: String = LAYERS_FILE, detail_value: Variant = null, detail_path: String = DetailChecks.FILE) -> void:
	_source = source
	if not value is Dictionary:
		_fail("", "the top level must be an object")
		return
	data = value
	_validate()
	var fields: Variant = data.get("fields")
	var field_names: Dictionary = fields if fields is Dictionary else {}
	FieldChecks.check(self, field_files, field_names)
	EditChecks.check(self, edit_files, field_names.merged(image_fields))
	var units := {}
	for path: String in field_files:
		var field_name := path.get_file().get_basename()
		if image_fields.has(field_name) and field_files[path] is Dictionary:
			units[field_name] = str(field_files[path].get("units", ""))
	WaterChecks.check(self, source, field_names.merged(masks).merged(image_fields))
	var readable := field_names.merged(masks).merged(image_fields)   # what rules, layers and derived fields may read
	if not water.is_empty():
		readable.merge(WaterChecks.FIELDS)
		units.merge(WaterChecks.FIELDS)
	FieldChecks.check_derived(self, source, readable, units)
	for field_name: String in derived:
		units[field_name] = FieldChecks.DERIVED_UNITS[derived[field_name].derived]
	# (G18) Height terms may read baked image fields and mask edits, so they're checked after those.
	_source = source
	var terms: Variant = data.get("height")
	if terms is Array:
		var height_sources := field_names.merged(image_fields).merged(masks)
		for field_name: String in field_names:   # worked out from the heights, so no height can read one
			if field_names[field_name] is Dictionary and field_names[field_name].has("derived"):
				height_sources.erase(field_name)
		for i in terms.size():
			_term(terms[i], "height[%d]" % i, height_sources, units)
	LayerChecks.check(self, layers_value, layers_path, readable, units)
	DetailChecks.check(self, detail_value, detail_path)
	# Rules may filter on a mask or a baked image field like on a field.
	RuleChecks.check(self, rule_files, asset_files, readable)
	if errors.is_empty():   # pins name rules and assets: only worth checking against valid ones
		EditChecks.check_pins(self, edit_files)
	_source = source
	if is_valid():
		map_seed = int(data.seed)
		size = float(data.size_m)
		piece = float(data.piece_m)
		cell = float(data.cell_m)


# === checking ===

func _fail(path: String, what: String) -> void:
	errors.append("%s: %s: %s" % [_source, path if path != "" else "(top)", what])


func _validate() -> void:
	_only_keys(data, "", ["format", "seed", "size_m", "piece_m", "cell_m", "fields", "height", "paint", "roads", "water"])
	if _number(data, "format", "") != FORMAT and data.has("format"):
		_fail("format", "this addon reads format %d" % FORMAT)
	_whole(data, "seed", "")
	var map_size := _number(data, "size_m", "", 1.0)
	var piece_size := _number(data, "piece_m", "", 1.0)
	var cell_size := _number(data, "cell_m", "", 0.01)
	if map_size > 0.0 and piece_size > 0.0 and not is_equal_approx(fposmod(map_size, piece_size), 0.0):
		_fail("piece_m", "size_m (%s) must be a whole number of pieces" % map_size)
	if piece_size > 0.0 and cell_size > 0.0 and not is_equal_approx(fposmod(piece_size, cell_size), 0.0):
		_fail("cell_m", "piece_m (%s) must be a whole number of cells" % piece_size)
	var fields := _object(data, "fields", "")
	for field_name: Variant in fields:
		var path := "fields.%s" % field_name
		if BUILT_IN.has(field_name):
			_fail(path, "'%s' is a built-in source; pick another name" % field_name)
		var field: Variant = fields[field_name]
		if not field is Dictionary:
			_fail(path, "must be an object")
			continue
		if field.has("derived"):
			continue   # FieldChecks.check_derived, once the other fields are known
		_only_keys(field, path, ["noise", "seed_offset", "wavelength_m", "octaves", "gain", "lacunarity"])
		var noise: Variant = field.get("noise")
		if not NOISE_TYPES.has(noise):
			_fail(path + ".noise", "unknown noise %s (known: %s)" % [JSON.stringify(noise), ", ".join(NOISE_TYPES.keys())])
		_whole(field, "seed_offset", path)
		_number(field, "wavelength_m", path, 0.001)
		var octaves := _whole(field, "octaves", path)
		if octaves < 1 or octaves > 9:
			_fail(path + ".octaves", "must be 1 to 9")
		_number(field, "gain", path)
		if field.has("lacunarity"):
			_number(field, "lacunarity", path)
	var terms: Variant = data.get("height")
	if not terms is Array or terms.is_empty():
		_fail("height", "required: a list of terms")
	var paint := _object(data, "paint", "")
	if data.get("paint") is Dictionary:
		_only_keys(paint, "paint", ["road_half_width_m", "road_falloff_m"])
		_number(paint, "road_half_width_m", "paint", 0.0)
		_number(paint, "road_falloff_m", "paint", 0.001)
	var roads: Variant = data.get("roads")
	if not roads is Array:
		_fail("roads", "required: a list of roads (each a list of stops)")
	else:
		for i in roads.size():
			var stops: Variant = roads[i]
			if not stops is Array or stops.size() < 2:
				_fail("roads[%d]" % i, "a road needs at least two stops")
				continue
			for k in stops.size():
				var stop: Variant = stops[k]
				var ok: bool = stop is String or (stop is Array and stop.size() == 2 and _is_finite_number(stop[0]) and _is_finite_number(stop[1]))
				if not ok:
					_fail("roads[%d][%d]" % [i, k], "a stop is a location ID or [x, z] in metres")


## `fields`: every name a height term may read (analytic fields, baked image fields, masks);
## `units`: each image field's units (a heightmap needs one in metres).
func _term(term: Variant, path: String, fields: Dictionary, units: Dictionary = {}) -> void:
	if not term is Dictionary:
		_fail(path, "a term must be an object")
		return
	var kind: Variant = term.get("kind")
	if not kind in TERM_KINDS:
		_fail(path + ".kind", "unknown term kind %s (known: %s)" % [JSON.stringify(kind), ", ".join(TERM_KINDS)])
		return
	match kind:
		"add":
			_only_keys(term, path, ["kind", "field", "remap", "amplitude_m", "masks"])
			if term.has("field"):
				_field_name(term.field, path + ".field", fields)
			_number(term, "amplitude_m", path)
			if term.has("remap"):
				if not term.has("field"):
					_fail(path + ".remap", "only a term with a field can remap it")
				var remap: Variant = term.remap
				if not remap is Dictionary:
					_fail(path + ".remap", "must be an object")
				else:
					_only_keys(remap, path + ".remap", ["smoothstep"])
					_pair(remap, "smoothstep", path + ".remap", true)
			var masks: Variant = term.get("masks", [])
			if not masks is Array:
				_fail(path + ".masks", "must be a list")
			else:
				for m in masks.size():
					_mask(masks[m], "%s.masks[%d]" % [path, m], fields)
		"heightmap":
			_only_keys(term, path, ["kind", "field", "mode", "scale", "offset_m", "edge_falloff_m", "masks"])
			var source: Variant = term.get("field")
			if not image_fields.has(source):
				var known: Array = image_fields.keys()
				known.sort()
				_fail(path + ".field", "required: a baked image field in metres (fields/<name>.json; image fields: %s)" % ", ".join(known)
						if source != null else "required: the image field holding the heights (fields/<name>.json)")
			elif units.get(source, "m") != "m":
				_fail(path + ".field", "field '%s' must have units \"m\" and range [low_m, high_m] (what black and white are)" % source)
			if term.has("mode") and not term.mode in HEIGHTMAP_MODES:
				_fail(path + ".mode", "must be one of %s" % ", ".join(HEIGHTMAP_MODES))
			if term.has("scale"):
				_number(term, "scale", path)
			if term.has("offset_m"):
				_number(term, "offset_m", path)
			if term.has("edge_falloff_m"):
				_number(term, "edge_falloff_m", path, 0.001)
			var masks: Variant = term.get("masks", [])
			if not masks is Array:
				_fail(path + ".masks", "must be a list")
			else:
				for m in masks.size():
					_mask(masks[m], "%s.masks[%d]" % [path, m], fields)
		"flatten_levels":
			_only_keys(term, path, ["kind", "climb_per_m", "blend_min_m"])
			_number(term, "climb_per_m", path, 0.0)
			_number(term, "blend_min_m", path, 0.0)


func _mask(mask: Variant, path: String, fields: Dictionary) -> void:
	if not mask is Dictionary:
		_fail(path, "a mask must be an object")
		return
	_only_keys(mask, path, ["of", "smoothstep", "smoothstep_m", "invert"])
	var source: Variant = mask.get("of")
	if not _field_name(source, path + ".of", fields):
		return
	var unit: String = BUILT_IN.get(source, "")
	match unit:
		"m":
			if mask.has("smoothstep"):
				_fail(path + ".smoothstep", "'%s' is in metres: use smoothstep_m" % source)
			_pair(mask, "smoothstep_m", path, true)
		"flag":
			if mask.has("smoothstep") or mask.has("smoothstep_m"):
				_fail(path, "'%s' is 0 or 1: no smoothstep" % source)
		_:
			if mask.has("smoothstep_m"):
				_fail(path + ".smoothstep_m", "field '%s' isn't a built-in in metres: use smoothstep (in the field's own units)" % source)
			_pair(mask, "smoothstep", path, true)
	if mask.has("invert") and not mask.invert is bool:
		_fail(path + ".invert", "must be true or false")


func _field_name(value: Variant, path: String, fields: Dictionary) -> bool:
	if value is String and (fields.has(value) or BUILT_IN.has(value)):
		return true
	_fail(path, "no field called %s (fields: %s; built in: %s)" % [JSON.stringify(value),
			", ".join(fields.keys()), ", ".join(BUILT_IN.keys())])
	return false


func _only_keys(object: Dictionary, path: String, known: Array) -> void:
	for key: Variant in object:
		if not key in known and not str(key).begins_with("about"):
			if str(key) + "_m" in known:
				_fail(_join(path, str(key)), "lengths need their unit: write %s_m" % key)
			else:
				_fail(_join(path, str(key)), "unknown key (known: %s)" % ", ".join(known))


func _object(object: Dictionary, key: String, path: String) -> Dictionary:
	var value: Variant = object.get(key)
	if not value is Dictionary:
		_fail(_join(path, key), "required: an object")
		return {}
	return value


## A finite number at least `least`; returns -INF after reporting a problem.
func _number(object: Dictionary, key: String, path: String, least: float = -INF) -> float:
	if not object.has(key):
		_fail(_join(path, key), "required")
		return -INF
	var value: Variant = object[key]
	if not _is_finite_number(value):
		_fail(_join(path, key), "must be a finite number, not %s" % str(value))
		return -INF
	if float(value) < least:
		_fail(_join(path, key), "must be at least %s" % least)
		return -INF
	return float(value)


func _whole(object: Dictionary, key: String, path: String) -> int:
	var value := _number(object, key, path)
	if value == -INF:
		return 0
	if value != floorf(value):
		_fail(_join(path, key), "must be a whole number")
	return int(value)


func _pair(object: Dictionary, key: String, path: String, required: bool) -> void:
	if not object.has(key):
		if required:
			_fail(_join(path, key), "required: [from, to]")
		return
	var value: Variant = object[key]
	if not value is Array or value.size() != 2 or not _is_finite_number(value[0]) or not _is_finite_number(value[1]):
		_fail(_join(path, key), "must be [from, to], two finite numbers")
	elif float(value[0]) == float(value[1]):
		_fail(_join(path, key), "from and to must differ")


static func _is_finite_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))


static func _join(path: String, key: String) -> String:
	return key if path == "" else path + "." + key


# === hash ===

## sha256 over every file in the folder (recursively, sorted), JSON in canonical form. detail.json is
## left out: nothing of it is baked, so tuning detail must not remake the map.
static func folder_hash(path: String) -> String:
	var lines := PackedStringArray()
	for relative in _files(path, ""):
		if relative == DetailChecks.FILE:
			continue
		var full := path.path_join(relative)
		var digest: String
		if relative.get_extension() == "json":
			digest = canonical(JSON.parse_string(FileAccess.get_file_as_string(full))).sha256_text()
		else:
			digest = _file_hash(full)
		lines.append("%s %s" % [relative, digest])
	return "\n".join(lines).sha256_text()


## The field images that lie in another recipe's folder, each with its hash: folder_hash doesn't see them.
static func _borrowed(field_files: Dictionary) -> PackedStringArray:
	var found := PackedStringArray()
	var paths := field_files.keys()
	paths.sort()
	for path: String in paths:
		var image: String = field_files[path].image
		if "/" in image:
			found.append("%s %s" % [image, _file_hash(path.get_base_dir().path_join(image).simplify_path())])
	return found


static var _hashed: Dictionary[String, Array] = {}   ## Big files: path -> [modified, size, sha256].
static var _hash_lock := Mutex.new()


## A file's sha256. Big ones (meshes, textures) are read once a run unless their time or size changes: a
## recipe folder with 150 MB of trees took a second to hash on every load.
static func _file_hash(path: String) -> String:
	var size := FileAccess.get_size(path)
	if size < 262144:
		return FileAccess.get_sha256(path)
	var modified := FileAccess.get_modified_time(path)
	_hash_lock.lock()
	var known: Array = _hashed.get(path, [])
	_hash_lock.unlock()
	if known.size() == 3 and known[0] == modified and known[1] == size:
		return known[2]
	var digest := FileAccess.get_sha256(path)
	_hash_lock.lock()
	_hashed[path] = [modified, size, digest]
	_hash_lock.unlock()
	return digest


static func _files(root: String, sub: String) -> PackedStringArray:
	var found := PackedStringArray()
	var here := root.path_join(sub) if sub != "" else root
	for file in DirAccess.get_files_at(here):
		if not file.get_extension() in ["import", "uid"]:
			found.append(sub.path_join(file) if sub != "" else file)
	for dir in DirAccess.get_directories_at(here):
		found.append_array(_files(root, sub.path_join(dir) if sub != "" else dir))
	found.sort()
	return found


## A stable text form of parsed JSON: sorted keys, no "about..." keys, whole numbers as integers,
## other numbers as the hex of their double bits, strings JSON-quoted.
static func canonical(value: Variant) -> String:
	match typeof(value):
		TYPE_DICTIONARY:
			var keys: Array = value.keys().filter(func(k: Variant) -> bool: return not str(k).begins_with("about"))
			keys.sort_custom(func(a: Variant, b: Variant) -> bool: return str(a) < str(b))
			var parts := PackedStringArray()
			for key: Variant in keys:
				parts.append("%s:%s" % [JSON.stringify(str(key)), canonical(value[key])])
			return "{" + ",".join(parts) + "}"
		TYPE_ARRAY:
			var parts := PackedStringArray()
			for each: Variant in value:
				parts.append(canonical(each))
			return "[" + ",".join(parts) + "]"
		TYPE_INT, TYPE_FLOAT:
			var number := float(value)
			if is_finite(number) and number == floorf(number) and absf(number) < 9007199254740992.0:
				return str(int(number))
			return "f" + PackedFloat64Array([number]).to_byte_array().hex_encode()
		TYPE_STRING, TYPE_STRING_NAME:
			return JSON.stringify(str(value))
		TYPE_BOOL:
			return "true" if value else "false"
		TYPE_NIL:
			return "null"
	return JSON.stringify(str(value))
