extends SceneTree
## Checks The Drop's track dressing. check_clearance.gd can't: it only looks at MeshInstance3D, and its envelope (+-31 m) is where the
## dressing belongs. Everything here uses the real triangles of every piece at its own place, against the real road and walls.
##
##   godot --path . -s res://tools/the_drop/dressing/check_dressing.gd        WITH a window: headless Godot can't read a MultiMesh's places
##
##   DRIVING   nothing over the flat road up to 10 m (the rule of track_greebles.gd), on the piece's own stretch and every other.
##             Then the same up to CAMERA m: what a race camera or a jump could reach. The real road lies up to 1.2 m beside the smooth
##             frame this is measured in (see dump_surface.gd), so the box reaches SLACK further down and up. Pieces that lie on the
##             road are left out of it, and may stand at most 0.3 m over the real surface instead
##   CONTROL   two pieces placed wrongly on purpose; both must be found, or the check is worth nothing
##   ENVELOPE  nothing outside +-31 m, -2..+19 m. Trees, rocks and supports are all outside it (their own checks), so none can touch
##   SEATING   how far pieces float over, or sink into, the surface they stand on
##   CAMERAS   the cameras of the cinematic mode aren't inside or right behind a piece
##   SEA       how much of the sea in the race camera's picture is hidden from 1,050 to 1,900

const TRACK := "res://scenes/tracks/test_circuit_7_live.tscn"
const FLAT := [-16.62, 17.22]          ## the flat road in groundGeo's polygon
const SURFACE := 1.96                  ## its height over the middle line
const RULE := 10.0
const GROUND_MAX := 0.3
const SLACK := 1.3
const CAMERA := 13.0
const STEP := 2.0
const BATCH := 4000                    ## bodies at a time: Jolt leaves out what is over its limit (10,240)
const SEA := -66.2

var kit: UtopiaKit
var space: PhysicsDirectSpaceState3D
var pieces: Array[Array] = []          ## [mesh, transform, name, node name]
var shapes := {}
var failed := false


func _initialize() -> void:
	var track: Node3D = load(TRACK).instantiate()
	root.add_child(track)
	await process_frame
	kit = UtopiaKit.new(track)
	space = root.get_world_3d().direct_space_state
	var dressing: Node3D = track.get_node("DropCity/DropDressing")
	for node: MultiMeshInstance3D in dressing.find_children("*", "MultiMeshInstance3D", true, false):
		var mesh := node.multimesh.mesh
		var kind := mesh.resource_path.get_file().get_basename().trim_prefix("td_")
		if kind.contains("::") or node.get_parent().name == "WallSnow":
			kind = "wall_snow"
		for i in node.multimesh.instance_count:
			pieces.append([mesh, node.global_transform * node.multimesh.get_instance_transform(i), kind, String(node.name)])
	if pieces.is_empty() or (pieces[0][1] as Transform3D).origin.length() < 0.01 and (pieces[1][1] as Transform3D).origin.length() < 0.01:
		print("DRESSING: no places. Run this with a window, and bake with one.")
		quit(1)
		return
	print("DRESSING: %d pieces" % pieces.size())
	for i in 3:
		await physics_frame
	_seating()
	_envelope()
	await _driving()
	await _views(track)
	print("DRESSING: %s" % ("PROBLEMS, see above" if failed else "PASS"))
	quit(1 if failed else 0)


func _layer(node: String) -> String:
	for l: String in ["ground", "wall_face", "wall_top"]:
		if node.begins_with(l + "_"):
			return l
	return {"GridSlots": "ground", "StartBoards": "wall_face", "WindSocks": "wall_top", "Countdown": "wall_top"}.get(node.rstrip("0123456789_"), "")


func _shape(mesh: Mesh) -> Shape3D:
	if not shapes.has(mesh):
		shapes[mesh] = mesh.create_trimesh_shape()
		(shapes[mesh] as ConcavePolygonShape3D).backface_collision = true
	return shapes[mesh]


func _body(mesh: Mesh, at: Transform3D, layer: int) -> RID:
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_add_shape(body, _shape(mesh).get_rid())
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, at)
	PhysicsServer3D.body_set_collision_layer(body, layer)
	PhysicsServer3D.body_set_space(body, root.get_world_3d().space)
	return body


## Where a point is along, across and over the road. `near`: a track metre close to it, or -1.
func _place(p: Vector3, near := -1.0) -> Vector3:
	var d := near if near >= 0.0 else kit.helper.world_to_spline_offset(kit.road_xf.affine_inverse() * p) * kit.length
	for k in 4:
		d += (p - kit.center(d)).dot(kit.tangent(d)) * 0.9
	var v := p - kit.center(d)
	var f := kit.frame(d)
	return Vector3(fposmod(d, kit.length), v.dot(f.x), v.dot(f.y))


