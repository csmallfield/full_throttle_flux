extends SceneTree
## Step 3 of The Drop's forest and rocks, the last one: works out which of them can be seen at all, in which version, and writes what
## the game draws.
##
##   FTF_SHADOWS=1 godot --path . --resolution 640x360 -s res://tools/the_drop/forest/see_forest.gd [-- cameras.tres ...]
##
## Needs a window, about 10 minutes. Run it again after baking the cameras after the finish anew (track_camera_baker.gd): it looks from
## their places too, and from those in the files named.
##
## In:  drop_forest_places.res (bake_forest.gd) and the finished level: land, supports, tower and dressing hide things too.
## Out: drop_forest_drawn.res (DropForestDrawn), and the counts in see_report.json.
##
## Every tree and rock is drawn in a colour that is its number, everything else in black, in four pictures of 90 degrees all round, as
## sharp as a 4K screen. That is done from every 2 m of the lap, from 7 places over the road where the player's cameras can be, and from the
## higher ones of the cameras after the finish; once as on High and once as on Low, where the versions change nearer. A version of a tree
## that leaves no pixel in any of them isn't drawn in the game.
## The same from the sun, for what casts shadows: a tree that stands wholly in the shadow of others adds nothing to it.

const OUT := "res://scenes/tracks/the_drop/assets/forest/drop_forest_drawn.res"
const REPORT := "res://tools/the_drop/forest/see_report.json"
const SHARED := "res://scenes/tracks/the_drop/assets/forest/shared/"
const SIZE := 2560
const SUN_SIZE := 2048
const SUN_M := 256.0
## A caster that the sun sees less than this much of (square metres) is left out. Crowns are 5 to 90.
const SUN_LEAST := 0.35
const NUMBERS := 1 << 20
const TREE_REACH := 275.0      ## from the middle of the road: further off, no tree shows a version from close by (210 m, 25 of cross-fade and 16 beside the middle)
const NEAR_SHADOW := 275.0
## Most trees or rocks in a square for each look (the shadows after them), always a power of two; widest square, metres.
var most_trees := [[8, 16, 16, 2048], [16, 128]]
var widest_trees := [[64.0, 96.0, 128.0, 1200.0], [64.0, 256.0]]
var most_rocks := [[16, 128], [64]]
var widest_rocks := [[96.0, 384.0], [192.0]]
const LEAST := 8
## Across the road and up from its middle, metres. The race camera flies about 8 m up, and up to 15 m beside the middle.
const RACE_AT := [[0.0, 8.0], [-15.0, 6.5], [15.0, 6.5], [0.0, 2.6], [-8.0, 9.5], [8.0, 9.5], [0.0, 12.0]]
const FILM_AT := [[0.0, 20.0], [-22.0, 12.0], [22.0, 12.0], [0.0, 34.0], [-28.0, 26.0], [28.0, 26.0]]

var rd: RenderingDevice
var forest: DropForest
var map: DropForestMap
var _first := PackedInt32Array()                 ## the number of each kind's first
var _sorts: Array[PackedByteArray] = []
var _rows: Array
var _vps: Array[SubViewport] = []
var _cams: Array[Camera3D] = []
var _sets: Array[RID] = []
var _pipes: Array[RID] = []
var _bufs: Array[RID] = []


