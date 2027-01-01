// The terrain shader's body (G8, G9; TDD 9 "The terrain shader", TDD 14). Included by terrain.gdshader
// (plain-noise damp) and optional/noiselab/terrain_noiselab.gdshader (Damp Blob), which each define
// float damp_noise(vec2 uv) first. WorldBaker.terrain_material sets every uniform.
//
// Splat: the ground mesh carries layers 0-3 in CUSTOM0 and 4-7 in CUSTOM1 (RGBA8 weights).
// Flat path (no packed textures, or far = true): colour = sum of colour x weight, the G1 speckle near,
//   the macro tint when there is a macro mask. The far material passes the layers' average colours.
// Textured path: per pixel only the two strongest layers (TDD 14's budget). Their weights minus the
//   third's (so a layer fades to nothing before it's swapped out) are height-blended with each layer's
//   height (A of albedo_height): pebbles poke through sand. Each layer is sampled from the arrays at
//   its slot and tile size, top-down; a layer marked triplanar is also projected from the sides where
//   the ground is steep (slope gate on the normal), so at most 2 layers x 3 axes x 2 maps.
//   Normals: whiteout blend with the ground normal per projection. The macro mask tints at two scales
//   and moves the layer edges (breakup). Near the camera, damp layers darken in damp_noise patches and
//   hollows (low height), fading to their average darkening further out.
//
// (G13) Far textures (FarTextures, StreamedMap.use_far_textures): with has_far_textures the far
//   material takes its colour from far_albedo (the 2 m splat x far colours plus the scatter speckle)
//   and its normal from far_normal, so the 16 m far mesh shades like the 2 m near one. The near
//   textured material fades its colour into the same far colour (and its normal into the ground
//   normal) over far_blend_m, so at the near/far switch (about 320 m) both draw the same thing.
//
// (G14) Tiling per layer (layers.json texture `tiling`, tiling_a/_b: 0 plain, 1 hex, 2 macro): hex
//   tiling takes three samples a map from offset hex cells, blended by height (hex_on, a quality
//   preset switch; off, hex layers shift by the macro mask instead); macro shifts the texture slowly
//   by the macro mask, for free. Two scales: the 3.7x larger turned copy fades in from 12 m (as G9) and
//   takes over completely between single_scale_m (normal map too), after which the first scale isn't
//   sampled at all: one scale at distance.
//
// THE SAMPLE BUDGET (TDD 14), texture samples per pixel on the textured near material, at most:
//                      flat ground           steep ground (each triplanar layer of the two)
//   near   < 12 m      2 + 2 x 6 = 14        + 4 (two side projections x 2 maps, plain)
//   mid   12..90 m     2 + 2 x 7 = 16        + 4
//   blend 90..140 m    2 + 2 x 8 = 18        + 4
//   far   > 140 m      2 + 2 x 2 = 6         + 4
//   beyond 230 m       + 1 (far_albedo)
//   2 = the macro mask at two scales. Per layer: hex 3 x 2 maps (plain or macro: 1 x 2), + 1 second
//   scale albedo from 12 m, + 1 second scale normal while it takes over. Only the two strongest
//   layers are sampled (one where the second is under 0.002). No near detail texture yet: it would be
//   near only. With hex off every per-layer 6 becomes 2 (6 near, 8 mid, 10 blend); the low preset
//   also drops the second scale, so 6 at every distance (7 beyond 230 m with far textures).
//   The far material: 2 macro + 2 far textures (or none: flat colours).
//
// (G17) Ground tint under the detail ring: where detail kinds thin out (detail_tint_m, set by the ring
//   from its near band) the near ground's hue moves toward each layer's detail colour (detail_tint_<k>:
//   colour, amount; DetailCells sets them from detail.json ground_tint), keeping the texture's
//   brightness. No texture samples; off (detail_tint_on 0) without a ring.
//   Also under the kinds near the camera (detail_under_a/_b: per layer, the kinds' ground_under), so the
//   gaps between blades read as the base of the growth, a little shaded (detail_under_shade).
//   The tinted colour takes the blades' world-space clumps (lod/clumps.gdshaderinc, detail_clump_m and
//   detail_clump_variation), so where the blades end the ground shows the same patches; where it is
//   tinted its normal leans toward the surface's (soil bumps don't show through grass). Passing gusts
//   lighten it as they lighten the blades (lod/gusts.gdshaderinc; detail_wind_* from DetailCells.set_wind,
//   detail_wave_shade 0 where no blade kind is), so wind waves run on past the blades.
//
// No uniform arrays: an array set from a script came through as zeros on one material in G8
// (DECISIONS G8), so per-layer values are packed four to a vec4.

