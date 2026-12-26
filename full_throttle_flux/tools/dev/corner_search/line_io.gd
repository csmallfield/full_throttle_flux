extends Node
## Two jobs for the Python side, chosen by CS_JOB. Env: CS_TRACK, CS_SHIP, CS_OUT.
##   geometry  CS_N samples of the road frame: centre and unit-right, float32
##   export    CS_IN (6 x n float32), CS_LAP and optionally CS_ALT (alternates,
##             json) into a trained-line resource

func _ready() -> void:
	var id := OS.get_environment("CS_TRACK")
	var track: Node = load("res://scenes/tracks/%s.tscn" % id).instantiate()
	add_child(track)
	for i in 10: await get_tree().physics_frame
	var h := TrackSplineHelper.new(track)
	if OS.get_environment("CS_JOB") == "geometry":
		_geometry(h)
	else:
		_export(h, id)
	get_tree().quit()

func _geometry(h: TrackSplineHelper) -> void:
	var n := int(OS.get_environment("CS_N"))
	var a := PackedFloat32Array()
	for i in n:
		var o := float(i) / n
		var c := h.spline_offset_to_world_with_lateral(o, 0.0, true); var r := h.spline_offset_to_world_with_lateral(o, 1.0, true) - c
		a.append_array([c.x, c.y, c.z, r.x, r.y, r.z])
	FileAccess.open(OS.get_environment("CS_OUT"), FileAccess.WRITE).store_buffer(a.to_byte_array())

func _export(h: TrackSplineHelper, id: String) -> void:
	var prof: ShipProfile = load("res://resources/ships/%s.tres" % OS.get_environment("CS_SHIP"))
	var line: BakedRacingLine = load(AILineTrainer.trained_path(id, prof.ship_id)).duplicate(true)
	var raw := FileAccess.get_file_as_bytes(OS.get_environment("CS_IN")).to_float32_array()
	var n := line.sample_count
	assert(raw.size() == 6 * n)
	var keys := ["lateral_offsets", "target_speeds", "style_airbrake", "style_reserve", "style_lookahead", "style_sensitivity"]
	for k in 6: line.set(keys[k], raw.slice(k * n, (k + 1) * n))
	var pts := PackedVector3Array(); var ups := PackedVector3Array(); var seg := PackedFloat32Array()
	for i in n:
		var o := float(i) / n
		pts.append(h.spline_offset_to_world_with_lateral(o, line.lateral_offsets[i], true))
		ups.append(h.get_up_at_offset(o, true))
	for i in n: seg.append(pts[i].distance_to(pts[(i + 1) % n]))
	var b := AIRacingLineBaker.new()
	var old := line.curvatures
	line.curvatures = b._compute_curvatures(pts, seg, ups, b._zone_weights(h, n))
	line.precise_tracking = true
	line.careful_spots = PackedFloat32Array()   # belong to the old line; run spots.py again
	line.is_trained = true
	line.trained_lap_time = float(OS.get_environment("CS_LAP"))
	line.profile_hash = prof.handling_hash()
	if OS.has_environment("CS_ALT"):
		var alt: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("CS_ALT")))
		line.variant_starts = PackedInt32Array(alt.starts); line.variant_zones = PackedInt32Array(alt.zones)
		line.variant_sides = PackedInt32Array(alt.sides); line.variant_costs = PackedFloat32Array(alt.costs)
		var all: Array[PackedFloat32Array] = []
		for d in alt.deltas: all.append(PackedFloat32Array(d))
		line.variant_deltas = all
	line.style_log = PackedStringArray(["corner search: line, speed and controls tuned per corner on driven laps"])
	var total := 0.0
	for s in seg: total += s
	print("EXPORT %s save %d line length %.0f m (spline %.0f), max curvature %.3f -> %.3f" % [id, ResourceSaver.save(line, OS.get_environment("CS_OUT")), total, h.total_length, Array(old).max(), Array(line.curvatures).max()])
