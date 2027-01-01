// Water thrown up where a storm's waves beat on The Drop's cliffs and on the wall of its low road (drop_storm_bursts.gd).
//
// Each place has SLOTS upright cards, and nothing is moved by particles: when a wave came, how high it throws and where each drop is by now all
// follow from the sea's clock, so it's the same from every camera and at every frame rate, and in step with the waves that are drawn.
// The pictures (tools/the_drop/make_splash.py) show how fast each drop is thrown instead of where it is. All drops of a card therefore fly their
// true way when the card is stretched by the time gone by and falls as a whole: up fast, slower, over, and down. Films tear first, then the
// fingers; drops last. The wind carries them inland, the higher ones more. The last card is mist, torn off the top.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, fog_disabled, world_vertex_coords;     // the haze is worked out once for each card

uniform sampler2D sea_map : hint_default_white, repeat_disable, filter_linear;
uniform vec3 sea_at = vec3(0.0, 0.0, 1.0);
uniform sampler2D splash_tex : hint_default_black, repeat_disable, filter_linear_mipmap_anisotropic;
uniform sampler2D ripple_tex : hint_default_black, repeat_enable, filter_linear_mipmap;
uniform vec3 land_light = vec3(1.0);       // light from the sun and all of the sky
uniform vec4 land_haze = vec4(0.0);        // the haze's colour and density
uniform float blow = 20.0;                 // the wind, m/s
uniform float far_m = 1300.0;              // none further off than this
uniform float cliff_throws = 2.9;          // times a wave's height: how high it goes up on a cliff
uniform float bright = 1.1;
uniform float wall_bright = 1.55;          // at the road: the lights along the wall shine into it
uniform float over_road : hint_range(0.0, 1.0) = 0.12;     // how much of it is left where it's blown over the road
uniform float drawn_wide = 1.5;              // WIDE in make_splash.py
uniform float drop_m = 0.055;                // half as thick as single drops are close by, metres
uniform float drop_shutter = 0.030;          // and for how many seconds of their way they're drawn

#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"
#include "res://addons/worldbuilder/water/sea_waves.gdshaderinc"

const int SLOTS = 5;       // as in drop_storm_bursts.gd
const int MIST = 4;
const float LAG[5] = float[](0.0, 0.16, 0.42, 0.10, 0.40);       // seconds after the wave
const float HIGH[5] = float[](1.0, 0.72, 0.88, 1.12, 0.62);      // times as high
const float G = 9.81;
const float DRAG = 0.22;

varying vec3 at;
varying flat vec4 about;      // x which picture, y how old, 0..1, z how thick, w how far inland the wall is: 1 at the road
varying flat vec3 lit;
varying flat vec3 foot;
varying flat vec2 inland;
varying float up01;
varying flat float shade;
varying flat float wall_top;
varying flat vec2 card_m;     // how large the card is by now
varying flat vec4 flying;     // how fast a drop flies, m/s: across at the middle, more of it to the side, more of it higher up; and up where it's not thrown
varying flat float flying_up; // and more of it higher up

