extends SceneTree
## Rebuilds Utopia's families (towers, blocks, pylons, the radial city, the far
## islands) and ten of its set pieces from a kit of reusable components.
##
##   godot --headless --path . -s res://tools/utopia/build_utopia_kit.gd [-- --no-kit]
##
## Reads tools/utopia/utopia_greybox.json, a snapshot of the gray box as it
## was (every stretched cube and cylinder: size, place, material), and maps
## each piece onto a fixed-size component. Writes
## scenes/tracks/utopia/assets/kit/ut_kit_<Name>/ and rewrites the asset
## scenes as assemblies: Greybox holds instances of kit scenes at scale 1.
## Pieces with no component (a set piece's podium, a diagonal link) stay in
## the asset as its own meshes. The layout scene is left alone.
##
## WARNING: overwrites the kit scenes and the assembly scenes. `--no-kit` keeps
## the kit scenes (your art) and only re-assembles.
##
## Sizes are fixed; height is taken up by sinking. A component's origin is at
## its top, the top stays where the old piece's top was, and the foot goes
## into the water, the ground or the podium below. The three that stand on
## their base instead (facade block, bay pavilion, the arches) say so below.

const DIR := "res://scenes/tracks/utopia"
const TRACK := "res://scenes/tracks/test_circuit_3_live.tscn"
const KIT_DIR := DIR + "/assets/kit"
const SNAPSHOT := "res://tools/utopia/utopia_greybox.json"
const I := Basis.IDENTITY
const UP := Vector3.UP

const SPAN := 66.0                 # sky-bridge span
const BAR_LENGTHS := [70, 80, 94, 112, 122, 209]
const STEP_NAMES := ["TerraceStepHigh", "TerraceStepMid", "TerraceStepLow"]
## Set pieces that are rebuilt; the other 22 and the water stay whole.
const HEROES := ["ut_canyon_ExitTowerL", "ut_canyon_ExitTowerR", "ut_skyway_CrestFrame", "ut_northloop_Core",
	"ut_spiral_CrestBeacons", "ut_concourse_BayFront", "ut_hairpin_Circus", "ut_arcade_Arcade",
	"ut_terraces_WaterArches", "ut_terraces_TerraceHill"]

var k: UtopiaKit
var comp := {}
var used := {}
var make_kit := true
var assemblies := 0
var kept := 0

func _initialize() -> void:
	make_kit = not OS.get_cmdline_user_args().has("--no-kit")
	var track: Node3D = load(TRACK).instantiate()
	for n in ["UtopiaCity", "UtopiaLighting"]:
		if track.has_node(n):
			track.get_node(n).free()
	root.add_child(track)
	await process_frame
	k = UtopiaKit.new(track)
	k.current_district = "kit"
	_components()
	var data: Array = JSON.parse_string(FileAccess.get_file_as_string(SNAPSHOT))
	for a: Dictionary in data:
		var id: String = a.id
		if a.tier != "family" and not HEROES.has(id):
			continue
		var parts := []      # [component, Transform3D]
		var eaten := {}      # part path -> true
		_map(a, parts, eaten)
		if not parts.is_empty():
			_assemble(a, parts, eaten)
		else:
			push_warning("nothing mapped in %s" % id)
	var names := used.keys()
	names.sort()
	var total := 0
	for n in names:
		total += used[n]
		print("  %-20s %4d" % [n, used[n]])
	print("kit: %d components, %d assemblies, %d placements, %d own meshes kept" % [comp.size(), assemblies, total, kept])
	for n in comp:
		if not used.has(n):
			push_warning("component %s is not used" % n)
	print("KIT OK")
	quit()

# =============================================================================
# plumbing
# =============================================================================

func _v(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])

func _basis(p: Dictionary) -> Basis:
	return Basis(_v(p.x), _v(p.y), _v(p.z)).orthonormalized()

func _top(p: Dictionary) -> float:
	return float(p.c[1]) + float(p.size[1]) * 0.5

