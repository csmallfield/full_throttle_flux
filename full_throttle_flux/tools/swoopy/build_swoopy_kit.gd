extends SceneTree
## Rebuilds Swoopy's structures from a kit of reusable components.
##
##   godot --headless --path . -s res://tools/swoopy/build_swoopy_kit.gd
##
## Writes scenes/tracks/swoopy/assets/kit/sw_kit_<Name>/sw_kit_<Name>.tscn (one
## scene per component, gray box mesh in meshes/gen_kit_*.res) and rewrites the
## asset scenes of the piers, webs, overhead, platforms and needles districts
## as assemblies: a Greybox node holding instances of kit scenes, all at scale 1.
## The layout scene is not touched, so every asset keeps its id and placement.
##
## WARNING: overwrites those asset scenes and the kit scenes. Once a component
## has art in its scene, don't re-run this (or pass the districts you do want:
##   -- piers webs).  `--no-kit` keeps the existing kit scenes and only
## re-assembles.
##
## Everything is built from the deck downward in fixed sections; the lowest
## section sinks into the ground, a base or a footing, which takes up the
## difference in height. Heads sit in the banked track frame on a barrel, so
## the bank shows at one joint instead of in every shaft.

const DIR := "res://scenes/tracks/swoopy"
const TRACK := "res://scenes/tracks/test_circuit_5_live.tscn"
const KIT_DIR := DIR + "/assets/kit"
const G := SwoopyLayout.GROUND_Y
const BARREL := 10.5       # head pivot (girder underside) down to its barrel
const SHAFT_H := 64.0
const LATTICE_H := 72.0
const BASE_H := 288.0
const LEG_H := 128.0
const TRUSS_L := 48.0
const PANEL_H := 120.0
const PANEL_LENGTHS := [16, 28, 40, 52]
const NEEDLE_H := 1000.0
const TOWER_LAT := 63.0
const I := Basis.IDENTITY

var k: UtopiaKit
var L: SwoopyLayout
var comp := {}          # component name -> {scene, aabb}
var placed := {}        # asset id -> its transform in the layout
var axis := {}          # pier id -> barrel centre (the support's vertical axis)
var used := {}          # component name -> placements
var make_kit := true
var assemblies := 0

func _initialize() -> void:
	var args := Array(OS.get_cmdline_user_args())
	make_kit = not args.has("--no-kit")
	args.erase("--no-kit")
	var track: Node3D = load(TRACK).instantiate()
	for n in ["SwoopyCity", "SwoopyLighting"]:
		if track.has_node(n):
			track.get_node(n).free()
	root.add_child(track)
	await process_frame
	k = UtopiaKit.new(track)
	L = SwoopyLayout.new(k)
	L._plan_clusters()
	k.current_district = "kit"
	var lay: Node3D = (load(DIR + "/swoopy_layout.tscn") as PackedScene).instantiate()
	for g in lay.get_children():
		for c in g.get_children():
			if c is Node3D:
				placed[String(c.name)] = (g as Node3D).transform * (c as Node3D).transform
	lay.free()
	_components()
	for p in L.piers:
		axis[p.id] = L.girder_pt(p.d, 0.0, L.GIRDER_BOT - BARREL)
	for id in ["piers", "webs", "overhead", "platforms", "needles"]:
		if args.is_empty() or args.has(id):
			call("_build_" + id)
	var names := used.keys()
	names.sort()
	var total := 0
	for n in names:
		total += used[n]
		print("  %-22s %4d" % [n, used[n]])
	print("kit: %d components, %d assemblies, %d placements" % [comp.size(), assemblies, total])
	for n in comp:
		if not used.has(n) and args.is_empty():
			push_warning("component %s is not used" % n)
	print("KIT OK")
	quit()

# =============================================================================
# plumbing
# =============================================================================

func _kit_path(name: String) -> String:
	return "%s/sw_kit_%s/sw_kit_%s.tscn" % [KIT_DIR, name, name]

## Saves the mesher's contents as component `name` (or loads the existing one).
func _comp(name: String, m: SwoopyMesher, shadows := true) -> void:
	var path := _kit_path(name)
	if make_kit:
		var id := "sw_kit_" + name
		var holder := Node3D.new()
		var mi := m.commit(k, holder, name, name.to_snake_case(), shadows)
		var r := Node3D.new()
		r.name = id
		var gb := Node3D.new()
		gb.name = "Greybox"
		r.add_child(gb)
		gb.owner = r
		holder.remove_child(mi)
		gb.add_child(mi)
		mi.owner = r
		holder.free()
		r.set_meta("ftf_asset_id", id)
		r.set_meta("ftf_district", "kit")
		r.set_meta("ftf_tier", "component")
		r.set_meta("ftf_greybox_size", mi.mesh.get_aabb().size)
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
		var ps := PackedScene.new()
		ps.pack(r)
		ResourceSaver.save(ps, path)
		r.free()
	var scene: PackedScene = load(path)
	var inst := scene.instantiate()
	var box := AABB()
	var first := true
	for mi2 in inst.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = (mi2 as MeshInstance3D).transform * (mi2 as MeshInstance3D).mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	inst.free()
	comp[name] = {"scene": scene, "aabb": box}

func _t(b: Basis, o: Vector3) -> Transform3D:
	return Transform3D(b, o)

func _flip(b: Basis) -> Basis:
	return b.rotated(Vector3.UP, PI)

