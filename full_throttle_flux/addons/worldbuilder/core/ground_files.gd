class_name GroundFiles
## The baked map of a recipe, kept in `host.cache_folder(recipe name)` and made again by itself when
## what it was made from changes (the playground's WorldFiles, made host-neutral).
##
## Stamps (made_from.json), compared with the last bake's:
##   "recipe"      the recipe hash (GroundRecipe: every file in the recipe folder)
##   "code"        sha256 of the addon scripts that decide what comes out (CODE_FOLDERS, minus the
##                 play-time-only PLAY_ONLY) plus any extra scripts the caller names
##   "deepest_wade"  host.deepest_wade_m()
##   "host_<key>"  each of host.extra_stamps()
##   "places_X_Z"  each hand-built places file in host.places_folder()
##   "footprints_X_Z"  the host's footprints in piece X_Z (host.exclusions(piece rect)), for each
##                 piece that has any
## Any change but a places file or a piece's footprints remakes everything. A changed places file or
## footprints remake that piece plus the halo (WorldBaker.remake_area: every scatter stage in order,
## only those pieces' records replaced), then send those pieces back through MapBaker. A host should
## return a footprint (with its margin) from the piece it's built in, so the piece is what changed.
##
## Beside the map, PROMOTED_IDS lists every promoted ID of the saved map. After a remake the new IDs are
## compared with it (WorldBaker.promoted_diff); removed or renamed ones are printed and kept in
## `baker.promoted_change`, so the game can bump its save version (TDD 8). The addon saves nothing else.

const MAP := "map.res"
const STAMPS := "made_from.json"
const PROMOTED_IDS := "promoted_ids.txt"
const CODE_ROOT := "res://addons/worldbuilder"
const CODE_FOLDERS: Array[String] = ["core", "fields", "rules", "surface", "streaming", "water"]
const PLAY_ONLY: Array[String] = ["streaming/world_streamer.gd", "streaming/streamed_piece.gd", "water/water_look.gd", "water/water_drawn.gd", "water/water_under.gd", "water/sea_waves.gd", "water/sea_tiles.gd"]


## The map for the recipe folder, made or brought up to date first if need be. `report` gets
## (what, done 0..1, why). `parent` must be in the tree. `baker` sets the threads and scatter;
## `extra_code` lists scripts outside the addon that change what comes out (the caller's scatter).
## Returns null, after an error, if the recipe is invalid.
static func fetch(parent: Node, host: WorldHost, recipe_folder: String, report: Callable,
		baker: WorldBaker = null, extra_code: Array[String] = []) -> StreamedMap:
	var recipe := GroundRecipe.load_folder(recipe_folder)
	if not recipe.is_valid():
		push_error("The recipe in %s has problems:\n%s" % [recipe_folder, recipe.error_text()])
		return null
	if baker == null:
		baker = WorldBaker.new()
	var folder := host.cache_folder(recipe.name)
	var map_path := folder.path_join(MAP)
	var stamps_path := folder.path_join(STAMPS)
	var now := stamps(host, recipe, extra_code)
	var then := _read(stamps_path)
	var plan := plan_for(now, then, ResourceLoader.exists(map_path))
	var map: StreamedMap
	match plan.action:
		"load":
			report.call("Loading the map", 1.0, "")
			await parent.get_tree().process_frame
			map = load(map_path)
		"update":
			var why := "Hand-built places changed. Bringing the map up to date around them."
			print(why)
			report.call("Loading the map", 0.0, why)
			await parent.get_tree().process_frame
			map = load(map_path)
			map.folder = folder
			var affected := baker.remake_area(map, recipe, host, plan.changed)
			baker.far_textures(map, recipe)
			var map_baker := MapBaker.new()
			map_baker.deepest_wade = host.deepest_wade_m()
			parent.add_child(map_baker)
			await map_baker.bake(map, func(what: String, done: float) -> void: report.call(what, done, why), affected)
			map_baker.queue_free()
			baker.promoted_change = report_promoted(folder, map)
			_save(map, folder, now, report, why)
		_:
			var why := ("The map has changed (%s), so it's being made again." % ", ".join(plan.reasons)) if not then.is_empty() \
					else "Making the map. This only happens the first time."
			print(why)
			DirAccess.make_dir_recursive_absolute(folder)
			DirAccess.remove_absolute(stamps_path)   # if it's stopped halfway, it starts again next time
			map = await baker.make(parent, host, recipe, folder, func(what: String, done: float) -> void: report.call(what, done, why))
			baker.promoted_change = report_promoted(folder, map)
			_save(map, folder, now, report, why)
	map.folder = folder   # in case the cache moved
	map.host = host
	return map


