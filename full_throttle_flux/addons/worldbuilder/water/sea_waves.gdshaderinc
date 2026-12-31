// The sea's waves, for the vertices and the pixels of water_body.gdshaderinc. SeaWaves (sea_waves.gd) fills the uniforms and
// works out the same heights on the CPU: change one, change both (tests/sea_test.gd turns this file's lifts into GDScript
// and compares them, so they keep to plain `type name = ...;` lines, one statement a line).
//
// Two things add up:
//   the open sea    SeaWaves.WAVES Gerstner waves in SEA_TILES groups. Every wave fits its group's square a whole number of times, so a
//                   group is a picture that repeats: SeaTiles draws them each frame, and here they're only read. No two squares have a
//                   size or a direction in common, so together they don't repeat within sight. Tile 0 is the swell, the others are the
//                   wind's waves: long, middling and short. They go where the wind goes, whatever lies there, and fade where it's shallow.
//                   Short ones grow on the crests of longer ones and die in their troughs (sea_crowded), and high crests hang forward (sea_leaned)
//   the coast       one train of waves along `arrive`, the seconds a wave still needs to the shore (WaterMap.arrive). Its crests are
//                   lines of equal arrival, so they turn toward every shore, come closer together and slow down as it gets
//                   shallow. They rise, break where they're too high for the depth, and run up the shore. The swell
//                   hands over to it (`inshore`)
//
// Where the open sea breaks is one number (sea_breaking): how far a crest is pinched together in its tightest direction. White crests,
// foam, spray (WaterDrawn) and the light in thin crests all come from it. SeaTiles keeps it in pictures with the foam it leaves.
//
// A place in the sea ("place"): x depth in metres (below 0 on land), y `arrive` (below 0 on land), zw the way to the shore, whose length
// is below 1 where the sea is to be calm (mouths of channels, and where two shores' waves meet).

const int SEA_TILES = 4;

#include "res://addons/worldbuilder/water/sea_coast.gdshaderinc"

uniform vec4 sea_turn_c = vec4(1.0);   // how each tile's square is turned: cosines and sines
uniform vec4 sea_turn_s = vec4(0.0);

// How fast the coast's waves go where it's `depth` deep, m/s.
float sea_speed(float depth) {
	float wet = max(depth, 0.3) * 0.05570;
	return 13.2706 * pow(tanh(pow(wet, 0.75)), 0.666667);
}

// --- the foam's shader (sea_tiles.gd) has these too, up to the next mark ---

const vec4 SEA_WIDE = vec4(787.0, 1873.0, 431.0, 83.0);   // how wide the tiles are, metres (SeaWaves.TILES)
const vec4 SEA_LONG = vec4(95.0, 150.0, 45.0, 10.0);      // how long their waves are, about
const vec4 SEA_NEAR = vec4(1.0, 0.7, 0.5, 0.85);          // how high they are near the island, against far out

// 0 out at sea, 1 near the coast, where its own waves take over: the further out, the bigger the surf.
float sea_inshore(float arrive) {
	float big = min(sea_surf, 1.0);
	return 1.0 - smoothstep(9.0 + 4.0 * big, 22.0 + 12.0 * big, arrive);
}

// How much there is of each tile's waves at a place. `open`: metres of open water upwind, `swell`: the swell's share 0..1.
vec4 sea_shares(vec4 place, float open, float swell) {
	float inshore = sea_inshore(place.y);
	float still = mix(1.0, smoothstep(0.0, 0.8, length(place.zw)), inshore);
	vec4 need = SEA_LONG * 12.0;
	vec4 share = vec4(open) / (vec4(open) + need) * (vec4(1.0) + need / 4000.0);
	float big = min(sea_surf, 1.0);
	share *= mix(mix(SEA_NEAR, vec4(1.0), 0.5 * big), vec4(1.0), smoothstep(26.0, 85.0, place.y));
	float given = 1.0 - 0.8 * big * inshore;
	share.y *= given;
	share.z *= given;
	share.x = swell * (1.0 - inshore);
	vec4 deep = clamp(vec4(place.x * (3.8 + 2.5 * big)) / SEA_LONG, vec4(0.0), vec4(1.0));
	return share * deep * still;
}