func _initialize() -> void:
	await process_frame
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	rd = RenderingServer.get_rendering_device()
	map = load(DropForest.PLACES)
	var total := 0
	for k in map.kinds.size():
		_first.append(total)
		total += map.count(k)
		_sorts.append(_sorts_of(k))
	_rows = (JSON.parse_string(FileAccess.get_file_as_string("res://tools/the_drop/track_samples.json")) as Dictionary).rows
	var near := _near_road()
	# everything in every look, with its number in its data
	var all: Array[PackedByteArray] = []
	for k in map.kinds.size():
		var mask := PackedByteArray()
		mask.resize(map.count(k))
		for i in mask.size():
			mask[i] = (1 | 2 | 4 | 8 if near[k][i] else 8) if k < map.tree_kinds else 3
		all.append(mask)
	var track: Node3D = load("res://scenes/tracks/test_circuit_7_live.tscn").instantiate()
	forest = track.find_child("Forest", true, false)
	forest.drawn = _make(all, [], all, true)
	for file: String in ["td_forest_tree", "td_forest_far", "td_forest_shadow"]:
		_number_it(SHARED + file + ".gdshader", "world[3].xyz == vec3(0.0) ? 0.0 : own.w")
	_number_it("res://scenes/tracks/the_drop/assets/rocks/td_rock.gdshader", "its.w")
	root.add_child(track)
	await process_frame
	_blacken(track)
	for each in forest._drawn:
		RenderingServer.instance_set_visible(each[0], int(each[2]) >= 0)
	_raise_cameras()
	for i in 30:
		await process_frame
	_raise_counters()

	var seen: Array[PackedByteArray] = []
	for places: PackedVector3Array in [_along(RACE_AT, 1) + _over_the_start(), _along(FILM_AT, 2) + _film_places()]:
		for versions: float in [1.0, forest.low_versions]:
			forest._versions = versions
			forest._set_ranges()
			for at in places:
				for i in 4:
					_cams[i].global_transform = Transform3D(Basis(Vector3.UP, i * PI / 2), at)
				await RenderingServer.frame_post_draw
				_count(1)
			print("SEEN from %d places" % places.size())
		seen.append(_take())
	# the sun's own view
	forest._versions = 1.0
	var sun: DirectionalLight3D = track.find_child("Sun", true, false)
	var casts := await _from_the_sun(sun.global_basis, near)

	var race: Array[PackedByteArray] = []
	var film: Array[PackedByteArray] = []
	for k in map.kinds.size():
		var a := PackedByteArray()
		var b := PackedByteArray()
		a.resize(map.count(k))
		b.resize(map.count(k))
		for i in a.size():
			for look in map.kinds[k].looks.size():
				var n := (_first[k] + i) * 4 + look
				if seen[0][n]:
					a[i] |= 1 << look
				elif seen[1][n]:
					b[i] |= 1 << look
		race.append(a)
		film.append(b)
	var out := _make(race, film, casts, false)
	out.made_from = DropForestDrawn.hash_of(map)
	var err := ResourceSaver.save(out, OUT, ResourceSaver.FLAG_COMPRESS)
	_report(race, film, casts, out)
	print("FOREST DRAWN: saved %s, %.1f MB" % [error_string(err), FileAccess.get_file_as_bytes(OUT).size() / 1048576.0])
	quit()


## Near, deep or far of each (DropForestMap), by its place in the buffer.
func _sorts_of(k: int) -> PackedByteArray:
	var sorts := PackedByteArray()
	sorts.resize(map.count(k))
	for s in range(0, map.large[k].size(), 4):
		var first := map.large[k][s]
		for i in map.large[k][s + 1]:
			sorts[first + i] = DropForestMap.NEAR if i < map.large[k][s + 2] else DropForestMap.DEEP if i < map.large[k][s + 2] + map.large[k][s + 3] else DropForestMap.FAR
	return sorts


func _near_road() -> Array[PackedByteArray]:
	var grid: Dictionary[Vector2i, PackedVector2Array] = {}
	for r: Array in _rows.slice(0, _rows.size(), 4):
		var key := Vector2i(floori(r[1] / TREE_REACH), floori(r[3] / TREE_REACH))
		if not grid.has(key):
			grid[key] = PackedVector2Array()
		grid[key].append(Vector2(r[1], r[3]))
	var out: Array[PackedByteArray] = []
	for k in map.kinds.size():
		var near := PackedByteArray()
		near.resize(map.count(k))
		for i in near.size():
			var p := Vector2(map.buffers[k][i * 16 + 3], map.buffers[k][i * 16 + 11])
			var key := Vector2i((p / TREE_REACH).floor())
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					if near[i] == 0:
						for c in grid.get(key + Vector2i(dx, dz), PackedVector2Array()):
							if c.distance_squared_to(p) < TREE_REACH * TREE_REACH:
								near[i] = 1
								break
		out.append(near)
	return out


# --- the squares ------------------------------------------------------------------------------------------------------------