## Basis whose +Z runs along the (flattened) direction f.
func _along(f: Vector3) -> Basis:
	var z := Vector3(f.x, 0, f.z).normalized()
	return Basis(Vector3.UP.cross(z).normalized(), Vector3.UP, z)

## Rewrites one asset scene as an assembly of kit instances. parts: [[name, world xf], ...]
func _assemble(district: String, asset: String, parts: Array, extra := {}) -> void:
	var id := "sw_%s_%s" % [district, asset]
	if not placed.has(id):
		push_warning("%s is not in the layout; skipped" % id)
		return
	var path := "%s/assets/%s/%s/%s.tscn" % [DIR, district, id, id]
	var old: Node = (load(path) as PackedScene).instantiate()
	var r := Node3D.new()
	r.name = id
	for key in ["ftf_asset_id", "ftf_district", "ftf_tier", "ftf_source_nodes"]:
		if old.has_meta(key):
			r.set_meta(key, old.get_meta(key))
	old.free()
	r.set_meta("ftf_assembly", true)
	for key in extra:
		r.set_meta(key, extra[key])
	var gb := Node3D.new()
	gb.name = "Greybox"
	r.add_child(gb)
	gb.owner = r
	var inv: Transform3D = (placed[id] as Transform3D).affine_inverse()
	var count := {}
	var box := AABB()
	for i in parts.size():
		var name: String = parts[i][0]
		var xf: Transform3D = inv * (parts[i][1] as Transform3D)
		xf.basis = xf.basis.orthonormalized()
		var inst: Node3D = (comp[name].scene as PackedScene).instantiate()
		count[name] = count.get(name, 0) + 1
		used[name] = used.get(name, 0) + 1
		inst.name = "%s_%02d" % [name, count[name]]
		inst.transform = xf
		gb.add_child(inst)
		inst.owner = r
		var b: AABB = xf * (comp[name].aabb as AABB)
		box = b if i == 0 else box.merge(b)
	r.set_meta("ftf_greybox_size", box.size)
	var ps := PackedScene.new()
	ps.pack(r)
	ResourceSaver.save(ps, path)
	r.free()
	assemblies += 1

## Sections of height h hung below y_top; returns the new bottom.
func _stack(parts: Array, name: String, ax: Vector3, b: Basis, y_top: float, n: int, h: float) -> float:
	for i in n:
		y_top -= h
		parts.append([name, _t(b, Vector3(ax.x, y_top, ax.z))])
	return y_top

## Sections hung below y_top until the lowest one reaches y_min.
func _stack_to(parts: Array, name: String, ax: Vector3, b: Basis, y_top: float, y_min: float, h: float) -> float:
	while y_top > y_min:
		y_top -= h
		parts.append([name, _t(b, Vector3(ax.x, y_top, ax.z))])
	return y_top

func _lattice(parts: Array, ax: Vector3, b: Basis, y_top: float, n: int, first_floor := 0) -> float:
	for i in n:
		y_top -= LATTICE_H
		parts.append(["LatticeSectionFloor" if (i + first_floor) % 3 == 0 else "LatticeSection",
			_t(b, Vector3(ax.x, y_top, ax.z))])
	return y_top

func _footings(parts: Array, ax: Vector3, b: Basis, hx: float, hz: float) -> void:
	for c: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		parts.append(["Footing", _t(b, Vector3(ax.x, G, ax.z) + b.x * c.x * hx + b.z * c.y * hz)])

# =============================================================================
# components (local space; +X right of travel, +Y up, -Z travel)
# =============================================================================

func _components() -> void:
	_c_supports()
	_c_webs()
	_c_overhead()
	_c_platforms()
	_c_needles()

func _barrel(m: SwoopyMesher, length: float) -> void:
	# a drum along the track: the head rolls about it, so any bank looks the same
	m.prism(Vector3(0, -BARREL, -length * 0.5), 5.0, 5.0, length, 16, "steel",
		Basis(Vector3.RIGHT, Vector3.BACK, Vector3.DOWN))

func _lattice_bay(m: SwoopyMesher, bot: Array, top: Array) -> void:
	for c in 4:
		var c2 := (c + 1) % 4
		m.beam(top[c], top[c2], 3.6, 3.6, "steel")
		m.beam(bot[c], top[c2], 2.2, 2.2, "steel")
		m.beam(bot[c2], top[c], 2.2, 2.2, "steel")

func _ring(hx: float, hz: float, y: float) -> Array:
	return [Vector3(-hx, y, -hz), Vector3(hx, y, -hz), Vector3(hx, y, hz), Vector3(-hx, y, hz)]

