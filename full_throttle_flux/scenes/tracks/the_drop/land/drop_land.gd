@tool
extends Node3D
## The Drop's ground. The world builder's map is about 3 km across and a ship crosses a streamed piece in
## a second, so nothing streams: every piece is there from the start, each as a few meshes for different distances.
## The meshes are made here from the baked map (heights and layer weights) on the thread pool as the track loads:
## saved as meshes they would be over ten times the size on disk.
##
## Look only: no collision. Ships fly on the track's own bodies, and nothing here touches the physics world.
## To change the land see tools/the_drop/make_land.py.

const STEPS: Array[int] = [1, 2, 4, 8]   ## Samples between a mesh's points: 2, 4, 8 and 16 m.
const NEAR_STEPS := 2     ## Pieces along the road stop at the 4 m one: coarser ones cut up through the road.

@export var map: StreamedMap
@export var far_land: Mesh
## Where each step ends (metres to a piece's middle). The last one has no end.
@export var step_ends := PackedFloat32Array([420.0, 850.0, 1600.0])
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
	map.use_far_textures(true)
	# steps past the first show the map-wide colour and normal textures, so a change of step doesn't show
	var count := map.pieces * map.pieces
	var made: Array[ArrayMesh] = []
	made.resize(count * STEPS.size())
	var near_road: PackedInt32Array = map.get_meta("near_road", PackedInt32Array())
	var make := func(k: int) -> void:
			@warning_ignore("integer_division")
			var piece := k / STEPS.size()
			if k % STEPS.size() >= NEAR_STEPS and piece in near_road:
				return
			@warning_ignore("integer_division")
			made[k] = map.ground_mesh(Vector2i(piece % map.pieces, piece / map.pieces), STEPS[k % STEPS.size()])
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
			look.material_override = map.ground_material if s == 0 else map.far_material
			look.position = Vector3(middle.x, 0.0, middle.y)
			look.custom_aabb = box      # the same for every step: ranges are measured to the box's middle
			look.visibility_range_begin = step_ends[s - 1] if s > 0 else 0.0
			look.visibility_range_end = step_ends[s] if s < steps - 1 else 0.0
			look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			add_child(look, false, Node.INTERNAL_MODE_DISABLED)
	if far_land:
		var far := MeshInstance3D.new()
		far.name = "FarLand"
		far.mesh = far_land
		far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		far.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		add_child(far)
	build_ms = (Time.get_ticks_usec() - started) / 1000.0
	print("DropLand: %d pieces x %d steps in %.0f ms" % [count, STEPS.size(), build_ms])
