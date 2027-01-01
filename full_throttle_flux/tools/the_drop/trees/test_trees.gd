extends Node3D
## The Drop's trees on white ground, in the level's own light and light snow. Opened in the editor or run plainly it shows the
## line-up. With arguments after -- it takes pictures or times itself, and quits:
##   godot --path . --resolution 1920x1080 res://tools/the_drop/trees/test_trees.tscn --quit-after 20000 -- <what> <folder> [key=value ...]
## what: lineup, alone, versions, clump, motion and pop (add --fixed-fps 60), bench, wind, match (what match_far.py measures)
## keys: snow=0.55 (sets every material's snow_amount), blur=1 (keep the game's motion blur), only=<id>, weather=0

const FOREST := "res://scenes/tracks/the_drop/assets/forest/"
const IDS: Array[String] = ["td_forest_SpruceNorway", "td_forest_SpruceEngelmann", "td_forest_PineLodgepole", "td_forest_SpruceBlack",
		"td_forest_SpruceArctic"]
const MIX: Array[float] = [0.27, 0.35, 0.13, 0.17, 0.08]
const SNOW_GROUND := Color(0.80, 0.84, 0.90)
const EYE := 7.5         ## the race camera over the road
const CLEAR := 31.0      ## nothing nearer to the middle of the road

var camera := Camera3D.new()
var trees: Array[DropTree] = []
var folder := ""
var keys := {}


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for i in range(2, args.size()):
		var pair := args[i].split("=")
		keys[pair[0]] = pair[1]
	var what := args[0] if args.size() > 0 else "lineup"
	folder = args[1] if args.size() > 1 else ""
	if folder != "":
		DirAccess.make_dir_recursive_absolute(folder)
	for id in IDS:
		if ResourceLoader.exists(FOREST + id + "/" + id + ".tres"):
			trees.append(load(FOREST + id + "/" + id + ".tres"))
	if keys.has("snow"):
		for tree in trees:
			for mesh in tree.looks:
				(mesh.surface_get_material(0) as ShaderMaterial).set_shader_parameter("snow_amount", float(keys.snow))
	_stage()
	await _wait(5)
	await call("_" + what)
	if folder != "":
		get_tree().quit()


func _stage() -> void:
	var light: Node = load("res://scenes/tracks/the_drop/the_drop_lighting.tscn").instantiate()
	add_child(light)
	if keys.get("blur", "0") == "0":
		var we: WorldEnvironment = light.get_node("WorldEnvironment")
		for e in we.compositor.compositor_effects:
			if e.get_script().resource_path.contains("motion_blur"):
				e.enabled = false
	var profile: TrackProfile = load("res://resources/tracks/test_circuit_7_live.tres")
	if keys.get("weather", "1") == "1":
		EnvironmentState.install(self, self, profile)
	GraphicsSettings.apply_track(self, profile.shadow_profile)
	# the project's own defaults, whatever this machine's saved settings are
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(1920, 1080)
	get_viewport().scaling_3d_scale = 1.0
	get_viewport().msaa_3d = Viewport.MSAA_4X
	get_viewport().screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
	get_viewport().use_taa = false
	_ground(Vector3.ZERO, 0.0, 16000.0)
	camera.near = 0.3
	camera.far = 34000.0
	add_child(camera)
	camera.make_current()


func _ground(at: Vector3, tilt: float, size: float) -> MeshInstance3D:
	var plane := MeshInstance3D.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(size, size)
	var m := StandardMaterial3D.new()
	m.albedo_color = SNOW_GROUND
	m.roughness = 0.9
	mesh.material = m
	plane.mesh = mesh
	plane.position = at
	plane.rotation.x = tilt
	add_child(plane)
	return plane


func _wait(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


func _look(from: Vector3, to: Vector3, fov: float) -> void:
	camera.fov = fov
	camera.look_at_from_position(from, to)


func _shot(id: String, settle := 25) -> void:
	await _wait(settle)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(folder.path_join(id + ".png"))
	print("saved ", id)


func _figure(at: Vector3) -> Node3D:
	var body := MeshInstance3D.new()
	var mesh := CapsuleMesh.new()
	mesh.height = 1.8
	mesh.radius = 0.24
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.85, 0.2, 0.05)
	mesh.material = m
	body.mesh = mesh
	body.position = at + Vector3(0, 0.9, 0)
	add_child(body)
	return body