func _c_supports() -> void:
	var m := SwoopyMesher.new()
	# head for the monolith and split piers: pivot under the girder, banked frame
	m.box(Vector3(0, -2.2, 0), Vector3(28.0, 4.4, 15.0), I, "concrete")
	for s: float in [-1.0, 1.0]:
		m.box(Vector3(s * 8.0, -0.2, 0), Vector3(4.0, 1.0, 5.0), I, "steel")
		m.box(Vector3(0, -8.4, s * 5.5), Vector3(11.0, 8.0, 3.0), I, "concrete_dk")
	_barrel(m, 16.0)
	_comp("PierHead", m)
	# head for the trestles: wider, longer barrel
	m = SwoopyMesher.new()
	m.box(Vector3(0, -2.2, 0), Vector3(40.0, 4.4, 28.0), I, "concrete")
	for s: float in [-1.0, 1.0]:
		m.box(Vector3(s * 8.0, -0.2, 0), Vector3(4.0, 1.0, 5.0), I, "steel")
		m.box(Vector3(0, -8.4, s * 11.0), Vector3(13.0, 8.0, 3.0), I, "concrete_dk")
	_barrel(m, 27.0)
	_comp("TrestleHead", m)
	# shaft sections: three sizes, a band at the foot of each hides the joint
	for s in [["A", 18.0, 12.0], ["B", 26.0, 16.0], ["C", 34.0, 21.0]]:
		m = SwoopyMesher.new()
		m.box(Vector3(0, SHAFT_H * 0.5, 0), Vector3(s[1], SHAFT_H, s[2]), I, "concrete")
		m.box(Vector3(0, 1.5, 0), Vector3(s[1] + 3.0, 3.0, s[2] + 3.0), I, "concrete_dk")
		_comp("PierShaft" + s[0], m)
	# stepped plinth with a sleeve the lowest shaft section sinks into
	m = SwoopyMesher.new()
	m.block(Vector3.ZERO, 74.0, 46.0, 6.0, I, "concrete_dk")
	m.block(Vector3.ZERO, 56.0, 34.0, 20.0, I, "concrete")
	m.block(Vector3.ZERO, 41.0, 27.0, 30.0, I, "concrete_dk")
	_comp("PierBase", m)
	# fork for the split piers: two raking legs under a crosshead
	m = SwoopyMesher.new()
	m.block(Vector3.ZERO, 28.0, 16.0, 10.0, I, "concrete_dk")
	var la := Vector3(-7.0, 8.0, 0)
	var lb := Vector3(7.0, 8.0, 0)
	var ta := Vector3(-10.5, 193.0, 0)
	var tb := Vector3(10.5, 193.0, 0)
	m.beam(la, ta, 9.0, 10.0, "concrete", Vector3.BACK)
	m.beam(lb, tb, 9.0, 10.0, "concrete", Vector3.BACK)
	m.beam(la.lerp(ta, 0.72), lb.lerp(tb, 0.72), 5.0, 6.0, "concrete_dk", Vector3.BACK)
	m.box(Vector3(0, 196.0, 0), Vector3(32.0, 8.0, 13.0), I, "concrete")
	_comp("PierFork", m)
	# lattice tower section (trestles and the overhead scaffold towers)
	for floor in [false, true]:
		m = SwoopyMesher.new()
		for c: Vector3 in _ring(16.0, 11.0, 0.0):
			m.block(c, 7.0, 7.0, LATTICE_H, I, "concrete")
		_lattice_bay(m, _ring(16.0, 11.0, 0.0), _ring(16.0, 11.0, LATTICE_H - 1.8))
		if floor:
			m.box(Vector3(0, LATTICE_H - 1.5, 0), Vector3(45.0, 3.0, 35.0), I, "concrete_dk")
		_comp("LatticeSectionFloor" if floor else "LatticeSection", m)
	# splayed base for the trestles: four levels, 88 x 60 at the bottom
	m = SwoopyMesher.new()
	var bot := _ring(44.0, 30.0, 0.0)
	var top := _ring(16.0, 11.0, BASE_H)
	for c in 4:
		m.beam(bot[c], top[c], 7.0, 7.0, "concrete", Vector3.BACK)
	var prev := bot
	for li in range(1, 5):
		var ring := []
		for c in 4:
			ring.append((bot[c] as Vector3).lerp(top[c], li / 4.0 - (0.006 if li == 4 else 0.0)))
		_lattice_bay(m, prev, ring)
		prev = ring
	_comp("LatticeBase", m)
	# pedestal wherever a leg meets the street
	m = SwoopyMesher.new()
	m.block(Vector3.ZERO, 14.0, 14.0, 12.0, I, "concrete_dk")
	_comp("Footing", m)

