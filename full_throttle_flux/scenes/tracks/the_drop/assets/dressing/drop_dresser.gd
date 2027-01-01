@tool
extends UtopiaZoneDresser
class_name DropDresser
## The Drop's zoned track dressing: UtopiaZoneDresser (tools/utopia/zone_dresser.gd) with what this track needs besides. Edit the zones or a
## style and press Rebuild, as there.
##
## - Every piece is set on the real triangles of the road and walls (`surface_scene`), because this road's mesh is creased. See dump_surface.gd.
## - Stretched pieces (mesh_length) go from slot end to slot end along their own wall: no gaps on the outside of a bend, no overlap inside.
## - A piece wider than SPLIT across the road is made of parts ("td_parts" of its mesh: how many, and how far apart), each set by itself.
## - Ground pieces keep off `keep_clear` (the start line, painted words and arrows).
## - One MultiMesh for each piece and chunk of the lap, whatever zone or rule it comes from, and each is drawn only as far as it shows
##   (the "td_far" of its mesh, make_pieces.gd). So the children are named by piece, not by zone.
## - A single piece on a wall top that would stand before the tower is left out (`views_file`: what the race camera sees of it, tower_view.gd).
## - Rails and surface are loaded for a rebuild only, so the game doesn't carry them.

const FACE_TOP := {"L": 1.14, "R": 1.55}       ## where a wall's face ends over its rail, by the walls' polygons
const REACH := 3.0         ## how far from the rail the surface is looked for, either way

@export_file("*.scn", "*.tscn") var rails_scene := ""
@export_file("*.scn", "*.tscn") var surface_scene := ""
## Stretches of road [from, to] (Road rail distance) without ground pieces.
@export var keep_clear := PackedVector2Array()
## The same for the walls' faces (the chequered boards at the start line).
@export var keep_clear_faces := PackedVector2Array()
@export_file("*.json") var views_file := ""
@export var tower := Vector3.ZERO

var placed := {}            ## zone label -> pieces, after a rebuild
var hiding := 0             ## pieces left out for the tower's sake, after a rebuild
var _views: Array[Array] = []        ## [track metre, camera, points of the tower it sees]
var _surface: Array[TriangleMesh] = []        ## the road, one wall, the other


func rebuild() -> void:
	open()
	super.rebuild()
	_merge()
	close()


## Loads what placing needs; build_dressing.gd also uses it for its single pieces.
func open() -> void:
	var rails := (load(rails_scene) as PackedScene).instantiate()
	rails.name = "RailsWhileBuilding"
	get_parent().add_child(rails)
	rails_root = get_path_to(rails)
	_surface.clear()
	var all := (load(surface_scene) as PackedScene).instantiate()
	for node: MeshInstance3D in all.get_children():
		_surface.append(node.mesh.generate_triangle_mesh())
	all.free()
	_views.clear()
	hiding = 0
	for row: Array in JSON.parse_string(FileAccess.get_file_as_string(views_file)).rows:
		if not row[10].is_empty():
			_views.append([row[0], Vector3(row[1], row[2], row[3]), row[10].map(func(h: float) -> Vector3: return tower + Vector3.UP * h)])


func close() -> void:
	var rails := get_node(rails_root)
	get_parent().remove_child(rails)
	rails.free()
	rails_root = NodePath()
	_surface.clear()


## The surface at `p`, looked for along `out` from REACH above to REACH below: [place, normal] or [].
func on_surface(p: Vector3, out: Vector3, road: bool) -> Array:
	var best := []
	for k in ([0] if road else [1, 2]):
		var hit := _surface[k].intersect_ray(p + out * REACH, -out)
		if hit.is_empty() or (p + out * REACH).distance_to(hit.position) > REACH * 2.0:
			continue
		if best.is_empty() or (hit.position - p).length() < (best[0] - p).length():
			var n: Vector3 = hit.normal
			best = [hit.position, n if n.dot(out) > 0.0 else -n]
	return best


## `xf` moved onto the surface and turned to it. `face`: a wall's face (+X looks away from it) instead of something to stand on (+Y).
## `turn` false only moves it.
func set_down(xf: Transform3D, out: Vector3, road: bool, face: bool, turn := true) -> Transform3D:
	var hit := on_surface(xf.origin, out, road)
	if hit.is_empty():
		return xf
	var b := xf.basis
	if turn and (hit[1] as Vector3).angle_to(out) < deg_to_rad(20.0):
		b = Basis(Quaternion(out, hit[1])) * b
	return Transform3D(b, hit[0])


## How much higher the face of a wall ends than its rail says: the creases move that edge by up to a metre.
func _face_shift(f: Transform3D, out: Vector3, side: String) -> float:
	var up := f.basis.y.normalized()
	var y := 3.2
	while y > -1.0:
		var hit := on_surface(f.origin + up * y, out, false)
		if hit and (hit[1] as Vector3).angle_to(out) < deg_to_rad(25.0):
			return y - FACE_TOP[side]
		y -= 0.06
	return 0.0


