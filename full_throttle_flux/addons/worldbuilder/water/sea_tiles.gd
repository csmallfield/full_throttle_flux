extends RefCounted
## Draws the sea's waves (SeaWaves) into repeating pictures each frame, and keeps the foam they leave behind, with compute shaders on the
## game's own graphics device. WaterDrawn has one, calls `update` each frame and `free_all` when it goes. sea_waves.gdshaderinc reads
## the pictures. Without a RenderingDevice (headless, the Compatibility renderer) nothing is drawn: the open sea then lies flat, and only the
## coast's waves move.
##
##   waves   three pictures with a layer for each tile: how far a place is moved, how it leans, and how it's pulled together. Each smaller copy is
##           worked out from the waves themselves, without those too fine for it, whose tilt is added to its third number instead
##   breaks  three squares round the camera, each four times as wide as the one before: how hard the sea breaks there now. That's the one
##           number that foam, spray and light come from (sea_pinched in sea_waves.gdshaderinc, SeaWaves.breaking_at)
##   foam    the same squares: what breaking leaves behind. It spills down the front of the crest that breaks, stays on the water when the
##           crest has gone on, and fades. A texel stands for a place at rest (less the foam's slow way along) and stays it: the
##           squares wrap round as the camera moves, so nothing is ever copied or blurred. What comes into a square starts with what the next wider one has there
##
## Foam depends on what happened before, so it's only a look. After a jump in time or place the last PAST_S seconds are worked out at once.

const SeaWaves := preload("res://addons/worldbuilder/water/sea_waves.gd")
const SHADER := "res://addons/worldbuilder/water/sea_waves.gdshaderinc"
const COAST := "res://addons/worldbuilder/water/sea_coast.gdshaderinc"
const GUSTS := "res://addons/worldbuilder/lod/gusts.gdshaderinc"

const SIDE := 256            ## Texels along a tile.
const LEVELS := 7            ## Smaller copies, down to 4 texels.
const FOAM_SIDE := 512
const TEXEL_M: Array[float] = [0.5, 2.0, 8.0]   ## The foam's squares. sea_foam in the shader goes by them.
const ALL_LAYERS := 3 as RenderingDevice.TextureSliceType   ## TEXTURE_SLICE_2D_ARRAY, which scripts have no name for.
const PAST_S := 9.0
const PAST_STEP_S := 0.15    ## Longer, and crests leave stripes: they go 17 m in a second.
const SLIDES := 0.35          ## Metres a second the foam slides along with a wind of strength 1.

const TILES_GLSL := """#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(rgba16f, set = 0, binding = 0) uniform restrict writeonly image2DArray moved;
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2DArray slopes;
layout(rgba16f, set = 0, binding = 2) uniform restrict writeonly image2DArray pulled;
layout(set = 0, binding = 3, std430) restrict readonly buffer Waves { vec4 wave[]; };
layout(push_constant) uniform Push { float side; float part; float texel; float pad; };
const float WIDE[4] = float[](@WIDE@);
const float TURN = 6.28318530718;
void main() {
	int tile = int(gl_GlobalInvocationID.z);
	vec2 at = (vec2(gl_GlobalInvocationID.xy) + 0.5) / side;
	// --- one texel (tests/sea_test.gd turns this into GDScript) ---
	float fine = texel * WIDE[tile] / side;
	vec3 lift = vec3(0.0);
	vec2 rise = vec2(0.0);
	vec3 pull = vec3(0.0);
	float squeeze = 0.0;
	float lost = 0.0;
	for (int i = tile * @EACH@; i < (tile + 1) * @EACH@; i++) {
		vec4 a = wave[i * 2];
		vec4 b = wave[i * 2 + 1];
		if (b.z < 0.0004) {
			continue;
		}
		float kk = dot(b.xy, b.xy);
		float seen = exp(-kk * fine * fine / 6.2);
		float angle = TURN * (fract(dot(a.xy, at)) + a.z - fract(a.w * part));
		float s = sin(angle) * b.z * seen;
		float c = cos(angle) * b.z * seen;
		lift += vec3(-b.x * s * b.w, c, -b.y * s * b.w);
		rise -= b.xy * s;
		squeeze += kk * b.w * c;
		pull -= vec3(b.x * b.x, b.y * b.y, b.x * b.y) * (b.w * c);
		lost += 0.5 * kk * b.z * b.z * (1.0 - seen * seen);
	}
	// --- end ---
	ivec3 to = ivec3(gl_GlobalInvocationID);
	imageStore(moved, to, vec4(lift, 0.0));
	imageStore(slopes, to, vec4(rise, dot(rise, rise) + lost, squeeze));
	imageStore(pulled, to, vec4(pull, lift.y));
}
"""