func _bot(p: Dictionary) -> float:
	return float(p.c[1]) - float(p.size[1]) * 0.5

## Point above/below the part's centre at height y.
func _at(p: Dictionary, y: float) -> Vector3:
	return Vector3(p.c[0], y, p.c[2])

## Saves the mesher's contents as component `name`. `extra` are
## [mesh, transform, material key] nodes added beside the merged mesh.
func _comp(name: String, m: SwoopyMesher, extra := []) -> void:
	var id := "ut_kit_" + name
	var path := "%s/%s/%s.tscn" % [KIT_DIR, id, id]
	if make_kit:
		var r := Node3D.new()
		r.name = id
		var gb := Node3D.new()
		gb.name = "Greybox"
		r.add_child(gb)
		gb.owner = r
		if not m.is_empty():
			var holder := Node3D.new()
			var mi := m.commit(k, holder, name, name.to_snake_case())
			holder.remove_child(mi)
			gb.add_child(mi)
			mi.owner = r
			holder.free()
		for i in extra.size():
			var e := MeshInstance3D.new()
			e.name = "%s%s" % [name, "" if i == 0 and m.is_empty() else "_%d" % (i + 1)]
			e.mesh = k._save_mesh(extra[i][0], "%s_%d" % [name.to_snake_case(), i + 1])
			e.transform = extra[i][1]
			e.material_override = k.mats[extra[i][2]]
			gb.add_child(e)
			e.owner = r
		r.set_meta("ftf_asset_id", id)
		r.set_meta("ftf_district", "kit")
		r.set_meta("ftf_tier", "component")
		r.set_meta("ftf_greybox_size", _aabb(r).size)
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
		var ps := PackedScene.new()
		ps.pack(r)
		ResourceSaver.save(ps, path)
		r.free()
	var scene: PackedScene = load(path)
	var inst := scene.instantiate()
	comp[name] = {"scene": scene, "aabb": _aabb(inst)}
	inst.free()

func _aabb(n: Node) -> AABB:
	var box := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var c: Node = mi
		while c != n:
			xf = (c as Node3D).transform * xf
			c = c.get_parent()
		var b: AABB = xf * (mi as MeshInstance3D).mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box

func _put(parts: Array, name: String, b: Basis, o: Vector3) -> void:
	parts.append([name, Transform3D(b.orthonormalized(), o)])

func _eat(eaten: Dictionary, ps: Array) -> void:
	for p: Dictionary in ps:
		eaten[p.path] = true

## Rewrites an asset scene: the pieces that were mapped go, kit instances come
## in, everything else under Greybox stays as the asset's own meshes.
func _assemble(a: Dictionary, parts: Array, eaten: Dictionary) -> void:
	var r: Node3D = (load(a.scene) as PackedScene).instantiate()
	var gb: Node3D = r.get_node("Greybox")
	for c in gb.get_children():
		if c.scene_file_path.contains("/assets/kit/"):      # from an earlier run
			gb.remove_child(c)
			c.free()
	for path: String in eaten:
		var n := gb.get_node_or_null(path)
		if n:
			n.get_parent().remove_child(n)
			n.free()
	for c in gb.get_children():                              # groups left empty
		if c.get_class() == "Node3D" and c.get_child_count() == 0:
			gb.remove_child(c)
			c.free()
	var count := {}
	for p in parts:
		var name: String = p[0]
		var inst: Node3D = (comp[name].scene as PackedScene).instantiate()
		count[name] = count.get(name, 0) + 1
		used[name] = used.get(name, 0) + 1
		inst.name = "%s_%02d" % [name, count[name]]
		inst.transform = p[1]
		gb.add_child(inst)
		inst.owner = r
	for mi in gb.find_children("*", "MeshInstance3D", true, false):
		if mi.owner == r:
			kept += 1
	r.set_meta("ftf_assembly", true)
	r.set_meta("ftf_greybox_size", _aabb(r).size)
	var ps := PackedScene.new()
	ps.pack(r)
	ResourceSaver.save(ps, a.scene)
	r.free()
	assemblies += 1

