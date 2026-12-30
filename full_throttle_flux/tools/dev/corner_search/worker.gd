extends Node
## Evaluation server for the corner search: drives batches of solo AI ships,
## each on its own racing line, and reports 50 m split times and wall ticks.
## Env: CS_DIR (exchange folder), CS_ID (worker), CS_TRACK, CS_LINE,
## CS_SHIP.
## Job  <id>.job : int32 count, then per run float32 skill, float32 tow, 6 arrays of n.
## Whole thousands in the skill are a corner grip limit (Medium, Easy): 154000.95.
## Tow 0..1 is the slipstream the ship has on every straight, as if it followed
## another one all the way to the bend: races reach the bends faster than solo laps.
## Reply <id>.res: per run float32 ok, then 3 arrays of MARKS (time, speed, wall ticks).
const LEAD := 700.0
const MARK := 50.0
const TOW_BEND := 0.004   ## 1/m; the leader is out of line in anything tighter
var track: Node
var helper: TrackSplineHelper
var base: BakedRacingLine
var profile: ShipProfile
var L: float
var marks: int
var record_path := false   ## also keep each ship's lateral per line sample ("path")

func _ready() -> void:
	await _load_track()
	var stem := OS.get_environment("CS_DIR").path_join(OS.get_environment("CS_ID"))
	var f := FileAccess.open(stem + ".ready", FileAccess.WRITE); f.store_float(L); f.close()
	await _serve(stem)

func _load_track() -> void:
	profile = load("res://resources/ships/%s.tres" % OS.get_environment("CS_SHIP"))
	track = load("res://scenes/tracks/%s.tscn" % OS.get_environment("CS_TRACK")).instantiate()
	add_child(track)
	for i in 90: await get_tree().physics_frame
	helper = TrackSplineHelper.new(track)
	base = ResourceLoader.load(OS.get_environment("CS_LINE"), "", ResourceLoader.CACHE_MODE_IGNORE)
	base.precise_tracking = true
	L = helper.total_length
	marks = int(L / MARK)
	Engine.time_scale = 8.0
	Engine.physics_ticks_per_second = 480
	Engine.max_physics_steps_per_frame = 16

func _serve(stem: String) -> void:
	var f: FileAccess
	var idle := Time.get_ticks_msec()
	while true:
		if Time.get_ticks_msec() - idle > 300000: get_tree().quit(); return
		if FileAccess.file_exists(stem + ".quit"): get_tree().quit(); return
		if not FileAccess.file_exists(stem + ".job"):
			OS.delay_msec(5); await get_tree().process_frame; continue
		f = FileAccess.open(stem + ".job", FileAccess.READ)
		if f == null: OS.delay_msec(5); continue
		var runs := []
		var n := base.sample_count
		for i in f.get_32():
			var skill := f.get_float()
			var tow := f.get_float()
			var a := []
			for k in 6: a.append(f.get_buffer(n * 4).to_float32_array())
			runs.append([skill, a, tow])
		f.close()
		while FileAccess.file_exists(stem + ".job"):
			DirAccess.remove_absolute(stem + ".job"); OS.delay_msec(2)
		var out: Array = await _drive(runs)
		f = FileAccess.open(stem + ".tmp", FileAccess.WRITE)
		for r in out:
			f.store_float(1.0 if r.ok else 0.0)
			for k in ["t", "v", "w"]: f.store_buffer((r[k] as PackedFloat32Array).to_byte_array())
		f.close()
		while DirAccess.rename_absolute(stem + ".tmp", stem + ".res") != OK: OS.delay_msec(5)
		idle = Time.get_ticks_msec()

