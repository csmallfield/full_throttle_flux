extends RefCounted
## Snow on the wall tops: one strip along each wall, shaped on the real walls by rays, in pieces of CHUNK metres. build_dressing.gd calls it.
## It lies on the flat top, runs out unevenly down the slope toward the road, and is missing here and there. Equipment stands in it.

const CHUNK := 160.0
const STEP := 1.25
const WALL := 4               ## the walls' collision layer
const SUNK := 0.07            ## how far the strip's edges go into the wall
## The walls' polygons, metres out from the road's middle: [foot of the slope, start of the flat top, its outer edge]
const TOPS := {"L": [19.29, 22.31, 27.51], "R": [21.12, 23.55, 28.49]}
const ACROSS := [0.0, 0.22, 0.5, 0.78, 0.93, 1.0]       ## points from the inner edge to the outer
const DEEP := [0.0, 0.45, 0.9, 1.0, 0.7, 0.0]           ## of the depth there


## Returns one mesh for each chunk, in the road's own space.
static func build(kit: UtopiaKit, space: PhysicsDirectSpaceState3D) -> Array[ArrayMesh]:
	var noise := FastNoiseLite.new()
	noise.seed = 71
	noise.frequency = 1.0
	noise.fractal_octaves = 1
	var out: Array[ArrayMesh] = []
	var n := roundi(kit.length / STEP)
	var per := roundi(CHUNK / STEP)
	var rows := {}
	for side: String in TOPS:
		var row: Array[PackedVector3Array] = []
		for i in n:
			row.append(_row(kit, space, noise, side, i * kit.length / n, kit.length))
		rows[side] = row
	for first in range(0, n, per):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for side: String in TOPS:
			var row: Array[PackedVector3Array] = rows[side]
			for i in range(first, mini(first + per, n)):
				for j in ACROSS.size() - 1:
					var q := []
					for c: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
						var r := row[(i + c.x) % n]
						q.append([r[j + c.y], _normal(row, (i + c.x) % n, j + c.y, kit.frame((i + c.x) * STEP).y)])
					var turn: Vector3 = (q[1][0] - q[0][0]).cross(q[2][0] - q[0][0])
					for k: int in ([0, 1, 2, 0, 2, 3] if turn.dot(q[0][1]) < 0.0 else [0, 2, 1, 0, 3, 2]):       # clockwise is the front
						st.set_normal(q[k][1])
						st.add_vertex(q[k][0])
		st.index()
		out.append(st.commit())
	return out


static func _row(kit: UtopiaKit, space: PhysicsDirectSpaceState3D, noise: FastNoiseLite, side: String, d: float, length: float) -> PackedVector3Array:
	var t: Array = TOPS[side]
	var sgn := -1.0 if side == "L" else 1.0
	var f := kit.frame(d)
	var c := kit.center(d)
	# noise on a circle, so that the lap closes
	var a := TAU * d / length
	var at := func(metres: float, layer: float) -> float:
		var r := length / TAU / metres
		return noise.get_noise_3d(cos(a) * r, sin(a) * r, layer + (0.0 if side == "L" else 40.0))
	var spread: float = clampf(0.62 + 1.1 * at.call(52.0, 0.0) + 0.45 * at.call(19.0, 7.0) + 0.12 * at.call(6.0, 15.0), 0.0, 1.0)       # 0 = pulled back to the outer half
	var depth: float = 0.30 + 0.22 * at.call(31.0, 23.0) + 0.07 * at.call(7.0, 31.0)
	var gap := smoothstep(0.50, 0.66, at.call(70.0, 50.0) + 0.25 * at.call(9.0, 57.0))      # blown bare
	depth *= 1.0 - gap
	var inner := lerpf(t[1] + 2.2, t[0] + 0.5, spread)
	var outer: float = t[2] - 0.25 - 0.25 * (1.0 + at.call(8.0, 64.0))
	inner = lerpf(inner, outer - 0.8, gap)
	var out := PackedVector3Array()
	for j in ACROSS.size():
		var x := lerpf(inner, outer, ACROSS[j]) * sgn
		var from := c + f.x * x
		var q := PhysicsRayQueryParameters3D.create(from + f.y * 14.0, from + f.y * 2.0, WALL)
		q.hit_back_faces = false
		var hit := space.intersect_ray(q)
		var ground: Vector3 = hit.position if hit else from + f.y * 8.2
		if hit.is_empty():
			printerr("wall_snow: no wall at %d %s" % [d, side])
		var lift: float = depth * DEEP[j] - SUNK * (1.0 if DEEP[j] == 0.0 else 0.0) - SUNK * gap * 1.5
		out.append(ground + f.y * lift)
	return out


static func _normal(row: Array[PackedVector3Array], i: int, j: int, up: Vector3) -> Vector3:
	var n := row.size()
	var along := row[(i + 1) % n][j] - row[(i - 1 + n) % n][j]
	var last := row[i].size() - 1
	var across := row[i][mini(j + 1, last)] - row[i][maxi(j - 1, 0)]
	var v := along.cross(across).normalized()
	return v if v.dot(up) > 0.0 else -v
