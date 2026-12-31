// Moves the drops of a plunging wave (SeaCurls): some are torn off the lip's edge as it falls, most are thrown up where it lands. Where no lip
// falls just now they wait. sea_curl_spray.gdshader draws them, so what's in CUSTOM and COLOR is as in sea_spray_move.gdshader,
// but for mist CUSTOM.z is 11 + how high the water under it is, metres over the sea's level.
shader_type particles;
render_mode keep_data, disable_force, disable_velocity;

uniform sampler2D sea_map : hint_default_white, repeat_disable, filter_linear;
uniform vec3 sea_at = vec3(0.0, 0.0, 1.0);
uniform float sea_level = 0.0;
uniform float blow = 20.0;
uniform float pace = 1.0;          // 0 while the sea stands still

#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"
#include "res://addons/worldbuilder/water/sea_waves.gdshaderinc"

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
		vec3 speed = COLOR.rgb;
		speed.xz += (sea_way * blow - speed.xz) * (1.0 - exp(-dt * (mist ? 0.7 : 0.2)));
		speed.y -= (mist ? 3.0 : 9.0) * dt;
		COLOR.rgb = speed;
		TRANSFORM[3].xyz += speed * dt;
		if (mist) {
			// how high the water under it is: it fades out there, or the surface would cut it off in a straight line
			vec2 xz = TRANSFORM[3].xz;
			vec2 shelter = sea_shelter(xz);
			CUSTOM.z = 1.0 + clamp(sea_lift(xz, sea_place(xz), shelter.x, shelter.y, 70.0).y + 10.0, 0.0, 20.0);
		}
	} else {
		TRANSFORM = mat4(0.0);
		COLOR.a = 0.0;
		CUSTOM.x = 2.0;
		uint state = INDEX * 1973u + uint(TIME * 977.0) * 9277u + RANDOM_SEED * 26699u;
		float along = (dice(state) * 2.0 - 1.0) * curl_is.x;
		vec2 curl = sea_curl(along, curl_is, curl_from.x);
		bool off_lip = INDEX % 3u == 0u;
		bool mist = INDEX % 3u == 1u;       // it lives long: few at a time, or the first hit would take all of it
		if (dt > 0.0 && curl_is.x > 0.0 && dice(state) < 1.0 - exp(-dt * (off_lip ? 3.0 : mist ? 6.0 : 25.0)) && curl.y > 0.25 && curl.x > (off_lip ? 0.6 : CURL_FALLS - 0.05) && curl.x < CURL_FALLS + (off_lip ? 0.0 : 0.45)) {
			vec2 crest;
			vec2 way;
			vec2 shelter;
			float high;
			curl_crest(along, crest, way, shelter, high);
			vec2 root = curl_root(high, sea_curl_steep(curl));
			vec2 flies = curl_flies(along, high, curl.y);
			vec3 lift = sea_lift(crest, sea_place(crest), shelter.x, shelter.y, 70.0);
			float t = min(curl.x, CURL_FALLS);
			float runs = sea_speed(sea_place(crest).x);       // the wave itself
			vec2 at = crest + lift.xz + way * (root.x + flies.x * t);
			float up = sea_level + lift.y + root.y - 0.5 * flies.y * t * t;
			vec2 side = vec2(-way.y, way.x);
			TRANSFORM = mat4(1.0);
			if (off_lip) {
				TRANSFORM[3].xyz = vec3(at.x, up, at.y);
				vec2 ahead = way * (runs + flies.x * mix(0.2, 0.9, dice(state))) + side * (dice(state) - 0.5) * 1.5;
				CUSTOM = vec4(0.0, mix(0.4, 0.9, dice(state)), 0.0, dice(state));
				COLOR = vec4(ahead.x, -flies.y * t * 0.6 + dice(state) * 1.5, ahead.y, mix(0.6, 1.1, dice(state)) * curl.y);
			} else {
				float throws = sqrt(2.0 * 9.0 * high * mix(0.12, 0.95, pow(dice(state), 1.8)));
				vec2 ahead = way * mix(runs * 0.6, runs + 4.0, dice(state)) + side * (dice(state) - 0.5) * 4.0;
				TRANSFORM[3].xyz = vec3(at.x, up + 0.3, at.y) + vec3(way.x, 0.0, way.y) * (dice(state) - 0.4) * 2.0;
				CUSTOM = vec4(0.0, (mist ? 1.5 : 1.1) * throws / 9.0 + (mist ? 0.7 : 0.4), mist ? 11.0 + clamp(up - sea_level, -10.0, 10.0) : 0.0, dice(state));
				COLOR = vec4(ahead.x, throws * (mist ? 0.95 : 1.0), ahead.y, mix(0.7, 1.2, dice(state)) * (mist ? 1.0 : 1.4) * curl.y);
			}
		}
	}
}
