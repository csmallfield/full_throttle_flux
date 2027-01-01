// The shelf of ice along the waterline (make_sea.py, ice_foot).
shader_type spatial;
render_mode cull_back;
#include "res://scenes/tracks/the_drop/land/sea/drop_ice.gdshaderinc"

varying vec3 at;
varying vec3 up_is;

void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	up_is = NORMAL;
}

void fragment() {
	vec3 n = normalize(up_is);
	vec3 color;
	float rough;
	float spec;
	vec3 bend;
	float slow = texture(snow_color, at.xz / 61.0).a;
	ice_look(at, n, at.y - sea_y, 0.55 + 0.9 * slow, 1.0 - smoothstep(0.45, 0.8, n.y), color, rough, spec, bend);
	ALBEDO = color;
	ROUGHNESS = rough;
	SPECULAR = spec;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(n + bend), 0.0)).xyz);
}