uniform vec4 sea_crowd = vec4(1.0, 1.0, 0.0, 0.0);   // x: 1 / how high tiles 0 and 1 are, root mean square, y: tiles 0 to 2, z: how much shorter waves crowd onto their crests, w: how far crests hang forward, metres
uniform vec2 sea_way = vec2(1.0, 0.0);               // where the wind blows to
uniform vec2 sea_breaks = vec2(9.0, 10.0);           // how far a crest is pinched when it starts to break, and when all of it does
uniform vec4 sea_usual = vec4(0.0);                  // each tile's squeeze far out, root mean square

// How many times as high shorter waves are on water that longer ones lift `high`. `per`: 1 / how high those are.
float sea_crowded(float high, float per) {
	float q = clamp(high * per, -2.5, 1.7);
	return exp(sea_crowd.z * (q - 0.5 * sea_crowd.z));
}

// How many metres a crest `high` metres up hangs forward.
float sea_leaned(float high) {
	float q = clamp(high * sea_crowd.y, 0.0, 4.0);
	return sea_crowd.w * q * q;
}

// The same for each metre it rises.
float sea_leaning(float high) {
	float q = clamp(high * sea_crowd.y, 0.0, 4.0);
	return 2.0 * sea_crowd.w * sea_crowd.y * q * (1.0 - step(4.0, q));
}

// How far the surface is pinched together in its tightest direction. 0: not at all, 1: a sharp peak, more: folded over. `pull`: how much the
// waves' way sideways changes along x, along z and across, `rise`: how the water at rest rises along x and z.
float sea_pinched(vec3 pull, vec2 rise, float high) {
	float over = sea_leaning(high);
	float a = pull.x + over * sea_way.x * rise.x;
	float c = pull.y + over * sea_way.y * rise.y;
	float o = pull.z + 0.5 * over * (sea_way.x * rise.y + sea_way.y * rise.x);
	return sqrt(0.25 * (a - c) * (a - c) + o * o) - 0.5 * (a + c);
}

// How far is far enough to break, against far out: less where the sea is lower, so that as much of it breaks, but not in sheltered water.
float sea_breaks_here(vec4 share) {
	vec3 usual = sea_usual.xyz;
	return clamp(length(usual * share.xyz) / max(length(usual), 1e-4), 0.3, 1.0);
}

// How much of a breaking crest the white water may start from, 0..1: not the steep water below it, which is as tightly pinched when the
// breaker is a large one. The white water comes down there by itself. `rise`: as above.
float sea_near_crest(vec2 rise) {
	return smoothstep(-0.42, -0.22, dot(rise, sea_way));
}

// 1 in the sea and where its waves still run up the land, 0 further inland. Big surf runs up further.
float sea_ends(float arrive) {
	float big = min(sea_surf, 1.0);
	return 1.0 - smoothstep(2.2 + 2.0 * big, 3.2 + 2.6 * big, -arrive);
}

// The height `tall`, held down to about `most`.
float sea_held(float tall, float most) {
	float a = tall * tall;
	float b = most * most;
	return tall * most / sqrt(sqrt(a * a + b * b) + 1e-6);
}

// The coast's wave at a place. x: its angle (rising through the middle at 0), y: how high this very wave is, z: how high they are on
// average, w: how broken it is, 0..1.
vec4 sea_breaker(vec2 xz, vec4 place, float high) {
	float depth = place.x;
	float angle = sea_angle(xz, depth, place.y, high);
	float size = sea_size(xz, floor(angle / SEA_TURN + 0.25) + sea_beat.y);
	float shoal = clamp(pow(9.0 / max(depth, 0.5), 0.25), 1.0, 1.5);
	float most = 0.78 * max(depth, 0.0);
	float run_up = sea_run_up(high) * (1.0 - smoothstep(0.0, 1.1 * high + 0.1, depth)) * sea_ends(place.y);
	float tall = sea_held(high * shoal * size, most) + run_up * size;
	float usual = sea_held(high * shoal * 0.85, most) + run_up * 0.85;
	float rough = smoothstep(0.0, 0.2, sea_surf);
	float broken = smoothstep(mix(0.7, 0.85, rough), mix(1.5, 1.25, rough), high * shoal * size / (most + 0.05));
	return vec4(angle, tall, usual, broken);
}