## The start of both shaders below: the squares, and the weather's numbers (SeaWaves.for_foam).
const SQUARES_GLSL := """
layout(push_constant) uniform Push { ivec2 middle; ivec2 before; vec2 slid; float texel; float dt; int square; int anew; int side; int pad; vec4 beat; vec4 curl_at; vec4 curl_is; vec4 curl_at_2; vec4 curl_is_2; };
layout(set = 0, binding = 0, std430) restrict readonly buffer About { vec4 about[]; };
#define sea_at about[0]
#define sea_open_at about[1]
#define sea_wind_a about[2]
#define sea_wind_b about[3]
#define sea_swell_a about[4]
#define sea_swell_b about[5]
#define sea_turn_c about[6]
#define sea_turn_s about[7]
#define sea_breaks about[8].xy
#define lasts about[8].z
#define sea_usual about[9]
#define sea_crowd about[10]
#define sea_way about[11].xy
#define streaks about[11].z
#define sea_surf about[11].w
#define sea_coast about[12].xy
#define sea_sets about[12].zw
#define sea_beat beat.xy
#define curl_from beat.zw
// The one place in the square round the camera that a texel stands for, in texels.
ivec2 cell_of(ivec2 to) {
	return to + side * ivec2(floor(vec2(middle - to) / float(side) + 0.5));
}
"""

## How hard the sea breaks now. x: 0..1, y: the same near the crest only, where the white water starts (sea_near_crest), z: how large a breaker would be there, w: which way the waves go there, an angle
const BREAK_GLSL := """#version 450
layout(local_size_x = 8, local_size_y = 8) in;
@SQUARES@
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2DArray breaks;
layout(set = 0, binding = 2) uniform sampler2DArray sea_slope_tex;
layout(set = 0, binding = 3) uniform sampler2DArray sea_pull_tex;
layout(set = 0, binding = 4) uniform sampler2D sea_map;
layout(set = 0, binding = 5) uniform sampler2D sea_open_a;
layout(set = 0, binding = 6) uniform sampler2D sea_open_b;
@SHARED@
void main() {
	ivec2 to = ivec2(gl_GlobalInvocationID.xy);
	vec2 xz = (vec2(cell_of(to)) + 0.5) * texel + slid;
	vec4 place = sea_place(xz);
	vec4 made = vec4(0.0);
	vec2 way = sea_way;
	vec2 shelter = sea_shelter(xz);
	if (place.x > 0.0) {
		vec4 share = sea_shares(place, shelter.x, shelter.y);
		vec4 pull = vec4(0.0);
		vec2 rise = vec2(0.0);
		// Not the short waves: they'd turn white in dots all over. And never a smaller copy: all squares are to see the same crests.
		for (int i = 0; i < 3; i++) {
			vec2 uv = vec2(sea_turn_c[i] * xz.x + sea_turn_s[i] * xz.y, sea_turn_c[i] * xz.y - sea_turn_s[i] * xz.x) / SEA_WIDE[i];
			float much = share[i] * (i == 2 ? sea_crowded(pull.w, sea_crowd.x) : 1.0);
			pull += textureLod(sea_pull_tex, vec3(uv, float(i)), 0.0) * much;
			rise += textureLod(sea_slope_tex, vec3(uv, float(i)), 0.0).xy * much;
		}
		float pinched = sea_pinched(pull.xyz, rise, pull.w) / sea_breaks_here(share);
		if (sea_sets.y > 0.0) {      // (Full Throttle Flux) sets of waves that break and calmer water between them, which go on slower than the waves
			vec2 set = (xz - sea_way * ((sea_beat.x + sea_beat.y) * SEA_PERIOD * 6.0)) / vec2(230.0);
			pinched *= mix(1.0, 0.62 + 0.72 * gust_noise(set) + 0.25 * (gust_noise(set * 3.7 + 5.0) - 0.5), sea_sets.y);
		}
		float breaking = smoothstep(sea_breaks.x, sea_breaks.y, pinched);
		made = vec4(breaking, breaking * sea_near_crest(rise), clamp(pull.w / 8.0, 0.0, 1.0), 0.0);
	}
	float inshore = sea_inshore(place.y);
	if (inshore > 0.0 && place.x > -4.0 && sea_surf > 0.0) {
		vec4 wave = sea_breaker(xz, place, sea_high(shelter.x, shelter.y));
		float breaking = sea_surf_breaks(wave, place) * sea_curl_lets(xz, wave.x);
		made = vec4(max(made.x, breaking), max(made.y, breaking), max(made.z, breaking * clamp(wave.y / 7.0, 0.0, 1.0)), 0.0);
		way = mix(sea_way, place.zw, inshore * smoothstep(0.0, 0.2, sea_surf));
	}
	made.w = atan(way.y, way.x + 1e-6);
	imageStore(breaks, ivec3(to, square), made);
}
"""

