extends Node3D
## Draws a map's water (WorldStreamer adds one for a map that has any). The meshes (WaterSurfaces) are made once
## for the whole map on a thread of its own, and added a piece a frame. They stay, near and far: there's nothing to swap
## when a piece loads. Only the sea moves, with the camera.

const WaterSurfaces := preload("res://addons/worldbuilder/water/water_surfaces.gd")
const WaterLook := preload("res://addons/worldbuilder/water/water_look.gd")
const WaterUnder := preload("res://addons/worldbuilder/water/water_under.gd")
const SeaTiles := preload("res://addons/worldbuilder/water/sea_tiles.gd")
const SeaSpray := preload("res://addons/worldbuilder/water/sea_spray.gd")
const SeaCurls := preload("res://addons/worldbuilder/water/sea_curls.gd")
const SeaBursts := preload("res://addons/worldbuilder/water/sea_bursts.gd")

const FULL_SUN := 2.0     ## The sun's energy from which a shallow bed gets all the light the shader can gather.
const BED_UNSEEN_M := 20.0   ## Where the seabed past the map's edge is all deeper than this, nothing of it shows from above, so it isn't drawn then.
const DULL := 0.8         ## Below this share of the sky's light the sun throws no shadow on the sea that one could see.

## A piece's water was added on the main thread. For measuring.
signal stepped(what: String, took_ms: float)

var map: StreamedMap
var look: WaterLook
var sea: MeshInstance3D
var under: WaterUnder      ## The view from below. `under.depth`: how far under water the camera is.
## The sun, if the host gives one: it draws moving light on shallow beds. Without it there's none.
var sun: DirectionalLight3D
var sea_moves: bool = true   ## The sea's clock runs. Off: it stands at `look.sea.clock`, which can then be set by hand.
## Spray isn't drawn further away than this; 0: none (QualityPreset.water_spray_m).
var spray_m: float = 120.0:
	set(v):
		spray_m = v
		for node: GPUParticles3D in _sprays:
			_set_spray(node)
var tiles: SeaTiles         ## Draws the sea's waves and foam into pictures each frame, once the sea is there.
var spray: SeaSpray         ## Off the sea's breaking crests; the falls have theirs in `_sprays`.
var bursts: SeaBursts       ## Where waves beat on rocks.
var curls: SeaCurls         ## Waves that plunge.
var made_ms: float = 0.0    ## What the thread took for all of it.

var _thread: Thread
var _lock := Mutex.new()
var _made: Array[Node3D] = []   # behind the lock, until they're added
var _mists: Array[Array] = []   # [piece, what WaterSurfaces.mists says], still to add. Main thread only
var _steep: PackedVector4Array   # SeaBursts.find_steep
var _spots: Array[Dictionary] = []   # SeaCurls.find_spots
var _first_mist: GPUParticles3D   # out of sight; keeps what all spray shares alive
var _sprays: Array[GPUParticles3D] = []
var _ramps: Array[Texture2D] = []   # shared by all spray
var _waves: WaterLook.SeaWaves  # behind the lock
var _tiles: SeaTiles            # behind the lock
var _land: Image                # behind the lock
var _wet_ready: bool = false    # behind the lock
var _bed: Node3D                # the seabed past the map's edge, if it's too deep to be seen from above
var _done: bool = false         # behind the lock
var _stop: bool = false
var _light := Vector4.ZERO      # what the materials were told of the sun, with the next two
var _shine := Vector3.ZERO
var _haze := Vector4.ZERO


func _init(of: StreamedMap) -> void:
	name = "Water"
	map = of


func _ready() -> void:
	look = map.water_look()
	look.wet.join(map.ground_material)
	for about: Scatter in map.scatters:
		for i in about.mesh.get_surface_count() if about.mesh else 0:
			look.wet.join(about.mesh.surface_get_material(i))
	under = WaterUnder.new()
	add_child(under)
	if WorldStreamer.can_use_threads():
		# The first spray costs about 10 ms (its movement is a shader too): now, while the map starts, not on the way
		_first_mist = _mist({"at": Vector3(0.0, -10000.0, 0.0), "way": Vector2.DOWN, "width": 2.0, "drop": 2.0, "much": 1.0})
		add_child(_first_mist)
	if WorldStreamer.can_use_threads():
		_thread = Thread.new()
		_thread.start(_make, Thread.PRIORITY_LOW)
	else:
		_make()