## race, film: for each kind, which looks of each are drawn, a bit a look. casts: a bit a shadow, or with `numbers` all of them.
func _make(race: Array[PackedByteArray], film: Array[PackedByteArray], casts: Array[PackedByteArray], numbers: bool) -> DropForestDrawn:
	var out := DropForestDrawn.new()
	out.kinds = map.kinds
	out.tree_kinds = map.tree_kinds
	var texels := PackedFloat32Array()
	for k in map.kinds.size():
		var is_tree := k < map.tree_kinds
		var tree := map.kinds[k]
		for i in map.count(k):
			if race[k][i] or (not film.is_empty() and film[k][i]):
				if is_tree:
					out.trees += 1
				else:
					out.rocks += 1
		for set_ in 2:
			if set_ == 1 and film.is_empty():
				continue
			for look in tree.looks.size():
				for no_start in 2:      # a rock further from the road than any camera comes has only the last look, from wherever it is seen
					var list := PackedInt32Array()
					for i in map.count(k):
						var far_rock := int(not is_tree and look == tree.looks.size() - 1 and _sorts[k][i] == DropForestMap.FAR)
						if (race if set_ == 0 else film)[k][i] & (1 << look) and far_rock == no_start:
							if not is_tree and look == 0 and _sorts[k][i] == DropForestMap.FAR:
								continue
							list.append(i)
					_square_up(out, texels, k, look, set_, no_start, list, numbers)
		for s in tree.shadows.size():
			var list := PackedInt32Array()
			for i in map.count(k):
				if numbers or casts[k][i] & (1 << s):
					list.append(i)
			_square_up(out, texels, k, -1 - s, DropForestDrawn.RACE, 0, list, numbers)
	@warning_ignore("integer_division")
	var high := ceili(texels.size() / 4.0 / DropForestDrawn.WIDE)
	texels.resize(high * DropForestDrawn.WIDE * 4)
	out.places = Image.create_from_data(DropForestDrawn.WIDE, high, false, Image.FORMAT_RGBAF, texels.to_byte_array())
	return out


func _square_up(out: DropForestDrawn, texels: PackedFloat32Array, k: int, look: int, set_: int, no_start: int, list: PackedInt32Array, numbers: bool) -> void:
	if list.is_empty():
		return
	var is_tree := k < map.tree_kinds
	var most: int = (most_trees if is_tree else most_rocks)[0 if look >= 0 else 1][look if look >= 0 else -1 - look]
	var widest: float = (widest_trees if is_tree else widest_rocks)[0 if look >= 0 else 1][look if look >= 0 else -1 - look]
	if numbers:      # large squares are quicker to draw here
		most = maxi(most * 8, 256)
		widest *= 3.0
	var b := map.buffers[k]
	for part in _split(list, b, most, widest):
		var many := LEAST
		while many < part.size():
			many *= 2
		@warning_ignore("integer_division")
		out.squares.append_array([k, look, set_, no_start, texels.size() / 4, many, part.size()])
		out.boxes.append_array(_box(part, b, map.kinds[k], is_tree))
		for n in many:
			if n >= part.size():
				texels.append_array(PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0]) if is_tree else PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
				continue
			var i := part[n]
			var number := float((_first[k] + i) * 4 + (look if look >= 0 else 0))
			var r := b.slice(i * 16, i * 16 + 16)
			if is_tree:
				var s := r[5]
				texels.append_array([r[3], r[7], r[11], s, r[0] / s, r[2] / s, r[12], number if numbers else 0.0])
			else:
				r[15] = number if numbers else r[15]
				texels.append_array(r)


## Halves a list along its longer side until no part has more than `most` or is wider than `widest`. The first half is always a whole
## number of fulls, so nearly every square is full and few sizes are needed.
func _split(list: PackedInt32Array, b: PackedFloat32Array, most: int, widest: float) -> Array[PackedInt32Array]:
	var low := Vector2(INF, INF)
	var high := -low
	for i in list:
		var p := Vector2(b[i * 16 + 3], b[i * 16 + 11])
		low = low.min(p)
		high = high.max(p)
	var wide := high - low
	if list.size() <= LEAST or (list.size() <= most and maxf(wide.x, wide.y) <= widest):
		return [list]
	var unit := most
	while unit >= list.size():
		unit >>= 1
	@warning_ignore("integer_division")
	var half := maxi(roundi(list.size() * 0.5 / unit), 1) * unit
	var axis := 3 if wide.x > wide.y else 11
	var sorted := Array(list)
	sorted.sort_custom(func(p: int, q: int) -> bool: return b[p * 16 + axis] < b[q * 16 + axis] if b[p * 16 + axis] != b[q * 16 + axis] else p < q)
	var parts: Array[PackedInt32Array] = []
	parts.append_array(_split(PackedInt32Array(sorted.slice(0, half)), b, most, widest))
	parts.append_array(_split(PackedInt32Array(sorted.slice(half)), b, most, widest))
	return parts


