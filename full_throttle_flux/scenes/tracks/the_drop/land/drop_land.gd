@tool
extends Node3D
## The Drop's ground. The world builder's map is about 3 km across and a ship crosses a streamed piece in
## a second, so nothing streams: every piece is there from the start, each as a few meshes for different distances.
## The meshes are made here from the baked heights on the thread pool as the track loads: saved as meshes they
## would be over ten times the size on disk. They carry no colours or weights: drop_ground.tres takes how the ground
## looks from map-wide pictures, the same at every distance, so a change of mesh hardly shows.
##
## Look only: no collision. Ships fly on the track's own bodies, and nothing here touches the physics world.
## To change the land see tools/the_drop/make_land.py. The land beyond this map is drop_far_land.scn.

const STEPS: Array[int] = [1, 2, 4, 8]   ## Samples between a mesh's points: 2, 4, 8 and 16 m.
const NEAR_STEPS := 2     ## Pieces along the road stop at the 4 m one: coarser ones cut up through the road.
const SKIRT := 5.0        ## Edges hang down this far, so pieces at different steps show no gap.

@export var map: StreamedMap
@export var material: Material
## Where each step ends (metres to a piece's middle). The last one has no end.
@export var step_ends := PackedFloat32Array([560.0, 1100.0, 1900.0])
## The camera's default 4 km would cut the sea and the far hills off in plain view. 0 = leave it.
@export var camera_far := 34000.0

var build_ms := 0.0


func _ready() -> void:
	_build()
	set_process(camera_far > 0.0 and not Engine.is_editor_hint())


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera and camera.far < camera_far:
		camera.far = camera_far


func _build() -> void:
	if map == null:
		return
	var started := Time.get_ticks_usec()
	var count := map.pieces * map.pieces
	var made: Array[ArrayMesh] = []
	made.resize(count * STEPS.size())
	var near_road: PackedInt32Array = map.get_meta("near_road", PackedInt32Array())
	var indices: Array[PackedInt32Array] = []
	for step in STEPS:
		@warning_ignore("integer_division")
		indices.append(_indices(map.piece_cells() / step))
	var make := func(k: int) -> void:
			@warning_ignore("integer_division")
			var piece := k / STEPS.size()
			var s := k % STEPS.size()
			if s >= NEAR_STEPS and piece in near_road:
				return
			@warning_ignore("integer_division")
			made[k] = _mesh(Vector2i(piece % map.pieces, piece / map.pieces), STEPS[s], indices[s])
	if DisplayServer.get_name() == "headless":
		for k in made.size():      # the renderer that draws nothing can't take meshes from several threads
			make.call(k)
	else:
		var task := WorkerThreadPool.add_group_task(make, made.size(), -1, true, "The Drop's ground")
		WorkerThreadPool.wait_for_group_task_completion(task)
	for piece in count:
		@warning_ignore("integer_division")
		var middle := map.piece_rect(Vector2i(piece % map.pieces, piece / map.pieces)).get_center()
		var box := made[piece * STEPS.size()].get_aabb().grow(2.0)
		var steps := NEAR_STEPS if piece in near_road else STEPS.size()
		for s in steps:
			var look := MeshInstance3D.new()
			look.name = "Ground_%d_%d" % [piece, STEPS[s] * roundi(map.cell)]
			look.mesh = made[piece * STEPS.size() + s]
			look.material_override = material
			look.position = Vector3(middle.x, 0.0, middle.y)
			look.custom_aabb = box      # the same for every step: ranges are measured to the box's middle
			look.visibility_range_begin = step_ends[s - 1] if s > 0 else 0.0
			look.visibility_range_end = step_ends[s] if s < steps - 1 else 0.0
			look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			add_child(look, false, Node.INTERNAL_MODE_DISABLED)
	build_ms = (Time.get_ticks_usec() - started) / 1000.0
	print("DropLand: %d pieces x %d steps in %.0f ms" % [count, STEPS.size(), build_ms])


## A piece's ground from every `step`th height, centred on the piece, with a skirt round it.
func _mesh(at: Vector2i, step: int, indices: PackedInt32Array) -> ArrayMesh:
	var n := map.samples()
	@warning_ignore("integer_division")
	var side := map.piece_cells() / step + 1
	var start := at * map.piece_cells()
	var spacing := map.cell * step
	var half := map.piece_size * 0.5
	var h := map.heights
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	vertices.resize(side * side + 4 * (side - 1))
	normals.resize(vertices.size())
	var k := 0
	for j in side:
		var gj := start.y + j * step
		var row := gj * n
		var up := maxi(gj - step, 0) * n
		var down := mini(gj + step, n - 1) * n
		for i in side:
			var gi := start.x + i * step
			vertices[k] = Vector3(i * spacing - half, h[row + gi], j * spacing - half)
			normals[k] = Vector3(h[row + maxi(gi - step, 0)] - h[row + mini(gi + step, n - 1)], 2.0 * spacing, h[up + gi] - h[down + gi]).normalized()
			k += 1
	for v in _rim(side):
		vertices[k] = vertices[v] + Vector3.DOWN * SKIRT
		normals[k] = normals[v]
		k += 1
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals      # for the shadows' bias; the look's normal comes from the picture
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## The points once round a piece's edge, clockwise seen from above.
static func _rim(side: int) -> PackedInt32Array:
	var edge := PackedInt32Array()
	for i in side - 1:
		edge.append(i)
	for j in side - 1:
		edge.append(j * side + side - 1)
	for i in side - 1:
		edge.append(side * side - 1 - i)
	for j in side - 1:
		edge.append((side - 1 - j) * side)
	return edge


static func _indices(cells: int) -> PackedInt32Array:
	var side := cells + 1
	var out := PackedInt32Array()
	for j in cells:
		for i in cells:
			var a := j * side + i
			var b := a + side
			out.append_array([a, a + 1, b, a + 1, b + 1, b])
	var edge := _rim(side)
	var first := side * side
	for e in edge.size():
		var f := (e + 1) % edge.size()
		out.append_array([edge[e], first + e, edge[f], edge[f], first + e, first + f])
	return out