uniform vec3 color_0 : source_color;
uniform vec3 color_1 : source_color;
uniform vec3 color_2 : source_color;
uniform vec3 color_3 : source_color;
uniform vec3 color_4 : source_color;
uniform vec3 color_5 : source_color;
uniform vec3 color_6 : source_color;
uniform vec3 color_7 : source_color;
uniform bool far = false;
uniform bool textured = false;
uniform bool textured_far = false;     // far material of a textured set: average colours, far_shade

uniform sampler2DArray albedo_height : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_rough_ao : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 slot_a = vec4(-1.0);      // array slot of layers 0-3, -1: flat colour
uniform vec4 slot_b = vec4(-1.0);      // layers 4-7
uniform vec4 tile_a = vec4(4.0);       // metres per texture repeat
uniform vec4 tile_b = vec4(4.0);
uniform vec4 triplanar_a = vec4(0.0);  // 1: projected from the sides on steep ground
uniform vec4 triplanar_b = vec4(0.0);
uniform vec4 damp_a = vec4(0.0);       // 0..1 near-camera damp darkening
uniform vec4 damp_b = vec4(0.0);
uniform vec4 soaks_a = vec4(0.0);      // 0..1 how far water soaks in (wet.gdshaderinc)
uniform vec4 soaks_b = vec4(0.0);
uniform vec4 tiling_a = vec4(0.0);     // (G14) 0 plain, 1 hex, 2 macro (LayerChecks.TILINGS order)
uniform vec4 tiling_b = vec4(0.0);
uniform bool hex_on = true;            // (G14) quality presets may turn hex tiling off (then macro)
uniform vec2 single_scale_m = vec2(90.0, 140.0); // (G14) the second scale takes over completely here

uniform sampler2D macro : filter_linear_mipmap, repeat_enable;
uniform bool has_macro = false;
uniform float macro_tile_m = 512.0;    // the macro field's size on the ground
uniform vec2 macro_origin = vec2(0.0);
uniform float macro_tint = 0.2;
uniform float macro_breakup = 0.3;

uniform float height_strength = 0.9;   // how much height outweighs the splat weights at an edge
uniform float height_depth = 0.12;     // softness of the height blend
uniform vec2 steep = vec2(0.92, 0.78); // normal.y where triplanar starts and where it's full
uniform float damp_m = 0.0;            // damp_noise within this distance; 0: off (layers.json damp.near_m)
uniform float damp_noise_m = 24.0;     // metres per damp_noise tile
uniform vec2 second_scale_m = vec2(12.0, 70.0); // a 3.7x larger copy of each layer's albedo fades in
                                       // over these distances (TDD 14 "two scales"), against tiling
uniform float specular = 0.25;         // dry ground: little sky sheen
uniform float far_shade = 0.82;        // far ground: the near textures' average shading (AO, relief)
uniform float roughness_floor = 0.6;   // the renders' roughness is lifted to at least this (wet: 0.3)
uniform bool second_scale_on = true;   // (G13) quality presets may turn the second albedo scale off

uniform sampler2D far_albedo : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D far_normal : filter_linear_mipmap, repeat_disable;
uniform bool has_far_textures = false;
uniform vec3 far_texel = vec3(0.0, 0.0, 2.0); // the map's corner (x, z) and metres per texel
uniform float far_texels = 1.0;        // texels along a side
uniform vec2 far_blend_m = vec2(230.0, 315.0); // near ground fades into the far colour over these

