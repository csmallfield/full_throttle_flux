extends SceneTree
## Rebuilds Hairpin Alley's frontage, pylons, corner signs and tunnels from a
## kit of reusable components.
##
##   godot --headless --path . -s res://tools/hairpin/build_hairpin_kit.gd [-- --no-kit]
##
## Reads tools/hairpin/hairpin_greybox.json, a snapshot of the gray box as it
## was (every stretched cube: size, place, material, colour), and maps each
## piece onto a fixed-size component. Writes
## scenes/tracks/hairpin_alley/assets/kit/hp_kit_<Name>/ and rewrites the asset
## scenes as assemblies: Greybox holds instances of kit scenes at scale 1.
## Lights nodes, the swept tunnel walls and the layout scene are left alone.
##
## WARNING: overwrites the kit scenes and the assembly scenes. `--no-kit` keeps
## the kit scenes (your art) and only re-assembles.
##
## Sizes are fixed; height is taken up by sinking. A building keeps its roof
## where it was and its foot goes into the street; a tower sinks into its
## podium; legs and pylons sink into the street. Only what stands on a tunnel
## roof can't sink, so it comes in three heights.

const DIR := "res://scenes/tracks/hairpin_alley"
const TRACK := "res://scenes/tracks/test_circuit_6_live.tscn"
const KIT_DIR := DIR + "/assets/kit"
const SNAPSHOT := "res://tools/hairpin/hairpin_greybox.json"
const PARAMS := "res://tools/art_pass/kit_params.gd"
const I := Basis.IDENTITY
const OFF := Color(0, 0, 0)

const BLOCK_H := 170.0                     # corner blocks, street to roof at most 163
const PODIUM_H := 120.0
const PODIUM_LENGTHS := [30, 45, 60, 75, 100, 120]
const PODIUM_SHALLOW_LENGTHS := [60, 120]   # lots under 45 m deep
const PODIUM_DEEP := 60.0
const PODIUM_SHALLOW := 30.0
const TOWER_H := 140.0
const TOWERS := {"Slim": Vector2(20, 50), "Square": Vector2(45, 45), "Slab": Vector2(85, 45)}   # length, depth
const SLICE := 34.0                        # megablock slice along the tunnel
const SLICE_PITCH := 32.0
const SIDE_H := 130.0
const ROOF_HEIGHTS := [40, 80, 130]
const LEG := 110.0

var k: UtopiaKit
var comp := {}
var used := {}
var make_kit := true
var assemblies := 0

func _initialize() -> void:
	make_kit = not OS.get_cmdline_user_args().has("--no-kit")
	var track: Node3D = load(TRACK).instantiate()
	for n in ["HairpinCity", "HairpinLighting"]:
		if track.has_node(n):
			track.get_node(n).free()
	root.add_child(track)
	await process_frame
	k = UtopiaKit.new(track)
	HairpinLayout.new(k)       # loads the night materials into the kit
	k.mats["neon"] = load(DIR + "/materials/neon_instance.tres")
	k.current_district = "kit"
	_components()
	var data: Array = JSON.parse_string(FileAccess.get_file_as_string(SNAPSHOT))
	for a: Dictionary in data:
		var id: String = a.id
		var parts := []
		match a.group:
			"Frontage":
				if id.contains("_O_"):
					_oversail(a, parts)
				else:
					_lot(a, parts)
			"Ground":
				_pylon(a, parts)
			"Signs":
				_sign(a, parts)
			"Tunnels":
				_tunnel(a, parts)
		if not parts.is_empty():
			_assemble(a.scene, parts)
	var names := used.keys()
	names.sort()
	var total := 0
	for n in names:
		total += used[n]
		print("  %-20s %4d" % [n, used[n]])
	print("kit: %d components, %d assemblies, %d placements" % [comp.size(), assemblies, total])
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

func _col(p: Dictionary) -> Color:
	return Color(p.color[0], p.color[1], p.color[2]) if p.has("color") else OFF

func _find(a: Dictionary, name: String) -> Dictionary:
	for p: Dictionary in a.parts:
		if p.name == name:
			return p
	return {}

func _stem(name: String) -> String:
	var rx := RegEx.create_from_string("[\\d\\-]+")
	return rx.sub(name, "", true)

