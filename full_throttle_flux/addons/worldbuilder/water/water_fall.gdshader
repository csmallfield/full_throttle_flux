// Falling water: the sheets between a channel's lips and feet (WaterSurfaces._add_fall).
//
// The pattern is laid along the TIME the water has been falling, not the metres: it slides at one even pace and
// so stretches by itself as the water falls faster. Near the lip it's still clear, dark water; then air gets in, it
// turns white and breaks into strands with gaps. At the sides it runs over the rock as a thin film.
//
// What a vertex carries:
//   UV        seconds since the lip, metres from the middle
//   UV2       metres fallen, metres still to fall
//   CUSTOM0   the way it falls x, z (unit), speed at the lip, the whole drop in metres
//   COLOR     r: how much is there (fades out on the rock)   g: 1 in the air, 0 on the rock
//             b: 1 in the sheet, 0 past its sides            a: how much water comes down, 0..1
shader_type spatial;
// Blended, and no depth written: what's behind a gap is the rock, the water under it, or the sky.
render_mode cull_disabled, depth_draw_never, specular_schlick_ggx, diffuse_burley;

group_uniforms water;
uniform vec3 deep_color : source_color = vec3(0.035, 0.085, 0.095);
uniform vec3 aerated : source_color = vec3(0.30, 0.42, 0.42);
uniform float foam_amount : hint_range(0.0, 2.0) = 1.0;
uniform float flow_speed : hint_range(0.0, 2.0) = 1.0;
uniform sampler2D ripple_tex : hint_default_black, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;

varying vec4 run;

void vertex() {
	run = CUSTOM0;
}

void fragment() {
	float away = length(VERTEX);
	float lost = 1.0 - 1.0 / (1.0 + away * 0.012);
	float fallen = UV.x * 1.6 - TIME * 1.15 * flow_speed;
	float across = UV.y + run.x * 3.7 + run.y * 1.3;
	// wide strands that mostly stay where the lip sends them, then bundles, then threads
	float strand = texture(ripple_tex, vec2(UV.x * 0.16 - TIME * 0.02, across / 3.4)).a;
	vec4 bundle = texture(ripple_tex, vec2(fallen * 0.28, across / 1.9 + 0.3));
	vec4 thread = texture(ripple_tex, vec2(fallen * 0.62 + 0.4, across / 0.75));
	float rag = strand * 0.42 + bundle.a * 0.33 + thread.a * 0.25;     // about 0.25 to 0.75
	float long = smoothstep(0.1, 1.8, UV2.x);       // how far into its fall: the sheet tears
	float full = mix(0.28, 1.0, COLOR.a);
	// how much of the sheet is closed
	float closed = full * mix(1.15, 0.80, long) * mix(0.36, 1.0, COLOR.b);
	float soft = 0.10 + 0.25 * lost;
	float water = smoothstep(1.0 - closed - soft, 1.0 - closed + soft, rag * 1.35 - 0.17);
	// on the rock: a film, seen as dark, shiny stone, with a few white threads
	float film = (1.0 - COLOR.g) * COLOR.r;
	float air = clamp(smoothstep(0.05, 0.9, UV2.x + (bundle.a - 0.5) * 0.7) * foam_amount, 0.0, 1.0);
	float bright = mix(0.25, 1.0, smoothstep(0.25, 0.75, thread.a * 0.55 + bundle.a * 0.45));
	float white = air * bright;
	ALBEDO = mix(mix(deep_color, aerated, air), vec3(0.74), white) * mix(0.7, 1.0, smoothstep(0.0, 0.5, strand));
	ALBEDO = mix(vec3(0.02, 0.023, 0.022), ALBEDO, water);
	BACKLIGHT = vec3(0.35) * white * water;    // it lets some sun through
	ROUGHNESS = mix(0.12, 0.65, white * water);
	SPECULAR = 0.4;
	// it bulges along its strands
	vec3 side = normalize((VIEW_MATRIX * vec4(run.y, 0.0, -run.x, 0.0)).xyz);
	NORMAL = normalize(NORMAL + side * ((bundle.g - 0.5) * 0.9 + (thread.g - 0.5) * 0.7) * (1.0 - lost));
	float body = mix(0.72, 0.97, air);
	// it comes apart just above the water it falls into, which is foam there
	float foot = smoothstep(-0.05, 0.35, UV2.y + (bundle.a - 0.5) * 0.4);
	// and it thins out raggedly where it runs into the rock, or the ground's large triangles would cut it straight
	float depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 rock = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	float gap = VERTEX.z - rock.z / rock.w;
	float meets = mix(1.0, smoothstep(0.0, 0.5, gap - (1.0 - rag) * 0.45), COLOR.g);
	ALPHA = max(water * body * mix(0.35, 1.0, foot), film * 0.55) * COLOR.r * meets;
}
