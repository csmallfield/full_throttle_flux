shader_type spatial;
// Ship exterior and cockpit (Kestrel, Tiburon), with team paint and clear coat. ShipRig sets the
// instance uniforms: the colours from a ShipLivery, the lights from the controls.
//
// Maps: MRCW = metallic, roughness, coat, white band mask (alpha).
// Team = masks for shell, panels, trim, stripes (alpha).
// Vertex colour = which light group a lit part belongs to, see light_levels.
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D base_map : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D team_map : hint_default_transparent, filter_linear_mipmap_anisotropic;
uniform sampler2D mrcw_map : filter_linear_mipmap_anisotropic;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D emissive_map : source_color, hint_default_black, filter_linear_mipmap;
uniform bool has_team = true;
// Both are softer than the source materials (coat 0.21, paint about 0.31): the hull
// is made of large flat faces, and at those values a whole face flashes white and
// blooms when it lines up with the sun.
uniform float coat_roughness : hint_range(0.0, 1.0) = 0.9;
uniform float paint_min_roughness : hint_range(0.0, 1.0) = 0.5;
uniform float emission_energy = 4.0;

// Per ship, so all ships share one material.
instance uniform vec3 shell_color : source_color = vec3(0.12549, 0.65098, 0.77647);
instance uniform vec3 panel_color : source_color = vec3(0.90588, 0.62353, 0.02745);
instance uniform vec3 trim_color : source_color = vec3(0.12549, 0.65098, 0.77647);
instance uniform vec3 stripe_color : source_color = vec3(0.87059, 0.10196, 0.13333);
instance uniform vec3 band_color : source_color = vec3(0.86275, 0.89020, 0.89804);
// Engine rings, boost jets, brake lights, lift coils.
instance uniform vec4 light_levels = vec4(1.0);

// The colours this ship's base map is painted in (linear, from the model's
// package). Paint shifts away from these, which keeps the wear and shading in the
// map. They belong to the texture: a livery never changes them. Defaults: Kestrel.
uniform vec3 stock_shell = vec3(0.01444384, 0.38132611, 0.56471163);
uniform vec3 stock_panels = vec3(0.79910284, 0.34670410, 0.00212469);
uniform vec3 stock_trim = vec3(0.01444384, 0.38132611, 0.56471163);
uniform vec3 stock_stripes = vec3(0.73046088, 0.01032982, 0.01599629);
uniform vec3 stock_band = vec3(0.71569365, 0.76815128, 0.78353792);

varying vec4 groups;
void vertex() { groups = COLOR; }

void fragment() {
	vec3 base = texture(base_map, UV).rgb;
	vec4 m = texture(mrcw_map, UV);
	float paint = 0.0;
	if (has_team) {
		vec4 t = texture(team_map, UV);
		vec3 shift = (shell_color - stock_shell) * t.r + (panel_color - stock_panels) * t.g
				+ (trim_color - stock_trim) * t.b + (stripe_color - stock_stripes) * t.a
				+ (band_color - stock_band) * m.a;
		paint = clamp(dot(t, vec4(1.0)) + m.a, 0.0, 1.0);
		base = clamp(base + 1.25 * shift, 0.0, 1.0);
	}
	ALBEDO = base;
	METALLIC = m.r;
	ROUGHNESS = max(m.g, paint_min_roughness * paint);
	CLEARCOAT = m.b;
	CLEARCOAT_ROUGHNESS = coat_roughness;
	NORMAL_MAP = texture(normal_map, UV).rgb;
	// Lit parts in no group (cockpit screens, markers) are always at full.
	float ungrouped = 1.0 - clamp(dot(groups, vec4(1.0)), 0.0, 1.0);
	EMISSION = texture(emissive_map, UV).rgb * emission_energy
			* (ungrouped + dot(groups, light_levels));
}
