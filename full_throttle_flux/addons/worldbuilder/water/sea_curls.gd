extends Node3D
## Waves that plunge: some of the big breakers near the camera throw a lip over a hollow, and it runs along the crest until all of it is white.
##
## `find_spots` lists, once for a map, where the bed is steep enough for that (on a flat one waves spill), and how long a wave still needs from each metre before
## them. Which waves plunge follows from the spot and the wave's number alone, so it's the same each time, whoever looks. Only those near the
## camera are shown, two at most: each has a strip of mesh with the sea's own shader (water_curl.gdshader), which finds the wave's crest by itself.
## The sea under it is drawn with a steeper front, and its white water waits for the lip to land (sea_curled, sea_curl_lets in sea_waves.gdshaderinc).
##
## It's only a look: SeaWaves' heights don't know of it. `under_lip` tells what's drawn for a camera in the hollow.

const SeaWaves := preload("res://addons/worldbuilder/water/sea_waves.gd")
const SeaTiles := preload("res://addons/worldbuilder/water/sea_tiles.gd")
const WaterLook := preload("res://addons/worldbuilder/water/water_look.gd")
const CURL := preload("res://addons/worldbuilder/water/water_curl.gdshader")
const DROPS := preload("res://addons/worldbuilder/water/sea_curl_drops.gdshader")
const SPRAY := preload("res://addons/worldbuilder/water/sea_curl_spray.gdshader")

const APART_M := 80.0        ## No two spots are closer: their curls would meet.
const OUT_M := 110           ## So many metres of a wave's way are looked at before each spot.
const STEEP_M := 42.0        ## At a spot the bed gets from 3 to 7 m deep within so many metres.
const REACH_M := 150.0       ## Curls further from the camera than this aren't shown.
const HIGH_M := 2.4          ## Lower waves don't plunge where one could see it.
const BREAKS := 0.08         ## The lip is thrown when a wave is so broken (SeaWaves._breaker).
const FALLS_S := 0.95        ## CURL_FALLS in the shader.
const WIDE_M := 6.0          ## CURL_WIDE in the shader.
const BEFORE_S := 1.9        ## Its front gets steep so long before.
const COLUMNS := 56
const ROWS := 40
const DROPS_MOST := 600

var shown: bool = true

var _spots: Array[Dictionary] = []
var _plans: Dictionary[Vector2i, Dictionary] = {}    # (spot, wave) -> what was worked out for it; {} if it doesn't plunge
var _near := PackedInt32Array()
var _picked_at := Vector2.INF
var _turn: int = 0
var _now: Array[Dictionary] = [{}, {}]               # the two shown
var _strips: Array[MeshInstance3D] = []
var _materials: Array[ShaderMaterial] = []
var _drops: Array[GPUParticles3D] = []
var _moves: Array[ShaderMaterial] = []
var _seen: int = -1


func _init(spots: Array[Dictionary]) -> void:
	name = "SeaCurls"
	_spots = spots
	var mesh := _mesh()
	for k in 2:
		var material := ShaderMaterial.new()
		material.shader = CURL
		material.render_priority = WaterLook.PRIORITY[WaterLook.Kind.SEA] + 1     # after the sea, before anything else that's see-through
		_materials.append(material)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.material_override = material
		node.custom_aabb = AABB(Vector3.ONE * -60.0, Vector3.ONE * 120.0)
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		node.hide()
		add_child(node)
		_strips.append(node)
		var move := ShaderMaterial.new()
		move.shader = DROPS
		_moves.append(move)
		var drops := GPUParticles3D.new()
		drops.amount = DROPS_MOST
		drops.lifetime = 4.0
		drops.fixed_fps = 0
		drops.interpolate = false
		drops.local_coords = false
		drops.use_fixed_seed = true
		drops.transform_align = GPUParticles3D.TRANSFORM_ALIGN_DISABLED
		drops.process_material = move
		drops.draw_pass_1 = QuadMesh.new()
		(drops.draw_pass_1 as QuadMesh).size = Vector2(2.0, 2.0)
		var look := ShaderMaterial.new()
		look.shader = SPRAY
		look.set_shader_parameter(&"larger", 0.75)
		drops.material_override = look
		drops.custom_aabb = node.custom_aabb
		drops.visibility_aabb = node.custom_aabb
		drops.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		drops.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		drops.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		drops.hide()
		add_child(drops)
		_drops.append(drops)


