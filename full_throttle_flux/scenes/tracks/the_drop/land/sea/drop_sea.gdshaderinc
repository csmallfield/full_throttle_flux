// The Drop's sea: the world builder's solid water (water_body.gdshaderinc), and what this place adds to it in water_own:
//   the land and the mountains mirrored in it, from a picture of the whole land made beforehand (make_sea.py, "land")
//   the road where it hangs a metre over the water: its image and its shade
//   foam where it laps against ice and rock, and paler water over the shallows
// Solid, not see-through: the water is deep and dark right from the shore, and so it gets motion vectors, the engine's
// contact shadows and MSAA on its waterline, and reads neither the screen nor the depth.
// With STORM defined (drop_storm_sea.gdshader) white water covers what's mirrored and light comes through the crests.
#define WATER_OWN
#ifdef STORM
#define WATER_TORN
#endif

group_uniforms the_drop;
uniform sampler2D land_map : hint_default_black, repeat_disable, filter_linear;
uniform vec4 land_at = vec4(0.0, 0.0, 1.0, 0.0);   // the picture's corner x, z, its width, and 1 when it's there
uniform sampler2D deck_map : hint_default_white, repeat_disable, filter_linear;
uniform vec4 deck_at = vec4(0.0);                  // its corner x, z and its size, metres; no size: no road
uniform float deck_most = 16.0;                    // how many metres over the sea white is
uniform float road_y = -66.2;                      // the sea's level
uniform vec3 sun_light = vec3(0.0);                // the sun's colour times its strength
uniform vec3 sky_light = vec3(0.0);                // the same for the light from all of the sky
uniform vec4 sea_haze = vec4(0.0);                     // the fog's colour and density
uniform vec2 lanes_way = vec2(1.0, 0.0);           // where the wind blows to
uniform sampler2D froth_tex : hint_default_black, repeat_enable, filter_linear_mipmap;
uniform float lap_foam : hint_range(0.0, 2.0) = 1.0;
uniform vec3 shallow_color : source_color = vec3(0.10, 0.20, 0.21);
#ifdef STORM
uniform float crest_m = 5.0;                       // how high a high crest is, metres
uniform float shore_wash : hint_range(0.0, 2.0) = 1.0;     // white water along the shore and the road's wall
uniform vec3 white_glow = vec3(0.34, 0.36, 0.37);
uniform vec3 crest_glow = vec3(0.030, 0.115, 0.095);    // what light through a thin crest keeps of the sky's
#endif

const int LOOKS = 10;

float own_hash(vec2 p) {
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334677u, 3812015801u);
	uint h = (q.x ^ q.y) * 1597334677u;
	return float((h ^ (h >> 15u)) & 0xffffffu) / 16777216.0;
}