// How hard the coast's wave breaks at a place, 0..1: on its front and over its crest, from where it's too high for the depth to where it has
// run up the shore. It goes into the same picture as the open sea's (SeaTiles.BREAK_GLSL), so foam and spray are the same. None in a light wind, which has its own lines.
float sea_surf_breaks(vec4 wave, vec4 place) {
	float since = fract(wave.x / SEA_TURN - 0.25);
	float front = smoothstep(0.84, 0.93, since);
	float top = 1.0 - smoothstep(0.0, 0.07, since);
	float there = sea_inshore(place.y) * smoothstep(0.0, 0.8, length(place.zw)) * smoothstep(0.0, 0.2, sea_surf);
	return wave.w * max(front, top) * smoothstep(0.25, 0.8, wave.y) * there;
}

// --- end ---

// How narrow crests are and how flat the water between them: 1 a plain wave.
float sea_sharp(float depth, float high) {
	return mix(2.4, 1.0, smoothstep(1.0, 6.0, depth / (high + 0.05)));
}

// Big surf comes up the shore fast and runs back slowly. `crest`: 0..1 how high the wave is there.
float sea_drains(float crest, float angle, float depth) {
	float since = fract(angle / SEA_TURN - 0.25);
	float shallow = (1.0 - smoothstep(0.0, 1.5, depth)) * smoothstep(0.0, 0.2, sea_surf);
	return mix(crest, max(crest, 1.0 - smoothstep(0.0, 0.62, since)), shallow);
}

// --- curls: the shader only (tests/sea_test.gd and WetMap have a sea_curled and a sea_curl_sinks that do nothing) ---

// Waves that plunge (SeaCurls), two at most at a time and never close together. Only the drawn sea knows of them, not SeaWaves.
uniform vec4 curl_at = vec4(0.0);      // the middle of its crest now, x and z, and the way along it
uniform vec4 curl_is = vec4(0.0);      // x half its length, metres (0: none), y seconds since the lip was thrown where it began, z how fast that runs along the crest, m/s, w the wave's number
uniform vec4 curl_at_2 = vec4(0.0);
uniform vec4 curl_is_2 = vec4(0.0);
uniform vec2 curl_from = vec2(0.0);    // where along each the lip is thrown first, metres from its middle
const float CURL_FALLS = 0.95;         // seconds until the lip hits
const float CURL_WIDE = 6.0;           // metres to each side of where the lip is thrown first that go nearly at once with it
const float CURL_PI = 3.14159265;

// Which of the two a place belongs to, if any.
bool sea_curl_of(vec2 xz, out vec4 at, out vec4 is, out float from) {
	at = curl_at;
	is = curl_is;
	from = curl_from.x;
	vec2 off = xz - at.xy;
	if (is.x > 0.0 && abs(dot(off, at.zw)) < is.x && abs(off.x * at.w - off.y * at.z) < 45.0) {
		return true;
	}
	at = curl_at_2;
	is = curl_is_2;
	from = curl_from.y;
	off = xz - at.xy;
	return is.x > 0.0 && abs(dot(off, at.zw)) < is.x && abs(off.x * at.w - off.y * at.z) < 45.0;
}

// The angle (sea_angle) its crest has, whose number that is.
float sea_curl_turn(float number) {
	return SEA_TURN * (0.25 + mod(number - sea_beat.y + 512.0, 1024.0) - 512.0);
}

