extends "worker.gd"
## Records where the ships really run on a trained line (BakedRacingLine.driven):
## solo laps at each level's skills, averaged. Run after any change to the line,
## the grips or the careful spots.
## Env: CS_TRACK, CS_LINE (res path, saved in place), CS_SHIP.
const LEVELS := {"hard": [0.8, 0.9, 1.0], "medium": [0.75, 0.85, 0.95], "easy": [0.65, 0.75, 0.85]}

func _ready() -> void:
	record_path = true
	await _load_track()
	var grips := {"hard": 0.0, "medium": profile.ai_medium_corner_grip, "easy": profile.ai_easy_corner_grip}
	var channels := [base.lateral_offsets, base.target_speeds, base.style_airbrake, base.style_reserve,
			base.style_lookahead, base.style_sensitivity]
	var runs := []
	for level in LEVELS:
		for skill in LEVELS[level]:
			runs.append([floorf(grips[level]) * 1000.0 + skill, channels])   # whole grips only, see worker.gd
	var laps := await _drive(runs)
	var eased := {}
	for i in LEVELS.size():
		var level: String = LEVELS.keys()[i]
		var paths := []
		for k in 3:
			if laps[i * 3 + k].ok:
				paths.append(_filled(laps[i * 3 + k].path))
		if paths.is_empty():
			print("DRIVEN %s %s: no lap finished" % [OS.get_environment("CS_TRACK"), level])
			continue
		var mean := _mean(paths)
		var beside := 0.0
		for j in mean.size(): beside = maxf(beside, absf(mean[j] - base.lateral_offsets[j]))
		print("DRIVEN %s %s %s: %d laps, up to %.1f m beside the line" % [OS.get_environment("CS_TRACK"), OS.get_environment("CS_SHIP"), level, paths.size(), beside])
		if level == "hard": base.driven = mean
		else: eased[grips[level]] = mean
	base.driven_eased = eased
	print("DRIVEN saved ", ResourceSaver.save(base, OS.get_environment("CS_LINE")))
	get_tree().quit()

## Samples the ship flew past between two ticks get the value before them.
func _filled(path: PackedFloat32Array) -> PackedFloat32Array:
	var last := NAN
	for i in range(-path.size(), path.size()):
		if is_nan(path[i]): path[i] = last
		else: last = path[i]
	return path

func _mean(paths: Array) -> PackedFloat32Array:
	var n: int = paths[0].size()
	var out := PackedFloat32Array(); out.resize(n)
	for i in n:
		for p in paths:
			for k in range(-2, 3): out[i] += p[posmod(i + k, n)] / (5.0 * paths.size())
	return out