## Everything of it that takes what the sea's material takes: the strips first, then what moves the drops.
func materials() -> Array[ShaderMaterial]:
	return _materials + _moves


func spray_looks() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	for drops in _drops:
		out.append(drops.material_override)
	return out


static func _mesh() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var points := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var custom := PackedFloat32Array()
	var indices := PackedInt32Array()
	for j in ROWS + 1:
		for i in COLUMNS + 1:
			points.append(Vector3(i, 0.0, j))
			uv.append(Vector2(float(i) / COLUMNS, float(j) / ROWS))
			uv2.append(Vector2(5.0, -20.0))
			normals.append(Vector3.UP)
			colors.append(Color(1.0, 0.0, 0.0, 0.0))
			custom.append_array([0.0, 0.0, 0.0, 0.0])
	for j in ROWS:
		for i in COLUMNS:
			var k := j * (COLUMNS + 1) + i
			indices.append_array([k, k + 1, k + COLUMNS + 1, k + 1, k + COLUMNS + 2, k + COLUMNS + 1])
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_CUSTOM0] = custom
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh


## The places along the shore where waves may plunge. Each: `line`, a point each metre from the water's edge outward, with `places` (SeaWaves.place_at) and
## `late` (how many waves' time sooner or later one comes there, the noise in sea_angle). Any thread, once for a map.
static func find_spots(map: StreamedMap, waves: SeaWaves) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var water := map.water
	for j in range(4, water.side - 4, 2):
		for i in range(4, water.side - 4, 2):
			var a := j * water.side + i
			if water.arrive[a] <= 0.0 or water.arrive[a] > 2.0:
				continue
			var at := water.corner + Vector2(i, j) * water.step
			if out.any(func(other: Dictionary) -> bool: return at.distance_squared_to(other.line[0]) < APART_M * APART_M):
				continue
			var spot := _spot(waves, at)
			if not spot.is_empty():
				out.append(spot)
	return out


static func _spot(waves: SeaWaves, from: Vector2) -> Dictionary:
	var line := PackedVector2Array()
	var places: Array[Vector4] = []
	var late := PackedFloat32Array()
	var at := from
	var three := -1
	var seven := -1
	var first := Vector2.ZERO
	for k in OUT_M:
		var place := waves.place_at(at)
		var way := Vector2(place.z, place.w)
		if way.length() < 0.6:
			return {}          # shores' waves meet there, or it's a channel's mouth
		way = way.normalized()
		if k == 10:
			first = way
		if k > 10 and way.dot(first) < 0.7:
			return {}          # too bent a coast for one crest
		line.append(at)
		places.append(place)
		late.append(0.55 * (SeaWaves.noise(at / 150.0 + Vector2(7.3, 1.9)) - 0.5))
		if three < 0 and place.x > 3.0:
			three = k
		if seven < 0 and place.x > 7.0:
			seven = k
		at -= way
	if three < 0 or seven < 0 or seven - three > STEEP_M or three > 45:
		return {}
	return {"line": line, "places": places, "late": late}


## Whether wave `number` plunges at `spot`, and how. {} if not. Nothing but the weather, the spot and the number goes into it.
func plan(waves: SeaWaves, spot: int, number: int) -> Dictionary:
	if waves.surf() < 0.2 or Hash64.channel(31, "curl", Vector2i(spot, 0), posmod(number, 1024), 0) >= waves.curls:
		return {}
	var about := _spots[spot]
	var line: PackedVector2Array = about.line
	var places: Array[Vector4] = about.places
	var high := waves._high(waves.shelter_at(line[30]))
	if high < HIGH_M * 0.8:
		return {}
	var times := PackedFloat32Array()      # when its crest is at each point, seconds after wave 0's would be at the shore
	times.resize(line.size())
	for k in line.size():
		times[k] = SeaWaves.PERIOD * (waves.crest_turn(places[k], high) - places[k].y / SeaWaves.PERIOD - about.late[k])
	for k in range(line.size() - 1, 6, -1):      # ashore, until it begins to break
		if places[k].x > 12.0:
			continue
		var size := lerpf(0.4, 1.3, SeaWaves.noise(line[k] / 75.0 + Vector2(posmod(number, 1024) * 7.31, posmod(number, 1024) * 3.17)))
		var shoal := clampf(pow(9.0 / maxf(places[k].x, 0.5), 0.25), 1.0, 1.5)
		var most := 0.78 * maxf(places[k].x, 0.0)
		if smoothstep(0.85, 1.25, high * shoal * size / (most + 0.05)) < BREAKS:
			continue
		var tall := SeaWaves._held(high * shoal * size, most)
		if tall < HIGH_M:
			return {}
		var way := Vector2(places[k].z, places[k].w).normalized()
		var half := clampf(8.5 * tall, 22.0, 34.0)
		return {"spot": spot, "number": number, "at": k, "times": times, "thrown": times[k], "tall": tall, "along": Vector2(way.y, -way.x), "half": half,
				"from": (Hash64.channel(31, "curl", Vector2i(spot, 0), posmod(number, 1024), 1) - 0.5) * half,
				"runs": lerpf(11.0, 17.0, Hash64.channel(31, "curl", Vector2i(spot, 0), posmod(number, 1024), 2))}
	return {}


