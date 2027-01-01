// The level's orange-red, on the tower, the track supports and the equipment alike. In this sun the paint as it was made comes out light and
// yellow, so each of those materials makes it deeper here. orange_tint (1, 1, 1) gives the paint back as it was made.

uniform vec3 orange_tint = vec3(1.0);

// Only what is orange-red: yellow paint has over half as much green as red, white and grey all of it.
vec3 td_orange(vec3 c) {
	float is_orange = (1.0 - smoothstep(0.16, 0.44, c.g / max(c.r, 1e-4))) * smoothstep(0.02, 0.10, c.r);
	return c * mix(vec3(1.0), orange_tint, is_orange);
}