// x: seconds since the lip was thrown `along` metres from the middle (below 0: not yet), y: how much of a curl there is, 0 at the ends
vec2 sea_curl(float along, vec4 is, float from) {
	float uneven = (gust_noise(vec2(along / 5.3, is.w)) - 0.5) * 0.30 + (gust_noise(vec2(along / 1.7, is.w + 7.0)) - 0.5) * 0.12;
	float off = along - from;
	return vec2(is.y - (sqrt(off * off + CURL_WIDE * CURL_WIDE) - CURL_WIDE) / is.z + uneven, 1.0 - smoothstep(0.55, 1.0, abs(along) / max(is.x, 0.01)));
}

// How steep its front has become, 0..1.
float sea_curl_steep(vec2 curl) {
	return curl.y * smoothstep(-1.7, 0.1, curl.x) * (1.0 - smoothstep(CURL_FALLS + 0.2, CURL_FALLS + 1.8, curl.x));
}

// The coast wave's angle, with the front of a plunging wave drawn together toward its crest.
float sea_curled(vec2 xz, float angle) {
	vec4 at;
	vec4 is;
	float from;
	if (!sea_curl_of(xz, at, is, from)) {
		return angle;
	}
	float turn = sea_curl_turn(is.w);
	float ahead = (turn - angle) / CURL_PI;     // 0 at the crest, 1 in the trough before it
	if (ahead <= 0.0 || ahead >= 1.0) {
		return angle;
	}
	float steep = sea_curl_steep(sea_curl(dot(xz - at.xy, at.zw), is, from));
	return turn - CURL_PI * (1.0 - pow(1.0 - ahead, 1.0 + 3.6 * steep));
}

// Under the curl's own mesh the sea lies a little lower, so that its coarser triangles don't stick out. Metres: above 0 all over the curl's front.
float sea_curl_sinks(vec2 xz, float angle) {
	vec4 at;
	vec4 is;
	float from;
	if (!sea_curl_of(xz, at, is, from)) {
		return 0.0;
	}
	float ahead = (sea_curl_turn(is.w) - angle) / CURL_PI;
	float steep = sea_curl_steep(sea_curl(dot(xz - at.xy, at.zw), is, from));
	float there = 0.001 * steep * step(0.0, ahead) * step(ahead, 1.0);
#ifdef WATER_CURL
	return there;
#else
	return there + 1.1 * min(steep * 2.0, 1.0) * smoothstep(-0.14, -0.04, ahead) * (1.0 - smoothstep(0.16, 0.28, ahead));
#endif
}

// How much of its white water a wave may have: none where its lip is still to land.
float sea_curl_lets(vec2 xz, float angle) {
	vec4 at;
	vec4 is;
	float from;
	if (!sea_curl_of(xz, at, is, from) || abs(sea_curl_turn(is.w) - angle) > CURL_PI) {
		return 1.0;
	}
	vec2 curl = sea_curl(dot(xz - at.xy, at.zw), is, from);
	return mix(1.0, smoothstep(CURL_FALLS - 0.1, CURL_FALLS + 0.25, curl.x), smoothstep(0.0, 0.25, curl.y));
}

// --- end of curls ---

// How far the coast's waves move a place: x and z along the ground, y up.
vec3 sea_coast_lift(vec2 xz, vec4 place, float high) {
	float share = sea_inshore(place.y) * smoothstep(0.0, 0.8, length(place.zw));
	vec4 wave = sea_breaker(xz, place, high);
	float sharp = sea_sharp(place.x, high);
	float sinks = sea_curl_sinks(xz, wave.x);
	wave.x = sea_curled(xz, wave.x);
	float crest = sea_drains(pow(0.5 + 0.5 * sin(wave.x), sharp), wave.x, place.x);
	float up = wave.y * crest - wave.z * 0.5 * pow(sharp, -0.43) - sinks;
	if (sinks > 0.0) {
		up = max(up, -0.5 * place.x);      // the wider trough before a steep front would lay the bed bare
	}
	float on = 0.45 * wave.y * (crest - 0.4);
	return vec3(place.z * on, up, place.w * on) * share;
}

