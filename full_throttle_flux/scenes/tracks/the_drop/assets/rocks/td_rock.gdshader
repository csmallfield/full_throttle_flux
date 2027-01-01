shader_type spatial;
// The Drop's loose rocks and outcrops, of the ground's own rock and snow (drop_ground.gdshaderinc: same pictures, sizes, tints and dip of the
// layers, all in world space), so they look broken from the cliff behind them. Snow lies on what faces up, and the ground's snow is
// drifted against the foot. DropForest gives each one the ground it stands on in INSTANCE_CUSTOM:
// x and y the ground's normal (x, z), z how far the ground lies over the rock's origin, w more or less snow.

render_mode skip_vertex_transform;
#include "res://scenes/tracks/the_drop/assets/forest/shared/td_places.gdshaderinc"

uniform sampler2D snow_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_data : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_data : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 rock_tile_m = vec2(10.0, 58.0);
uniform float close_tile_m = 3.7;              // a third size, for what is seen from a few metres
uniform vec2 small_until_m = vec2(170.0, 420.0);
uniform float snow_tile_m = 9.0;
uniform vec3 snow_tint : source_color = vec3(0.985, 0.98, 0.975);
uniform float rock_bright = 1.3;
uniform float rock_grey = 0.88;
uniform float snow_from = 0.76;                // how far a face has to look up to hold snow
uniform float drift_m = 0.16;                  // how high the snow lies against the foot
uniform float sea_level = -66.2;
// metres between which this look shows, set by DropForest (0: no end there)
uniform float lod_from = 0.0;
uniform float lod_to = 0.0;

global uniform float env_wetness;

varying vec3 at;
varying vec3 facing;
varying flat vec3 ground_n;
varying float over;
varying flat vec2 own;

void vertex() {
	mat4 world;
	vec4 its;
	td_rock_at(MODEL_MATRIX, INSTANCE_CUSTOM, INSTANCE_ID, world, its);
	float d = distance(world[3].xyz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz) / clamp(length(world[1].xyz), 0.4, 2.0);
	if (d < lod_from || (lod_to > 0.0 && d >= lod_to)) {
		VERTEX = vec3(0.0);
	}
	at = (world * vec4(VERTEX, 1.0)).xyz;
	facing = normalize(mat3(world) * NORMAL);
	VERTEX = (VIEW_MATRIX * vec4(at, 1.0)).xyz;
	NORMAL = mat3(VIEW_MATRIX) * (transpose(inverse(mat3(world))) * NORMAL);
	vec2 g = its.xy;
	ground_n = vec3(g.x, sqrt(max(1.0 - dot(g, g), 0.05)), g.y);
	over = dot(at - world[3].xyz - vec3(0.0, its.z, 0.0), ground_n);
	own = vec2(its.w, fract(dot(world[3].xz, vec2(0.137, 0.731))));
}

float folds(vec2 q) {
	return 0.10 * q.x - 0.05 * q.y + 21.0 * sin(0.0071 * q.x + 0.0043 * q.y + 0.8) + 13.0 * sin(-0.0052 * q.x + 0.0105 * q.y + 2.1)
			+ 2.5 * sin(0.0213 * q.x + 0.0171 * q.y + 4.0);
}

