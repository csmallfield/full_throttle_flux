class_name ShipStage
extends SubViewportContainer
## A slowly turning ship on a see-through background, for ship select. Uses the
## model from the ship's own scene, so it always matches what you race.

const TURN_SPEED := 0.35       # radians per second
const START_ANGLE := -2.45     # front three-quarter view

var _view: SubViewport
var _turntable: Node3D
var _camera: Camera3D


func _init() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view = SubViewport.new()
	_view.own_world_3d = true
	_view.transparent_bg = true
	_view.msaa_3d = Viewport.MSAA_4X
	add_child(_view)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.82, 0.95)
	env.ambient_light_energy = 0.45
	env.sky = Sky.new()
	env.sky.sky_material = ProceduralSkyMaterial.new()
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	var world := WorldEnvironment.new()
	world.environment = env
	_view.add_child(world)
	PictureOutput.adapt(world)
	_view.use_hdr_2d = PictureOutput.hdr
	PictureOutput.hdr_changed.connect(func() -> void: _view.use_hdr_2d = PictureOutput.hdr)
	_add_light(Vector3(-48, 150, 0), 1.6, Color.WHITE)
	_add_light(Vector3(-15, -40, 0), 0.8, Color(1, 0.75, 0.85))
	_camera = Camera3D.new()
	_camera.fov = 24
	_view.add_child(_camera)
	_turntable = Node3D.new()
	_turntable.rotation.y = START_ANGLE
	_view.add_child(_turntable)


func _add_light(angles: Vector3, energy: float, c: Color) -> void:
	var l := DirectionalLight3D.new()
	l.rotation_degrees = angles
	l.light_energy = energy
	l.light_color = c
	_view.add_child(l)


func _process(delta: float) -> void:
	if Settings.get_value("look/motion"):
		_turntable.rotation.y = wrapf(_turntable.rotation.y + TURN_SPEED * delta, -PI, PI)


func show_ship(profile: ShipProfile) -> void:
	for c in _turntable.get_children():
		_turntable.remove_child(c)
		c.queue_free()
	if profile.ship_scene == null:
		return
	# Only the model: the rest of the scene is physics, sound and effects, and
	# never enters the tree, so none of it starts.
	var ship := profile.ship_scene.instantiate()
	var model := ship.get_node_or_null("ShipMesh") as Node3D
	if model:
		ship.remove_child(model)
		_strip_owner(model)
		_turntable.add_child(model)
		var box := _bounds(model, Transform3D.IDENTITY)
		model.position -= box.get_center()
		var reach := box.size.length()
		_camera.look_at_from_position(Vector3(0, 0.36, 1).normalized() * reach * 1.85, Vector3.ZERO)
	ship.free()


## The parts point at the ship scene as their owner, which is about to go.
func _strip_owner(n: Node) -> void:
	n.owner = null
	for c in n.get_children():
		if c.owner and not n.is_ancestor_of(c.owner) and c.owner != n:
			_strip_owner(c)


func _bounds(n: Node, xf: Transform3D) -> AABB:
	var out := AABB()
	if n is Node3D:
		if not n.visible:
			return out
		xf = xf * n.transform
	if n is MeshInstance3D and n.mesh:
		out = xf * n.get_aabb()
	for c in n.get_children():
		var b := _bounds(c, xf)
		if b.has_surface():
			out = out.merge(b) if out.has_surface() else b
	return out
