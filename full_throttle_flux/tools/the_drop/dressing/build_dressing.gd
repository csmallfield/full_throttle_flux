extends SceneTree
## Dresses The Drop's track: writes the styles and the zone list, and bakes the pieces.
##
##   godot --path . -s res://tools/the_drop/dressing/build_dressing.gd        WITH a window: a headless build loses the MultiMesh buffers
##
## In: pieces/ (make_pieces.gd), drop_road_rails.scn (survey_road.gd), drop_road_surface.scn (dump_surface.gd), the shared service and hairpin styles. Out, in assets/dressing/:
##   styles/style_*.tres      service and hairpin are the shared styles with this level's meshes and the changes listed below; frost is new
##   drop_dressing.scn        TrackDresser (the zones), Landmarks (single pieces) and WallSnow
## Afterwards zones and styles can be edited in the editor (Rebuild on TrackDresser). Running this again OVERWRITES both.
## Then run check_dressing.gd.

const HERE := "res://scenes/tracks/the_drop/assets/dressing/"
const RAILS := HERE + "drop_road_rails.scn"
const SURFACE := HERE + "drop_road_surface.scn"
const TRACK := "res://scenes/tracks/test_circuit_7_live.tscn"
const SHARED := "res://scenes/tracks/utopia/greebles/styles/style_%s.tres"
const WallSnow := preload("res://tools/the_drop/dressing/wall_snow.gd")
const WIND := Vector3(0.643, 0.0, -0.766)      ## where it blows to, as in the ground's shader

## The lap: [label, from, to (track metres), style, mirror]. Corners measured from the road: a left-hander has its chevrons on the right, a
## right-hander is mirrored.
const ZONES := [
	["start straight", 0, 340, "service", false],
	["first hairpin", 340, 600, "hairpin", false],              # left 135 deg, radius 41
	["forest bend", 600, 890, "hairpin", true],                 # right 98, r 58
	["crest", 890, 1130, "frost", false],
	["plunge", 1130, 1800, "frost_low", false],
	["foot", 1800, 2090, "frost_hairpin", false],               # left 121, r 43
	["climb", 2090, 2690, "service_lit", false],                # with a wide right at 2,320-2,550, r 260
	["valley bend", 2690, 3180, "sweep", false],                # left 134, r 134
	["under the viaduct", 3180, 3780, "service_lit", false],
	["cliff hairpin", 3780, 4130, "hairpin", true],             # right 213, r 36
	["viaduct", 4130, 4660, "service", true],                    # mirrored: the pipe on the outer wall, the tower shows over the inner
	["ridge sweep", 4660, 4980, "sweep", false],                # left 88, r 110
	["esses left", 4980, 5240, "sweep", false],                 # left 63, r 78
	["esses right", 5240, 5510, "sweep", true],                 # right 101, r 74
	["summit approach", 5510, 5610, "frost", false],
	["summit hairpin", 5610, 5860, "frost_hairpin", false],     # left 157, r 28
	["summit descent", 5860, 6040, "frost_hairpin", true],      # right 55, r 72
	["forest hairpin", 6040, 6280, "hairpin", false],           # left 138, r 52
	["north valley", 6280, 6480, "hairpin", true],              # right 77, r 63
	["north straight", 6480, 7100, "service", false],
]
## Painted words and arrows, and the start line: no ground pieces there (track metres).
const KEEP_CLEAR := [[7088, 42], [388, 482], [868, 1066], [2492, 2510], [3492, 3510], [4492, 4510], [5292, 5310], [5584, 5682]]
## Lattice bridges over the road: [metre, piece]. Few, and none where trees, the tower or the sea should show.
const OVERHEAD := [[2240, "truss"], [3230, "truss"], [3480, "truss"]]
## Countdown boards before the hardest corners: [where it starts, wall]
const COUNTDOWN := [[420, "R"], [1850, "L"], [3820, "L"], [5640, "L"], [6070, "R"]]
const SOCKS := [[905, "L"], [1050, "L"], [4540, "L"], [5530, "L"], [5745, "L"], [5900, "L"]]

var kit: UtopiaKit
var rails: Node3D
var road: Curve3D
var dresser: DropDresser