// Single drops close by. The picture's own are blurred blobs as large as a hand, which look like thick snowflakes from the road. So where the
// water has come apart, drops of 5 to 15 cm, soft at the edge and most of them small, are put into fine cells of the card instead, drawn out along the way they fly. As many as
// the picture has water there, so the burst keeps its mass. Places on the card are ways a drop is thrown, so these fly their true way as well.
float fine_drops(vec2 uv, vec2 on_card, vec2 cells, float pixel_m, float age, float lasts, int salt) {
	vec2 p = uv * cells;
	vec2 c = floor(p);
	vec2 cell_m = card_m / cells;
	float h = gust_hash(c + vec2(float(salt) * 37.0, float(salt) * 11.0));
	vec2 dice = vec2(fract(h * 61.7), fract(h * 973.3));
	vec2 mid = (c + 0.5) / cells;
	vec3 water = textureLod(splash_tex, (clamp(mid, 0.03, 0.97) + on_card) * 0.5, 3.0).rgb;
	float there = step(h, water.r * 2.4 - 0.03) * (1.0 - smoothstep(-0.10, 0.10, age * lasts - water.b - 0.3 * (dice.x - 0.5)));
	if (there <= 0.0) {
		return 0.0;
	}
	vec2 v = vec2(flying.x + flying.y * (mid.x * 2.0 - 1.0) + flying.z * (1.0 - mid.y), flying.w + flying_up * (1.0 - mid.y));
	float fast = max(length(v), 0.01);
	v /= fast;
	float most = min(cell_m.x, cell_m.y) * 0.46;
	float half_long = min(fast * drop_shutter * 0.5, most * 0.9);
	float thick = min(drop_m * mix(0.5, 1.5, dice.y * dice.y), most * 0.5);
	float drawn = max(thick, pixel_m * 0.75);           // never finer than a pixel: paler instead
	vec2 room = max(cell_m * 0.5 - abs(v) * half_long - drawn, vec2(0.0));
	vec2 d = (fract(p) - 0.5) * cell_m - (dice * 2.0 - 1.0) * room;
	d.y = -d.y;
	float along = clamp(dot(d, v), -half_long, half_long);
	return (1.0 - smoothstep(0.35, 1.0, length(d - v * along) / drawn)) * min(1.0, thick / drawn) * there;
}

float one_of(vec2 p, float n) {
	return gust_hash(floor(p * 3.0) + vec2(mod(n, 512.0) * 7.0, n * 3.0));
}

