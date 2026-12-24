extends Node
## Race bench: the real game path (GameManager selections -> race_launcher.tscn
## -> RaceMode with 7 AI), measured once the race is running. Unlike gfx_bench,
## this includes the full grid: AI, ship physics, ship FX, HUD, audio.
##
##   godot --path . -s res://tools/dev/race_bench_boot.gd
##
## Env: RB_TRACK (test_circuit_3_live), RB_SHIP (default_racer),
## RB_SECONDS (15), RB_WARMUP (8, from
## the green light), RB_VSYNC (1; 0 = off), RB_FPS (0 = uncapped),
## RB_DIFFICULTY (1), RB_PLAYER_AI (1: the player ship is driven by the AI
## too, so it races with the pack). Prints RACEBENCH lines: FPS, frame time
## percentiles, the frame's phases (physics scripts, physics step, process,
## draw, wait) from our own timestamps, GPU time, ticks per frame, node and
## collision counts. The "cpu process / physics" line is Godot's TIME_*
## monitors: the worst frame of the last second, so a noisy upper bound.
##
## RB_DUMP = a file to write every measured frame to (frame ms, physics ticks,
## physics ms, process ms, draw + present ms, GPU ms), for finding hitches.
## RB_OUT = a file the RACEBENCH lines are appended to. Use it, with stdout
## sent to nul: a piped stdout makes every print() in the game take ~30 ms.
## RB_HITCH=1 prints, for every frame whose scripts take over RB_HITCH_MS (12),
## which part of the scene tree the time went to.
## RB_WINDOW = fullscreen | exclusive | maximized (default: the project's window).
##
## Modes:
##   RB_NOFX=1    strip the v35 ship FX (ShipFx, ShipEnvProbe) at the green
##                light, for an A/B
##   RB_SCRAPE=1  every ship scrapes and hits a wall all the time: the worst
##                case for sparks, scrape marks, flashes and wall dust
##   RB_PROFILE=1 then switch off each script's _process / _physics_process
##                (and pause 3D audio and particles) in turn, and print what
##                each saves; noisy (the pack moves through the scenery), so
##                read only the big numbers
##   RB_EMPTY=1   the track scene alone with a fixed camera, no race
##
## Found with it (v38 merge, Xeon W-2265 + RTX 3080, Utopia): CPU-bound at
## ~40 fps; without ship FX 59 fps (vsync-locked). Trail ribbons ~3 ms/frame,
## ShipFx ~2 ms/frame, AI ~2.5 ms/tick.

## Frame phases from our own timestamps (Godot's TIME_* monitors report the
## worst frame of the last second, refreshed once a second). Main loop order:
## each physics tick (physics_frame -> _physics_process scripts -> server
## step), then process_frame -> _process scripts, then frame_pre_draw -> draw
## -> frame_post_draw, then present / vsync / input.
var _phase_on := false
var _phase_frames := 0
var _ph_scripts := 0.0
var _ph_step := 0.0
var _ph_ticks := 0.0
var _ph_proc := 0.0
var _ph_draw := 0.0
var _ph_wait := 0.0
var _t_tick := 0
var _t_scripts_end := 0
var _t_frame_start := 0
var _t_proc := 0
var _t_pre := 0
var _t_post := 0
var _tail: Node


func _start_phases() -> void:
	_tail = Node.new()
	_tail.set_script(_TailScript)
	_tail.process_physics_priority = 1000000
	_tail.bench = self
	add_child(_tail)
	get_tree().physics_frame.connect(_on_physics_frame)
	get_tree().process_frame.connect(_on_process_frame)
	RenderingServer.frame_pre_draw.connect(func():
		_t_pre = Time.get_ticks_usec()
		if _hitch:
			_report_hitch(_t_pre))
	RenderingServer.frame_post_draw.connect(_on_post_draw)
	_phase_on = true


func _on_physics_frame() -> void:
	var now := Time.get_ticks_usec()
	if _t_scripts_end > _t_tick and _t_tick > _t_post:
		_ph_step += (now - _t_scripts_end) / 1000.0   # previous tick's server step
	if _t_frame_start <= _t_post:
		_t_frame_start = now
	_t_tick = now


