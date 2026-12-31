extends SceneTree
## The Drop's rocks: boulders, bedded outcrops and patches of scree, as meshes in scenes/tracks/the_drop/assets/rocks/.
##
##   godot --headless --path . -s res://tools/the_drop/forest/make_rocks.gd
##
## The boulders are the world builder's own (tools/stones/make_stones.gd there, boulder_a to c: a ball pressed flat by planes, then
## given lumps). Its texture comes from its island, so they are drawn with this level's rock instead (td_rock.gdshader).
## An outcrop is a hump of beds, each broken by joints into blocks that stand in and out: the same layers as the cliffs. It runs along x,
## its worn side to -z, and goes on 3-4 m under its origin so that it can stand on a slope. Scree is broken stones lying on y = 0.
## Each <id>.tres is a DropTree, so DropForest draws rocks as it does trees; <id>_near.res and <id>_far.res are its looks.
## The same numbers give the same meshes.

const OUT := "res://scenes/tracks/the_drop/assets/rocks"
const BOULDERS := {
	"boulder_a": {"seed": 3, "cuts": 13, "deep": 0.34, "edge": 0.07, "lumps": 0.07, "stretch": Vector3(1.05, 0.78, 0.9)},
	"boulder_b": {"seed": 11, "cuts": 11, "deep": 0.4, "edge": 0.06, "lumps": 0.08, "stretch": Vector3(0.85, 0.7, 1.2)},
	"boulder_c": {"seed": 29, "cuts": 15, "deep": 0.3, "edge": 0.1, "lumps": 0.06, "stretch": Vector3(1.0, 0.95, 0.85)},
}
## size: length, height over the origin, depth. under: how far it goes on below. beds: thinnest and thickest. steps: how far the worn side
## goes back with height (share of the depth). gone: how much of the upper beds has broken away.
const OUTCROPS := {
	"outcrop_a": {"seed": 5, "size": Vector3(10.5, 3.0, 5.4), "under": 3.5, "beds": Vector2(0.45, 1.25), "steps": 0.55, "gone": 0.34},
	"outcrop_b": {"seed": 23, "size": Vector3(8.5, 3.6, 5.2), "under": 3.5, "beds": Vector2(0.5, 1.6), "steps": 0.35, "gone": 0.3},
	"outcrop_c": {"seed": 61, "size": Vector3(15.0, 2.0, 4.6), "under": 3.0, "beds": Vector2(0.35, 0.9), "steps": 0.6, "gone": 0.38},
}
## Ribs of harder beds in a steep face: x along it, bulging out of it to -z and dying out at both ends, top and bottom. Each is made for a
## slope (lean: how far the face goes back per metre up): beds stay level and their fronts upright, and the ledges between make the slope.
## bake_forest.gd takes the nearest and shears it the rest.
const RIBS := {
	"rib_a": {"seed": 83, "size": Vector3(15.0, 6.0, 3.0), "beds": Vector2(0.35, 1.1), "out": 2.3, "lean": 1.05},
	"rib_b": {"seed": 97, "size": Vector3(13.0, 8.0, 3.0), "beds": Vector2(0.45, 1.5), "out": 2.6, "lean": 0.68},
	"rib_c": {"seed": 131, "size": Vector3(11.0, 9.0, 3.0), "beds": Vector2(0.5, 1.8), "out": 2.6, "lean": 0.36},
}
const SCREE := {"scree_a": {"seed": 7, "stones": 34, "reach": 2.7}, "scree_b": {"seed": 19, "stones": 26, "reach": 2.9}}
## Metres where the near look hands on, where the rock is no longer drawn (0: never) and where it stops casting.
const RANGES := {"boulder": Vector3(60, 700, 220), "outcrop": Vector3(120, 0, 900), "rib": Vector3(140, 0, 500), "scree": Vector3(45, 380, 60)}


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var material: Material = load(OUT.path_join("td_rock.tres"))
	for id: String in BOULDERS:
		var near := _boulder(BOULDERS[id], 3)
		_save(id, _thin(near, 420, material), _thin(near, 90, material), "boulder")
	for id: String in OUTCROPS:
		_save(id, _outcrop(OUTCROPS[id], true, material), _outcrop(OUTCROPS[id], false, material), "outcrop")
	for id: String in RIBS:
		_save(id, _rib(RIBS[id], true, material), _rib(RIBS[id], false, material), "rib")
	for id: String in SCREE:
		_save(id, _scree(SCREE[id], true, material), _scree(SCREE[id], false, material), "scree")
	quit()


