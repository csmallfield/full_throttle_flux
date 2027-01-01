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
		alpha = smoothstep(cut, cut + mix(0.38, 0.55, fine), water.r) * left * (slot == 3 ? 0.85 : 0.96) * (1.0 - smoothstep(0.82, 1.0, age));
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