func _driving() -> void:
	var all := pieces.filter(func(e: Array) -> bool: return _layer(e[3]) != "ground")
	var bollard: Mesh = load("res://scenes/tracks/the_drop/assets/dressing/pieces/td_bollard.res")
	var truss: Mesh = load("res://scenes/tracks/the_drop/assets/dressing/pieces/td_truss.res")
	all.append([bollard, Transform3D(kit.frame(300.0), kit.center(300.0) + kit.frame(300.0).y * SURFACE), "CONTROL on the road", ""])
	all.append([truss, Transform3D(kit.frame(4300.0), kit.center(4300.0) + kit.frame(4300.0).y * (SURFACE - 8.0)), "CONTROL hung too low", ""])
	var found := [{}, {}]
	for first in range(0, all.size(), BATCH):
		var name_of := {}
		for each: Array in all.slice(first, first + BATCH):
			name_of[_body(each[0], each[1], 1 << 20)] = each
		await physics_frame
		await physics_frame
		for k in 2:
			var low := 0.1 - SLACK
			var high: float = [RULE + SLACK, CAMERA][k]
			var box := BoxShape3D.new()
			box.size = Vector3(FLAT[1] - FLAT[0], high - low, STEP * 1.2)
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = box
			q.collision_mask = 1 << 20
			var d := 0.0
			while d < kit.length:
				var f := kit.frame(d)
				q.transform = Transform3D(f, kit.center(d) + f.x * (FLAT[0] + FLAT[1]) * 0.5 + f.y * (SURFACE + (low + high) * 0.5))
				for hit in space.intersect_shape(q, 64):
					var each: Array = name_of.get(hit.rid, [])
					if not each.is_empty() and not found[k].has(each):
						found[k][each] = d
				d += STEP
		for body: RID in name_of:
			PhysicsServer3D.free_rid(body)
		await physics_frame
	for k in 2:
		var control := 0
		var bad := []
		for each: Array in found[k]:
			if String(each[2]).begins_with("CONTROL"):
				control += 1
			else:
				bad.append("    %s (%s) at %d m" % [each[2], each[3], found[k][each]])
		print("DRIVING  up to %.1f m over the flat road: %d of %d pieces in the way; control pieces found: %d of 2" % [[RULE + SLACK, CAMERA][k], bad.size(), all.size() - 2, control])
		for line: String in bad.slice(0, 12):
			print(line)
		if not bad.is_empty() or control != 2:
			failed = true


func _envelope() -> void:
	var box := AABB()
	var first := true
	var out := {}
	for each: Array in pieces:
		var mesh: Mesh = each[0]
		var at: Transform3D = each[1]
		var near := _place(at.origin).x if each[2] != "wall_snow" else -1.0
		var points := PackedVector3Array()
		if mesh.get_aabb().size.x > 20.0:
			points = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		else:
			for i in 8:
				points.append(mesh.get_aabb().get_endpoint(i))
		for p in points:
			var r := _place(at * p, near)
			var v := Vector3(r.y, r.z, 0.0)
			if first:
				box = AABB(v, Vector3.ZERO)
				first = false
			box = box.expand(v)
			if absf(v.x) > 31.0 or v.y < -2.0 or v.y > 19.0 + SURFACE:
				out[each[2]] = [v, r.x]
	print("ENVELOPE across %.2f to %.2f m, up %.2f to %.2f m over the middle line; outside: %s" % [box.position.x, box.end.x, box.position.y, box.end.y, out if out else "none"])
	failed = failed or not out.is_empty()