## Position, size and largest scale of what stands in a square.
func _box(list: PackedInt32Array, b: PackedFloat32Array, tree: DropTree, is_tree: bool) -> PackedFloat32Array:
	var box := AABB()
	var largest := 0.0
	for n in list.size():
		var i := list[n] * 16
		var t := Transform3D(Basis(Vector3(b[i], b[i + 4], b[i + 8]), Vector3(b[i + 1], b[i + 5], b[i + 9]), Vector3(b[i + 2], b[i + 6], b[i + 10])), Vector3(b[i + 3], b[i + 7], b[i + 11]))
		var scale := t.basis.y.length()
		var own := AABB(t.origin + Vector3(-tree.radius, -1.0, -tree.radius) * scale, Vector3(tree.radius * 2.0, tree.height + 1.0, tree.radius * 2.0) * scale).grow(0.5) if is_tree \
				else t * tree.looks[0].get_aabb()
		box = own if n == 0 else box.merge(own)
		largest = maxf(largest, scale)
	return PackedFloat32Array([box.position.x, box.position.y, box.position.z, box.size.x, box.size.y, box.size.z, largest])


# --- the pictures -----------------------------------------------------------------------------------------------------------

## Makes a shader of the level draw its number (0 for none) instead, without light and with plain edges. Only in memory.
func _number_it(path: String, number: String) -> void:
	var shader: Shader = load(path)
	var code := shader.code.replace("alpha_to_coverage_and_one, ", "").replace(", unshaded;", ";").replace("render_mode ", "render_mode unshaded, ")
	code = code.replace("ALPHA_ANTIALIASING_EDGE", "//").replace("ALPHA_TEXTURE_COORDINATE", "//")
	code = code.replace("void vertex() {", "varying flat float its_number;\nvoid vertex() {")
	var at := code.find("}\n\n", code.find("void vertex() {"))
	code = code.insert(at, "\tits_number = %s;\n" % number)
	at = code.rfind("}")
	code = code.substr(0, at) + "\tuint n_ = uint(its_number + 0.5);\n\tALBEDO = vec3(float(n_ & 255u), float((n_ >> 8u) & 255u), float((n_ >> 16u) & 255u)) / 255.0;\n}\n"
	shader.code = code


func _blacken(track: Node3D) -> void:
	var black := StandardMaterial3D.new()
	black.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	black.albedo_color = Color.BLACK
	for node in track.find_children("*", "GeometryInstance3D", true, false):
		if node is GPUParticles3D or node is CPUParticles3D or node is Label3D:
			node.visible = false
		else:
			node.material_override = black
	for node in track.find_children("*", "Light3D", true, false):
		node.visible = false
	for node in track.find_children("*", "WorldEnvironment", true, false):
		node.queue_free()


func _raise_cameras() -> void:
	var plain := Environment.new()
	plain.background_mode = Environment.BG_COLOR
	plain.background_color = Color.BLACK
	plain.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	plain.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	for i in 4:
		var vp := SubViewport.new()
		vp.size = Vector2i(SIZE, SIZE)
		vp.use_hdr_2d = true      # numbers come out as they went in, without sRGB steps
		vp.world_3d = root.world_3d
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		var camera := Camera3D.new()
		camera.fov = 90.0
		camera.near = 0.3
		camera.far = 12000.0
		camera.environment = plain
		camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		vp.add_child(camera)
		root.add_child(vp)
		camera.make_current()
		_vps.append(vp)
		_cams.append(camera)
	root.disable_3d = true