## Saves the mesher's contents as component `name`. `screens` are
## [size, transform] quads with the screen material; `params` gives the scene
## the per-placement colour / arrow settings.
func _comp(name: String, m: SwoopyMesher, screens := [], params := false) -> void:
	var id := "hp_kit_" + name
	var path := "%s/%s/%s.tscn" % [KIT_DIR, id, id]
	if make_kit:
		var r := Node3D.new()
		r.name = id
		if params:
			r.set_script(load(PARAMS))
		var gb := Node3D.new()
		gb.name = "Greybox"
		r.add_child(gb)
		gb.owner = r
		var holder := Node3D.new()
		var mi := m.commit(k, holder, name, name.to_snake_case())
		holder.remove_child(mi)
		gb.add_child(mi)
		mi.owner = r
		holder.free()
		for i in screens.size():
			var q := QuadMesh.new()
			q.size = screens[i][0]
			var s := MeshInstance3D.new()
			s.name = "Screen" if i == 0 else "Screen%d" % (i + 1)
			s.mesh = q
			s.material_override = k.mats["screen"]
			s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			s.transform = screens[i][1]
			gb.add_child(s)
			s.owner = r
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
	comp[name] = {"scene": scene, "aabb": _aabb(inst), "params": params}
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

func _put(parts: Array, name: String, b: Basis, o: Vector3, params := {}) -> void:
	parts.append([name, Transform3D(b.orthonormalized(), o), params])

## Rewrites an asset scene: everything under Greybox except the swept tunnel
## meshes is replaced by kit instances. Other nodes (Lights) stay.
func _assemble(path: String, parts: Array) -> void:
	var r: Node3D = (load(path) as PackedScene).instantiate()
	var gb: Node3D = r.get_node("Greybox")
	var keep := []
	for mi in gb.find_children("*", "MeshInstance3D", true, true):
		var m := mi as MeshInstance3D
		if m.mesh and m.mesh.resource_path.contains("gen_tunnels_"):
			var xf := Transform3D.IDENTITY
			var c: Node = m
			while c != gb:
				xf = (c as Node3D).transform * xf
				c = c.get_parent()
			keep.append([m, xf])
	for e in keep:
		(e[0] as Node).get_parent().remove_child(e[0])
	for c in gb.get_children():
		gb.remove_child(c)
		c.free()
	var box := AABB()
	var first := true
	for e in keep:
		var m: MeshInstance3D = e[0]
		m.owner = null
		gb.add_child(m)
		m.owner = r
		m.transform = e[1]
		var b: AABB = m.transform * m.mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	var count := {}
	for p in parts:
		var name: String = p[0]
		var inst: Node3D = (comp[name].scene as PackedScene).instantiate()
		count[name] = count.get(name, 0) + 1
		used[name] = used.get(name, 0) + 1
		inst.name = "%s_%02d" % [name, count[name]]
		inst.transform = p[1]
		for key in p[2]:
			inst.set(key, p[2][key])
		gb.add_child(inst)
		inst.owner = r
		var b2: AABB = (p[1] as Transform3D) * (comp[name].aabb as AABB)
		box = b2 if first else box.merge(b2)
		first = false
	r.set_meta("ftf_assembly", true)
	r.set_meta("ftf_greybox_size", box.size)
	var ps := PackedScene.new()
	ps.pack(r)
	ResourceSaver.save(ps, path)
	r.free()
	assemblies += 1

# =============================================================================
# components
# Buildings: +X along the street, -Z faces the road, origin on the roof centre.
# =============================================================================

func _crown(m: SwoopyMesher, length: float, depth: float) -> void:
	# neon line round the roof; its colour is per placement, black for none
	m.box(Vector3(0, 0.4, 0), Vector3(length + 0.6, 0.8, depth + 0.6), I, "neon")

