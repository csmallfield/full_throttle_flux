// Spindrift: snow streaming over the ground in a storm (WeatherPreset.snow_drift). One pattern in the world, drawn by two:
// the road's shader close to the camera, so that it runs under the ships, and precip_far.gdshader from there on, over everything.
// They hand over between 36 and 56 m, measured level, and must stay the same pattern. Not closer: precip_far is drawn on a cylinder of 30 m around
// the camera (WeatherFx), and whatever is inside that hides it. A gap there is a ring that seems to wipe the road as one flies.
// tools/the_drop/snow_ring.gd measures it.

float h_int(ivec2 c, int salt) {
	uvec2 q = uvec2(c) * uvec2(1597334677u, 3812015801u) + uint(salt) * 2654435769u;
	uint h = (q.x ^ q.y) * 1597334677u;
	h = (h ^ (h >> 15u)) * 2246822519u;
	return float((h ^ (h >> 13u)) & 0xffffffu) / 16777216.0;
}

// Noise over whole numbers, which doesn't get coarse a few thousand metres out. 0..1
float wind_noise(vec2 p, int salt) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	ivec2 c = ivec2(i);
	return mix(mix(h_int(c, salt), h_int(c + ivec2(1, 0), salt), u.x), mix(h_int(c + ivec2(0, 1), salt), h_int(c + ivec2(1, 1), salt), u.x), u.y);
}

// How much of it the road draws itself, by how far it is from the camera, measured level (x, z). The rest is precip_far's.
float spindrift_near(vec3 from_camera) {
	return 1.0 - smoothstep(36.0, 56.0, length(from_camera.xz));
}

// None on walls and steep rock: there it would hang like curtains.
float spindrift_level(float up) {
	return smoothstep(0.72, 0.90, up);
}

// Thin streams, long with the wind. to: where it blows to (x, z), blown: how far it has carried them, m. 0..1
float spindrift(vec3 p, float away, vec2 to, float blown) {
	float along = dot(p.xz, to) - blown * 0.8 - p.y * 0.7;
	float aside = dot(p.xz, vec2(-to.y, to.x));
	aside += (wind_noise(vec2(along / 17.0, aside / 11.0), 61) - 0.5) * 5.0 + (wind_noise(vec2(along / 6.0, aside / 5.0), 62) - 0.5) * 1.4;
	float n = wind_noise(vec2(along / 15.0, aside / 1.15), 63) * 0.6 + wind_noise(vec2(along / 6.5, aside / 0.48), 64) * 0.4;
	n = mix(n, 0.5, smoothstep(90.0, 260.0, away) * 0.6);
	float bank = wind_noise(vec2(along / 46.0, aside / 27.0), 65);
	float much = smoothstep(0.42, 0.74, n) * smoothstep(0.20, 0.62, bank);
	// Close by a stream is many thin threads, with the road showing through. They only move snow about: on average there's as much of it at every
	// distance (0.208 with these numbers), or it would seem to be wiped away as one comes near.
	float close = 1.0 - smoothstep(12.0, 45.0, away);
	if (close > 0.0 && much > 0.0) {
		float threads = wind_noise(vec2(along / 3.1, aside / 0.17), 66) * 0.6 + wind_noise(vec2(along / 1.3, aside / 0.06), 67) * 0.4;
		much = min(much * mix(1.0, 0.5 + 1.8 * smoothstep(0.34, 0.80, threads), close), 1.0);
	}
	return much;
}