## Each frame, on the main thread. `reach_m`: how far off they're still shown, 0: none.
func follow(waves: SeaWaves, tiles: SeaTiles, eye: Vector3, reach_m: float) -> void:
	var at := Vector2(eye.x, eye.z)
	if _seen != waves.changed:
		_seen = waves.changed
		_plans.clear()
		for k in 2:       # one that's under way goes on as it was
			if not _now[k].is_empty() and waves.surf() < 0.1:
				_now[k] = {}
	if at.distance_squared_to(_picked_at) > 100.0:
		_picked_at = at
		_near.clear()
		for k in _spots.size():
			if (_spots[k].line[30] as Vector2).distance_to(at) < REACH_M + 30.0:
				_near.append(k)
	if not _near.is_empty() and shown and reach_m > 0.0:
		_turn += 1
		_look_at(waves, _near[_turn % _near.size()], at, reach_m)
	for k in 2:
		var plan := _now[k]
		if not plan.is_empty():
			var since := waves.clock - _starts(plan)
			if since < -BEFORE_S - 1.0 or since > _lasts(plan) or not shown:
				_now[k] = {}
	_tell(waves, tiles)


# Whether the wave that's about to break at `spot` plunges, and if so there's a strip for it.
func _look_at(waves: SeaWaves, spot: int, at: Vector2, reach_m: float) -> void:
	var late: float = _spots[spot].late[30]
	# waves arrive about 5 s after they break: the next two to come
	var first := floori((waves.clock + (_spots[spot].places[30] as Vector4).y) / SeaWaves.PERIOD + late)
	for number in [first, first + 1]:
		var key := Vector2i(spot, number)
		if not _plans.has(key):
			if _plans.size() > 400:
				_plans.clear()
			_plans[key] = plan(waves, spot, number)
			return       # one a frame
		var found := _plans[key]
		if found.is_empty():
			continue
		var since := waves.clock - _starts(found)
		if since < -BEFORE_S - 0.6 or since > -BEFORE_S + 0.25:      # it starts from nothing, or not at all
			continue
		var place: Vector2 = _spots[spot].line[found.at]
		if place.distance_to(at) > minf(REACH_M, reach_m):
			continue
		if _now.any(func(other: Dictionary) -> bool: return not other.is_empty() and other.spot == spot and other.number == number):
			continue
		for k in 2:
			if _now[k].is_empty():
				_now[k] = found
				return


static func _starts(plan: Dictionary) -> float:
	return float(plan.thrown) + int(plan.number) * SeaWaves.PERIOD


static func _lasts(plan: Dictionary) -> float:
	return FALLS_S + 2.0 + (float(plan.half) + absf(plan.from)) / float(plan.runs)


## Where the middle of a plunging wave's crest is at `time`, at rest.
func crest_at(plan: Dictionary, time: float) -> Vector2:
	var line: PackedVector2Array = _spots[plan.spot].line
	var times: PackedFloat32Array = plan.times
	var want := time - int(plan.number) * SeaWaves.PERIOD
	var k := int(plan.at)
	while k > 0 and times[k] < want:
		k -= 1
	while k < line.size() - 1 and times[k] > want:
		k += 1
	if k == 0 or times[k] > want:
		return line[k]
	return line[k].lerp(line[k - 1], clampf((want - times[k]) / maxf(times[k - 1] - times[k], 1e-3), 0.0, 1.0))