func _components() -> void:
	var m := SwoopyMesher.new()
	for tall in [false, true]:
		m = SwoopyMesher.new()
		m.box(Vector3(0, -BLOCK_H * 0.5, 0), Vector3(22.0, BLOCK_H, 24.0), I, "win_tower" if tall else "win")
		_crown(m, 22.0, 24.0)
		if tall:
			m.box(Vector3(0, 1.5, 0), Vector3(2, 2, 2), I, "red")
		_comp("CornerBlockTall" if tall else "CornerBlock", m, [], true)
	for depth: float in [PODIUM_DEEP, PODIUM_SHALLOW]:
		for len: int in (PODIUM_LENGTHS if depth == PODIUM_DEEP else PODIUM_SHALLOW_LENGTHS):
			m = SwoopyMesher.new()
			m.box(Vector3(0, -PODIUM_H * 0.5, 0), Vector3(len, PODIUM_H, depth), I, "win")
			_comp("Podium%d%s" % [len, "" if depth == PODIUM_DEEP else "Shallow"], m)
	for t: String in TOWERS:
		var s: Vector2 = TOWERS[t]
		m = SwoopyMesher.new()
		m.box(Vector3(0, -TOWER_H * 0.5, 0), Vector3(s.x, TOWER_H, s.y), I, "win_tower" if t == "Slab" else "win")
		_crown(m, s.x, s.y)
		if t == "Slab":
			m.box(Vector3(0, 1.5, 0), Vector3(2, 2, 2), I, "red")
		_comp("Tower" + t, m, [], true)
	# facade signs
	m = SwoopyMesher.new()
	m.box(Vector3.ZERO, Vector3(1.0, 20.0, 4.0), I, "neon")
	_comp("BladeSign", m, [], true)
	for w: float in [16.0, 28.0]:
		m = SwoopyMesher.new()
		m.box(Vector3(0, 0, -0.35), Vector3(w + 1.2, w * 0.5 + 1.2, 0.4), I, "ndark")
		_comp("AdScreen%d" % int(w), m, [[Vector2(w, w * 0.5), Transform3D.IDENTITY]], true)
	# over the road
	m = SwoopyMesher.new()
	m.box(Vector3(0, 3.5, 0), Vector3(112.0, 7.0, 12.0), I, "win")
	for s: float in [-1.0, 1.0]:
		m.box(Vector3(0, 0.35, s * 6.15), Vector3(112.0, 0.5, 0.4), I, "neon")
	_comp("SkyBridge", m, [], true)
	m = SwoopyMesher.new()
	m.box(Vector3(0, 14.0, 0), Vector3(24.0, 28.0, 30.0), I, "win")
	_comp("Cantilever", m)
	# deck pylon: origin at the cap's centre
	m = SwoopyMesher.new()
	m.box(Vector3.ZERO, Vector3(44.0, 3.6, 7.2), I, "concrete")
	m.box(Vector3(0, -0.5 - 65.0, 0), Vector3(15.6, 130.0, 6.0), I, "concrete")
	_comp("Pylon", m)
	# corner billboards: origin at the screen centre, the screen faces +Z
	for s in [["Large", Vector2(60, 20)], ["Small", Vector2(46, 16)]]:
		var sz: Vector2 = s[1]
		m = SwoopyMesher.new()
		m.box(Vector3(0, 0, -1.4), Vector3(sz.x + 2.0, sz.y + 2.0, 2.0), I, "ndark")
		m.box(Vector3(0, sz.y * 0.5 + 1.3, -0.6), Vector3(sz.x + 2.0, 0.6, 0.6), I, "white")
		for e: float in [-0.35, 0.35]:
			m.box(Vector3(e * sz.x, -sz.y * 0.5 - LEG * 0.5, -1.4), Vector3(2.0, LEG, 2.0), I, "concrete")
		_comp("Billboard" + s[0], m, [[sz, Transform3D.IDENTITY]], true)
	# arrow gantry over the road: origin at its screen centre
	m = SwoopyMesher.new()
	m.box(Vector3(0, 3.5, -1.4), Vector3(82.0, 2.0, 2.4), I, "concrete")
	for e: float in [-1.0, 1.0]:
		m.box(Vector3(e * 39.0, 4.5 - LEG * 0.5, -1.4), Vector3(2.6, LEG, 2.6), I, "concrete")
	_comp("ArrowGantry", m, [[Vector2(30, 5), Transform3D.IDENTITY]], true)
	# tunnel rib: origin at the beam's centre, columns hang from it
	m = SwoopyMesher.new()
	m.box(Vector3.ZERO, Vector3(80.0, 2.4, 2.0), I, "concrete")
	m.box(Vector3(0, -1.4, 0), Vector3(60.0, 0.5, 0.8), I, "neon")
	for e: float in [-1.0, 1.0]:
		m.box(Vector3(e * 41.0, -1.0 - 23.0, 0), Vector3(2.0, 46.0, 2.0), I, "concrete")
	_comp("TunnelRib", m, [], true)
	# tunnel portal: origin at the frame's centre, +Z toward the approaching ship
	m = SwoopyMesher.new()
	m.box(Vector3.ZERO, Vector3(110.0, 20.0, 5.0), I, "concrete")
	m.box(Vector3(0, -10.2, 2.7), Vector3(80.0, 0.8, 0.6), I, "neon")
	_comp("TunnelPortal", m, [[Vector2(46, 10), Transform3D(I, Vector3(0, 0, 2.7))]], true)
	# megablock: side slice (origin on the roof, sinks) and roof slices (origin underneath)
	m = SwoopyMesher.new()
	m.box(Vector3(0, -SIDE_H * 0.5, 0), Vector3(32.0, SIDE_H, SLICE), I, "win")
	_comp("MegaSide", m)
	for h: int in ROOF_HEIGHTS:
		m = SwoopyMesher.new()
		m.box(Vector3(0, h * 0.5, 0), Vector3(96.0, h, SLICE), I, "win_tower" if h > 90 else "win")
		_comp("MegaRoof%d" % h, m)

