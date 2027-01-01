extends RefCounted
## Remembers what water has wet round the camera, and lets it dry. Two pictures from above (SQUARES, each wider and coarser than the one before)
## are kept on the graphics card by compute shaders. Each texel holds
##   x  damp, 0..1: darker, for minutes        z  up to which height it's damp, metres in the world
##   y  film, 0..1: shiny, for seconds         w  the same for the film
## What writes: the sea as it's drawn now (its waves running up), still water and channels as high as they splash, SeaBursts where a wave hits
## rock, and `wet` for anything a game likes. What reads: every material with surface/wet.gdshaderinc, handed over with `join`.
##
## A texel stands for one place in the world and stays it: the squares wrap round as the camera moves, so nothing is copied or blurred. What comes into
## a square starts with what the next wider one has there, or with what shore_wet (shore_wet.gdshaderinc) works out, so nothing starts dry that would be wet.
## StreamedMap.water_look().wet is a map's. WaterDrawn calls `update` each frame. Without a RenderingDevice (headless, the Compatibility renderer) there's
## no picture: the ground then shows shore_wet, and everything else stays dry.

const SeaWaves := preload("res://addons/worldbuilder/water/sea_waves.gd")
const SeaTiles := preload("res://addons/worldbuilder/water/sea_tiles.gd")
const WAVES := "res://addons/worldbuilder/water/sea_waves.gdshaderinc"
const COAST := "res://addons/worldbuilder/water/sea_coast.gdshaderinc"
const SHORE := "res://addons/worldbuilder/water/shore_wet.gdshaderinc"
const GUSTS := "res://addons/worldbuilder/lod/gusts.gdshaderinc"

const SIDE := 512
const SQUARES: Array[float] = [0.25, 1.0]    ## Metres a texel is wide. wet_at in wet.gdshaderinc goes by them.
const TURNS: Array[int] = [2, 4]             ## Each square is drawn every so many frames: water doesn't get far in two.
const MOST := 24                             ## So many spots at most in a frame; the rest come in the next.

const START_GLSL := """#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(rgba32f, set = 0, binding = 0) uniform restrict image2DArray wet;
"""

