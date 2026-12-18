shader_type spatial;
render_mode cull_disabled;
// Neon whose colour is set per placement (Instance Shader Parameters, or the
// kit scene's "color"). Matches the neon_*.tres materials. Black switches it off.
instance uniform vec3 neon_color : source_color = vec3(0.2, 0.9, 1.0);
uniform float energy = 6.0;

void fragment() {
	ALBEDO = neon_color;
	ROUGHNESS = 0.5;
	EMISSION = neon_color * energy;
}
