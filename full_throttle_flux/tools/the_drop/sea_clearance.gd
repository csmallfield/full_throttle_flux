extends SceneTree
## How high can the sea come under the road? First half: writes the real road and wall meshes near the sea, and the waves there in every wind,
## to res://.godot/the_drop_sea/. sea_clearance.py works out the rest and says pass or fail.
##
##   godot --path . -s res://tools/the_drop/sea_clearance.gd      (needs a window: CSG meshes)
##   python tools/the_drop/sea_clearance.py
##
## Both take the word storm (here after a --) for the sea of a weather with sea_storm, at its wildest: drop_storm_sea.res and drop_storm.gd.
##
## Run both after any change to the track's low stretch, drop_sea_map.res or drop_sea.gd's strength, swell_m and wind_mps; and both for the
## storm after one to the low stretch, config "storm_sea", drop_storm_sea.res or drop_storm.gd's numbers.

const TRACK := "res://scenes/tracks/test_circuit_7_live.tscn"
const PARTS := ["groundGeo", "wallLeftGeo", "wallRightGeo"]
const OUT := "res://.godot/the_drop_sea"
const LOW := 6.0         ## Triangles that come closer than this to the sea are looked at.
const LOW_STORM := 22.0
const WILDEST := 3.0     ## WeatherPreset.sea_storm's most.
const WAYS := 16         ## Wind directions.


func _initialize() -> void:
	var track: Node3D = load(TRACK).instantiate()
	root.add_child(track)
	for i in 4:
		await process_frame
	var sea: Node3D = track.find_child("Sea", true, false)
	var wild := "storm" in OS.get_cmdline_user_args()
	var name := "storm_clear" if wild else "clear"
	var lowest := LOW_STORM if wild else LOW
	var waves: RefCounted = sea.waves
	if wild:
		var storm: GDScript = load("res://scenes/tracks/the_drop/land/sea/drop_storm.gd")
		waves = storm.make_waves(storm.lay(sea.map))
	waves.ready_for_heights()
	var level: float = waves.level
	var triangles := PackedFloat32Array()
	var box := Rect2()
	for part: String in PARTS:
		var csg := track.find_child(part, true, false) as CSGShape3D
		var mesh := csg.bake_static_mesh()
		for s in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(s)
			var vs: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] else PackedInt32Array(range(vs.size()))
			for i in range(0, ids.size(), 3):
				var p: Array[Vector3] = [csg.global_transform * vs[ids[i]], csg.global_transform * vs[ids[i + 1]], csg.global_transform * vs[ids[i + 2]]]
				if minf(minf(p[0].y, p[1].y), p[2].y) > level + lowest:
					continue
				for v in p:
					triangles.append_array([v.x, v.y, v.z])
					var at := Rect2(v.x, v.z, 0, 0)
					box = box.merge(at) if box.size != Vector2.ZERO or box.position != Vector2.ZERO else at
	_store(name + "_triangles.f32", triangles.to_byte_array())
	box = box.grow(20.0 if wild else 4.0)
	var from := Vector2i(box.position.floor())
	var size := Vector2i(box.size.ceil())
	var cases: Array[Dictionary] = []
	for way in WAYS:
		cases.append({"way": TAU * way / WAYS, "strength": WILDEST if wild else sea.strength.y})
	var usual: Vector3 = sea.usual_wind
	cases.append({"way": Vector2(usual.x, usual.y).angle(), "strength": WILDEST if wild else sea.sea_strength(usual.z)})
	var about := {"level": level, "from": [from.x, from.y], "size": [size.x, size.y], "swell_m": waves.swell_m, "cases": []}
	var random := RandomNumberGenerator.new()
	random.seed = 7
	for k in cases.size():
		var case := cases[k]
		waves.set_weather(Vector2.from_angle(case.way), case.strength)
		var rows := PackedFloat32Array()
		for j in size.y:
			for i in size.x:
				var xz := Vector2(from.x + i, from.y + j)
				var place: Vector4 = waves.place_at(xz)
				var shelter: Vector2 = waves.shelter_at(xz)
				var shares: Vector4 = waves.shares_at(place, shelter, waves.surf())
				# the coast's waves run to a clock of their own, so they're taken at their very highest: size 1.3, on the crest
				var high: float = waves._high(shelter)
				var shoal := clampf(pow(9.0 / maxf(place.x, 0.5), 0.25), 1.0, 1.5)
				var most := 0.78 * maxf(place.x, 0.0)
				var run_up := 0.32 * high * lerpf(1.0, 0.62, smoothstep(1.5, 5.5, high)) * (1.0 - smoothstep(0.0, 1.1 * high + 0.1, place.x))
				var tall: float = waves._held(high * shoal * 1.3, most) + run_up * 1.3
				var there: float = waves._inshore(place.y, waves.surf()) * smoothstep(0.0, 0.8, Vector2(place.z, place.w).length())
				rows.append_array([shares.x, shares.y, shares.z, shares.w, tall * there, place.x])
				if wild:      # and the way they go
					var way := Vector2(place.z, place.w)
					rows.append_array([way.x, way.y])
		_store(name + "_%02d.f32" % k, rows.to_byte_array())
		# some heights as the game's own code has them, open sea only, for the other half to check itself against
		var checks := []
		for c in 40:
			var i := random.randi_range(0, size.x - 1)
			var j := random.randi_range(0, size.y - 1)
			var n := random.randi_range(0, 32767)
			var xz := Vector2(from.x + i, from.y + j)
			var place: Vector4 = waves.place_at(xz)
			waves._coast = Vector2.ZERO
			var lift: Vector3 = waves.lift_at(xz, n * 0.125)
			var sunk: float = (1.5 + minf(waves.surf(), 1.0)) * (1.0 - waves._ends(place.y))
			waves.set_weather(Vector2.from_angle(case.way), case.strength)
			checks.append([i, j, n, lift.x, lift.y + sunk, lift.z])
		var numbers: Dictionary = waves.numbers()
		about.cases.append({"way_deg": rad_to_deg(case.way), "strength": case.strength, "numbers": numbers, "checks": checks})
	var file := FileAccess.open(OUT + "/%s.json" % name, FileAccess.WRITE)
	file.store_string(JSON.stringify(about, "", true, true))
	file.close()
	print("SEA CLEARANCE" + (", STORM" if wild else "") + ": %d triangles, %d points, %d winds written" % [triangles.size() / 9, size.x * size.y, cases.size()])
	quit()


func _store(file: String, bytes: PackedByteArray) -> void:
	var to := FileAccess.open(OUT.path_join(file), FileAccess.WRITE)
	to.store_buffer(bytes)
	to.close()
