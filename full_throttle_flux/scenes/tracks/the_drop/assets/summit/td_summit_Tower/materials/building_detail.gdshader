shader_type spatial;
// Baked atlas (UV) plus a tiling grain in metres (UV2) that fades out with distance.

#include "res://scenes/tracks/the_drop/assets/td_orange.gdshaderinc"

uniform sampler2D base_map : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D orm_map : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D emissive_map : source_color, hint_default_black, filter_linear_mipmap;
uniform sampler2D detail_map : filter_linear_mipmap_anisotropic, repeat_enable; // rg normal, b value
uniform float emission_energy = 5.0;
uniform float detail_value : hint_range(0.0, 1.0) = 0.2;
uniform float detail_normal : hint_range(0.0, 1.0) = 0.16;
uniform float detail_near = 60.0;
uniform float detail_far = 220.0;

void fragment() {
	vec3 orm = texture(orm_map, UV).rgb;
	vec3 d = texture(detail_map, UV2).rgb * 2.0 - 1.0;
	// glazing is smooth: leave it alone
	float f = (1.0 - smoothstep(detail_near, detail_far, length(VERTEX))) * smoothstep(0.12, 0.3, orm.g);
	ALBEDO = td_orange(texture(base_map, UV).rgb) * (1.0 + d.b * detail_value * f);
	AO = orm.r;
	AO_LIGHT_AFFECT = 0.1;
	ROUGHNESS = clamp(orm.g + d.b * 0.2 * f, 0.04, 1.0);
	METALLIC = orm.b;
	NORMAL_MAP = vec3(texture(normal_map, UV).rg + d.rg * 0.5 * detail_normal * f, 1.0);
	EMISSION = texture(emissive_map, UV).rgb * emission_energy;
}