## Two small compute shaders: one counts each number's pixels, the other keeps the most any place had.
func _raise_counters() -> void:
	var codes := ["#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0) uniform sampler2D picture;
layout(set = 0, binding = 1, std430) buffer Now { uint now[]; };
void main() {
	uvec3 v = uvec3(texelFetch(picture, ivec2(gl_GlobalInvocationID.xy), 0).rgb * 255.0 + 0.5);
	uint n = v.r | (v.g << 8) | (v.b << 16);
	if (n > 0u && n < %du) atomicAdd(now[n], 1u);
}" % NUMBERS, "#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 1, std430) buffer Now { uint now[]; };
layout(set = 0, binding = 2, std430) buffer Most { uint most[]; };
void main() {
	uint i = gl_GlobalInvocationID.x;
	most[i] = max(most[i], now[i]);
	now[i] = 0u;
}"]
	var shaders: Array[RID] = []
	for code: String in codes:
		var source := RDShaderSource.new()
		source.source_compute = code
		shaders.append(rd.shader_create_from_spirv(rd.shader_compile_spirv_from_source(source)))
		_pipes.append(rd.compute_pipeline_create(shaders[-1]))
	var zero := PackedByteArray()
	zero.resize(NUMBERS * 4)
	_bufs = [rd.storage_buffer_create(NUMBERS * 4, zero), rd.storage_buffer_create(NUMBERS * 4, zero)]
	var sampler := rd.sampler_create(RDSamplerState.new())
	for vp in _vps:
		var picture := RDUniform.new()
		picture.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		picture.add_id(sampler)
		picture.add_id(RenderingServer.texture_get_rd_texture(vp.get_texture().get_rid()))
		_sets.append(rd.uniform_set_create([picture, _buffer(1, _bufs[0])], shaders[0], 0))
	_sets.append(rd.uniform_set_create([_buffer(1, _bufs[0]), _buffer(2, _bufs[1])], shaders[1], 0))


func _buffer(binding: int, rid: RID) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	uniform.binding = binding
	uniform.add_id(rid)
	return uniform


func _count(pictures_from: int) -> void:
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, _pipes[0])
	for i in (4 if pictures_from else 1):
		rd.compute_list_bind_uniform_set(list, _sets[i], 0)
		@warning_ignore("integer_division")
		rd.compute_list_dispatch(list, SIZE / 8, SIZE / 8, 1)
	rd.compute_list_add_barrier(list)
	rd.compute_list_bind_compute_pipeline(list, _pipes[1])
	rd.compute_list_bind_uniform_set(list, _sets[4], 0)
	@warning_ignore("integer_division")
	rd.compute_list_dispatch(list, NUMBERS / 64, 1, 1)
	rd.compute_list_end()


## The most pixels each number had, and starts over. A byte each: 255 is "that or more".
func _take() -> PackedByteArray:
	var most := rd.buffer_get_data(_bufs[1]).to_int32_array()
	rd.buffer_clear(_bufs[1], 0, NUMBERS * 4)
	var out := PackedByteArray()
	out.resize(NUMBERS)
	for i in NUMBERS:
		out[i] = mini(most[i], 255)
	return out


# --- the places -------------------------------------------------------------------------------------------------------------

