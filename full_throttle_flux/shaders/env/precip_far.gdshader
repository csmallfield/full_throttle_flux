// v35 Phase 4: the far precipitation layer. A cylinder around the camera
// (drawn from inside) with procedural streaks (rain), flecks (snow) or wind
// sheets (dust storm) scrolling over it: depth for heavy weather at almost
// no cost. Soft against the depth buffer so buildings in front cut it.
// The snow's flecks are thresholded noise with cells of 1-2 m, so against
// something dark they show as large angular patches. `flakes` (a track turns
// it on: TrackEnvironment.fine_far_snow) draws real flakes instead.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_front, shadows_disabled, fog_disabled;

uniform vec4 tint : source_color = vec4(0.75, 0.78, 0.82, 1.0);
uniform float opacity = 0.15;
uniform vec2 cells = vec2(1.4, 0.06);  // pattern cells per metre (around, up)
uniform vec2 scroll = vec2(0.0, 11.0); // m/s (around, down)
uniform float threshold = 0.62;        // higher = sparser
uniform float sharpness = 0.08;
uniform float soft_depth = 6.0;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear;

group_uniforms fine_flakes;
// 0 = the patterns above. Over 0: single flakes, and this is how strongly one shows.
uniform float flakes = 0.0;
uniform float amount = 0.25;              // how much falls, 0..1: how many flakes
uniform float flake_m = 0.035;            // a flake's radius, m
uniform float fall = 1.4;                 // m/s, when the camera is slow
uniform vec3 way = vec3(0.0, 0.0, -1.0);  // where the camera moves to
uniform float gone = 0.0;                 // how far it has come, m
uniform float rush = 0.0;                 // 1 = at speed: the flakes stream past
uniform float streak = 0.0;               // half a flake's smear at this speed, m

varying vec3 v_local;

float h21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

// Value noise that tiles every `period` cells along x, so the pattern wraps
// around the cylinder without a seam.
float vnoise(vec2 p, float period) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float x0 = mod(i.x, period);
	float x1 = mod(i.x + 1.0, period);
	return mix(mix(h21(vec2(x0, i.y)), h21(vec2(x1, i.y)), u.x),
		mix(h21(vec2(x0, i.y + 1.0)), h21(vec2(x1, i.y + 1.0)), u.x), u.y);
}

float h_int(ivec2 c, int salt) {
	uvec2 q = uvec2(c) * uvec2(1597334677u, 3812015801u) + uint(salt) * 2654435769u;
	uint h = (q.x ^ q.y) * 1597334677u;
	h = (h ^ (h >> 15u)) * 2246822519u;
	return float((h ^ (h >> 13u)) & 0xffffffu) / 16777216.0;
}

// One flake in each cell of a surface. p: metres on it, cell: a cell's size, around: how many cells go round,
// px: the size of a pixel there in both directions, half_long: half a flake's length along y, m.
float flake_sheet(vec2 p, vec2 cell, int around, vec2 px, float half_long, int salt) {
	vec2 q = p / cell;
	ivec2 c = ivec2(floor(q));
	c = ivec2(((c.x % around) + around) % around, c.y & 4095);
	vec2 there = vec2(h_int(c, salt), h_int(c, salt + 1));
	float size = 0.6 + 0.8 * h_int(c, salt + 2);
	vec2 r = vec2(flake_m * size, max(flake_m * size, half_long));
	// never finer than a pixel, or it would flicker: paler instead
	vec2 drawn = max(r, px * 0.9);
	float pale = (r.x / drawn.x) * (r.y / drawn.y) * min(1.0, 1.6 * flake_m / r.y + 0.35);
	vec2 margin = min(drawn / cell, vec2(0.5));
	vec2 d = (fract(q) - mix(margin, 1.0 - margin, there)) * cell / drawn;
	float there_is = step(h_int(c, salt + 3), clamp(0.25 + amount, 0.0, 1.0));
	// what single flakes come to where they get too close to tell apart
	float even = 1.0 - smoothstep(0.15, 0.45, max(drawn.x / cell.x, drawn.y / cell.y));
	float all = 1.2 * drawn.x * drawn.y / (cell.x * cell.y) * clamp(0.25 + amount, 0.0, 1.0);
	return mix(min(all, 1.0), (1.0 - smoothstep(0.1, 1.0, length(d))) * there_is, even) * pale;
}

