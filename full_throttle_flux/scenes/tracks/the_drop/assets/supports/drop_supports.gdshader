shader_type spatial;
// The Drop's track supports: cast concrete, painted steel, and the snow and ice on them. One material for everything.
// Made for the meshes of tools/the_drop/supports/make_supports.py:
//   COLOR.rgb  paint or concrete (linear)      COLOR.a  0 concrete, 0.15 the same without joints, 0.5 steel, 1 snow or ice
//   UV         metres along and up the face    UV2      light left under the road (0..1), how much snow may lie here
// 2 to 5 texture samples, 9 on a snow bank, whose snow is drawn as the ground's (drop_ground.gdshaderinc: change both). Joints and tie holes are drawn from UV and fade where they get finer than a pixel.

#include "res://scenes/tracks/the_drop/assets/td_orange.gdshaderinc"

uniform sampler2D wear : filter_linear_mipmap_anisotropic, repeat_enable;       // make_wear.py
uniform sampler2D snow_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_data : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 snow_tint : source_color = vec3(0.985, 0.98, 0.975);
uniform vec3 glaze_tint : source_color = vec3(0.86, 0.905, 0.955);
uniform vec3 shade_tint : source_color = vec3(0.80, 0.87, 0.95);
uniform sampler2D shape_map : filter_linear_mipmap_anisotropic, repeat_disable;       // the ground's own, so that a bank is as dark as the snow it lies on
uniform sampler2D forest_map : filter_linear_mipmap_anisotropic, repeat_disable, hint_default_black;
uniform float map_size = 3072.0;
uniform vec3 ice_tint : source_color = vec3(0.74, 0.86, 0.92);
uniform vec2 pour_m = vec2(4.8, 3.0);          // formwork: width, height
uniform vec2 wind = vec2(0.643, -0.766);       // where it blows to (x, z), as in drop_ground.gdshaderinc
uniform float frost = 0.3;                     // rime on the faces that look into the wind
uniform float sea_level = -66.2;

global uniform float env_wetness;

varying vec3 at;
varying vec3 facing;

void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	facing = NORMAL;       // the meshes are never turned
}

// 1 on a line every `step_m` metres, `wide` m thick, keeping its average darkness when it's finer than a pixel.
float lines(float x, float step_m, float wide) {
	float f = max(fwidth(x), 0.0001);
	float d = abs(fract(x / step_m + 0.5) - 0.5) * step_m;
	return (1.0 - smoothstep(wide * 0.5, wide * 0.5 + f, d)) * min(1.0, wide / f);
}