# =============================================================================
# assemblies
# =============================================================================

## A frontage lot or a corner block: podium, tower, signs.
func _lot(a: Dictionary, parts: Array) -> void:
	var pod := {}
	var tower := {}
	var crown := OFF
	for p: Dictionary in a.parts:
		if p.name.ends_with("_Tower"):
			tower = p
		elif p.name.ends_with("_Crown"):
			crown = _col(p)
		elif not p.name.contains("_"):
			pod = p
	if pod.is_empty():
		return
	# building frame: Z away from the road, X along the street
	var b := _basis(pod)
	var t := _v(a.to_track)
	var depth_on_x := absf(b.x.dot(t)) >= absf(b.z.dot(t))
	if absf(pod.size[0] - 24.0) < 0.5 and absf(pod.size[2] - 22.0) < 0.5:
		depth_on_x = true      # a corner block: 24 deep, 22 along the street
	var away: Vector3 = b.x if depth_on_x else b.z
	if away.dot(t) > 0.0:
		away = -away
	var bf := Basis(Vector3.UP.cross(away), Vector3.UP, away)
	var size := _v(pod.size)
	var length: float = size.z if depth_on_x else size.x
	var depth: float = size.x if depth_on_x else size.z
	var c := _v(pod.c)
	var roof: Vector3 = c + Vector3.UP * size.y * 0.5
	var front: Vector3 = roof - away * depth * 0.5       # facade line, roof height
	var new_len: float = length
	if absf(length - 22.0) < 0.5 and absf(depth - 24.0) < 0.5:
		_put(parts, "CornerBlockTall" if pod.mat == "night_windows_tower" else "CornerBlock", bf, roof, {"color": crown})
	else:
		var deep := depth >= 45.0
		var lengths: Array = PODIUM_LENGTHS if deep else PODIUM_SHALLOW_LENGTHS
		var best: int = lengths[0]
		for l: int in lengths:
			if absf(l - length) < absf(best - length):
				best = l
		new_len = best
		var d: float = PODIUM_DEEP if deep else PODIUM_SHALLOW
		_put(parts, "Podium%d%s" % [best, "" if deep else "Shallow"], bf, front + away * d * 0.5)
	if not tower.is_empty():
		var ts := _v(tower.size)
		var tl: float = ts.z if depth_on_x else ts.x
		var td: float = ts.x if depth_on_x else ts.z
		var kind := "Slim" if tl < 30.0 else ("Square" if tl < 60.0 else "Slab")
		if (TOWERS[kind] as Vector2).x > new_len:
			kind = "Square" if (TOWERS["Square"] as Vector2).x <= new_len else "Slim"
		var s: Vector2 = TOWERS[kind]
		var tc := _v(tower.c)
		var troof: Vector3 = tc + Vector3.UP * ts.y * 0.5
		var tfront: Vector3 = troof - away * td * 0.5
		# keep it over the podium along the street
		var along: float = (troof - roof).dot(bf.x)
		var lim := maxf(0.0, (new_len - s.x) * 0.5)
		var o: Vector3 = tfront + away * s.y * 0.5 + bf.x * (clampf(along, -lim, lim) - along)
		_put(parts, "Tower" + kind, bf, o, {"color": crown})
	for p: Dictionary in a.parts:
		if p.name.ends_with("_Blade"):
			_put(parts, "BladeSign", _basis(p), _v(p.c), {"color": _col(p)})
		elif p.name.ends_with("_Ad"):
			_put(parts, "AdScreen16" if p.size[0] < 22.0 else "AdScreen28", _basis(p), _v(p.c),
				{"color": _col(p), "arrow": p.get("arrow", 0.0), "pattern_seed": p.get("seed", 0.0)})

func _oversail(a: Dictionary, parts: Array) -> void:
	var trim := OFF
	for p: Dictionary in a.parts:
		if p.name.begins_with("SkyBridgeTrim"):
			trim = _col(p)
	for p: Dictionary in a.parts:
		var bottom: Vector3 = _v(p.c) - Vector3.UP * p.size[1] * 0.5
		if p.name.begins_with("SkyBridge") and not p.name.begins_with("SkyBridgeTrim"):
			_put(parts, "SkyBridge", _basis(p), bottom, {"color": trim})
		elif p.name.begins_with("Cantilever"):
			_put(parts, "Cantilever", _basis(p), bottom)