func _id(tree: DropTree) -> String:
	return tree.resource_path.get_file().get_basename()


func _one(tree: DropTree, at: Vector3, turn := 0.0) -> Node3D:
	var one: Node3D = load(tree.resource_path.replace(".tres", ".tscn")).instantiate()
	add_child(one)
	one.position = at
	one.rotation.y = turn
	return one


# --- pictures -----------------------------------------------------------------------------------------------------

func _lineup() -> void:
	var x := -28.0
	for tree in trees:
		x += maxf(tree.radius, 2.0) + 1.2
		_one(tree, Vector3(x, 0, 0))
		x += maxf(tree.radius, 2.0) + 1.2
	var middle := (x - 28.0) * 0.5
	_figure(Vector3(-28.5, 0, 0))
	var ship: Node3D = load("res://scenes/ships/variants/variant_kestrel.tscn").instantiate()
	add_child(ship)
	ship.position = Vector3(x + 4.0, 1.6, 0)
	ship.rotation.y = PI * 0.5
	# far enough back that it looks straight on; the sun is behind the left shoulder
	_look(Vector3(middle + 4.0, 9.0, 50.0), Vector3(middle + 4.0, 13.4, 0), 40.0)
	if folder == "":
		return
	await _shot("1_lineup")
	_look(Vector3(middle + 4.0, 9.0, -50.0), Vector3(middle + 4.0, 13.4, 0), 40.0)
	await _shot("1_lineup_other_side")


func _alone() -> void:
	for tree in trees:
		if keys.has("only") and not _id(tree).contains(keys.only):
			continue
		var one := _one(tree, Vector3.ZERO)
		var figure := _figure(Vector3(tree.radius + 1.0, 0, 0))
		var d := 25.0
		_look(Vector3(0, tree.height * 0.42, d), Vector3(0, tree.height * 0.49, 0), rad_to_deg(2.0 * atan(tree.height * 0.56 / d)))
		await _shot("2_" + _id(tree))
		_look(Vector3(d * 0.7, 3.0, d * 0.7), Vector3(0, tree.height * 0.55, 0), 60.0)
		await _shot("2_" + _id(tree) + "_from_road")
		_look(Vector3(0, 3.0, 15.0), Vector3(0, minf(tree.height * 0.5, 7.0), 0), 80.0)
		await _shot("2_" + _id(tree) + "_at_15m")
		one.queue_free()
		figure.queue_free()


func _versions() -> void:
	for tree in trees:
		if keys.has("only") and not _id(tree).contains(keys.only):
			continue
		var made: Array[Node3D] = []
		# side by side at one distance, each version forced
		for i in tree.looks.size():
			var one := MeshInstance3D.new()
			var mesh := tree.looks[i].duplicate() as Mesh
			var m := mesh.surface_get_material(0).duplicate() as ShaderMaterial
			m.set_shader_parameter("lod_from", 0.0)
			m.set_shader_parameter("lod_to", 0.0)
			mesh.surface_set_material(0, m)
			one.mesh = mesh
			one.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			one.position = Vector3((i - 1.5) * maxf(tree.radius * 2.4, 3.0), 0, 0)
			add_child(one)
			var shade := MeshInstance3D.new()
			shade.mesh = tree.shadows[0]
			shade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			shade.position = one.position
			add_child(shade)
			made.append(one)
			made.append(shade)
		var d := tree.height * 2.0
		_look(Vector3(0, tree.height * 0.42, d), Vector3(0, tree.height * 0.49, 0), rad_to_deg(2.0 * atan(tree.height * 0.56 / d)))
		await _shot("3_%s_versions" % _id(tree))
		# each pair at the distance where one becomes the other: pixels as in the game, cut out and enlarged
		var strip := Image.create(1920, 660, false, Image.FORMAT_RGB8)
		for i in 3:
			for k in 4:
				made[k * 2].visible = k == i or k == i + 1
				made[k * 2].position.x = (k - i - 0.5) * tree.radius * 2.6
				made[k * 2 + 1].visible = made[k * 2].visible
				made[k * 2 + 1].position.x = made[k * 2].position.x
			_look(Vector3(0, EYE, tree.ends[i]), Vector3(0, tree.height * 0.5, 0), 80.0)
			await _wait(25)
			await RenderingServer.frame_post_draw
			var full := get_viewport().get_texture().get_image()
			var side := ceili(tree.height * 1.15 / (2.0 * tree.ends[i] * tan(deg_to_rad(40.0))) * 1080.0)
			var cut := full.get_region(Rect2i(960 - side / 2, 540 - side / 2, side, side))
			cut.resize(640, 640, Image.INTERPOLATE_NEAREST)
			cut.convert(Image.FORMAT_RGB8)
			strip.blit_rect(cut, Rect2i(0, 0, 640, 640), Vector2i(i * 640, 10))
		strip.save_png(folder.path_join("3_%s_at_switch.png" % _id(tree)))
		print("saved switch strip ", _id(tree))
		for one in made:
			one.queue_free()