void fragment() {
	vec3 n = normalize(facing);
	float dist = length(VERTEX);
	float concrete = 1.0 - step(0.25, COLOR.a);
	float snowy = step(0.75, COLOR.a);
	float high = at.y - sea_level;
	vec3 color = td_orange(COLOR.rgb);
	float rough = 0.5;
	float metal = 0.0;
	float spec = 0.5;
	float shade = UV2.x;
	vec4 w = texture(wear, UV / 9.0);
	float lie = snowy;
	if (snowy < 0.5) {
		vec4 s = texture(wear, vec2(UV.x / 6.5, UV.y / 23.0));
		if (concrete > 0.5) {
			color *= mix(0.80, 1.14, w.r) * mix(1.06, 0.70, s.g * s.g);
			float joint = max(lines(UV.y, pour_m.y, 0.045), lines(UV.x, pour_m.x, 0.03));
			vec2 hole = (fract(UV / pour_m * vec2(2.0, 1.0) + 0.5 * vec2(0.5, 1.0)) - 0.5) * pour_m * vec2(0.5, 1.0);
			joint = max(joint, (1.0 - smoothstep(0.045, 0.07, length(hole))) * (1.0 - smoothstep(40.0, 70.0, dist)));
			color *= 1.0 - 0.5 * joint * step(COLOR.a, 0.07);
			rough = mix(0.78, 0.92, w.r);
			if (dist < 90.0) {
				color *= mix(1.0, mix(0.82, 1.1, texture(wear, UV / 1.7).b), 1.0 - smoothstep(45.0, 90.0, dist));
			}
		} else {
			color *= mix(0.93, 1.03, w.r) * mix(1.0, 0.80, s.g * s.g * s.g) * (1.0 - 0.4 * lines(UV.x, 6.0, 0.04));
			rough = mix(0.42, 0.62, w.r);
		}
		// rime on the windward faces, thicker in patches
		float into = dot(n.xz, -wind);
		float rime = smoothstep(0.6, 1.1, into * 0.45 + w.a * 0.55 + s.g * 0.15) * frost * smoothstep(0.3, 0.9, shade) * mix(0.35, 1.0, concrete);
		lie = max(rime, smoothstep(0.50, 0.72, n.y + (w.r - 0.5) * 0.25) * UV2.y);
		// the sea's reach: wet and dark below, a skin of ice over it
		float reach = high + (w.a - 0.5) * 1.6;
		float wet = 1.0 - smoothstep(0.9, 1.5, reach);
		color *= mix(1.0, 0.42, wet);
		rough = mix(rough, 0.25, wet);
		float skin = smoothstep(0.8, 1.5, reach) * (1.0 - smoothstep(1.9, 3.6, reach + s.g));
		color = mix(color, ice_tint * 0.72, skin * 0.8);
		rough = mix(rough, 0.3, skin * 0.7);
		float damp = env_wetness * (1.0 - lie) * smoothstep(0.4, 0.9, shade);
		color *= 1.0 - 0.3 * damp * concrete;
		rough = mix(rough, 0.35, damp * 0.6);
	}
	if (lie > 0.01) {
		mat2 turn = mat2(vec2(wind.x, -wind.y), vec2(wind.y, wind.x));
		vec2 u = turn * at.xz;
		vec4 c = texture(snow_color, u / 9.0);
		vec4 d = texture(snow_data, u / 9.0);
		vec3 tone = c.rgb * snow_tint;
		float r = max(d.b, 0.55);
		if (snowy > 0.5) {
			float patch_a = texture(snow_color, at.xz / 137.0).a;
			float patch_b = texture(snow_color, vec2(at.z, -at.x) / 460.0 + 0.31).a;
			vec4 c1 = texture(snow_color, u / 43.0 + 0.17);
			vec4 d1 = texture(snow_data, u / 43.0 + 0.17);
			vec4 shape = texture(shape_map, at.xz / map_size + 0.5);
			float wood = texture(forest_map, at.xz / map_size + 0.5).r;
			float loose = smoothstep(0.30, 0.72, patch_a * 0.45 + patch_b * 0.55 + (shape.b - 0.8) * -0.35);
			tone = mix(c1.rgb, c1.rgb * c.rgb * 1.2, 0.6) * mix(glaze_tint, snow_tint, clamp(loose * 0.75 + c1.a * 0.4, 0.0, 1.0));
			tone *= mix(shade_tint, vec3(1.0), shape.b) * mix(vec3(1.0), vec3(0.62, 0.66, 0.70), wood);
			shade *= mix(0.45, 1.0, shape.b) * (1.0 - 0.4 * wood);
			float ice = 1.0 - smoothstep(0.7, 2.2, high + (w.a - 0.5) * 1.2);      // the sea runs up a collar: blue, glazed ice
			tone = mix(tone, mix(ice_tint * 0.55, ice_tint, c.a), ice * 0.8);
			r = mix(r, 0.22, ice);
			vec2 bend = (d.xy * 2.0 - 1.0) * 0.45 + (d1.xy * 2.0 - 1.0) * 0.55;
			n = normalize(n + vec3(wind.x, 0.0, wind.y) * bend.x + vec3(wind.y, 0.0, -wind.x) * bend.y);
			spec = mix(0.28, 0.5, ice);
		}
		color = mix(color, tone, lie);
		rough = mix(rough, r, lie);
	}
	ALBEDO = color * mix(0.6, 1.0, max(shade, snowy));
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = spec;
	AO = shade;
	AO_LIGHT_AFFECT = 0.25;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