uniform vec4 detail_tint_0 : source_color = vec4(0.0);
uniform vec4 detail_tint_1 : source_color = vec4(0.0);
uniform vec4 detail_tint_2 : source_color = vec4(0.0);
uniform vec4 detail_tint_3 : source_color = vec4(0.0);
uniform vec4 detail_tint_4 : source_color = vec4(0.0);
uniform vec4 detail_tint_5 : source_color = vec4(0.0);
uniform vec4 detail_tint_6 : source_color = vec4(0.0);
uniform vec4 detail_tint_7 : source_color = vec4(0.0);
uniform vec2 detail_tint_m = vec2(19.0, 32.0);
uniform float detail_tint_on = 0.0;
uniform vec4 detail_under_a = vec4(0.0);   // layers 0..3
uniform vec4 detail_under_b = vec4(0.0);   // layers 4..7
uniform float detail_under_shade = 0.8;
uniform float detail_clump_m = 1.2;
uniform float detail_clump_variation = 0.0;
uniform vec2 detail_wind_direction = vec2(1.0, 0.0);
uniform float detail_wind_strength = 0.0;
uniform float detail_wave_shade = 0.0;
uniform float detail_gust_size_m = 14.0;      // as the blades' gust_size_m and gust_speed_mps
uniform float detail_gust_speed_mps = 6.0;
// (clean foliage 4) Where the tint stands in for grass, the ground is lit like far blades: as rough, as little sheen
// (a smooth ground's sheen of sky at a low angle greys it against the blades beside it).
uniform float detail_roughness = 0.95;
uniform float detail_specular = 0.08;
uniform float detail_lift = 1.4;    // ... and as bright: blades lean toward the eye and let light through, so a field of them
                                    // reads brighter than flat ground of the same colour, front lit or back lit
uniform float detail_match = 1.0;   // 0: as before clean foliage 4 (the demo's F1 switch)

// Wet ground (off without water): what water has touched is darker, and shiny until its film has gone. The wet map (WetMap, wet.gdshaderinc)
// remembers it. Where there's none (no RenderingDevice), it's worked out from StreamedMap.shore, in CUSTOM2 (shore_wet.gdshaderinc): still
// water and channels wet the ground as high as they splash, the sea as high as its waves run up. Under water the water's own shader darkens.
uniform bool shore_on = false;

varying vec3 at;
varying vec4 shore_at;
varying vec3 wnormal;
varying vec4 weights_a;
varying vec4 weights_b;

vec2 far_uv(vec3 p) {
	return ((p.xz - far_texel.xy) / far_texel.z + 0.5) / far_texels;
}

float hash(vec2 p) {
	p = fract(p * vec2(0.1031, 0.1030));
	p += dot(p, p.yx + 33.33);
	return fract((p.x + p.y) * p.x);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnormal = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	weights_a = CUSTOM0;
	weights_b = CUSTOM1;
	shore_at = shore_on ? CUSTOM2 : vec4(1.0, 0.0, 0.0, 0.0);
}

vec3 flat_color(int k) {
	vec3 c[8] = vec3[8](color_0, color_1, color_2, color_3, color_4, color_5, color_6, color_7);
	return c[k];
}

// (G17) The colour `c` at `dist` metres tinted toward the detail colours of the layers weighted `w`.
#include "res://addons/worldbuilder/lod/clumps.gdshaderinc"
#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"

#include "res://addons/worldbuilder/water/sea_coast.gdshaderinc"

#include "res://addons/worldbuilder/water/shore_wet.gdshaderinc"
#include "res://addons/worldbuilder/surface/wet.gdshaderinc"

// How much the detail tint covers here (0..1): the far tint by distance, or the near one under kinds.
float detail_cover(float w[8], float dist) {
	if (detail_tint_on <= 0.0) {
		return 0.0;
	}
	float f = smoothstep(detail_tint_m.x, detail_tint_m.y, dist);
	vec4 t[8] = vec4[8](detail_tint_0, detail_tint_1, detail_tint_2, detail_tint_3, detail_tint_4, detail_tint_5,
			detail_tint_6, detail_tint_7);
	float amount = 0.0;
	for (int k = 0; k < 8; k++) {
		amount += t[k].a * w[k];
	}
	float under = dot(detail_under_a, vec4(w[0], w[1], w[2], w[3])) + dot(detail_under_b, vec4(w[4], w[5], w[6], w[7]));
	return max(clamp(amount, 0.0, 1.0) * f, clamp(under, 0.0, 1.0)) * detail_tint_on;
}