## What to do, from the stamps now and then: {action: "load" | "update" | "make", changed: pieces
## whose places or footprints changed (sorted), reasons: stamp keys that force a full remake}.
static func plan_for(now: Dictionary, then: Dictionary, have_map: bool) -> Dictionary:
	var reasons: Array[String] = []
	var changed: Array[Vector2i] = []
	for key: String in now.merged(then):
		if now.get(key) == then.get(key):
			continue
		if key.begins_with("places_") or key.begins_with("footprints_"):
			changed.append(Vector2i(int(key.get_slice("_", 1)), int(key.get_slice("_", 2))))
		else:
			reasons.append(key)
	reasons.sort()
	changed.sort()
	var unique: Array[Vector2i] = []
	for at in changed:
		if unique.is_empty() or unique[-1] != at:
			unique.append(at)
	changed = unique
	if then.is_empty() or not have_map or not reasons.is_empty():
		return {"action": "make", "changed": changed, "reasons": reasons if not then.is_empty() else ["first bake"]}
	if not changed.is_empty():
		return {"action": "update", "changed": changed, "reasons": reasons}
	return {"action": "load", "changed": changed, "reasons": reasons}


## What a map of this recipe for this host is made from.
static func stamps(host: WorldHost, recipe: GroundRecipe, extra_code: Array[String] = []) -> Dictionary:
	var result := {"recipe": recipe.recipe_hash, "code": code_hash(extra_code), "deepest_wade": str(host.deepest_wade_m())}
	var extra := host.extra_stamps()
	for key: Variant in extra:
		result["host_" + str(key)] = str(extra[key])
	var pieces := roundi(recipe.size / recipe.piece)
	for z in pieces:
		for x in pieces:
			var rect := Rect2(Vector2.ONE * recipe.size * -0.5 + Vector2(x, z) * recipe.piece, Vector2.ONE * recipe.piece)
			var found := host.exclusions(rect)
			if not found.is_empty():
				result["footprints_%d_%d" % [x, z]] = footprint_text(found).sha256_text()
	var places := host.places_folder()
	if places != "" and DirAccess.dir_exists_absolute(places):
		for file in DirAccess.get_files_at(places):
			if file.get_extension() == "tscn":
				result["places_" + file.get_basename()] = _text_of(places.path_join(file)).sha256_text()
	return result


## Footprints as text, for their stamp.
static func footprint_text(list: Array[Footprint]) -> String:
	var lines := PackedStringArray()
	for each in list:
		lines.append(var_to_str([each.polygon, each.centre, each.size, each.turn, each.margin]))
	return "
".join(lines)


## sha256 of the generator scripts, sorted by path, line endings ignored.
static func code_hash(extra_code: Array[String] = []) -> String:
	var paths: Array[String] = []
	for sub in CODE_FOLDERS:
		_scripts(CODE_ROOT.path_join(sub), sub, paths)
	paths.append_array(extra_code)
	paths.sort()
	var lines := PackedStringArray()
	for path in paths:
		lines.append("%s %s" % [path, _text_of(path).sha256_text()])
	return "\n".join(lines).sha256_text()


static func _scripts(folder: String, relative: String, into: Array[String]) -> void:
	if not DirAccess.dir_exists_absolute(folder):
		return
	for file in DirAccess.get_files_at(folder):
		if file.get_extension() == "gd" and not relative.path_join(file) in PLAY_ONLY:
			into.append(folder.path_join(file))
	for sub in DirAccess.get_directories_at(folder):
		_scripts(folder.path_join(sub), relative.path_join(sub), into)


## The promoted IDs of `map` against the list saved beside the last map in `folder`: {removed, added}
## (empty if there's no list yet). Prints the removed ones.
static func report_promoted(folder: String, map: StreamedMap) -> Dictionary:
	var path := folder.path_join(PROMOTED_IDS)
	if not FileAccess.file_exists(path):
		return {}
	var before := FileAccess.get_file_as_string(path).replace("", "").split("
", false)
	var change := WorldBaker.promoted_diff(before, map.all_promoted_ids())
	if not change.removed.is_empty():
		print("Promoted IDs removed or renamed by this change (%d): %s. A game that saves them should bump its save version." % [
				change.removed.size(), ", ".join(change.removed)])
	if not change.added.is_empty():
		print("New promoted IDs: %d." % change.added.size())
	return change


## Writes the map's promoted IDs beside it, for the next report_promoted.
static func save_promoted(folder: String, map: StreamedMap) -> void:
	var file := FileAccess.open(folder.path_join(PROMOTED_IDS), FileAccess.WRITE)
	file.store_string("
".join(map.all_promoted_ids()))
	file.close()


static func _save(map: StreamedMap, folder: String, now: Dictionary, report: Callable, why: String) -> void:
	report.call("Saving the map", 1.0, why)
	var error := ResourceSaver.save(map, folder.path_join(MAP), ResourceSaver.FLAG_COMPRESS)
	if error != OK:
		push_error("The map couldn't be saved in %s: %s. It's made again next time." % [folder, error_string(error)])
		return
	save_promoted(folder, map)
	var file := FileAccess.open(folder.path_join(STAMPS), FileAccess.WRITE)
	file.store_string(JSON.stringify(now, "\t", true))
	file.close()


static func _read(path: String) -> Dictionary:
	var found: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	return found if found is Dictionary else {}


## Git may have changed the ends of the lines.
static func _text_of(path: String) -> String:
	return FileAccess.get_file_as_string(path).replace("\r", "") if FileAccess.file_exists(path) else path