// Far snow as single flakes. At speed they lie on three tunnels round the camera's path, still in the world, so they stream out from the
// point it flies to and never pop up. When it's slow they fall on three upright cylinders.
float far_flakes(vec3 dir, float scene_away, float px) {
	float open = 1.0;
	vec3 side = normalize(cross(way, abs(way.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 over = cross(side, way);
	vec3 d = vec3(dot(dir, side), dot(dir, over), dot(dir, way));
	float off = max(length(d.xy), 1e-3);
	float turn = atan(d.y, d.x) / 6.2831853 + 0.5;
	float flat_off = max(length(dir.xz), 1e-3);
	float flat_turn = atan(dir.z, dir.x) / 6.2831853 + 0.5;
	for (int i = 0; i < 3; i++) {
		float radius = i == 0 ? 15.0 : (i == 1 ? 25.0 : 41.0);
		float a = 0.0;
		if (rush > 0.0) {
			float away = radius / off;
			int around = int(round(6.2831853 * radius / 1.7));
			vec2 cell = vec2(6.2831853 * radius / float(around), 5.0);
			float seen = 1.0 - smoothstep(70.0, 150.0, away);
			if (seen > 0.0) {
				a = flake_sheet(vec2(turn * 6.2831853 * radius, gone + d.z * away), cell, around, vec2(px * away, px * away / off), streak, i * 7)
						* seen * clamp((scene_away - away) / 4.0, 0.0, 1.0) * rush;
			}
		}
		if (rush < 1.0) {
			float away = radius / flat_off;
			int around = int(round(6.2831853 * radius / 1.7));
			vec2 cell = vec2(6.2831853 * radius / float(around), 2.2);
			float speed = fall * (i == 0 ? 1.0 : (i == 1 ? 0.86 : 1.13));
			float b = flake_sheet(vec2((flat_turn) * 6.2831853 * radius, mod(speed * TIME, 2.2 * 4096.0) + dir.y * away), cell, around,
					vec2(px * away, px * away / flat_off), 0.0, i * 7 + 50);
			a = mix(b * clamp((scene_away - away) / 4.0, 0.0, 1.0), a, rush);
		}
		open *= 1.0 - clamp(a * flakes, 0.0, 1.0);
	}
	return 1.0 - open;
}

void vertex() {
	v_local = VERTEX;
}

void fragment() {
	if (flakes > 0.0) {
		vec3 dir = normalize(v_local);
		float there = texture(depth_tex, SCREEN_UV).r;
		vec4 seen = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, there, 1.0);
		float px = max(length(dFdx(dir)), length(dFdy(dir)));
		ALBEDO = tint.rgb;
		ALPHA = far_flakes(dir, length(seen.xyz / max(seen.w, 1e-7)), px) * (1.0 - smoothstep(0.55, 0.95, abs(v_local.y) / 25.0));
	} else {
	float radius = length(v_local.xz);
	float circ = 6.2831853 * radius;
	float period = max(1.0, round(cells.x * circ));       // whole cells around
	float around = (atan(v_local.z, v_local.x) / 6.2831853 + 0.5) * period;
	vec2 p = vec2(around + scroll.x * TIME * period / circ, (v_local.y + scroll.y * TIME) * cells.y);
	float n = vnoise(p, period) * 0.65 + vnoise(p * 3.0 + vec2(0.0, 13.1), period * 3.0) * 0.35;
	float a = smoothstep(threshold, threshold + sharpness, n);
	// Fade toward the cylinder's top and bottom.
	float hy = abs(v_local.y) / 25.0;
	a *= 1.0 - smoothstep(0.25, 0.9, hy);
	float scene = texture(depth_tex, SCREEN_UV).r;
	vec4 vpos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, scene, 1.0);
	float scene_z = -vpos.z / vpos.w;
	a *= clamp((scene_z - (-VERTEX.z)) / soft_depth, 0.0, 1.0);
	ALBEDO = tint.rgb;
	ALPHA = clamp(a * opacity, 0.0, 1.0);
	}
}