void rock_at(vec3 p, float tile, vec3 side, float strength, out vec4 color, out vec2 ra, out vec3 bend) {
	p /= tile;
	color = vec4(0.0);
	ra = vec2(0.0);
	bend = vec3(0.0);
	if (side.x > 0.02) {
		vec4 d = texture(rock_data, vec2(p.z, -p.y));
		color += texture(rock_color, vec2(p.z, -p.y)) * side.x;
		ra += d.zw * side.x;
		bend += vec3(0.0, d.y * 2.0 - 1.0, d.x * 2.0 - 1.0) * (side.x * strength);
	}
	if (side.y > 0.02) {
		vec4 d = texture(rock_data, vec2(p.x + 0.37, -p.y));
		color += texture(rock_color, vec2(p.x + 0.37, -p.y)) * side.y;
		ra += d.zw * side.y;
		bend += vec3(d.x * 2.0 - 1.0, d.y * 2.0 - 1.0, 0.0) * (side.y * strength);
	}
	if (side.z > 0.02) {
		vec4 d = texture(rock_data, p.xz + 0.61);
		color += texture(rock_color, p.xz + 0.61) * side.z;
		ra += d.zw * side.z;
		bend += vec3(d.x * 2.0 - 1.0, 0.0, -(d.y * 2.0 - 1.0)) * (side.z * strength);
	}
	float all = side.x * step(0.02, side.x) + side.y * step(0.02, side.y) + side.z * step(0.02, side.z);
	color /= all;
	ra /= all;
}

void fragment() {
	float dist = length(VERTEX);
	float small = 1.0 - smoothstep(small_until_m.x, small_until_m.y, dist);
	vec3 n = normalize(facing);
	vec3 side = pow(abs(n.xzy), vec3(4.0));
	side /= side.x + side.y + side.z;
	vec3 p = at;
	p.y += folds(at.xz);
	vec4 c;
	vec2 ra;
	vec3 bend;
	rock_at(p, rock_tile_m.x, side, 1.0, c, ra, bend);
	vec3 tone = c.rgb;
	float relief = c.a;
	if (small > 0.01) {
		vec4 c2;
		vec2 ra2;
		vec3 bend2;
		rock_at(p, close_tile_m, side, 0.8 * small, c2, ra2, bend2);
		tone = mix(tone, sqrt(tone * c2.rgb) * 1.05, 0.6 * small);
		relief = mix(relief, relief * 0.5 + c2.a * 0.5, small);
		ra = mix(ra, vec2(ra2.x, ra.y * ra2.y), small);
		bend += bend2;
	}
	vec3 rn = normalize(n + bend);
	tone = mix(tone, vec3(dot(tone, vec3(0.3, 0.6, 0.1))), rock_grey);
	tone *= rock_bright * mix(0.82, 1.18, own.y);

	// snow: on ledges that look up, and drifted against the foot
	vec4 s = texture(snow_color, at.xz / snow_tile_m);
	float up = rn.y * 0.45 + n.y * 0.55;
	float lies = smoothstep(-0.09, 0.09, up - snow_from - own.x + (0.5 - relief) * 0.4);
	float high = over - drift_m * (0.55 + 0.9 * s.a) + relief * 0.12;
	float drift = (1.0 - smoothstep(-0.07, 0.10, high)) * smoothstep(-0.05, 0.4, n.y);      // not up an upright face
	float wash = 1.0 - smoothstep(0.7, 1.6, at.y - sea_level + (relief - 0.5) * 0.6);      // waves keep the foot of a shore boulder bare
	float snow = max(lies, drift) * (1.0 - wash);
	vec4 sd = texture(snow_data, at.xz / snow_tile_m);
	vec3 sn = normalize(mix(n, ground_n, drift) + vec3(sd.x * 2.0 - 1.0, 0.0, -(sd.y * 2.0 - 1.0)) * 0.4 + vec3(0.0, 0.35, 0.0));

	float shut = mix(0.5, 1.0, smoothstep(0.0, 1.3, over));       // less sky low down beside the snow
	tone *= 1.0 - 0.3 * env_wetness;
	tone *= mix(1.0, 0.45, wash);
	ALBEDO = mix(tone * mix(0.75, 1.0, shut), s.rgb * snow_tint, snow);
	ROUGHNESS = mix(mix(ra.x, 0.4, wash), max(sd.z, 0.6), snow);
	SPECULAR = mix(0.35, 0.28, snow);
	AO = mix(ra.y * shut, mix(1.0, sd.w, 0.5), snow);
	AO_LIGHT_AFFECT = 0.25;
	NORMAL = normalize((VIEW_MATRIX * vec4(mix(rn, sn, snow), 0.0)).xyz);
}