# =============================================================================
# components
# =============================================================================

func _cyl(m: SwoopyMesher, y0: float, y1: float, r: float, mat: String, segs := 32, r_top := -1.0) -> void:
	m.prism(Vector3(0, y0, 0), r, r if r_top < 0.0 else r_top, y1 - y0, segs, mat)

func _needle(name: String, r: float, h: float, pod_r: float, spike: float, pod_drop: float) -> void:
	var m := SwoopyMesher.new()
	_cyl(m, -spike - h, -spike, r, "light", 32, r * 0.6)
	_cyl(m, -spike - pod_drop, -spike - pod_drop + 10.0, pod_r, "accent")
	_cyl(m, -spike, 0.0, r * 0.24, "light", 16, 0.0)
	_comp(name, m)

func _round(name: String, r: float, h: float) -> void:
	var m := SwoopyMesher.new()
	_cyl(m, -22.0 - h, -22.0, r, "light")
	_cyl(m, -22.0 - 75.0, -22.0 - 70.0, r + 3.0, "accent")
	_cyl(m, -22.0, 0.0, r * 0.64, "mid")
	_comp(name, m)

func _tiered(name: String, w: float) -> void:
	var m := SwoopyMesher.new()
	m.box(Vector3(0, -20, 0), Vector3(w * 0.46, 40, w * 0.46), I, "light")
	m.box(Vector3(0, -70, 0), Vector3(w * 0.72, 60, w * 0.72), I, "mid")
	m.box(Vector3(0, -170, 0), Vector3(w, 140, w), I, "light")
	_comp(name, m)

func _block(name: String, size: Vector3, mat: String) -> void:
	var m := SwoopyMesher.new()
	m.box(Vector3(0, -size.y * 0.5, 0), size, I, mat)
	_comp(name, m)

func _facade(name: String, slab: float) -> void:
	var m := SwoopyMesher.new()
	m.box(Vector3(0, 16.5, 0), Vector3(66, 33, 52), I, "mid")              # podium
	for x: float in [-27.0, -9.0, 9.0, 27.0]:
		m.box(Vector3(x, 48.75, -20), Vector3(2.4, 31.5, 2.4), I, "light")  # columns, road side
	m.box(Vector3(0, 48.75, 8), Vector3(58, 31.5, 30), I, "dark")          # lobby
	m.box(Vector3(0, 64.5 + slab * 0.5, 0), Vector3(66, slab, 46), I, "light")
	m.box(Vector3(0, 64.5 + slab + 1.5, 0), Vector3(70, 3, 50), I, "accent")
	m.box(Vector3(-10, 64.5 + slab + 3.0 + 15.0, 10), Vector3(30, 30, 22), I, "mid")
	_comp(name, m)