func _along(at: Array, step: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	for k in range(0, _rows.size(), step):
		var r: Array = _rows[k]
		for a: Array in at:
			out.append(Vector3(r[1], r[2], r[3]) + Vector3(r[4], r[5], r[6]) * float(a[0]) + Vector3(r[7], r[8], r[9]) * float(a[1]))
	return out


## The race camera comes down from above the grid while the lights count (AGCamera2097, Intro).
func _over_the_start() -> PackedVector3Array:
	var out := PackedVector3Array()
	for k in range(-50, 0, 5):
		for side: float in [-9.0, 0.0, 9.0]:
			for up: float in [14.0, 20.0, 27.0, 32.0]:
				var r: Array = _rows[k]
				out.append(Vector3(r[1], r[2], r[3]) + Vector3(r[4], r[5], r[6]) * side + Vector3(r[7], r[8], r[9]) * up)
	return out


## The spots beside the track of the cameras after the finish.
func _film_places() -> PackedVector3Array:
	var out := PackedVector3Array()
	for file: String in ["res://resources/track_cameras/test_circuit_7_live.tres"] + Array(OS.get_cmdline_user_args()):
		for take in (ResourceLoader.load(file, "", ResourceLoader.CACHE_MODE_IGNORE) as TrackCameras).all_takes():
			if take.has("at"):
				for w in 4:
					out.append((take.at as Vector3).lerp(take.to, w / 3.0))
	return out


## Which shadows are needed: a bit a shadow. The sun looks at the shadow meshes alone, straight down its own way, square by square.
func _from_the_sun(sun: Basis, near: Array[PackedByteArray]) -> Array[PackedByteArray]:
	var casts: Array[PackedByteArray] = []
	for k in map.kinds.size():
		var none := PackedByteArray()
		none.resize(map.count(k))
		casts.append(none)
	for i in range(1, 4):
		_vps[i].render_target_update_mode = SubViewport.UPDATE_DISABLED
	var camera := _cams[0]
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = SUN_M
	camera.near = 1.0
	camera.far = 20000.0
	var low := Vector2(INF, INF)
	var high := -low
	for k in map.kinds.size():
		for i in range(0, map.buffers[k].size(), 16):
			var p := Vector3(map.buffers[k][i + 3], map.buffers[k][i + 7], map.buffers[k][i + 11]) * sun       # as the sun sees it
			low = low.min(Vector2(p.x, p.y))
			high = high.max(Vector2(p.x, p.y))
	low -= Vector2(40, 40)
	high += Vector2(40, 40)
	for s in 2:
		for each in forest._drawn:
			var tree := map.kinds[each[1]]
			var mine: bool = each[2] == -1 - mini(s, tree.shadows.size() - 1)
			RenderingServer.instance_set_visible(each[0], mine)
			RenderingServer.instance_geometry_set_cast_shadows_setting(each[0], RenderingServer.SHADOW_CASTING_SETTING_OFF)
			RenderingServer.instance_geometry_set_visibility_range(each[0], 0.0, 0.0, 0.0, 0.0, RenderingServer.VISIBILITY_RANGE_FADE_DISABLED)
		for key in forest._materials:
			forest._materials[key].set_shader_parameter(&"lod_from", 0.0)
			forest._materials[key].set_shader_parameter(&"lod_to", 0.0)
		var y := low.y + SUN_M * 0.5
		while y - SUN_M * 0.5 < high.y:
			var x := low.x + SUN_M * 0.5
			while x - SUN_M * 0.5 < high.x:
				camera.global_transform = Transform3D(sun, sun * Vector3(x, y, 8000.0))
				await process_frame
				await RenderingServer.frame_post_draw
				_count(0)
				x += SUN_M * 0.96        # a tree on an edge is whole in the next one
			y += SUN_M * 0.96
		var most := rd.buffer_get_data(_bufs[1]).to_int32_array()
		rd.buffer_clear(_bufs[1], 0, NUMBERS * 4)
		var metre := (SUN_M / SIZE) * (SUN_M / SIZE)
		var left := 0
		for k in map.kinds.size():
			for i in map.count(k):
				var area := most[(_first[k] + i) * 4] * metre
				if s < map.kinds[k].shadows.size():
					if area >= SUN_LEAST * (1.0 if k < map.tree_kinds else 0.1) and (s > 0 or k >= map.tree_kinds or near[k][i]):
						casts[k][i] |= 1 << s
					elif area < SUN_LEAST:
						left += 1
		print("SUN shadow %d: %d of %d add nothing" % [s, left, _first[-1] + map.count(map.kinds.size() - 1)])
	return casts


func _report(race: Array[PackedByteArray], film: Array[PackedByteArray], casts: Array[PackedByteArray], out: DropForestDrawn) -> void:
	var report := {"about": "Made by see_forest.gd. near / mid / wide / flat: how many are drawn in that version, for the race and only for the cameras after the finish.",
			"trees": out.trees, "rocks": out.rocks, "squares": out.boxes.size() / 7, "texels": out.places.get_width() * out.places.get_height(), "kinds": {}}
	for k in map.kinds.size():
		var row := {"of": map.count(k), "race": [0, 0, 0, 0], "film": [0, 0, 0, 0], "casts": [0, 0]}
		for i in map.count(k):
			for b in 4:
				row.race[b] += (race[k][i] >> b) & 1
				row.film[b] += (film[k][i] >> b) & 1
				if b < 2:
					row.casts[b] += (casts[k][i] >> b) & 1
		report.kinds[map.names[k]] = row
	var file := FileAccess.open(REPORT, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, " ") + "\n")
	file.close()
	print("FOREST DRAWN: ", JSON.stringify(report))
