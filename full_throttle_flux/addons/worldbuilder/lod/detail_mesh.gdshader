// A detail kind drawn from a mesh of its own (detail.json generator {"kind": "mesh", "path"}): small plants
// and leaves with textures. The falloff, sway and instance data are detail.gdshader's (x sway phase, y sway,
// z threshold, w brightness). DetailCells fills the textures from the mesh's material, by these names:
// albedo_tex (A: cut-out), normal_tex, orm_tex (R occlusion, G roughness, B specular level, A light through).
shader_type spatial;
// (Clean foliage 5) alpha to coverage, coverage kept in far mips, calmer far light: leaf_edge.gdshaderinc
render_mode cull_disabled, alpha_to_coverage_and_one, depth_draw_opaque;

#include "res://addons/worldbuilder/lod/detail_falloff.gdshaderinc"
#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"
#include "res://addons/worldbuilder/lod/leaf_edge.gdshaderinc"

uniform vec3 albedo : source_color = vec3(1.0);   // the kind's colour, over the texture
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap;
uniform float alpha_cut = 0.5;
uniform float mip_alpha_boost = 0.25;             // far leaves keep the coverage the full-size texture has
uniform float specular_scale = 0.3;
uniform float height_m = 0.5;
uniform vec2 wind_direction = vec2(1.0, 0.0);
uniform float wind_strength = 0.4;
uniform float wind_bend_m = 0.12;
uniform float gust = 0.6;
uniform float gust_size_m = 14.0;
uniform float gust_speed_mps = 6.0;
uniform float sway_hz = 0.9;

varying float bright;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float d = distance(origin.xz, CAMERA_POSITION_WORLD.xz);
	float show = detail_show(d, INSTANCE_CUSTOM.z);
	float tip = clamp(VERTEX.y / height_m, 0.0, 1.0);
	bright = INSTANCE_CUSTOM.w;
	float sway = INSTANCE_CUSTOM.y;
	if (sway > 0.0 && wind_strength > 0.0) {
		float g = gust_field(origin.xz, wind_direction, TIME, wind_strength, gust_size_m, gust_speed_mps);
		float wave = sin(6.2832 * (TIME * sway_hz + INSTANCE_CUSTOM.x) + (VERTEX.x + VERTEX.z) * 3.0);
		float amount = wind_bend_m * wind_strength * sway * ((1.0 - gust) + gust * 1.6 * g) * (0.75 + 0.25 * wave)
				* (1.0 - smoothstep(max_m * 0.4, max_m * 0.8, d));
		vec3 push = vec3(wind_direction.x, -0.3, wind_direction.y) * amount * tip * tip;
		VERTEX += inverse(mat3(MODEL_MATRIX)) * push;
	}
	wb_crown_n = normalize((MODELVIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);   // a low plant: its far light leans up
	VERTEX *= show * fade * detail_scale(d);
}

void fragment() {
	vec4 a = texture(albedo_tex, UV);
	ALBEDO = a.rgb * albedo * bright;
	float cover = a.a * leaf_cover_scale(textureQueryLod(albedo_tex, UV).x, mip_alpha_boost);
	ALPHA = leaf_alpha(cover, alpha_cut, 0.3, VERTEX);
	ALPHA_SCISSOR_THRESHOLD = leaf_scissor(cover, alpha_cut, 0.3, VERTEX);
	ALPHA_ANTIALIASING_EDGE = leaf_edge(cover, alpha_cut, 0.3, VERTEX);
	ALPHA_TEXTURE_COORDINATE = leaf_edge_uv(UV, vec2(textureSize(albedo_tex, 0)));
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	vec4 m = texture(orm_tex, UV);
	ROUGHNESS = m.g;
	SPECULAR = m.b * specular_scale;
	BACKLIGHT = ALBEDO * m.a;
	float far = leaf_far(VERTEX);
	NORMAL = normalize(mix(NORMAL, wb_crown_n, 0.6 * far));
	NORMAL_MAP_DEPTH = 1.0 - 0.8 * far;
	SPECULAR *= 1.0 - 0.7 * far;
	ROUGHNESS = mix(ROUGHNESS, max(ROUGHNESS, 0.95), far);
}
