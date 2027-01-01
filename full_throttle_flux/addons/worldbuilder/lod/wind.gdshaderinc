// Wind for scatter meshes, in the vertex shader. Include it, then in vertex():
//
//	wind_apply(VERTEX, NORMAL, TANGENT, BINORMAL, CUSTOM0, CUSTOM1, MODEL_MATRIX, TIME, flutter);
//
// (flutter: 1.0 for leaves, 0.0 for wood). The global state (direction, strength) is set on the
// materials by Wind.apply (lod/wind.gd); everything else is per material and tunable.
//
// Motion, after e-on Plant Factory's wind model and Unreal's Pivot Painter:
// - steady wind: everything bends away from it, more as it strengthens;
// - breeze: sway around that bend, larger and faster in stronger wind, with gusts that travel across
//   the map in the wind's direction (the ground's gust field, gusts.gdshaderinc, the same one the grass
//   reads, so a gust crosses a tree and the grass under it together);
// - three levels: the trunk bends from the ground (by height), each bough turns about the point where
//   it leaves the trunk, each branch about the point where it leaves its bough (child first, then
//   parent, so branches ride on their boughs); leaves flutter.
// The bough and branch data come from the mesh's custom channels (tools/trees/add_wind.gd):
// CUSTOM0 bough pivot xyz + length, CUSTOM1 branch pivot xyz + length; a length of 0 means no such
// level. Each vertex turns about an axis across the line from its pivot to it. A mesh without the
// channels gets the trunk bend only.

uniform vec2 wind_direction = vec2(1.0, 0.0);   // where the wind blows to, world x/z (Wind.apply)
uniform float wind_strength = 0.0;              // 0 calm, 1 a strong breeze, 2 a gale (Wind.apply)
uniform float wind_height = 15.0;               // the plant's height at scale 1 (m): trunk bend shape
uniform float wind_trunk : hint_range(0.0, 4.0) = 1.0;
uniform float wind_bough : hint_range(0.0, 4.0) = 1.0;
uniform float wind_branch : hint_range(0.0, 4.0) = 1.0;
uniform float wind_flutter : hint_range(0.0, 4.0) = 1.0;
uniform float wind_speed : hint_range(0.0, 4.0) = 1.0;
uniform float wind_gustiness : hint_range(0.0, 1.0) = 0.5;
uniform float wind_gust_size_m = 14.0;          // as the grass's gust_size_m and gust_speed_mps
uniform float wind_gust_speed_mps = 6.0;

#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"

vec3 wind_rotate(vec3 v, vec3 axis, float angle) {
	float c = cos(angle);
	float s = sin(angle);
	return v * c + cross(axis, v) * s + axis * dot(axis, v) * (1.0 - c);
}

float wind_hash(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}

// Gust factor at a world position, 0..1: the shared ground field at the plant's base.
float wind_gust(vec2 world_xz, vec2 dir, float time) {
	return gust_field(world_xz, dir, time, wind_strength, wind_gust_size_m, wind_gust_speed_mps);
}

// One level (bough or branch) turning about its pivot: a steady bend away from the wind, plus sway
// along it and a smaller bob across it.
// Amplitudes at strength 1 (a strong breeze; radians unless noted), set so a 15 m oak moves about as
// much as a real one: trunk top ~10 cm, bough tips ~10 cm, branch tips ~15-25 cm, leaves a few cm.
const float WIND_TRUNK_BEND = 0.006;   // trunk top offset, share of wind_height
const float WIND_LEVEL_BEND = 0.010;   // steady turn of a bough or branch away from the wind
const float WIND_LEVEL_SWAY = 0.008;   // sway about that turn
const float WIND_LEVEL_BOB = 0.005;    // bob across it
const float WIND_FLUTTER_M = 0.025;    // leaf flutter, metres along the normal

