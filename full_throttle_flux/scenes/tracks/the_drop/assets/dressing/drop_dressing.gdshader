shader_type spatial;
// The Drop's track equipment: painted panels, steel, lamps, and the snow and rime on them. One material for every piece, so a piece is one draw call.
// Made for the meshes of tools/the_drop/dressing/make_pieces.gd:
//   COLOR.rgb  paint, or the lamp's light (linear)      COLOR.a  how much snow may lie here (0 on the road: ships blow it off)
//   UV         roughness, metal                         UV2.x    how strongly it shines
// One texture sample.

#include "res://scenes/tracks/the_drop/assets/td_orange.gdshaderinc"

uniform sampler2D wear : filter_linear_mipmap_anisotropic, repeat_enable;       // the supports' (make_wear.py)
uniform vec3 snow_tint : source_color = vec3(0.93, 0.95, 0.97);
uniform vec2 wind = vec2(0.643, -0.766);       // where it blows to (x, z), as in drop_ground.gdshaderinc
uniform float frost : hint_range(0.0, 1.0) = 0.45;      // rime on the faces that look into the wind

global uniform float env_wetness;

varying vec3 at;
varying vec3 facing;

void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	facing = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	vec3 n = normalize(facing);
	float side = abs(n.x) > abs(n.z) ? at.z : at.x;
	vec4 w = texture(wear, (abs(n.y) > 0.7 ? at.xz : vec2(side, at.y)) / 7.0);
	float shines = step(0.001, UV2.x);
	vec3 color = mix(td_orange(COLOR.rgb), COLOR.rgb, shines) * mix(mix(0.90, 1.05, w.r) * mix(1.0, 0.78, w.g * w.g), 1.0, shines);
	float rough = mix(UV.x * mix(0.9, 1.15, w.r), 0.5, shines);
	float lie = smoothstep(0.52, 0.74, n.y + (w.r - 0.5) * 0.35) * smoothstep(0.1, 0.5, COLOR.a);
	float into = dot(n.xz, -wind);
	lie = max(lie, smoothstep(0.62, 1.0, into * 0.42 + w.a * 0.5 + w.g * 0.2) * frost * COLOR.a) * (1.0 - shines);
	float damp = env_wetness * (1.0 - lie);
	color *= 1.0 - 0.25 * damp;
	rough = mix(rough, 0.3, damp * 0.6);
	ALBEDO = mix(color, snow_tint * mix(0.88, 1.0, w.b), lie);
	ROUGHNESS = mix(rough, 0.8, lie);
	METALLIC = UV.y * (1.0 - lie);
	EMISSION = COLOR.rgb * UV2.x;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