// Where in its tile a place is, in tiles. `wide`: the tile's width, `turn`: its cosine and sine.
vec2 sea_in_tile(float wide, vec2 turn, vec2 xz) {
	return vec2(turn.x * xz.x + turn.y * xz.y, turn.x * xz.y - turn.y * xz.x) / wide;
}

// --- only the shader, up to the next mark ---

const float SEA_REACH = 2000.0;    // metres to the camera: further off the mesh lies flat (WaterSurfaces.SEA_RINGS)

// What SeaTiles draws, a layer for each tile, with smaller copies. Those leave out the waves that are too fine for them.
uniform sampler2DArray sea_move_tex : hint_default_black, repeat_enable, filter_linear_mipmap;    // how far the waves move a place, x y z
uniform sampler2DArray sea_slope_tex : hint_default_black, repeat_enable, filter_linear_mipmap_anisotropic;   // xy how it rises along x and z, z that squared
                                                              // with what's left out, w how much crests are squeezed together
uniform sampler2DArray sea_pull_tex : hint_default_black, repeat_enable, filter_linear_mipmap;    // xyz: how much the way sideways changes along x, along z and across, w how high it is
// The foam: where it is, by the place at rest, in three squares round the camera (SeaTiles.TEXEL_M). x: breaking now, y: fresh, z: old, w: how large the breaker was
uniform sampler2DArray sea_foam_tex : hint_default_black, repeat_enable, filter_linear;
uniform vec4 sea_foam_at = vec4(0.0);      // xy: how far the foam has drifted, zw: the squares' middle, without the drift
uniform vec4 sea_foam_far = vec4(0.0);     // beyond the squares: its mean
uniform vec4 sea_tilt = vec4(0.0);         // how much each tile's waves tilt the sea, squared
uniform float sea_tall = 1.0;              // how high a high crest is far out, metres
uniform float sea_streaks = 0.0;           // 0..1 how much lingering foam lies in lines along the wind

vec4 sea_cubic(float f) {    // Catmull-Rom: goes through the points
	return vec4(f * (-0.5 + f * (1.0 - 0.5 * f)), 1.0 + f * f * (-2.5 + 1.5 * f), f * (0.5 + f * (2.0 - 1.5 * f)), f * f * (-0.5 + 0.5 * f));
}

vec3 sea_row(int tile, ivec2 from, int side, vec4 across) {
	ivec2 most = ivec2(side - 1);
	return texelFetch(sea_move_tex, ivec3(from & most, tile), 0).xyz * across.x + texelFetch(sea_move_tex, ivec3((from + ivec2(1, 0)) & most, tile), 0).xyz * across.y
			+ texelFetch(sea_move_tex, ivec3((from + ivec2(2, 0)) & most, tile), 0).xyz * across.z + texelFetch(sea_move_tex, ivec3((from + ivec2(3, 0)) & most, tile), 0).xyz * across.w;
}

vec3 sea_moved_by(int tile, float wide, vec2 turn, vec2 xz, float reach) {
	vec2 uv = sea_in_tile(wide, turn, xz);
	int side = textureSize(sea_move_tex, 0).x;
	float texel = wide / float(side);
	float cell = reach / 32.0;        // about how wide the mesh's cells are there
	if (cell > texel || reach > 60.0) {
		return textureLod(sea_move_tex, vec3(uv, float(tile)), log2(max(cell / texel, 1.0))).xyz;
	}
	// Near by it's to be where the game thinks it is: a curve through the points instead of straight lines between them.
	vec2 p = uv * float(side) - 0.5;
	vec2 first = floor(p);
	vec4 across = sea_cubic(p.x - first.x);
	vec4 along = sea_cubic(p.y - first.y);
	ivec2 from = ivec2(first) - 1;
	return sea_row(tile, from, side, across) * along.x + sea_row(tile, from + ivec2(0, 1), side, across) * along.y
			+ sea_row(tile, from + ivec2(0, 2), side, across) * along.z + sea_row(tile, from + ivec2(0, 3), side, across) * along.w;
}