## RB_SCRAPE=1: every ship scrapes a wall on every tick and hits one three
## times a second (the signals ShipImpacts listens to), for the worst case of
## sparks, marks, flashes and wall dust.
func _scrape_all() -> void:
	var tick := Engine.get_physics_frames()
	for ship in get_tree().get_nodes_in_group(ShipContactResolver.GROUP):
		var s := ship as ShipController
		if s == null:
			continue
		var side: Vector3 = s.global_transform.basis.x
		var point: Vector3 = s.global_position + side * 1.5
		var speed: float = s.velocity.length()
		s.wall_scrape.emit(point, -side, speed, 2.0)
		if (tick + s.get_index()) % 20 == 0:
			s.wall_hit.emit(point, -side, speed, 25.0)


func _scripts_done() -> void:
	_t_scripts_end = Time.get_ticks_usec()
	if _phase_on:
		_ph_scripts += (_t_scripts_end - _t_tick) / 1000.0
		_ph_ticks += 1.0


func _on_process_frame() -> void:
	_t_proc = Time.get_ticks_usec()
	if _phase_on and _t_scripts_end > _t_post and _t_tick > _t_post:
		_ph_step += (_t_proc - _t_scripts_end) / 1000.0   # last tick's server step


func _on_post_draw() -> void:
	var now := Time.get_ticks_usec()
	if _phase_on and _t_post > 0:
		var start := _t_frame_start if _t_frame_start > _t_post else _t_proc
		_ph_wait += (start - _t_post) / 1000.0
		_ph_proc += (_t_pre - _t_proc) / 1000.0
		_ph_draw += (now - _t_pre) / 1000.0
		_phase_frames += 1
	_t_post = now


const _MarkScript := preload("res://tools/dev/race_bench_mark.gd")
var _marks: Array = []
var _hitch := false
var _hitch_ms := 12.0


## RB_HITCH=1: a mark after every child of the root, of the race scene and of
## the race scene's children. A frame whose process phase runs over
## RB_HITCH_MS (12) prints where the time went.
func _start_hitch() -> void:
	_hitch_ms = float(_env("RB_HITCH_MS", "12"))
	var parents: Array[Node] = [get_tree().root, get_tree().current_scene]
	for c in get_tree().current_scene.get_children():
		if c.get_child_count() > 0 and c.get_child_count() < 40:
			parents.append(c)
	# RB_HITCH_IN = a node name: mark its children and grandchildren too.
	for deep_name in _env("RB_HITCH_IN", "-").split(","):
		var deep := get_tree().root.find_child(deep_name, true, false)
		if deep:
			parents.append(deep)
			for c in deep.get_children():
				if c.get_child_count() > 0 and c.get_child_count() < 200:
					parents.append(c)
	for parent in parents:
		if parent != get_tree().root:
			# The parent's own _process ends where its first child's begins.
			var own := Node.new()
			own.set_script(_MarkScript)
			own.bench = self
			own.label = "%s (itself)" % parent.name
			parent.add_child(own)
			parent.move_child(own, 0)
		for c in parent.get_children():
			if c == self or c.get_script() == _MarkScript:
				continue
			var m := Node.new()
			m.set_script(_MarkScript)
			m.bench = self
			m.label = String(parent.get_path_to(c)) if parent == get_tree().root else "%s/%s" % [parent.name, c.name]
			parent.add_child(m)
			parent.move_child(m, c.get_index() + 1)
	_hitch = true


func _report_hitch(pre: int) -> void:
	var total := (pre - _t_proc) / 1000.0
	if total >= _hitch_ms:
		var parts := PackedStringArray()
		var prev := _t_proc
		var before := "(frame start)"
		for m in _marks:
			if (m[1] - prev) / 1000.0 >= 1.0:
				parts.append("between [%s] and [%s] %.1f" % [before, m[0], (m[1] - prev) / 1000.0])
			prev = m[1]
			before = m[0]
		parts.append("after the last node (timers, tweens, deferred calls) %.1f" % ((pre - prev) / 1000.0))
		_say("RACEBENCH HITCH process %.1f ms: %s" % [total, ", ".join(parts)])
	_marks.clear()


const _TailScript := preload("res://tools/dev/race_bench_tail.gd")


## Prints, and appends to RB_OUT if that is set. Run with stdout sent to
## nul and read RB_OUT: when stdout is a pipe or a file, every print() in the
## game blocks for about 30 ms on Windows, which shows up as hitches that a
## normally started game doesn't have.
func _say(line: String) -> void:
	print(line)
	var path := _env("RB_OUT", "")
	if path == "":
		return
	var f := FileAccess.open(path, FileAccess.READ_WRITE) if FileAccess.file_exists(path) else FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.seek_end()
		f.store_line(line)
		f.close()