vec3 detail_tint(vec3 c, float w[8], float dist, vec2 xz) {
	if (detail_tint_on <= 0.0) {
		return c;
	}
	float f = smoothstep(detail_tint_m.x, detail_tint_m.y, dist) * detail_tint_on;
	float under = (dot(detail_under_a, vec4(w[0], w[1], w[2], w[3])) + dot(detail_under_b, vec4(w[4], w[5], w[6], w[7])))
			* detail_tint_on;
	if (f <= 0.0 && under <= 0.0) {
		return c;
	}
	vec4 t[8] = vec4[8](detail_tint_0, detail_tint_1, detail_tint_2, detail_tint_3, detail_tint_4, detail_tint_5,
			detail_tint_6, detail_tint_7);
	vec3 col = vec3(0.0);
	vec3 base = vec3(0.0);
	float amount = 0.0;
	for (int k = 0; k < 8; k++) {
		col += t[k].rgb * t[k].a * w[k];
		amount += t[k].a * w[k];
		base += flat_color(k) * w[k];
	}
	if (amount <= 0.001) {
		return c;
	}
	col /= amount;
	// lifted from the near band's end to three times it: under near blades the ground keeps its shade
	col *= mix(1.0, detail_lift, smoothstep(detail_tint_m.y, detail_tint_m.y * 3.0, dist) * detail_tint_on * detail_match);
	if (detail_clump_variation > 0.0) {
		col = clump_tint(col, clump_randoms(clump_of(xz / detail_clump_m).xy), detail_clump_variation);
	}
	if (detail_wave_shade > 0.0 && detail_wind_strength > 0.0) {
		float g = gust_field(xz, detail_wind_direction, TIME, detail_wind_strength, detail_gust_size_m, detail_gust_speed_mps);
		col *= gust_shade(g, detail_wind_strength, detail_wave_shade);
	}
	// Keep the texture's brightness against the layers' average colour: the hue moves, the detail stays.
	float bright = clamp(dot(c, vec3(0.3333)) / max(dot(base, vec3(0.3333)), 0.02), 0.5, 1.6);
	float k = max(clamp(amount, 0.0, 1.0) * f, clamp(under, 0.0, 1.0));
	return mix(c, col * bright * mix(detail_under_shade, 1.0, f), k);
}

// Hex tiling's triangle grid (after Mikkelsen, "Practical Real-Time Hex-Tiling", 2022): the three
// grid vertices around uv and their barycentric weights.
void hex_grid(vec2 uv, out vec3 w, out vec2 v1, out vec2 v2, out vec2 v3) {
	uv *= 3.4641016;   // 2 sqrt(3)
	vec2 sk = vec2(uv.x, -0.57735027 * uv.x + 1.15470054 * uv.y);
	vec2 base = floor(sk);
	vec3 t = vec3(fract(sk), 0.0);
	t.z = 1.0 - t.x - t.y;
	float s = step(0.0, -t.z);
	float s2 = 2.0 * s - 1.0;
	w = vec3(-t.z * s2, s - t.y * s2, s - t.x * s2);
	v1 = base + vec2(s, s);
	v2 = base + vec2(s, 1.0 - s);
	v3 = base + vec2(1.0 - s, s);
}

vec2 hex_offset(vec2 v) {
	return vec2(hash(v * 1.37 + 11.1), hash(v * 0.71 + 3.7)) * 7.0;
}

// One map of one layer, hex tiled: offset only (no turn, so sand ripples keep their direction and
// normals need no rotating); the three samples blended by their barycentric weights sharpened and
// weighted by height (A of albedo_height, read from `ah` samples).
void hex_sample(vec2 uv, float s, vec2 gx, vec2 gy, out vec4 a, out vec4 m) {
	vec3 w; vec2 v1; vec2 v2; vec2 v3;
	hex_grid(uv, w, v1, v2, v3);
	vec2 u1 = uv + hex_offset(v1);
	vec2 u2 = uv + hex_offset(v2);
	vec2 u3 = uv + hex_offset(v3);
	vec4 a1 = textureGrad(albedo_height, vec3(u1, s), gx, gy);
	vec4 a2 = textureGrad(albedo_height, vec3(u2, s), gx, gy);
	vec4 a3 = textureGrad(albedo_height, vec3(u3, s), gx, gy);
	vec3 h = vec3(a1.a, a2.a, a3.a);
	vec3 b = w * w * w * (0.25 + h);
	b /= max(b.x + b.y + b.z, 1e-5);
	a = a1 * b.x + a2 * b.y + a3 * b.z;
	m = textureGrad(normal_rough_ao, vec3(u1, s), gx, gy) * b.x + textureGrad(normal_rough_ao, vec3(u2, s), gx, gy) * b.y
			+ textureGrad(normal_rough_ao, vec3(u3, s), gx, gy) * b.z;
}