func _c_webs() -> void:
	var m := SwoopyMesher.new()
	# 48 m of truss, two panels, +Z along the link; chords at y 1.7 and 13.7
	var h := TRUSS_L * 0.5
	var y0 := 1.7
	var y1 := 13.7
	m.beam(Vector3(0, y1, -h), Vector3(0, y1, h), 3.4, 3.4, "steel")
	m.beam(Vector3(0, y0, -h), Vector3(0, y0, h), 3.4, 3.4, "steel")
	for z: float in [-h, 0.0]:
		m.beam(Vector3(0, y0, z), Vector3(0, y1, z), 2.4, 2.4, "steel")
	m.beam(Vector3(0, y1, -h), Vector3(0, y0, 0), 1.9, 1.9, "steel")
	m.beam(Vector3(0, y0, 0), Vector3(0, y1, h), 1.9, 1.9, "steel")
	_comp("WebTruss", m)
	m = SwoopyMesher.new()
	m.box(Vector3(0, 5.0, 0), Vector3(9.0, 10.0, TRUSS_L), I, "concrete")
	_comp("WebGirder", m)
	# clamp on the support; link ends finish inside it
	m = SwoopyMesher.new()
	m.box(Vector3(0, 9.0, 0), Vector3(20.0, 18.0, 30.0), I, "concrete_dk")
	_comp("WebNode", m)
	# hung work platforms: pivot on the slab top, +Z along the link
	for kind in ["Hangar", "Yard", "Pad"]:
		m = SwoopyMesher.new()
		m.box(Vector3(0, -2.0, 0), Vector3(54.0, 4.0, 78.0), I, "concrete")
		m.box(Vector3(0, -5.0, 0), Vector3(46.0, 2.0, 70.0), I, "concrete_dk")
		match kind:
			"Hangar":
				m.block(Vector3(0, 0, -14.0), 34.0, 30.0, 15.0, I, "pale")
				for t in 3:
					m.prism(Vector3(-14.0 + t * 14.0, 0, 22.0), 5.5, 5.5, 12.0, 12, "concrete")
			"Yard":
				var blocks := [[-14.0, -22.0, 10.0, 16.0, 9.0], [6.0, -8.0, 12.0, 20.0, 14.0],
					[-8.0, 10.0, 9.0, 12.0, 6.0], [14.0, 24.0, 13.0, 18.0, 11.0], [-16.0, 28.0, 8.0, 10.0, 15.0]]
				for t in blocks.size():
					var bl: Array = blocks[t]
					m.block(Vector3(bl[0], 0, bl[1]), bl[2], bl[3], bl[4], I, "concrete_dk" if t % 2 else "pale")
			"Pad":
				m.prism(Vector3(0, 0, 12.0), 20.0, 20.0, 0.8, 24, "pale")
				m.block(Vector3(0, 0, -26.0), 16.0, 12.0, 9.0, I, "concrete")
		var mb := Vector3(22.0, 0, 34.0)
		m.prism(mb, 1.2, 0.5, 46.0, 6, "steel")
		m.box(mb + Vector3.UP * 46.5, Vector3(2.0, 2.0, 2.0), I, "beacon")
		for s: float in [-1.0, 1.0]:
			for t: float in [-1.0, 1.0]:
				m.beam(Vector3(s * 25.0, 0, t * 36.0), Vector3(0, 12.0, t * 36.0), 1.2, 1.2, "steel")
		_comp("WebPlatform" + kind, m)

func _c_overhead() -> void:
	var m := SwoopyMesher.new()
	m.box(Vector3(0, LEG_H * 0.5, 0), Vector3(6.0, LEG_H, 6.0), I, "concrete")
	for y: float in [1.0, LEG_H * 0.5]:
		m.box(Vector3(0, y, 0), Vector3(7.6, 2.0, 7.6), I, "concrete_dk")
	_comp("OverheadLeg", m)
	# strut from a leg (pivot) into the girder flank, along +X
	m = SwoopyMesher.new()
	m.box(Vector3(20.0, 0, 0), Vector3(40.0, 3.0, 3.0), I, "steel")
	m.box(Vector3.ZERO, Vector3(9.0, 5.0, 9.0), I, "concrete_dk")
	_comp("LegTie", m)
	# side bracing between two legs, +Z from one to the other; stacks downward
	for len: int in PANEL_LENGTHS:
		m = SwoopyMesher.new()
		var h := len * 0.5
		for y: float in [0.0, PANEL_H * 0.5]:
			m.box(Vector3(0, y + PANEL_H * 0.5 - 1.3, 0), Vector3(2.6, 2.6, len), I, "steel")
			m.beam(Vector3(0, y, -h), Vector3(0, y + PANEL_H * 0.5 - 2.6, h), 1.8, 1.8, "steel")
			m.beam(Vector3(0, y, h), Vector3(0, y + PANEL_H * 0.5 - 2.6, -h), 1.8, 1.8, "steel")
		_comp("ScaffoldPanel%d" % len, m)
	# gallery portal: 92 m cross truss with knee braces; pivot on the lower chord
	m = SwoopyMesher.new()
	var l := Vector3(-46.0, 0, 0)
	var r := Vector3(46.0, 0, 0)
	m.beam(l, r, 2.6, 2.6, "steel")
	m.beam(l + Vector3.UP * 12.0, r + Vector3.UP * 12.0, 2.6, 2.6, "steel")
	for j in 6:
		var a := l.lerp(r, j / 6.0)
		var b := l.lerp(r, (j + 1) / 6.0)
		m.beam(a + Vector3.UP * (12.0 if j % 2 else 0.0), b + Vector3.UP * (0.0 if j % 2 else 12.0), 1.6, 1.6, "steel")
	m.beam(l + Vector3.DOWN * 14.0, l + Vector3.RIGHT * 14.0, 1.6, 1.6, "steel")
	m.beam(r + Vector3.DOWN * 14.0, r + Vector3.LEFT * 14.0, 1.6, 1.6, "steel")
	_comp("GalleryPortal", m)
	# lattice over the road from one portal to the next, +Z along
	m = SwoopyMesher.new()
	for s: float in [-1.0, 1.0]:
		m.beam(Vector3(s * 15.6, 0, -18.0), Vector3(s * 15.6, 0, 18.0), 1.8, 1.8, "steel")
	m.beam(Vector3(-15.6, 0, 0), Vector3(15.6, 0, 0), 1.4, 1.4, "steel")
	_comp("GalleryBay", m)
	# catwalk: light truss, walkway, pipe bundle and mast beacons
	m = SwoopyMesher.new()
	m.truss(Vector3(-46.0, 7.0, 0), Vector3(46.0, 7.0, 0), 7.0, 1.6, 9.0, "steel")
	m.box(Vector3(0, 7.6, 0), Vector3(92.0, 0.5, 4.0), I, "concrete_dk")
	for t: float in [-1.2, 1.2]:
		m.beam(Vector3(-46.0, -1.2, t), Vector3(46.0, -1.2, t), 1.0, 1.0, "pale")
	for s: float in [-1.0, 1.0]:
		m.box(Vector3(s * 46.0, 27.0, 0), Vector3(1.4, 1.4, 1.4), I, "beacon")
	_comp("CatwalkSpan", m)
	# beam across the road: tower gates and the upper deck's transfer girders
	m = SwoopyMesher.new()
	m.box(Vector3(0, 2.5, 0), Vector3(98.0, 5.0, 6.0), I, "concrete_dk")
	_comp("OverheadBeam", m)
	# scaffold tower top: three levels, floors cantilevered toward +X, mast
	m = SwoopyMesher.new()
	for c: Vector3 in _ring(16.0, 11.0, 0.0):
		m.block(c, 7.0, 7.0, LATTICE_H * 3.0, I, "concrete")
	for li in 3:
		_lattice_bay(m, _ring(16.0, 11.0, li * LATTICE_H), _ring(16.0, 11.0, (li + 1) * LATTICE_H - 1.8))
	for y: float in [80.0, 135.0, 180.0]:
		m.box(Vector3(14.0, y, 0), Vector3(58.0, 4.0, 48.0), I, "concrete")
		m.block(Vector3(30.0, y + 2.0, 0), 18.0, 24.0, y + 12.0, I, "pale")
	m.box(Vector3(0, 217.5, 0), Vector3(40.0, 3.0, 30.0), I, "concrete")
	m.prism(Vector3(0, 219.0, 0), 1.2, 0.4, 40.0, 6, "steel")
	m.box(Vector3(0, 260.0, 0), Vector3(2.0, 2.0, 2.0), I, "beacon")
	_comp("TowerCrown", m)
	# sky-bridge between the two towers
	m = SwoopyMesher.new()
	m.truss(Vector3(-TOWER_LAT, 10.0, 0), Vector3(TOWER_LAT, 10.0, 0), 10.0, 2.8, 14.0, "steel")
	m.box(Vector3(0, 11.5, 0), Vector3(TOWER_LAT * 2.0, 2.0, 12.0), I, "concrete")
	_comp("SkyBridge", m)
	# upper deck: one slab bay, and what lives on it
	m = SwoopyMesher.new()
	m.box(Vector3(0, 2.5, 0), Vector3(122.0, 5.0, 43.0), I, "concrete")
	m.box(Vector3(0, -0.4, 0), Vector3(108.0, 0.8, 36.0), I, "concrete_dk")
	_comp("UpperDeckSlab", m)
	m = SwoopyMesher.new()
	m.block(Vector3(-20.0, 0, 0), 46.0, 70.0, 19.0, I, "pale")
	m.block(Vector3(-20.0, 0, 36.0), 38.0, 2.0, 16.0, I, "concrete_dk")
	for t in 3:
		m.prism(Vector3(34.0, 0, -30.0 + t * 20.0), 7.0, 7.0, 14.0, 14, "pale")
	var cb := Vector3(52.0, 0, 40.0)
	m.block(cb, 4.0, 4.0, 63.0, I, "steel")
	m.beam(cb + Vector3(-20.0, 63.0, 0), cb + Vector3(70.0, 63.0, 0), 2.4, 3.0, "steel")
	m.beam(cb + Vector3(0, 75.0, 0), cb + Vector3(60.0, 63.0, 0), 0.6, 0.6, "steel")
	m.block(cb + Vector3(-18.0, 63.0, 0), 7.0, 7.0, 69.0, I, "concrete_dk")
	m.box(cb + Vector3(0, 76.0, 0), Vector3(1.5, 1.5, 1.5), I, "beacon")
	_comp("UpperDeckWorks", m)

