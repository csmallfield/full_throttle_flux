extends SceneTree
## Art pass tutorial: renders the in-game pictures for docs/art-pass, so they
## can be retaken when the level or its assets change.
##
##   ART_TOUR=<absolute folder> godot --path . -s res://tools/art_pass/art_pass_tour.gd
##
## ART_TOUR_ONLY=<prefix>[,<prefix>] retakes only the shots whose names start
## with one of them. Not headless: it renders. Reads the project, saves nothing
## in it. The editor pictures come from art_pass_tour_editor.gd.

const LEVEL := "hairpin_alley"
const ASSETS := "res://scenes/tracks/hairpin_alley/assets"
const SIZE := Vector2i(1280, 720)

## District group in the layout -> tint for the districts picture.
const DISTRICTS := {
	"Landmarks": Color(1.0, 0.45, 0.15),
	"Frontage": Color(0.25, 0.65, 1.0),
	"Tunnels": Color(0.95, 0.25, 0.55),
	"Signs": Color(1.0, 0.85, 0.2),
	"Ground": Color(0.45, 0.45, 0.5),
	"Infill": Color(0.35, 0.8, 0.45),
}

var out := ""
var only := ""
var cam: Camera3D
var kit: UtopiaKit


func _initialize() -> void:
	out = OS.get_environment("ART_TOUR")
	only = OS.get_environment("ART_TOUR_ONLY")
	if out == "":
		push_error("set ART_TOUR to an output folder")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(out)
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(SIZE)
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = SIZE
	await _frames(4)
	await _level()
	await _studio()
	quit()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _wants(name: String) -> bool:
	if only == "":
		return true
	for p in only.split(","):
		if name.begins_with(p):
			return true
	return false


func _shot(name: String, settle := 8) -> void:
	if not _wants(name):
		return
	await _frames(settle)
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	if img.get_size() != SIZE:
		img.resize(SIZE.x, SIZE.y, Image.INTERPOLATE_LANCZOS)
	img.convert(Image.FORMAT_RGB8)
	var err := img.save_jpg("%s/%s.jpg" % [out, name], 0.88)
	print("ARTTOUR %s %s" % [name, error_string(err)])


func _look(from: Vector3, to: Vector3) -> void:
	var up := Vector3.UP if absf((to - from).normalized().y) < 0.98 else Vector3.FORWARD
	cam.global_transform = Transform3D(Basis.looking_at(to - from, up), from)


func _new_cam(parent: Node) -> void:
	cam = Camera3D.new()
	cam.fov = 55.0
	cam.near = 0.5
	cam.far = 30000.0
	parent.add_child(cam)
	cam.make_current()


## Every GeometryInstance3D under `n`, the scatter's internal MultiMeshes too.
func _geoms(n: Node, acc: Array = []) -> Array:
	if n is GeometryInstance3D:
		acc.append(n)
	for c in n.get_children(true):
		_geoms(c, acc)
	return acc


func _tint(n: Node, col: Color) -> void:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = 0.35
	m.roughness = 0.8
	for g: GeometryInstance3D in _geoms(n):
		g.material_override = m


func _untint(n: Node) -> void:
	for g: GeometryInstance3D in _geoms(n):
		g.material_override = null


func _asset_pos(layout: Node, id: String) -> Vector3:
	var n := layout.find_child(id, true, false) as Node3D
	return n.global_position if n else Vector3.ZERO


## Above and behind the road at `d`, looking `ahead` metres along it.
func _chase(d: float, height := 9.0, ahead := 160.0, lat := 0.0) -> void:
	var eye := kit.at(d, lat, height)
	_look(eye, kit.at(d + ahead, 0.0, height * 0.6))


# ---------------------------------------------------------------------------
# The level
# ---------------------------------------------------------------------------