void vertex() {
	foot = MODEL_MATRIX[3].xyz;
	int slot = INSTANCE_ID % SLOTS;
	float most = INSTANCE_CUSTOM.y;
	vec2 way = vec2(cos(INSTANCE_CUSTOM.x), sin(INSTANCE_CUSTOM.x));
	bool road = INSTANCE_CUSTOM.w > 0.0;      // how high over the sea the road's wall ends
	wall_top = INSTANCE_CUSTOM.w;
	vec3 to_eye = CAMERA_POSITION_WORLD - foot;
	float away = length(to_eye);
	vec2 corner = UV;
	VERTEX = foot;
	about = vec4(0.0);
	lit = vec3(0.0);
	inland = way;
	up01 = 1.0 - UV.y;
	shade = 1.0;
	card_m = vec2(1.0);
	flying = vec4(0.0);
	flying_up = 0.0;
	if (away < far_m) {
		vec2 shelter = sea_shelter(foot.xz);
		float high = sea_high(shelter.x, shelter.y);
		float turns = sea_angle(foot.xz, 0.0, sea_place(foot.xz).y, high) / SEA_TURN - 0.25 - INSTANCE_CUSTOM.z;
		float number = floor(turns) + sea_beat.y + INSTANCE_CUSTOM.z * 222.0;
		float t = (turns - floor(turns)) * SEA_PERIOD - LAG[slot];
		float dice = one_of(foot.xz, number + float(slot) * 31.0);
		float dice2 = one_of(foot.zx, number * 1.7 + float(slot) * 17.0);
		t -= 0.35 * dice2;
		// neighbours go up together, here high and there not at all, and each time in other places. The second burst at the wall is high where the
		// first was low
		float own = gust_noise(foot.xz * (road ? 0.050 : 0.034) + vec2(mod(floor(turns) + sea_beat.y, 64.0) * 3.7, 1.3));
		own = smoothstep(0.28, 0.72, INSTANCE_CUSTOM.z > 0.25 ? 1.0 - own : own);
		float throws;
		if (road) {
			throws = most * (0.58 + 0.52 * own);
		} else {
			throws = min(high * sea_size(foot.xz, number), most) * (own * 1.35 - 0.12) * cliff_throws;
		}
		throws *= HIGH[slot] * mix(0.78, 1.12, dice);
		float fast = sqrt(2.0 * G * throws) * 1.08;
		float life = 2.0 * fast / G;
		if (slot == MIST) {
			life *= 1.5;
		}
		float age = t / max(life, 0.1);
		if (t > 0.0 && age < 1.0 && throws > 2.0) {
			vec2 side = normalize(vec2(to_eye.z, -to_eye.x) + 1e-5);
			vec2 wind = sea_way * blow;
			vec2 q = vec2(corner.x * 2.0 - 1.0, 1.0 - corner.y);
			float flown = (1.0 - exp(-DRAG * t)) / DRAG;      // metres for each metre a second it was thrown with
			float fallen = G * (t - flown) / DRAG;
			vec3 p = foot;
			p.xz -= way * (road ? 2.2 : 1.2) * (0.4 + dice2);
			p.xz += vec2(-way.y, way.x) * (dice - 0.5) * 4.0;
			if (slot == MIST) {
				// it starts where the burst is at its highest, and goes with the wind
				float rise = fast * 0.75 * (1.0 - exp(-1.1 * t)) / 1.1 - 0.35 * t * t;
				float size = mix(0.22, 0.75, sqrt(age)) * throws * 0.75;
				p.xz += wind * (t - (1.0 - exp(-0.7 * t)) / 0.7) * 0.8;
				p.y += rise;
				p.xz += side * q.x * size;
				p.y += (q.y * 2.0 - 1.0) * size * 0.8;
			} else {
				float mirrored = dice2 > 0.5 ? 1.0 : -1.0;
				p.xz += side * (q.x * (fast * flown / drawn_wide * mix(0.85, 1.25, dice2) + 0.9) * mirrored);
				p.xz += wind * (t - flown) * (0.35 + 0.9 * q.y);
				p.xz -= way * fast * flown * 0.06 * q.y;          // thrown back a little by what it beat on
				p.y += q.y * fast * flown - fallen;
				float slower = exp(-DRAG * t);
				float to_side = fast / drawn_wide * mix(0.85, 1.25, dice2);
				card_m = vec2(2.0 * (to_side * flown + 0.9), fast * flown);
				flying = vec4(dot(side, wind) * 0.35 * (1.0 - slower) * mirrored, to_side * slower,
						(dot(side, wind) * 0.9 * (1.0 - slower) - dot(side, way) * fast * slower * 0.06) * mirrored, -G * (1.0 - slower) / DRAG);
				flying_up = fast * slower;
			}
			VERTEX = p;
			float near = smoothstep(7.0, 20.0, away);
			about = vec4(float(slot), age, smoothstep(0.0, 0.10, t) * near * smoothstep(2.0, 5.0, throws) * (1.0 - smoothstep(0.8 * far_m, far_m, away)), float(road));
			// those behind and those that come later are darker, so that one stands out from the other
			shade = mix(0.66, 1.10, dice2) * (slot == 1 ? 0.86 : 1.0);
			lit = vec3(0.90, 0.945, 0.955) * (land_light * 0.46 + land_haze.rgb * 0.90) * (road ? wall_bright : bright);
		}
	}
	at = VERTEX;
}