func _c_platforms() -> void:
	# service decks: pivot on the support axis at slab level, +X away from the road
	for kind in ["Hangar", "Pads", "Tanks"]:
		var m := SwoopyMesher.new()
		m.box(Vector3(79.0, -2.5, 0), Vector3(98.0, 5.0, 84.0), I, "concrete")
		m.box(Vector3(79.0, -7.0, 0), Vector3(88.0, 4.0, 70.0), I, "concrete_dk")
		for t: float in [-1.0, 1.0]:
			m.beam(Vector3(120.0, -9.0, t * 34.0), Vector3(0, -120.0, t * 6.0), 5.0, 5.0, "steel")
			m.beam(Vector3(79.0, -9.0, t * 34.0), Vector3(0, -70.0, t * 6.0), 4.0, 4.0, "steel")
		for i in 9:
			m.block(Vector3(127.0, 0, -40.0 + i * 10.0), 0.6, 0.6, 2.4, I, "steel")
		m.box(Vector3(127.0, 2.4, 0), Vector3(0.5, 0.5, 82.0), I, "steel")
		match kind:
			"Hangar":
				m.block(Vector3(84.0, 0, -8.0), 40.0, 52.0, 16.0, I, "pale")
				m.block(Vector3(84.0, 0, -8.0), 36.0, 2.0, 14.0, I, "concrete_dk")
				m.prism(Vector3(118.0, 0, 34.0), 4.0, 3.2, 44.0, 8, "concrete")
				m.block(Vector3(118.0, 44.0, 34.0), 13.0, 13.0, 52.0, I, "glass")
				m.box(Vector3(118.0, 53.0, 34.0), Vector3(1.6, 1.6, 1.6), I, "beacon")
			"Pads":
				for t: float in [-1.0, 1.0]:
					m.prism(Vector3(78.0, 0, t * 20.0), 17.0, 17.0, 0.8, 24, "pale")
					m.prism(Vector3(78.0, 0.8, t * 20.0), 12.0, 12.0, 0.2, 24, "concrete_dk")
				m.block(Vector3(116.0, 0, 0), 14.0, 30.0, 7.0, I, "concrete")
			"Tanks":
				for i in 3:
					for j in 2:
						m.prism(Vector3(64.0 + i * 18.0, 0, -18.0 + j * 18.0), 7.0, 7.0, 13.0, 14, "pale")
				for i in 3:
					var a := Vector3(118.0, 0, -30.0 + i * 30.0)
					m.prism(a, 0.8, 0.3, 32.0 + i * 8.0, 6, "steel")
					m.box(a + Vector3.UP * (32.5 + i * 8.0), Vector3(1.4, 1.4, 1.4), I, "beacon")
		_comp("ServiceDeck" + kind, m)
	# one 20 m grandstand bay: pivot on the road centreline, +X away from the road
	var m2 := SwoopyMesher.new()
	m2.box(Vector3(84.0, -11.0, 0), Vector3(90.0, 4.0, 20.5), I, "concrete")
	for t in 7:
		m2.block(Vector3(52.0 + t * 6.0, -9.0, 0), 6.2, 19.0, -4.0 + t * 3.4, I, "pale" if t % 2 == 0 else "concrete")
	m2.block(Vector3(96.0, -9.0, 0), 4.0, 20.0, 32.0, I, "concrete_dk")
	m2.beam(Vector3(96.0, 32.0, 0), Vector3(46.0, 26.0, 0), 18.0, 1.6, "pale", Vector3.UP)
	_comp("StandBay", m2)
	m2 = SwoopyMesher.new()
	m2.block(Vector3(44.0, -30.0, 0), 3.0, 3.0, 18.0, I, "steel")
	m2.box(Vector3(44.0, 18.0, 0), Vector3(5.0, 3.0, 5.0), I, "pale")
	_comp("SignalPylon", m2)