func _clump() -> void:
	var hill: MeshInstance3D = null
	var forest := DropForest.new()
	add_child(forest)
	_plant(forest, _scatter(Rect2(-30, -44, 60, 44), 5.2, 60, 11), 11)
	for back in ["sky", "snow"]:
		if back == "snow":
			hill = _ground(Vector3(0, 0, -60), 0.0, 10.0)
			(hill.mesh as PlaneMesh).size = Vector2(6000, 1200)
			hill.rotation.x = deg_to_rad(38.0)
			hill.position = Vector3(0, 600 * sin(deg_to_rad(38.0)) - 1.0, -60 - 600 * cos(deg_to_rad(38.0)))
		for d: float in [40.0, 120.0, 300.0, 800.0]:
			_look(Vector3(0, EYE, d), Vector3(0, minf(12.0, 3.0 + d * 0.1), 0), 80.0)
			await _shot("4_clump_%s_%03d" % [back, int(d)])


func _motion() -> void:
	var forest := _stand()
	print("stand: %d trees in %d chunks" % [forest.trees, forest.chunks])
	var frames := int(keys.get("frames", "48"))
	var z := float(keys.get("z", "-60"))
	await _wait(20)
	for i in frames:
		z -= 200.0 / 60.0
		_look(Vector3(0, EYE, z), Vector3(float(keys.get("side", "14")), EYE + 2.0, z - 40.0), 80.0)
		await RenderingServer.frame_post_draw
		if i >= 2:       # one frame late, and the first two carry the jump to the start
			get_viewport().get_texture().get_image().save_png(folder.path_join("5_motion_%03d.png" % i))
	print("saved ", frames - 2, " frames")


## Straight at one tree at 200 m/s from 280 to 35 m, 11 m to its side: its surroundings cut out of every frame, so what a
## hand-over changes can be measured.
func _pop() -> void:
	for tree in trees:
		var one := _one(tree, Vector3(11, 0, 0))
		await _wait(10)
		var z := 280.0
		var last := z
		while z > 35.0:
			_look(Vector3(0, EYE, z), Vector3(11, tree.height * 0.5, 0), 80.0)
			await RenderingServer.frame_post_draw
			var d := Vector2(11, last).length()
			var side := ceili(tree.height * 1.2 / (2.0 * d * tan(deg_to_rad(40.0))) * 1080.0)
			if z < 270.0:
				get_viewport().get_texture().get_image().get_region(Rect2i(960 - side / 2, 540 - side / 2, side, side)).save_png(
						folder.path_join("pop_%s_%05.1f.png" % [_id(tree), last]))
			last = z
			z -= 200.0 / 60.0
		one.queue_free()