func _env(k: String, d: String) -> String:
	var v := OS.get_environment(k)
	return v if v != "" else d


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var track_id := _env("RB_TRACK", "test_circuit_3_live")
	if _env("RB_VSYNC", "1") == "0":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = int(_env("RB_FPS", "0"))
	match _env("RB_WINDOW", ""):
		"fullscreen": DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		"exclusive": DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
		"maximized": DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
	if _env("RB_EMPTY", "0") == "1":
		await _empty_track(track_id)
		return
	GameManager.select_mode("race")
	GameManager.select_track_by_id(track_id)
	GameManager.select_ship_by_id(_env("RB_SHIP", "default_racer"))
	GameManager.select_race_difficulty(int(_env("RB_DIFFICULTY", "1")))
	get_tree().change_scene_to_file("res://scenes/race_launcher.tscn")

	# Wait for the green light.
	var started := false
	var t_wait := Time.get_ticks_msec()
	while not started and Time.get_ticks_msec() - t_wait < 60000:
		await get_tree().process_frame
		var player := _find_player()
		if player and "controls_locked" in player:
			started = not player.controls_locked
		elif player:
			started = Time.get_ticks_msec() - t_wait > 12000
	if not started:
		_say("RACEBENCH could not detect the race start")
		get_tree().quit(1)
		return
	var player := _find_player()
	if player and _env("RB_PLAYER_AI", "1") == "1":
		_drive_player(player)

	if _env("RB_NOFX", "0") == "1":
		# A/B: the race without v35 ship FX (ribbons, thrust, dust, sparks)
		# and without the env probes that feed them.
		for fx in get_tree().root.find_children("*", "ShipFx", true, false):
			fx._unbind()
			fx.set_process(false)
		for pr in get_tree().root.find_children("*", "ShipEnvProbe", true, false):
			pr.set_physics_process(false)
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	var warm := float(_env("RB_WARMUP", "8"))
	var secs := float(_env("RB_SECONDS", "15"))
	var t0 := Time.get_ticks_usec()
	while (Time.get_ticks_usec() - t0) / 1e6 < warm:
		await get_tree().process_frame

	if _env("RB_SCRAPE", "0") == "1":
		get_tree().physics_frame.connect(_scrape_all)
	_start_phases()
	if _env("RB_HITCH", "0") == "1":
		_start_hitch()
	var dts := PackedFloat64Array()
	var proc := 0.0
	var phys := 0.0
	var gpu := 0.0
	var cpu_render := 0.0
	var ribbon_us := 0.0
	var shipfx_us := 0.0
	var dust_us := 0.0
	var n := 0
	var ticks0 := Engine.get_physics_frames()
	var dump: FileAccess = FileAccess.open(_env("RB_DUMP", ""), FileAccess.WRITE) if _env("RB_DUMP", "") != "" else null
	var d_ticks := ticks0
	var d_phys := 0.0
	var d_proc := 0.0
	var d_draw := 0.0
	var last := Time.get_ticks_usec()
	var t1 := last
	while (Time.get_ticks_usec() - t1) / 1e6 < secs:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		dts.append((now - last) / 1000.0)
		last = now
		if dump:
			# frame ms, physics ticks this frame, physics (scripts + step) ms, process ms, draw + present ms, gpu ms
			dump.store_line("%.3f,%d,%.3f,%.3f,%.3f,%.3f" % [dts[-1], Engine.get_physics_frames() - d_ticks,
					_ph_scripts + _ph_step - d_phys, _ph_proc - d_proc, _ph_draw - d_draw,
					RenderingServer.viewport_get_measured_render_time_gpu(vp)])
			d_ticks = Engine.get_physics_frames()
			d_phys = _ph_scripts + _ph_step
			d_proc = _ph_proc
			d_draw = _ph_draw
		proc += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		phys += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		cpu_render += RenderingServer.viewport_get_measured_render_time_cpu(vp)
		if TrailRibbon._frame_usec_frame == Engine.get_process_frames():
			ribbon_us += TrailRibbon.frame_usec
		if ShipFx._frame_usec_frame == Engine.get_process_frames():
			shipfx_us += ShipFx.frame_usec
			dust_us += ShipFx.dust_usec
		n += 1
	var ticks := Engine.get_physics_frames() - ticks0
	_phase_on = false
	var pn := maxf(_phase_frames, 1)
	_say("RACEBENCH   phases per frame (ms): physics scripts %.2f + physics step %.2f (%.2f ticks), process %.2f, draw %.2f, wait/other %.2f" % [
			_ph_scripts / pn, _ph_step / pn, _ph_ticks / pn, _ph_proc / pn, _ph_draw / pn, _ph_wait / pn])
	var sorted := dts.duplicate()
	sorted.sort()
	var elapsed := (Time.get_ticks_usec() - t1) / 1e6
	var size := DisplayServer.window_get_size()
	_say("RACEBENCH %s %dx%d vsync %s: %.1f fps; frame ms p50 %.2f p95 %.2f p99 %.2f max %.1f" % [
			track_id, size.x, size.y, "on" if DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED else "off",
			n / elapsed, sorted[n / 2], sorted[int(n * 0.95)], sorted[int(n * 0.99)], sorted[n - 1]])
	var rvp := get_viewport()
	_say("RACEBENCH   window mode %d, 3D scale %.3f (mode %d) = %dx%d, msaa %d, ssaa %d, taa %s, content scale %.2f" % [
			DisplayServer.window_get_mode(), rvp.scaling_3d_scale, rvp.scaling_3d_mode,
			roundi(size.x * rvp.scaling_3d_scale), roundi(size.y * rvp.scaling_3d_scale),
			rvp.msaa_3d, rvp.screen_space_aa, str(rvp.use_taa), get_window().content_scale_factor])
	var lods := [0, 0, 0, 0]
	for fx in get_tree().root.find_children("*", "ShipFx", true, false):
		lods[int(fx.lod)] += 1
	_say("RACEBENCH   ship FX per frame: ribbons %.2f ms, ShipFx %.2f ms (dust %.2f); ships by LOD [FULL, NEAR, FAR, OFF] %s" % [
			ribbon_us / n / 1000.0, shipfx_us / n / 1000.0, dust_us / n / 1000.0, str(lods)])
	_say("RACEBENCH   cpu process %.2f ms, physics %.2f ms per tick, %.2f ticks/frame (%d Hz); render cpu %.2f ms, gpu %.2f ms; ships %d" % [
			proc / n, phys / n, float(ticks) / n, Engine.physics_ticks_per_second,
			cpu_render / n, gpu / n, get_tree().get_nodes_in_group(ShipContactResolver.GROUP).size()])
	_say("RACEBENCH   objects %d, nodes %d, draw calls %d, primitives %d" % [
			Performance.get_monitor(Performance.OBJECT_COUNT), Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)])
	_say("RACEBENCH   physics: active objects %d, collision pairs %d, islands %d" % [
			Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS),
			Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS),
			Performance.get_monitor(Performance.PHYSICS_3D_ISLAND_COUNT)])
	var kinds := {}
	for co in get_tree().root.find_children("*", "CollisionObject3D", true, false):
		var k: String = co.get_class() + (" monitoring" if co is Area3D and co.monitoring else "")
		kinds[k] = int(kinds.get(k, 0)) + 1
	_say("RACEBENCH   collision objects: %s" % str(kinds))
	var builtin := {}
	for t in ["RayCast3D", "ShapeCast3D", "GPUParticles3D", "CPUParticles3D", "AnimationPlayer",
			"AudioStreamPlayer3D", "OmniLight3D", "SpotLight3D", "MeshInstance3D", "MultiMeshInstance3D", "Label3D"]:
		var all := get_tree().root.find_children("*", t, true, false)
		var on := all.filter(func(x): return x.is_inside_tree() and (not x is Node3D or x.is_visible_in_tree()))
		builtin[t] = "%d (%d active)" % [all.size(), on.size()] if t != "RayCast3D" else \
				"%d (%d enabled)" % [all.size(), all.filter(func(x): return x.enabled).size()]
	_say("RACEBENCH   built-in nodes: %s" % str(builtin))
	if _env("RB_PROFILE", "0") == "1":
		await _profile()
	get_tree().quit(0)