func _c_needles() -> void:
	var H := NEEDLE_H
	var m := SwoopyMesher.new()
	m.block(Vector3.ZERO, 90.0, 90.0, 34.0, I, "city_b")
	_comp("NeedlePodium", m, false)
	for kind in ["Discs", "Stack", "Fork", "Blade"]:
		m = SwoopyMesher.new()
		match kind:
			"Discs":
				m.prism(Vector3.ZERO, 20.0, 9.0, H * 0.9, 12, "pale")
				for f: float in [0.55, 0.7, 0.82]:
					var rr := 58.0 - f * 30.0
					m.prism(Vector3(0, H * f, 0), rr, rr, 9.0, 24, "glass")
					m.prism(Vector3(0, H * f + 9.0, 0), rr, rr * 0.7, 4.0, 24, "pale")
				m.prism(Vector3(0, H * 0.9, 0), 9.0, 0.0, H * 0.1, 8, "pale")
			"Stack":
				var y := 34.0
				var n := 7
				for i in n:
					var h := (H - y) / (n - i) * 0.8
					var r0 := lerpf(34.0, 10.0, float(i) / n)
					var r1 := lerpf(34.0, 10.0, float(i + 1) / n)
					m.prism(Vector3(0, y, 0), r0, r1, h, 10, "pale")
					m.prism(Vector3(0, y + h, 0), r1 * 0.8, r1 * 0.8, h * 0.18, 10, "glass")
					y += h * 1.18
				m.prism(Vector3(0, y, 0), 6.0, 0.0, maxf(H - y, 10.0), 6, "pale")
			"Fork":
				var ys := H * 0.58
				m.prism(Vector3.ZERO, 26.0, 16.0, ys, 10, "concrete")
				for i in 3:
					var a := TAU * i / 3.0
					m.beam(Vector3(0, ys, 0), Vector3(cos(a) * 38.0, H - i * 24.0, sin(a) * 38.0), 8.0, 8.0, "pale", Vector3.FORWARD)
				m.prism(Vector3(0, ys - 8.0, 0), 30.0, 30.0, 10.0, 16, "glass")
			"Blade":
				m.block(Vector3.ZERO, 70.0, 16.0, H * 0.72, I, "pale")
				m.block(Vector3(0, H * 0.72, 0), 70.0, 10.0, H * 0.76, I, "glass")
				m.block(Vector3(17.5, H * 0.76, 0), 35.0, 16.0, H, I, "pale")
				m.block(Vector3(-21.0, H * 0.76, 0), 8.4, 6.0, H - 30.0, I, "steel")
		m.box(Vector3(0, H + 2.0, 0), Vector3(2.5, 2.5, 2.5), I, "beacon")
		_comp("Needle" + kind, m, false)

# =============================================================================
# assemblies
# =============================================================================