func _components() -> void:
	# --- towers: origin at the very top, the shaft sinks ---
	_needle("NeedleSmall", 8.0, 150.0, 17.5, 36.0, 14.0)
	_needle("NeedleMedium", 11.0, 200.0, 24.0, 45.0, 18.0)
	_needle("NeedleLarge", 15.0, 300.0, 33.0, 60.0, 24.0)
	_round("RoundTower", 17.0, 280.0)
	_round("RoundTowerWide", 25.0, 240.0)
	var m := SwoopyMesher.new()
	m.box(Vector3(0, -14 - 175, 0), Vector3(48, 350, 22), I, "light")
	m.box(Vector3(26, -182, 0), Vector3(4, 364, 24), I, "accent")           # fin, 14 m proud
	m.box(Vector3(0, -22 - 171, 11.0), Vector3(39, 342, 1.5), I, "dark")    # glazing strip
	_comp("SlabTower", m)
	_tiered("TieredTower", 44.0)
	_tiered("TieredTowerWide", 58.0)
	# --- city towers: a podium, and three towers that sink into it ---
	_block("CityPodium", Vector3(74, 40, 74), "mid")
	m = SwoopyMesher.new()
	m.box(Vector3(0, -24 - 170, 0), Vector3(34, 340, 34), I, "light")
	m.box(Vector3(0, -12, 0), Vector3(24, 24, 24), I, "accent")
	m.box(Vector3(0, -24 - 28, 0), Vector3(35, 36, 21), I, "dark")
	_comp("CityTowerShaft", m)
	m = SwoopyMesher.new()
	_cyl(m, -180.0, 0.0, 17.0, "light", 32, 10.2)
	_cyl(m, -46.0, -40.0, 21.5, "accent")
	_comp("CityTowerDisc", m)
	m = SwoopyMesher.new()
	m.box(Vector3(0, -50, 0), Vector3(32, 100, 32), I, "accent")
	m.box(Vector3(0, -100 - 95, 0), Vector3(49, 190, 40), I, "light")
	m.box(Vector3(0, -110 - 65, 0), Vector3(51, 130, 4), I, "dark")
	_comp("CityTowerStepped", m)
	# --- blocks: origin at the roof centre ---
	_block("FlankBlockTall", Vector3(42, 290, 48), "light")
	_block("FlankBlock", Vector3(42, 190, 48), "light")
	_block("FlankBlockLow", Vector3(42, 90, 48), "mid")
	_block("BackdropBlock", Vector3(50, 220, 60), "mid")
	_block("QuayBlock", Vector3(30, 80, 50), "floor")
	m = SwoopyMesher.new()
	m.box(Vector3(0, -24 - 28, -24), Vector3(22, 56, 44), I, "light")       # three steps, 12 m apart
	m.box(Vector3(0, -12 - 34, 0), Vector3(22, 68, 44), I, "mid")
	m.box(Vector3(0, -40, 24), Vector3(22, 80, 44), I, "light")
	_comp("TerraceBlock", m)
	# facade blocks stand on their base: origin at the foot of the podium
	_facade("FacadeBlockLow", 80.0)
	_facade("FacadeBlockMid", 105.0)
	_facade("FacadeBlockHigh", 135.0)
	_block("SkyBridgeSpan", Vector3(SPAN, 8, 12), "accent")
	# --- supports ---
	_block("PylonShaft", Vector3(20, 135, 8), "mid")
	m = SwoopyMesher.new()
	m.box(Vector3.ZERO, Vector3(44, 4, 10), I, "mid")                       # origin at its centre
	_comp("PylonHead", m)
	m = SwoopyMesher.new()
	m.box(Vector3(0, -5, 0), Vector3(96, 10, 8), I, "light")                # lintel
	m.box(Vector3(0, -10.3, 0), Vector3(80, 0.6, 1), I, "glow")
	for x: float in [-44.0, 44.0]:
		m.box(Vector3(x, -55, 0), Vector3(8, 110, 8), I, "light")
	_comp("Portal", m)
	# arches stand on their springing line: origin at its centre, on the water
	_comp("SkyArch", SwoopyMesher.new(), [[k.arch_mesh(72.0, 175.0, 5.0, 6.0), Transform3D.IDENTITY, "accent"]])
	_comp("WaterArch", SwoopyMesher.new(), [[k.arch_mesh(60.0, 97.0, 7.0, 12.0), Transform3D.IDENTITY, "accent"]])
	# arcade bay: origin at the springing centre, the two piers sink
	m = SwoopyMesher.new()
	for x: float in [-54.0, 54.0]:
		m.box(Vector3(x, -40, 0), Vector3(26, 80, 30), I, "mid")
	_comp("ArcadeBay", m, [[k.arch_mesh(48.0, 52.0, 6.0, 9.0), Transform3D.IDENTITY, "light"]])
	# --- the radial city ---
	_block("TerraceStepHigh", Vector3(94, 40, 68), "light")
	_block("TerraceStepMid", Vector3(94, 30, 74), "light")
	_block("TerraceStepLow", Vector3(94, 20, 80), "floor")
	for l: int in BAR_LENGTHS:
		_block("CourtBar%d" % l, Vector3(18, 80, l), "light")
	_block("AccentSquare", Vector3(30, 200, 30), "accent")
	m = SwoopyMesher.new()
	_cyl(m, -200.0, 0.0, 16.0, "accent")
	_comp("AccentRound", m)
	# --- far islands ---
	m = SwoopyMesher.new()
	_cyl(m, -12.0, 0.0, 260.0, "floor", 16)
	_comp("IslandBase", m)
	_block("FarTowerSquare", Vector3(48, 260, 48), "mid")
	_block("FarTowerSlab", Vector3(64, 260, 40), "mid")
	_block("FarTowerWide", Vector3(64, 260, 64), "mid")
	m = SwoopyMesher.new()
	_cyl(m, -260.0, 0.0, 22.0, "mid", 16)
	_comp("FarTowerRound", m)
	# --- set-piece bays ---
	m = SwoopyMesher.new()                                                  # stands on its base
	m.box(Vector3(0, 15.5, 0), Vector3(54, 31, 26), I, "light")
	m.box(Vector3(0, 32.5, 0), Vector3(70, 3, 40), I, "accent")
	m.box(Vector3(30, 52, 14), Vector3(2, 36, 2), I, "light")
	_comp("BayPavilion", m)
	_block("CircusBay", Vector3(30, 80, 26), "light")
	m = SwoopyMesher.new()
	m.box(Vector3(0, -50, 0), Vector3(26, 100, 42), I, "light")
	m.box(Vector3(12, 1.5, 0), Vector3(2, 3, 42), I, "accent")              # lip on the downhill edge
	_comp("HillTier", m)

