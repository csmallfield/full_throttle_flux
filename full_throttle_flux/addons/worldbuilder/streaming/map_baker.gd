# Copied from godot-ai-playground @ 12c8411 (streaming/map_baker.gd); owned by this repo now.
class_name MapBaker
extends Node3D
## Works out the parts of a StreamedMap that are slow but never change while playing: where people
## can walk, and what each piece looks like from far away. Run it again after changing the ground
## or the places. Put it in the tree, then `await bake(map, report)`, or only some pieces and their neighbours.
##
## It reads the solid things in a piece without putting it in the world, so nothing in it wakes up.
##
## Promoted things (G5) block navigation through their kind's shape, but their far stand-ins aren't
## merged into the far mesh: each gets its own instance in the piece's `far_things` MultiMesh, in the
## order of `promoted_ids`, so WorldStreamer can hide the stand-in of one that's gone. Every promoted
## thing gets a stand-in, whatever its size (FAR_SMALLEST is for ordinary scatter).

const WaterSurfaces := preload("res://addons/worldbuilder/water/water_surfaces.gd")
const FAR_CELL: float = 16.0       ## Metres between heights in the far ground.
const FAR_SMALLEST: float = 2.5    ## Solid things bigger than this get a stand-in far away.

const NAV_CELL: float = 0.5
const NAV_CELL_HEIGHT: float = 0.25
const NAV_BORDER: float = 4.0      ## How far past its edge a piece looks, so neighbours line up.

## Navigation ends where the water gets deeper than this (WorldHost.deepest_wade_m).
var deepest_wade: float = 0.9

var _map: StreamedMap
var _things: Array[NavigationMeshSourceGeometryData3D] = []


static func nav_settings() -> NavigationMesh:
	var mesh := NavigationMesh.new()
	mesh.cell_size = NAV_CELL
	mesh.cell_height = NAV_CELL_HEIGHT
	mesh.agent_radius = 0.5
	mesh.agent_height = 2.0
	mesh.agent_max_climb = 0.5
	mesh.agent_max_slope = 40.0
	mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	mesh.detail_sample_distance = 12.0
	mesh.detail_sample_max_error = 1.0
	return mesh


func bake(map: StreamedMap, report: Callable = Callable(), only: Array[Vector2i] = []) -> void:
	_map = map
	map.far_meshes.resize(map.pieces * map.pieces)
	map.far_things.resize(map.pieces * map.pieces)
	_things.resize(map.pieces * map.pieces)
	DirAccess.make_dir_recursive_absolute(map.folder.path_join("nav"))
	var wanted := PackedInt32Array()   # pieces to work out
	var needed := {}                   # and those it has to look at for that
	for i in map.pieces * map.pieces:
		@warning_ignore("integer_division")
		var here := Vector2i(i % map.pieces, i / map.pieces)
		if only.is_empty() or only.any(func(each: Vector2i) -> bool: return absi(each.x - here.x) <= 1 and absi(each.y - here.y) <= 1):
			wanted.append(i)
			for z in range(-1, 2):
				for x in range(-1, 2):
					if map.has_piece(here + Vector2i(x, z)):
						needed[map.piece_index(here + Vector2i(x, z))] = true
	# The scatter's shapes are shared, so their triangles are worked out once each: making a mesh for every
	# trunk and reading it back from the graphics card took 40 s of a 1.5 km forest (none of it headless).
	var known: Dictionary[Array, PackedVector3Array] = {}
	var step := roundi(FAR_CELL / map.cell)
	var fine := WaterSurfaces.ground_steps(map, step) if map.water else PackedByteArray()
	for i: int in needed:
		@warning_ignore("integer_division")
		var at := Vector2i(i % map.pieces, i / map.pieces)
		var data := NavigationMeshSourceGeometryData3D.new()
		var far := map.ground_mesh(at, step, fine)
		far.surface_set_material(0, map.far_material)
		var places := Node3D.new()
		for body in map.scatter_bodies(at):
			places.add_child(body)
		for body in map.promoted_bodies(at):
			places.add_child(body)
		if ResourceLoader.exists(map.places_path(at)):
			places.add_child((ResourceLoader.load(map.places_path(at), "", ResourceLoader.CACHE_MODE_REPLACE) as PackedScene).instantiate())
		var solid := _solid_things(places)
		var middle := map.piece_rect(at).get_center()
		for each in solid:
			var key := [each[0].shape, (each[2] as Node).get_meta(&"keep_off", false)]
			if not known.has(key):
				known[key] = _faces_of(each[0], map)
			data.add_faces(known[key], Transform3D(Basis(), Vector3(middle.x, 0.0, middle.y)) * (each[1] as Transform3D))
		_add_stand_ins(far, solid.filter(func(each: Array) -> bool: return not (each[2] as Node).has_meta(&"promoted")))
		places.free()
		_things[i] = data
		map.far_meshes[i] = far
		map.far_things[i] = far_things(map, at)
		if i % 16 == 0:
			if report:
				report.call("Looking at what's there", float(i) / _things.size())
			await get_tree().process_frame
	if not wanted.is_empty():   # one piece alone before the threads: see BakeThreads
		_bake_nav(wanted[0])
	var task := WorkerThreadPool.add_group_task(func(i: int) -> void:
			if i > 0:
				_bake_nav(wanted[i]), wanted.size(), -1, true)
	while not WorkerThreadPool.is_group_task_completed(task):
		if report:
			report.call("Working out where people can walk",
					float(WorkerThreadPool.get_group_processed_element_count(task)) / wanted.size())
		await get_tree().process_frame
	WorkerThreadPool.wait_for_group_task_completion(task)
	_things.clear()