func _exit_tree() -> void:
	_stop = true
	if _thread:
		_thread.wait_to_finish()
		_thread = null
	_wet_ready = false
	look.wet.free_all()
	for each in _made:
		each.free()
	_made.clear()
	if tiles:
		tiles.free_all(([look.materials[WaterLook.Kind.SEA], spray.move] as Array[ShaderMaterial]) + curls.materials())
		tiles = null


## Whether everything has been made and added.
func is_complete() -> bool:
	_lock.lock()
	var complete := _done and _made.is_empty() and _mists.is_empty()
	_lock.unlock()
	return complete


## How high the sea is at a place now, as it's drawn near the camera. NAN without a sea, or before it's there.
func sea_height(xz: Vector2) -> float:
	return look.sea.height_at(xz) if look and look.sea else NAN


func _process(delta: float) -> void:
	if look.sea:
		if sea_moves:
			look.sea.clock += delta
		look.sea.push_time(look.materials[WaterLook.Kind.SEA])
		var eye := get_viewport().get_camera_3d()
		if tiles and eye and is_visible_in_tree():
			var at := eye.get_global_transform_interpolated().origin
			var first := not tiles.ready
			if tiles.ready:
				curls.follow(look.sea, tiles, at, SeaCurls.REACH_M * clampf(spray_m / 80.0, 0.0, 1.0))
				curls.push(look.materials[WaterLook.Kind.SEA], tiles)
			tiles.update(look.sea, Vector2(at.x, at.z))
			tiles.push(look.materials[WaterLook.Kind.SEA])
			if first and tiles.ready:
				tiles.give(look.materials[WaterLook.Kind.SEA])
				tiles.give(spray.move)
				for material in curls.materials():
					tiles.give(material)
			if tiles.ready:
				spray.follow(look.sea, tiles, at, spray_m, sea_moves)
				bursts.follow(look.sea, at, spray_m, sea_moves)
				for material in curls.materials():
					look.sea.push_time(material)
					tiles.push(material)
				if sea_moves:
					bursts.splash(look.sea, look.wet)
		if look.ground:
			look.ground.set_shader_parameter(&"sea_beat", WaterLook.SeaWaves.beat_at(look.sea.clock))
	_lock.lock()
	var wets := _wet_ready
	_lock.unlock()
	if wets and is_visible_in_tree() and get_viewport().get_camera_3d() and (look.sea or is_nan(WaterSurfaces.sea_level(map))):
		# it dries by the sea's clock, so it stops and goes on with it
		look.wet.update(look.sea, get_viewport().get_camera_3d().get_global_transform_interpolated().origin, delta if sea_moves else 0.0)
	_lock.lock()
	var waves := _waves
	var next: Node3D = null if _made.is_empty() else _made.pop_front()
	_waves = null
	if _tiles:
		tiles = _tiles
		_tiles = null
		spray = SeaSpray.new()
		bursts = SeaBursts.new(_steep)
		curls = SeaCurls.new(_spots)
		add_child(curls)
		for material in curls.materials().slice(0, 2):
			look.add_like_sea(material)
		look.sea_too.append_array(curls.materials().slice(2))
		for material in curls.spray_looks():
			material.set_shader_parameter(&"ripple_tex", look.materials[WaterLook.Kind.SEA].get_shader_parameter(&"ripple_tex"))
		for each: GPUParticles3D in [spray, bursts]:
			(each.material_override as ShaderMaterial).set_shader_parameter(&"ripple_tex", look.materials[WaterLook.Kind.SEA].get_shader_parameter(&"ripple_tex"))
			add_child(each)
			look.sea_too.append(each.process_material)
		_shine = -Vector3.ONE    # so that it's told of the light below
	var land := _land
	_land = null
	_lock.unlock()
	if land:
		look.set_land(ImageTexture.create_from_image(land), map.corner(), map.size())
	if next:
		var started := Time.get_ticks_usec()
		if waves:
			look.set_sea(waves, map.corner(), map.size())
		if next.name == &"Sea":
			sea = next
		elif next.name == &"Seabed" and float(next.get_meta(&"depth")) > BED_UNSEEN_M:
			_bed = next
		add_child(next)
		for each: Dictionary in next.get_meta(&"mists", []):
			_mists.append([next, each])
		stepped.emit("add " + next.name, (Time.get_ticks_usec() - started) / 1000.0)
	elif not _mists.is_empty():
		var started := Time.get_ticks_usec()
		var each: Array = _mists.pop_back()
		var spray := _mist(each[1])
		_sprays.append(spray)
		each[0].add_child(spray)
		stepped.emit("add Mist", (Time.get_ticks_usec() - started) / 1000.0)
	var light := Vector4.ZERO
	if is_instance_valid(sun) and sun.is_visible_in_tree():
		var toward := sun.global_basis.z
		light = Vector4(toward.x, toward.y, toward.z, clampf(sun.light_energy * sun.light_color.get_luminance() / FULL_SUN, 0.0, 1.0)
				* smoothstep(0.05, 0.35, toward.y))
	if not light.is_equal_approx(_light):
		_light = light
		look.set_sun(Vector3(light.x, light.y, light.z), light.w)
	if is_instance_valid(sun):
		var color := sun.light_color.srgb_to_linear() * sun.light_energy
		var shine := Vector3(color.r, color.g, color.b)
		var haze := Vector4.ZERO
		var world := get_world_3d().environment
		if world and world.fog_enabled:
			var fog := world.fog_light_color.srgb_to_linear() * world.fog_light_energy
			haze = Vector4(fog.r, fog.g, fog.b, world.fog_density)
		if world:
			look.dull = sun.light_energy < DULL * world.ambient_light_energy * (1.1 if look.dull else 1.0)
			var dark := 1.0 - smoothstep(DULL, 2.0 * DULL, sun.light_energy / maxf(world.ambient_light_energy, 0.01))
			look.wet.sky = Vector3(haze.x, haze.y, haze.z) * dark
		if not shine.is_equal_approx(_shine) or not haze.is_equal_approx(_haze):
			_shine = shine
			_haze = haze
			look.set_all(&"land_light", shine)
			look.set_all(&"land_haze", haze)
			for to: ShaderMaterial in [spray.material_override, bursts.material_override] + curls.spray_looks() if spray else []:
				to.set_shader_parameter(&"land_light", shine)
				to.set_shader_parameter(&"land_haze", haze)
	var camera := get_viewport().get_camera_3d()
	if camera:
		var eye := camera.get_global_transform_interpolated().origin
		under.follow(map, look, eye, curls.lower_by(look.sea, Vector2(eye.x, eye.z)) if curls and look.sea else 0.0)
		look.materials[WaterLook.Kind.SEA].set_shader_parameter(&"eye_under", under.depth > -1.0)
	if _bed and camera:
		_bed.visible = under.depth > -2.0
	if sea:
		if camera:
			var at := (Vector2(camera.global_position.x, camera.global_position.z) / WaterSurfaces.SEA_STEP).round() * WaterSurfaces.SEA_STEP
			sea.position = Vector3(at.x, sea.position.y, at.y)


