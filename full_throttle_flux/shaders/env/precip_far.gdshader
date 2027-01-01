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

group_uniforms blizzard;
// Snow that's blown along, not falling: both 0 = none (WeatherPreset.snow_veils and snow_drift turn them on, for fine flakes only).
uniform float veils = 0.0;                // torn sheets of snow in the air, passing by
uniform float drift = 0.0;                // snakes of snow streaming over whatever stands there
uniform vec2 wind_way = vec2(0.0, -1.0);  // where the wind blows to (x, z)
uniform float wind_mps = 20.0;
uniform vec3 eye = vec3(0.0);             // the camera in the world
uniform float no_drift_below = -1000.0;   // no snakes lower than this (the sea)
// With a cube of blown snow (WeatherPreset.veil_noise) the veils are drawn from that instead: see blown_snow().
uniform bool has_air = false;
uniform sampler3D air_snow : repeat_enable, filter_linear_mipmap, hint_default_black;     // broad sheets, fine wisps, grain: each spread evenly over 0..1
uniform vec3 air_at = vec3(0.0);          // the camera in the air that the wind carries along: with the wind, up, across it, m
uniform vec3 air_way = vec3(1.0, 0.0, 0.0);   // where it moves to in there, in the same axes
uniform float air_gone = 0.0;             // how far it has come in there, m
uniform float air_strength = 0.45;         // how much one slice shows, against `veils`
uniform float air_rush = 0.0;             // 1 = at racing speed

#include "res://shaders/env/snow_drift.gdshaderinc"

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

// Sheets of snow standing at three distances round the camera, in the world and carried along by the wind. Never a closed wall.
float veils_at(vec3 dir, float scene_away) {
	float open = 1.0;
	// low over the ground and along the horizon, not overhead (the cylinder this is drawn on ends there too)
	float low = (1.0 - smoothstep(0.08, 0.50, dir.y)) * (1.0 - 0.9 * smoothstep(0.06, 0.34, -dir.y)) * (1.0 - smoothstep(0.3, 0.58, -dir.y));
	if (low <= 0.0) {
		return 0.0;
	}
	vec2 across = vec2(-wind_way.y, wind_way.x);
	for (int i = 0; i < 3; i++) {
		float away = i == 0 ? 34.0 : (i == 1 ? 85.0 : 210.0);
		float soft = clamp((scene_away - away) / (away * 0.35), 0.0, 1.0);
		if (soft <= 0.0) {
			continue;
		}
		vec3 p = eye + dir * away;
		float scale = 5.0 + away * 0.13;
		float along = dot(p.xz, wind_way) - TIME * wind_mps * (1.0 + 0.15 * float(i));
		float aside = dot(p.xz, across) * 0.8 + p.y * 1.1;
		vec2 q = vec2(along / (scale * 1.9), aside / scale);
		q.y += (wind_noise(q * vec2(0.8, 0.6), 11 + i) - 0.5) * 1.3;
		float n = wind_noise(q, 21 + i) * 0.48 + wind_noise(q * vec2(1.9, 3.1), 31 + i) * 0.27 + wind_noise(q * vec2(3.3, 8.3), 41 + i) * 0.18
				+ wind_noise(q * vec2(7.1, 15.0), 71 + i) * 0.07;
		float bank = wind_noise(vec2(along / 190.0, dot(p.xz, across) / 130.0), 51 + i);       // they come in banks
		open *= 1.0 - veils * soft * low * smoothstep(0.40, 0.78, n) * smoothstep(0.25, 0.75, bank);
	}
	return 1.0 - open;
}

// Snow in the air as what it is: a cloud of grains that the wind has stirred (tools/the_drop/make_veils.py), cut into SHEETS slices across the
// camera's way. Each slice stays where it is in the air while the camera comes up to it, so sheets grow, open and go past as real ones do;
// it comes in far off and is gone before it's close. Grain inside, torn at the edges, and no lines that all point at one place.
// Returns how much light it takes away, and how bright it is.
const int SHEETS = 8;
const float SHEET_M = 34.0;      // from one slice to the next