const DRY_GLSL := START_GLSL + """
layout(push_constant) uniform Push { ivec2 middle; ivec2 before; float texel; float dt; int square; int anew; vec2 beat; float film_s; float damp_s; };
layout(set = 0, binding = 1, std430) restrict readonly buffer About { vec4 about[]; };
layout(set = 0, binding = 2) uniform sampler2D ground_tex;    // the ground's height, metres
layout(set = 0, binding = 3) uniform sampler2D shore_tex;     // StreamedMap.shore
layout(set = 0, binding = 4) uniform sampler2D sea_map;
layout(set = 0, binding = 5) uniform sampler2D sea_open_a;
layout(set = 0, binding = 6) uniform sampler2D sea_open_b;
#define sea_at about[0]
#define sea_open_at about[1]
#define sea_wind_a about[2]
#define sea_wind_b about[3]
#define sea_swell_a about[4]
#define sea_swell_b about[5]
#define sea_surf about[11].w
#define sea_coast about[12].xy
#define ground_at about[13]
#define sea_level about[14].x
#define sea_beat beat
@SHARED@
// --- what a texel does (tests/wet_test.gd turns this into GDScript) ---
// Dry for `dt` seconds: the film goes first, then the damp. `slow`: how long it lasts there, against usual.
vec4 dried(vec4 now, float dt, float film_s, float damp_s, float slow) {
	float film = max(now.y - dt / (film_s * slow), 0.0);
	float damp = max(now.x - dt / (damp_s * slow) * (1.0 - film), 0.0);
	return vec4(damp, film, now.z, now.w);
}
// Wet it as much as `much` (damp, film), up to the height `top`. A lower wave doesn't take away what a higher one left above it, unless that was dry already.
vec4 wetted(vec4 now, vec2 much, float top) {
	float damp_up = top > now.z ? much.x / max(max(much.x, now.x), 0.001) : clamp(much.x - now.x, 0.0, 1.0);
	float film_up = top > now.w ? much.y / max(max(much.y, now.y), 0.001) : clamp(much.y - now.y, 0.0, 1.0);
	return vec4(max(now.x, much.x), max(now.y, much.y), mix(now.z, top, damp_up), mix(now.w, top, film_up));
}
// --- end ---
void main() {
	ivec2 to = ivec2(gl_GlobalInvocationID.xy);
	ivec2 cell = to + SIDE * ivec2(floor(vec2(middle - to) / float(SIDE) + 0.5));
	vec2 xz = (vec2(cell) + 0.5) * texel;
	vec2 uv = (xz - ground_at.xy) / ground_at.z;
	vec4 now = imageLoad(wet, ivec3(to, square));
	ivec2 from = cell - before + SIDE / 2;
	bool comes = anew == 1 || any(lessThan(from, ivec2(0))) || any(greaterThanEqual(from, ivec2(SIDE)));
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		imageStore(wet, ivec3(to, square), vec4(0.0));
		return;
	}
	vec4 shore = textureLod(shore_tex, uv, 0.0);
	bool by_water = shore.x < 0.76;
	if (!by_water && !comes && now.x + now.y <= 0.0) {
		return;
	}
	float ground = textureLod(ground_tex, uv, 0.0).r;
	float over = shore.x * 8.0 - 2.0;
	vec2 usual = vec2(0.0);
	float high = 0.0;
	if (by_water) {
		float e = ground_at.w;
		vec2 rise = vec2(textureLod(ground_tex, uv + vec2(e, 0.0), 0.0).r - textureLod(ground_tex, uv - vec2(e, 0.0), 0.0).r,
				textureLod(ground_tex, uv + vec2(0.0, e), 0.0).r - textureLod(ground_tex, uv - vec2(0.0, e), 0.0).r) / (2.0 * e * ground_at.z);
		if (comes || shore.z < 0.99) {
			usual = shore_wet(shore, xz, inversesqrt(1.0 + dot(rise, rise)));
		}
		vec2 shelter = sea_shelter(xz);
		high = sea_high(shelter.x, shelter.y);
	}
	float rests = mix(ground - over + shore.y * 2.5 + 0.05, sea_level + sea_run_up(high) + 0.1, shore.z);    // up to where it's usually wet
	if (comes) {
		now = square == 0 && anew == 0 ? imageLoad(wet, ivec3(ivec2(floor(vec2(cell) * SMALLER)) & (SIDE - 1), 1)) : vec4(usual, vec2(max(rests, ground)));
	}
	if (dt > 0.0) {
		// hollows stay wet longest, and no two places dry alike
		float e = ground_at.w;
		float hollow = by_water || now.x > 0.0 ? textureLod(ground_tex, uv + vec2(2.0 * e, 0.0), 0.0).r + textureLod(ground_tex, uv - vec2(2.0 * e, 0.0), 0.0).r
				+ textureLod(ground_tex, uv + vec2(0.0, 2.0 * e), 0.0).r + textureLod(ground_tex, uv - vec2(0.0, 2.0 * e), 0.0).r - 4.0 * ground : 0.0;
		float slow = (0.65 + 0.4 * gust_noise(xz / 5.3) + 0.35 * gust_noise(xz / 1.1 + 3.7)) * (1.0 + clamp(hollow * 0.5, -0.3, 0.6));
		now = dried(now, dt, film_s, damp_s, slow);
	}
	if (now.x <= 0.0 && now.y <= 0.0) {
		now = vec4(0.0, 0.0, ground, ground);      // so that its wet neighbours' edge is right
	}
	if (by_water && shore.z < 0.99) {
		now = wetted(now, usual * (1.0 - shore.z), max(rests, ground + 0.02));
	}
	if (by_water && shore.z > 0.01 && over > -3.0) {
		// the sea's surface as it's drawn now, which is moved sideways too. A little above it only hollows get wet, so that the edge is uneven
		vec4 place = sea_place(xz);
		vec3 lift = sea_coast_lift(xz, place, high);
		vec2 at_rest = xz - lift.xz;
		place = sea_place(at_rest);
		lift = sea_coast_lift(at_rest, place, high);
		float water = sea_level + lift.y - (1.5 + min(sea_surf, 1.0)) * (1.0 - sea_ends(place.y));
		float covered = smoothstep(-0.07, 0.03, water - ground) * smoothstep(-0.3 * high - 0.12, -0.15 * high, over);    // deeper down the water's own shader darkens
		if (covered > 0.0) {
			now = wetted(now, vec2(covered), water + 0.08);
		}
	}
	imageStore(wet, ivec3(to, square), now);
}
"""

