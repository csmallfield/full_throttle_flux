extends SceneTree
## The Drop's track equipment: one mesh, one surface and one material for each piece.
##
##   godot --headless --path . -s res://tools/the_drop/dressing/make_pieces.gd
##
## Two sorts, both in scenes/tracks/the_drop/assets/dressing/pieces/:
##   COPIES  the shared greeble meshes (utopia/greebles/gb_*.tres), shape unchanged, in this level's colours. The shared ones have a
##           surface for every colour, so each costs two or three draw calls, and they can't carry snow. They are only read here.
##   the rest is made below, for this level only.
##
## Convention, as for every greeble: origin = attachment point on its rail, +Y = road up, -Z = direction of travel, +X = toward the
## middle of the track. Right-hand pieces are turned 180 degrees about Y: a piece with a direction needs a second mesh (_r).
## Metres. See drop_dressing.gdshader for what the vertex colours and UVs mean.

const GB := "res://scenes/tracks/utopia/greebles/gb_%s.tres"
const OUT := "res://scenes/tracks/the_drop/assets/dressing/pieces/td_%s.res"
const MATERIAL := "res://scenes/tracks/the_drop/assets/dressing/drop_dressing.tres"

## name: [colour (sRGB), roughness, metal, shine, snow]
const PAINT := {
	"white": [Color(0.86, 0.87, 0.88), 0.55, 0.0, 0.0, 1.0],
	"grey": [Color(0.50, 0.53, 0.57), 0.6, 0.0, 0.0, 1.0],
	"steel": [Color(0.23, 0.25, 0.28), 0.5, 0.3, 0.0, 1.0],
	"black": [Color(0.09, 0.095, 0.105), 0.55, 0.0, 0.0, 0.6],
	"orange": [Color(0.87, 0.25, 0.10), 0.55, 0.0, 0.0, 1.0],
	"lamp": [Color(1.0, 0.86, 0.68), 0.5, 0.0, 3.5, 0.0],          # warm white
	"ice": [Color(0.66, 0.90, 1.0), 0.5, 0.0, 3.2, 0.0],            # pale blue
	"heat": [Color(1.0, 0.36, 0.10), 0.5, 0.0, 4.0, 0.0],          # heaters, turn arrows
	"red": [Color(1.0, 0.09, 0.05), 0.5, 0.0, 2.2, 0.0],
}
## The shared materials' names, in this level's paint.
const OF_GREYBOX := {"light": "white", "mid": "grey", "dark": "black", "accent": "orange", "floor": "grey", "glow": "lamp", "glow_cool": "ice"}
## name: changes to that list. Pieces on the road ("_road") keep no snow.
const COPIES := {
	"stud": {"_road": true}, "deck_plate": {"_road": true, "light": "grey", "mid": "grey", "dark": "steel"}, "deck_vent": {"_road": true, "mid": "grey", "dark": "steel"},
	"grate": {"_road": true, "mid": "steel"},
	"hazard_edge": {"_road": true, "light": "orange"},
	"wall_panel": {"mid": "white"}, "wall_dash": {}, "pipe_run": {},
	"chevron_sign": {"glow": "heat"}, "chevron_sign_r": {"glow": "heat"},
	"sensor_pod": {"mid": "steel"}, "bollard": {"mid": "orange"}, "lamp_pole": {"mid": "steel"},
	"truss": {"mid": "steel"}, "antenna": {"mid": "steel", "glow": "red"},
}

## How far each piece is drawn, in metres: about where its parts get finer than a pixel (drop_dresser.gd reads it).
const FAR := {
	"stud": 170, "deck_plate": 220, "deck_vent": 220, "grate": 260, "seam": 260, "hazard_edge": 260, "grid_slot": 260,
	"wall_panel": 450, "wall_dash": 700, "pipe_run": 350, "chevron_sign": 900, "chevron_sign_r": 900, "rib": 600, "start_board": 900,
	"sensor_pod": 450, "bollard": 700, "lamp_pole": 1100, "antenna": 500, "pipe_top": 900, "cabinet": 800, "heater": 600, "snow_pole": 330,
	"count_1": 600, "count_2": 600, "count_3": 600, "wind_sock": 900, "flank_panel": 2500, "truss": 2500, "start_gantry": 3000,
}