vec2 blown_snow(vec3 dir, float scene_away, float px) {
	float low = (1.0 - smoothstep(0.08, 0.50, dir.y)) * (1.0 - 0.9 * smoothstep(0.06, 0.34, -dir.y)) * (1.0 - smoothstep(0.3, 0.58, -dir.y));
	if (low <= 0.0) {
		return vec2(0.0, 1.0);
	}
	vec3 d = vec3(dot(dir.xz, wind_way), dir.y, dot(dir.xz, vec2(-wind_way.y, wind_way.x)));
	float flat_way = mix(1.0, max(dot(d, air_way), 0.3), air_rush);      // at speed slices are level across the way, else they're round
	float part = fract(air_gone / SHEET_M);
	float open = 1.0;
	float light = 0.0;
	for (int i = 0; i < SHEETS; i++) {
		float ahead = (float(i) + 1.0 - part) * SHEET_M;
		float away = ahead / flat_way;
		float shown = smoothstep(10.0, 60.0, ahead) * (1.0 - smoothstep(float(SHEETS - 2) * SHEET_M, float(SHEETS) * SHEET_M, ahead))
				* clamp((scene_away - away) / (12.0 + away * 0.15), 0.0, 1.0);
		if (shown <= 0.0) {
			continue;
		}
		vec3 p = air_at + d * away;
		float lod = log2(px * away * 128.0);      // and minus the size of what's read: a voxel isn't finer than a pixel
		vec3 q = vec3((p.x + 0.6 * p.y) * 0.30, p.y * 1.25, p.z);      // drawn out along the wind, and leaning with it
		float bank = textureLod(air_snow, q / 790.0, 0.0).r;      // they come in banks
		float sheets = textureLod(air_snow, q / 290.0 + 0.37, max(lod - 8.2, 0.6)).r;
		float most = sheets * 0.62 + bank * 0.38;
		if (most < 0.34) {
			continue;
		}
		float wisps = textureLod(air_snow, q / 88.0, max(lod - 6.5, 0.0)).g;
		float grain = textureLod(air_snow, p / 13.0, max(lod - 3.7, 0.0)).b;
		float n = most + (wisps - 0.5) * 0.20;
		float thick = smoothstep(0.40, 1.05, n) * (0.45 + 1.1 * grain);
		float a = clamp(veils * air_strength * thick * shown * low, 0.0, 1.0);
		light += open * a * mix(0.80, 1.12, smoothstep(0.35, 0.8, n));
		open *= 1.0 - a;
	}
	return vec2(1.0 - open, light / max(1.0 - open, 1e-4));
}

// Spindrift over the road, the walls and the snow, from the depth of what's drawn there. Not close by, where it would lie on the ships too:
// there the road draws it itself (spindrift_near).
float drift_at(vec3 p, vec3 camera, float away, float flat_by) {
	float road = spindrift_near(p - camera);
	float shown = (1.0 - smoothstep(140.0, 330.0, away)) * step(no_drift_below, p.y) * spindrift_level(flat_by);
	if (shown <= 0.0 || road >= 1.0) {
		return 0.0;
	}
	float all = drift * shown * spindrift(p, away, wind_way, TIME * wind_mps);
	return all * (1.0 - road) / (1.0 - all * road);     // over what the road has drawn that makes `all`
}

void vertex() {
	if (drift > 0.0) {
		VERTEX.y *= 4.0;      // or a road that goes steeply down would be seen below its end, without snow on it
	}
	v_local = VERTEX;
}

void fragment() {
	if (flakes > 0.0) {
		vec3 dir = normalize(v_local);
		float there = texture(depth_tex, SCREEN_UV).r;
		vec4 seen = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, there, 1.0);
		float px = max(length(dFdx(dir)), length(dFdy(dir)));
		ALBEDO = tint.rgb;
		float scene_away = length(seen.xyz / max(seen.w, 1e-7));
		ALPHA = far_flakes(dir, scene_away, px) * (1.0 - smoothstep(0.55, 0.95, abs(v_local.y) / 25.0));
		if (veils + drift > 0.0) {
			float open = 1.0 - ALPHA;
			vec3 there = eye + dir * scene_away;
			// how level it is there: on a wall the streams would hang like curtains
			vec3 up = cross(dFdx(there), dFdy(there));
			float flat_by = abs(up.y) / max(length(up), 1e-9);
			if (drift > 0.0 && scene_away < 330.0) {
				// from the picture's own camera: `eye` can be a frame behind it, and then this wouldn't fit what the road draws
				open *= 1.0 - drift_at((INV_VIEW_MATRIX * vec4(seen.xyz / seen.w, 1.0)).xyz, CAMERA_POSITION_WORLD, scene_away, flat_by);
			}
			if (veils > 0.0) {
				if (has_air) {
					vec2 air = blown_snow(dir, scene_away, px);
					ALBEDO *= mix(1.0, air.y, air.x / max(1.0 - open * (1.0 - air.x), 1e-4));
					open *= 1.0 - air.x;
				} else {
					open *= 1.0 - veils_at(dir, scene_away);
				}
			}
			ALPHA = 1.0 - open;
		}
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
