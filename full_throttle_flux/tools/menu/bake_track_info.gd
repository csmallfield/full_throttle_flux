extends SceneTree
## Writes each track's lap length and top-view outline into its TrackProfile,
## for the menus. Run again after changing a circuit or adding a track:
##
##   godot --headless --path . -s res://tools/menu/bake_track_info.gd

const MANIFEST := "res://resources/tracks/track_manifest.tres"
const POINTS := 160


func _initialize() -> void:
	for profile: TrackProfile in (load(MANIFEST) as TrackManifest).get_all_tracks():
		var track: Node3D = load(_scene_path(profile)).instantiate()
		root.add_child(track)
		await process_frame
		var spline := TrackSplineHelper.new(track)
		var points := PackedVector2Array()
		var box := Rect2()
		for i in POINTS:
			var p: Vector3 = spline.spline_offset_to_world(i / float(POINTS))
			var q := Vector2(p.x, p.z)
			points.append(q)
			box = Rect2(q, Vector2.ZERO) if i == 0 else box.expand(q)
		# One scale for both directions, centred, so the shape isn't squashed.
		var side := maxf(box.size.x, box.size.y)
		for i in POINTS:
			points[i] = ((points[i] - box.get_center()) / side + Vector2(0.5, 0.5)).snappedf(0.001)
		var length := roundf(spline.total_length)
		var err := _write(profile.resource_path, {"length_m": length, "outline": points})
		print("%s: %.0f m, %s" % [profile.display_name, length, error_string(err)])
		track.queue_free()
	quit()


## Same lookup as ModeBase: the profile's own scene, else the one named after it.
func _scene_path(profile: TrackProfile) -> String:
	if profile.track_scene:
		return profile.track_scene.resource_path
	return "res://scenes/tracks/%s.tscn" % profile.track_id


## Edits the lines in the .tres itself: ResourceSaver, run from a script, drops
## the uids other files use to refer to the profile.
func _write(path: String, values: Dictionary) -> Error:
	var lines := FileAccess.get_file_as_string(path).strip_edges(false, true).split("\n")
	var out: PackedStringArray = []
	for line in lines:
		if not values.keys().any(func(k: String) -> bool: return line.begins_with(k + " = ")):
			out.append(line)
	for key: String in values:
		out.append("%s = %s" % [key, var_to_str(values[key])])
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string("\n".join(out) + "\n")
	return OK