func _place(rule: UtopiaGreebleRule, side: String, road_d: float, slot_len: float, rng: RandomNumberGenerator) -> Variant:
	var made: Variant = super._place(rule, side, road_d, slot_len, rng)
	if made == null:
		return null
	var xf: Transform3D = made
	if rule.layer in ["ground", "wall_face"]:
		for c in (keep_clear if rule.layer == "ground" else keep_clear_faces):
			if fposmod(road_d - c.x + 3.0, _road_len) < fposmod(c.y - c.x, _road_len) + 6.0:
				return null
	match rule.layer:
		"ground":
			if not rule.mesh.has_meta("td_parts"):
				xf = set_down(xf, _frame("Road", road_d).basis.y, true, false)
		"wall_face", "wall_top":
			var rail: String = LAYER_RAIL[rule.layer] + side
			var face: bool = rule.layer == "wall_face"
			var frame := _frame(rail, _rail_d(rail, road_d))
			var out := frame.basis.y if not face else frame.basis.x * (1.0 if side == "L" else -1.0)
			if rule.mesh_length > 0.0:
				var ends := []
				for s: float in [-0.5, 0.5]:
					var f := _frame(rail, _rail_d(rail, road_d + slot_len * s))
					var p := f.origin + f.basis.orthonormalized() * (frame.basis.orthonormalized().inverse() * (xf.origin - frame.origin))
					if face:
						p += f.basis.y.normalized() * _face_shift(f, out, side)
					else:       # not over the top's edge: slide it in where the walls are narrower
						var away := f.basis.x.normalized() * (-1.0 if side == "L" else 1.0)
						for k in 8:
							var edge := on_surface(p + away * 0.55, out, false)
							if edge and absf((edge[0] - p).dot(out)) < 0.35:
								break
							p -= away * 0.2
					var hit := on_surface(p, out, false)
					ends.append(hit[0] if hit else p)
				var along: Vector3 = (ends[1] - ends[0]).normalized()
				var up := (frame.basis.y - along * frame.basis.y.dot(along)).normalized()
				var b := Basis(along.cross(up), up, -along)
				if side == "R":
					b = b * Basis(Vector3.UP, PI)
				b.z *= (ends[0] as Vector3).distance_to(ends[1]) / rule.mesh_length
				return Transform3D(b, (ends[0] + ends[1]) * 0.5)
			if face:
				xf.origin += frame.basis.y.normalized() * _face_shift(frame, out, side)
			xf = set_down(xf, out, false, face, rule.upright < 0.5)
			if rule.upright >= 0.5:       # the foot of something upright on a slope: down until no corner floats
				xf.origin -= xf.basis.y.normalized() * tan(frame.basis.y.angle_to(Vector3.UP)) * minf(0.6, rule.mesh.get_aabb().size.z * 0.5) * 1.3
			if face and not _lies_flat(xf, rule.mesh):
				return null
			if not face and _hides_tower(xf, rule.mesh, road_d):
				hiding += 1
				return null
	return xf


## Whether the wall is right behind all four corners of a piece on its face: at a crease it may not be.
func _lies_flat(xf: Transform3D, mesh: Mesh) -> bool:
	var box := mesh.get_aabb()
	var out := xf.basis.x.normalized()
	for k in 4:
		var p := xf * Vector3(0.0, box.position.y + box.size.y * (k & 1), box.position.z + box.size.z * (k >> 1))
		var hit := on_surface(p, out, false)
		if hit.is_empty() or absf((hit[0] - p).dot(out)) > 0.3:
			return false
	return true


func _hides_tower(xf: Transform3D, mesh: Mesh, road_d: float) -> bool:
	var back := xf.affine_inverse()
	var box := mesh.get_aabb().grow(0.1)
	for v in _views:
		if fposmod(road_d - v[0], _road_len) > 500.0:
			continue
		for to: Vector3 in v[2]:
			if box.intersects_segment(back * (v[1] as Vector3), back * to):
				return true
	return false


## One MultiMesh for each piece, chunk and shadow setting.
func _merge() -> void:
	var owner_node := owner if owner else self
	if Engine.is_editor_hint() and is_inside_tree() and get_tree().edited_scene_root:
		owner_node = get_tree().edited_scene_root
	placed.clear()
	var groups := {}
	for zone in get_children():
		placed[String(zone.name)] = 0
		for node: MultiMeshInstance3D in zone.get_children():
			var name := String(node.name)
			var layer := name.substr(3, name.find("_td_") - 3)
			var mesh := node.multimesh.mesh
			var key := "%s_%s_%s" % [layer, mesh.resource_path.get_file().get_basename(), name.substr(name.rfind("_c") + 1, 3)]
			var g: Dictionary = groups.get_or_add(key, {"mesh": mesh, "shadow": node.cast_shadow, "at": []})
			for i in node.multimesh.instance_count:
				g.at.append(node.multimesh.get_instance_transform(i))
			placed[String(zone.name)] += node.multimesh.instance_count
		remove_child(zone)
		zone.free()
	for key: String in groups:
		var g: Dictionary = groups[key]
		if g.mesh.has_meta("td_parts"):
			g.at = _parts(g.at, g.mesh.get_meta("td_parts"))
		var node := many(key, g.mesh, g.at, g.shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON, chunk_length * 0.5 + 10.0)
		add_child(node)
		node.owner = owner_node


## A seam's parts, side by side across the road, each on its own bit of it.
func _parts(places: Array, parts: Vector2) -> Array:
	var out := []
	for xf: Transform3D in places:
		for k in int(parts.x):
			var at := Transform3D(xf.basis, xf.origin + xf.basis.x * (k - (parts.x - 1.0) * 0.5) * parts.y)
			out.append(set_down(at, xf.basis.y.normalized(), true, false))
	return out


static func many(name: String, mesh: Mesh, places: Array, shadows: bool, margin: float) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = places.size()
	for i in places.size():
		mm.set_instance_transform(i, places[i])
	var node := MultiMeshInstance3D.new()
	node.name = name
	node.multimesh = mm
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.visibility_range_end = float(mesh.get_meta("td_far", 1000)) + margin       # Godot measures to the middle of the whole MultiMesh
	return node


func instance_count() -> int:
	return placed.values().reduce(func(a: int, b: int) -> int: return a + b, 0)