func _pylon(a: Dictionary, parts: Array) -> void:
	for p: Dictionary in a.parts:
		if p.name.begins_with("Cap"):
			_put(parts, "Pylon", _basis(p), _v(p.c))

func _sign(a: Dictionary, parts: Array) -> void:
	for p: Dictionary in a.parts:
		var prm := {"color": _col(p), "arrow": p.get("arrow", 0.0), "pattern_seed": p.get("seed", 0.0)}
		if p.name == "Screen":
			_put(parts, "BillboardLarge" if p.size[0] > 53.0 else "BillboardSmall", _basis(p), _v(p.c), prm)
		elif p.name == "GantryScreen":
			_put(parts, "ArrowGantry", _basis(p), _v(p.c), prm)

func _tunnel(a: Dictionary, parts: Array) -> void:
	var neon := OFF
	var over := []
	var side_l := []
	var side_r := []
	for p: Dictionary in a.parts:
		match _stem(p.name):
			"Strip":
				neon = _col(p)
			"Over":
				over.append(p)
			"SideL":
				side_l.append(p)
			"SideR":
				side_r.append(p)
	for p: Dictionary in a.parts:
		var stem := _stem(p.name)
		if stem == "Rib":
			_put(parts, "TunnelRib", _basis(p), _v(p.c), {"color": neon})
		elif stem == "Portal":
			var b := _basis(p)
			var sign := _find(a, p.name.replace("Portal", "PortalSign"))
			# the sign hangs on the face the ship approaches: turn the portal to it
			if not sign.is_empty() and (_v(sign.c) - _v(p.c)).dot(b.z) < 0.0:
				b = b.rotated(Vector3.UP, PI)
			_put(parts, "TunnelPortal", b, _v(p.c),
				{"color": neon, "pattern_seed": sign.get("seed", 0.0) if not sign.is_empty() else 0.0})
	_slices(parts, over, true)
	_slices(parts, side_l, false)
	_slices(parts, side_r, false)

func _index(name: String) -> int:
	var rx := RegEx.create_from_string("\\d+")
	return int(rx.search(name).get_string())

## Re-cuts a row of megablock slices (random lengths) into even 32 m slices.
func _slices(parts: Array, row: Array, roof: bool) -> void:
	row.sort_custom(func(x, y): return _index(x.name) < _index(y.name))
	var run := []
	for i in row.size():
		run.append(row[i])
		if i == row.size() - 1 or _index(row[i + 1].name) != _index(row[i].name) + 1:
			_slice_run(parts, run, roof)
			run = []

func _slice_run(parts: Array, run: Array, roof: bool) -> void:
	var first: Dictionary = run[0]
	var last: Dictionary = run[-1]
	# all slices share one direction of travel along their Z axes; order the path by index
	var dir := 1.0
	if run.size() > 1 and (_v(run[1].c) - _v(first.c)).dot(_basis(first).z) < 0.0:
		dir = -1.0
	var pts: Array = [_v(first.c) - _basis(first).z * dir * first.size[2] * 0.5]
	for p: Dictionary in run:
		pts.append(_v(p.c))
	pts.append(_v(last.c) + _basis(last).z * dir * last.size[2] * 0.5)
	var acc := [0.0]
	for i in range(1, pts.size()):
		var seg: Vector3 = pts[i] - pts[i - 1]
		acc.append(acc[-1] + Vector2(seg.x, seg.z).length())
	var total: float = acc[-1]
	var n := maxi(1, roundi(total / SLICE_PITCH))
	for j in n:
		var s := (j + 0.5) * total / n
		var i := 1
		while i < acc.size() - 1 and acc[i] < s:
			i += 1
		var f: float = (s - acc[i - 1]) / maxf(acc[i] - acc[i - 1], 0.001)
		var pos: Vector3 = (pts[i - 1] as Vector3).lerp(pts[i], f)
		# pts[i] is slice i-1's centre (pts[0] and pts[-1] are the row's ends)
		var ia := clampi(i - 2, 0, run.size() - 1)
		var ib := clampi(i - 1, 0, run.size() - 1)
		var b: Basis = _basis(run[ia]).slerp(_basis(run[ib]), f)
		var src: Dictionary = run[ia] if f < 0.5 else run[ib]
		var h: float = src.size[1]
		if roof:
			var best: int = ROOF_HEIGHTS[0]
			for rh: int in ROOF_HEIGHTS:
				if absf(rh - h) < absf(best - h):
					best = rh
			_put(parts, "MegaRoof%d" % best, b, Vector3(pos.x, src.c[1] - h * 0.5, pos.z))
		else:
			_put(parts, "MegaSide", b, Vector3(pos.x, src.c[1] + h * 0.5, pos.z))
