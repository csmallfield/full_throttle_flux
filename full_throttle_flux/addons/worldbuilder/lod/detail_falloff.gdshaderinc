// The detail ring's distance falloff (G12, G17; TDD 14), shared by detail.gdshader, detail_mesh.gdshader and
// blades.gdshader. The same sums as DetailCells.limit and DetailCells.shown: keep them in step.
// An instance whose threshold (INSTANCE_CUSTOM.z) is above limit(d) * (1 + SHRINK_BAND) has shrunk
// into the ground. `fade` (an instance uniform on each cell's MultiMeshInstance3D) grows a newly added cell in.
//
// (clean foliage 4) One curve: a kind with a far_density below 1 keeps thin(d) of its instances, which is 1 near
// the camera and falls smoothly as d0 / d beyond d0 = near_m * far_density / CURVE_K (near_m is set by the ring,
// already times its reach), so it passes far_density a little beyond near_m and never steps. Instances grow toward
// far_scale as it falls. With `curve` 0 (the demo's F1 switch) the old near band instead: limit falls to
// far_density between NEAR_START * near_m and near_m, and stays there.
// Either way limit also falls to 0 over the outer FADE_FROM of max_m * reach.

const float FADE_FROM = 0.2;
const float SHRINK_BAND = 0.08;
const float NEAR_START = 0.6;
const float CURVE_K = 0.8;
// A debugging lever (the demo's F1 "Foliage checks"): the outer thinning starts this share from the end instead,
// when wider than FADE_FROM. The ring still sends instances by FADE_FROM, so it only ever hides more.
uniform float fade_from_test = 0.0;

uniform float max_m = 40.0;
uniform float reach = 1.0;
uniform float density = 1.0;   // (G13) quality presets: share of instances kept
uniform float near_m = 32.0;   // (G17) the near band, metres
uniform float far_density = 1.0;
uniform float far_scale = 1.0;
uniform float curve = 1.0;     // (clean foliage 4) 1 one curve, 0 the old near band
instance uniform float fade = 1.0;

float band(float d) {   // the old near band: 0 inside it, 1 beyond it
	float n = min(near_m, max_m * reach * (1.0 - FADE_FROM));
	return n < 0.01 ? 1.0 : smoothstep(n * NEAR_START, n, d);
}

// (clean foliage 4) The share kept at d before the far end: (1 + (d / d0)^4)^(-1/4).
float thin(float d) {
	if (far_density >= 1.0) {
		return 1.0;
	}
	float x = d / max(near_m * far_density / CURVE_K, 0.01);
	x *= x;
	return inversesqrt(sqrt(1.0 + x * x));
}

float limit(float d) {
	float far = max_m * reach;
	if (far < 0.01) {
		return 0.0;
	}
	float a = curve > 0.5 ? thin(d) : (far_density < 1.0 ? 1.0 - (1.0 - far_density) * band(d) : 1.0);
	return a * (1.0 - smoothstep(far * (1.0 - max(FADE_FROM, fade_from_test)), far, d));
}

// How much of an instance shows at distance d (0 gone .. 1 whole), and its size there (far_scale).
float detail_show(float d, float threshold) {
	return clamp((limit(d) * density * (1.0 + SHRINK_BAND) - threshold) / SHRINK_BAND, 0.0, 1.0);
}

float detail_scale(float d) {
	if (far_scale <= 1.0) {
		return 1.0;
	}
	float s = curve > 0.5 ? clamp((1.0 - thin(d)) / max(1.0 - far_density, 0.01), 0.0, 1.0) : band(d);
	return mix(1.0, far_scale, s);
}