## The last mesh and the flat picture that follows it, each alone at the distance where one becomes the other: sun in front of
## the tree, at the side and behind it, three snow amounts, two turns. On black and on white, so the tree can be told from what
## is behind it; and once more with only the snow glowing. match_far.py turns these into numbers. Use weather=0.
func _match() -> void:
	var we: WorldEnvironment = find_children("*", "WorldEnvironment", true, false)[0]
	we.environment.glow_enabled = false
	for child in get_children():
		if child is MeshInstance3D:
			child.visible = false
	var sun: DirectionalLight3D = we.get_parent().get_node("Sun")
	var to_sun := sun.global_basis.z
	var azimuth := atan2(to_sun.x, to_sun.z)
	var back := MeshInstance3D.new()
	var card := QuadMesh.new()
	card.size = Vector2(900, 900)
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	card.material = paint
	back.mesh = card
	back.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(back)
	for tree in trees:
		if keys.has("only") and not _id(tree).contains(keys.only):
			continue
		var d := tree.ends[2]
		var side := ceili(tree.height * 1.15 / (2.0 * d * tan(deg_to_rad(40.0))) * 1080.0)
		var cut := Rect2i(960 - side / 2, 540 - side / 2, side, side)
		var turning := Node3D.new()
		add_child(turning)
		var shade := MeshInstance3D.new()
		shade.mesh = tree.shadows[0]
		shade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		turning.add_child(shade)
		var one := MeshInstance3D.new()
		one.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		turning.add_child(one)
		for look in ["wide", "far"]:
			one.mesh = (tree.looks[2 if look == "wide" else 3] as Mesh).duplicate()
			var m := one.mesh.surface_get_material(0).duplicate() as ShaderMaterial
			m.set_shader_parameter("lod_from", 0.0)
			m.set_shader_parameter("lod_to", 0.0)
			var lit := m.shader
			var glow := Shader.new()
			glow.code = lit.code.insert(lit.code.rfind("}"), "\tALBEDO = vec3(0.0); SPECULAR = 0.0; BACKLIGHT = vec3(0.0); EMISSION = vec3(only_this < 0.0 ? snow : only_this);\n").replace(
					"uniform float alpha_cut", "uniform float only_this = -1.0;\nuniform float alpha_cut").replace("\"td_forest.", "\"" + FOREST + "shared/td_forest.")
			one.mesh.surface_set_material(0, m)
			for from: Array in [["front", 0.0], ["side", 90.0], ["behind", 180.0]]:
				var a: float = azimuth + deg_to_rad(from[1])
				var way := Vector3(sin(a), 0, cos(a))
				_look(way * d + Vector3(0, EYE, 0), Vector3(0, tree.height * 0.5, 0), 80.0)
				back.position = -way * 60.0
				back.rotation = Vector3(0, a, 0)
				for snow: float in [0.15, 0.5, 0.85]:
					m.set_shader_parameter("snow_amount", snow)
					for turn in 2:
						turning.rotation.y = turn * 1.9
						for bg in ["black", "white", "snow"]:
							m.shader = glow if bg == "snow" else lit
							paint.albedo_color = Color.WHITE if bg == "white" else Color.BLACK
							await _cut(cut, "m_%s_%s_%s_%02d_%d_%s" % [_id(tree), look, from[0], roundi(snow * 100), turn, bg])
			# what a glow of 0..1 comes out as
			m.shader = glow
			for k in 11:
				m.set_shader_parameter("only_this", k / 10.0)
				await _cut(cut, "m_%s_%s_scale_%02d" % [_id(tree), look, k])
		turning.queue_free()
		for bg in ["black", "white"]:
			paint.albedo_color = Color.WHITE if bg == "white" else Color.BLACK
			await _cut(cut, "m_%s_empty_%s" % [_id(tree), bg])
		print("matched ", _id(tree))


func _cut(cut: Rect2i, id: String) -> void:
	await _wait(3)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().get_region(cut).save_png(folder.path_join(id + ".png"))


