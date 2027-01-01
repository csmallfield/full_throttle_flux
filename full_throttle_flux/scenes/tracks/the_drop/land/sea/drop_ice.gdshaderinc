// The ice on The Drop's sea and along its shore: snow on what faces up, blue glassy ice on broken edges, wet and dark at the
// waterline. Used by drop_ice_foot.gdshader (stands still) and drop_floe.gdshader (rocks on the waves).

uniform sampler2D ice_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ice_data : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_data : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 snow_tint : source_color = vec3(0.93, 0.945, 0.96);
uniform vec3 blue_ice : source_color = vec3(0.45, 0.68, 0.76);
uniform vec3 deep_ice : source_color = vec3(0.12, 0.32, 0.38);
uniform float sea_y = -66.2;

// p: metres in the ice's own frame, n: its normal there, high: metres over the water, snowy 0..1, edge 0..1: a broken side.
void ice_look(vec3 p, vec3 n, float high, float snowy, float edge, out vec3 color, out float rough, out float spec, out vec3 bend) {
	vec3 side = abs(n);
	bool from_above = side.y > max(side.x, side.z) * 0.8;
	vec2 uv = from_above ? p.xz : (side.x > side.z ? p.zy : p.xy);
	vec4 c = texture(ice_color, uv / 6.0);
	vec4 d = texture(ice_data, uv / 6.0);
	vec4 s = texture(snow_color, p.xz / 7.0);
	vec4 sd = texture(snow_data, p.xz / 7.0);
	float face = clamp(edge, 0.0, 1.0);
	// snow lies where it's level, blown off in patches where there is little of it
	float cover = smoothstep(0.55, 0.85, n.y) * (1.0 - 0.75 * face) * smoothstep(0.0, 0.35, snowy * 1.5 - 0.35 + (s.a - 0.5) * 0.7 + (c.a - 0.5) * 0.5);
	vec3 ice = mix(c.rgb, mix(deep_ice, blue_ice, smoothstep(-0.1, 0.6, high) * (0.6 + 0.8 * c.a)), 0.35 + 0.5 * face);
	color = mix(ice, s.rgb * snow_tint, cover);
	rough = mix(max(d.z * 0.9, 0.22), max(sd.z, 0.6), cover);
	spec = mix(0.45, 0.28, cover);
	// what the waves reach is wet and dark
	float wet = 1.0 - smoothstep(0.05, 0.28, high);
	color = mix(color, color * color * vec3(0.55, 0.75, 0.80), wet);
	rough = mix(rough, 0.2, wet);
	vec2 t = mix((d.xy * 2.0 - 1.0) * 0.8, (sd.xy * 2.0 - 1.0) * 0.6, cover);
	bend = from_above ? vec3(t.x, 0.0, -t.y) : (side.x > side.z ? vec3(0.0, t.y, t.x) : vec3(t.x, t.y, 0.0));
}