## Per-script cost: switch off each script's _process (then _physics_process)
## on every node that has it, and see how much frame time goes away.
func _profile() -> void:
	var groups := {}
	for n in get_tree().root.find_children("*", "", true, false):
		var s: Script = n.get_script()
		if s == null or n == self:
			continue
		var key := s.resource_path.get_file()
		if not groups.has(key):
			groups[key] = []
		groups[key].append(n)
	var base := await _sample(2.0)
	_say("RACEBENCH PROFILE base: process %.2f ms/frame, physics scripts %.2f ms/tick" % [base.x, base.y])
	var rows := []
	for key in groups:
		var nodes: Array = groups[key]
		var p_on := nodes.filter(func(n): return n.is_processing())
		var f_on := nodes.filter(func(n): return n.is_physics_processing())
		if p_on.is_empty() and f_on.is_empty():
			continue
		var dp := 0.0
		var df := 0.0
		if not p_on.is_empty():
			for n in p_on: n.set_process(false)
			var r := await _sample(2.0)
			for n in p_on: if is_instance_valid(n): n.set_process(true)
			dp = base.x - r.x
		if not f_on.is_empty():
			for n in f_on: n.set_physics_process(false)
			var r := await _sample(2.0)
			for n in f_on: if is_instance_valid(n): n.set_physics_process(true)
			df = base.y - r.y
		rows.append([key, nodes.size(), dp, df])
	# Built-in nodes with internal per-tick work: pause them (PROCESS_MODE_DISABLED).
	for t in ["AudioStreamPlayer3D", "GPUParticles3D"]:
		var all := get_tree().root.find_children("*", t, true, false)
		var modes := all.map(func(x): return x.process_mode)
		for x in all: x.process_mode = Node.PROCESS_MODE_DISABLED
		var r := await _sample(2.0)
		for i in all.size():
			if is_instance_valid(all[i]): all[i].process_mode = modes[i]
		rows.append(["(built-in) " + t, all.size(), base.x - r.x, base.y - r.y])
	rows.sort_custom(func(a, b): return a[2] + a[3] > b[2] + b[3])
	for r in rows:
		_say("RACEBENCH PROFILE %-34s x%-4d process %+.2f ms/frame  physics %+.2f ms/tick" % [r[0], r[1], -r[2], -r[3]])