# Like curl_at, but it stays where the lip was thrown: the spray's pattern is laid out from there.
func _starts_at(plan: Dictionary) -> Vector4:
	var at: Vector2 = _spots[plan.spot].line[plan.at]
	return Vector4(at.x, at.y, plan.along.x, plan.along.y)


func _tell(waves: SeaWaves, tiles: SeaTiles) -> void:
	var at: Array[Vector4] = [Vector4.ZERO, Vector4.ZERO]
	var about: Array[Vector4] = [Vector4.ZERO, Vector4.ZERO]
	var from := Vector2.ZERO
	for k in 2:
		var plan := _now[k]
		var node := _strips[k]
		node.visible = not plan.is_empty()
		_drops[k].visible = node.visible or _drops[k].visible and _drops[k].has_meta(&"until") and waves.clock < float(_drops[k].get_meta(&"until"))
		if plan.is_empty():
			_moves[k].set_shader_parameter(&"curl_is", Vector4.ZERO)
			continue
		var crest := crest_at(plan, waves.clock)
		at[k] = Vector4(crest.x, crest.y, plan.along.x, plan.along.y)
		about[k] = Vector4(plan.half, waves.clock - _starts(plan), plan.runs, posmod(int(plan.number), 1024))
		from[k] = plan.from
		node.global_position = Vector3(crest.x, waves.level, crest.y)
		_drops[k].global_position = node.global_position
		_drops[k].set_meta(&"until", waves.clock + 3.0)
		for to: ShaderMaterial in [_materials[k], _moves[k]]:
			to.set_shader_parameter(&"curl_at", at[k])
			to.set_shader_parameter(&"curl_is", about[k])
			to.set_shader_parameter(&"curl_from", Vector2(plan.from, 0.0))
			to.set_shader_parameter(&"sea_level", waves.level)
		(_drops[k].material_override as ShaderMaterial).set_shader_parameter(&"curl_at", _starts_at(plan))
		(_drops[k].material_override as ShaderMaterial).set_shader_parameter(&"sea_level", waves.level)
	tiles.curls = [at[0], about[0], at[1], about[1]] as Array[Vector4]
	tiles.curls_from = from


## What the sea's material needs each frame.
func push(to: ShaderMaterial, tiles: SeaTiles) -> void:
	to.set_shader_parameter(&"curl_at", tiles.curls[0])
	to.set_shader_parameter(&"curl_is", tiles.curls[1])
	to.set_shader_parameter(&"curl_at_2", tiles.curls[2])
	to.set_shader_parameter(&"curl_is_2", tiles.curls[3])
	to.set_shader_parameter(&"curl_from", tiles.curls_from)


## How much lower the drawn sea is at a place than SeaWaves says, metres: before a plunging wave's face there's air where its flatter front would be. For the
## camera (WaterUnder), not for games.
func lower_by(waves: SeaWaves, xz: Vector2) -> float:
	for plan in _now:
		if plan.is_empty():
			continue
		var off := xz - crest_at(plan, waves.clock)
		var along: float = off.dot(plan.along)
		var since: float = waves.clock - _starts(plan) - (Vector2(along - plan.from, WIDE_M).length() - WIDE_M) / plan.runs
		var steep: float = (1.0 - smoothstep(0.55, 1.0, absf(along) / plan.half)) * smoothstep(-1.7, 0.1, since) * (1.0 - smoothstep(FALLS_S + 0.2, FALLS_S + 1.8, since))
		if steep <= 0.0 or off.length() > 45.0:
			continue
		var place := waves.place_at(xz)
		var high := waves._high(waves.shelter_at(xz))
		var wave := waves._breaker(xz, place, high, SeaWaves.beat_at(waves.clock))
		var turn := TAU * (0.25 + wrapf(posmod(int(plan.number), 1024) - SeaWaves.beat_at(waves.clock).y, -512.0, 512.0))
		var ahead := (turn - wave.x) / PI
		if ahead <= 0.0 or ahead >= 1.0:
			continue
		var sharp := lerpf(2.4, 1.0, smoothstep(1.0, 6.0, place.x / (high + 0.05)))
		var drawn := turn - PI * (1.0 - pow(1.0 - ahead, 1.0 + 3.6 * steep))
		return maxf(wave.y * (pow(0.5 + 0.5 * sin(wave.x), sharp) - pow(0.5 + 0.5 * sin(drawn), sharp)), 0.0)
	return 0.0