func _bake_nav(index: int) -> void:
	@warning_ignore("integer_division")
	var at := Vector2i(index % _map.pieces, index / _map.pieces)
	ResourceSaver.save(bake_nav(_map, at, _things, deepest_wade), _map.nav_path(at), ResourceSaver.FLAG_COMPRESS)


## Where people can walk in one piece. It looks a little past the edges, so that the piece and its
## neighbour agree about what's there, then throws that part away. `things` is the solid geometry
## in each piece of the map. Nobody walks where water is deeper than `wade`.
static func bake_nav(map: StreamedMap, at: Vector2i,
		things: Array[NavigationMeshSourceGeometryData3D], wade: float = 0.9) -> NavigationMesh:
	var data := NavigationMeshSourceGeometryData3D.new()
	for z in range(maxi(at.y - 1, 0), mini(at.y + 2, map.pieces)):
		for x in range(maxi(at.x - 1, 0), mini(at.x + 2, map.pieces)):
			var more := things[map.piece_index(Vector2i(x, z))]
			if more and more.has_data():
				data.merge(more)
	var ground := _ground_faces(map, at, ceili(NAV_BORDER / map.cell), wade)
	var mesh := nav_settings()
	if not ground.is_empty():
		data.add_faces(ground, Transform3D.IDENTITY)
	elif not data.has_data():
		return mesh   # open water
	mesh.border_size = NAV_BORDER
	var rect := map.piece_rect(at).grow(NAV_BORDER)
	mesh.filter_baking_aabb = AABB(Vector3(rect.position.x, -500.0, rect.position.y),
			Vector3(rect.size.x, 1000.0, rect.size.y))
	NavigationServer3D.bake_from_source_geometry_data(mesh, data)
	# Baked in the world's coordinates, but a piece's contents are placed around its middle.
	var middle := map.piece_rect(at).get_center()
	var vertices := mesh.vertices
	for i in vertices.size():
		vertices[i] -= Vector3(middle.x, 0.0, middle.y)
	mesh.vertices = vertices
	mesh.filter_baking_aabb = AABB()
	_drop_overlaps(mesh, Vector3(middle.x, 0.0, middle.y))
	if not map.shore.is_empty():
		_drop_drowned(mesh, map, middle, wade)
	return mesh


## Takes out what lies too deep after all: the tops of boulders under water.
static func _drop_drowned(mesh: NavigationMesh, map: StreamedMap, middle: Vector2, wade: float) -> void:
	var vertices := mesh.vertices
	var kept: Array[PackedInt32Array] = []
	for i in mesh.get_polygon_count():
		var polygon := mesh.get_polygon(i)
		var at := Vector3.ZERO
		for v in polygon:
			at += vertices[v] / polygon.size()
		var x: float = at.x + middle.x
		var z: float = at.z + middle.y
		var over: float = map.above_water(x, z)
		if over < -wade and over + at.y - map.height_at(x, z) < -wade - 0.3:
			continue
		kept.append(polygon)
	if kept.size() < mesh.get_polygon_count():
		mesh.clear_polygons()
		for polygon in kept:
			mesh.add_polygon(polygon)