func _save(id: String, near: ArrayMesh, far: ArrayMesh, sort: String) -> void:
	var paths := [OUT.path_join("td_rock_%s_near.res" % id), OUT.path_join("td_rock_%s_far.res" % id)]
	ResourceSaver.save(near, paths[0], ResourceSaver.FLAG_COMPRESS)
	ResourceSaver.save(far, paths[1], ResourceSaver.FLAG_COMPRESS)
	var range_: Vector3 = RANGES[sort]
	var rock := DropTree.new()
	var box := near.get_aabb()
	rock.height = box.end.y
	rock.radius = maxf(Vector2(box.position.x, box.position.z).length(), Vector2(box.end.x, box.end.z).length())
	rock.looks = [load(paths[0]), load(paths[1])]
	rock.ends = PackedFloat32Array([range_.x])
	rock.end = range_.y
	rock.shadows = [load(paths[1])]
	rock.shadow_ends = PackedFloat32Array([range_.z])
	rock.slack = 0.0
	ResourceSaver.save(rock, OUT.path_join("td_rock_%s.tres" % id))
	print("ROCK %s: %d and %d triangles, %s" % [id, near.surface_get_array_index_len(0) / 3, far.surface_get_array_index_len(0) / 3, box])


static func _u(number: int, k: int) -> float:
	return Hash64.channel(number, "rock", Vector2i.ZERO, k, 0)


## The world builder's stone: a ball pressed flat by planes with rounded edges.
static func _boulder(about: Dictionary, cut: int) -> Array:
	var ball := _ball(cut)
	var points: Array[Vector3] = ball[0]
	var number: int = about.seed
	var planes: Array[Vector4] = []
	for k in int(about.cuts):
		var z := 1.0 - 2.0 * (k + 0.5) / float(about.cuts)
		var turn := k * 2.39996 + Hash64.channel(number, "stone", Vector2i.ZERO, k * 4, 0) * 1.1
		var n := Vector3(cos(turn) * sqrt(1.0 - z * z), z + (Hash64.channel(number, "stone", Vector2i.ZERO, k * 4 + 1, 0) - 0.5) * 0.5, sin(turn) * sqrt(1.0 - z * z)).normalized()
		planes.append(Vector4(n.x, n.y, n.z, 1.0 - float(about.deep) * lerpf(0.25, 1.0, Hash64.channel(number, "stone", Vector2i.ZERO, k * 4 + 2, 0))))
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_octaves = 4
	noise.seed = number
	noise.frequency = 1.0 / 1.1
	var edge: float = about.edge
	var vertices := PackedVector3Array()
	for p in points:
		var sum := exp(-1.0 / edge)
		for plane in planes:
			var along := p.dot(Vector3(plane.x, plane.y, plane.z))
			if along > 0.05:
				sum += exp(-(plane.w / along) / edge)
		vertices.append(p * -edge * log(sum) * (1.0 + float(about.lumps) * noise.get_noise_3dv(p)) * (about.stretch as Vector3))
	return _arrays(vertices, ball[1])


static func _ball(cut: int) -> Array:
	var t := (1.0 + sqrt(5.0)) / 2.0
	var points: Array[Vector3] = []
	for p: Vector3 in [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0), Vector3(0, -1, t), Vector3(0, 1, t),
			Vector3(0, -1, -t), Vector3(0, 1, -t), Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]:
		points.append(p.normalized())
	var faces := PackedInt32Array([0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8, 3, 9, 4, 3, 4, 2,
			3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1])
	for again in cut:
		var middle := {}
		var next := PackedInt32Array()
		for f in range(0, faces.size(), 3):
			var m := PackedInt32Array()
			for e in 3:
				var a := faces[f + e]
				var b := faces[f + (e + 1) % 3]
				var key := Vector2i(mini(a, b), maxi(a, b))
				if not middle.has(key):
					middle[key] = points.size()
					points.append(((points[a] + points[b]) * 0.5).normalized())
				m.append(middle[key])
			next.append_array([faces[f], m[0], m[2], faces[f + 1], m[1], m[0], faces[f + 2], m[2], m[1], m[0], m[1], m[2]])
		faces = next
	return [points, faces]


static func _arrays(vertices: PackedVector3Array, faces: PackedInt32Array) -> Array:
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	var inside := 0.0
	for f in range(0, faces.size(), 3):
		inside += vertices[faces[f]].dot((vertices[faces[f + 1]]).cross(vertices[faces[f + 2]]))
	if inside > 0.0:      # Godot's front faces are clockwise
		for f in range(0, faces.size(), 3):
			var swap := faces[f + 1]
			faces[f + 1] = faces[f + 2]
			faces[f + 2] = swap
	for f in range(0, faces.size(), 3):
		var a := vertices[faces[f]]
		var n := (vertices[faces[f + 2]] - a).cross(vertices[faces[f + 1]] - a)
		for k in 3:
			normals[faces[f + k]] += n
	for i in normals.size():
		normals[i] = normals[i].normalized()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = faces
	return arrays


