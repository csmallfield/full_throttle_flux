shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_schlick_ggx;
// Kestrel canopy. The tint is linear.
uniform vec3 tint = vec3(0.0091, 0.0529, 0.0976);
uniform float opacity = 0.51;
void fragment() {
	ALBEDO = tint;
	ROUGHNESS = 0.12;
	SPECULAR = 0.6;
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	ALPHA = mix(opacity, 0.95, f);
}