func _level() -> void:
	var track: Node3D = load(ArtLevels.get_level(LEVEL).track).instantiate()
	root.add_child(track)
	await _frames(3)
	kit = UtopiaKit.new(track)
	_new_cam(track)
	var layout := track.find_child("Hairpin_Layout", true, false)
	await _frames(30)

	# Hairpin Alley as it races: the hero picture.
	_chase(2150.0, 10.0, 200.0)
	await _shot("level_road", 40)

	# One asset in place: the sky-bridge over the road, and a hairpin tower.
	var sb := _asset_pos(layout, "hp_frontage_O_SkyBridge04")
	var c := ArtLevels.track_coords(kit, sb)
	var sb_node := layout.find_child("hp_frontage_O_SkyBridge04", true, false)
	_tint(sb_node, Color(1.0, 0.48, 0.18))
	_look(kit.at(c.x + 210.0, 0.0, 12.0), sb + Vector3(0, 3, 0))
	await _shot("inplace_skybridge")
	_untint(sb_node)
	var pin := _asset_pos(layout, "hp_landmarks_Pin00")
	var away := Vector3(pin.x, 0, pin.z).normalized()
	_look(pin + away * 620.0 + Vector3(0, 260, 0), pin + Vector3(0, 130, 0))
	await _shot("inplace_pin")

	# The whole level from above, then each district in its own colour.
	var sky := track.find_child("SkyController", true, false)
	var fog0: float = sky.get("fog_density") if sky else 0.0
	if sky:
		sky.set("fog_density", 0.0)
	var b := AABB()
	var first := true
	var core := []
	for n in layout.get_children():
		if n.name != "Infill":
			_geoms(n, core)
	for g: GeometryInstance3D in core:
		var gb := g.global_transform * g.get_aabb()
		if gb.size.length() > 5000.0:
			continue  # the street plane
		b = gb if first else b.merge(gb)
		first = false
	var ctr := b.get_center()
	var reach := maxf(b.size.x, b.size.z)
	var aerial := ctr + Vector3(-0.35, 0.75, 0.62).normalized() * reach * 0.78
	_look(aerial, ctr + Vector3(0, -60, 0))
	await _shot("level_aerial", 30)
	for name: String in DISTRICTS:
		var n := layout.get_node_or_null(name)
		if n:
			_tint(n, DISTRICTS[name])
	await _shot("districts", 30)
	for name: String in DISTRICTS:
		var n := layout.get_node_or_null(name)
		if n:
			_untint(n)

	# The background city on its own: what PrototypeScatter draws.
	var hidden := []
	for n in layout.get_children():
		if n.name != "Infill" and n is Node3D and (n as Node3D).visible:
			(n as Node3D).visible = false
			hidden.append(n)
	var dressing := track.find_child("HairpinTrackDressing", true, false) as Node3D
	if dressing:
		dressing.visible = false
	_tint(layout.get_node("Infill"), DISTRICTS["Infill"])
	_look(ctr + Vector3(-0.35, 0.75, 0.62).normalized() * reach * 1.9, ctr + Vector3(0, -60, 0))
	await _shot("scatter", 30)
	_untint(layout.get_node("Infill"))
	for n: Node3D in hidden:
		n.visible = true
	if dressing:
		dressing.visible = true
	if sky:
		sky.set("fog_density", fog0)

	track.queue_free()
	await _frames(4)


# ---------------------------------------------------------------------------
# Assets alone, as they sit in their own scenes
# ---------------------------------------------------------------------------

var stage: Node3D

func _studio() -> void:
	stage = Node3D.new()
	root.add_child(stage)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.13, 0.15, 0.19)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.66, 0.74)
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	stage.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -35, 0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 3000.0
	stage.add_child(sun)
	_new_cam(stage)
	await _frames(4)

	for a in [
		["asset_pin", "landmarks/hp_landmarks_Pin00", Vector3(1.0, 0.25, -1.2), 1.4, "none"],
		["asset_building", "frontage/hp_frontage_L_B009", Vector3(1.1, 0.55, -1.0), 1.5, "front"],
		["asset_skybridge", "frontage/hp_frontage_O_SkyBridge04", Vector3(0.9, 0.75, 1.0), 1.15, "along"],
		["asset_tunnel", "tunnels/hp_tunnels_HomeBore", Vector3(-1.0, 0.6, -1.1), 1.5, "none"],
	]:
		if not _wants(a[0]):
			continue
		await _asset_shot(a[0], "%s/%s/%s.tscn" % [ASSETS, a[1], String(a[1]).get_file()], a[2], a[3], a[4])

	if _wants("prototypes"):
		await _prototypes()
	if _wants("stretch"):
		await _stretch()


func _clear_stage(keep: int) -> void:
	for i in range(stage.get_child_count() - 1, keep - 1, -1):
		stage.get_child(i).free()


## Ground grid, pivot axes and a "road side" arrow, scaled to `s` metres.
func _gizmo(s: float, mode: String, foot: Vector3) -> void:
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(s * 6.0, s * 6.0)
	floor_mi.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.2, 0.22, 0.26)
	fm.roughness = 1.0
	floor_mi.material_override = fm
	floor_mi.position.y = -0.02
	stage.add_child(floor_mi)
	var t := s * 0.012
	for axis in [[Vector3.RIGHT, Color(0.95, 0.25, 0.2)], [Vector3.UP, Color(0.3, 0.85, 0.3)],
			[Vector3.BACK, Color(0.3, 0.5, 1.0)]]:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		var dir: Vector3 = axis[0]
		bm.size = Vector3(t, t, t) + dir.abs() * s * 0.35
		mi.mesh = bm
		mi.position = dir * s * 0.175
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = axis[1]
		m.no_depth_test = true
		mi.material_override = m
		mi.sorting_offset = 100.0
		stage.add_child(mi)
	var labels := [["pivot", Vector3(0, -s * 0.04, 0), Color.WHITE]]
	if mode == "none":
		_labels(labels, s)
		return
	var road := MeshInstance3D.new()
	var rm := BoxMesh.new()
	var w := maxf(foot.x, foot.z) * 1.1
	rm.size = Vector3(w, 0.05, s * 0.04)
	road.mesh = rm
	var rmat := StandardMaterial3D.new()
	rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rmat.albedo_color = Color(1.0, 0.48, 0.18)
	road.material_override = rmat
	var z := foot.z * 0.5 + s * 0.12
	if mode == "front":
		road.position = Vector3(0, 0.03, -z)
		labels.append(["-Z faces the road", Vector3(0, s * 0.04, -z), Color(1.0, 0.6, 0.3)])
	else:
		road.position = Vector3(0, 0.03, z)
		labels.append(["+X: along the road", Vector3(0, s * 0.04, z), Color(1.0, 0.6, 0.3)])
	stage.add_child(road)
	_labels(labels, s)


