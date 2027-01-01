shader_type spatial;
// The Drop's trees near and at middle distance: bough cards and trunk from one atlas, one material.
// color_tex: colour and coverage. data_tex: normal x and y, snow threshold, occlusion.
// Vertex colour: r light from the sky, g open from above, b along the bough (sway), a 0.5 if snow lies on the front only + seed.
// Leaf edges go to MSAA's samples (leaf_edge.gdshaderinc, mode 1), which is why this draws in the transparent pass with a depth prepass.
render_mode skip_vertex_transform, cull_disabled, alpha_to_coverage_and_one, depth_draw_opaque;
#include "res://addons/worldbuilder/lod/leaf_edge.gdshaderinc"
#include "td_forest.gdshaderinc"
#include "td_places.gdshaderinc"

uniform sampler2D color_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D data_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 needle_tint : source_color = vec3(1.0);
uniform float alpha_cut : hint_range(0.0, 1.0) = 0.5;

varying vec3 crown;                  // away from the trunk and a little up, view space
varying flat vec2 of_tree;           // snow wanted, how much of this version shows
varying flat float shade;            // each tree a little lighter or darker

void vertex() {
	mat4 world;
	vec4 own;
	td_tree_at(MODEL_MATRIX, INSTANCE_CUSTOM, INSTANCE_ID, world, own);
	float seed = fract(COLOR.a * 2.0);
	crown = mat3(VIEW_MATRIX) * (mat3(world) * normalize(vec3(VERTEX.x, 0.30 * length(VERTEX.xz) + 0.05, VERTEX.z)));
	VERTEX = td_wind(VERTEX, COLOR.b, seed, world, TIME);
	of_tree = vec2(td_snow_wanted(own.x), td_share(world[3].xyz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz, length(world[1].xyz)));
	shade = 0.86 + 0.28 * td_hash(floor(world[3].zx * 8.0));
	if (of_tree.y <= 0.0) {
		VERTEX = vec3(0.0);
	}
	VERTEX = (VIEW_MATRIX * (world * vec4(VERTEX, 1.0))).xyz;
	NORMAL = mat3(VIEW_MATRIX) * (mat3(world) * NORMAL);
	TANGENT = mat3(VIEW_MATRIX) * (mat3(world) * TANGENT);
	BINORMAL = mat3(VIEW_MATRIX) * (mat3(world) * BINORMAL);
}

void fragment() {
	vec4 vc = clamp(COLOR, 0.0, 1.0);      // at the edge of a thin triangle MSAA reads past its corners: negative light, blue specks
	vec4 a = texture(color_tex, UV);
	vec4 d = texture(data_tex, UV);
	float cover = a.a * td_thin(of_tree.y, fract(vc.a * 2.0));
	ALPHA = leaf_alpha(cover, alpha_cut, 0.0, VERTEX);
	ALPHA_SCISSOR_THRESHOLD = leaf_scissor(cover, alpha_cut, 0.0, VERTEX);
	ALPHA_ANTIALIASING_EDGE = leaf_edge(cover, alpha_cut, 0.0, VERTEX);
	ALPHA_TEXTURE_COORDINATE = leaf_edge_uv(UV, vec2(1024.0));

	float open = vc.a > 0.495 && !FRONT_FACING ? 0.0 : vc.g;
	float snow = td_snow(d.b, open, of_tree.x, td_soft(textureQueryLod(data_tex, UV).x, 0.45 * open));
	float dark = vc.r * d.a;
	ALBEDO = mix(a.rgb * needle_tint * shade, snow_color, snow) * mix(0.55, 1.0, dark);

	vec2 n = d.rg * 2.0 - 1.0;
	vec3 card = TANGENT * n.x + BINORMAL * n.y + NORMAL * sqrt(clamp(1.0 - dot(n, n), 0.05, 1.0));
	vec3 round_ = normalize(card * 0.55 + normalize(crown) * 0.75);
	vec3 up = VIEW_MATRIX[1].xyz;
	NORMAL = normalize(mix(round_, up, 0.45 * snow));

	AO = mix(0.35, 1.0, dark);
	AO_LIGHT_AFFECT = 0.35;
	ROUGHNESS = mix(0.92, 0.75, snow);
	SPECULAR = mix(0.15, 0.25, snow);
	BACKLIGHT = mix(a.rgb * 0.5, vec3(0.14, 0.17, 0.22), snow) * dark;
}