const FOAM_GLSL := """#version 450
layout(local_size_x = 8, local_size_y = 8) in;
@SQUARES@
layout(rgba16f, set = 0, binding = 1) uniform restrict image2DArray foam;
layout(set = 0, binding = 2) uniform sampler2DArray breaks;
@SHARED@
const int BAND = 4;
const float STEP_M = 1.5;
void main() {
	ivec2 to = ivec2(gl_GlobalInvocationID.xy);
	ivec2 cell = cell_of(to);
	vec2 at_foam = (vec2(cell) + 0.5) * texel;
	vec4 now = imageLoad(foam, ivec3(to, square));
	ivec2 from = cell - before + side / 2;
	if (anew == 1) {
		now = vec4(0.0);
	} else if (any(lessThan(from, ivec2(0))) || any(greaterThanEqual(from, ivec2(side)))) {
		now = square < 2 ? imageLoad(foam, ivec3(ivec2(floor(vec2(cell) / 4.0)) & (side - 1), square + 1)) : vec4(0.0);
	}
	float spill = SPILLS;     // (Full Throttle Flux) SeaTiles.spills
	float spot = gust_noise(at_foam / max(2.3, texel * 2.0)) * 0.6 + gust_noise(at_foam / max(7.1, texel * 5.0) + 3.7) * 0.4;
	// It spills down the front: what breaks a little upwind has come down to here, further from a large breaker, and in tongues.
	float breaking = 0.0;
	float large = 0.0;
	// Only a band of it is solid white, the first BAND steps from where the crest breaks: in a large breaker the number above is full over the
	// whole front and half the back, and all of that at once would be a white sheet.
	float ahead[BAND];
	float turn = textureLod(breaks, vec3(at_foam / (float(side) * texel), float(square)), 0.0).w;
	vec2 way = vec2(cos(turn), sin(turn));
	for (int i = -BAND; i < 5; i++) {
		vec4 there = textureLod(breaks, vec3((at_foam - way * (float(i) * STEP_M * spill)) / (float(side) * texel), float(square)), 0.0);
		int k = (i + BAND) % BAND;
		float before = ahead[k];
		ahead[k] = there.y;
		if (i < 0) {
			continue;
		}
		float reach = (1.0 + 7.0 * there.z) * (0.4 + 1.2 * spot) * spill;
		float come = there.y * (1.0 - before) * (1.0 - smoothstep(0.6 * reach, reach + 0.6, float(i) * STEP_M * spill));
		large = come > breaking ? there.z : large;
		breaking = max(breaking, come);
	}
	// Holes open by themselves: in some spots it goes three times as fast as in others. A large breaker's foam lasts longer.
	float slow = lasts * mix(0.45, 1.5, spot) * mix(0.6, 0.9, max(now.w, large));
	float old = slow * 1.3 * (2.2 + 2.3 * streaks);    // in a storm old foam is drawn out into lines, which last
	now.w = mix(now.w, large, smoothstep(0.0, 0.3, breaking - now.y + 0.1));
	// --- the foam after dt seconds (tests/sea_test.gd turns this into GDScript) ---
	now.x = max(now.x * exp(-dt / 0.12), breaking);
	now.y = max(now.y * exp(-dt / slow), breaking);
	now.z = max(now.z * exp(-dt / old), now.y * 0.8);
	// --- end ---
	imageStore(foam, ivec3(to, square), now);
}
"""