var _v := PackedVector3Array()
var _n := PackedVector3Array()
var _c := PackedColorArray()
var _uv := PackedVector2Array()
var _uv2 := PackedVector2Array()
var _road := false


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	for name in COPIES:
		_copy(name, COPIES[name])
	_own()
	quit()


func _copy(name: String, changes: Dictionary) -> void:
	_begin(changes.get("_road", false))
	var mesh: Mesh = load(GB % name)
	for s in mesh.get_surface_count():
		var grey := mesh.surface_get_material(s).resource_path.get_file().get_basename().trim_prefix("greybox_")
		var paint: String = changes.get(grey, OF_GREYBOX[grey])
		var a := mesh.surface_get_arrays(s)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
		if a[Mesh.ARRAY_INDEX] == null or a[Mesh.ARRAY_INDEX].is_empty():
			for i in v.size():
				_point(v[i], n[i], paint)
		else:
			for i: int in a[Mesh.ARRAY_INDEX]:
				_point(v[i], n[i], paint)
	_save(name)


func _begin(road := false) -> void:
	_v.clear(); _n.clear(); _c.clear(); _uv.clear(); _uv2.clear()
	_road = road


func _point(v: Vector3, n: Vector3, paint: String) -> void:
	var p: Array = PAINT[paint]
	var c: Color = (p[0] as Color).srgb_to_linear()
	_v.append(v)
	_n.append(n.normalized())
	_c.append(Color(c.r, c.g, c.b, 0.0 if _road else p[4]))
	_uv.append(Vector2(p[1], p[2]))
	_uv2.append(Vector2(p[3], 0.0))


func _save(name: String, metas := {}) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in _v.size():
		st.set_normal(_n[i]); st.set_color(_c[i]); st.set_uv(_uv[i]); st.set_uv2(_uv2[i])
		st.add_vertex(_v[i])
	st.index()
	st.optimize_indices_for_cache()
	var mesh := st.commit()
	mesh.surface_set_material(0, load(MATERIAL))
	mesh.set_meta("td_far", FAR[name])
	for key: String in metas:
		mesh.set_meta(key, metas[key])
	ResourceSaver.save(mesh, OUT % name, ResourceSaver.FLAG_COMPRESS)
	print("%-16s %5d triangles  %s" % [name, _v.size() / 3, mesh.get_aabb()])


# --- shapes ------------------------------------------------------------------------------------------------------------------

## Triangle fan over a flat, convex outline, seen from the side `out` looks to.
func _flat(points: Array, out: Vector3, paint: String) -> void:
	var turn: Vector3 = (points[1] - points[0]).cross(points[2] - points[0])
	if turn.dot(out) > 0.0:       # Godot's front is clockwise
		points = points.duplicate()
		points.reverse()
	for i in range(1, points.size() - 1):
		for p: Vector3 in [points[0], points[i], points[i + 1]]:
			_point(p, out, paint)


## Box from corner to corner, its edges cut by `cut`.
func box(a: Vector3, b: Vector3, paint: String, cut := 0.0, at := Transform3D.IDENTITY) -> void:
	var c := (a + b) * 0.5
	var h := (b - a) * 0.5
	var k := minf(cut, minf(h.x, minf(h.y, h.z)) * 0.9)
	for axis in 3:
		var u := (axis + 1) % 3
		var w := (axis + 2) % 3
		for s: float in [-1.0, 1.0]:
			var out := Vector3.ZERO
			out[axis] = s
			var face := []
			for q: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				var p := Vector3.ZERO
				p[axis] = s * h[axis]
				p[u] = q.x * (h[u] - k)
				p[w] = q.y * (h[w] - k)
				face.append(at * (c + p))
			_flat(face, (at.basis * out).normalized(), paint)
			if k > 0.0:       # the cut edge between this face and the next axis' two
				for t: float in [-1.0, 1.0]:
					var out2 := out
					out2[u] = t
					var e := []
					for q: Vector2 in [Vector2(0, -1), Vector2(0, 1), Vector2(1, 1), Vector2(1, -1)]:
						var p := Vector3.ZERO
						p[axis] = s * (h[axis] - (k if q.x > 0.5 else 0.0))
						p[u] = t * (h[u] - (0.0 if q.x > 0.5 else k))
						p[w] = q.y * (h[w] - k)
						e.append(at * (c + p))
					_flat(e, (at.basis * out2).normalized(), paint)
	if k > 0.0:
		for x: float in [-1.0, 1.0]:
			for y: float in [-1.0, 1.0]:
				for z: float in [-1.0, 1.0]:
					var s := Vector3(x, y, z)
					_flat([at * (c + s * (h - Vector3(0, k, k))), at * (c + s * (h - Vector3(k, 0, k))), at * (c + s * (h - Vector3(k, k, 0)))], (at.basis * s).normalized(), paint)