## A spot (`wet`): round, with a ragged rim.
const SPOT_GLSL := START_GLSL + """
layout(push_constant) uniform Push { vec2 at; float radius; float top; vec2 much; float ragged; float seed; ivec2 from; ivec2 middle; float texel; int square; vec2 pad; };
@SHARED@
@RULES@
void main() {
	ivec2 cell = from + ivec2(gl_GlobalInvocationID.xy);
	ivec2 in_square = cell - middle + SIDE / 2;
	vec2 xz = (vec2(cell) + 0.5) * texel;
	float off = distance(xz, at) / radius;
	if (off > 1.3 || any(lessThan(in_square, ivec2(0))) || any(greaterThanEqual(in_square, ivec2(SIDE)))) {
		return;
	}
	float uneven = gust_noise(xz * 2.1 + seed) * 0.55 + gust_noise(xz * 0.8 - seed) * 0.45 - 0.5;
	float there = 1.0 - smoothstep(0.75, 1.0, off + uneven * ragged);
	if (there <= 0.0) {
		return;
	}
	ivec3 to = ivec3(cell & (SIDE - 1), square);
	imageStore(wet, to, wetted(imageLoad(wet, to), much * there, top));
}
"""

var film_s: float = 12.0      ## How long a film of water lasts, about, in seconds. Recipes: water.look.wet.
var damp_s: float = 180.0     ## And the damp it leaves.
var shown: bool = true:       ## Off: the ground shows shore_wet and everything else stays dry. It still remembers.
	set(v):
		shown = v
		for to in _joined if ready else ([] as Array[ShaderMaterial]):
			_give(to)
var ready: bool = false       ## The pictures are there, and everything that joined shows them.


var sky := Vector3.ZERO:      ## wet_sky of wet.gdshaderinc, from WaterDrawn.
	set(v):
		if not v.is_equal_approx(sky):
			sky = v
			for to in _joined:
				to.set_shader_parameter(&"wet_sky", v)

var _joined: Array[ShaderMaterial] = []
var _texture := Texture2DArrayRD.new()
var _spots: Array[PackedFloat32Array] = []     # x, z, radius, top, damp, film, ragged, in how many seconds
var _rd: RenderingDevice
var _shaders: Array[RDShaderSPIRV] = []
var _sources: Array[Texture2D] = []            # ground, shore, and the sea's three or stand-ins
var _ground_at := Vector4.ZERO
var _count: int = 0
var _clock: float = NAN
var _waited: Array[float] = [0.0, 0.0]
var _middles: Array[Vector2i] = [Vector2i.ZERO, Vector2i.ZERO]
var _fresh: Array[bool] = [true, true]         # nothing in it yet
var _rids: Array[RID] = []                     # on the render thread from here on; to free, the last made first
var _pipes: Array[RID] = []
var _sets: Array[RID] = []
var _about: RID
var _picture: RID
var _made: bool = false


func _init(look: Dictionary = {}) -> void:
	film_s = float(look.get("film_s", film_s))
	damp_s = float(look.get("damp_s", damp_s))


## Wets a spot: whatever lies within `radius` metres of `at` (x and z) and no higher than `up_m` over it. `much`: 0..1. The film and the damp it
## leaves then dry like any other. `ragged`: 0 a plain disc, 1 all splashes. From the main thread, as often as you like: rain can be many small
## ones, a bucket one. `after_s`: not yet, but in so many seconds.
func wet(at: Vector3, radius: float, much: float = 1.0, up_m: float = 0.5, ragged: float = 0.6, after_s: float = 0.0) -> void:
	if radius > 0.0 and much > 0.0 and _spots.size() < 4096:
		_spots.append(PackedFloat32Array([at.x, at.z, radius, at.y + up_m, minf(much, 1.0), minf(much, 1.0), ragged, after_s]))


## Has a material show the wet map. Its shader has wet.gdshaderinc; any other is left alone. Main thread.
func join(material: Material) -> void:
	var to := material as ShaderMaterial
	if to == null or to.shader == null or to in _joined:
		return
	for about in to.shader.get_shader_uniform_list():
		if about.name == "wet_tex":
			_joined.append(to)
			if ready:
				_give(to)
			return


func _give(to: ShaderMaterial) -> void:
	to.set_shader_parameter(&"wet_tex", _texture)
	to.set_shader_parameter(&"wet_on", shown)
	to.set_shader_parameter(&"wet_sky", sky)


## Turns the shaders into what the graphics card takes and sends it the ground: any thread, some milliseconds. False where there's no RenderingDevice.
func prepare(map: StreamedMap) -> bool:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null or map.shore.is_empty():
		return false
	for code in sources():
		var source := RDShaderSource.new()
		source.source_compute = code
		var made := _rd.shader_compile_spirv_from_source(source)
		if made.compile_error_compute != "":
			push_error("The wet map's shader: " + made.compile_error_compute)
			return false
		_shaders.append(made)
	var n := map.samples()
	_sources = [ImageTexture.create_from_image(Image.create_from_data(n, n, false, Image.FORMAT_RF, map.heights.to_byte_array())),
			ImageTexture.create_from_image(Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, map.shore))]
	var waves := map.sea_waves()
	if waves:
		waves.make_textures()
		_sources.append_array(waves.textures)
	else:
		var none := ImageTexture.create_from_image(Image.create_empty(1, 1, false, Image.FORMAT_RGBA8))
		_sources.append_array([none, none, none])
	var wide := n * map.cell
	_ground_at = Vector4(map.corner().x - map.cell * 0.5, map.corner().y - map.cell * 0.5, wide, map.cell / wide)
	return true