var moved := Texture2DArrayRD.new()
var slopes := Texture2DArrayRD.new()
var pulled := Texture2DArrayRD.new()
var breaks := Texture2DArrayRD.new()
var foam := Texture2DArrayRD.new()
var curls: Array[Vector4] = [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]    ## curl_at and curl_is of sea_waves.gdshaderinc, twice (SeaCurls).
var curls_from := Vector2.ZERO       ## And curl_from.
var ready: bool = false              ## The pictures are there.
var spills: float = 1.0              ## (Full Throttle Flux) Times how far white water comes down the front of a wave: for seas higher than the world builder's. Before `prepare`.

var _rd: RenderingDevice
var _rids: Array[RID] = []           # to free, the last made first
var _shaders: Array[RDShaderSPIRV] = []
var _pipes: Array[RID] = []
var _sets: Array[RID] = []           # one for each smaller copy
var _break_set: RID
var _foam_set: RID
var _waves: RID
var _about: RID
var _pictures: Array[RID] = []       # moved, slopes, pulled, breaks, foam
var _seen: int = -1                  # SeaWaves.changed when the numbers were last sent
var _clock: float = NAN
var _slid := Vector2.ZERO
var _middles: Array[Vector2i] = [Vector2i.ZERO, Vector2i.ZERO, Vector2i.ZERO]   # each square's, in its own texels
var _waited: Array[float] = [0.0, 0.0, 0.0]     # seconds since each square was drawn
var _turn: int = 1                              # which of the wider two was drawn last
var _made: bool = false                         # on the render thread: everything is there


## Turns the shaders into what the graphics card takes, which needs some milliseconds: any thread. False where there's no RenderingDevice.
func prepare() -> bool:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return false
	var wide := PackedStringArray()
	for tile in SeaWaves.TILES:
		wide.append("%.1f" % tile.wide)
	var waves := (load(SHADER) as ShaderInclude).code
	var coast := (load(COAST) as ShaderInclude).code
	var gusts := (load(GUSTS) as ShaderInclude).code
	var part := RegEx.create_from_string("(?m)^uniform .*$").sub(waves.get_slice("// --- the foam's shader", 1).get_slice("// --- end ---", 0), "", true)
	var shared := "\n".join([_function(gusts, "float gust_hash"), _function(gusts, "float gust_noise"), "const int SEA_TILES = 4;\nconst float SEA_PERIOD = %s;\nconst float SEA_TURN = 6.28318530718;" % SeaWaves.PERIOD,
			_function(coast, "float sea_high"), _function(coast, "float sea_run_up"), _function(coast, "float sea_front"), _function(coast, "float sea_angle"), _function(coast, "float sea_size"), "//" + part,
			_function(waves, "vec4 sea_place"), _function(coast, "vec2 sea_shelter")])
	var plunging := RegEx.create_from_string("(?m)^uniform .*$").sub(waves.get_slice("// --- curls", 1).get_slice("// --- end of curls", 0), "", true)
	shared += "\n//" + plunging
	for code: String in [TILES_GLSL.replace("@WIDE@", ", ".join(wide)).replace("@EACH@", str(SeaWaves.EACH)),
			BREAK_GLSL.replace("@SQUARES@", SQUARES_GLSL).replace("@SHARED@", shared), FOAM_GLSL.replace("SPILLS", "%.3f" % spills).replace("@SQUARES@", SQUARES_GLSL).replace("@SHARED@", _function(gusts, "float gust_hash") + _function(gusts, "float gust_noise"))]:
		var source := RDShaderSource.new()
		source.source_compute = code
		var made := _rd.shader_compile_spirv_from_source(source)
		if made.compile_error_compute != "":
			push_error("The sea's shader: " + made.compile_error_compute)
			return false
		_shaders.append(made)
	return true


static func _function(code: String, start: String) -> String:
	var from := code.find("\n" + start + "(")
	return code.substr(from, code.find("\n}\n", from) + 3 - from)