## For pieces that stand on the road or a wall top: the gap under each corner of their foot. For those on a wall's face: the gap behind.
func _seating() -> void:
	var tallest := [0.0, ""]
	var worst := {}        # kind -> [largest gap, where, deepest, where, n]
	for each: Array in pieces:
		var node: String = each[3]
		var layer := _layer(node)
		if layer == "":
			continue
		var mesh: Mesh = each[0]
		var at: Transform3D = each[1]
		var b := mesh.get_aabb()
		# the foot: the mesh's own points at its lowest, or its back
		var foot := PackedVector3Array()
		var axis := 0 if layer == "wall_face" else 1
		for p: Vector3 in mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
			if p[axis] < b.position[axis] + 0.06 and not foot.has(p):
				foot.append(p)
		var out := (at.basis.x if layer == "wall_face" else at.basis.y).normalized()
		for p in foot:
			var w := at * p
			var q := PhysicsRayQueryParameters3D.create(w + out * 1.2, w - out * 2.5, 1 if layer == "ground" else 4)
			var hit := space.intersect_ray(q)
			if hit.is_empty():
				continue       # past the wall's edge (a seam's ends lie inside the road's raised lip)
			var gap: float = (w - hit.position).dot(out)
			var s: Array = worst.get_or_add(each[2], [-INF, 0.0, INF, 0.0, 0])
			if layer == "ground" and gap + b.size.y > tallest[0]:
				tallest = [gap + b.size.y, each[2]]
			if gap > s[0]:
				s[0] = gap; s[1] = w
			if gap < s[2]:
				s[2] = gap; s[3] = w
			s[4] += 1
	print("ROAD     highest ground piece: %.2f m over the real road (%s), at most %.1f allowed" % [tallest[0], tallest[1], GROUND_MAX])
	failed = failed or tallest[0] > GROUND_MAX
	print("SEATING  (gap under or behind the foot, metres: + floats, - sunk)")
	for kind: String in worst:
		var s: Array = worst[kind]
		print("    %-15s %+.3f at %5d m   %+.3f at %5d m   (%d points)" % [kind, s[0], _place(s[1]).x, s[2], _place(s[3]).x, s[4]])


func _views(track: Node3D) -> void:
	var ground: Array[RID] = []
	for node in track.find_children("Ground_*_2", "MeshInstance3D", true, false):
		ground.append(_body(node.mesh, node.global_transform, 1 << 21))
	var high: Array = pieces.filter(func(e: Array) -> bool: return not _layer(e[3]) in ["ground", "wall_face"])
	var kind_of := {}
	for each: Array in high.slice(0, 9000):
		kind_of[_body(each[0], each[1], 1 << 20)] = each[2]
	await physics_frame
	await physics_frame
	# cinematic cameras
	var cameras: PackedVector3Array = load("res://resources/track_cameras/test_circuit_7_live.tres").positions
	var ball := SphereShape3D.new()
	ball.radius = 2.5
	var near := []
	for i in cameras.size():
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = ball
		q.transform.origin = cameras[i]
		q.collision_mask = 1 << 20
		if not space.intersect_shape(q, 4).is_empty():
			near.append(i)
	print("CAMERAS  %d of the %d cinematic cameras have a piece within 2.5 m %s" % [near.size(), cameras.size(), near if near else ""])
	failed = failed or not near.is_empty()
	# the sea from the race camera (render_shots.gd's chase camera at 85 % speed)
	var line: BakedRacingLine = load("res://resources/ai_data/test_circuit_7_live_default_racer_trained_line.tres")
	var sum := [0, 0]
	var worst := [0.0, 0]
	var by := {}
	var d := 1050.0
	while d <= 1900.0:
		var at := kit.center(d) + kit.frame(d).x * line.get_lateral_at(d / kit.length)
		var ahead := kit.center(d + 6.0) + kit.frame(d + 6.0).x * line.get_lateral_at((d + 6.0) / kit.length)
		var up := kit.frame(d).y
		var fwd := (ahead - at).normalized()
		var ship := at + up * 4.2
		var from := ship - fwd * 9.9 + up * 3.2
		var view := Transform3D(Basis.IDENTITY, from).looking_at(ship + fwd * 9.0 + up, up)
		var tall := tan(deg_to_rad(82.5 * 0.5))
		var n := [0, 0]
		for iy in 36:
			for ix in 64:
				var way := (view.basis * Vector3((ix - 31.5) / 32.0 * tall * 16.0 / 9.0, (iy - 17.5) / 18.0 * tall, -1.0)).normalized()
				if way.y > -0.002:
					continue
				var far := from + way * minf((SEA - from.y) / way.y, 9000.0)
				if not space.intersect_ray(PhysicsRayQueryParameters3D.create(from, far, 1 | 4 | 1 << 21)).is_empty():
					continue
				n[0] += 1
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, far, 1 << 20))
				if hit:
					n[1] += 1
					by[kind_of[hit.rid]] = by.get(kind_of[hit.rid], 0) + 1
		sum[0] += n[0]
		sum[1] += n[1]
		if n[0] > 20 and float(n[1]) / n[0] > worst[0]:
			worst = [float(n[1]) / n[0], d]
		d += 10.0
	print("SEA      %.1f %% of the sea in the race camera's picture is hidden by the dressing from 1,050 to 1,900 (%d of %d rays); most at %d m, %.1f %%" % [100.0 * sum[1] / maxi(sum[0], 1), sum[1], sum[0], worst[1], 100.0 * worst[0]])
	print("         by piece, rays: %s" % by)
	for body: RID in kind_of:
		PhysicsServer3D.free_rid(body)
	for body in ground:
		PhysicsServer3D.free_rid(body)