## A round bar from a to b, tapered from ra to rb.
func bar(a: Vector3, b: Vector3, ra: float, rb: float, sides: int, paint: String, ends := true) -> void:
	var z := (b - a).normalized()
	var x := (Vector3.UP if absf(z.y) < 0.9 else Vector3.RIGHT).cross(z).normalized()
	var y := z.cross(x)
	var ring := func(k: int) -> Vector3: return x * cos(TAU * k / sides) + y * sin(TAU * k / sides)
	for k in sides:
		var r0: Vector3 = ring.call(k)
		var r1: Vector3 = ring.call(k + 1)
		var q := [[a + r0 * ra, r0], [a + r1 * ra, r1], [b + r1 * rb, r1], [b + r0 * rb, r0]]
		for i in [0, 2, 1, 0, 3, 2]:
			_point(q[i][0], q[i][1], paint)
	if ends:
		var ca := []
		var cb := []
		for k in sides:
			ca.append(a + (ring.call(k) as Vector3) * ra)
			cb.append(b + (ring.call(k) as Vector3) * rb)
		_flat(ca, -z, paint)
		if rb > 0.01:
			_flat(cb, z, paint)


func _tilt(axis: Vector3, degrees: float, at: Vector3) -> Transform3D:
	return Transform3D(Basis(axis, deg_to_rad(degrees)), at)


# --- this level's own pieces ------------------------------------------------------------------------------------------------

