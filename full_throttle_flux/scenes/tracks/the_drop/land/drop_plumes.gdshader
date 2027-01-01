// Snow blown off The Drop's ridges, cliffs and treetops in a storm (drop_plumes.gd).
//
// Each place is one card from the crest along the wind, turned about that line to face the camera. What's on it is the same snow that is in the
// storm's air (drop_veils.res), at its true place in the world and carried with the wind: so neighbours fit together to one torn sheet, and it
// streams as fast as it should. Thick and sharp at the crest, then wider, thinner and torn. A gust brings more of it, here sooner and there later.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, fog_disabled, world_vertex_coords;

uniform sampler3D air_snow : hint_default_black, repeat_enable, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec3 blown = vec3(0.0);            // how far the wind has carried it, metres
uniform vec2 wind_way = vec2(0.643, -0.766);
uniform float gust : hint_range(0.0, 1.0) = 1.0;
uniform vec3 land_light = vec3(1.0);       // light from the sun and all of the sky
uniform vec4 land_haze = vec4(0.0);        // the haze's colour and density
uniform float bright = 1.15;
uniform vec3 thick = vec3(1.0, 0.85, 0.75);         // how thick it is at most: off ridges, cliffs, trees
uniform vec3 pattern_m = vec3(300.0, 120.0, 56.0);   // the snow's pattern repeats after this, along the wind twice that
uniform vec3 wide = vec3(0.24, 0.28, 0.32);          // how wide it gets, as a share of its length

#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"

varying vec3 at;
varying flat vec4 about;      // x how much there is now, y the pattern's size, z softly into what's behind, metres, w dice
varying float half_wide;

void vertex() {
	vec3 crest = MODEL_MATRIX[3].xyz;
	int kind = int(INSTANCE_CUSTOM.y + 0.5);
	float dice = INSTANCE_CUSTOM.z;
	float long_m = INSTANCE_CUSTOM.x;
	float away = distance(CAMERA_POSITION_WORLD, crest);
	// fronts of wind come over the land one after the other
	float front = gust_noise((crest.xz - blown.xz * 0.5) / 210.0 + 17.0);
	// (soon thick, because the gust's haze hides the mountains later on)
	float much = mix(0.22, 1.0, smoothstep(0.10, 0.50, gust * 0.80 + front * 0.50 - 0.15 - 0.10 * dice));
	much *= mix(0.6, 1.0, fract(dice * 7.3));
	float from_m = kind == 0 ? 260.0 : (kind == 1 ? 40.0 : 28.0);
	much *= smoothstep(from_m, from_m * 2.0, away) * (kind == 0 ? 1.0 : 1.0 - smoothstep(700.0, 1000.0, away));
	VERTEX = crest;
	about = vec4(0.0);
	if (much > 0.01) {
		float x = UV.x;
		long_m *= mix(0.75, 1.1, much);
		vec3 along = vec3(wind_way.x, 0.0, wind_way.y);
		float most = wide[kind] * long_m;
		half_wide = most * mix(0.10, 1.0, pow(x, 0.7));
		// over the crest the wind goes on rising, then the snow in it sinks
		vec3 p = crest + along * (x - 0.03) * long_m;
		p.y += half_wide * 0.55 + long_m * 0.16 * (x - 1.1 * x * x);
		vec3 across = normalize(cross(along, p - CAMERA_POSITION_WORLD) + vec3(0.0, 1e-4, 0.0));
		across *= across.y < 0.0 ? -1.0 : 1.0;
		VERTEX = p + across * half_wide * (1.0 - 2.0 * UV.y);
		// seen along the wind it would be a stack of cards
		float end_on = abs(dot(normalize(p - CAMERA_POSITION_WORLD), along));
		about = vec4(much * thick[kind] * mix(1.0, 0.30, smoothstep(0.70, 0.97, end_on)), pattern_m[kind], most * 0.5, dice);
	}
	at = VERTEX;
}

void fragment() {
	float away = length(VERTEX);
	float x = UV.x;
	float y = UV.y * 2.0 - 1.0;
	vec3 p = at - blown;
	// drawn out along the wind
	vec2 q = vec2(dot(p.xz, wind_way), dot(p.xz, vec2(-wind_way.y, wind_way.x)));
	vec3 s = vec3(q.x * 0.5, p.y * 1.2, q.y) / about.y;
	float fold = texture(air_snow, s * 0.45 + about.w).r - 0.5;
	float sheets = texture(air_snow, s + fold * 0.10).r;
	float wisps = texture(air_snow, s * vec3(2.3, 2.9, 2.9)).g;
	float n = sheets * 0.62 + wisps * 0.38;
	// at the crest it's one band, further on only what's thick of it is left
	float edge = 1.0 - smoothstep(0.15, 1.0, abs(y + fold * 0.9) + 0.45 * (wisps - 0.5));
	edge *= 1.0 - smoothstep(0.75, 1.0, abs(y));
	float from = smoothstep(0.0, 0.13, x - 0.08 * (1.0 - n) * (1.0 + y * y));
	float left = (1.0 - smoothstep(0.30, 1.0, x)) * mix(1.0, 0.70, smoothstep(0.0, 0.35, x));
	float cut = mix(-0.08, 0.40, sqrt(x));
	float snow = smoothstep(cut, cut + 0.48, n) * edge * from * left;
	float grain = texture(air_snow, p / 11.0, -0.5).b;
	snow *= mix(1.0, 0.72 + 0.56 * grain, 1.0 - smoothstep(120.0, 500.0, away));
	float alpha = snow * about.x;
	if (alpha < 0.004) {
		discard;
	}
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, textureLod(depth_tex, SCREEN_UV, 0.0).r, 1.0);
	float room = -behind.z / behind.w + VERTEX.z;
	alpha *= smoothstep(0.0, about.z * 0.35, room);
	vec3 color = vec3(1.16, 0.98, 0.87) * (land_light * 0.46 + land_haze.rgb * 0.90) * bright * (0.86 + 0.24 * n);
	ALPHA = alpha;
	ALBEDO = mix(land_haze.rgb, color, exp(-away * land_haze.a));
}