func _make() -> void:
	var started := Time.get_ticks_usec()
	var level := WaterSurfaces.sea_level(map)
	if not is_nan(level):
		var bed := _drawn("Seabed", WaterSurfaces.seabed_mesh(map), _bed_material())
		bed.set_meta(&"depth", level - bed.mesh.get_aabb().end.y)
		_add(bed)
		var parts := WaterSurfaces.sea_parts()
		var node := _sea_part("Sea", parts[0])
		node.sorting_offset = -1e6       # drawn first, so that the waves in front hide those behind before their pixels are worked out
		node.position.y = level
		for k in range(1, parts.size()):
			node.add_child(_sea_part("Sea_%d" % k, parts[k]))
		var waves := map.sea_waves()
		waves.make_textures()    # here, because sending the larger one takes 1.5 ms
		var pictures := SeaTiles.new()
		var can_draw := pictures.prepare()
		var steep := SeaBursts.find_steep(map, waves) if can_draw else PackedVector4Array()
		var spots: Array[Dictionary] = SeaCurls.find_spots(map, waves) if can_draw else ([] as Array[Dictionary])
		_lock.lock()
		_waves = waves
		_tiles = pictures if can_draw else null
		_steep = steep
		_spots = spots
		_lock.unlock()
		_add(node)
	var can_wet := look.wet.prepare(map)
	_lock.lock()
	_wet_ready = can_wet
	_lock.unlock()
	var land := WaterSurfaces.land_picture(map)
	_lock.lock()
	_land = land
	_lock.unlock()
	var rows := WaterSurfaces.channel_rows(map)
	for z in map.pieces:
		for x in map.pieces:
			if _stop:
				return
			var root := piece_water(Vector2i(x, z), rows)
			if root:
				root.set_meta(&"mists", WaterSurfaces.mists(map, Vector2i(x, z)))
				_add(root)
	made_ms = (Time.get_ticks_usec() - started) / 1000.0
	_lock.lock()
	_done = true
	_lock.unlock()


func _add(node: Node3D) -> void:
	_lock.lock()
	_made.append(node)
	_lock.unlock()