func _build_piers() -> void:
	for p in L.piers:
		var d: float = p.d
		var yb := k.yaw_at(d)
		var q: Vector3 = axis[p.id]
		var parts := []
		var head := _t(k.frame(d), L.girder_pt(d, 0.0, L.GIRDER_BOT))
		var y := q.y - 3.0
		match p.kind:
			"monolith":
				parts.append(["PierHead", head])
				y = _stack(parts, "PierShaftA", q, yb, y, 2, SHAFT_H)
				y = _stack(parts, "PierShaftB", q, yb, y, 3, SHAFT_H)
				_stack_to(parts, "PierShaftC", q, yb, y, G + 14.0, SHAFT_H)
				parts.append(["PierBase", _t(yb, Vector3(q.x, G, q.z))])
			"split":
				parts.append(["PierHead", head])
				y = _stack(parts, "PierFork", q, yb, y, 1, 200.0)
				y = _stack(parts, "PierShaftB", q, yb, y, 2, SHAFT_H)
				_stack_to(parts, "PierShaftC", q, yb, y, G + 14.0, SHAFT_H)
				parts.append(["PierBase", _t(yb, Vector3(q.x, G, q.z))])
			"trestle":
				parts.append(["TrestleHead", head])
				var n := maxi(1, ceili((y - G - BASE_H) / LATTICE_H))
				y = _lattice(parts, q, yb, y, n)
				y -= BASE_H
				parts.append(["LatticeBase", _t(yb, Vector3(q.x, y, q.z))])
				var f := clampf((G - y) / BASE_H, 0.0, 1.0)
				_footings(parts, q, yb, lerpf(44.0, 16.0, f), lerpf(30.0, 11.0, f))
		_assemble("piers", "%s_%04d" % [(p.kind as String).capitalize(), int(d)], parts)

func _build_webs() -> void:
	var platforms := 0
	for i in L.links.size():
		var lk: Array = L.links[i]
		var a: Dictionary = L.piers[lk[0]]
		var b: Dictionary = L.piers[lk[1]]
		var y: float = lk[2]
		var truss: bool = lk[3] == "truss"
		var p0 := Vector3(axis[a.id].x, y, axis[a.id].z)
		var p1 := Vector3(axis[b.id].x, y, axis[b.id].z)
		var span := p0.distance_to(p1)
		var f := (p1 - p0) / span
		var bs := _along(f)
		var mid := (p0 + p1) * 0.5
		var parts := []
		var n := maxi(2, roundi(span / TRUSS_L))
		for j in n:
			var c := mid + f * ((j - (n - 1) * 0.5) * TRUSS_L)
			parts.append(["WebTruss" if truss else "WebGirder", _t(bs, c + Vector3.DOWN * (13.7 if truss else 10.0))])
		for e in [p0, p1]:
			parts.append(["WebNode", _t(bs, e + Vector3.DOWN * 15.0)])
		if span > 160.0 and (i * 7) % 20 < 11:
			var c2 := p0.lerp(p1, 0.38 + 0.24 * ((i * 13) % 10) / 9.0)
			c2.y = y - (12.0 if truss else 10.0)
			parts.append(["WebPlatform" + ["Hangar", "Yard", "Pad"][platforms % 3], _t(bs, c2)])
			platforms += 1
		_assemble("webs", "Link_%04d_%04d_%d" % [int(a.d), int(b.d), int(absf(y))], parts)
	print("  hung platforms: %d" % platforms)

## One outboard leg hung from top_y, with its footing and its tie into the girder.
func _leg(parts: Array, d: float, s: float, top_y: float) -> Vector3:
	var p := k.at_y(d, s * L.LEG_LAT, G)
	var yb := k.yaw_at(d)
	_stack_to(parts, "OverheadLeg", p, yb, top_y, G, LEG_H)
	parts.append(["Footing", _t(yb, p)])
	# the tie runs in the banked frame, 8 m under the road, from the leg into the girder
	var B := k.frame(d)
	var rf := k.right_flat(d) * s
	var gp := L.girder_pt(d, s * 22.0, -8.0)
	var out := B.x * s
	var hit := gp + out * ((L.LEG_LAT - (gp - k.center(d)).dot(rf)) / out.dot(rf))
	parts.append(["LegTie", _t(B.rotated(B.y, PI) if s > 0.0 else B, Vector3(p.x, hit.y, p.z))])
	return Vector3(p.x, top_y, p.z)

## Side bracing between two legs: the panel length that ends inside both, stacked down.
func _panels(parts: Array, a: Vector3, b: Vector3, y_top: float) -> void:
	var gap := Vector2(a.x - b.x, a.z - b.z).length()
	var len: int = PANEL_LENGTHS[-1]
	for pl: int in PANEL_LENGTHS:
		if pl >= gap - 6.0:
			len = pl
			break
	var mid := (a + b) * 0.5
	var bs := _along(b - a)
	var y := y_top
	while y > G + 60.0:
		y -= PANEL_H
		parts.append(["ScaffoldPanel%d" % len, _t(bs, Vector3(mid.x, y, mid.z))])

func _build_overhead() -> void:
	for c in L.clusters:
		var parts := []
		call("_oh_" + c[1], parts, c[0], c[2], c[3])
		_assemble("overhead", "%s_%04d" % [(c[1] as String).capitalize(), int(c[0])], parts)

func _oh_gallery(parts: Array, d0: float, n: int, sp: float) -> void:
	var prev := []
	for i in n:
		var d := d0 + i * sp
		var top := L.clear_y(d - 12.0, d + 12.0, 8.0)
		var c := k.center(d)
		var cur := [_leg(parts, d, -1.0, top + 18.0), _leg(parts, d, 1.0, top + 18.0), Vector3(c.x, top + 12.0, c.z)]
		parts.append(["GalleryPortal", _t(k.yaw_at(d), Vector3(c.x, top, c.z))])
		if not prev.is_empty():
			for s in 2:
				_panels(parts, prev[s], cur[s], minf(prev[s].y, cur[s].y) - 4.7)
			var a: Vector3 = prev[2]
			var b: Vector3 = cur[2]
			var z := (b - a).normalized()
			var x := Vector3.UP.cross(z).normalized()
			parts.append(["GalleryBay", _t(Basis(x, z.cross(x), z), (a + b) * 0.5)])
		prev = cur