# =============================================================================
# mapping
# =============================================================================

func _map(a: Dictionary, parts: Array, eaten: Dictionary) -> void:
	var id: String = a.id
	var ps: Array = a.parts
	# parts by their group ("" for the asset itself), then by name
	var groups := {}
	for p: Dictionary in ps:
		var dir: String = (p.path as String).get_base_dir()
		if not groups.has(dir):
			groups[dir] = {}
		groups[dir][p.name] = p
	if id != "ut_terraces_TerraceHill":      # its crown tower stands on the tiers and can't sink
		for dir in groups:
			_tower(groups[dir], parts, eaten)
	var flat: Dictionary = groups.get("", {})
	if id.begins_with("ut_base_Fabric_"):
		_city(ps, flat, parts, eaten)
	elif id.begins_with("ut_base_FarSkyline_"):
		_island(ps, parts, eaten)
	elif id.contains("_Pylons_"):
		for p: Dictionary in ps:
			if (p.name as String).begins_with("Cap"):
				_put(parts, "PylonHead", _basis(p), _v(p.c))
			else:
				_put(parts, "PylonShaft", _basis(p), _at(p, _top(p)))
		_eat(eaten, ps)
	elif id.contains("_Portals_"):
		var l: Dictionary = flat["Lintel"]
		_put(parts, "Portal", _basis(l), _at(l, _top(l)))
		_eat(eaten, ps)
	elif id.contains("_SkyArches_"):
		_put(parts, "SkyArch", _basis(ps[0]), _at(ps[0], _bot(ps[0])))
		_eat(eaten, ps)
	elif id == "ut_terraces_WaterArches":
		for p: Dictionary in ps:
			_put(parts, "WaterArch", _basis(p), _at(p, _bot(p)))
		_eat(eaten, ps)
	elif id.contains("SkyBridge"):
		_bridge(ps[0], parts)
		_eat(eaten, ps)
	elif id.contains("_NorthFacades_Block"):
		var pod: Dictionary = flat["Podium"]
		var s: float = flat["Slab"].size[1]
		_put(parts, "FacadeBlockLow" if s <= 90.0 else ("FacadeBlockMid" if s <= 118.0 else "FacadeBlockHigh"), _facade_basis(flat), _at(pod, _bot(pod)))
		_eat(eaten, ps)
	elif id.contains("_OuterTerraces_"):
		var hi: Dictionary = ps[2]
		var mid: Dictionary = ps[1]
		var b := _basis(mid)
		if (_v(hi.c) - _v(mid.c)).dot(b.z) < 0.0:
			b = b.rotated(UP, PI)
		_put(parts, "TerraceBlock", b, _at(mid, _top(hi)))
		_eat(eaten, ps)
	elif id.contains("_Walls_") or id.contains("_Flanks_"):
		var p: Dictionary = ps[0]
		var h: float = p.size[1]
		_put(parts, "FlankBlockTall" if h > 190.5 else ("FlankBlock" if h > 90.0 else "FlankBlockLow"), _basis(p), _at(p, _top(p)))
		_eat(eaten, ps)
	elif id.contains("_Backdrop_"):
		_put(parts, "BackdropBlock", _basis(ps[0]), _at(ps[0], _top(ps[0])))
		_eat(eaten, ps)
	elif id.contains("_InnerQuay_"):
		_put(parts, "QuayBlock", _basis(ps[0]), _at(ps[0], _top(ps[0])))
		_eat(eaten, ps)
	elif id == "ut_skyway_CrestFrame":
		_bridge(flat["SkyBridge"], parts)
		_eat(eaten, [flat["SkyBridge"], flat["SkyBridgeGlaze"]])
	elif id == "ut_concourse_BayFront":
		for p: Dictionary in ps:
			if (p.name as String).begins_with("Pavilion"):
				_put(parts, "BayPavilion", _basis(p), _at(p, _bot(p)))
		_eat(eaten, ps)
	elif id == "ut_hairpin_Circus":
		for p: Dictionary in ps:
			_put(parts, "CircusBay", _basis(p), _at(p, _top(p)))
		_eat(eaten, ps)
	elif id == "ut_arcade_Arcade":
		for p: Dictionary in ps:
			if p.name == "Arch":
				_put(parts, "ArcadeBay", _basis(p), _at(p, _bot(p)))
		_eat(eaten, ps)
	elif id == "ut_terraces_TerraceHill":
		for p: Dictionary in ps:
			var n: String = p.name
			if not n.begins_with("Tier"):
				continue
			var b := _basis(p)
			var lip: Dictionary = flat.get(n.replace("Tier", "Lip"), {})
			if not lip.is_empty():
				if (_v(lip.c) - _v(p.c)).dot(b.x) < 0.0:
					b = b.rotated(UP, PI)
				_eat(eaten, [lip])
			_put(parts, "HillTier", b, _at(p, _top(p)))
			_eat(eaten, [p])

