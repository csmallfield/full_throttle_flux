extends RefCounted
## Checks the hand edits that make or stop water (`edits/*.json`, EditChecks calls this for the kinds below) and
## fills `recipe.water_edits`, in file-name order. They need a `water` block in recipe.json. They go in before the
## water solve, so natural water joins them (WaterCarver.plan). An edit's name is its file name.
##
##   water_line    a channel along a drawn line:
##                   points_m         [[x, z], ...] at least 2, from its head down (a smooth curve through them)
##                   width_m, depth_m optional; left out, both follow the flow like a natural channel's. The width is
##                                    an average: it runs from 0.7 to 1.4 times that
##                   flow_m3s         optional: water added at its head
##                   deepest_cut_m    optional, default 4: if keeping it downhill takes a deeper cut than this, the
##                                    line is left out and reported (WaterMap.problems) with the place and the depth
##                 It picks up what drains to it, and ends in whatever it meets: standing water, another line, the
##                 sea. A last point on dry land carries on downhill by itself
##   water_area    standing water in a given outline (one of the shapes below):
##                   depth_m          how deep it's dug, less near the edge. Ground that's already deeper stays
##                   level_m          optional: its level; its rim is built up or cut down to match. Left out: the
##                                    lowest ground along its edge
##                   deepest_cut_m    optional, default 8: deeper digging than this below the ground, and it's
##                                    left out and reported
##                 It always stands full, whatever the rain, and what it gets runs on from its outlet
##   water_spring  at_m [x, z]; flow_m3s: water that comes out of the ground there
##   water_dry     hollows with a point in this shape hold no water
## Shapes, exactly one of:
##   circle        {"centre_m": [x, z], "radius_m": r}
##   polygon_m     [[x, z], ...] at least 3
##   image         a PNG beside the file, white (above half) inside, with m_per_px and origin_m as in a mask edit

const KINDS: Array[String] = ["water_line", "water_area", "water_spring", "water_dry"]
const SHAPES: Array[String] = ["circle", "polygon_m", "image"]
const LINE_CUT_M := 4.0
const AREA_CUT_M := 8.0


static func check(r: GroundRecipe, edit: Dictionary, path: String) -> void:
	var before := r.errors.size()
	if not r.data.has("water"):
		r._fail("kind", "'%s' needs a water block in recipe.json" % edit.kind)
	match edit.kind:
		"water_line":
			r._only_keys(edit, "", ["kind", "points_m", "width_m", "depth_m", "flow_m3s", "deepest_cut_m"])
			_points(r, edit.get("points_m"), "points_m", 2)
			for key: String in ["width_m", "depth_m", "deepest_cut_m"]:
				if edit.has(key):
					r._number(edit, key, "", 0.05)
			if edit.has("flow_m3s"):
				r._number(edit, "flow_m3s", "", 0.0)
		"water_area":
			r._only_keys(edit, "", ["kind", "depth_m", "level_m", "deepest_cut_m", "m_per_px", "origin_m"] + SHAPES)
			r._number(edit, "depth_m", "", 0.1)
			if edit.has("level_m"):
				r._number(edit, "level_m", "")
			if edit.has("deepest_cut_m"):
				r._number(edit, "deepest_cut_m", "", 0.1)
		"water_spring":
			r._only_keys(edit, "", ["kind", "at_m", "flow_m3s"])
			EditChecks._xz(r, edit.get("at_m"), "at_m", true)
			if r._number(edit, "flow_m3s", "", 0.0) == 0.0:
				r._fail("flow_m3s", "must be above 0")
		"water_dry":
			r._only_keys(edit, "", ["kind", "m_per_px", "origin_m"] + SHAPES)
	var made := edit.merged({"file": path, "name": path.get_file().get_basename()})
	if edit.kind in ["water_area", "water_dry"]:
		_shape(r, edit, path, made)
	if r.errors.size() == before:
		r.water_edits.append(made)


static func _points(r: GroundRecipe, points: Variant, path: String, least: int) -> void:
	if not points is Array or points.size() < least:
		r._fail(path, "required: at least %d points [[x, z], ...]" % least)
		return
	for i in points.size():
		EditChecks._xz(r, points[i], "%s[%d]" % [path, i], true)


static func _shape(r: GroundRecipe, edit: Dictionary, path: String, made: Dictionary) -> void:
	var given := SHAPES.filter(func(each: String) -> bool: return edit.has(each))
	if given.size() != 1:
		r._fail("", "give its shape as exactly one of: " + ", ".join(SHAPES))
		return
	match given[0]:
		"circle":
			if not edit.circle is Dictionary:
				r._fail("circle", "must be {centre_m, radius_m}")
				return
			r._only_keys(edit.circle, "circle", ["centre_m", "radius_m"])
			EditChecks._xz(r, edit.circle.get("centre_m"), "circle.centre_m", true)
			r._number(edit.circle, "radius_m", "circle", 2.0)
		"polygon_m":
			_points(r, edit.polygon_m, "polygon_m", 3)
		"image":
			r._number(edit, "m_per_px", "", 0.001)
			EditChecks._xz(r, edit.get("origin_m"), "origin_m")
			var image := EditChecks._grey_image(r, edit, path)
			if image:
				made.pixels = {"width": image.get_width(), "height": image.get_height(), "values": image.get_data()}
	if given[0] != "image":
		for key: String in ["m_per_px", "origin_m"]:
			if edit.has(key):
				r._fail(key, "only goes with an image")