func _labels(labels: Array, s: float) -> void:
	for l in labels:
		var lab := Label3D.new()
		lab.text = l[0]
		lab.pixel_size = s * 0.0011
		lab.font_size = 48
		lab.outline_size = 12
		lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lab.no_depth_test = true
		lab.modulate = l[2]
		lab.position = l[1]
		stage.add_child(lab)


func _asset_shot(name: String, path: String, dir: Vector3, dist: float, mode: String) -> void:
	var keep := stage.get_child_count()
	var inst: Node3D = (load(path) as PackedScene).instantiate()
	stage.add_child(inst)
	var size: Vector3 = inst.get_meta("ftf_greybox_size", Vector3(50, 50, 50))
	var s := maxf(size.x, maxf(size.y, size.z))
	_gizmo(s, mode, size)
	var ctr := Vector3(0, size.y * 0.42, 0)
	_look(ctr + dir.normalized() * s * dist, ctr)
	await _shot(name, 20)
	_clear_stage(keep)


func _proto_paths() -> Array[String]:
	var res: Array[String] = []
	for n in ["CoreLow", "CoreMid", "CoreHigh", "SkylineLow", "SkylineMid", "SkylineHigh",
			"TowerShort", "TowerTall"]:
		res.append("%s/infill/hp_infill_%s/hp_infill_%s.tscn" % [ASSETS, n, n])
	return res


func _label(text: String, pos: Vector3, px: float) -> void:
	var lab := Label3D.new()
	lab.text = text
	lab.pixel_size = px
	lab.font_size = 48
	lab.outline_size = 12
	lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lab.no_depth_test = true
	lab.position = pos
	stage.add_child(lab)


## The eight background city prototypes in a row, at true size.
func _prototypes() -> void:
	var keep := stage.get_child_count()
	var x := 0.0
	var tallest := 0.0
	for p in _proto_paths():
		var inst: Node3D = (load(p) as PackedScene).instantiate()
		var size: Vector3 = inst.get_meta("ftf_greybox_size", Vector3(80, 40, 80))
		var w := maxf(size.x, size.z)
		x += w * 0.5
		inst.position = Vector3(x, 0, 0)
		stage.add_child(inst)
		_label(String(p.get_file().get_basename()).trim_prefix("hp_infill_"),
				Vector3(x, 6.0, w * 0.5 + 40.0), 0.32)
		x += w * 0.5 + 28.0
		tallest = maxf(tallest, size.y)
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(x * 1.6, 900)
	floor_mi.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.2, 0.22, 0.26)
	floor_mi.material_override = fm
	floor_mi.position = Vector3(x * 0.5, -0.02, 0)
	stage.add_child(floor_mi)
	var mid := Vector3(x * 0.5, tallest * 0.3, 0)
	_look(mid + Vector3(-0.05, 0.32, 1.0).normalized() * x * 0.68, mid)
	await _shot("prototypes", 20)
	_clear_stage(keep)


## One prototype at the low and high ends of its stretch, as the scatter draws it.
func _stretch() -> void:
	var keep := stage.get_child_count()
	var p := "%s/infill/hp_infill_CoreHigh/hp_infill_CoreHigh.tscn" % ASSETS
	var probe: Node3D = (load(p) as PackedScene).instantiate()
	var lo: Vector3 = probe.get_meta("ftf_stretch_min", Vector3(0.5, 0.68, 0.5))
	var hi: Vector3 = probe.get_meta("ftf_stretch_max", Vector3(1.09, 1.59, 1.2))
	var size: Vector3 = probe.get_meta("ftf_greybox_size", Vector3(73, 74, 65))
	probe.free()
	var x := 0.0
	for st in [[lo, "smallest"], [Vector3.ONE, "as modelled"], [hi, "largest"]]:
		var inst: Node3D = (load(p) as PackedScene).instantiate()
		var k: Vector3 = st[0]
		inst.scale = k
		var w := size.x * k.x
		x += w * 0.5
		inst.position = Vector3(x, 0, 0)
		stage.add_child(inst)
		_label(st[1], Vector3(x, 5.0, size.z * k.z * 0.5 + 25.0), 0.2)
		x += w * 0.5 + 30.0
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(x * 2.0, 800)
	floor_mi.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.2, 0.22, 0.26)
	floor_mi.material_override = fm
	floor_mi.position = Vector3(x * 0.5, -0.02, 0)
	stage.add_child(floor_mi)
	var mid := Vector3(x * 0.5, size.y * 0.45, 0)
	_look(mid + Vector3(-0.1, 0.22, 1.0).normalized() * x * 1.05, mid)
	await _shot("stretch", 20)
	_clear_stage(keep)