func _own() -> void:
	# WALL FACE. The rail is 3 m over the road; the faces here end 1.1 m (left) and 1.5 m (right) above it.
	_begin()       # rib: white pilaster with an orange head and a steel foot
	box(Vector3(-0.05, -2.3, -0.42), Vector3(0.14, 0.70, 0.42), "white", 0.04)
	box(Vector3(-0.05, 0.70, -0.42), Vector3(0.15, 1.06, 0.42), "orange", 0.04)
	box(Vector3(-0.05, -2.7, -0.55), Vector3(0.16, -2.3, 0.55), "steel", 0.03)
	_save("rib")

	# WALL TOP
	_begin()       # insulated pipe on saddles, made 8 m long: stretched to its slot
	bar(Vector3(0, 0.95, -4.0), Vector3(0, 0.95, 4.0), 0.42, 0.42, 10, "white", false)
	for z: float in [-2.9, 1.1]:
		bar(Vector3(0, 0.95, z - 0.22), Vector3(0, 0.95, z + 0.22), 0.45, 0.45, 10, "orange")
	for z: float in [-2.0, 2.0]:
		box(Vector3(-0.55, 0.0, z - 0.2), Vector3(0.55, 0.62, z + 0.2), "steel", 0.03)
	_save("pipe_top")

	_begin()       # cabinet: heated equipment, low, a lit slot toward the track
	box(Vector3(-0.9, 0.0, -2.5), Vector3(0.75, 0.25, 2.5), "steel")
	box(Vector3(-0.8, 0.25, -2.4), Vector3(0.65, 1.45, 2.4), "white", 0.09)
	box(Vector3(0.60, 0.85, -2.2), Vector3(0.69, 1.12, 0.3), "black")
	box(Vector3(0.60, 0.92, -2.1), Vector3(0.71, 1.05, 0.2), "ice")
	box(Vector3(0.60, 0.45, 0.8), Vector3(0.69, 1.25, 2.1), "orange")
	box(Vector3(-0.5, 1.4, -1.9), Vector3(0.35, 1.62, -0.7), "steel", 0.03)
	_save("cabinet")

	_begin()       # heater: a hooded head that leans over the wall's shoulder and keeps the road's edge free of ice
	box(Vector3(-0.45, 0.0, -0.9), Vector3(0.45, 0.35, 0.9), "steel", 0.03)
	box(Vector3(-0.22, 0.3, -0.35), Vector3(0.22, 1.1, 0.35), "steel", 0.03)
	var lean := _tilt(Vector3.BACK, -34.0, Vector3(0.1, 1.15, 0.0))
	box(Vector3(-0.35, -0.35, -1.7), Vector3(1.45, 0.38, 1.7), "white", 0.1, lean)
	box(Vector3(-0.20, 0.36, -0.9), Vector3(0.9, 0.5, 0.9), "orange", 0.04, lean)
	box(Vector3(1.43, -0.24, -1.5), Vector3(1.49, 0.24, 1.5), "black", 0.0, lean)
	for y: float in [-0.13, 0.13]:
		box(Vector3(1.47, y - 0.07, -1.38), Vector3(1.52, y + 0.07, 1.38), "heat", 0.0, lean)
	_save("heater")

	_begin()       # snow pole: orange and white bands show the wall's edge under snow. Thick, so that it stays steady far away
	box(Vector3(-0.3, 0.0, -0.3), Vector3(0.3, 0.3, 0.3), "steel")
	for k in 5:
		box(Vector3(-0.15, 0.3 + 0.56 * k, -0.15), Vector3(0.15, 0.86 + 0.56 * k, 0.15), "orange" if k % 2 == 0 else "white")
	_save("snow_pole")

	for bars: int in [1, 2, 3]:       # countdown boards before a hard corner: three bars, two, one. They face both ways along the road
		_begin()
		for x: float in [-1.0, 1.0]:
			box(Vector3(x - 0.14, 0.0, -0.14), Vector3(x + 0.14, 1.0, 0.14), "steel")
		box(Vector3(-1.5, 0.7, -0.12), Vector3(1.5, 3.5, 0.12), "white", 0.04)
		for k in bars:
			var y := 1.25 + 0.85 * k
			for s: float in [-1.0, 1.0]:
				box(Vector3(-1.25, y - 0.26, minf(s * 0.10, s * 0.16)), Vector3(1.25, y + 0.26, maxf(s * 0.10, s * 0.16)), "orange")
		_save("count_%d" % bars)

	_begin()       # wind sock on a mast; its +Z end is the free one (Landmarks turns it into the wind)
	box(Vector3(-0.45, 0.0, -0.45), Vector3(0.45, 0.35, 0.45), "steel", 0.03)
	bar(Vector3(0, 0.3, 0), Vector3(0, 6.6, 0), 0.16, 0.12, 6, "white")
	bar(Vector3(0, 6.3, 0.15), Vector3(0, 6.3, 0.35), 0.55, 0.55, 10, "steel")
	for k in 5:
		var z0 := 0.35 + 0.72 * k
		bar(Vector3(0, 6.3 - 0.05 * k * k * 0.5, z0), Vector3(0, 6.3 - 0.05 * (k + 1) * (k + 1) * 0.5, z0 + 0.72), 0.52 - 0.055 * k, 0.465 - 0.055 * k, 10, "orange" if k % 2 == 0 else "white", k == 4)
	box(Vector3(-0.14, 6.6, -0.14), Vector3(0.14, 6.9, 0.14), "red")
	_save("wind_sock")

	# OUTSIDE
	_begin()       # flank panel: for the viaduct's outer side, which is seen from hundreds of metres away. -X is outward
	box(Vector3(-0.35, -4.0, -1.5), Vector3(0.3, 2.9, 1.5), "orange", 0.08)
	box(Vector3(-0.45, -4.3, -1.75), Vector3(0.3, -4.0, 1.75), "steel")
	box(Vector3(-0.45, 2.9, -1.75), Vector3(0.3, 3.2, 1.75), "steel")
	box(Vector3(-0.50, -3.4, -0.42), Vector3(-0.33, 2.3, 0.42), "black")
	box(Vector3(-0.56, -3.1, -0.26), Vector3(-0.48, 2.0, 0.26), "lamp")
	_save("flank_panel")

	# ROAD (at most 0.1 m)
	_begin(true)       # seam: the shared expansion joint, in eight parts side by side, because this road is creased (drop_dresser.gd)
	box(Vector3(-2.13, -0.02, -0.2), Vector3(2.13, 0.03, 0.2), "steel")
	for z: float in [-0.3, 0.2]:
		box(Vector3(-2.13, -0.02, z), Vector3(2.13, 0.05, z + 0.1), "grey")
	_save("seam", {"td_parts": Vector2(8, 4.24)})

	_begin(true)       # grid slot: a bracket in front of a ship's place, open to the rear
	box(Vector3(-2.6, 0.0, -3.4), Vector3(2.6, 0.045, -3.0), "white")
	for x: float in [-1.0, 1.0]:
		box(Vector3(minf(x * 2.6, x * 2.25), 0.0, -3.0), Vector3(maxf(x * 2.6, x * 2.25), 0.045, 0.6), "white")
	box(Vector3(-0.9, 0.0, -2.7), Vector3(0.9, 0.05, -2.45), "orange")
	_save("grid_slot")

	# SPANNING THE ROAD, legs on the wall tops (4.0 m is inside the wall)
	_start_gantry()
	_begin()       # start boards on the wall's face beside the line: black and white squares
	for k in 12:
		for j in 2:
			box(Vector3(-0.03, -1.0 + j * 1.0, -6.0 + k), Vector3(0.09, j * 1.0, -5.0 + k), "white" if (k + j) % 2 == 0 else "black")
	_save("start_board")