## Both compute shaders, put together.
static func sources() -> PackedStringArray:
	var waves := (load(WAVES) as ShaderInclude).code
	var coast := (load(COAST) as ShaderInclude).code
	var gusts := (load(GUSTS) as ShaderInclude).code
	var noise := "const int SIDE = %d;\n" % SIDE + SeaTiles._function(gusts, "float gust_hash") + SeaTiles._function(gusts, "float gust_noise")
	var shared := noise + "const float SMALLER = %s;\nconst float SEA_PERIOD = %s;\nconst float SEA_TURN = 6.28318530718;\n" % [SQUARES[0] / SQUARES[1], SeaWaves.PERIOD]
	for start: String in ["float sea_high", "float sea_run_up", "float sea_front", "float sea_angle", "float sea_size", "vec2 sea_swash", "vec2 sea_shelter"]:
		shared += SeaTiles._function(coast, start)
	shared += "float sea_curled(vec2 xz, float angle) { return angle; }\nfloat sea_curl_sinks(vec2 xz, float angle) { return 0.0; }\n"      # a curl's steep front is only drawn
	for start: String in ["float sea_inshore", "float sea_ends", "float sea_held", "vec4 sea_breaker", "float sea_sharp", "float sea_drains", "vec3 sea_coast_lift", "vec4 sea_place"]:
		shared += SeaTiles._function(waves, start)
	shared += SeaTiles._function((load(SHORE) as ShaderInclude).code, "vec2 shore_wet")
	var rules := DRY_GLSL.get_slice("// --- what a texel does", 1).get_slice("// --- end ---", 0)
	return [DRY_GLSL.replace("@SHARED@", shared), SPOT_GLSL.replace("@SHARED@", noise).replace("@RULES@", "//" + rules)]


## Each frame, on the main thread. `waves`: the sea's, or null without one. `dt`: how long it dried since the last time.
func update(waves: SeaWaves, eye: Vector3, dt: float) -> void:
	if _shaders.is_empty():
		return
	if waves:
		# after a jump in time everything starts as usual
		if not is_nan(_clock) and (waves.clock < _clock - 0.01 or waves.clock - _clock > dt + 1.0):
			_fresh = [true, true]
		_clock = waves.clock
	_count += 1
	var steps: Array[PackedByteArray] = []
	var beat := SeaWaves.beat_at(waves.clock) if waves else Vector2.ZERO
	for k: int in [1, 0]:       # the wider one first: the other starts from it
		_waited[k] += dt
		var middle := Vector2i((Vector2(eye.x, eye.z) / SQUARES[k]).round())
		var jump := (middle - _middles[k]).abs()
		if maxi(jump.x, jump.y) * 2 >= SIDE:
			_fresh[k] = _fresh[k] or k == 1 or _fresh[1]
		elif _count % TURNS[k] != k and not _fresh[k]:
			continue
		var push := PackedInt32Array([middle.x, middle.y, _middles[k].x, _middles[k].y]).to_byte_array()
		push.append_array(PackedFloat32Array([SQUARES[k], _waited[k]]).to_byte_array())
		push.append_array(PackedInt32Array([k, int(_fresh[k])]).to_byte_array())
		push.append_array(PackedFloat32Array([beat.x, beat.y, maxf(film_s, 0.1), maxf(damp_s, 0.1)]).to_byte_array())
		steps.append(push)
		_middles[k] = middle
		_waited[k] = 0.0
		_fresh[k] = false
	var spots := _spot_steps(dt)
	RenderingServer.call_on_render_thread(_draw.bind(_numbers(waves), steps, spots))
	if not ready and _made:
		ready = true
		_texture.texture_rd_rid = _picture
		for to in _joined:
			_give(to)


