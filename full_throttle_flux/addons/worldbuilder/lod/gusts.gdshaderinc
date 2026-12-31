// The ground's gust field, shared by the detail kinds (detail.gdshader, blades.gdshader) and the
// terrain under them (terrain_body.gdshaderinc), so gusts cross grass and far ground as one wave.
// Broad fronts of value noise travel with the wind, longer across it than along it (the look of wind
// over a field: Ghost of Tsushima, Horizon); a second, finer layer drifts so the pattern doesn't
// repeat as it goes. Strength is the weather from Wind.apply (0 calm, 1 a strong breeze, 2 a gale):
// stronger wind moves the fronts faster.

// p: whole numbers. In integers, because it has to be the same to the bit from all four cells round a corner: a hash made
// with sin() was rounded differently in some of them, which showed on water as straight seams.
float gust_hash(vec2 p) {
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334677u, 3812015801u);
	uint h = (q.x ^ q.y) * 1597334677u;
	return float((h ^ (h >> 15u)) & 0xffffffu) / 16777216.0;
}

float gust_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(gust_hash(i), gust_hash(i + vec2(1.0, 0.0)), u.x),
			mix(gust_hash(i + vec2(0.0, 1.0)), gust_hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

// 0..1 at a world x/z: dir where the wind blows to (unit), size_m a front's depth along the wind,
// speed_mps the fronts' speed in a strong breeze.
float gust_field(vec2 xz, vec2 dir, float time, float strength, float size_m, float speed_mps) {
	vec2 side = vec2(-dir.y, dir.x);
	float speed = speed_mps * mix(0.6, 1.4, clamp(strength * 0.5, 0.0, 1.0));
	vec2 p = vec2(dot(xz, dir) - time * speed, dot(xz, side) * 0.4) / size_m;
	float n = gust_noise(p) * 0.65 + gust_noise(p * 2.3 + vec2(time * 0.11, 5.1)) * 0.35;
	return smoothstep(0.3, 0.75, n);
}

// The brightening a passing gust gives grass (its blades bent over show their lighter sides), as a
// colour factor: shade the strength of the effect, g the gust field.
float gust_shade(float g, float strength, float shade) {
	return 1.0 + shade * (g - 0.4) * clamp(strength, 0.0, 1.5);
}