float own_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(own_hash(i), own_hash(i + vec2(1.0, 0.0)), u.x), mix(own_hash(i + vec2(0.0, 1.0)), own_hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

// The land a mirrored ray runs into. A few looks along it, each further than the last. How high the land stands over the ray says whether
// it's hit; the looks where it stands highest give the colour, weighed against each other, or the picture would jump from look to look.
vec4 land_mirrored(vec3 from, vec3 way, float rough) {
	float most = -1.0;
	vec4 there = vec4(0.0);
	float weight = 1e-5;
	float t = 9.0;
	for (int i = 0; i < LOOKS; i++) {
		vec3 p = from + way * t;
		vec2 uv = (p.xz - land_at.xy) / land_at.z;
		vec4 land = textureLod(land_map, uv, 0.0);
		vec2 off = abs(uv - 0.5);
		float over = mix((land.a - p.y) / (t + 6.0), -1.0, smoothstep(0.485, 0.499, max(off.x, off.y)));   // no land past the picture's edge
		most = max(most, over);
		float w = exp(clamp(over, -1.0, 1.0) * 14.0);
		there += vec4(land.rgb, t) * w;
		weight += w;
		t *= 1.85;
	}
	there /= weight;
#ifdef STORM
	vec3 lit = there.g * (sky_light + sun_light * 0.45);      // red has the clear day's sunny sides and shadows in it
#else
	vec3 lit = there.r * sun_light + there.g * sky_light;
#endif
	lit = mix(sea_haze.rgb, lit, exp(-there.a * sea_haze.a));
	float soft = 0.02 + rough * 0.5;
	return vec4(lit, smoothstep(-soft, soft, most));
}

// How high over the sea's level the road's underside is at a place. deck_most: none there, or much higher.
float road_over(vec2 xz) {
	return textureLod(deck_map, (xz - deck_at.xy) / deck_at.zw, 0.0).r * deck_most;
}

// The road as a mirrored ray meets it: dark from below, its wall (7 m) from outside.
vec4 road_mirrored(vec3 from, vec3 way) {
	float open = 1.0;
	vec3 lit = vec3(0.0);
	float t = 0.7;
	bool below = road_over(from.xz) < deck_most * 0.8;
	vec3 wall = 0.20 * (sky_light * 0.6 + sun_light * 0.22);
	for (int i = 0; i < 8; i++) {
		vec3 p = from + way * t;
		float under = road_over(p.xz);
		if (under < deck_most * 0.8) {
			float high = p.y - road_y - under;
			float hit = smoothstep(-0.2, 0.2, high) * (below ? 1.0 : 1.0 - smoothstep(6.5, 8.0, high));
			lit += (below ? wall * 0.12 : wall) * hit * open;
			open *= 1.0 - hit;
			below = below || high < -0.2;
		} else {
			below = false;
		}
		t *= 1.65;
	}
	return vec4(lit / max(1.0 - open, 1e-3), 1.0 - open);
}

void water_own(vec3 at, vec2 at_rest, float up_m, vec4 place, vec3 look, vec3 n, vec2 slope, float rest, float away, vec2 beat,
		inout vec3 color, inout vec3 light, inout vec4 mirror, inout float rough) {
	// the wind doesn't ruffle all of it alike: from high up, darker and brighter patches and lanes, which also break up the sun's glitter
	vec2 lane = vec2(dot(at_rest, lanes_way), dot(at_rest, vec2(-lanes_way.y, lanes_way.x)));
	float ruffled = own_noise(lane / vec2(420.0, 130.0)) * 0.5 + own_noise(lane / vec2(97.0, 41.0) + 5.7) * 0.3 + own_noise(lane.yx / vec2(23.0, 61.0) + 2.3) * 0.2;
	ruffled = smoothstep(0.28, 0.72, ruffled);
	rough *= mix(0.62, 1.12, ruffled);
	float facing = clamp(dot(-look, n), 0.0, 1.0);
	float shine = 0.02 + 0.98 * pow(1.0 - facing, 5.0);
	float worth = smoothstep(0.025, 0.045, shine);
	if (worth > 0.0 && land_at.w > 0.5) {
		vec3 way = reflect(look, n);
		way = normalize(vec3(way.x, max(abs(way.y), 0.02), way.z));   // a wave's far side would mirror down into the sea
		mirror = land_mirrored(at, way, rest + 0.02);
		vec2 off = abs(at.xz - deck_at.xy - deck_at.zw * 0.5) - deck_at.zw * 0.5;
		if (max(off.x, off.y) < 20.0) {
			vec4 road = road_mirrored(at, way);
			mirror = vec4(mix(mirror.rgb, road.rgb, road.a), max(mirror.a, road.a));
			color *= mix(0.25, 1.0, smoothstep(0.5, 9.0, road_over(at.xz)));
		}
		mirror.a *= worth;
	}
#ifdef STORM
	if (place.y < 14.0 && away < 1400.0) {
		// Along the shore and the road's wall the water never comes to rest. Each wave pushes in and spreads white water over the last metres;
		// then it runs back out and the white tears into strings that get thinner until the next one comes. What's drawn on the water goes
		// some metres in and out again with it, and is torn up anew each time.
		float from_m = max(place.x - 0.9, 0.0) * 8.0 + 1.5;
		float turn = beat.x + place.y / 8.5 + 0.55 * (own_noise(at_rest / 150.0 + vec2(7.3, 1.9)) - 0.5) + 0.29 * (own_noise(at_rest / 47.0 + vec2(2.7, 5.1)) - 0.5);
		float since = fract(turn - 0.20);
		vec2 in_way = place.zw / max(length(place.zw), 1e-4);
		vec2 on = at_rest - in_way * 2.0 * sin(since * 6.283);
		float patches = own_noise(at_rest / 19.0 + vec2(beat.y * 3.1, 2.0)) * 0.6 + own_noise(on / 6.5 + 4.1) * 0.4;
		float reach = mix(16.0, 42.0, own_noise(at_rest / 33.0 + vec2(8.0, beat.y * 1.7)));
		float fresh = smoothstep(0.0, 0.05, since) * exp(-since * 2.3);
		float cover = (0.30 + 0.85 * fresh) * (1.0 - smoothstep(reach * 0.3, reach, from_m));
		cover = max(cover, (0.50 + 0.30 * fresh) * (1.0 - smoothstep(2.0, 7.0, from_m)));      // right at the wall it's always white
		cover = clamp(cover * mix(0.45, 1.25, patches) * shore_wash, 0.0, 0.88);
		float fine = 1.0 - smoothstep(160.0, 600.0, away);
		float torn = texture(froth_tex, on / 3.1).a * 0.45 + texture(froth_tex, on.yx / 9.7 + 0.3).a * 0.55;
		float white = smoothstep(0.92 - cover, 1.62 - cover * 0.70, mix(0.5, torn, fine) + 0.25 * cover) * smoothstep(0.02, 0.2, cover);
		white *= mix(1.0, 0.45 + 0.9 * texture(froth_tex, on / 0.93 + 0.7).a, fine * (1.0 - smoothstep(40.0, 160.0, away)));      // bubbles and holes
		white = clamp(white, 0.0, 1.0);
		color = mix(color, mix(vec3(0.16, 0.30, 0.30), vec3(0.64, 0.71, 0.73), smoothstep(0.15, 0.75, white)), white * 0.92);
		rough = mix(rough, 0.6, white);
	}
	// white water mirrors nothing, and is the only thing in this sea that's bright
	float froth = smoothstep(0.12, 0.34, dot(color, vec3(0.3, 0.5, 0.2)));
	mirror.a *= 1.0 - froth;
	color *= 1.0 + 0.75 * froth;
	light += white_glow * froth * (sky_light + sun_light * 0.3);      // light goes round inside it, so its shaded sides aren't grey
	// light through the crests, where they're thin and seen from behind: as in water_body.gdshaderinc's see-through sea
	vec2 ahead = normalize(look.xz + 1e-5);
	float thin = smoothstep(0.15, 1.5, up_m / crest_m) * (0.35 + 0.65 * smoothstep(-0.05, 0.35, dot(slope, ahead)));
	light += crest_glow * (thin * (1.0 - froth) * (1.0 - smoothstep(900.0, 2000.0, away))) * (sky_light + sun_light * 0.35);
#endif
	if (place.y < 14.0 && away < 900.0) {
		// near a shore: seconds to it times about how fast a wave comes in there are metres
		float metres = max(place.y, 0.0) * 2.4;
		color += shallow_color * 0.35 * exp(-max(place.x, 0.0) * 0.9);
		// each wave laps up and leaves a line, then a thinning lace that drifts off
		float turn = beat.x + place.y / 8.5 + 0.55 * (own_noise(at_rest / 150.0 + vec2(7.3, 1.9)) - 0.5);
#ifdef STORM
		turn += 0.29 * (own_noise(at_rest / 47.0 + vec2(2.7, 5.1)) - 0.5);       // as sea_angle with DropStorm.UNEVEN
#endif
		float since = fract(turn + own_noise(at_rest / 13.0) * 0.35 + 0.75);
		float lap = exp(-since * 2.6) * smoothstep(0.0, 0.09, since);      // comes up at once, but without an edge
		float fine = 1.0 - smoothstep(90.0, 320.0, away);
		vec4 a = texture(froth_tex, at_rest / 2.3 + vec2(0.0, since * 0.08));
		vec4 b = texture(froth_tex, at_rest / 7.9 + 0.4);
		float pattern = mix(0.5, a.a * 0.6 + b.a * 0.4, fine);
		float wide = 0.35 + 0.9 * lap + 0.8 * own_noise(at_rest / 6.1 + 3.0);
		float line = (1.0 - smoothstep(wide * 0.35, wide, metres)) * (0.35 + 0.65 * lap);
		float lace = (1.0 - smoothstep(1.0, 3.5 + 5.0 * own_noise(at_rest / 21.0), metres)) * 0.35 * smoothstep(0.35, 0.8, own_noise(at_rest / 17.0 + 9.0));
		float cover = clamp((line + lace) * lap_foam, 0.0, 1.0);
		float white = smoothstep(1.0 - cover, 1.35 - cover * 0.8, pattern + 0.25 * cover) * smoothstep(0.02, 0.2, cover);
		white *= mix(0.6, 1.0, fine);
		color = mix(color, vec3(0.62, 0.68, 0.70), white * 0.85);
		rough = mix(rough, 0.6, white);
	}
}

#include "res://addons/worldbuilder/water/water_body.gdshaderinc"