func _initialize() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("Run this with a window: a headless build loses the MultiMesh buffers.")
		quit(1)
		return
	var track: Node3D = load(TRACK).instantiate()
	track.get_node("DropCity").free()
	track.get_node("DropLighting").free()
	root.add_child(track)
	for i in 4:
		await physics_frame
	kit = UtopiaKit.new(track)
	rails = load(RAILS).instantiate()
	road = (rails.get_node("Road") as Path3D).curve
	var top := Node3D.new()
	top.name = "DropDressing"
	root.add_child(top)

	dresser = DropDresser.new()
	dresser.name = "TrackDresser"
	top.add_child(dresser)
	dresser.owner = top
	dresser.rails_scene = RAILS
	dresser.surface_scene = SURFACE
	dresser.views_file = "res://tools/the_drop/view_samples.json"
	dresser.tower = Vector3(1255, 450, 350)
	dresser.chunk_length = 200.0
	for c: Array in KEEP_CLEAR:
		dresser.keep_clear.append(Vector2(_rd(c[0]), _rd(c[1])))
	dresser.keep_clear_faces.append(Vector2(_rd(7096), _rd(4)))
	var styles := _styles()
	var zones: Array[UtopiaGreebleZone] = []
	for p: Array in ZONES:
		var z := UtopiaGreebleZone.new()
		z.label = p[0]
		z.from_d = _rd(p[1])
		z.to_d = _rd(p[2])
		z.style = styles[p[3]]
		z.mirror = p[4]
		z.seed = 700 + zones.size()
		zones.append(z)
	dresser.zones = zones
	dresser.rebuild()
	for zone: String in dresser.placed:
		print("  %-26s %5d" % [zone, dresser.placed[zone]])

	print("  left out before the tower: %d" % dresser.hiding)

	var marks := Node3D.new()
	marks.name = "Landmarks"
	top.add_child(marks)
	dresser.open()
	_landmarks(marks, track)
	dresser.close()

	var snow := Node3D.new()
	snow.name = "WallSnow"
	top.add_child(snow)
	var k := 0
	for mesh: ArrayMesh in WallSnow.build(kit, root.get_world_3d().direct_space_state):
		mesh.surface_set_material(0, load(HERE + "drop_wall_snow.tres"))
		mesh.set_meta("td_far", 1500)
		_many(snow, "d%04d" % (k * int(WallSnow.CHUNK)), mesh, [Transform3D.IDENTITY], false)
		k += 1

	for node in top.find_children("*", "", true, false):
		node.owner = top
	var ps := PackedScene.new()
	ps.pack(top)
	ResourceSaver.save(ps, HERE + "drop_dressing.scn", ResourceSaver.FLAG_COMPRESS)
	print("DRESSING: %d pieces in %d zones, %d MultiMeshes" % [dresser.instance_count(), zones.size(), top.find_children("*", "MultiMeshInstance3D", true, false).size()])
	rails.free()
	quit()


# --- styles -----------------------------------------------------------------------------------------------------------------

func _piece(name: String) -> Mesh:
	return load(HERE + "pieces/td_%s.res" % name)


func _rule(layer: String, mesh: String, p := {}) -> UtopiaGreebleRule:
	var r := UtopiaGreebleRule.new()
	r.layer = layer
	r.mesh = _piece(mesh)
	for k: String in p:
		r.set(k, p[k])
	return r


## A shared style with this level's meshes. changes: piece name -> null (leave it out) or what to set on its rules.
func _from_shared(shared: String, changes: Dictionary) -> Array[UtopiaGreebleRule]:
	var out: Array[UtopiaGreebleRule] = []
	for r in (load(SHARED % shared) as UtopiaGreebleStyle).rules:
		var name := r.mesh.resource_path.get_file().get_basename().trim_prefix("gb_")
		if changes.has(name) and changes[name] == null:
			continue
		var own: UtopiaGreebleRule = r.duplicate()
		own.mesh = _piece(name)
		if r.mesh_right:
			own.mesh_right = _piece(r.mesh_right.resource_path.get_file().get_basename().trim_prefix("gb_"))
		if r.layer in ["ground", "wall_face"]:
			own.cast_shadows = false       # a few centimetres high
		for k: String in changes.get(name, {}):
			own.set(k, changes[name][k])
		out.append(own)
	return out


func _style(name: String, bay: float, rules: Array) -> UtopiaGreebleStyle:
	var s := UtopiaGreebleStyle.new()
	s.style_name = name
	s.bay_length = bay
	var typed: Array[UtopiaGreebleRule] = []
	typed.assign(rules)
	s.rules = typed
	var path := HERE + "styles/style_%s.tres" % name
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	ResourceSaver.save(s, path)
	s.take_over_path(path)
	return s