## Each frame, on the main thread. `eye`: where the camera is, x and z.
func update(waves: SeaWaves, eye: Vector2) -> void:
	if _shaders.is_empty():
		return
	var numbers := PackedByteArray()
	var about := PackedByteArray()
	if _seen != waves.changed:
		_seen = waves.changed
		numbers = waves.for_tiles().to_byte_array()
		about = _numbers(waves).to_byte_array()
	var dt := waves.clock - _clock
	_clock = waves.clock
	var anew := is_nan(dt) or dt < 0.0 or dt > 1.0
	if not anew:
		_slid += waves.foam_way() * (SLIDES * dt)
		@warning_ignore("integer_division")
		anew = (_middle(0, eye - _slid) - _middles[0]).length_squared() > (FOAM_SIDE / 2) ** 2
	var steps: Array[float] = []      # the parts of LOOP_S at which the waves are drawn
	var beats := PackedVector2Array()     # and where the coast's are then
	var squares: Array[PackedInt32Array] = []    # each square of foam to draw, the widest first: the others start from it
	var waited := PackedFloat32Array()
	if anew:
		for k in roundi(PAST_S / PAST_STEP_S):
			steps.append(SeaWaves.part_at(_clock - PAST_S + k * PAST_STEP_S))
			beats.append(SeaWaves.beat_at(_clock - PAST_S + k * PAST_STEP_S))
	steps.append(SeaWaves.part_at(_clock))
	beats.append(SeaWaves.beat_at(_clock))
	_turn = 3 - _turn
	for square: int in [2, 1, 0]:
		_waited[square] = PAST_STEP_S if anew else _waited[square] + dt
		if square > 0 and square != _turn and not anew:    # the wider two by turns
			continue
		var middle := _middle(square, eye - _slid)
		var was := middle if anew else _middles[square]
		squares.append(PackedInt32Array([square, middle.x, middle.y, was.x, was.y]))
		waited.append(_waited[square])
		_middles[square] = middle
		_waited[square] = 0.0
	RenderingServer.call_on_render_thread(_draw.bind(numbers, about, steps, beats, squares, waited, _slid, anew, waves.textures, curls.duplicate(), curls_from))
	if not ready and _made:
		ready = true
		for k in 5:
			_textures()[k].texture_rd_rid = _pictures[k]


static func _middle(square: int, eye: Vector2) -> Vector2i:
	return Vector2i((eye / TEXEL_M[square]).round())


## What the sea's material needs each frame.
func push(to: ShaderMaterial) -> void:
	to.set_shader_parameter(&"sea_foam_at", Vector4(_slid.x, _slid.y, _middles[0].x * TEXEL_M[0], _middles[0].y * TEXEL_M[0]))


## Once, when `ready`.
func give(to: ShaderMaterial) -> void:
	to.set_shader_parameter(&"sea_move_tex", moved)
	to.set_shader_parameter(&"sea_slope_tex", slopes)
	to.set_shader_parameter(&"sea_pull_tex", pulled)
	to.set_shader_parameter(&"sea_foam_tex", foam)
	to.set_shader_parameter(&"sea_break_tex", breaks)     # only the spray reads it


## Lets go of everything on the graphics card. `from`: the materials that had it.
func free_all(all: Array[ShaderMaterial]) -> void:
	for what: StringName in [&"sea_move_tex", &"sea_slope_tex", &"sea_pull_tex", &"sea_break_tex", &"sea_foam_tex"]:
		for from in all:
			from.set_shader_parameter(what, null)
	for each in _textures():
		each.texture_rd_rid = RID()
	ready = false
	_shaders.clear()
	if not _rids.is_empty():
		RenderingServer.call_on_render_thread(_free.bind(_rd, _rids))
		_rids = []


func _textures() -> Array[Texture2DArrayRD]:
	return [moved, slopes, pulled, breaks, foam]


static func _free(rd: RenderingDevice, rids: Array[RID]) -> void:
	for k in range(rids.size() - 1, -1, -1):
		rd.free_rid(rids[k])


func _numbers(waves: SeaWaves) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for each: Vector4 in waves.for_foam():
		out.append_array([each.x, each.y, each.z, each.w])
	return out


# === on the render thread ===

func _keep(rid: RID) -> RID:
	_rids.append(rid)
	return rid


