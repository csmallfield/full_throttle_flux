// The detail ring's material (G12): one per detail kind (DetailCells), drawn on MultiMeshes with
// per-instance custom data: x sway phase 0..1, y sway 0..1 (0: stiff, like pebbles), z the
// instance's fixed falloff threshold, w its brightness (the kind's tint). `albedo` is the kind's colour.
//
// Falloff (TDD 14): the same sums as DetailCells.limit and DetailCells.shown, keep them in step.
// An instance whose threshold is above limit(d) * (1 + SHRINK_BAND) has shrunk into the ground.
// (G17) Two bands: limit falls to far_density between NEAR_START * near and near (near_m, set by the
// ring, already times its reach), and instances grow to far_scale across the same stretch. `fade`
// (an instance uniform on each cell's MultiMeshInstance3D) grows a newly added cell in over 0.3 s.
//
// Wind (TDD 14 "one global wind field"): one direction and strength for every kind (the weather from
// Wind.apply, 0 calm .. 2 a gale; wind_bend_m is this kind's tip push at strength 1), gusts from the
// shared field (gusts.gdshaderinc), each instance's phase offsetting its sway, the tip bending most
// (height share squared). Sway fades out with distance before the instance itself does.
shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;

#include "res://addons/worldbuilder/lod/detail_falloff.gdshaderinc"
#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"

#include "res://addons/worldbuilder/surface/wet.gdshaderinc"

uniform vec3 albedo : source_color = vec3(0.5);
uniform float height_m = 0.5;
uniform vec2 wind_direction = vec2(1.0, 0.0);
uniform float wind_strength = 0.4;
uniform float wind_bend_m = 0.3;
uniform float gust = 0.6;
uniform float gust_size_m = 14.0;
uniform float gust_speed_mps = 6.0;
uniform float sway_hz = 0.9;

varying float tip;
varying float bright;
varying vec3 at;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float d = distance(origin.xz, CAMERA_POSITION_WORLD.xz);
	float show = detail_show(d, INSTANCE_CUSTOM.z);
	tip = clamp(VERTEX.y / height_m, 0.0, 1.0);
	bright = INSTANCE_CUSTOM.w;
	float sway = INSTANCE_CUSTOM.y;
	if (sway > 0.0 && wind_strength > 0.0) {
		float g = gust_field(origin.xz, wind_direction, TIME, wind_strength, gust_size_m, gust_speed_mps);
		float wave = sin(6.2832 * (TIME * sway_hz + INSTANCE_CUSTOM.x));
		float amount = wind_bend_m * wind_strength * sway * ((1.0 - gust) + gust * 1.6 * g) * (0.75 + 0.25 * wave)
				* (1.0 - smoothstep(max_m * 0.4, max_m * 0.8, d));
		vec3 push = vec3(wind_direction.x, 0.0, wind_direction.y) * amount * tip * tip;
		push.y = -0.3 * amount * tip * tip;   // a bent blade is a little lower
		VERTEX += inverse(mat3(MODEL_MATRIX)) * push;
	}
	VERTEX *= show * fade * detail_scale(d);
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 c = albedo * bright * mix(0.8, 1.0, tip);
	float rough = 0.95;
	float shine = 0.2;
	wet_look(wet_at(at, 0.5, 0.0, CAMERA_POSITION_WORLD), 0.6, 0.0, c, rough, shine);
	ALBEDO = c;
	ROUGHNESS = rough;
	SPECULAR = shine;
}
