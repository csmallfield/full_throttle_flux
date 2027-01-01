shader_type spatial;
// The Drop's trees far away: one upright card a tree that turns to the eye, showing pictures of the nearest mesh taken from
// 16 directions round it at 3 heights (tools/the_drop/trees/make_trees.py). Same snow and light as the meshes, so the
// change to it doesn't show. One picture shows at a time, changing to the next over a short turn: two at once blur the boughs.
// Never leans: a tree seen from below stays upright.
// data_tex: normal x and y, depth towards the eye, occlusion. snow_tex: how much of the texel is white at four snow amounts.
render_mode skip_vertex_transform, cull_disabled, alpha_to_coverage_and_one, depth_draw_opaque;
#include "res://addons/worldbuilder/lod/leaf_edge.gdshaderinc"
#include "td_forest.gdshaderinc"
#include "td_places.gdshaderinc"

uniform sampler2D color_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D data_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D snow_tex : filter_linear_mipmap, repeat_disable;
uniform vec3 needle_tint : source_color = vec3(1.0);
uniform float alpha_cut : hint_range(0.0, 1.0) = 0.5;
uniform float straight = 0.80;         // how bright it is face on, and how much light it takes from every side: match_far.py
uniform float all_round = 0.13;
uniform float tree_radius = 3.0;      // half the pictures' width

const float YAWS = 16.0;
const float ROWS = 3.0;
const float TILT_1 = 0.43633;         // 25 and 55 degrees: FAR_TILTS in make_trees.py
const float TILT_2 = 0.95993;
const float SNOW_FROM = 0.2;          // FAR_SNOW in make_trees.py: 0.2, 0.45, 0.7, 0.95
const float SNOW_STEP = 0.25;

varying flat vec2 of_tree;
varying flat float shade;
varying flat vec2 frame;              // column and row, with their fractions
varying flat vec3 right_v;
varying flat vec3 up_v;
varying flat vec3 to_v;
varying vec2 at;

