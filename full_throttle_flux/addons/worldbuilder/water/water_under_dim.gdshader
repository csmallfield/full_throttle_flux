// See water_under.gdshaderinc.
shader_type spatial;
render_mode unshaded, blend_mul, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "res://addons/worldbuilder/water/water_under.gdshaderinc"

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	Ray ray = ray_at(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX, CAMERA_POSITION_WORLD);
	vec3 share = left_after(ray.metres);
	if (ray.to_bed) {
		float deep = max(surface.x - ray.hit.y, 0.0);
		share *= left_after(deep * 0.7) * 1.25;
		float lit = caustics * sun.w * smoothstep(0.05, 0.4, deep) * (1.0 - smoothstep(2.0, 7.0, deep)) * (1.0 - smoothstep(12.0, 30.0, ray.metres));
		if (lit > 0.01) {
			vec2 on_bed = ray.hit.xz + sun.xz / max(sun.y, 0.25) * 0.7 * deep;
			float soft = 1.5 + deep * 0.5;
			float sum = textureLod(ripple_tex, on_bed / 3.1 + vec2(TIME * 0.027, TIME * 0.013), soft).b
					+ textureLod(ripple_tex, on_bed.yx / 2.3 + vec2(-TIME * 0.019, TIME * 0.025), soft).b;
			float net = 1.0 - min(abs(sum - 1.0) * 4.5, 1.0);
			share *= 1.0 + 0.8 * lit * (1.9 * net * net * net - 0.35);
		}
	}
	// the water's edge against the glass: a thin dark line
	float edge = max(fwidth(ray.over), 1e-5);
	float under = smoothstep(-edge, edge, ray.over);
	share = mix(vec3(1.0), share, under);
	share *= 1.0 - 0.45 * (1.0 - smoothstep(0.0, 0.0015 + 2.0 * edge, abs(ray.over)));
	ALBEDO = share;
}