## Start and finish: white legs, a steel lattice, and a board with chequered ends and five start lights. The lowest edge is 13.2 m over the road.
func _start_gantry() -> void:
	_begin()
	for x: float in [-25.0, 25.0]:
		var s := signf(x)
		for z: float in [-2.2, 2.2]:
			box(Vector3(x - 0.55, 5.6, z - 0.5), Vector3(x + 0.55, 18.6, z + 0.5), "white", 0.1)
			box(Vector3(x - 0.9, 5.4, z - 0.8), Vector3(x + 0.9, 7.0, z + 0.8), "steel", 0.06)
		for k in 3:
			var y := 8.0 + 3.2 * k
			bar(Vector3(x, y, -2.0), Vector3(x, y + 3.0, 2.0), 0.16, 0.16, 6, "steel", false)
			bar(Vector3(x, y, 2.0), Vector3(x, y + 3.0, -2.0), 0.16, 0.16, 6, "steel", false)
		box(Vector3(minf(x - s * 0.5, x + s * 0.9), 9.0, -1.2), Vector3(maxf(x - s * 0.5, x + s * 0.9), 17.0, 1.2), "orange", 0.08)
	for z: float in [-2.2, 2.2]:
		for y: float in [15.4, 18.2]:
			box(Vector3(-25.0, y - 0.28, z - 0.28), Vector3(25.0, y + 0.28, z + 0.28), "white", 0.05)
		for k in 10:
			var x0 := -24.0 + 4.8 * k
			var up := k % 2 == 0
			bar(Vector3(x0, 15.4 if up else 18.2, z), Vector3(x0 + 4.8, 18.2 if up else 15.4, z), 0.14, 0.14, 6, "steel", false)
	for k in 11:
		var x0 := -24.0 + 4.8 * k
		box(Vector3(x0 - 0.15, 18.0, -2.2), Vector3(x0 + 0.15, 18.3, 2.2), "steel")
	# the boards: +Z is where the ships come from, -Z what they see looking back
	for face: float in [1.0, -1.0]:
		var z := 2.75 * face
		box(Vector3(-14.0, 13.2, minf(z, z - 0.35 * face)), Vector3(14.0, 18.0, maxf(z, z - 0.35 * face)), "black", 0.05)
		var near := minf(z, z + 0.07 * face)
		var far := maxf(z, z + 0.07 * face)
		for s: float in [-1.0, 1.0]:
			for i in 4:
				for j in 4:
					if (i + j) % 2 == 0:
						box(Vector3(s * 11.6 - 2.1 + i * 1.05, 13.5 + j * 1.05, near), Vector3(s * 11.6 - 1.05 + i * 1.05, 14.55 + j * 1.05, far), "white")
		box(Vector3(-9.0, 13.5, near), Vector3(9.0, 13.75, far), "orange")
		box(Vector3(-9.0, 17.45, near), Vector3(9.0, 17.7, far), "orange")
		for k in 5:
			var c := Vector3(-6.0 + 3.0 * k, 15.6, z)
			bar(c, c + Vector3(0, 0, 0.22 * face), 1.15, 1.15, 14, "steel")
			if face < 0.0:       # on the other side StartLights has them (scripts/tracks/start_lights.gd)
				bar(c + Vector3(0, 0, 0.2 * face), c + Vector3(0, 0, 0.3 * face), 0.9, 0.9, 14, "ice")
	_save("start_gantry")