void wind_level(inout vec3 v, inout vec3 n, inout vec3 t, inout vec3 b, vec4 pivot, vec3 rest, vec3 wdir,
		float e, float scale, float freq, float time, float seed) {
	if (pivot.w <= 0.0 || scale <= 0.0) {
		return;
	}
	vec3 d = normalize(rest - pivot.xyz + vec3(1e-5));
	vec3 bend_axis = cross(d, wdir);
	float bl = length(bend_axis);
	bend_axis = bl > 0.05 ? bend_axis / bl : normalize(cross(d, vec3(0.0, 1.0, 0.0)) + vec3(1e-5));
	vec3 bob_axis = normalize(cross(d, vec3(0.0, 1.0, 0.0)) + vec3(1e-5));
	// longer parts are more flexible (Plant Factory's "boost on long segment"), within reason
	float flex = clamp(pivot.w / 8.0, 0.5, 1.5);
	float phase = seed * 6.2832;
	float sway = sin(time * freq + phase) * 0.7 + sin(time * freq * 2.13 + phase * 1.7) * 0.3;
	float a_bend = scale * flex * e * (WIND_LEVEL_BEND + WIND_LEVEL_SWAY * sway);
	float a_bob = scale * flex * e * WIND_LEVEL_BOB * sin(time * freq * 1.37 + phase * 2.3);
	vec3 p = pivot.xyz;
	v = p + wind_rotate(wind_rotate(v - p, bend_axis, a_bend), bob_axis, a_bob);
	n = wind_rotate(wind_rotate(n, bend_axis, a_bend), bob_axis, a_bob);
	t = wind_rotate(wind_rotate(t, bend_axis, a_bend), bob_axis, a_bob);
	b = wind_rotate(wind_rotate(b, bend_axis, a_bend), bob_axis, a_bob);
}

// The effective strength e (with gusts) and the time scale at an instance's world origin.
vec2 wind_drive(vec3 origin, float time) {
	// (the field keeps the grass's clock, so the gusts line up; wind_speed scales the sway only.
	// Its mean is about 0.4, hence 0.5 + 1.25 g for a mean of about 1)
	float g = wind_gust(origin.xz, wind_direction, time);
	float e = wind_strength * mix(1.0, 0.5 + 1.25 * g, wind_gustiness);
	float speed = wind_speed * (0.7 + 0.5 * min(wind_strength, 2.0));
	return vec2(e, speed);
}

// How far (m, at scale 1) the trunk carries a point at height fraction h (0 ground, 1 top) toward the
// wind. Shared by the mesh and its impostor, so the two sway alike.
float wind_trunk_bend(vec3 origin, float h, float time) {
	vec2 es = wind_drive(origin, time);
	float seed = wind_hash(floor(origin * 0.5));
	float tm = time * es.y;
	float sway = sin(tm * 0.7 + seed * 6.2832) * 0.6 + sin(tm * 1.53 + seed * 4.0) * 0.4;
	return wind_trunk * es.x * wind_height * WIND_TRUNK_BEND * (1.0 + 0.5 * sway) * h * h;
}

void wind_apply(inout vec3 v, inout vec3 n, inout vec3 t, inout vec3 b, vec4 c0, vec4 c1,
		mat4 model, float time, float flutter) {
	if (wind_strength <= 0.0) {
		return;
	}
	vec3 origin = model[3].xyz;
	// wind direction in the instance's own axes (instances are turned and uniformly scaled)
	vec3 wdir = normalize(transpose(mat3(model)) * vec3(wind_direction.x, 0.0, wind_direction.y) + vec3(1e-5));
	wdir = normalize(vec3(wdir.x, 0.0, wdir.z) + vec3(1e-5));
	float seed = wind_hash(floor(origin * 0.5));
	// stronger wind: more motion and faster (Plant Factory's influence/speed on breeze)
	vec2 es = wind_drive(origin, time);
	float e = es.x;
	float tm = time * es.y;
	vec3 rest = v;
	// leaves: small fast flutter along the normal, in waves through the crown
	if (flutter > 0.0 && wind_flutter > 0.0) {
		float f = sin(tm * 7.0 + dot(rest, vec3(1.7, 2.3, 1.1)) + seed * 6.2832) * sin(tm * 3.1 + rest.y * 0.7);
		v += n * f * WIND_FLUTTER_M * e * wind_flutter * flutter;
	}
	wind_level(v, n, t, b, c1, rest, wdir, e, wind_branch, 1.6, tm, wind_hash(c1.xyz + seed));
	wind_level(v, n, t, b, c0, rest, wdir, e, wind_bough, 0.9, tm, wind_hash(c0.xyz + seed + 0.37));
	// trunk: bends from the ground, the top most (keeps each vertex's distance from the base)
	float bend = wind_trunk_bend(origin, clamp(rest.y / max(wind_height, 0.1), 0.0, 1.0), time);
	float len = length(v);
	v += wdir * bend;
	v = normalize(v) * len;
}