vec3 sea_moved(int tile, vec2 xz, float reach) {    // (a vector asked for its `tile`th number is slow)
	switch (tile) {
		case 0:
			return sea_moved_by(0, SEA_WIDE.x, vec2(sea_turn_c.x, sea_turn_s.x), xz, reach);
		case 1:
			return sea_moved_by(1, SEA_WIDE.y, vec2(sea_turn_c.y, sea_turn_s.y), xz, reach);
		case 2:
			return sea_moved_by(2, SEA_WIDE.z, vec2(sea_turn_c.z, sea_turn_s.z), xz, reach);
		default:
			return sea_moved_by(3, SEA_WIDE.w, vec2(sea_turn_c.w, sea_turn_s.w), xz, reach);
	}
}

// --- end ---

// How far the open sea's waves move a place. `reach`: metres to the camera: waves the mesh is too coarse for there are left out.
vec3 sea_open_lift(vec2 xz, vec4 place, float open, float swell, float reach) {
	vec4 share = sea_shares(place, open, swell);
	vec3 lift = sea_moved(0, xz, reach) * share.x;
	lift += sea_moved(1, xz, reach) * share.y;
	lift += sea_moved(2, xz, reach) * (share.z * sea_crowded(lift.y, sea_crowd.x));
	lift += sea_moved(3, xz, reach) * (share.w * sea_crowded(lift.y, sea_crowd.y));
	float over = sea_leaned(lift.y);
	lift += vec3(sea_way.x * over, 0.0, sea_way.y * over);
	return lift;
}

// Both, at a place at rest. Beyond the shore the sea sinks away, so that it's never seen on low land behind it.
vec3 sea_lift(vec2 xz, vec4 place, float open, float swell, float reach) {
	vec3 lift = sea_open_lift(xz, place, open, swell, reach);
	vec3 coast = sea_coast_lift(xz, place, sea_high(open, swell)) * (1.0 - smoothstep(600.0, 1000.0, reach));
	return lift + coast - vec3(0.0, (1.5 + min(sea_surf, 1.0)) * (1.0 - sea_ends(place.y)), 0.0);
}

// --- from here on only the shader ---

vec4 sea_place(vec2 xz) {
	vec2 uv = (xz - sea_at.xy) / sea_at.z;
	vec4 place = texture(sea_map, uv);
	// past the map's edge it gets deeper, and no shore is near
	float beyond = length(max(abs(uv - 0.5) - 0.5, 0.0)) * sea_at.z;
	place.x += beyond * 0.06;
	place.y += beyond * 0.08;
	return place;
}

// The crest of the first curl, `along` metres from its middle: where it is at rest, the way ashore and (`high`) how high the wave is.
void curl_crest(float along, out vec2 crest, out vec2 way, out vec2 shelter, out float high) {
	crest = curl_at.xy + curl_at.zw * along;
	way = vec2(-curl_at.w, curl_at.z);
	shelter = sea_shelter(crest);
	float coast = sea_high(shelter.x, shelter.y);
	float turn = sea_curl_turn(curl_is.w);
	high = 0.0;
	for (int i = 0; i < 4; i++) {      // crests are bent
		vec4 place = sea_place(crest);
		vec4 wave = sea_breaker(crest, place, coast);
		way = normalize(mix(way, normalize(place.zw + 1e-5), 0.5));
		crest += way * clamp((wave.x - turn) * SEA_PERIOD * sea_speed(place.x) / (SEA_TURN * 1.3), -6.0, 6.0);
		high = wave.y;
	}
}

// Where the lip leaves the crest, metres before it and over it.
vec2 curl_root(float high, float steep) {
	return vec2(0.58, 0.03) * high * steep;
}

// How fast it flies ahead there, and how strongly it falls: down in CURL_FALLS seconds.
vec2 curl_flies(float along, float high, float ends) {
	return vec2(high / CURL_FALLS * ends * (0.85 + 0.4 * gust_noise(vec2(along / 3.1, curl_is.w + 3.0))), 1.84 * high / (CURL_FALLS * CURL_FALLS));
}