func _drive(runs: Array) -> Array:
	var ships := []; var ais := []; var st := []
	var o0 := 1.0 - LEAD / L
	for r in runs:
		var line: BakedRacingLine = base.duplicate(true)
		line.lateral_offsets = r[1][0]; line.target_speeds = r[1][1]; line.style_airbrake = r[1][2]
		line.style_reserve = r[1][3]; line.style_lookahead = r[1][4]; line.style_sensitivity = r[1][5]
		# Belongs to the line in the file, not to this one.
		line.driven = PackedFloat32Array(); line.driven_eased = {}
		var s := AILineTrainer.spawn_ship(profile)
		var p := helper.spline_offset_to_world_with_lateral(o0, line.get_lateral_at(o0), true)
		var q := helper.spline_offset_to_world_with_lateral(o0 + 4.0 / L, line.get_lateral_at(o0 + 4.0 / L), true)
		var up := helper.get_up_at_offset(o0, true).normalized()
		var hit := get_viewport().find_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(p + up * 15.0, p - up * 15.0, 1))
		if hit: p = hit.position; up = hit.normal
		s.transform = Transform3D(Basis.looking_at((q - p).slide(up), up), p + up * 1.5)
		add_child(s)
		s.remove_from_group("ship_contacts")
		s.ai_controlled = true
		s.hover_ray.force_raycast_update()
		s.velocity = -s.global_basis.z * 0.9 * line.get_speed_at(o0)
		s.settle_on_surface()
		s.reset_physics_interpolation()
		s.velocity = -s.global_basis.z * 0.9 * line.get_speed_at(o0)
		var ai := AIShipController.new()
		ai.ship = s; ai.skill_level = fmod(r[0], 1000.0); ai.corner_grip = floorf(r[0] / 1000.0); ai.avoidance_enabled = false
		add_child(ai)
		ai.prefer_trained_line = false
		ai.initialize(track, line)
		ai.control_decider._wobble_phase = 0.0
		ships.append(s); ais.append(ai)
		var d := {"ok": false, "x": -LEAD, "o": o0, "next": 0, "t": PackedFloat32Array(), "v": PackedFloat32Array(), "w": PackedFloat32Array(), "respawn": false}
		for k in ["t", "v", "w"]: d[k].resize(marks + 1)
		if record_path:
			d.path = PackedFloat32Array(); d.path.resize(base.sample_count); d.path.fill(NAN)
		s.ship_respawned.connect(func(): d.respawn = true)
		d.line = line; d.tow = r[2] if r.size() > 2 else 0.0
		st.append(d)
	var t := 0.0
	var live := runs.size()
	while live > 0 and t < 110.0:
		await get_tree().physics_frame
		t += 1.0 / 60.0
		for i in ships.size():
			var d: Dictionary = st[i]
			if d.ok or d.respawn and not d.has("dead"):
				if d.respawn and not d.ok: d["dead"] = true; live -= 1
				continue
			if d.has("dead"): continue
			var o := _progress(ships[i].global_position)
			var dx: float = (fposmod(o - d.o + 0.5, 1.0) - 0.5) * L
			if d.tow > 0.0:
				# Builds up and fades at the rates of a real tow (ShipSlipstream).
				var n := base.sample_count
				var bend: float = d.line.curvatures[int(fposmod(o, 1.0) * n) % n]
				var want: float = d.tow if ships[i].jump == null and ships[i].is_grounded and bend < TOW_BEND else 0.0
				ships[i].slipstream = move_toward(ships[i].slipstream, want,
						(ShipSlipstream.RISE_RATE if want > ships[i].slipstream else ShipSlipstream.FALL_RATE) / 60.0)
			var x0: float = d.x
			d.x += dx; d.o = o
			while d.next <= marks and d.x >= _mark(d.next) and dx > 0.0:
				d.t[d.next] = t - (d.x - _mark(d.next)) / dx / 60.0
				d.v[d.next] = ships[i].velocity.length()
				d.next += 1
			if record_path and x0 >= 0.0:
				d.path[int(fposmod(o, 1.0) * base.sample_count) % base.sample_count] = helper.calculate_lateral_offset(ships[i].global_position, o, true)
			if x0 >= 0.0:
				for k in ships[i].get_slide_collision_count():
					if absf(ships[i].get_slide_collision(k).get_normal().dot(Vector3.UP)) < 0.5:
						d.w[clampi(int(d.x / MARK), 0, marks)] += 1.0; break
			if d.next > marks:
				d.ok = true; live -= 1
				ships[i].process_mode = Node.PROCESS_MODE_DISABLED
				ais[i].process_mode = Node.PROCESS_MODE_DISABLED
	for a in ais: a.free()
	for s in ships: s.free()
	return st

## Lap position 0..1, refined along the tangent (the helper's own is stepped).
func _progress(p: Vector3) -> float:
	var o := helper.world_to_spline_offset(p)
	return o + clampf((p - helper.spline_offset_to_world(o)).dot(helper.get_tangent_at_offset(o)), -15.0, 15.0) / L

## Metres from the start line of mark k; the last one is the full lap.
func _mark(k: int) -> float:
	return L if k == marks else k * MARK
