// Floes (make_sea.py, floe_mesh). Many lie in one mesh: every vertex carries its floe's middle, so that each one rides the sea's
// own waves by itself. A floe feels only waves longer than it is wide: it reads the smaller copies of the waves' pictures.
shader_type spatial;
render_mode cull_back;
uniform sampler2D sea_map : hint_default_white, repeat_disable, filter_linear;
uniform vec3 sea_at = vec3(0.0, 0.0, 1.0);
#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"
#include "res://addons/worldbuilder/water/sea_waves.gdshaderinc"
#include "res://scenes/tracks/the_drop/land/sea/drop_ice.gdshaderinc"

uniform float still_m = 1100.0;       // further off they lie still: a wave there is less than a pixel

varying vec3 own;           // in the floe's own frame: no two show the same part of the ice
varying vec3 own_n;
varying vec4 about;         // height over the water, dice, snow, edge

float lift_at(vec2 xz, float reach) {
	vec2 open = sea_shelter(xz);
	return sea_lift(xz, sea_place(xz), open.x, open.y, reach).y;
}

void vertex() {
	vec2 middle = CUSTOM0.xy;
	float radius = CUSTOM0.z;
	float dice = CUSTOM0.w;
	vec2 off = VERTEX.xz - middle;
	about = vec4(VERTEX.y, dice, COLOR.r, COLOR.g);
	float turn = dice * TAU;
	mat2 turned = mat2(vec2(cos(turn), sin(turn)), vec2(-sin(turn), cos(turn)));
	own = vec3(turned * off + dice * vec2(371.0, 173.0), VERTEX.y).xzy;
	own_n = vec3(turned * NORMAL.xz, NORMAL.y).xzy;
	float away = distance(CAMERA_POSITION_WORLD, vec3(middle.x, sea_y, middle.y));
	float moves = 1.0 - smoothstep(still_m * 0.7, still_m, away);
	if (moves > 0.0) {
		float reach = max(radius * 45.0, 61.0);
		// slow ways of its own
		float slow = TIME * 0.11 + dice * 40.0;
		vec2 wander = vec2(sin(slow), sin(slow * 0.83 + 2.0)) * min(0.10 * radius, 0.22);
		float yaw = 0.03 * sin(slow * 0.61 + dice * 9.0);
		off += vec2(-off.y, off.x) * yaw + wander;
		vec2 c = middle + wander;
		float r = max(radius * 0.7, 0.8);
		float up = lift_at(c, reach);
		vec2 lean = vec2(lift_at(c + vec2(r, 0.0), reach) - up, lift_at(c + vec2(0.0, r), reach) - up) / r;
		lean = clamp(lean * 0.8, vec2(-0.22), vec2(0.22));
		VERTEX += (vec3(middle.x + off.x, VERTEX.y + up + dot(lean, off), middle.y + off.y) - VERTEX) * moves;
		NORMAL = normalize(NORMAL + vec3(-lean.x, 0.0, -lean.y) * NORMAL.y * moves);
		own_n = normalize(own_n);
	}
}

void fragment() {
	vec3 n = normalize(own_n);
	vec3 color;
	float rough;
	float spec;
	vec3 bend;
	ice_look(own, n, about.x, about.z, about.w * (1.0 - smoothstep(0.6, 0.95, n.y)) + about.w * 0.35, color, rough, spec, bend);
	color *= 0.86 + 0.18 * about.y;
	ALBEDO = color;
	ROUGHNESS = rough;
	SPECULAR = spec;
	// the relief bends the normal the floe has in the picture; its turn round the floe's own middle is undone
	float turn = about.y * TAU;
	bend = vec3(cos(turn) * bend.x + sin(turn) * bend.z, bend.y, -sin(turn) * bend.x + cos(turn) * bend.z);
	NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(bend, 0.0)).xyz);
}
