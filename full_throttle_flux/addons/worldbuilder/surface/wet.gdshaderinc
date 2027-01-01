// Wetness for any material that lies by the water or that a game may wet: what the wet map (WetMap) remembers, and how wet things look.
// A material joins with this include (after gusts.gdshaderinc, for gust_noise) and two lines at the end of its fragment():
//     vec2 wet = wet_at(place_in_the_world, proud, soaks, CAMERA_POSITION_WORLD);
//     wet_look(wet, proud, soaks, ALBEDO, ROUGHNESS, SPECULAR);      (or its own variables for them)
//     EMISSION += wet_sheen(wet, proud, normal, to_eye);             (optional, for larger things: both in the world, length 1)
// `proud`: 0 a hollow .. 1 what stands out of the surface (a height map; 0.5 without one). It dries first, and it's what shines.
// `soaks`: 0 stone, on which water lies .. 1 soil, or anything grown over: it gets darker, and hardly shines.
// WaterDrawn finds it by its `wet_tex` on the meshes of scattered things, DetailCells on its kinds; any other is handed to WetMap.join.

uniform sampler2DArray wet_tex : hint_default_black, repeat_enable, filter_linear;   // x damp, y film, z and w: up to which height, metres
uniform bool wet_on = false;
uniform vec3 wet_sky = vec3(0.0);    // under a dark sky only: its light near the horizon, for wet_sheen

// x: damp 0..1 (darker, for minutes), y: a film of water 0..1 (shiny, for seconds). `p`: a place in the world.
vec2 wet_at(vec3 p, float proud, float soaks, vec3 eye) {
	vec2 off = abs(p.xz - eye.xz);
	float away = max(off.x, off.y);
	if (!wet_on || away > 250.0) {
		return vec2(0.0);
	}
	float wider = smoothstep(48.0, 58.0, away);     // WetMap's two squares reach 64 and 256 m
	vec4 w = wider < 1.0 ? textureLod(wet_tex, vec3(p.xz / 128.0, 0.0), 0.0) : vec4(0.0);
	if (wider > 0.0) {
		w = mix(w, textureLod(wet_tex, vec3(p.xz / 512.0, 1.0), 0.0), wider);
	}
	if (w.x + w.y < 0.004) {
		return vec2(0.0);
	}
	float uneven = gust_noise(p.xz * 1.7 + p.y) * 0.6 + gust_noise(p.zx * 5.3 + p.y * 2.0) * 0.4;
	vec2 under = 1.0 - smoothstep(vec2(-0.04), vec2(0.10), vec2(p.y) - w.zw - (uneven - 0.4) * 0.3);
	float first = clamp(proud * 0.6 + uneven * 0.4, 0.0, 1.0) * 0.62;       // so much is left of it when this spot is dry
	vec2 wet = smoothstep(vec2(first), vec2(first + 0.34), w.xy) * under * (1.0 - smoothstep(190.0, 250.0, away));
	return vec2(max(wet.x, wet.y), wet.y * (1.0 - soaks));
}

// Darker and richer in colour by the damp. The film shines only where the surface stands out, so as glints on single stones, not as a sheet
// that mirrors the sky's blue. Further off a pixel holds tops and hollows both (proud is about a half), and little of it is left.
void wet_look(vec2 wet, float proud, float soaks, inout vec3 c, inout float rough, inout float shine) {
	float pale = dot(c, vec3(0.3, 0.6, 0.1));
	c = mix(c, max(mix(vec3(pale), c, 1.45), vec3(0.0)) * mix(0.55, 0.42, soaks), wet.x);
	float top = smoothstep(0.5, 0.85, proud);
	rough = mix(mix(rough, 0.6, wet.x * 0.7 * (1.0 - soaks)), mix(0.5, 0.24, top), wet.y);
	shine = mix(mix(shine, 0.28 * (1.0 - 0.6 * soaks), wet.x), mix(0.3, 0.55, top), wet.y);
}

// Under a bright sky the film mirrors it by itself. A dark one leaves it nothing to show, so there the stones' wet tops catch the light over the
// horizon a little stronger than they would.
vec3 wet_sheen(vec2 wet, float proud, vec3 normal, vec3 to_eye) {
	float low = 1.0 - clamp(dot(normal, to_eye), 0.0, 1.0);
	float sees_sky = smoothstep(-0.05, 0.3, reflect(-to_eye, normal).y);
	return wet_sky * (wet.y * sees_sky * low * low * low * (0.15 + 1.9 * smoothstep(0.45, 0.8, proud)));
}