## The facade component has its columns on -Z and its crown toward -X.
func _facade_basis(flat: Dictionary) -> Basis:
	var pod: Dictionary = flat["Podium"]
	var b := _basis(pod)
	var col := Vector3.ZERO
	for n: String in flat:
		if n.begins_with("Col"):
			col += _v(flat[n].c) - _v(pod.c)
	col.y = 0.0
	# the podium is 66 x 52; the columns stand along one of its long sides
	var best := b
	var best_d := -INF
	for i in 4:
		var t := b.rotated(UP, PI * 0.5 * i)
		var d := (-t.z).dot(col.normalized())
		if d > best_d:
			best_d = d
			best = t
	return best

## One of the four tower designs, if this group is one.
func _tower(g: Dictionary, parts: Array, eaten: Dictionary) -> void:
	if g.has("Shaft") and g.has("Pod") and g.has("Spike"):
		var w: float = g["Shaft"].size[0]
		_put(parts, "NeedleSmall" if w < 20.0 else ("NeedleMedium" if w < 26.0 else "NeedleLarge"), _basis(g["Shaft"]), _at(g["Shaft"], _top(g["Spike"])))
		_eat(eaten, [g["Shaft"], g["Pod"], g["Spike"]])
	elif g.has("Shaft") and g.has("Band1") and g.has("Top"):
		_put(parts, "RoundTower" if g["Shaft"].size[0] <= 42.0 else "RoundTowerWide", _basis(g["Shaft"]), _at(g["Shaft"], _top(g["Top"])))
		_eat(eaten, [g["Shaft"], g["Band1"], g["Top"]])
	elif g.has("Shaft") and g.has("Fin") and g.has("Glaze") and not g.has("Podium"):
		_put(parts, "SlabTower", _basis(g["Shaft"]), _at(g["Shaft"], _top(g["Fin"])))
		_eat(eaten, [g["Shaft"], g["Fin"], g["Glaze"]])
	elif g.has("T1") and g.has("T2") and g.has("T3"):
		_put(parts, "TieredTower" if g["T1"].size[0] < 48.0 else "TieredTowerWide", _basis(g["T1"]), _at(g["T1"], _top(g["T3"])))
		_eat(eaten, [g["T1"], g["T2"], g["T3"]])