vec3 unpack_normal(vec4 m) {
	vec2 xy = m.xy * 2.0 - 1.0;
	return vec3(xy, sqrt(max(1.0 - dot(xy, xy), 0.0)));
}

// One layer at this pixel: albedo + height, (roughness, ao), world normal.
// Explicit gradients (dx, dy: the world position's screen derivatives), because the layers are
// sampled inside branches that differ from pixel to pixel.
void sample_layer(int k, vec3 n, float tri, float far_mix, float one, vec2 mac, vec3 dx, vec3 dy, out vec4 ah, out vec2 ra, out vec3 nw) {
	float slots[8] = float[8](slot_a.x, slot_a.y, slot_a.z, slot_a.w, slot_b.x, slot_b.y, slot_b.z, slot_b.w);
	float tiles[8] = float[8](tile_a.x, tile_a.y, tile_a.z, tile_a.w, tile_b.x, tile_b.y, tile_b.z, tile_b.w);
	float sides[8] = float[8](triplanar_a.x, triplanar_a.y, triplanar_a.z, triplanar_a.w,
			triplanar_b.x, triplanar_b.y, triplanar_b.z, triplanar_b.w);
	float modes[8] = float[8](tiling_a.x, tiling_a.y, tiling_a.z, tiling_a.w, tiling_b.x, tiling_b.y, tiling_b.z, tiling_b.w);
	float s = slots[k];
	if (s < 0.0) {
		ah = vec4(flat_color(k), 0.5);
		ra = vec2(0.9, 1.0);
		nw = n;
		return;
	}
	vec3 p = at / tiles[k];
	dx /= tiles[k];
	dy /= tiles[k];
	// Top-down: u along +x, v along +z; packed normals have +y along +v.
	vec4 a = vec4(0.5);
	vec4 m = vec4(0.5, 0.5, 0.9, 1.0);
	float mode = modes[k];
	bool hex = mode > 0.5 && mode < 1.5 && hex_on;
	if (one < 0.999) {
		vec2 uv = p.xz;
		if (mode > 0.5 && !hex) {
			uv += vec2(mac.x * 1.7, mac.y * 0.6);   // macro: a slow shift by the macro mask
		}
		if (hex) {
			hex_sample(uv, s, dx.xz, dy.xz, a, m);
		} else {
			a = textureGrad(albedo_height, vec3(uv, s), dx.xz, dy.xz);
			m = textureGrad(normal_rough_ao, vec3(uv, s), dx.xz, dy.xz);
		}
	}
	if (far_mix > 0.01 || one > 0.001) {
		// The same layer 3.7x larger and turned: hides the repeat at range, and alone at distance.
		mat2 turn = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
		// Shifted slowly by the macro mask (free), so the larger copy's own repeat doesn't line up.
		vec2 q = turn * p.xz * 0.27 + vec2(0.31, 0.57) + vec2(mac.x * 1.3, mac.y * 0.5);
		vec2 gx = turn * dx.xz * 0.27;
		vec2 gy = turn * dy.xz * 0.27;
		vec4 a2 = textureGrad(albedo_height, vec3(q, s), gx, gy);
		a = one >= 0.999 ? a2 : mix(a, a2, mix(far_mix, 1.0, one));
		if (one > 0.001) {
			vec4 m2 = textureGrad(normal_rough_ao, vec3(q, s), gx, gy);
			m2.xy = (transpose(turn) * (m2.xy * 2.0 - 1.0)) * 0.5 + 0.5;   // back to the ground's axes
			m = one >= 0.999 ? m2 : mix(m, m2, one);
		}
	}
	vec3 t = unpack_normal(m);
	vec3 ny = vec3(t.x + n.x, abs(t.z) * n.y, t.y + n.z);
	vec3 b = vec3(0.0, 1.0, 0.0);
	if (sides[k] > 0.5 && tri > 0.001) {
		b = pow(abs(n), vec3(4.0));
		b.xz *= tri;
		b /= b.x + b.y + b.z;
	}
	ah = a * b.y;
	ra = m.zw * b.y;
	nw = ny * b.y;
	if (b.x > 0.01) {
		vec4 ax = textureGrad(albedo_height, vec3(p.zy, s), dx.zy, dy.zy);
		vec4 mx = textureGrad(normal_rough_ao, vec3(p.zy, s), dx.zy, dy.zy);
		vec3 tx = unpack_normal(mx);
		vec3 nx = vec3(tx.xy + n.zy, abs(tx.z) * n.x).zyx;
		ah += ax * b.x;
		ra += mx.zw * b.x;
		nw += nx * b.x;
	}
	if (b.z > 0.01) {
		vec4 az = textureGrad(albedo_height, vec3(p.xy, s), dx.xy, dy.xy);
		vec4 mz = textureGrad(normal_rough_ao, vec3(p.xy, s), dx.xy, dy.xy);
		vec3 tz = unpack_normal(mz);
		vec3 nz = vec3(tz.xy + n.xy, abs(tz.z) * n.z);
		ah += az * b.z;
		ra += mz.zw * b.z;
		nw += nz * b.z;
	}
	nw = normalize(nw);
}