## Now and then the baking leaves a triangle on top of its neighbours, so three meet at one edge, and
## the navigation map complains every time the piece loads. The extra one isn't needed.
static func _drop_overlaps(mesh: NavigationMesh, middle: Vector3) -> void:
	var vertices := mesh.vertices
	for i in vertices.size():
		vertices[i] += middle   # it compares them in the world's coordinates
	var close := Vector3(NAV_CELL, NAV_CELL_HEIGHT, NAV_CELL) * 0.2   # how the map compares edges
	var uses: Dictionary[Array, int] = {}
	var kept: Array[PackedInt32Array] = []
	for i in mesh.get_polygon_count():
		var polygon := mesh.get_polygon(i)
		var edges: Array[Array] = []
		for k in polygon.size():
			var a := (vertices[polygon[k]] / close).floor()
			var b := (vertices[polygon[(k + 1) % polygon.size()]] / close).floor()
			edges.append([a, b] if a < b else [b, a])
		if edges.any(func(e: Array) -> bool:
				var from: Vector3 = e[0]
				var to: Vector3 = e[1]
				var times: int = uses.get(e, 0)
				return from == to or times >= 2):
			continue
		for e in edges:
			var times: int = uses.get(e, 0)
			uses[e] = times + 1
		kept.append(polygon)
	mesh.clear_polygons()
	for polygon in kept:
		mesh.add_polygon(polygon)


## The ground's triangles round a piece. Those that reach into water deeper than `wade` are cut off there.
static func _ground_faces(map: StreamedMap, at: Vector2i, extra: int, wade: float) -> PackedVector3Array:
	var n := map.samples()
	var h := map.heights
	var cell := map.cell
	var corner := map.corner()
	var first := at * map.piece_cells()
	var faces := PackedVector3Array()
	# the byte of `shore` for that depth, in the units it's kept in
	var deepest := (-wade - StreamedMap.SHORE_LOW) / (StreamedMap.SHORE_HIGH - StreamedMap.SHORE_LOW) * 255.0 if not map.shore.is_empty() else -1.0
	for j in range(maxi(first.y - extra, 0), mini(first.y + map.piece_cells() + extra, n - 1)):
		var z := corner.y + j * cell
		for i in range(maxi(first.x - extra, 0), mini(first.x + map.piece_cells() + extra, n - 1)):
			var x := corner.x + i * cell
			var a := j * n + i
			var p10 := Vector3(x + cell, h[a + 1], z)
			var p01 := Vector3(x, h[a + n], z + cell)
			var p00 := Vector3(x, h[a], z)
			var p11 := Vector3(x + cell, h[a + n + 1], z + cell)
			if deepest >= 0.0:
				var s00 := map.shore[a * 4] - deepest
				var s10 := map.shore[a * 4 + 4] - deepest
				var s01 := map.shore[(a + n) * 4] - deepest
				var s11 := map.shore[(a + n) * 4 + 4] - deepest
				if minf(minf(s00, s10), minf(s01, s11)) < 0.0:
					_add_cut(faces, [p00, p10, p01] as Array[Vector3], [s00, s10, s01] as Array[float])
					_add_cut(faces, [p10, p11, p01] as Array[Vector3], [s10, s11, s01] as Array[float])
					continue
			faces.append_array([p00, p10, p01, p10, p11, p01])
	return faces


## The part of a triangle where `over` is above 0.
static func _add_cut(faces: PackedVector3Array, corners: Array[Vector3], over: Array[float]) -> void:
	var kept := PackedVector3Array()
	for k in 3:
		var next := (k + 1) % 3
		if over[k] >= 0.0:
			kept.append(corners[k])
		if (over[k] >= 0.0) != (over[next] >= 0.0):
			kept.append(corners[k].lerp(corners[next], over[k] / (over[k] - over[next])))
	for k in range(2, kept.size()):
		faces.append_array([kept[0], kept[k - 1], kept[k]])


## Every solid shape that never moves, as [collider, where it is in the piece, body]. Doors move, so they aren't in the way.
static func _solid_things(places: Node3D) -> Array[Array]:
	var found: Array[Array] = []
	for collider: CollisionShape3D in places.find_children("*", "CollisionShape3D", true, false):
		var body := collider.get_parent() as StaticBody3D
		if body == null or body is AnimatableBody3D or collider.shape == null or body.collision_layer & StreamedMap.GROUND_LAYER == 0:
			continue
		var at := Transform3D()
		var node: Node = collider
		while node and node != places:
			if node is Node3D:
				at = (node as Node3D).transform * at
			node = node.get_parent()
		found.append([collider, at, body])
	return found


## Triangles around a shape, for working out where people can walk.
static func _faces_of(collider: CollisionShape3D, map: StreamedMap) -> PackedVector3Array:
	var shape := collider.shape
	if shape is BoxShape3D:
		var box := BoxMesh.new()
		box.size = shape.size
		if collider.get_parent().get_meta(&"keep_off", false):   # too high to step on
			box.size.y += 1.5
			return Transform3D(Basis(), Vector3.UP * 0.75) * box.get_faces()
		return box.get_faces()
	if shape is CylinderShape3D:
		var cylinder := CylinderMesh.new()
		cylinder.top_radius = shape.radius
		cylinder.bottom_radius = shape.radius
		cylinder.height = shape.height
		cylinder.radial_segments = 6
		cylinder.rings = 0
		return cylinder.get_faces()
	for scatter in map.scatters:
		if scatter.shape == shape:
			return scatter.mesh.get_faces()
	var around := shape.get_debug_mesh().get_aabb()   # near enough
	return Transform3D(Basis().scaled(around.size), around.get_center()) * BoxMesh.new().get_faces()


