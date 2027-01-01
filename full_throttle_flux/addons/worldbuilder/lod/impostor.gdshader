shader_type spatial;
// (G14) An impostor (ImpostorBaker; TDD 14 "Impostors"): a camera-facing quad per MultiMesh instance,
// drawn from an atlas of views of the asset captured in the running game.
//   octahedral: frames x frames views from directions above the horizon on a hemi-octahedral grid
//               (frame (i, j) looks from hemi_oct_dir((i, j) / (frames - 1)), in the asset's own axes);
//               the four frames around the view direction are blended (bilinear in the grid).
//   card:       frames views round the horizon (frame i from yaw TAU * i / frames) on an upright
//               quad turning only about y; the two nearest are blended.
// Albedo atlas: RGB colour (sRGB). Normal atlas: RGB the normal in the frame's own axes (x right,
// y up, z toward the viewer, 0..1), A coverage. Each frame was captured with the camera basis
// frame_basis(direction), the same function the quad is built with here, so the quad's UV square is
// the frame's square. No parallax correction between frames: blends ghost a little up close, which
// is why the mesh is kept until impostor_m. Keep frame_basis and the grid in step with
// ImpostorBaker.frame_basis / frame_direction.
// (Clean foliage 5) Alpha to coverage on the crown's rim, coverage kept in the atlas's far mips (leaf_edge.gdshaderinc).
// depth_prepass_alpha keeps it casting shadows: Godot drops shadows of anything in its transparent pass otherwise.
render_mode world_vertex_coords, cull_disabled, alpha_to_coverage_and_one, depth_draw_opaque, depth_prepass_alpha;
// Wind (wind.gdshaderinc): Wind.apply sets the strength only for kinds whose mesh has wind, and the
// quad then leans like the mesh's trunk (the top most); still otherwise.
#include "res://addons/worldbuilder/lod/wind.gdshaderinc"
// (Clean foliage 2) Each instance shows itself only past its own hand-over distance, growing in from its densest middle
// as the mesh thins (handover.gdshaderinc; StreamedMap.set_impostor_range sets wb_handover, -1).
#include "res://addons/worldbuilder/lod/handover.gdshaderinc"
#include "res://addons/worldbuilder/lod/leaf_edge.gdshaderinc"

uniform sampler2D albedo_atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D normal_atlas : filter_linear_mipmap, repeat_disable;
uniform int frames = 6;
uniform bool card = false;
uniform vec3 centre = vec3(0.0);   // the asset's middle at scale 1 (the capture's centre)
uniform float radius = 1.0;        // its bounding sphere at scale 1 (the capture's half size)
uniform float alpha_cut = 0.4;
// The quad stands in the middle of the crown, so half the crown's own shadow would fall on it. Light and
// shadow are taken where the crown's near side bulges instead, this share of the radius toward the eye.
uniform float light_bulge : hint_range(0.0, 1.0) = 0.4;

varying vec2 quad_uv;
varying float bulge_m;
varying vec2 grid;
varying vec3 axis_x;   // the instance's own x and z axes in the world (unit), for normals
varying vec3 axis_z;

vec2 hemi_oct(vec3 d) {
	d.y = max(d.y, 0.0);
	d /= abs(d.x) + d.y + abs(d.z);
	return vec2(d.x + d.z, d.x - d.z) * 0.5 + 0.5;
}

vec3 hemi_oct_dir(vec2 uv) {
	vec2 t = uv * 2.0 - 1.0;
	vec2 p = vec2(t.x + t.y, t.x - t.y) * 0.5;
	return normalize(vec3(p.x, 1.0 - abs(p.x) - abs(p.y), p.y));
}

vec3 frame_direction(vec2 cell) {
	if (card) {
		float a = TAU * cell.x / float(frames);
		return vec3(sin(a), 0.0, cos(a));
	}
	return hemi_oct_dir(cell / float(frames - 1));
}

mat3 frame_basis(vec3 z) {
	vec3 x = abs(z.y) > 0.999 ? vec3(1.0, 0.0, 0.0) : normalize(cross(vec3(0.0, 1.0, 0.0), z));
	return mat3(x, cross(z, x), z);
}

