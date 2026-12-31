// How wet the ground by the water usually is, worked out without any memory. The near ground shows it where there's no wet map (WetMap), and
// the wet map starts from it wherever it has nothing yet (WetMap.DRY_GLSL has this function too). Needs sea_coast.gdshaderinc and gust_noise.

// x: damp (darker), y: how much of a film of water lies on it (shiny). `shore`: StreamedMap.shore there, `level_ground`: 1 flat, 0 upright.
vec2 shore_wet(vec4 shore, vec2 xz, float level_ground) {
	float over = shore.x * 8.0 - 2.0;
	if (over > 4.0 || over < -1.9) {
		return vec2(0.0);
	}
	float uneven = gust_noise(xz / 1.9) * 0.6 + gust_noise(xz / 0.37) * 0.4 - 0.5;
	float reach = shore.y * 2.0 + 0.02;
	vec2 wet = vec2(1.0 - smoothstep(0.5 * reach, 1.5 * reach, over + uneven * reach), 1.0 - smoothstep(0.1 * reach, 0.5 * reach, over + uneven * 0.4 * reach))
			* smoothstep(-0.12, -0.02, over);
	if (shore.z > 0.01) {
		vec2 shelter = sea_shelter(xz);
		float high = sea_high(shelter.x, shelter.y);
		float top = (0.9 * sea_run_up(high) + 0.03) * (1.0 + 4.0 * min(1.0 - level_ground, 0.4));   // steep ground gets the spray too
		vec2 swash = sea_swash(xz, -shore.w * 16.0 / 3.5, high);
		float film = (1.0 - smoothstep(swash.x - 0.03, swash.x + 0.02, over + uneven * 0.05)) * exp(-swash.y * 0.12);
		float damp = 1.0 - smoothstep(0.85 * top, 1.05 * top, over + uneven * 0.25 * top);
		wet = mix(wet, vec2(max(damp, film), film) * smoothstep(-0.3 * high - 0.12, -0.15 * high, over), shore.z);
	}
	return wet;
}
