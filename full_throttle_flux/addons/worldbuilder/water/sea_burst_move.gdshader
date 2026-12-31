// Moves the spray where waves beat on steep shores (SeaBursts). Each bit waits for a wave to reach one of the steep places near the camera, is
// thrown up by it, the higher the wave the higher, and falls or is blown away. sea_spray.gdshader draws it, so what's in CUSTOM and COLOR is as in sea_spray_move.gdshader.
shader_type particles;
render_mode keep_data, disable_force, disable_velocity;

uniform sampler2D sea_map : hint_default_white, repeat_disable, filter_linear;
uniform vec3 sea_at = vec3(0.0, 0.0, 1.0);
uniform sampler2D steep_tex : hint_default_black, repeat_disable, filter_nearest;    // a texel each: x, z, the way ashore (an angle), the highest wave it can throw up, metres
uniform int steep_count = 0;
uniform float sea_level = 0.0;
uniform float blow = 20.0;
uniform float pace = 1.0;          // 0 while the sea stands still

#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"
#include "res://addons/worldbuilder/water/sea_waves.gdshaderinc"

const float HITS_S = 0.7;     // how long a wave goes on throwing water up

float dice(inout uint state) {
	state = state * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return float((word >> 22u) ^ word) / 4294967296.0;
}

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
		vec3 wind = vec3(sea_way.x, 0.0, sea_way.y) * blow;
		vec3 speed = COLOR.rgb;
		speed.xz += (wind.xz - speed.xz) * (1.0 - exp(-dt * (mist ? 0.9 : 0.35)));
		speed.y -= (mist ? 4.0 : 9.0) * dt;
		speed.y *= exp(-dt * (mist ? 0.9 : 0.15));
		COLOR.rgb = speed;
		TRANSFORM[3].xyz += speed * dt;
	} else {
		TRANSFORM = mat4(0.0);
		COLOR.a = 0.0;
		CUSTOM.x = 2.0;
		uint state = INDEX * 1973u + uint(TIME * 977.0) * 9277u + RANDOM_SEED * 26699u;
		if (dt > 0.0 && steep_count > 0) {
			vec4 steep = texelFetch(steep_tex, ivec2(int(dice(state) * float(steep_count)) % steep_count, 0), 0);
			vec2 shelter = sea_shelter(steep.xy);
			float high = sea_high(shelter.x, shelter.y);
			vec4 place = sea_place(steep.xy);
			float turns = sea_angle(steep.xy, 0.0, place.y, high) / SEA_TURN - 0.25;
			float since = fract(turns) * SEA_PERIOD;
			float number = floor(turns + 0.5) + sea_beat.y;
			float own = 0.55 + 0.75 * gust_noise(steep.xy * 0.21 + vec2(mod(number, 64.0) * 3.7, 1.3));     // no two rocks throw it up alike
			float tall = min(high * sea_size(steep.xy, number), steep.w) * own;
			// most of it as the crest arrives
			if (since < HITS_S && tall > 1.0 && dice(state) < 0.5 * smoothstep(1.0, 3.5, tall) + 0.02) {
				bool mist = INDEX % 5u < 2u;
				vec2 way = vec2(cos(steep.z), sin(steep.z));
				vec2 side = vec2(-way.y, way.x);
				float up = sqrt(2.0 * 9.0 * tall * mix(0.3, mist ? 2.2 : 3.2, pow(dice(state), 1.6)));
				float fan = dice(state) - 0.5;
				vec2 along = side * fan * 5.0 - way * mix(-2.5, 2.0, dice(state));
				CUSTOM = vec4(0.0, (mist ? 1.5 : 1.15) * up / 9.0 + 0.5, float(mist), dice(state));
				COLOR = vec4(along.x, up, along.y, mix(0.6, 1.0, dice(state)) * smoothstep(1.0, 2.5, tall) * (mist ? 2.0 : 1.5));
				TRANSFORM = mat4(1.0);
				vec2 xz = steep.xy + side * (fan * 4.0 + (dice(state) - 0.5) * 2.0) + way * (dice(state) * 2.0);
				TRANSFORM[3].xyz = vec3(xz.x, sea_level + 0.25 * tall * dice(state), xz.y);
			}
		}
	}
}
