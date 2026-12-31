// World-space Voronoi clumps shared by the blades (blades.gdshader) and the terrain under them
// (terrain_body.gdshaderinc), so the far ground shows the same patches the blades make near the
// camera. p is world x/z divided by the clump size.

vec2 clump_hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return fract(sin(p) * 43758.5453);
}

float clump_hash1(vec2 p) {
	return fract(sin(dot(p, vec2(41.3, 289.1))) * 43758.5453);
}

// The nearest clump point to p: (its cell, the offset from p to it).
vec4 clump_of(vec2 p) {
	vec2 cell = floor(p);
	vec2 best_cell = cell;
	vec2 best_off = vec2(0.0);
	float best = 1e9;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 c = cell + vec2(float(i), float(j));
			vec2 o = c + clump_hash2(c) - p;
			float d = dot(o, o);
			if (d < best) {
				best = d;
				best_cell = c;
				best_off = o;
			}
		}
	}
	return vec4(best_cell, best_off);
}

// A clump's two randoms: x for height and brightness, y for hue.
vec2 clump_randoms(vec2 cell) {
	return vec2(clump_hash1(cell), clump_hash1(cell + 17.0));
}

// Cheap hue shift: a rotation around the grey axis.
vec3 clump_hue_shift(vec3 c, float amount) {
	const vec3 k = vec3(0.57735);
	return c * cos(amount) + cross(k, c) * sin(amount) + k * dot(k, c) * (1.0 - cos(amount));
}

// A clump's colour change at a variation strength (the blades add their own per-blade part).
vec3 clump_tint(vec3 c, vec2 r, float variation) {
	c = clump_hue_shift(c, (r.y - 0.5) * variation * 0.6);
	return c * (1.0 + (r.x - 0.5) * variation * 0.6);
}