func _oh_upperdeck(parts: Array, d0: float, n: int, sp: float) -> void:
	var top := -INF
	for i in n:
		var d := d0 + i * sp
		top = maxf(top, L.clear_y(d - 16.0, d + 16.0, 8.0))
	var prev := []
	for i in n:
		var d := d0 + i * sp
		var c := k.center(d)
		var cur := [_leg(parts, d, -1.0, top + 6.0), _leg(parts, d, 1.0, top + 6.0)]
		parts.append(["OverheadBeam", _t(k.yaw_at(d), Vector3(c.x, top, c.z))])
		if not prev.is_empty():
			for s in 2:
				_panels(parts, prev[s], cur[s], top - 30.0)
		prev = cur
	for i in n - 1:
		var ca := k.center(d0 + i * sp)
		var cb := k.center(d0 + (i + 1) * sp)
		var mid := (ca + cb) * 0.5
		parts.append(["UpperDeckSlab", _t(_along(cb - ca), Vector3(mid.x, top + 6.0, mid.z))])
	var dm := d0 + (n - 1) * sp * 0.5
	var cm := k.center(dm)
	parts.append(["UpperDeckWorks", _t(k.yaw_at(dm), Vector3(cm.x, top + 11.0, cm.z))])

func _oh_catwalks(parts: Array, d0: float, n: int, sp: float) -> void:
	for i in n:
		var d := d0 + i * sp
		var y := L.clear_y(d - 10.0, d + 10.0, 14.0) + float(i % 2) * 12.0
		for s: float in [-1.0, 1.0]:
			_leg(parts, d, s, y + 26.0)
		var c := k.center(d)
		parts.append(["CatwalkSpan", _t(k.yaw_at(d), Vector3(c.x, y, c.z))])

func _oh_towers(parts: Array, d0: float, n: int, sp: float) -> void:
	var dm := d0 + sp * 0.5
	var yb := k.yaw_at(dm)
	var cm := k.center(dm)
	var road := cm.y
	for s: float in [-1.0, 1.0]:
		var core := k.at_y(dm, s * TOWER_LAT, G)
		var y := road - 40.0
		parts.append(["TowerCrown", _t(yb if s > 0.0 else _flip(yb), Vector3(core.x, y, core.z))])
		_lattice(parts, core, yb, y, ceili((y - G) / LATTICE_H), 1)
		_footings(parts, core, yb, 16.0, 11.0)
	for y: float in [maxf(L.clear_y(dm - 20.0, dm + 20.0, 8.0), road + 60.0), road + 118.0]:
		parts.append(["SkyBridge", _t(yb, Vector3(cm.x, y, cm.z))])
	for i in n:
		var d := d0 + i * sp
		var t := L.clear_y(d - 12.0, d + 12.0, 8.0)
		for s: float in [-1.0, 1.0]:
			_leg(parts, d, s, t + 3.0)
		var c := k.center(d)
		parts.append(["OverheadBeam", _t(k.yaw_at(d), Vector3(c.x, t - 2.5, c.z))])

func _build_platforms() -> void:
	var used_d := []
	var n := 0
	for p in L.piers:
		var d: float = p.d
		if L.tgap(d, 0.0) < 380.0 or L.bank_sin(d) > 0.2:
			continue
		var close := false
		for u in used_d:
			if L.tgap(u, d) < 600.0:
				close = true
		if close:
			continue
		var side := 0.0
		for s: float in [1.0, -1.0]:
			if L.other_passes(k.at(d, s * 110.0), d, 150.0, 200.0).is_empty():
				side = s
				break
		if side == 0.0:
			continue
		used_d.append(d)
		var c := k.center(d)
		var yb := k.yaw_at(d)
		_assemble("platforms", "ServiceDeck_%04d" % int(d),
			[["ServiceDeck" + ["Hangar", "Pads", "Tanks"][n % 3], _t(yb if side > 0.0 else _flip(yb), Vector3(c.x, c.y - 13.0, c.z))]])
		n += 1
	var parts := []
	for s: float in [1.0, -1.0]:
		var free := L.other_passes(k.at(0.0, s * 120.0), 0.0, 160.0, 300.0).is_empty()
		var d := -230.0
		while d < 150.0:
			var yb := k.yaw_at(d)
			parts.append(["StandBay" if free else "SignalPylon", _t(yb if s > 0.0 else _flip(yb), k.center(d))])
			d += 20.0
	_assemble("platforms", "StartStands", parts)

func _build_needles() -> void:
	for id: String in placed:
		if not id.begins_with("sw_needles_"):
			continue
		var asset := id.trim_prefix("sw_needles_")
		var kind := asset.get_slice("_", 1)
		var old: Node = (load("%s/assets/needles/%s/%s.tscn" % [DIR, id, id]) as PackedScene).instantiate()
		# height above the street of the needle's tip (the old mesh ended 3.25 m higher, at its beacon)
		var h: float = old.get_meta("ftf_needle_height", (old.get_meta("ftf_greybox_size") as Vector3).y - 3.25)
		old.free()
		var xf: Transform3D = placed[id]
		_assemble("needles", asset, [["NeedlePodium", xf],
			["Needle" + kind, xf * Transform3D(I, Vector3(0, h - NEEDLE_H, 0))]], {"ftf_needle_height": h})
