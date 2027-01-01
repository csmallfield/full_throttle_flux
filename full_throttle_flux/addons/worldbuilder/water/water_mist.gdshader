// Spray over the foot of a fall: soft puffs (WaterDrawn._mist), torn by the foam pattern and lit by sun and sky.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, specular_disabled, diffuse_lambert_wrap;
uniform sampler2D ripple_tex : hint_default_black, repeat_enable, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
uniform float mist_amount : hint_range(0.0, 2.0) = 1.0;

void vertex() {
	// turned to the camera, and round the line of sight by the particle's own angle
	float size = length(MODEL_MATRIX[0].xyz);
	float c = cos(INSTANCE_CUSTOM.x);
	float s = sin(INSTANCE_CUSTOM.x);
	vec2 p = mat2(vec2(c, s), vec2(-s, c)) * VERTEX.xy * size;
	vec4 middle = VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0);
	MODELVIEW_MATRIX = mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), middle);
	VERTEX = vec3(p, 0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	vec4 pattern = texture(ripple_tex, UV * 0.23 + COLOR.rg * 7.0);
	float torn = pattern.b;
	float puff = 1.0 - smoothstep(0.0, 1.0, length(q + (pattern.rg - 0.5) * 0.9));   // no round ones
	puff *= 1.0 - smoothstep(0.75, 1.0, length(q));
	float depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 hit = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	float gap = VERTEX.z - hit.z / hit.w;     // to what's behind it: no hard line where it meets the ground
	ALBEDO = vec3(0.85);
	NORMAL = normalize(vec3(q * 0.5, 1.0));
	ROUGHNESS = 1.0;
	ALPHA = clamp(puff * smoothstep(0.15, 0.85, torn * 0.8 + puff * 0.35) * COLOR.a * 0.34 * mist_amount, 0.0, 1.0)
			* smoothstep(0.0, 0.6, gap) * smoothstep(0.4, 2.0, -VERTEX.z);
}