func _styles() -> Dictionary:
	var flat := {"cast_shadows": false}
	# SERVICE: the straights. Without the shared one's 20 m fins, which would hide trees and tower, and with its trusses placed by hand (OVERHEAD).
	# Instead an insulated pipe on the left wall, cabinets on the right.
	var service := _from_shared("service", {"fin": null, "truss": null, "bollard": {"side": "right", "pattern": "-x--"},
			"sensor_pod": {"side": "right", "pattern": "--x-"}, "deck_vent": {"probability": 0.3}})
	service.append_array([
		_rule("wall_face", "wall_dash", {"slots_per_bay": 2, "slot_phase": 0.5, "pattern": "x-", "offset": Vector3(0, 0.75, 0)}.merged(flat)),
		_rule("wall_top", "pipe_top", {"side": "left", "slots_per_bay": 2, "slot_phase": 0.5, "mesh_length": 8.0, "offset": Vector3(-1.5, 0, 0)}),        # behind the legs of the gantry and the trusses
		_rule("wall_top", "cabinet", {"side": "right", "pattern": "x---", "offset": Vector3(0.3, 0, 0)}),
		_rule("wall_top", "snow_pole", {"pattern": "x-", "offset": Vector3(1.3, 0, 0), "upright": 1.0}.merged(flat)),
	])
	var lit := service.duplicate()
	lit.append(_rule("wall_top", "lamp_pole", {"side": "right", "pattern": "--x-", "offset": Vector3(-0.6, 0, 0), "upright": 1.0}))
	# HAIRPIN: the shared one without fins; snow poles along the outside instead of bollards, so the corner's line can be read from afar.
	var poles := [
		_rule("wall_top", "snow_pole", {"side": "right", "offset": Vector3(1.3, 0, 0), "upright": 1.0}.merged(flat)),
		_rule("wall_top", "cabinet", {"side": "left", "pattern": "--x---", "offset": Vector3(0.3, 0, 0)}),
	]
	var corner := {"fin": null, "bollard": {"side": "left", "pattern": "x--"}, "sensor_pod": {"side": "right", "pattern": "x----"}, "wall_dash": {"offset": Vector3(0, 0.75, 0)}}
	var hairpin := _from_shared("hairpin", corner)
	hairpin.append_array(poles)
	# SWEEP: the same at twice the spacing, for wide bends, with the straights' pipes on the walls.
	var sweep := _from_shared("hairpin", corner)
	sweep.append_array(poles)
	sweep.append(_rule("wall_face", "pipe_run", {"slots_per_bay": 3, "slot_phase": 0.5, "mesh_length": 1.0}.merged(flat)))
	sweep.append(_rule("ground", "seam", {"side": "center"}.merged(flat)))
	# FROST: the drop and the summit. Heaters keep the walls' shoulders free, pale lights in a quick row, little else.
	var frost := [
		_rule("ground", "seam", {"side": "center"}.merged(flat)),
		_rule("ground", "stud", {"lateral": 8.5, "slots_per_bay": 2, "slot_phase": 0.5}.merged(flat)),
		_rule("ground", "grate", {"lateral": 15.5, "slot_phase": 0.5}.merged(flat)),
		_rule("wall_face", "rib", flat),
		_rule("wall_face", "wall_dash", {"slots_per_bay": 4, "slot_phase": 0.5, "offset": Vector3(0, 0.75, 0)}.merged(flat)),
		_rule("wall_top", "heater", {"side": "left", "offset": Vector3(1.6, 0, 0), "slot_phase": 0.5}),
	]
	var frost_high := frost.duplicate()
	frost_high.append(_rule("wall_top", "heater", {"side": "right", "offset": Vector3(1.6, 0, 0), "slot_phase": 0.5}))
	frost.append(_rule("wall_top", "heater", {"side": "right", "pattern": "--x", "offset": Vector3(1.6, 0, 0), "slot_phase": 0.5}))       # few: the sea is on that side
	frost_high.append(_rule("wall_top", "snow_pole", {"offset": Vector3(-0.8, 0, 0), "upright": 1.0}.merged(flat)))
	frost_high.append(_rule("wall_top", "sensor_pod", {"side": "left", "pattern": "--x", "slot_phase": 0.25}))
	var frost_hairpin := _from_shared("hairpin", corner.merged({"bollard": null, "sensor_pod": null}, true))
	frost_hairpin.append_array([
		_rule("wall_top", "snow_pole", {"side": "right", "offset": Vector3(-0.8, 0, 0), "upright": 1.0}.merged(flat)),
		_rule("wall_top", "heater", {"side": "left", "pattern": "x-", "offset": Vector3(1.6, 0, 0), "slot_phase": 0.5}),
		_rule("wall_top", "heater", {"side": "right", "pattern": "x---", "offset": Vector3(1.6, 0, 0), "slot_phase": 0.5}),
	])
	return {
		"service": _style("service", 16.0, service), "service_lit": _style("service_lit", 16.0, lit),
		"hairpin": _style("hairpin", 12.0, hairpin), "sweep": _style("sweep", 24.0, sweep),
		"frost": _style("frost", 20.0, frost_high), "frost_low": _style("frost_low", 20.0, frost), "frost_hairpin": _style("frost_hairpin", 12.0, frost_hairpin),
	}