void vertex() {
	vec3 c = (MODEL_MATRIX * vec4(centre, 1.0)).xyz;
	float s = length(MODEL_MATRIX[0].xyz);
	vec3 to_eye = PROJECTION_MATRIX[3][3] > 0.5 ? INV_VIEW_MATRIX[2].xyz : CAMERA_POSITION_WORLD - c;
	axis_x = MODEL_MATRIX[0].xyz / s;
	axis_z = MODEL_MATRIX[2].xyz / s;
	vec3 local = vec3(dot(to_eye, axis_x), dot(to_eye, MODEL_MATRIX[1].xyz / s), dot(to_eye, axis_z));
	if (card) {
		to_eye.y = 0.0;
		local.y = 0.0;
	}
	to_eye = normalize(to_eye + vec3(0.0, 1e-6, 0.0));
	local = normalize(local + vec3(0.0, 1e-6, 0.0));
	mat3 b = frame_basis(to_eye);
	vec2 o = vec2(UV.x - 0.5, 0.5 - UV.y) * 2.0 * radius * s;
	VERTEX = c + b[0] * o.x + b[1] * o.y;
	if (wind_strength > 0.0) {
		vec3 base = MODEL_MATRIX[3].xyz;
		float h = clamp((VERTEX.y - base.y) / max(wind_height * s, 0.1), 0.0, 1.0);
		VERTEX.xz += normalize(wind_direction + vec2(1e-5)) * wind_trunk_bend(base, h, TIME) * s;
	}
	NORMAL = b[2];
	bulge_m = radius * s * light_bulge;
	quad_uv = UV;
	if (card) {
		grid = vec2(fract(atan(local.x, local.z) / TAU + 1.0) * float(frames), 0.0);
	} else {
		grid = hemi_oct(local) * float(frames - 1);
	}
	wb_share = handover_vertex(VERTEX, MODEL_MATRIX, MAIN_CAM_INV_VIEW_MATRIX, INV_VIEW_MATRIX, 0.0);
}

void take(vec2 cell, float w, inout vec4 a, inout vec4 n, inout vec3 nl) {
	vec2 size = card ? vec2(float(frames), 1.0) : vec2(float(frames));
	vec2 uv = (cell + quad_uv) / size;
	a += texture(albedo_atlas, uv) * w;
	vec4 m = texture(normal_atlas, uv);
	n += m * w;
	nl += frame_basis(frame_direction(cell)) * (m.rgb * 2.0 - 1.0) * w * m.a;
}

void fragment() {
	vec4 a = vec4(0.0);
	vec4 n = vec4(0.0);
	vec3 nl = vec3(0.0);
	if (card) {
		float f0 = floor(grid.x);
		float t = grid.x - f0;
		take(vec2(mod(f0, float(frames)), 0.0), 1.0 - t, a, n, nl);
		take(vec2(mod(f0 + 1.0, float(frames)), 0.0), t, a, n, nl);
	} else {
		float top = float(frames - 1);
		vec2 g = clamp(grid, vec2(0.0), vec2(top));
		vec2 g0 = min(floor(g), vec2(top - 1.0));
		vec2 t = g - g0;
		take(g0, (1.0 - t.x) * (1.0 - t.y), a, n, nl);
		take(g0 + vec2(1.0, 0.0), t.x * (1.0 - t.y), a, n, nl);
		take(g0 + vec2(0.0, 1.0), (1.0 - t.x) * t.y, a, n, nl);
		take(g0 + vec2(1.0, 1.0), t.x * t.y, a, n, nl);
	}
	vec3 axis_y = cross(axis_z, axis_x);
	vec3 nw = normalize(axis_x * nl.x + axis_y * nl.y + axis_z * nl.z + vec3(0.0, 1e-4, 0.0));
	ALBEDO = a.rgb;
	vec2 size = card ? vec2(float(frames), 1.0) : vec2(float(frames));
	float lod = textureQueryLod(normal_atlas, quad_uv / size).x;
	float cover = n.a * leaf_cover_scale(lod, 0.0) * handover_alpha(wb_share, 0.5);
	ALPHA = leaf_alpha(cover, alpha_cut, 0.0, VERTEX);
	ALPHA_SCISSOR_THRESHOLD = leaf_scissor(cover, alpha_cut, 0.0, VERTEX);
	ALPHA_ANTIALIASING_EDGE = leaf_edge(cover, alpha_cut, 0.0, VERTEX);
	ALPHA_TEXTURE_COORDINATE = quad_uv * 1e-3;   // no mip guess of Godot's: the table does it
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	vec2 off = quad_uv * 2.0 - 1.0;
	LIGHT_VERTEX = VERTEX + VIEW * bulge_m * sqrt(max(1.0 - dot(off, off), 0.0));
	ROUGHNESS = 1.0;
	SPECULAR = 0.2;
}