void fragment() {
	int slot = int(about.x + 0.5);
	float age = about.y;
	float away = length(VERTEX);
	float alpha;
	float ragged = 0.0;
	vec3 color;
	if (slot == MIST) {
		vec2 q = UV * 2.0 - 1.0;
		vec2 p = at.xz * 0.5 + vec2(at.y, at.y * 0.7) + foot.xz * 3.7;
		float torn = texture(ripple_tex, UV * 0.34 + foot.xz * 0.37).b * 0.6 + texture(ripple_tex, UV.yx * 0.83 + foot.zx * 0.23 - age * 0.12).a * 0.4;
		float soft = max(1.0 - dot(q, q), 0.0);
		alpha = soft * smoothstep(0.0, 0.5, torn + 0.25 * soft - mix(0.42, 0.66, age)) * mix(0.42, 0.85, about.w) * (1.0 - smoothstep(0.35, 1.0, age)) * smoothstep(0.0, 0.12, age);
		color = lit * (0.78 + 0.25 * torn);
	} else {
		vec2 on = (UV + vec2(float(slot % 2), float(slot / 2))) * 0.5;
		vec3 water = texture(splash_tex, on, -0.4).rgb;
		// films tear first, drops last; what's left gets smaller
		float left = 1.0 - smoothstep(-0.16, 0.10, age * mix(1.15, 0.74, about.w) - water.b);
		// from far off drops are smaller than a pixel: there they count by how much of it they cover
		float fine = clamp(length(fwidth(UV)) * 190.0 - 0.35, 0.0, 1.0);
		float cut = mix(0.05 + 0.48 * age * age, -0.02 + 0.10 * age * age, fine);
		alpha = smoothstep(cut, cut + mix(0.38, 0.55, fine), water.r) * left;
		float pixel_m = length(fwidth(UV) * card_m) * 0.7;
		float near = 1.0 - smoothstep(0.10, 0.24, pixel_m);
		if (near > 0.0) {
			// what's left of the picture close by is its thick water; where that's torn, fine drops
			vec2 on_card = vec2(float(slot % 2), float(slot / 2));
			float round_it = textureLod(splash_tex, (clamp(UV, 0.045, 0.955) + on_card) * 0.5, 3.6).r;       // not the picture beside it
			float whole = smoothstep(0.30, 0.66, round_it);
			float lasts = mix(1.05, 0.72, about.w);
			float drops = fine_drops(UV, on_card, vec2(190.0, 130.0), pixel_m, age, lasts, slot);
			drops = max(drops, fine_drops(UV, on_card, vec2(110.0, 77.0), pixel_m, age, lasts, slot + 7));
			drops = max(drops, 0.8 * fine_drops(UV, on_card, vec2(330.0, 226.0), pixel_m, age, lasts, slot + 13));
			// and a breath of the finest spray between them
			float breath = 0.34 * smoothstep(0.05, 0.60, round_it) * left;
			alpha = mix(alpha, max(alpha * mix(0.10, 1.0, whole), 1.0 - (1.0 - drops) * (1.0 - breath)), near);
			water.g = mix(water.g, max(water.g, 0.72 * (1.0 - whole)), near);
		}
		alpha *= (slot == 3 ? 0.85 : 0.96) * (1.0 - smoothstep(0.82, 1.0, age));
		alpha *= smoothstep(0.004, 0.03, UV.y) * smoothstep(0.0, 0.02, 0.5 - abs(UV.x - 0.5));          // nor a line of it along the card's edge
		color = lit * shade * mix(0.30, 1.18, smoothstep(0.20, 0.90, water.g)) * mix(0.74, 1.06, smoothstep(0.0, 0.55, up01));
		// lumps and hollows larger than a finger: they go along with the water, as all in these pictures does
		float lump = texture(ripple_tex, UV * vec2(0.30, 0.17) + foot.xz * 0.37 + about.x * 0.21).b * 0.6 + texture(ripple_tex, UV * vec2(0.75, 0.31) + foot.zx * 0.19).b * 0.4;
		ragged = (lump - 0.5) * 7.0;
		color *= mix(0.50, 1.12, smoothstep(0.30, 0.66, lump + 0.25 * up01 - 0.05));
		// thick water near its foot isn't quite white yet
		color = mix(color, color * vec3(0.66, 0.90, 0.88), smoothstep(0.55, 1.0, water.r) * (1.0 - smoothstep(0.05, 0.5, up01)) * 0.6);
	}
	float in_m = dot(at.xz - foot.xz, inland) + ragged;
	if (about.w > 0.5) {
		// Behind the wall's top there's the road: only what flies over it gets there, and thinly
		float over = smoothstep(wall_top - 1.0, wall_top + 1.5, at.y - foot.y);
		alpha *= mix(1.0, over * mix(1.0, over_road, smoothstep(0.5, 5.0, in_m)), smoothstep(-0.5, 0.5, in_m));
	}
	alpha *= about.z;
	if (alpha < 0.004) {
		discard;
	}
	ALPHA = alpha;
	ALBEDO = mix(land_haze.rgb, color, exp(-away * land_haze.a));
}