## The mesh simplified (by Godot's own simplifier) to about `most` triangles or fewer.
static func _thin(arrays: Array, most: int, material: Material) -> ArrayMesh:
	var importer := ImporterMesh.new()
	importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
	importer.generate_lods(60.0, 60.0, [])
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for k in importer.get_surface_lod_count(0):
		indices = importer.get_surface_lod_indices(0, k)
		@warning_ignore("integer_division")
		if indices.size() / 3 <= most:
			break
	# only the points still used
	var place := {}
	var v := PackedVector3Array()
	var out := PackedInt32Array()
	for i in indices:
		if not place.has(i):
			place[i] = v.size()
			v.append(arrays[Mesh.ARRAY_VERTEX][i])
		out.append(place[i])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays(v, out))
	mesh.surface_set_material(0, material)
	return mesh


## Noise for one rock, -1 to 1.
static func _noise(number: int, wave: float) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_octaves = 3
	noise.seed = number
	noise.frequency = 1.0 / wave
	return noise


## Beds from `low` to `high`: rows of [bottom, top, how hard it is 0..1].
static func _beds(number: int, low: float, high: float, thin: Vector2) -> Array[Vector3]:
	var beds: Array[Vector3] = []
	var y := low
	while y < high - 0.05:
		var k := beds.size()
		var thick := lerpf(thin.x, thin.y, pow(_u(number, 1000 + k), 1.5))
		if high - y - thick < thin.x * 0.7:
			thick = high - y
		beds.append(Vector3(y, y + thick, _u(number, 1200 + k)))
		y += thick
	return beds


## How far a joint block stands out of its bed, -1..1: blocks 1 to 3 m long along `x`, their ends out of line from bed to bed.
static func _joint(number: int, bed: int, x: float) -> float:
	var long := lerpf(1.1, 2.9, _u(number, 1500 + bed))
	var at := x / long + _u(number, 1600 + bed) * 7.0
	at += 0.32 * sin(at * 2.3 + bed)               # not all of one length
	return _u(number, 2000 + bed * 64 + posmod(floori(at), 64)) * 2.0 - 1.0