# --- single pieces ----------------------------------------------------------------------------------------------------------

func _landmarks(top: Node3D, track: Node3D) -> void:
	_many(top, "StartGantry", _piece("start_gantry"), [_at("Road", 0.0)], true)
	_many(top, "StartBoards", _piece("start_board"), _boards(), false)
	var slots: Array[Transform3D] = []
	for slot: Marker3D in track.find_children("Slot*", "Marker3D", true, false):
		var d := kit.helper.world_to_spline_offset(kit.road_xf.affine_inverse() * slot.global_position) * kit.length
		var f := _at("Road", d)
		f.origin += f.basis.x * (slot.global_position - f.origin).dot(f.basis.x) - f.basis.z * 4.5
		slots.append(dresser.set_down(f, f.basis.y, true, false))
	_many(top, "GridSlots", _piece("grid_slot"), slots, false)
	var over := {}
	for o: Array in OVERHEAD:
		over.get_or_add(o[1], []).append(_at("Road", o[0]))
	for name: String in over:
		_many(top, name.to_pascal_case(), _piece(name), over[name], true)
	var boards := {1: [], 2: [], 3: []}
	for c: Array in COUNTDOWN:
		for bars: int in boards:
			var f := _at("WallTop" + c[1], c[0] - 20.0 - 50.0 * (bars - 1))
			f.origin += f.basis.x * 1.1       # inside of the pipe
			boards[bars].append(dresser.set_down(f, f.basis.y, false, false))
	for bars: int in boards:
		_many(top, "Countdown%d" % bars, _piece("count_%d" % bars), boards[bars], true)
	var socks: Array[Transform3D] = []
	for s: Array in SOCKS:
		var f := _at("WallTop" + s[1], s[0])
		f = dresser.set_down(f, f.basis.y, false, false)
		socks.append(Transform3D(Basis.looking_at(-WIND, Vector3.UP), f.origin - f.basis.y * 0.15))
	_many(top, "WindSocks", _piece("wind_sock"), socks, true)
	# the viaduct's outer wall, as seen from the climb: one panel over every pier
	var panels: Array[Transform3D] = []
	var d := 4130.0
	while d < 5060.0:
		var f := _at("WallOuterR", d)
		f.basis = f.basis * Basis(Vector3.UP, PI)
		panels.append(f)
		d += 26.0
	_many(top, "ViaductPanels", _piece("flank_panel"), panels, false)


## Chequered boards on both walls beside the line.
func _boards() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for side: String in ["L", "R"]:
		var f := _at("WallFace" + side, 0.0)
		out.append(dresser.set_down(f, f.basis.x, false, true))
	return out


## A rail's frame at a place along the track; right-hand walls face the middle too.
func _at(rail: String, track_d: float) -> Transform3D:
	var f := dresser._frame(rail, dresser._rail_d(rail, _rd(track_d)))
	if rail.ends_with("R") and not rail.begins_with("WallOuter"):
		f.basis = f.basis * Basis(Vector3.UP, PI)
	return f


func _many(top: Node3D, name: String, mesh: Mesh, places: Array, shadows: bool) -> void:
	# in groups that lie near each other, or the distance to their middle means nothing
	var groups := {}
	for p: Transform3D in places:
		groups.get_or_add(Vector2i((p.origin / 250.0).round().x, (p.origin / 250.0).round().z), []).append(p)
	var k := 0
	for g: Vector2i in groups:
		top.add_child(DropDresser.many(name if groups.size() == 1 else "%s_%02d" % [name, k], mesh, groups[g], shadows, 130.0))
		k += 1


## Track (MainSpline) distance -> Road rail distance.
func _rd(track_d: float) -> float:
	var target := kit.center(track_d)
	var length := road.get_baked_length()
	var guess := fposmod(track_d, kit.length) * length / kit.length
	var best := guess
	var nearest := INF
	var o := guess - 30.0
	while o <= guess + 30.0:
		var far := road.sample_baked(fposmod(o, length)).distance_squared_to(target)
		if far < nearest:
			nearest = far
			best = o
		o += 0.25
	return fposmod(best, length)