# What's due now, for each square: the push constant and how many groups of 8 texels it takes each way.
func _spot_steps(dt: float) -> Array[Array]:
	var out: Array[Array] = []
	var left: Array[PackedFloat32Array] = []
	for spot in _spots:
		spot[7] -= dt
		if spot[7] > 0.0 or out.size() >= MOST * 2:
			left.append(spot)
			continue
		for k in 2:
			var low := Vector2i(((Vector2(spot[0], spot[1]) - Vector2.ONE * spot[2] * 1.3) / SQUARES[k]).floor())
			var high := Vector2i(((Vector2(spot[0], spot[1]) + Vector2.ONE * spot[2] * 1.3) / SQUARES[k]).ceil())
			low = low.max(_middles[k] - Vector2i.ONE * (SIDE / 2))
			high = high.min(_middles[k] + Vector2i.ONE * (SIDE / 2 - 1))
			if low.x > high.x or low.y > high.y:
				continue
			var push := PackedFloat32Array([spot[0], spot[1], spot[2], spot[3], spot[4], spot[5], spot[6], fposmod(spot[0] * 7.3 + spot[1] * 3.1, 97.0)]).to_byte_array()
			push.append_array(PackedInt32Array([low.x, low.y, _middles[k].x, _middles[k].y]).to_byte_array())
			push.append_array(PackedFloat32Array([SQUARES[k]]).to_byte_array())
			push.append_array(PackedInt32Array([k, 0, 0]).to_byte_array())
			out.append([push, (high - low) / 8 + Vector2i.ONE])
	_spots = left
	return out


func _numbers(waves: SeaWaves) -> PackedByteArray:
	var out := PackedFloat32Array()
	if waves:
		for each: Vector4 in waves.for_foam():
			out.append_array([each.x, each.y, each.z, each.w])
	else:
		out.resize(13 * 4)
		out[2] = 1.0      # nothing is divided by 0
		out[6] = 1.0
	out.append_array([_ground_at.x, _ground_at.y, _ground_at.z, _ground_at.w, waves.level if waves else 0.0, 0.0, 0.0, 0.0])
	return out.to_byte_array()


## Lets go of everything on the graphics card. The materials show no wetness then.
func free_all() -> void:
	for to in _joined:
		to.set_shader_parameter(&"wet_on", false)
		to.set_shader_parameter(&"wet_tex", null)
	_texture.texture_rd_rid = RID()
	ready = false
	_made = false
	_fresh = [true, true]
	_clock = NAN
	_shaders.clear()
	_spots.clear()
	if not _rids.is_empty():
		RenderingServer.call_on_render_thread(_free.bind(_rd, _rids, _sources))
	_sources = []
	_rids = []
	_pipes = []
	_sets = []


# === on the render thread ===

func _keep(rid: RID) -> RID:
	_rids.append(rid)
	return rid


# The pictures it reads have to last until what uses them is gone.
static func _free(rd: RenderingDevice, rids: Array[RID], _until_now: Array[Texture2D]) -> void:
	SeaTiles._free(rd, rids)


func _set_up(about: PackedByteArray) -> void:
	var shaders: Array[RID] = []
	for code in _shaders:
		shaders.append(_keep(_rd.shader_create_from_spirv(code)))
		_pipes.append(_keep(_rd.compute_pipeline_create(shaders[-1])))
	_about = _keep(_rd.storage_buffer_create(about.size(), about))
	var format := RDTextureFormat.new()
	format.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	format.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	format.width = SIDE
	format.height = SIDE
	format.array_layers = 2
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	_picture = _keep(_rd.texture_create(format, RDTextureView.new()))
	var state := RDSamplerState.new()
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	var sampler := _keep(_rd.sampler_create(state))
	var picture := SeaTiles._uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 0, [_picture])
	var all: Array[RDUniform] = [picture, SeaTiles._uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [_about])]
	for k in 5:
		all.append(SeaTiles._uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 2 + k, [sampler, RenderingServer.texture_get_rd_texture(_sources[k].get_rid())]))
	_sets = [_keep(_rd.uniform_set_create(all, shaders[0], 0)), _keep(_rd.uniform_set_create([picture] as Array[RDUniform], shaders[1], 0))]


func _draw(about: PackedByteArray, steps: Array[PackedByteArray], spots: Array[Array]) -> void:
	if not _made:
		if _shaders.is_empty():
			return
		_set_up(about)
		_made = true
	else:
		_rd.buffer_update(_about, 0, about.size(), about)
	for push in steps:
		_go(0, push, Vector2i.ONE * (SIDE / 8))
	for spot in spots:
		_go(1, spot[0], spot[1])


func _go(what: int, push: PackedByteArray, groups: Vector2i) -> void:
	var list := _rd.compute_list_begin()     # a list each: what one writes the next reads
	_rd.compute_list_bind_compute_pipeline(list, _pipes[what])
	_rd.compute_list_bind_uniform_set(list, _sets[what], 0)
	_rd.compute_list_set_push_constant(list, push, push.size())
	_rd.compute_list_dispatch(list, groups.x, groups.y, 1)
	_rd.compute_list_end()