## Adds a box or a lump to the far ground for each big solid thing, taking its size from its
## collision. The body's "far_color" metadata gives the colour.
static func _add_stand_ins(far: ArrayMesh, solid: Array[Array]) -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var box_faces := BoxMesh.new().get_faces()
	var ball := SphereMesh.new()
	ball.radial_segments = 5
	ball.rings = 1
	var ball_faces := ball.get_faces()
	var sizes: Dictionary[Shape3D, AABB] = {}
	var any := false
	for each in solid:
		var collider: CollisionShape3D = each[0]
		if not sizes.has(collider.shape):
			sizes[collider.shape] = collider.shape.get_debug_mesh().get_aabb()
		var box := sizes[collider.shape]
		var xf: Transform3D = each[1]
		if (box.size * xf.basis.get_scale()).length() < FAR_SMALLEST * 1.7:
			continue
		any = true
		surface.set_color((each[2] as StaticBody3D).get_meta(&"far_color", Color(0.4, 0.4, 0.4)))
		var place := xf.translated_local(box.get_center()).scaled_local(box.size)
		var faces := place * (box_faces if collider.shape is BoxShape3D else ball_faces)
		for i in range(0, faces.size(), 3):
			surface.set_normal((faces[i + 2] - faces[i]).cross(faces[i + 1] - faces[i]).normalized())
			for k in 3:
				surface.add_vertex(faces[i + k])
	if any:
		surface.index()
		surface.commit(far)
		far.surface_set_material(1, _stand_in_material())


## The far stand-ins of a piece's promoted things as a MultiMesh buffer (empty if none), instance k
## for promoted thing k, sized from its kind's shape (or mesh), coloured by far_color.
static func far_things(map: StreamedMap, at: Vector2i) -> PackedFloat32Array:
	var index := map.piece_index(at)
	var data := PackedFloat32Array()
	if map.promoted_ids.size() <= index:
		return data
	for k in map.promoted_ids[index].size():
		var record := map.promoted_record(index, k)
		var about := map.scatters[record.kind]
		var box := about.shape.get_debug_mesh().get_aabb() if about.shape else about.mesh.get_aabb()
		if about.shape:
			box.position += about.shape_at
		var t := (record.transform as Transform3D).translated_local(box.get_center()).scaled_local(box.size)
		var c := about.far_color
		data.append_array([t.basis.x.x, t.basis.y.x, t.basis.z.x, t.origin.x, t.basis.x.y, t.basis.y.y, t.basis.z.y,
				t.origin.y, t.basis.x.z, t.basis.y.z, t.basis.z.z, t.origin.z, c.r, c.g, c.b, c.a])
	return data


## A MultiMesh of lumps showing a far_things buffer.
static func far_things_mesh(data: PackedFloat32Array) -> MultiMesh:
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.use_colors = true
	many.mesh = _lump()
	@warning_ignore("integer_division")
	many.instance_count = data.size() / StreamedMap.FAR_THING_FLOATS
	many.buffer = data
	return many


## The far_things buffer with stand-in k squashed to nothing where it was (store the result: packed
## arrays held in an Array come back as copies).
static func hide_far_thing(data: PackedFloat32Array, k: int) -> PackedFloat32Array:
	var i := k * StreamedMap.FAR_THING_FLOATS
	for each in [0, 1, 2, 4, 5, 6, 8, 9, 10]:
		data[i + each] = 0.0
	return data


## Whether stand-in k of a far_things buffer is hidden.
static func is_hidden(data: PackedFloat32Array, k: int) -> bool:
	var i := k * StreamedMap.FAR_THING_FLOATS
	for each in [0, 1, 2, 4, 5, 6, 8, 9, 10]:
		if data[i + each] != 0.0:
			return false
	return true


static var _lump_mesh: Mesh

## One lump mesh (a unit ball, five sides) with the stand-in material, shared by every far_things.
static func _lump() -> Mesh:
	if _lump_mesh == null:
		var ball := SphereMesh.new()
		ball.radius = 0.5
		ball.height = 1.0
		ball.radial_segments = 5
		ball.rings = 1
		var surface := SurfaceTool.new()
		surface.create_from(ball, 0)
		var material := _stand_in_material()
		surface.set_material(material)
		_lump_mesh = surface.commit()
	return _lump_mesh


static func _stand_in_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = 1.0
	return material