## Two triangles for a four-cornered face, shaded by themselves. The corners go round so that a, b, c turn clockwise seen from outside.
static func _face(tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for t: Array in [[a, b, c], [a, c, d]]:
		var n: Vector3 = (t[2] - t[0]).cross(t[1] - t[0])
		if n.length() < 1e-5:
			continue
		tool.set_normal(n.normalized())
		for p: Vector3 in t:
			tool.add_vertex(p)


## An outcrop: a low hump of beds, each a ring round the last with its own reach, its blocks standing in and out.
static func _outcrop(about: Dictionary, fine: bool, material: Material) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var number: int = about.seed
	var size: Vector3 = about.size
	var steps := 56 if fine else 18
	var noise := _noise(number, 3.4)
	var beds := _beds(number, -0.5, size.y, about.beds)
	beds.push_front(Vector3(-float(about.under), -0.5, 0.9))
	var rings: Array[PackedVector3Array] = []
	for k in beds.size():
		var bed := beds[k]
		var up := clampf((bed.x + bed.y) * 0.5 / size.y, 0.0, 1.0)
		for half in 2:
			var ring := PackedVector3Array()
			for i in steps:
				var turn := TAU * i / steps
				# long and low with blunt ends; the worn side (-z) goes back with height, the far side hardly
				var way := Vector2(cos(turn), sin(turn))
				var round_ := pow(pow(absf(way.x), 2.6) + pow(absf(way.y), 2.6), -1.0 / 2.6)
				var x := way.x * round_ * size.x * 0.5 * sqrt(1.0 - 0.72 * up * up)
				var z := way.y * round_ * size.z * 0.5
				if z < 0.0:
					z *= 1.0 - float(about.steps) * up
				z += size.z * 0.12 * up
				var line := x if absf(way.y) > 0.5 else z + 40.0
				var out := _joint(number, k, line) * 0.34 + (bed.z - 0.55) * 0.42 - 0.55 * up + noise.get_noise_3d(x, bed.x, z) * 0.85
				# whole ends of the upper beds have broken away
				out -= float(about.gone) * 3.2 * maxf(noise.get_noise_2d(x * 0.55 + 90.0, k * 2.3) * 1.6 + up - 0.65, 0.0)
				if half == 1:
					out -= 0.10 + 0.10 * _u(number, 3000 + k)      # edges are worn
				var flat := Vector2(x, z)
				var reach := maxf(flat.length() + out, 0.25)
				flat = flat.normalized() * reach
				var y := (bed.x if half == 0 else bed.y) + noise.get_noise_2d(flat.x * 1.7, flat.y * 1.7 + k * 9.0) * 0.12
				ring.append(Vector3(flat.x, y, flat.y))
			rings.append(ring)
	for r in rings.size() - 1:
		for i in steps:
			var j := (i + 1) % steps
			_face(tool, rings[r][j], rings[r + 1][j], rings[r + 1][i], rings[r][i])
	var top := rings[-1]
	var middle := Vector3.ZERO
	for p in top:
		middle += p / steps
	middle.y += 0.12
	for i in steps:
		_face(tool, top[(i + 1) % steps], middle, middle, top[i])
	return _done(tool, material)


## A rib: the same beds as a relief on a face, from nothing at its rim to `out` in the middle. Its back is open, inside the hill.
static func _rib(about: Dictionary, fine: bool, material: Material) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var number: int = about.seed
	var size: Vector3 = about.size
	var steps := 40 if fine else 14
	var noise := _noise(number, 3.8)
	var beds := _beds(number, -size.y * 0.5, size.y * 0.5, about.beds)
	var rows: Array[PackedVector3Array] = []
	var outs: Array[PackedFloat32Array] = []
	for k in beds.size():
		for half in 2:
			var row := PackedVector3Array()
			var reach := PackedFloat32Array()
			for i in steps + 1:
				var x := (float(i) / steps - 0.5) * size.x
				var y := beds[k].x if half == 0 else beds[k].y
				var s := x / (size.x * 0.5)
				var t := (beds[k].x + beds[k].y) / size.y
				var rim := maxf(1.0 - s * s - t * t * 0.9 + noise.get_noise_2d(x, t * 4.0) * 0.55, -0.4)
				var out := float(about.out) * rim * (0.35 + 0.65 * beds[k].z) + (_joint(number, k, x) * 0.26 + noise.get_noise_3d(x, y, 5.0) * 0.4) * smoothstep(-0.1, 0.35, rim) - 0.3
				if half == 1:
					out -= 0.12
				reach.append(out)
				row.append(Vector3(x, y + noise.get_noise_2d(x * 1.6, k * 9.0) * 0.14, float(about.lean) * (beds[k].x + beds[k].y) * 0.5 - out))
			rows.append(row)
			outs.append(reach)
	for r in rows.size() - 1:
		for i in steps:
			if maxf(maxf(outs[r][i], outs[r][i + 1]), maxf(outs[r + 1][i], outs[r + 1][i + 1])) < -float(about.lean) * float(about.beds.y) * 0.5 - 0.1:
				continue                                  # inside the hill
			_face(tool, rows[r][i + 1], rows[r + 1][i + 1], rows[r + 1][i], rows[r][i])
	return _done(tool, material)


## Broken stones: the boulders again, small and simple, no two alike.
static func _scree(about: Dictionary, fine: bool, material: Material) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var number: int = about.seed
	for k in int(about.stones):
		var far := sqrt(_u(number, k * 8)) * float(about.reach)
		var turn := _u(number, k * 8 + 1) * TAU
		var s := lerpf(0.14, 0.66, pow(_u(number, k * 8 + 2), 2.4))
		if not fine and s < 0.22:
			continue
		var stone := _boulder({"seed": number * 100 + k, "cuts": 9, "deep": 0.42, "edge": 0.05, "lumps": 0.0,
				"stretch": Vector3(1.0, lerpf(0.5, 0.85, _u(number, k * 8 + 3)), lerpf(0.65, 1.1, _u(number, k * 8 + 4)))}, 1 if fine and s > 0.24 else 0)
		var lie := Transform3D((Basis(Vector3.UP, _u(number, k * 8 + 5) * TAU) * Basis(Vector3.RIGHT, (_u(number, k * 8 + 6) - 0.5) * 0.9)).scaled(Vector3.ONE * s),
				Vector3(cos(turn) * far, s * 0.12, sin(turn) * far))
		var v: PackedVector3Array = stone[Mesh.ARRAY_VERTEX]
		var index: PackedInt32Array = stone[Mesh.ARRAY_INDEX]
		for f in range(0, index.size(), 3):
			_face(tool, lie * v[index[f]], lie * v[index[f + 1]], lie * v[index[f + 2]], lie * v[index[f + 2]])
	return _done(tool, material)


static func _done(tool: SurfaceTool, material: Material) -> ArrayMesh:
	tool.index()
	var mesh := tool.commit()
	mesh.surface_set_material(0, material)
	return mesh