func _set_up(numbers: PackedByteArray, about: PackedByteArray, places: Array[Texture2D]) -> void:
	for code in _shaders:
		var shader := _keep(_rd.shader_create_from_spirv(code))
		_pipes.append(_keep(_rd.compute_pipeline_create(shader)))
	_waves = _keep(_rd.storage_buffer_create(numbers.size(), numbers))
	_about = _keep(_rd.storage_buffer_create(about.size(), about))
	for k in 5:
		var square := k > 2
		var format := RDTextureFormat.new()
		format.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
		format.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		format.width = FOAM_SIDE if square else SIDE
		format.height = format.width
		format.array_layers = 3 if square else 4
		format.mipmaps = 1 if square else LEVELS
		format.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		_pictures.append(_keep(_rd.texture_create(format, RDTextureView.new())))
	for level in LEVELS:
		var uniforms: Array[RDUniform] = [_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 3, [_waves])]
		for k in 3:
			var copy := _keep(_rd.texture_create_shared_from_slice(RDTextureView.new(), _pictures[k], 0, level, 1, ALL_LAYERS))
			uniforms.append(_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, k, [copy]))
		_sets.append(_keep(_rd.uniform_set_create(uniforms, _rids[0], 0)))
	var samplers: Array[RID] = []
	for k in 2:
		var state := RDSamplerState.new()
		state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		state.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT if k == 0 else RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		state.repeat_v = state.repeat_u
		samplers.append(_keep(_rd.sampler_create(state)))
	const PICTURE := RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	var all: Array[RDUniform] = [_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 0, [_about]), _uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 1, [_pictures[3]]),
			_uniform(PICTURE, 2, [samplers[0], _pictures[1]]), _uniform(PICTURE, 3, [samplers[0], _pictures[2]])]
	for k in 3:
		all.append(_uniform(PICTURE, 4 + k, [samplers[1], RenderingServer.texture_get_rd_texture(places[k].get_rid())]))
	_break_set = _keep(_rd.uniform_set_create(all, _rids[2], 0))
	_foam_set = _keep(_rd.uniform_set_create([_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 0, [_about]),
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 1, [_pictures[4]]), _uniform(PICTURE, 2, [samplers[0], _pictures[3]])] as Array[RDUniform], _rids[4], 0))


static func _uniform(kind: RenderingDevice.UniformType, binding: int, ids: Array[RID]) -> RDUniform:
	var out := RDUniform.new()
	out.uniform_type = kind
	out.binding = binding
	for id in ids:
		out.add_id(id)
	return out


func _draw(numbers: PackedByteArray, about: PackedByteArray, steps: Array[float], beats: PackedVector2Array, squares: Array[PackedInt32Array], waited: PackedFloat32Array, slid: Vector2,
		anew: bool, places: Array[Texture2D], curl: Array[Vector4], from: Vector2) -> void:
	if not _made:
		_set_up(numbers, about, places)
		_made = true
	elif not numbers.is_empty():
		_rd.buffer_update(_waves, 0, numbers.size(), numbers)
		_rd.buffer_update(_about, 0, about.size(), about)
	for n in steps.size():
		var list := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(list, _pipes[0])
		for level in LEVELS:
			var side := SIDE >> level
			_rd.compute_list_bind_uniform_set(list, _sets[level], 0)
			_rd.compute_list_set_push_constant(list, PackedFloat32Array([side, steps[n], 0.0 if level == 0 else 1.0, 0.0]).to_byte_array(), 16)
			@warning_ignore("integer_division")
			var groups := maxi(side / 8, 1)
			_rd.compute_list_dispatch(list, groups, groups, 4)
		_rd.compute_list_end()
		for k in squares.size():     # a list each: what one writes the next reads
			var push := squares[k].slice(1).to_byte_array()
			push.append_array(PackedFloat32Array([slid.x, slid.y, TEXEL_M[squares[k][0]], waited[k]]).to_byte_array())
			push.append_array(PackedInt32Array([squares[k][0], int(anew and n == 0), FOAM_SIDE, 0]).to_byte_array())
			push.append_array(PackedFloat32Array([beats[n].x, beats[n].y, from.x, from.y]).to_byte_array())
			var ago := (steps.size() - 1 - n) * PAST_STEP_S
			for each: int in [0, 2]:
				push.append_array(PackedFloat32Array([curl[each].x, curl[each].y, curl[each].z, curl[each].w, curl[each + 1].x, curl[each + 1].y - ago, curl[each + 1].z, curl[each + 1].w]).to_byte_array())
			for what in 2:
				list = _rd.compute_list_begin()
				_rd.compute_list_bind_compute_pipeline(list, _pipes[1 + what])
				_rd.compute_list_bind_uniform_set(list, _foam_set if what == 1 else _break_set, 0)
				_rd.compute_list_set_push_constant(list, push, push.size())
				@warning_ignore("integer_division")
				_rd.compute_list_dispatch(list, FOAM_SIDE / 8, FOAM_SIDE / 8, 1)
				_rd.compute_list_end()