## A deck as one or more spans along its long side; the ends run into what it joins.
func _bridge(p: Dictionary, parts: Array) -> void:
	var b := _basis(p)
	var along := b.x
	var l: float = p.size[0]
	if p.size[2] > l:
		l = p.size[2]
		along = b.z
		b = b.rotated(UP, PI * 0.5)
	var n := maxi(1, roundi(l / SPAN))
	for i in n:
		_put(parts, "SkyBridgeSpan", b, _at(p, _top(p)) + along * ((i - (n - 1) * 0.5) * SPAN))

func _city(ps: Array, flat: Dictionary, parts: Array, eaten: Dictionary) -> void:
	if flat.has("Podium"):
		var pod: Dictionary = flat["Podium"]
		_put(parts, "CityPodium", _basis(pod), _at(pod, _top(pod)))
		if flat.has("Crown"):
			_put(parts, "CityTowerShaft", _basis(flat["Shaft"]), _at(pod, _top(flat["Crown"])))
		elif flat.has("Disc"):
			_put(parts, "CityTowerDisc", _basis(flat["Shaft"]), _at(pod, _top(flat["Shaft"])))
		else:
			_put(parts, "CityTowerStepped", _basis(flat["Lower"]), _at(pod, _top(flat["Upper"])))
		_eat(eaten, ps)
		return
	for p: Dictionary in ps:
		var n: String = p.name
		if n.begins_with("Step"):
			_put(parts, STEP_NAMES[int(n.substr(4, 1))], _basis(p), _at(p, _top(p)))
		elif n.begins_with("Arc") or n.begins_with("Rad"):
			var l := 70
			for c: int in BAR_LENGTHS:
				if c <= float(p.size[2]) + 0.6:
					l = c
			_put(parts, "CourtBar%d" % l, _basis(p), _at(p, _top(p)))
		elif n == "Accent":
			_put(parts, "AccentRound" if (p.mesh as String).contains("cyl") else "AccentSquare", _basis(p), _at(p, _top(p)))
		else:
			continue
		_eat(eaten, [p])

func _island(ps: Array, parts: Array, eaten: Dictionary) -> void:
	for p: Dictionary in ps:
		var b := _basis(p)
		var o := _at(p, _top(p))
		if p.name == "Base":
			_put(parts, "IslandBase", b, o)
		elif (p.mesh as String).contains("cyl"):
			_put(parts, "FarTowerRound", b, o)
		else:
			var lo: float = minf(p.size[0], p.size[2])
			var hi: float = maxf(p.size[0], p.size[2])
			if hi < 56.0:
				_put(parts, "FarTowerSquare", b, o)
			elif lo >= 52.0:
				_put(parts, "FarTowerWide", b, o)
			else:
				_put(parts, "FarTowerSlab", b if p.size[0] >= p.size[2] else b.rotated(UP, PI * 0.5), o)
	_eat(eaten, ps)