void vertex() {
	mat4 world;
	vec4 own;
	td_tree_at(MODEL_MATRIX, INSTANCE_CUSTOM, INSTANCE_ID, world, own);
	vec3 base = world[3].xyz;
	float s = length(world[1].xyz);
	vec3 middle = base + world[1].xyz * tree_height * 0.5;
	of_tree = vec2(td_snow_wanted(own.x), td_share(base, MAIN_CAM_INV_VIEW_MATRIX[3].xyz, s));
	shade = 0.86 + 0.28 * td_hash(floor(base.zx * 8.0));
	vec3 eye = CAMERA_POSITION_WORLD - middle;
	float flat_d = max(length(eye.xz), 1e-4);
	float tilt = clamp(atan(eye.y, flat_d), 0.0, TILT_2);
	vec2 dir = eye.xz / flat_d;                                   // sin, cos of the yaw
	float ct = cos(tilt);
	float st = sin(tilt);
	vec3 to = vec3(ct * dir.x, st, ct * dir.y);
	vec3 right = vec3(dir.y, 0.0, -dir.x);
	vec3 up = cross(to, right);
	float tall = tree_height * 0.5 * ct + tree_radius * st;
	vec2 q = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	VERTEX = middle + (right * q.x * tree_radius + up * q.y * tall) * s;
	if (of_tree.y <= 0.0) {
		VERTEX = middle;
	}
	at = UV;
	vec3 local = transpose(mat3(world)) * vec3(dir.x, 0.0, dir.y);
	frame = vec2(fract(atan(local.x, local.z) / TAU + 1.0) * YAWS,
			tilt < TILT_1 ? tilt / TILT_1 : 1.0 + (tilt - TILT_1) / (TILT_2 - TILT_1));
	right_v = mat3(VIEW_MATRIX) * right;
	up_v = mat3(VIEW_MATRIX) * up;
	to_v = mat3(VIEW_MATRIX) * to;
	VERTEX = (VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	NORMAL = to_v;
}

void take(vec2 cell, float w, vec2 dx, vec2 dy, inout vec4 a, inout vec4 d, inout vec4 s) {
	if (w < 0.004) {
		return;
	}
	// kept half a texel of the third mip inside its own picture, or the neighbour's edge shows as a line
	vec2 inside = clamp(at, vec2(0.03, 0.008), vec2(0.97, 0.992));
	vec2 uv = (vec2(mod(cell.x, YAWS), min(cell.y, ROWS - 1.0)) + inside) * vec2(1.0 / YAWS, 341.0 / 1024.0);
	vec4 c = textureGrad(color_tex, uv, dx, dy);
	a += vec4(c.rgb * c.a, c.a) * w;
	d += textureGrad(data_tex, uv, dx, dy) * w * c.a;
	s += textureGrad(snow_tex, uv, dx, dy) * w * c.a;
}

void fragment() {
	vec2 scale = vec2(1.0 / YAWS, 341.0 / 1024.0);
	vec2 dx = dFdx(at) * scale * 0.7;      // a little sharper than the pixel
	vec2 dy = dFdy(at) * scale * 0.7;
	vec2 f0 = floor(frame);
	vec2 t = smoothstep(0.35, 0.65, frame - f0);
	vec4 a = vec4(0.0);
	vec4 d = vec4(0.0);
	vec4 s = vec4(0.0);
	take(f0, (1.0 - t.x) * (1.0 - t.y), dx, dy, a, d, s);
	take(f0 + vec2(1.0, 0.0), t.x * (1.0 - t.y), dx, dy, a, d, s);
	take(f0 + vec2(0.0, 1.0), (1.0 - t.x) * t.y, dx, dy, a, d, s);
	take(f0 + vec2(1.0, 1.0), t.x * t.y, dx, dy, a, d, s);
	float cover = a.a;
	vec3 color = a.rgb / max(cover, 1e-3);
	d /= max(cover, 1e-3);
	s /= max(cover, 1e-3);
	cover *= td_thin(of_tree.y, 0.5);
	ALPHA = leaf_alpha(cover, alpha_cut, 0.0, VERTEX);
	ALPHA_SCISSOR_THRESHOLD = leaf_scissor(cover, alpha_cut, 0.0, VERTEX);
	ALPHA_ANTIALIASING_EDGE = leaf_edge(cover, alpha_cut, 0.0, VERTEX);
	ALPHA_TEXTURE_COORDINATE = at * 1e-3;

	float step_ = clamp((of_tree.x - SNOW_FROM) / SNOW_STEP, -SNOW_FROM / SNOW_STEP, 3.2);
	float snow = step_ < 0.0 ? s.r * (1.0 + step_ * SNOW_STEP / SNOW_FROM) : step_ < 1.0 ? mix(s.r, s.g, step_)
			: step_ < 2.0 ? mix(s.g, s.b, step_ - 1.0) : mix(s.b, s.a, step_ - 2.0);
	snow = clamp(snow, 0.0, 1.0);
	float dark = d.a;
	// Boughs face every way, so a crown is lit more evenly from all sides than one round face: less straight on, more from behind.
	ALBEDO = mix(color * needle_tint * shade, snow_color, snow) * mix(0.55, 1.0, dark) * straight;
	vec2 n = d.rg * 2.0 - 1.0;
	vec3 round_ = right_v * n.x + up_v * n.y + to_v * sqrt(clamp(1.0 - dot(n, n), 0.0, 1.0));
	NORMAL = normalize(mix(round_, VIEW_MATRIX[1].xyz, 0.45 * snow));
	AO = mix(0.35, 1.0, dark);
	AO_LIGHT_AFFECT = 0.35;
	ROUGHNESS = mix(0.92, 0.75, snow);
	SPECULAR = mix(0.15, 0.25, snow);
	BACKLIGHT = (mix(color * 0.5, vec3(0.14, 0.17, 0.22), snow) + all_round) * dark;
	// the card stands in the middle of the crown: shadows are looked up where the bough really is, so the crown shades itself as
	// the meshes' does
	LIGHT_VERTEX = VERTEX + to_v * ((d.b * 2.0 - 1.0) * tree_radius);
}
