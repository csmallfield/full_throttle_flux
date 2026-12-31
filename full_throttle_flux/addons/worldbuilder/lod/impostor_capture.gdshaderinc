// Opt-in for spatial materials that ImpostorBaker should capture as they are (their own textures
// and alpha cut) instead of as one flat colour. Include this file, then end fragment() with:
//
//	if (impostor_pass > 0) {
//		EMISSION = impostor_capture(impostor_pass, ALBEDO, NORMAL);
//		ALBEDO = vec3(0.0); ROUGHNESS = 1.0; METALLIC = 0.0; SPECULAR = 0.0;   // (and BACKLIGHT = vec3(0.0), AO = 1.0 if used)
//	}
//
// Keep writing ALPHA / ALPHA_SCISSOR_THRESHOLD as usual: the capture cuts by them. The baker sets
// impostor_pass on its own copies of the material (1: plain colour, 2: view-space normal) and
// captures in a world with no lights and no ambient, so only the emission reaches the atlas.

uniform int impostor_pass = 0;

// Linear output that the capture viewport turns into the wanted sRGB bytes: the colour as it is, or
// the view-space normal packed to 0..1 and linearised (as impostor_capture.gdshader does).
vec3 impostor_capture(int pass, vec3 albedo, vec3 view_normal) {
	if (pass == 2) {
		vec3 n = clamp(normalize(view_normal) * 0.5 + 0.5, 0.0, 1.0);
		return mix(n / 12.92, pow((n + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), n));
	}
	return albedo;
}
