// Moves the spray of the open sea's breaking crests (SeaSpray). Each bit looks for a place round the camera where the sea breaks now, starts
// from the crest there with the crest's own speed, is blown downwind and falls. Where nothing breaks there's none.
shader_type particles;
render_mode keep_data, disable_force, disable_velocity;

uniform sampler2D sea_map : hint_default_white, repeat_disable, filter_linear;
uniform vec3 sea_at = vec3(0.0, 0.0, 1.0);
uniform sampler2DArray sea_break_tex : hint_default_black, repeat_enable, filter_linear;    // SeaTiles.BREAK_GLSL says what's in it
uniform vec3 eye = vec3(0.0);
uniform float sea_level = 0.0;
uniform float much = 0.0;          // 0..1 how many of them may fly
uniform float blow = 20.0;         // the wind's speed, m/s
uniform float reach_m = 400.0;     // metres from the camera
uniform float pace = 1.0;          // 0 while the sea stands still

#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"
#include "res://addons/worldbuilder/water/sea_waves.gdshaderinc"

const int TRIES = 3;      // so that a small breaker gets few

float dice(inout uint state) {
	state = state * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return float((word >> 22u) ^ word) / 4294967296.0;
}

// CUSTOM: x how old it is, 0..1, 1 and over: not there. y: how long it lives, seconds. z: 0 drops, 1 mist. w: dice.  COLOR: its speed, and how thick it is
void start() {
	if (CUSTOM.y == 0.0) {
		CUSTOM = vec4(2.0, 1.0, 0.0, 0.0);
		TRANSFORM = mat4(0.0);
		COLOR = vec4(0.0);
	}
}

void process() {
	float dt = DELTA * pace;
	CUSTOM.x += dt / max(CUSTOM.y, 0.01);
	if (CUSTOM.x < 1.0) {
		bool mist = CUSTOM.z > 0.5;
		vec3 wind = vec3(sea_way.x, mist ? 0.06 : 0.0, sea_way.y) * blow;
		float held = mist ? 1.4 : 0.9;
		vec3 speed = COLOR.rgb;
		speed += (wind - speed) * (1.0 - exp(-dt * held));
		speed.y -= (mist ? 0.5 : 6.5) * dt;
		vec3 p = TRANSFORM[3].xyz;
		// the wind rolls over the crest
		speed += vec3(gust_noise(p.xz * 0.21 + TIME) - 0.5, gust_noise(p.zx * 0.17 - TIME) - 0.5, gust_noise(p.xz * 0.19 + 9.0) - 0.5) * (mist ? 9.0 : 14.0) * dt;
		COLOR.rgb = speed;
		TRANSFORM[3].xyz = p + speed * dt;
	} else {
		TRANSFORM = mat4(0.0);
		COLOR.a = 0.0;
		uint state = INDEX * 1973u + uint(TIME * 977.0) * 9277u + RANDOM_SEED * 26699u;
		if (dt <= 0.0 || fract(float(INDEX) * 0.618034) > sqrt(much)) {
			CUSTOM.x = 2.0;
		} else {
			bool mist = INDEX % 4u == 0u;
			vec2 xz;
			vec4 there = vec4(0.0);
			bool found = false;
			for (int i = 0; i < TRIES && !found; i++) {
				float turn = dice(state) * TAU;
				float off = 4.0 + (reach_m - 4.0) * pow(dice(state), mist ? 1.2 : 1.5);
				xz = eye.xz + vec2(cos(turn), sin(turn)) * off;
				vec2 at_foam = xz - sea_foam_at.xy;
				vec2 from = abs(at_foam - sea_foam_at.zw);
				int square = max(from.x, from.y) < 124.0 ? 0 : (max(from.x, from.y) < 500.0 ? 1 : 2);     // the third only if reach_m is more than usual
				there = textureLod(sea_break_tex, vec3(at_foam / (square == 0 ? 256.0 : (square == 1 ? 1024.0 : 4096.0)), float(square)), 0.0);
				found = there.y > 0.25 + 0.5 * dice(state) && (!mist || there.z > 0.3 + 0.3 * dice(state));
			}
			if (found) {
				vec2 shelter = sea_shelter(xz);
				vec3 lift = sea_lift(xz, sea_place(xz), shelter.x, shelter.y, 150.0);
				float large = there.z;
				CUSTOM = vec4(0.0, mist ? mix(1.6, 3.4, dice(state)) : mix(0.7, 1.9, dice(state)) * (0.6 + 0.6 * large), mist ? 1.0 : 0.0, dice(state));
				vec2 side = vec2(-sea_way.y, sea_way.x);
				vec2 along = sea_way * (blow * mix(0.35, 0.7, dice(state))) + side * (dice(state) - 0.5) * 3.0;
				COLOR = vec4(along.x, mix(0.5, 5.5, pow(dice(state), 2.0)) * (0.4 + large), along.y, mix(0.5, 1.0, dice(state)) * smoothstep(0.1, 0.7, there.y) * (mist ? much * much : sqrt(much)));
				TRANSFORM = mat4(1.0);
				TRANSFORM[3].xyz = vec3(xz.x + lift.x, sea_level + lift.y + (mist ? 0.8 : 0.1), xz.y + lift.z);
			} else {
				CUSTOM.x = 2.0;
			}
		}
	}
}
