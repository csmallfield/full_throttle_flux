extends SceneTree
## When waves reach the places where they beat on something, and where the shore is: for the storm's sound (drop_storm_sound.gd).
##
##   godot --headless --path . -s res://tools/the_drop/bake_storm_shore.gd              after bake_storm_sea.gd, or a change of UNEVEN in drop_storm.gd
##   godot --headless --path . -s res://tools/the_drop/bake_storm_shore.gd -- check     is the file still right?
##
## Out: scenes/tracks/the_drop/land/sea/drop_storm_shore.res

const OUT := "res://scenes/tracks/the_drop/land/sea/drop_storm_shore.res"
const DropStormShore := preload("res://scenes/tracks/the_drop/land/sea/drop_storm_shore.gd")
const SQUARE := 64.0       ## The shore's pieces, metres.


func _initialize() -> void:
	await process_frame
	var DropStorm: GDScript = load("res://scenes/tracks/the_drop/land/sea/drop_storm.gd")
	var places: Resource = load(DropStorm.MAP)
	var waves: RefCounted = DropStorm.make_waves(DropStorm.lay(load("res://scenes/tracks/the_drop/land/sea/drop_sea_map.res")))
	waves.set_weather(_way(), load("res://resources/weather/storm_the_drop.tres").sea_storm)
	waves.ready_for_heights()
	var made := DropStormShore.new()
	for place: Vector4 in places.steep:
		var xz := Vector2(place.x, place.y)
		made.high.append(waves._high(waves.shelter_at(xz)))
		made.turns.append(waves.place_at(xz).y / waves.PERIOD + 0.55 * (waves.noise(xz / 150.0 + Vector2(7.3, 1.9)) - 0.5)
				+ waves.uneven.x * 0.34 * (waves.noise(xz / 47.0 + Vector2(2.7, 5.1)) - 0.5))
	# water next to land
	var squares: Dictionary[Vector2i, Vector3] = {}
	var side: int = waves._side
	var wet := func(i: int, j: int) -> bool: return waves._places[(j * side + i) * 4] > 0.3
	for j in range(1, side - 1):
		for i in range(1, side - 1):
			if wet.call(i, j) and not (wet.call(i + 1, j) and wet.call(i - 1, j) and wet.call(i, j + 1) and wet.call(i, j - 1)):
				var at: Vector2 = waves._corner + Vector2(i, j) * waves._step
				squares[Vector2i((at / SQUARE).floor())] = squares.get(Vector2i((at / SQUARE).floor()), Vector3.ZERO) + Vector3(at.x, at.y, 1.0)
	for sum: Vector3 in squares.values():
		made.shore.append(Vector3(sum.x / sum.z, sum.y / sum.z, sum.z * waves._step))
	if "check" in OS.get_cmdline_user_args():
		var old: Resource = load(OUT)
		var off := 0.0 if old.turns.size() == made.turns.size() and old.shore.size() == made.shore.size() else INF
		for k in mini(old.turns.size(), made.turns.size()):
			off = maxf(off, absf(old.turns[k] - made.turns[k]) * waves.PERIOD)
		# and the same as the waves themselves say, at any moment
		for k in range(0, made.turns.size(), 7):
			waves.clock = 100.0 + k * 1.37
			var turns: float = waves.beat_at(waves.clock).x + made.turns[k]
			turns += 0.9 / TAU * sin(turns * TAU) - 0.25
			var apart: float = absf(fposmod(turns, 1.0) * waves.PERIOD - waves.hit_at(Vector2(places.steep[k].x, places.steep[k].y)).x)
			off = maxf(off, minf(apart, waves.PERIOD - apart))
		print("STORM SHORE: %s, waves come at most %.4f s off" % ["PASS" if off < 0.01 else "FAIL: bake it again", off])
	else:
		print("STORM SHORE BAKED: %d places, %d pieces of shore, %s" % [made.turns.size(), made.shore.size(), error_string(ResourceSaver.save(made, OUT, ResourceSaver.FLAG_COMPRESS))])
	quit()


# The way the storm's wind blows, as EnvironmentState._wind_dir_for has it from the track's sky.
func _way() -> Vector2:
	var track: Node = load("res://scenes/tracks/test_circuit_7_live.tscn").instantiate()
	var way := Vector2(0.0, -1.0)
	for each in track.find_children("*", "", true, false):
		if each is UtopiaSkyController:
			var r := deg_to_rad(each.wind_direction_deg)
			way = Vector2(sin(r), -cos(r))
	track.free()
	return way