void fragment() {
	float w[8] = float[8](weights_a.x, weights_a.y, weights_a.z, weights_a.w, weights_b.x, weights_b.y, weights_b.z, weights_b.w);
	vec3 n = normalize(wnormal);
	float macro_big = 0.5;
	float macro_fine = 0.5;
	if (has_macro) {
		vec2 mu = (at.xz - macro_origin) / macro_tile_m;
		macro_big = texture(macro, mu).r;
		macro_fine = texture(macro, mu * 13.0 + vec2(0.37, 0.71)).r;
	}
	float tint = mix(1.0 - macro_tint, 1.0 + macro_tint * 0.5, macro_big) * mix(0.94, 1.04, macro_fine);

	if (far || !textured) {
		float total = 0.0;
		vec3 c = vec3(0.0);
		for (int k = 0; k < 8; k++) {
			c += flat_color(k) * w[k];
			total += w[k];
		}
		c /= max(total, 0.001);
		if (far && has_far_textures) {
			vec2 uv = far_uv(at);
			c = texture(far_albedo, uv).rgb;
			vec2 nxz = texture(far_normal, uv).rg * 2.0 - 1.0;
			vec3 fn = vec3(nxz.x, sqrt(max(1.0 - dot(nxz, nxz), 0.0)), nxz.y);
			NORMAL = normalize((VIEW_MATRIX * vec4(fn, 0.0)).xyz);
		}
		if (!far && !has_macro) {
			float speckle = noise(at.xz * 0.8) * 0.5 + noise(at.xz * 0.07) * 0.5;
			c *= mix(0.86, 1.1, speckle);
		}
		if (!far) {
			c = detail_tint(c, w, length(at - CAMERA_POSITION_WORLD), at.xz);
		}
		ALBEDO = c * (has_macro ? tint : 1.0) * (far && textured_far ? far_shade : 1.0);
		ROUGHNESS = 0.95;
		SPECULAR = far ? specular : mix(specular, detail_specular, detail_cover(w, length(at - CAMERA_POSITION_WORLD)) * detail_match);
	} else {
		// The two strongest layers, and the third's weight.
		int i1 = 0;
		for (int k = 1; k < 8; k++) {
			if (w[k] > w[i1]) { i1 = k; }
		}
		int i2 = i1 == 0 ? 1 : 0;
		for (int k = 0; k < 8; k++) {
			if (k != i1 && w[k] > w[i2]) { i2 = k; }
		}
		float w3 = 0.0;
		for (int k = 0; k < 8; k++) {
			if (k != i1 && k != i2) { w3 = max(w3, w[k]); }
		}
		float a1 = w[i1] - w3;
		float a2 = w[i2] - w3;
		float tri = smoothstep(steep.x, steep.y, n.y);
		vec3 dx = dFdx(at);
		vec3 dy = dFdy(at);
		float dist = length(at - CAMERA_POSITION_WORLD);
		float far_mix = second_scale_on ? smoothstep(second_scale_m.x, second_scale_m.y, dist) * (0.45 + 0.3 * macro_fine) : 0.0;
		float one = second_scale_on ? smoothstep(single_scale_m.x, single_scale_m.y, dist) : 0.0;
		vec2 mac = vec2(macro_big, macro_fine);
		vec4 ah1; vec2 ra1; vec3 n1;
		vec4 ah2 = vec4(0.0); vec2 ra2 = vec2(1.0); vec3 n2 = n;
		sample_layer(i1, n, tri, far_mix, one, mac, dx, dy, ah1, ra1, n1);
		float f1 = 1.0;
		float f2 = 0.0;
		if (a2 > 0.002) {
			sample_layer(i2, n, tri, far_mix, one, mac, dx, dy, ah2, ra2, n2);
			float shift = (macro_fine - 0.5) * macro_breakup;
			float b1 = a1 / (a1 + a2) + (ah1.a - shift) * height_strength;
			float b2 = a2 / (a1 + a2) + (ah2.a + shift) * height_strength;
			float top = max(b1, b2) - height_depth;
			f1 = max(b1 - top, 0.0);
			f2 = max(b2 - top, 0.0);
			float sum = f1 + f2;
			f1 /= sum;
			f2 /= sum;
		}
		vec3 c = ah1.rgb * f1 + ah2.rgb * f2;
		vec2 ra = ra1 * f1 + ra2 * f2;
		vec3 nw = normalize(n1 * f1 + n2 * f2);
		float h = ah1.a * f1 + ah2.a * f2;
		c *= tint;

		float damps[8] = float[8](damp_a.x, damp_a.y, damp_a.z, damp_a.w, damp_b.x, damp_b.y, damp_b.z, damp_b.w);
		float dampness = damps[i1] * f1 + damps[i2] * f2;
		ra.x = max(ra.x, roughness_floor);
		if (dampness > 0.0) {
			float wet = dampness * 0.35 * (1.0 - h);   // the average further out
			float d = length(at - CAMERA_POSITION_WORLD);
			if (d < damp_m) {
				float blob = damp_noise(at.xz / damp_noise_m);
				float near_wet = dampness * smoothstep(0.42, 0.7, blob + (0.5 - h) * 0.5);
				wet = mix(near_wet, wet, smoothstep(damp_m * 0.6, damp_m, d));
			}
			c *= 1.0 - 0.45 * wet;
			ra.x = mix(ra.x, 0.3, wet);
		}
		c = detail_tint(c, w, dist, at.xz);
		nw = normalize(mix(nw, n, detail_cover(w, dist) * 0.6));
		if (has_far_textures) {
			float fm = smoothstep(far_blend_m.x, far_blend_m.y, length(at - CAMERA_POSITION_WORLD));
			if (fm > 0.0) {
				c = mix(c, texture(far_albedo, far_uv(at)).rgb * tint * far_shade, fm);
				nw = normalize(mix(nw, n, fm));
				ra.y = mix(ra.y, 1.0, fm);
			}
		}
		float shine = specular;
		float covered = detail_cover(w, dist) * detail_match;
		ra.x = mix(ra.x, detail_roughness, covered);
		shine = mix(shine, detail_specular, covered);
		if (wet_on ? dist < 360.0 : shore_on && shore_at.x < 0.8 && dist < 260.0) {
			float soak[8] = float[8](soaks_a.x, soaks_a.y, soaks_a.z, soaks_a.w, soaks_b.x, soaks_b.y, soaks_b.z, soaks_b.w);
			float soaks = max(soak[i1] * f1 + soak[i2] * f2, detail_cover(w, dist));     // between blades nothing shines either
			vec2 wet = wet_on ? wet_at(at, h, soaks, CAMERA_POSITION_WORLD)
					: shore_wet(shore_at, at.xz, n.y) * vec2(1.0, 1.0 - soaks) * (1.0 - smoothstep(180.0, 260.0, dist));
			if (wet.x > 0.0) {
				wet_look(wet, h, soaks, c, ra.x, shine);
				EMISSION = wet_sheen(wet, h, nw, normalize(CAMERA_POSITION_WORLD - at)) * (1.0 - 0.75 * smoothstep(6.0, 28.0, dist));
			}
		}
		ALBEDO = c;
		ROUGHNESS = ra.x;
		SPECULAR = shine;
		AO = ra.y;
		AO_LIGHT_AFFECT = 0.3;
		NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	}
}
