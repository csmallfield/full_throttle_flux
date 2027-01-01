// The shelf of ice along the shore in a storm: the same ice as drop_ice_foot.gdshader, and the water each wave leaves on it. That covers it for
// a moment, then runs off in strings over its edge, which get thinner until the next wave comes.
shader_type spatial;
render_mode cull_back;
#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"
#include "res://scenes/tracks/the_drop/land/sea/drop_ice.gdshaderinc"

uniform sampler2D sea_map : hint_default_white, repeat_disable, filter_linear;
uniform vec3 sea_at = vec3(0.0, 0.0, 1.0);
uniform sampler2D ripple_tex : hint_default_black, repeat_enable, filter_linear_mipmap;
#include "res://addons/worldbuilder/water/sea_waves.gdshaderinc"

varying vec3 at;
varying vec3 up_is;
varying flat vec2 came;      // x: seconds since a wave came, y: how large it was

void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	up_is = NORMAL;
	vec2 shelter = sea_shelter(at.xz);
	float high = sea_high(shelter.x, shelter.y);
	float turns = sea_angle(at.xz, 0.0, sea_place(at.xz).y, high) / SEA_TURN - 0.25;
	came = vec2(fract(turns) * SEA_PERIOD, smoothstep(0.6, 3.0, high * sea_size(at.xz, floor(turns) + sea_beat.y)));
}

void fragment() {
	vec3 n = normalize(up_is);
	vec3 color;
	float rough;
	float spec;
	vec3 bend;
	float slow = texture(snow_color, at.xz / 61.0).a;
	float high = at.y - sea_y;
	// the sea has washed the snow off it
	ice_look(at, n, high, (0.55 + 0.9 * slow) * 0.55, 1.0 - smoothstep(0.45, 0.8, n.y), color, rough, spec, bend);
	float along = abs(n.x) > abs(n.z) ? at.z : at.x;
	float since = came.x;
	float level = smoothstep(0.5, 0.85, n.y);
	// over the edge: strings, each in its own place, which run down
	float one = texture(ripple_tex, vec2(along * 0.31 + high * 0.03, 0.37)).b * 0.55 + texture(ripple_tex, vec2(along * 1.07, 0.71 + high * 0.02)).b * 0.45;
	float runs = texture(ripple_tex, vec2(along * 0.9, high * 0.22 + since * 0.55)).a;
	float left = came.y * exp(-since * 0.34) * smoothstep(0.0, 0.25, since);
	float strings = smoothstep(0.62 - 0.30 * left, 0.74 - 0.22 * left, one * 0.75 + runs * 0.25) * smoothstep(0.02, 0.2, left);
	// on top: a sheet that tears
	float torn = texture(ripple_tex, at.xz / 3.7).b * 0.5 + texture(ripple_tex, at.zx / 1.3).a * 0.5;
	float sheet = smoothstep(0.55 - 0.45 * left, 0.95 - 0.5 * left, torn) * smoothstep(0.05, 0.4, left);
	float white = clamp(mix(strings, sheet, level), 0.0, 1.0);
	float wet = clamp(came.y * 1.2 - since * 0.06, 0.0, 1.0);
	color = mix(color, color * vec3(0.72, 0.84, 0.88), wet);
	color = mix(color, vec3(0.70, 0.77, 0.79), white * 0.85);
	rough = mix(mix(rough, 0.25, wet * 0.8), 0.6, white);
	ALBEDO = color;
	ROUGHNESS = rough;
	SPECULAR = spec;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(n + bend * (1.0 - 0.7 * white)), 0.0)).xyz);
}
