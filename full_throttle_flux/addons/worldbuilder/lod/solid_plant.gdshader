shader_type spatial;
render_mode cull_disabled;
// Plants whose blades and stems are solid geometry with their colours in the vertices: reeds, rushes, sedge (tools/trees/build_solid_plant.gd).
// Opaque, with no cut-out edges, so they may stand right in water: what's under it shows through, what's over it is mirrored.
// COLOR.a: 0 at the foot, 1 at the top. CUSTOM0: the stem's foot and the plant's height, for the wind.
#include "res://addons/worldbuilder/lod/impostor_capture.gdshaderinc"
#include "res://addons/worldbuilder/lod/wind.gdshaderinc"
#include "res://addons/worldbuilder/lod/handover.gdshaderinc"

uniform vec3 tint : source_color = vec3(1.0);
uniform float variation : hint_range(0.0, 1.0) = 0.25;   // how much one plant differs from the next
uniform float translucency : hint_range(0.0, 2.0) = 0.5;

varying vec3 own;

void vertex() {
	vec3 at = MODEL_MATRIX[3].xyz;
	float a = fract(sin(dot(at.xz, vec2(12.9898, 78.233))) * 43758.5453);
	own = mix(vec3(1.0), mix(vec3(1.18, 1.05, 0.7), vec3(0.82, 0.95, 0.9), a), variation);
	if (impostor_pass == 0) {
		vec3 t = vec3(1.0, 0.0, 0.0);
		vec3 b = vec3(0.0, 0.0, 1.0);
		wind_apply(VERTEX, NORMAL, t, b, CUSTOM0, vec4(0.0), MODEL_MATRIX, TIME, 0.0);
	}
	NORMAL = normalize(NORMAL + vec3(0.0, 0.45, 0.0));
	// each tree by its own distance between mesh and impostor (handover.gdshaderinc); no cut, so out whole half way
	wb_share = handover_vertex(VERTEX, MODEL_MATRIX, MAIN_CAM_INV_VIEW_MATRIX, INV_VIEW_MATRIX, 0.5);
}

void fragment() {
	// (along the edge of a thin blade the colour is guessed past its vertices, to below 0: a power of that is no number at all)
	vec4 color = clamp(COLOR, 0.0, 1.0);
	vec3 c = pow(color.rgb, vec3(2.2)) * tint * own;
	ALBEDO = c;
	ROUGHNESS = 0.62;
	SPECULAR = 0.3;
	BACKLIGHT = c * translucency * color.a;
	if (impostor_pass > 0) {
		EMISSION = impostor_capture(impostor_pass, ALBEDO, NORMAL);
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		BACKLIGHT = vec3(0.0);
	}
}