## The standing water and channels of one piece, or null where there are none.
func piece_water(at: Vector2i, rows: Array[Array]) -> Node3D:
	var root := Node3D.new()
	root.name = "Water_%d_%d" % [at.x, at.y]
	var middle := map.piece_rect(at).get_center()
	root.position = Vector3(middle.x, 0.0, middle.y)
	var standing := WaterSurfaces.piece_standing(map, at)
	for n in standing:
		root.add_child(_drawn("Standing_%d" % n, standing[n], look.standing_for(map.water.bodies[n])))
	var channels := WaterSurfaces.piece_channels(map, at, rows)
	if channels:
		var node := _drawn("Channels", channels, null)
		var surface := 0
		for part: Array in [[&"ribbons", WaterLook.Kind.RIBBON], [&"joins", WaterLook.Kind.JOIN], [&"falls", WaterLook.Kind.FALL]]:
			if channels.get_meta(part[0]):
				channels.surface_set_material(surface, look.materials[part[1]])
				surface += 1
		root.add_child(node)
	if root.get_child_count() == 0:
		root.free()
		return null
	return root


## Spray over a fall's foot. The graphics card moves it, and only while it's on the screen and within spray_m. Made on the
## main thread: its ramp textures aren't safe to make on another.
func _mist(about: Dictionary) -> GPUParticles3D:
	var drop: float = about.drop
	var node := GPUParticles3D.new()
	node.name = "Mist"
	node.position = about.at + Vector3(0.0, 0.25, 0.0)
	node.rotation.y = atan2(about.way.x, about.way.y)    # +Z is downstream
	node.amount = clampi(roundi(float(about.width) * drop * 1.1), 8, 40)
	node.lifetime = 2.6
	node.preprocess = 2.6
	node.randomness = 0.6
	node.fixed_fps = 30
	node.local_coords = false
	node.use_fixed_seed = true
	var move := ParticleProcessMaterial.new()
	move.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	move.emission_box_extents = Vector3(float(about.width) * 0.42, 0.15, 0.5)
	move.direction = Vector3(0.0, 0.8, 1.0)
	move.spread = 35.0
	move.initial_velocity_min = 0.3
	move.initial_velocity_max = 0.45 + 0.22 * drop
	move.gravity = Vector3(0.0, -0.12, 0.0)
	move.damping_min = 0.1
	move.damping_max = 0.4
	move.angle_min = -180.0
	move.angle_max = 180.0
	move.scale_min = 1.1 + 0.25 * drop
	move.scale_max = 1.6 + 0.55 * drop
	if _ramps.is_empty():
		var grow := CurveTexture.new()
		grow.curve = Curve.new()
		grow.curve.add_point(Vector2(0.0, 0.5))
		grow.curve.add_point(Vector2(1.0, 1.0))
		var fade := GradientTexture1D.new()
		fade.gradient = Gradient.new()
		fade.gradient.offsets = PackedFloat32Array([0.0, 0.18, 1.0])
		fade.gradient.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
		var place := GradientTexture1D.new()    # each puff another part of the pattern
		place.gradient = Gradient.new()
		place.gradient.colors = PackedColorArray([Color(0, 0, 1), Color(1, 1, 1)])
		_ramps = [grow, fade, place]
	move.scale_curve = _ramps[0]
	move.color_ramp = _ramps[1]
	move.color_initial_ramp = _ramps[2]
	node.process_material = move
	node.draw_pass_1 = QuadMesh.new()
	node.material_override = look.mist
	node.visibility_aabb = AABB(Vector3(-about.width * 0.7, -0.5, -2.0), Vector3(about.width * 1.4, drop + 2.0, 7.0))
	_set_spray(node)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	return node


func _set_spray(node: GPUParticles3D) -> void:
	node.visible = spray_m > 0.0
	node.visibility_range_end = spray_m
	node.visibility_range_end_margin = spray_m * 0.1


static func _drawn(called: String, mesh: Mesh, material: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = called
	node.mesh = mesh
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	return node


func _sea_part(called: String, mesh: Mesh) -> MeshInstance3D:
	var node := _drawn(called, mesh, look.materials[WaterLook.Kind.SEA])
	# The highest waves of a storm, up and down, and how far they move water sideways. That has to stay well under the innermost ring's half width, or
	# what's behind the camera would always be in sight.
	node.custom_aabb = mesh.get_aabb().grow(16.0).expand(mesh.get_aabb().get_center() + Vector3(0.0, 36.0, 0.0)).expand(mesh.get_aabb().get_center() - Vector3(0.0, 36.0, 0.0))
	return node


static func _bed_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = 1.0
	material.metallic_specular = 0.2
	return material
