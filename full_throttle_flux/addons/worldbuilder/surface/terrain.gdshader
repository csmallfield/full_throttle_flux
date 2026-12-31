shader_type spatial;
// The terrain (G8 flat colours, G9 textured layers): see terrain_body.gdshaderinc. This variant's
// near-camera damp patches come from plain value noise. When optional/noiselab/ is present,
// WorldBaker uses optional/noiselab/terrain_noiselab.gdshader instead (Noise Lab's Damp Blob).

float damp_value(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec2 k = vec2(127.1, 311.7);
	float a = fract(sin(dot(i, k)) * 43758.5453);
	float b = fract(sin(dot(i + vec2(1, 0), k)) * 43758.5453);
	float c = fract(sin(dot(i + vec2(0, 1), k)) * 43758.5453);
	float d = fract(sin(dot(i + vec2(1, 1), k)) * 43758.5453);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// 0..1 patches over uv (one uv unit is damp_noise_m metres).
float damp_noise(vec2 uv) {
	vec2 p = uv * 6.0;
	return damp_value(p) * 0.55 + damp_value(p * 2.1 + 3.7) * 0.3 + damp_value(p * 4.3 + 9.1) * 0.15;
}

#include "res://addons/worldbuilder/surface/terrain_body.gdshaderinc"