## RB_EMPTY=1: the track scene alone (no ships, mode, HUD), a fixed camera
## above the start. What the world costs by itself.
func _empty_track(track_id: String) -> void:
	var track: Node = (load("res://scenes/tracks/%s.tscn" % track_id) as PackedScene).instantiate()
	add_child(track)
	var cam := Camera3D.new()
	add_child(cam)
	var grid := track.find_child("StartingGrid", true, false)
	var xf: Transform3D = grid.get_pole_position() if grid and grid.has_method("get_pole_position") else Transform3D.IDENTITY
	cam.global_transform = xf.translated_local(Vector3(0, 4, 10))
	cam.make_current()
	await get_tree().create_timer(3.0).timeout
	var r := await _sample(5.0)
	_say("RACEBENCH EMPTY %s: process %.2f ms, physics %.2f ms/tick; objects %d, nodes %d" % [
			track_id, r.x, r.y, Performance.get_monitor(Performance.OBJECT_COUNT),
			Performance.get_monitor(Performance.OBJECT_NODE_COUNT)])
	_say("RACEBENCH EMPTY   physics: active objects %d, collision pairs %d, islands %d" % [
			Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS),
			Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS),
			Performance.get_monitor(Performance.PHYSICS_3D_ISLAND_COUNT)])
	get_tree().quit(0)


## (process ms per frame, physics script ms per tick) over `secs`, from the
## phase timers.
func _sample(secs: float) -> Vector2:
	await get_tree().create_timer(0.3).timeout
	_phase_frames = 0
	_ph_scripts = 0.0
	_ph_step = 0.0
	_ph_ticks = 0.0
	_ph_proc = 0.0
	_ph_draw = 0.0
	_ph_wait = 0.0
	_phase_on = true
	await get_tree().create_timer(secs).timeout
	_phase_on = false
	return Vector2(_ph_proc / maxf(_phase_frames, 1), _ph_scripts / maxf(_ph_ticks, 1))


func _find_player() -> Node:
	var scene := get_tree().current_scene
	return scene.find_child("Player_Ship", true, false) if scene else null


## The player ship sits on the grid otherwise; hand it to an AI controller so
## the camera follows a ship racing in the pack, as when playing.
func _drive_player(ship: Node) -> void:
	var donor: AIShipController = null
	for c in get_tree().current_scene.find_children("*", "AIShipController", true, false):
		donor = c
		break
	if donor == null:
		return
	# These laps are the AI's: never file them with the player's recordings.
	# RB_RECORD=1 keeps the recorder on, to time its save. Careful: the AI's lap
	# lands in user://recordings as a player lap, and if the bucket is full it
	# pushes the slowest kept lap out for good. Delete the new file afterwards.
	if _env("RB_RECORD", "0") != "1":
		for rec in get_tree().current_scene.find_children("*", "LapRecorder", true, false):
			rec.stop()
	var ai := AIShipController.new()
	ai.ship = ship
	ai.skill_level = 1.0
	ship.ai_controlled = true
	donor.get_parent().add_child(ai)
	ai.initialize(donor.track_root, donor.baked_line)
