shader_type spatial;
// Snow on the tops of the track's walls (tools/the_drop/dressing/wall_snow.gd). The ground's own snow pictures, two samples.

uniform sampler2D snow_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_data : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 snow_tint : source_color = vec3(0.985, 0.98, 0.975);
uniform vec2 wind = vec2(0.643, -0.766);

varying vec3 at;
varying vec3 facing;

void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	facing = NORMAL;
}

void fragment() {
	vec2 u = mat2(vec2(wind.x, -wind.y), vec2(wind.y, wind.x)) * at.xz;
	vec4 c = texture(snow_color, u / 6.0);
	vec4 d = texture(snow_data, u / 6.0);
	vec2 bend = d.xy * 2.0 - 1.0;
	vec3 n = normalize(normalize(facing) + (vec3(wind.x, 0.0, wind.y) * bend.x + vec3(wind.y, 0.0, -wind.x) * bend.y) * 0.8);
	ALBEDO = c.rgb * snow_tint;
	ROUGHNESS = max(d.b, 0.6);
	SPECULAR = 0.28;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
