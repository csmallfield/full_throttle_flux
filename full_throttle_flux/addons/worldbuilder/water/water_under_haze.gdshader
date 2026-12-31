// See water_under.gdshaderinc.
shader_type spatial;
render_mode unshaded, blend_add, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "res://addons/worldbuilder/water/water_under.gdshaderinc"

uniform float glow : hint_range(0.0, 10.0) = 7.5;     // light bounces about under water: more comes back than a look from above shows

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	Ray ray = ray_at(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX, CAMERA_POSITION_WORLD);
	float edge = max(fwidth(ray.over), 1e-5);
	// most of what comes back does so within the first few metres: how much light reaches there
	float deep = max(surface.x - CAMERA_POSITION_WORLD.y - ray.way.y * min(ray.metres, 4.0) * 0.5, 0.0);
	vec3 light = land_light * max(sun.y, 0.0) * 0.6 + land_haze.rgb;
	vec3 down = normalize(vec3(sun.x, sun.y * 1.6 + 0.2, sun.z));    // the sun as it stands seen from under water
	light *= 0.75 + 0.35 * ray.way.y + 0.9 * sun.w * pow(max(dot(ray.way, down), 0.0), 6.0);
	ALBEDO = deep_color * glow * light * left_after(deep) * (1.0 - left_after(ray.metres)) * smoothstep(-edge, edge, ray.over);
}