// Foam at a place at rest, as in sea_foam_tex.
vec4 sea_foam(vec2 xz) {
	vec2 at_foam = xz - sea_foam_at.xy;
	vec2 off = abs(at_foam - sea_foam_at.zw);
	float which = log2(max(max(off.x, off.y), 1.0) / 120.0) * 0.5 + 1.0;    // SeaTiles: each square is four times as wide as the one before
	if (which >= 3.0) {
		return sea_foam_far;
	}
	float square = floor(max(which, 0.0));
	float wide = 256.0 * exp2(2.0 * square);
	vec4 foam = texture(sea_foam_tex, vec3(at_foam / wide, square));
	float next = smoothstep(0.5, 1.0, which - square);
	if (next > 0.0) {
		foam = mix(foam, square > 1.5 ? sea_foam_far : texture(sea_foam_tex, vec3(at_foam / (wide * 4.0), square + 1.0)), next);
	}
	return foam;
}

// One tile's part of sea_face: xy the slopes, z what's unseen, squared, w how much it's squeezed.
vec4 sea_face_of(float tile, float wide, vec2 turn, vec2 xz, vec2 across, vec2 along, float away, float share, float tilt) {
	// Where a tile is seen too many times over, its repeat would show: there it only makes the surface rougher. The short waves' first,
	// whose square lies side by side even straight below someone high up.
	float shown = 1.0 - smoothstep(2.0, tile > 2.5 ? 5.0 : 10.0, away / wide);
	if (shown <= 0.0 || share < 1e-3) {
		return vec4(0.0, 0.0, tilt * share * share, 0.0);
	}
	vec4 face = textureGrad(sea_slope_tex, vec3(sea_in_tile(wide, turn, xz), tile), sea_in_tile(wide, turn, across), sea_in_tile(wide, turn, along));
	return vec4(face.xy * shown, max(face.z - dot(face.xy, face.xy) * shown * shown, 0.0) * share, face.w * shown) * share;
}

// How one tile pulls the water together, for sea_face: as in sea_pull_tex.
vec4 sea_pull_of(float tile, float wide, vec2 turn, vec2 xz, vec2 across, vec2 along, float away, float share) {
	float shown = (1.0 - smoothstep(2.0, 10.0, away / wide)) * (1.0 - smoothstep(150.0, 300.0, away));    // further off nobody sees how crests are shaped
	if (shown <= 0.0 || share < 1e-3) {
		return vec4(0.0);
	}
	return textureGrad(sea_pull_tex, vec3(sea_in_tile(wide, turn, xz), tile), sea_in_tile(wide, turn, across), sea_in_tile(wide, turn, along)) * (share * shown);
}

