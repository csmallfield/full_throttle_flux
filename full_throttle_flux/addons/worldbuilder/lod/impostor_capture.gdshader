shader_type spatial;
// (G14) ImpostorBaker's capture material: unshaded, so the atlas holds the asset's plain colour, or
// (normals = true) its view-space normal packed to 0..1. The viewport turns linear output into sRGB
// bytes, so the normal is written linearised to come out as the plain 0..1 value.
render_mode unshaded;

uniform vec3 albedo : source_color = vec3(1.0);
uniform bool normals = false;

void fragment() {
	if (normals) {
		vec3 n = clamp(normalize(NORMAL) * 0.5 + 0.5, 0.0, 1.0);
		ALBEDO = mix(n / 12.92, pow((n + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), n));
	} else {
		ALBEDO = albedo;
	}
}