func _bench() -> void:
	var forest := _stand()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var view := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(view, true)
	var report := FileAccess.open(folder.path_join("bench.txt"), FileAccess.WRITE)
	report.store_line("%s, %s, stand of %d trees in %d chunks" % [RenderingServer.get_video_adapter_name(), get_viewport().get_visible_rect().size, forest.trees, forest.chunks])
	for run in ["start", "middle", "outside", "above"]:
		match run:
			"start": _look(Vector3(0, EYE, 20), Vector3(0, EYE + 3, -100), 80.0)
			"middle": _look(Vector3(0, EYE, -400), Vector3(14, EYE + 2, -440), 80.0)
			"outside": _look(Vector3(-330, 30, 60), Vector3(0, 5, -350), 80.0)
			"above": _look(Vector3(0, 160, 160), Vector3(0, 0, -350), 80.0)
		for shown in ["hidden", "no shadows", "shown", "hidden"]:
			for look in forest.get_children(true):
				var casts: bool = look.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				look.visible = shown == "shown" or shown == "no shadows" and not casts
			await _wait(90)
			var gpu := PackedFloat32Array()
			var frame := PackedFloat32Array()
			for i in 300:
				var t := Time.get_ticks_usec()
				await get_tree().process_frame
				frame.append((Time.get_ticks_usec() - t) / 1000.0)
				gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(view))
			gpu.sort()
			frame.sort()
			report.store_line("%-8s %-10s GPU %.2f ms (99th %.2f), whole frame %.2f ms, %d draw calls, %.2f M triangles (shadows: %d calls, %.2f M)" % [run, shown, gpu[150], gpu[297], frame[150],
					RenderingServer.viewport_get_render_info(view, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
					RenderingServer.viewport_get_render_info(view, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME) / 1e6,
					RenderingServer.viewport_get_render_info(view, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
					RenderingServer.viewport_get_render_info(view, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME) / 1e6])
			report.flush()
			if shown == "shown":
				await _shot("6_bench_" + run, 2)
	report.store_line("video memory %.0f MB" % (RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0))


## Same tree, same view, twice, two seconds apart: what differs is the wind (keys: wind=0 to see it off, weather=1 for the wind).
func _wind() -> void:
	if keys.has("wind"):
		for tree in trees:
			for mesh in tree.looks:
				(mesh.surface_get_material(0) as ShaderMaterial).set_shader_parameter("wind_amount", float(keys.wind))
	_one(trees[1], Vector3.ZERO)
	_look(Vector3(0, 20, 25), Vector3(0, 20, 0), 40.0)
	await _shot("wind_a", 30)
	await _shot("wind_b", 120)


# --- planting -----------------------------------------------------------------------------------------------------

## About 3,000 trees on both sides of a straight road down -z, 800 m long.
func _stand() -> DropForest:
	var forest := DropForest.new()
	add_child(forest)
	var places := _scatter(Rect2(-CLEAR - 130, -800, 130, 800), 6.0, 1500, 3)
	places.append_array(_scatter(Rect2(CLEAR, -800, 130, 800), 6.0, 1500, 4))
	_plant(forest, places, 5)
	return forest


## Up to `count` spots in `area`, none closer than `apart`.
func _scatter(area: Rect2, apart: float, count: int, random_seed: int) -> PackedVector2Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	var taken := {}
	var out := PackedVector2Array()
	for i in count * 40:
		if out.size() >= count:
			break
		var p := area.position + Vector2(rng.randf(), rng.randf()) * area.size
		var cell := Vector2i((p / apart).floor())
		var free := true
		for x in range(-1, 2):
			for y in range(-1, 2):
				var near: Variant = taken.get(cell + Vector2i(x, y))
				if near != null and (near as Vector2).distance_to(p) < apart:
					free = false
		if free and not taken.has(cell):
			taken[cell] = p
			out.append(p)
	return out


func _plant(forest: DropForest, spots: PackedVector2Array, random_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	var places: Array[Array] = []
	var snow: Array[PackedFloat32Array] = []
	for tree in trees:
		var none: Array[Transform3D] = []
		places.append(none)
		snow.append(PackedFloat32Array())
	for p in spots:
		var pick := rng.randf()
		var k := 0
		while k < trees.size() - 1 and pick > MIX[k]:
			pick -= MIX[k]
			k += 1
		places[k].append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.8, 1.15)), Vector3(p.x, 0, p.y)))
		snow[k].append(rng.randf_range(-0.12, 0.12))
	for k in trees.size():
		if not places[k].is_empty():
			forest.plant(trees[k], places[k], snow[k])