// What the waves look like at a place, for a pixel that's `across` wide and `along` long there (metres, x and z). `slope`: how the surface rises along x and z, `rest`: how
// steep (root mean square) what's too small for the pixel is, `away`: metres to the eye, `white`: foam of the open sea's crests, as in sea_foam_tex, `surf`: x the foam of
// the coast's waves, y how hard the sea beats on what stands in it, in metres, `crest`: x how near the water is to breaking (1: it does), y how tightly it's pulled together (1: as at rest, less: stretched).
void sea_face(vec2 xz, vec4 place, vec2 shelter, vec2 across, vec2 along, float away, out vec2 slope, out float rest, out vec4 white, out vec2 surf, out vec2 crest) {
	vec4 share = sea_shares(place, shelter.x, shelter.y);
	vec4 one = sea_face_of(0.0, SEA_WIDE.x, vec2(sea_turn_c.x, sea_turn_s.x), xz, across, along, away, share.x, sea_tilt.x)
			+ sea_face_of(1.0, SEA_WIDE.y, vec2(sea_turn_c.y, sea_turn_s.y), xz, across, along, away, share.y, sea_tilt.y);
	vec4 two = sea_face_of(2.0, SEA_WIDE.z, vec2(sea_turn_c.z, sea_turn_s.z), xz, across, along, away, share.z, sea_tilt.z);
	vec4 three = sea_face_of(3.0, SEA_WIDE.w, vec2(sea_turn_c.w, sea_turn_s.w), xz, across, along, away, share.w, sea_tilt.w);
	vec4 pull = sea_pull_of(0.0, SEA_WIDE.x, vec2(sea_turn_c.x, sea_turn_s.x), xz, across, along, away, share.x)
			+ sea_pull_of(1.0, SEA_WIDE.y, vec2(sea_turn_c.y, sea_turn_s.y), xz, across, along, away, share.y);
	vec4 pull_two = sea_pull_of(2.0, SEA_WIDE.z, vec2(sea_turn_c.z, sea_turn_s.z), xz, across, along, away, share.z);
	// as sea_open_lift puts them together: shorter waves crowd onto crests, which also makes those steeper
	float grown = sea_crowded(pull.w, sea_crowd.x);
	one.xy = one.xy * (1.0 + grown * pull_two.w * sea_crowd.z * sea_crowd.x) + two.xy * grown;
	pull += pull_two * grown;
	float grown_three = sea_crowded(pull.w, sea_crowd.y);
	float pinched = sea_pinched(pull.xyz, one.xy, pull.w);
	vec2 rise = one.xy + three.xy * grown_three;
	// The surface was moved sideways too: how it rises along x and z in the world. The short waves' squeeze counts half each way.
	float over = sea_leaning(pull.w);
	float gone = 0.5 * three.w * grown_three;
	mat2 moved = mat2(vec2(1.0 + pull.x - gone + over * sea_way.x * one.x, pull.z + over * sea_way.x * one.y), vec2(pull.z + over * sea_way.y * one.x, 1.0 + pull.y - gone + over * sea_way.y * one.y));
	float tight = moved[0].x * moved[1].y - moved[0].y * moved[1].x;
	float whole = max(tight, 0.22);      // folded water has no slope
	slope = vec2(moved[1].y * rise.x - moved[1].x * rise.y, moved[0].x * rise.y - moved[0].y * rise.x) / whole;
	slope *= min(1.0, 1.3 / max(length(slope), 1e-4));
	rest = sqrt(one.z + two.z * grown * grown + three.z * grown_three * grown_three);
	white = sea_foam(xz);
	float from = sea_breaks_here(share);
	crest = vec2(smoothstep(0.45, 1.0, pinched / (sea_breaks.x * from)), 1.0 / max(tight, 0.3));
	surf = vec2(0.0);
	float inshore = sea_inshore(place.y);
	float calm = smoothstep(0.0, 0.8, length(place.zw));
	if (inshore * calm > 0.0) {
		float high = sea_high(shelter.x, shelter.y);
		vec4 wave = sea_breaker(xz, place, high);
		float sharp = sea_sharp(place.x, high);
		float u = 0.5 + 0.5 * sin(wave.x);
		float lean = sea_front(place.x, high);
		float here = inshore * calm;
		// its angle grows with `arrive`, which shrinks by 1 / speed for every metre toward the shore
		float per_m = SEA_TURN / (SEA_PERIOD * sea_speed(place.x)) * (1.0 + lean * 0.6);
		float steep = wave.y * sharp * pow(u, sharp - 0.99) * 0.5 * cos(wave.x) * per_m;
		vec2 way = normalize(place.zw + 1e-5);
		float shows = 1.0 - smoothstep(0.4, 2.0, per_m * (abs(dot(way, across)) + abs(dot(way, along))));
		slope -= way * steep * here * shows;
		// White on the front and the crest, then left behind on the water, thinning until the next one
		float since = fract(wave.x / SEA_TURN - 0.25);   // 0 as the crest passes, 1 as the next comes
		float front = smoothstep(0.80, 0.93, since);
		surf.x = (1.0 - smoothstep(0.0, 0.2, sea_surf)) * wave.w * max(front, exp(-since * 3.0) * 0.8) * smoothstep(0.04, 0.22, wave.y) * here;
		surf.y = high * (0.3 + 0.7 * max(front, exp(-since * 4.0))) * here;
	}
}
