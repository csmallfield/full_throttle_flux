// The look of all water but the falls (water_fall.gdshader): standing water, channels and the sea, see-through or solid.
//
// water_clear.gdshader and water_solid.gdshader include this and differ in one define:
//   WATER_CLEAR   see-through. It reads the picture of the ground drawn so far (screen_tex, depth_tex) and
//                 draws the bed through the water itself, so overlapping surfaces never blend twice: the last
//                 one drawn simply replaces the other. ALPHA is only for the edges. Godot gives it no motion
//                 vectors and none of its own screen-space reflections, so it traces its own (trace_on).
//   without it    solid: drawn with the ground, so it gets motion vectors and the engine's reflections, but
//                 nothing shows through it and its edge is a hard line.
//   WATER_OWN     (Full Throttle Flux) solid water with a last word from the shader that includes this: it defines the function
//                 water_own before the include, which gets what's known of the place and may change colour, roughness, light
//                 and what's mirrored. Such a sea has no dry places on its map (land covers it), so it never discards.
//   WATER_TORN    (Full Throttle Flux) a storm's sea seen from high up: old foam keeps its lines along the wind, and stays white, as far off as
//                 torn_m says, and some of it lies in lines where nothing broke for a while.
//
// What a vertex carries (WaterSurfaces writes it):
//   VERTEX    the water's level, metres (tilted where a channel runs down)
//   UV        channels: metres along the line, metres from the middle (+ is left, seen downstream).
//             standing water and sea: not used
//   UV2       depth in metres (level - ground), metres to the shore (below 0 in the water)
//   CUSTOM0   flow x, flow z (unit, downstream), speed (m/s), steepness (drop per metre)
//   CUSTOM1, 2   standing water: metres of open water upwind for eight winds (WaterMap.open), as it's stored
//   COLOR     r: how much of it is there (a join fades out over the water it runs into)
//             g: how full a channel's bed is, 0..1: low for a trickle, which is then drawn as a thread of water
//                winding over wet ground
//             b: distance from the middle as a share of the half width
//             a: how white the water is, 0..1. WaterSurfaces works it out from steepness, falls and stones
//
// Wind waves on standing water (wind_waves) grow with the open water upwind, and the gusts that cross the grass cross it
// too. What's too small for a pixel isn't lost: it makes the surface rougher and leans it toward the eye, which is why a
// gust is a dark patch far away.
//
// The sea's waves are in sea_waves.gdshaderinc; wind_waves only adds the smallest to them.

group_uniforms water;
// How much light is left after one metre, by colour. Cool and fairly clear by default.
uniform vec3 clear_per_m = vec3(0.66, 0.79, 0.77);
// What the water itself sends back, seen where it's deep.
uniform vec3 deep_color : source_color = vec3(0.035, 0.085, 0.095);
uniform float soft_edge_m : hint_range(0.0, 1.0) = 0.06;   // fades in over this much water
uniform float cloudy : hint_range(0.0, 8.0) = 1.0;         // clarity over all water: 2 is twice as cloudy as the recipe says
uniform float bend : hint_range(0.0, 3.0) = 1.0;           // how far the bed shifts with the waves; 1 is as in nature
uniform float caustics : hint_range(0.0, 2.0) = 1.0;       // light gathered on a shallow, sunny bed
uniform bool caustics_on = true;                           // off in the low preset
uniform float sea_level = 0.0;      // only for WATER_CURL
uniform vec4 sun = vec4(0.0, 1.0, 0.0, 0.0);               // toward the sun, and how bright it is, 0..1 (WaterLook.set_sun)
uniform float ripple : hint_range(0.0, 3.0) = 1.0;
uniform float smooth_water : hint_range(0.0, 0.5) = 0.06;  // roughness of still water
uniform float foam_amount : hint_range(0.0, 2.0) = 1.0;
uniform float flow_speed : hint_range(0.0, 2.0) = 1.0;     // how fast channels seem to run
uniform float wet_bed : hint_range(0.0, 1.0) = 0.72;       // a bed under water is this much as bright as dry ground
uniform vec3 aerated : source_color = vec3(0.30, 0.42, 0.42);   // water full of air, under and between the foam
uniform sampler2D ripple_tex : hint_default_black, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D ripple_soft_tex : hint_default_black, repeat_enable, filter_linear_mipmap;    // the same picture, read more cheaply: for foam

#ifdef WATER_TORN
uniform vec2 torn_m = vec2(900.0, 2200.0);                 // metres to the eye between which the lines fade
uniform float torn_old : hint_range(0.0, 3.0) = 1.6;       // times how white old foam is
uniform float torn_rows : hint_range(0.0, 1.0) = 0.22;     // how white the lines are where nothing broke
#endif

group_uniforms water_kind;
uniform float murk = 1.0;          // how many times as cloudy as clear_per_m says (channels carry silt and air)
uniform bool flows = false;        // a channel: ripples travel along it
uniform bool is_sea = false;       // follows the camera and is cut by the sea map
uniform sampler2D sea_map : hint_default_white, repeat_disable, filter_linear;   // a "place" for each point: see sea_waves.gdshaderinc
uniform bool eye_under = false;    // the camera is in the sea, or nearly
uniform vec3 sea_at = vec3(0.0, 0.0, 1.0);    // the map's corner x, z and how wide the picture is, metres

group_uniforms weather;
uniform vec2 wind_direction = vec2(1.0, 0.0);   // Wind.apply sets both
uniform float wind_strength = 0.4;
uniform float gust_size_m = 60.0;
uniform float gust_speed_mps = 6.0;

#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"
#include "res://addons/worldbuilder/water/sea_waves.gdshaderinc"

#ifdef WATER_CLEAR
group_uniforms reflections;
uniform bool trace_on = true;
uniform int trace_steps : hint_range(4, 48) = 14;
uniform float trace_m : hint_range(5.0, 400.0) = 70.0;     // step by step this far; beyond, far_mirror
uniform int far_tries : hint_range(0, 6) = 4;
uniform int land_looks : hint_range(2, 12) = 8;            // how often land_mirror looks along the ray
// The whole map from above, coarse: colour and height. What's mirrored where the screen doesn't show it.
uniform sampler2D land_map : hint_default_black, repeat_disable, filter_linear;
uniform vec3 land_at = vec3(0.0);             // the map's corner x, z and its width, metres; 0: no picture
uniform vec3 land_light = vec3(0.0);          // the sun's colour times its strength
uniform vec4 land_haze = vec4(0.0);           // the haze's colour and its density
uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
#endif

varying vec3 at;          // in the world
varying vec4 run;         // CUSTOM0
varying float open_m;     // metres of open water upwind
varying vec2 at_rest;     // the sea: where this water is when the sea is flat
varying float up_m;       // the sea: how high its waves lift it, metres

// Ripple slopes (how much the surface rises along x and z) from one copy of the pattern, `size` metres wide.
// The pattern is turned a little differently for each size, so that no two repeat together.
vec2 ripple_at(vec2 p, float size, float turn) {
	float c = cos(turn);
	float s = sin(turn);
	vec2 q = mat2(vec2(c, s), vec2(-s, c)) * p / size;
	vec2 d = texture(ripple_tex, q).rg * 2.0 - 1.0;
	return transpose(mat2(vec2(c, s), vec2(-s, c))) * d;
}

// Wind waves on water that doesn't run. xy: the slopes a pixel can show, z: how steep (root mean square) the rest is, which
// is too small for it. `broad`: the part of xy that's broad enough to bend what lies below without tearing it up.
// Three sizes: ripples, which a gust raises at once, small waves and longer ones, which need open water to grow. `open`: how much
// of it lies upwind, `pixel_m`: how wide a pixel is there. The pattern is laid out along the wind, its crests across it.
// `ours`: 0 for the sea, which has its longer waves from elsewhere.
vec3 wind_waves(vec2 xz, float time, float open, float pixel_m, float ours, out vec2 broad) {
	float blow = clamp(wind_strength, 0.0, 2.0);
	float gust = gust_field(xz, wind_direction, time, wind_strength, gust_size_m, gust_speed_mps);
	float grown = clamp(pow(open * 0.0033, 0.4), 0.0, 2.0);    // 1 at 300 m, 0.4 at 30 m
	// wide, slow differences, which also hide the repeat
	float patchy = 0.75 + 0.5 * gust_noise(xz / 137.0);
	float ripples = (0.012 + 0.17 * blow * mix(0.2, 1.6, gust) * (0.35 + 0.65 * grown)) * patchy;
	float small = (0.008 + 0.10 * blow * mix(0.55, 1.25, gust) * grown) * patchy;
	float long_ones = 0.006 + 0.12 * blow * grown * grown;
	float mine = ours > 0.5 ? 1.0 : 1.0 / (1.0 + 0.35 * blow);    // the sea's shortest waves tilt it too, the more the harder it blows
	vec3 tall = vec3(ours > 0.5 ? ripples : min(ripples * mine, 0.15), small * mix(0.8 * mine, 1.0, ours), min(long_ones, 0.2) * ours) * ripple;
	vec3 hidden = smoothstep(vec3(0.01, 0.04, 0.2), vec3(0.1, 0.4, 2.0), vec3(pixel_m));
	vec2 side = vec2(-wind_direction.y, wind_direction.x);
	const float wide = 1.7;    // crests are this much longer than the pattern's
	vec2 p = vec2(dot(xz, wind_direction), dot(xz, side) / wide);
	vec2 s1 = hidden.x < 1.0 ? ripple_at(p - vec2(time * 0.33, 0.0), 0.93, 0.4) : vec2(0.0);
	vec2 s2 = hidden.y < 1.0 ? ripple_at(p - vec2(time * 0.75, 0.0) + vec2(17.0, 5.0), 3.7, -0.9) : vec2(0.0);
	vec2 s3 = ours > 0.0 ? ripple_at(p - vec2(time * 1.5, 0.0) + vec2(3.0, 41.0), 17.9, 1.7) : vec2(0.0);
	vec3 shown = tall * (1.0 - hidden);
	vec2 wavy = s2 * shown.y + s3 * shown.z;
	broad = wavy * vec2(1.0, 1.0 / wide);
	broad = wind_direction * broad.x + side * broad.y;
	vec2 slope = (wavy + s1 * shown.x) * vec2(1.0, 1.0 / wide);
	slope = wind_direction * slope.x + side * slope.y;
	// the finest ripples are in no pattern: a gust's first mark
	return vec3(slope, length(vec4(tall * hidden * 0.42, (0.015 + 0.03 * hidden.x) * blow * gust * ripple)) * mix(0.6, 1.3, gust));
}

// Which parts of the foam pattern show, when `cover` of the surface is to be white. `clumps` is a second, larger
// pattern: it gathers the foam. Both are spread evenly over 0..1. `blur` widens the edges (far away a pixel holds both).
// x: how much it hides, y: how thick it is, 0..1: thin foam is grey and half clear.
vec2 foam_from(float cover, float pattern, float clumps, float blur) {
	float c = cover + (clumps - 0.5) * 3.2 * cover * (1.0 - cover);
	float over = pattern - (1.0 - c);
	float thin = smoothstep(-0.28 - blur, 0.24 + blur, over);
	float thick = smoothstep(0.0 - blur, 0.62 + blur, over);
	float there = smoothstep(0.0, 0.08, cover);
	return cover < 0.01 ? vec2(0.0) : vec2((thin * 0.34 + thick * 0.6) * there, thick);
}

// Foam's colour by its thickness, with a little shade from the larger pattern.
// `cover` near 1 is the whitest water there is.
vec3 foam_color(float thick, float clumps, float cover) {
	return mix(vec3(0.30, 0.35, 0.36), vec3(mix(0.56, 0.76, smoothstep(0.6, 0.95, cover))), smoothstep(0.0, 0.9, thick)) * (0.78 + 0.22 * clumps);
}

// The pattern of a channel: two copies slide downstream by turns, each fading over to the other before it has
// stretched too far (Vlachos 2010). It's laid along the channel (`line`, metres along and across), so it follows the
// bends. xy: ripple slopes along and across, z: the foam pattern, w: the larger one.
// `rough` (0..1): rapids, where ripples are stronger and humps stand still in the running water.
vec4 water_flow(vec2 line, float v, float rough, float time) {
	const float turn = 1.7;
	// Neighbours out of step, or the fade would pulse. Waves, not gust_noise: its hash may round differently on the two
	// sides of a cell's edge, and the phase would jump there.
	float offset = 0.34 * sin(line.x * 0.27 + 1.4 * sin(line.y * 0.37)) + 0.22 * sin(line.y * 0.47 - line.x * 0.19 + 2.0);
	float a = fract(time / turn + offset);
	float b = fract(time / turn + offset + 0.5);
	float w = abs(a * 2.0 - 1.0);
	vec2 pa = vec2(line.x - v * (a - 0.5) * turn, line.y);
	vec2 pb = vec2(line.x - v * (b - 0.5) * turn + 5.3, line.y + 1.9);   // somewhere else in the pattern
	// Longer along the flow than across it. The same everywhere: if it grew with the speed, the pattern would be
	// sheared into hair wherever the speed changes.
	const float stretch = 1.7;
	vec2 small = vec2(1.0 / (1.7 * stretch), 1.0 / 1.7);
	vec2 large = vec2(1.0 / (5.2 * stretch), 1.0 / 5.2);
	// halfway through, the mean of two patterns would be greyer than either: spread it out again
	float spread = inversesqrt(w * w + (1.0 - w) * (1.0 - w));
	vec4 s = (mix(texture(ripple_tex, pa * small), texture(ripple_tex, pb * small), w) - 0.5) * spread;
	vec4 l = (mix(texture(ripple_tex, pa * large), texture(ripple_tex, pb * large), w) - 0.5) * spread;
	vec2 slope = (s.rg * 0.2 + l.rg * 0.2) * vec2(1.0 / stretch, 1.0) * 1.3;
	slope *= 0.25 + 0.75 * clamp(v, 0.0, 1.6) + 1.5 * rough;
	float clumps = l.a;
	if (rough > 0.02) {
		vec4 still = texture(ripple_tex, line * vec2(1.0 / 3.1, 1.0 / 4.6) + 0.37) - 0.5;   // stands where it is
		slope += still.rg * vec2(0.9, 0.5) * rough;
		clumps += still.b * 1.2 * rough;
	}
	return vec4(slope, clamp(s.a + 0.5, 0.0, 1.0), clamp(clumps + 0.5, 0.0, 1.0));
}

#ifdef WATER_CLEAR
vec2 on_screen(vec3 p, mat4 to_clip) {    // (a camera with perspective)
	return (vec2(to_clip[0].x, to_clip[1].y) * p.xy + to_clip[2].xy * p.z) / -p.z * 0.5 + 0.5;
}

float bed_z(vec2 uv, mat4 to_view) {   // how far in front of the camera what's drawn there is, metres
	float depth = textureLod(depth_tex, uv, 0.0).r;
	if (depth <= 0.0) {
		return 1e6;   // the sky
	}
	return -(to_view[2].z * depth + to_view[3].z) / (to_view[2].w * depth + to_view[3].w);    // the rest of the matrix only says where to the side it is
}

// Follows a mirrored ray over the screen. rgb: what it hits, a: how sure. Steps grow with distance; the last one
// is halved four times to find the edge.
vec4 trace(vec3 from, vec3 way, mat4 to_clip, mat4 to_view, float jitter, float blur, int steps) {
	if (way.z > 0.35) {
		return vec4(0.0);   // toward the camera: nothing there has been drawn
	}
	float grow = 1.35;
	float first = trace_m * (grow - 1.0) / (pow(grow, float(steps)) - 1.0);
	float t = first * jitter;
	float step_m = first;
	float before = 0.0;
	vec4 behind = vec4(0.0);   // where the ray first went behind something too thin to be sure of
	for (int i = 0; i < steps; i++) {
		t += step_m;
		vec3 p = from + way * t;
		vec2 uv = on_screen(p, to_clip);
		if (p.z >= 0.0 || uv.y < 0.0 || uv.y > 1.0) {
			return behind;
		}
		// past the picture's side the last column stands in: a bank mostly goes on there, the open sky seldom
		uv.x = clamp(uv.x, 0.002, 0.998);
		float over = -p.z - bed_z(uv, to_view);   // above 0: the ray has gone behind something
		if (over > 0.0 && over < step_m * 1.6 + 0.4) {
			float low = before;
			float high = t;
			for (int k = 0; k < 4; k++) {
				float mid = (low + high) * 0.5;
				vec3 q = from + way * mid;
				vec2 uq = on_screen(q, to_clip);
				uq.x = clamp(uq.x, 0.002, 0.998);
				if (-q.z > bed_z(uq, to_view)) {
					high = mid;
					uv = uq;
				} else {
					low = mid;
				}
			}
			float sure = smoothstep(0.0, 0.05, uv.y) * smoothstep(0.0, 0.05, 1.0 - uv.y) * (1.0 - smoothstep(0.7, 1.0, t / trace_m)) * (1.0 - smoothstep(0.1, 0.35, way.z));
			return vec4(textureLod(screen_tex, uv, blur).rgb, sure);
		}
		if (over > 0.0 && over < step_m * 1.6 + 4.0 && behind.a == 0.0) {   // further behind, and it would hang there like a curtain
			behind = vec4(textureLod(screen_tex, uv, blur + 1.0).rgb, 0.6 * (1.0 - smoothstep(0.1, 0.35, way.z)));
		}
		before = t;
		step_m *= grow;
	}
	return behind;
}

// The picture so far, smeared out. A small copy read the plain way shows the edges of its texels, up to 100 pixels wide, as straight lines across
// the water: upright ones, as the sky changes from side to side. Four looks along a smooth curve (a cubic B-spline) show none.
vec3 smeared(vec2 uv, float blur, vec2 size) {
	if (blur < 2.0) {
		return textureLod(screen_tex, uv, blur).rgb;
	}
	vec2 texels = floor(size / exp2(ceil(blur)));
	vec2 p = uv * texels - 0.5;
	vec2 f = fract(p);
	vec2 first = p - f + 0.5;
	vec2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0;
	vec2 w1 = 2.0 / 3.0 - 0.5 * f * f * (2.0 - f);
	vec2 w3 = f * f * f / 6.0;
	vec2 low = w0 + w1;
	vec2 high = 1.0 - low;
	vec2 a = (first - 1.0 + w1 / low) / texels;
	vec2 b = (first + 1.0 + w3 / high) / texels;
	return (textureLod(screen_tex, a, blur).rgb * low.x + textureLod(screen_tex, vec2(b.x, a.y), blur).rgb * high.x) * low.y
			+ (textureLod(screen_tex, vec2(a.x, b.y), blur).rgb * low.x + textureLod(screen_tex, b, blur).rgb * high.x) * high.y;
}

// What a mirrored ray meets beyond the trace: far banks, hills, the sky. Nothing is stepped through. A far thing is seen from
// the water in nearly the direction it's seen from the eye, so: look there, see how far away it is, look again at
// the point of the ray that far out. Two or three looks settle it.
vec4 far_mirror(vec3 from, vec3 way, mat4 to_clip, mat4 to_view, float blur, vec2 size, int tries) {
	if (way.z > -0.05) {
		return vec4(0.0);
	}
	float t = 350.0;
	vec2 uv = vec2(0.5);
	float off = 1.0;
	bool sky = false;
	for (int i = 0; i < tries; i++) {
		vec3 p = from + way * t;
		uv = on_screen(p, to_clip);
		float z = bed_z(clamp(uv, vec2(0.002), vec2(0.998)), to_view);
		off = abs(z + p.z) / max(z, 1.0);
		sky = z > 1e5;
		t = clamp((min(z, 4e3) + from.z) / -way.z, trace_m * 0.5, 4e3);
	}
	// Out of the picture: fade over to the sky's own reflection, slowly at the top, where the hills run out of it.
	vec2 rim = smoothstep(vec2(-0.04, 0.0), vec2(0.0, 0.22), min(uv, 1.0 - uv));
	float sure = rim.x * rim.y * smoothstep(0.05, 0.3, -way.z);
	if (!sky) {
		sure *= 1.0 - smoothstep(0.15, 0.5, off);    // it's behind something nearer
	}
	return vec4(smeared(clamp(uv, vec2(0.002), vec2(0.998)), blur, size), sure);
}

// The land a mirrored ray runs into, from land_map: for hills above or beside the picture, which the two above can't
// see. `from` and `way` are in the world. A few looks; the one where the land stands highest over the ray counts, so that
// the outline is soft and moves evenly. The light on it is a guess: a slope facing the water.
vec4 land_mirror(vec3 from, vec3 way, int looks) {
	if (land_at.z <= 0.0 || way.y > 0.95) {
		return vec4(0.0);
	}
	float most = -1.0;
	vec3 color = vec3(0.0);
	float away = 0.0;
	float t = 18.0;
	for (int i = 0; i < looks; i++) {
		vec3 p = from + way * t;
		vec2 uv = (p.xz - land_at.xy) / land_at.z;
		if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
			break;
		}
		vec4 land = textureLod(land_map, uv, 0.0);
		float over = (land.a - p.y) / t;
		if (over > most) {
			most = over;
			color = land.rgb;
			away = t;
		}
		t *= looks < 6 ? 2.7 : 1.65;
	}
	vec3 slope = normalize(vec3(-way.x, 1.1, -way.z));
	vec3 lit = color * land_light * (0.16 + 0.6 * clamp(dot(slope, sun.xyz), 0.0, 1.0));
	lit = mix(land_haze.rgb, lit, exp(-away * land_haze.a));
	return vec4(lit, smoothstep(-0.03, 0.03, most));
}
#endif

#ifdef WATER_CURL
// Where in the water's pattern a place on the strip is, metres (`drawn`). The pattern goes with the water: it climbs the face as the wave runs under it, and
// flies out with the lip. The further it has flown the more it's torn about, or its streaks would be as straight as a comb's.
vec2 flung_at(vec2 metres, float flown) {
	vec2 flow = vec2(metres.x, metres.y - curl_is.y * 5.0);
	flow.x += (texture(ripple_tex, flow / vec2(13.0, 17.0)).b - 0.5) * (0.6 + 0.7 * flown) + (texture(ripple_tex, flow / vec2(1.9, 5.3) + 0.4).b - 0.5) * 0.25 * flown;
	return flow;
}

// The water's streaks there, 0..1: here a few broad ones, there many fine ones. y: which of the two, a slow pattern.
vec2 streaks_of(vec2 flow) {
	float broad = texture(ripple_tex, flow / vec2(9.7, 23.0) + 0.1).b;
	float wide = texture(ripple_tex, flow / vec2(4.3, 13.0)).a;
	float fine = texture(ripple_tex, flow / vec2(1.7, 4.9) + 0.3).a;
	return vec2(mix(wide, fine, 0.25 + 0.5 * smoothstep(0.3, 0.7, broad)), broad);
}

varying vec4 sheet;       // x: how much of a curl it is here, y: along the lip, 0 its root .. 1 its edge, z: white, w: how much of it is there
varying vec2 drawn;       // where its water left the crest, metres along that, and metres along the water's way up the face and out over the lip

// The sea's surface at `x` metres before the crest.
vec3 curl_sea(vec2 crest, vec2 way, float x, vec2 shelter, out vec2 rest) {
	rest = crest + way * x;
	return vec3(rest.x, sea_level, rest.y) + sea_lift(rest, sea_place(rest), shelter.x, shelter.y, 70.0);
}

vec3 curl_point(vec2 uv, vec2 crest, vec2 way, vec2 shelter, float tall, out vec2 rest, out vec4 about, out vec2 metres) {
	float along = (uv.x * 2.0 - 1.0) * curl_is.x;
	vec2 curl = sea_curl(along, curl_is, curl_from.x);
	float steep = sea_curl_steep(curl);
	float age = clamp(curl.x, 0.0, CURL_FALLS);
	float gone = smoothstep(CURL_FALLS, CURL_FALLS + 0.8, curl.x);
	vec3 ahead = vec3(way.x, 0.0, way.y);
	float out_m = 0.0;
	float flies_s = 0.0;      // how long the water there has been in the air
	vec3 p;
	about = vec4(steep, 0.0, 0.0, 1.0);
	// the parts: the back 0..0.15, over the lip ..0.5, under it ..0.7, the face ..1
	vec3 top = curl_sea(crest, way, 0.0, shelter, rest);
	vec2 off = curl_root(tall, steep);
	float reach = off.x;
	vec3 root = top + ahead * reach + vec3(0.0, off.y, 0.0);
	vec2 flies = curl_flies(along, tall, curl.y);
	float speed = flies.x;
	float pull = flies.y;
	float thick = tall * 0.13 * steep;
	if (uv.y < 0.15) {
		float x = mix(-4.5, 0.0, uv.y / 0.15);
		p = curl_sea(crest, way, x, shelter, rest);
		p += (root - top) * smoothstep(-3.5, 0.0, x);
		out_m = x;
		about.w = smoothstep(-4.5, -2.0, x);
	} else if (uv.y < 0.7) {
		bool under = uv.y > 0.5;
		float q = under ? 1.0 - (uv.y - 0.5) / 0.2 : (uv.y - 0.15) / 0.35;
		float t = q * age;
		vec3 flown = root + ahead * (speed * t) - vec3(0.0, 0.5 * pull * t * t, 0.0);
		vec2 tangent = normalize(vec2(speed + 0.01, -pull * t));
		vec3 down = ahead * tangent.y + vec3(0.0, -tangent.x, 0.0);
		p = flown + (under ? down * (thick * mix(1.0, 0.12, pow(q, 0.6))) : vec3(0.0));
		out_m = reach + q * age * speed * 1.4;
		flies_s = t;
		about.y = q * smoothstep(0.0, 0.3, curl.x);
	} else {
		float f = (uv.y - 0.7) / 0.3;
		float toe = 2.1 * tall;
		vec3 from = root - vec3(0.0, thick, 0.0);
		vec2 toe_rest;
		vec3 to = curl_sea(crest, way, toe, shelter, toe_rest);
		vec3 lies = curl_sea(crest, way, f * toe, shelter, rest);
		// up the face: from the trough, steeper and steeper, leaning out at the top
		vec3 b = from - ahead * (0.30 * tall) - vec3(0.0, 0.40 * tall, 0.0);
		vec3 c = vec3(from.x, to.y, from.z) - ahead * (0.02 * tall) + vec3(0.0, 0.0, 0.0);
		float g = 1.0 - f;
		vec3 bent = from * g * g * g + b * (3.0 * g * g * f) + c * (3.0 * g * f * f) + to * (f * f * f);
		p = mix(lies, bent, steep);
		// half way there it would cut into the sea below
		p += (ahead * 0.9 + vec3(0.0, 0.5, 0.0)) * (tall * 0.22 * 4.0 * steep * (1.0 - steep) * 4.0 * f * (1.0 - f));
		out_m = -f * toe;
		about.w = 1.0 - smoothstep(0.75, 1.0, f);
	}
	about.w *= smoothstep(0.03, 0.25, steep) * (1.0 - gone);
	about.z = smoothstep(CURL_FALLS * 0.8, CURL_FALLS, curl.x);
	// the lip is thrown outward too, so its streaks fan out from where it began
	float aside = (along - curl_from.x) / 5.0;
	metres = vec2(along - 1.9 * aside / sqrt(1.0 + aside * aside) * flies_s, out_m);
	return p;
}
#endif

void vertex() {
	run = CUSTOM0;
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	open_m = flows ? 20.0 : 2000.0;
	if (!flows && !is_sea) {
		float turn = fract(atan(wind_direction.y, wind_direction.x) / TAU + 1.0) * 8.0;
		int wind = int(turn) & 7;
		int next = (wind + 1) & 7;
		float share = mix(wind < 4 ? CUSTOM1[wind] : CUSTOM2[wind - 4], next < 4 ? CUSTOM1[next] : CUSTOM2[next - 4], fract(turn));
		open_m = share * share * 4000.0;    // WaterMap.OPEN_MOST
	}
	if (is_sea) {
#ifdef WATER_CURL
		{
			vec2 unused;
			vec4 other;
			vec2 far_off;
			vec2 crest;
			vec2 way;
			vec2 shelter;
			float tall;
			curl_crest((UV.x * 2.0 - 1.0) * curl_is.x, crest, way, shelter, tall);
			at = curl_point(UV, crest, way, shelter, tall, unused, other, far_off);
			at_rest = unused;
			sheet = other;
			drawn = far_off;
			// its neighbours on the mesh say which way it faces
			const float e = 0.5 / 40.0;
			vec2 side = vec2(way.y, -way.x) * (e * 2.0 * curl_is.x);      // as if its crest were straight for that bit
			side *= sign(dot(side, curl_at.zw) + 1e-6);
			vec3 along = curl_point(UV + vec2(e, 0.0), crest + side, way, shelter, tall, unused, other, far_off) - at;
			vec3 across = curl_point(vec2(UV.x, min(UV.y + e, 1.0)), crest, way, shelter, tall, unused, other, far_off)
					- curl_point(vec2(UV.x, max(UV.y - e, 0.0)), crest, way, shelter, tall, unused, other, far_off);
			vec3 out_of = cross(across, along);
			NORMAL = length(out_of) > 1e-5 ? normalize(out_of) : vec3(0.0, 1.0, 0.0);
			VERTEX = at - MODEL_MATRIX[3].xyz;
			up_m = at.y - sea_level;
		}
#else
		at_rest = at.xz;
		// from the camera, not from the mesh's middle: that moves in steps
		vec2 off = abs(at.xz - CAMERA_POSITION_WORLD.xz);
		float reach = max(off.x, off.y);
		up_m = 0.0;
		if (reach < SEA_REACH) {
			vec2 shelter = sea_shelter(at.xz);
			vec3 d = sea_lift(at.xz, sea_place(at.xz), shelter.x, shelter.y, reach) * (1.0 - smoothstep(0.8 * SEA_REACH, SEA_REACH, reach));
			at += d;
			VERTEX += d;
			up_m = d.y;
		}
#endif
	}
	POSITION = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	if (is_sea) {
		POSITION.z = max(POSITION.z, POSITION.w * 1e-7);   // never cut off at the camera's far end, so it reaches the horizon
	}
}

void fragment() {
#ifdef WATER_CURL
	if (sheet.w < 0.01) {
		discard;
	}
#elif defined(WATER_CLEAR)
	if (is_sea) {
		// Behind the land: the card finds that out only after all of this, as some of the sea's pixels are left out. Its neighbours must be behind it
		// too, because with MSAA a pixel at an outline shows some of both.
		vec2 half_px = 0.5 / VIEWPORT_SIZE;
		vec4 nearest = min(textureGather(depth_tex, SCREEN_UV + half_px, 0), textureGather(depth_tex, SCREEN_UV - half_px, 0));
		if (min(min(nearest.x, nearest.y), min(nearest.z, nearest.w)) > FRAGCOORD.z * 1.002) {
			discard;
		}
	}
#endif
#ifdef WATER_CURL
	vec2 flung = flung_at(drawn, sheet.y);
	vec2 streak = streaks_of(flung);
#endif
	float open = open_m;
	vec4 place = vec4(100.0, 100.0, 0.0, 0.0);
	if (is_sea) {
#ifndef WATER_OWN
		if (texture(sea_map, (at.xz - sea_at.xy) / sea_at.z).r < -4.0) {
			discard;   // dry ground below the sea's level, or another water's bed
		}
#endif
		place = sea_place(at_rest);
	}
	float away = length(VERTEX);
	// Far ripples are smaller than a pixel: what the eye then sees is a rougher, flatter surface.
	float seen = 1.0 / (1.0 + away * 0.0035);
	float lost = 1.0 - seen;
	float thin_white = 0.0;
	float lace = 0.0;        // old foam, half clear
	float cover = 0.0;       // how much of the surface is foam
	float wet = 1.0;         // 1 water, 0 only wet ground: a trickle's bed beside its thread
	vec2 slope = vec2(0.0);
	vec4 pattern = vec4(0.0);
	float v = 0.0;
	vec4 white = vec4(0.0);    // the open sea's foam: breaking now, fresh, old, and how large the breaker was
	vec2 surf = vec2(0.0);     // the coast's: its foam, and how hard the sea beats on rocks
	vec2 crest = vec2(0.0, 1.0);   // how near the open sea is to breaking here, and how tightly its surface is pulled together
	if (flows) {
		v = run.z * mix(1.0, 0.35, COLOR.b * COLOR.b) * flow_speed;   // slower at the banks
		float rough = smoothstep(0.04, 0.35, run.w) * mix(0.3, 1.0, COLOR.g);
		pattern = water_flow(UV, v, rough, TIME);
		slope = run.xy * pattern.x + vec2(run.y, -run.x) * pattern.y;
		// where it runs out into other water the foam goes first, in patches, then the water itself
		cover = COLOR.a * smoothstep(0.1, 0.9, COLOR.r + (pattern.w - 0.5) * 0.9 * (1.0 - COLOR.r));
		if (COLOR.g < 0.75) {
			float side = UV.y < 0.0 ? -COLOR.b : COLOR.b;
			float winds = 0.42 * sin(UV.x * 0.43 + 1.3 * sin(UV.x * 0.17)) + 0.14 * sin(UV.x * 1.37 + 1.0);
			float off = abs(side - winds * (1.0 - COLOR.g)) + (pattern.w - 0.5) * 0.25;
			wet = max(1.0 - smoothstep(COLOR.g * 0.8, COLOR.g * 1.25 + 0.2, off), smoothstep(0.55, 0.75, COLOR.g));
			slope *= mix(0.25, 1.0, wet);
			cover *= wet;
		}
	}
	slope *= ripple * seen;
	vec2 broad = slope;
	float rest = 0.06 * lost * ripple * float(flows);    // steepness too small to see
	vec3 up = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	bool from_below = !FRONT_FACING && (eye_under || !is_sea);    // Godot has turned the normal round then. (From the air, only a crest that has folded over shows its back)
	up = FRONT_FACING ? up : -up;
	vec3 look = normalize(at - CAMERA_POSITION_WORLD);
	if (!flows || COLOR.r < 0.999) {
		float px = abs(away * 2.0 / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y));
		float pixel_m = px / sqrt(max(abs(look.y), 0.02));
		vec2 broad_still;
		vec2 shelter = vec2(0.0);
		if (is_sea) {
			shelter = sea_shelter(at_rest);
			open = shelter.x;
		}
#ifdef WATER_CURL
		vec3 still = vec3(0.0, 0.0, 0.06);
		broad_still = vec2(0.0);
		if (sheet.x < 0.95)
		still = wind_waves(is_sea ? at_rest : at.xz, TIME, open, abs(pixel_m), float(!is_sea), broad_still);
#else
		vec3 still = wind_waves(is_sea ? at_rest : at.xz, TIME, open, abs(pixel_m), float(!is_sea), broad_still);
#endif
		if (is_sea) {
			vec2 wavy;
			float small;
			vec2 ahead = normalize(look.xz + 1e-5) * px;
			float longer = 1.0 / max(abs(look.y), 0.004);    // a pixel covers this many times as much water along the view as across it
			ahead *= wind_strength > 1.5 ? max(longer / 2.5, 1.0) : 1.0;    // a torn sea needn't be read so finely: what's left out makes it rougher
			longer /= wind_strength > 1.5 ? max(longer / 2.5, 1.0) : 1.0;
			// Small waves push the ridges of larger ones about. Without that a ridge is a ruled line, with the sun's glitter on one side of it.
			// From above no ridge shows so, and it would only crumple the glitter.
			float pushed = smoothstep(0.35, 1.0, wind_strength) * (1.0 - sea_inshore(place.y)) * (1.0 - smoothstep(0.6, 0.9, abs(look.y)));
			vec2 face_at = at_rest;
			if (pushed > 0.0 && away < 350.0) {
				face_at += (broad_still * 9.0 + ripple_at(at_rest - sea_way * (TIME * 1.6), 17.0, 0.3) * 2.2) * (pushed * (1.0 - smoothstep(120.0, 350.0, away)));
			}
#ifdef WATER_CURL
			wavy = vec2(0.0);
			small = 0.0;
			white = vec4(0.0);
			surf = vec2(0.0);
			crest = vec2(0.0, 1.0);
			if (sheet.x < 0.95) {      // where it has its own shape nothing of that would be left
#endif
			sea_face(face_at, place, shelter, vec2(-ahead.y, ahead.x), ahead * longer, away, wavy, small, white, surf, crest);
#ifdef WATER_CURL
			}
#endif
			float rough = max(white.x, white.y * white.y * 0.6) * (1.0 - smoothstep(60.0, 350.0, away));
#ifdef WATER_CURL
			rough = 0.0;
#endif
			if (rough > 0.02) {
				// White water stands up from the surface: its edge is a step, and it's churned all over
				vec2 on_foam = at_rest - sea_foam_at.xy;
				vec4 ahead_of = sea_foam(face_at + sea_way * 0.8);
				vec4 beside = sea_foam(face_at + vec2(-sea_way.y, sea_way.x) * 0.8);
				vec2 step_up = vec2(ahead_of.x + 0.35 * ahead_of.y, beside.x + 0.35 * beside.y) - (white.x + 0.35 * white.y);
				wavy += (sea_way * step_up.x + vec2(-sea_way.y, sea_way.x) * step_up.y) * (0.5 + 0.5 * white.w);
				vec2 tumbling = on_foam - sea_way * (TIME * 5.0);
				wavy += (ripple_at(on_foam, 2.9, 0.9) + ripple_at(tumbling, 1.7, 2.1) * white.x + ripple_at(tumbling, 6.3, -0.6) * white.x) * 0.4 * rough;
			}
#ifdef WATER_CURL
			wavy *= 1.0 - sheet.x;      // its shape is in the mesh already
			small = mix(small, 0.05, sheet.x);
			wavy += curl_at.zw * ((texture(ripple_tex, flung / vec2(2.9, 11.0)).r + texture(ripple_tex, flung / vec2(0.9, 3.7) + 0.3).r - 1.0) * 0.34 * sheet.x);
			white = mix(white, vec4(0.0, 0.0, sea_foam(at_rest).z * (1.0 - smoothstep(0.0, 0.4, sheet.y)) * mix(1.0, 0.55, sheet.x), 0.3), min(sheet.x * 1.5, 1.0));
			surf = vec2(0.0);
#endif
			still.xy += wavy;
			broad_still += wavy;
			still.z = length(vec2(still.z, small));
		}
		float running = flows ? COLOR.r : 0.0;
		slope = mix(still.xy, slope, running);
		broad = mix(broad_still, broad, running);
		rest = mix(still.z, rest, running);
	}
	// Seen low over the water, the sides of waves that face the eye hide the others.
	vec2 toward_eye = -normalize(look.xz + vec2(1e-5, 0.0));
	float low = 1.0 - abs(look.y);
	vec3 n = normalize(up + vec3(-slope.x, 0.0, -slope.y));
	vec3 n_lean = normalize(n + vec3(toward_eye.x, 0.0, toward_eye.y) * (is_sea ? min(rest * 0.75, 0.05) : rest * 1.3) * low * low);   // the sea has so much that its horizon would go black
	NORMAL = normalize((VIEW_MATRIX * vec4(n_lean, 0.0)).xyz);
#ifdef WATER_CLEAR
	float here = -VERTEX.z;
	float behind = bed_z(SCREEN_UV, INV_PROJECTION_MATRIX);
	float through = max(behind - here, 0.0) * away / max(here, 1e-4);   // metres of water looked through
#ifdef WATER_CURL
	through = 9.0;     // what the screen's picture shows behind it is the bed below the sea, not the sea
#endif
	// straight down to the bed, about: for the edge, so that it's as soft from every angle
	float deep = through * max(abs(look.y), 0.02);
	// fast water breaks where it's thin: round stones and over shallows
	cover = max(cover, (1.0 - smoothstep(0.03, 0.13, deep)) * smoothstep(0.7, 2.0, v) * 0.55 * (1.0 - lost));
#else
	float deep = UV2.x;
#endif
	if (flows) {
		cover *= mix(0.72, 1.0, smoothstep(0.55, 0.95, cover));    // white all over only where it's steepest
	} else if (is_sea && white.x + white.y + white.z + surf.x + surf.y > 0.01) {
		// White water in three ages. Breaking now: thick, in the band where the crest is pinched, tumbling along with it. Fresh: a churned
		// patch that opens up into holes. Old: thin lace, and in a strong wind lines along it.
		vec2 on_foam = at_rest - sea_foam_at.xy;
		vec2 blown = vec2(dot(on_foam, sea_way), dot(on_foam, vec2(-sea_way.y, sea_way.x)));
		float old = max(white.z - white.y * 0.8, 0.0) * 0.8 + 0.3 * white.y;
#ifdef WATER_TORN
		// Three sizes of lines, each as far off as it's wider than a pixel. Of each two that cross at a small angle, or their cells would show
		float lined = sea_streaks * (1.0 - smoothstep(torn_m.x, torn_m.y, away));
		vec2 waver = vec2(blown.x, blown.y + (gust_noise(blown / vec2(210.0, 130.0)) - 0.5) * 60.0);
		float rows = (gust_noise(vec2(waver.x, waver.y + waver.x * 0.10) / vec2(230.0, 13.0)) + gust_noise(vec2(waver.x, waver.y - waver.x * 0.13) / vec2(170.0, 10.0) + 3.1)) * 0.5;
		rows = mix(rows, (gust_noise(vec2(waver.x, waver.y + waver.x * 0.07) / vec2(83.0, 4.6)) + gust_noise(vec2(waver.x, waver.y - waver.x * 0.09) / vec2(61.0, 3.7) + 11.7)) * 0.5, 0.5 * (1.0 - smoothstep(300.0, 900.0, away)));
		rows = mix(rows, gust_noise(waver / vec2(37.0, 2.4) + 7.3), 0.3 * (1.0 - smoothstep(80.0, 300.0, away)));
		rows = smoothstep(0.36, 0.66, rows);
		float fresh = smoothstep(0.02, 0.7, white.z);
		old = old * fresh * torn_old * mix(1.0, 0.35 + 1.1 * rows, lined);
		old = max(old, torn_rows * lined * rows * rows * (0.3 + 0.7 * smoothstep(0.0, 0.2, white.z)));
#else
		float lined = sea_streaks * (1.0 - smoothstep(250.0, 800.0, away));
		if (lined > 0.0 && old > 0.02) {
			float line = gust_noise(blown / vec2(95.0, 8.0));    // noise: a picture would show its repeat
			line = mix(line, gust_noise(blown / vec2(37.0, 2.6) + 7.3), 0.4 * (1.0 - smoothstep(80.0, 300.0, away)));
			old *= mix(1.0, 2.0 * smoothstep(0.32, 0.68, line), lined);
		}
#endif
		bool off_shore = surf.x <= max(white.y, old);
		vec2 laid = off_shore ? blown * vec2(1.0, 1.5) : at_rest;
		// Four sizes, from bubbles to whole patches. What's smaller than a pixel would speckle, so far off the small ones go even.
		float haze = smoothstep(150.0, 500.0, away);
		float broad_haze = smoothstep(1500.0, 4000.0, away);
		pattern = vec4(0.0, 0.0, 0.5, 0.5);
		if (haze < 1.0) {
			pattern.z = mix(texture(ripple_soft_tex, laid / 3.9, -0.8).a, texture(ripple_soft_tex, laid / 1.1 + 0.2, -0.8).a, 0.4);
			pattern.z = mix(pattern.z, 0.5, haze);
		}
		float clumped = texture(ripple_soft_tex, laid / 17.0 + 0.4, -0.8).a - 0.5;
		clumped = off_shore ? (clumped + texture(ripple_soft_tex, vec2(laid.y, laid.x) / 67.0 + 0.1, -0.8).a - 0.5) * 0.72 : clumped;
		pattern.w = clamp(0.5 + clumped * (1.0 - broad_haze), 0.0, 1.0);
		// the same foam on less water is denser
		float tight = clamp(crest.y, 0.55, 1.7);
		float patch_of = smoothstep(0.08, 1.0, white.y * mix(tight, 1.0, 0.4)) * 0.56;
#ifdef WATER_TORN
		lace = min(old * tight, 1.0) * mix(smoothstep(0.42, 0.95, pattern.z * 0.8 + pattern.w * 0.3), 0.30 + 0.5 * smoothstep(0.35, 0.75, pattern.w), haze) * 0.85;
#else
		lace = min(old * tight, 1.0) * mix(smoothstep(0.50, 1.0, pattern.z * 0.8 + pattern.w * 0.3), 0.3, haze) * mix(0.5, 0.75, lined);
#endif
		float crests = max(smoothstep(0.08, 0.95, white.x + (pattern.z + pattern.w - 1.0) * 0.75 * smoothstep(0.0, 0.4, white.x)), patch_of);
		crests = max(crests - 0.05 * (1.0 - haze), 0.0);    // a trace of foam would show its pattern in the sun's reflection
		cover = min(crests + surf.x * 0.85, 1.0);
		thin_white = broad_haze * float(off_shore);
#ifdef WATER_CLEAR
		// where it beats on rocks and runs out on the shore
		float beat = (1.0 - smoothstep(0.02, 0.05 + 0.4 * surf.y, deep)) * smoothstep(0.05, 0.6, surf.y);
		cover = max(cover, beat * 0.75 * (1.0 - lost));
#endif
	} else if (!is_sea) {
		// a thin line where waves run up on the shore the wind blows to
		float beat = clamp(wind_strength, 0.0, 2.0) * clamp(open_m / 250.0, 0.0, 1.5) * ripple;
		if (beat > 0.12 && deep < 0.5 && away < 400.0) {
			vec2 p = at.xz - wind_direction * TIME * 0.12;
			pattern = vec4(0.0, 0.0, texture(ripple_tex, p / 1.3).a, texture(ripple_tex, p / 7.1 + 0.4).a);
			float lap = 0.5 + 0.5 * sin(TIME * 1.1 + pattern.w * 5.0 + dot(at.xz, vec2(0.21, 0.17)));
			float wide = (0.04 + 0.2 * lap * lap) * min(beat, 1.5);
			cover = (1.0 - smoothstep(0.0, wide + 0.03, deep)) * smoothstep(0.12, 0.8, beat) * mix(0.3, 0.75, lap);
		}
	}
	cover = clamp(cover * foam_amount, 0.0, 1.0);
	vec2 froth = foam_from(cover, pattern.z, pattern.w, (is_sea ? 0.35 * smoothstep(150.0, 500.0, away) : lost) + (is_sea ? 0.16 * (1.0 - smoothstep(0.75, 1.0, cover)) : 0.0));
	froth = mix(froth, vec2(cover * 0.6, 0.3 + 0.7 * cover), thin_white);    // what a far pixel holds of a pattern
	if (lace * foam_amount > froth.x) {
		froth = vec2(min(lace * foam_amount, 1.0), 0.75);
	}
#ifdef WATER_CURL
	// The lip's own white: hardly any where it's thrown, then streaks, and soft. Once it has landed the white climbs back up it.
	float whiter = mix(0.05, 0.50, smoothstep(0.1, 1.0, sheet.y)) + sheet.z * 0.16;
	float crumbs = texture(ripple_tex, flung / vec2(0.83, 1.3) + 0.7).a;
	float beaten = smoothstep(-0.14, 0.40, streak.x * 0.6 + crumbs * 0.4 + (streak.y - 0.5) * 0.7 - 1.0 + whiter) * smoothstep(0.0, 0.25, sheet.y);
	cover = max(cover, beaten);
	froth = vec2(max(froth.x, beaten * 0.92), max(froth.y, beaten));
	pattern.zw = mix(pattern.zw, vec2(crumbs, streak.y), smoothstep(0.0, 0.2, sheet.y));
#endif
	float foam = froth.x;
	float air = smoothstep(0.1, 0.9, cover) * 0.75;    // bubbles in the water below the foam
	vec3 body = mix(deep_color, aerated, air);
	if (is_sea) {
		air = max(air * 0.8, smoothstep(0.05, 0.9, white.y * (0.2 + 1.5 * pattern.w)) * 0.7);
		air = max(air, 0.06 * sea_streaks);    // a storm beats air into all of it: slate, not black
		body = mix(deep_color, vec3(0.085, 0.20, 0.175), air);    // under a crest that broke the water stays pale and green for a while
		float wild = smoothstep(2.0, 3.0, wind_strength);
		if (wild > 0.0) {
			// Under a storm's dark sky its swells would be black on black: paler toward the crests and on the side the light comes from
			float high = smoothstep(-1.2, 1.7, up_m / max(sea_tall, 1.0));
			float side = smoothstep(0.55, 1.0, dot(n, normalize(vec3(sun.x * 1.3, 1.0, sun.z * 1.3))));
			body += vec3(0.043, 0.063, 0.066) * (wild * (0.3 + 0.7 * high) * (0.45 + 0.55 * side));
		}
	}
	ROUGHNESS = mix(min(sqrt(smooth_water * smooth_water + 1.2 * rest), 0.5), 0.6, max(foam, air * 0.4));
	// 2 % straight down, as water. Waves shade each other, so a rough surface seen low mirrors less.
	SPECULAR = 0.3 * (1.0 - (is_sea ? 0.2 : 0.45) * smoothstep(0.0, 0.12, rest) * low);
	METALLIC = 0.0;
	vec3 white_color = foam_color(froth.y, pattern.w, cover);
	white_color = mix(white_color, vec3(0.95) * (0.42 + 0.36 * pattern.z + 0.28 * pattern.w), white.x);    // nothing is whiter than a crest as it breaks
	if (is_sea && white.x + white.y > 0.02) {
		// Heaps of foam shade each other, and the wave's own sides show through, also under a sky that's equally bright all over
		float lit_side = clamp(dot(n, normalize(vec3(sun.x * 1.3, 1.0, sun.z * 1.3))), 0.0, 1.0);
		white_color *= mix(1.0, mix(0.62, 1.12, smoothstep(0.35, 0.98, lit_side)), min(white.x + white.y, 1.0));
	}
	foam = max(foam, white.x * froth.x * 1.06);
#ifdef WATER_CURL
	white_color = mix(white_color, vec3(0.74, 0.73, 0.65) * (0.62 + 0.30 * crumbs + 0.22 * streak.x), smoothstep(0.0, 0.25, sheet.y));     // its strands shade each other
#endif
#ifdef WATER_CLEAR
	// the bed, shifted by the ripples, unless that would pick up something in front of the water
	// Water turns light by a quarter of the surface's tilt. Only the broad waves count: ripples would cut thin things up.
	vec2 shift = (VIEW_MATRIX * vec4(-broad.x, 0.0, -broad.y, 0.0)).xy * vec2(PROJECTION_MATRIX[0][0], PROJECTION_MATRIX[1][1])
			* 0.5 * 0.25 * bend * min(deep, 3.0) / max(here, 0.5);
	vec2 uv = clamp(SCREEN_UV + shift, vec2(0.001), vec2(0.999));
	float shifted = bed_z(uv, INV_PROJECTION_MATRIX);
#ifdef WATER_CURL
	shifted = 0.0;
#endif
	if (shifted < here) {
		uv = SCREEN_UV;
	} else {
		through = max(shifted - here, 0.0) * away / max(here, 1e-4);
	}
	// the light came down through the water before it came back up
	through *= mix(0.06, 1.0, wet);
	vec3 left = pow(clear_per_m, vec3(min((through + through * max(abs(look.y), 0.02)) * murk * cloudy * (1.0 + 5.0 * air + (is_sea ? 3.0 * sea_streaks * (1.0 - sea_inshore(place.y)) : 0.0)), 60.0)));
	left *= mix(1.0, wet_bed, smoothstep(0.0, 0.1, deep));
	vec3 bed = textureLod(screen_tex, uv, 0.0).rgb;
	float lit = 0.7 * caustics * sun.w * smoothstep(0.02, 0.25, deep) * (1.0 - smoothstep(1.2, 4.0, deep)) * (1.0 - smoothstep(20.0, 45.0, away)) * wet;
	if (caustics_on && lit > 0.01) {
		// The waves gather the light into a moving net: the lines along which two sliding, smooth patterns add up to their
		// middle. It falls along the sun, and blurs with depth.
		vec2 on_bed = at.xz + look.xz * through + sun.xz / max(sun.y, 0.25) * 0.7 * deep + broad * deep;
		float soft = 1.5 + deep * 0.8;
		float sum = textureLod(ripple_tex, on_bed / 3.1 + vec2(TIME * 0.027, TIME * 0.013), soft).b
				+ textureLod(ripple_tex, on_bed.yx / 2.3 + vec2(-TIME * 0.019, TIME * 0.025), soft).b;
		float net = 1.0 - min(abs(sum - 1.0) * 4.5, 1.0);
		bed *= 1.0 + lit * (1.9 * net * net * net - 0.35);
	}
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float mirror = (0.02 + 0.98 * pow(1.0 - facing, 5.0));
	ALBEDO = mix(body * (1.0 - left), white_color, foam);
	// The bed as drawn already has the haze of its distance. Far away that would be laid on twice, so there the
	// bed shows through by plain blending instead, without the shift, which is too small to see anyway.
	float blended = smoothstep(60.0, 180.0, away);
	float solid = 1.0 - dot(left, vec3(0.333)) * (1.0 - mirror) * (1.0 - foam);
	EMISSION = bed * left * (1.0 - mirror) * (1.0 - foam) * (1.0 - blended);
	if (is_sea && away < 600.0) {
		// the sun through a crest, seen from the side it's not on: where it's thin, so just before it breaks
		vec2 ahead = normalize(look.xz + 1e-5);
		float against = max(dot(ahead, normalize(sun.xz + 1e-5)), 0.0);
		float thin = smoothstep(0.1, 1.6, up_m / max(sea_tall, 1.0)) * (0.25 + 0.75 * smoothstep(0.0, 0.3, dot(slope, ahead)));
		thin = thin * 0.5 + crest.x * crest.x * smoothstep(0.0, 0.8, up_m / max(sea_tall, 1.0)) * 0.9 * mix(0.2, 1.0, low);
		EMISSION += vec3(0.011, 0.047, 0.038) * thin * (land_light * sun.w * (0.2 + 0.8 * against * against * against) + 1.6 * land_haze.rgb) * (1.0 - foam) * (1.0 - mirror);
	}
	if (trace_on && foam < 0.9 && !from_below) {
		// A wave's far side would mirror downward, into the bed. Such light meets the next wave and goes up after all.
		vec3 way_up = (INV_VIEW_MATRIX * vec4(reflect(-VIEW, NORMAL), 0.0)).xyz;
		way_up = normalize(vec3(way_up.x, max(abs(way_up.y), 0.015), way_up.z));
		vec3 way = (VIEW_MATRIX * vec4(way_up, 0.0)).xyz;
		float grain = fract(52.9829189 * fract(dot(floor(FRAGCOORD.xy), vec2(0.06711056, 0.00583715))));
		float blur = ROUGHNESS * 8.0;
		// out at sea there's nothing within the trace's reach, and further out no land to look for
		// and looking steeply down water mirrors so little (2 to 4 %) that what stands there needn't be searched for
		vec4 hit = vec4(0.0);
#ifndef WATER_CURL
		float worth = smoothstep(0.025, 0.045, mirror);
		// a gale's sea mirrors everything smeared out: a coarser search gives the same, and far off none is needed
		bool torn = is_sea && wind_strength > 1.5;
		int steps = torn ? max(trace_steps / 2, 4) : trace_steps;
		float worth_it = torn ? 1.0 - smoothstep(60.0, 120.0, away) : 1.0;
		if (worth > 0.0 && worth_it > 0.0 && (!is_sea || place.y < 8.0)) {
			hit = trace(VERTEX, way, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, grain, blur, steps);
			hit.a *= worth * worth_it;
		}
#ifdef WATER_DULL
		bool look_far = !torn;    // a gale's sea under a dark sky mirrors one even grey, whatever it looks for
#else
		const bool look_far = true;
#endif
		if (hit.a < 0.99 && far_tries > 0 && worth > 0.0 && look_far) {
			// in rough water an outline is spread over many small waves, not cut out
			vec4 far = far_mirror(VERTEX, way, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, blur + min(rest * 110.0 + 1.8 * wind_strength * ripple, 3.8), VIEWPORT_SIZE, torn ? min(far_tries, 1) : far_tries);
			far.a *= worth;
			float all = hit.a + far.a * (1.0 - hit.a);
			hit = vec4(mix(far.rgb, hit.rgb, hit.a / max(all, 1e-4)), all);
		}
		if (hit.a < 0.99 && worth > 0.0 && (!is_sea || place.y < 31.0)) {
			vec4 land = land_mirror(at, way_up, torn ? min(land_looks, 5) : land_looks);
			land.a *= worth;
			float all = hit.a + land.a * (1.0 - hit.a);
			hit = vec4(mix(land.rgb, hit.rgb, hit.a / max(all, 1e-4)), all);
		}
#else
		// The screen shows the bed where the sea is. The lip's underside mirrors the dark water below it.
		vec3 turned = (INV_VIEW_MATRIX * vec4(reflect(-VIEW, NORMAL), 0.0)).xyz;
		hit = vec4(body * (0.5 * land_light + 2.0 * land_haze.rgb), smoothstep(0.1, -0.25, turned.y));
#endif
		RADIANCE = hit;
	}
	ALPHA = smoothstep(0.0, max(soft_edge_m, 1e-4), deep) * COLOR.r * mix(1.0, solid, blended) * mix(0.65, 1.0, wet);
#ifdef WATER_CURL
	// it tears into tongues toward its edge, holes open in it, and what's left are crumbs
	float torn = texture(ripple_tex, flung / vec2(5.9, 15.0) + 0.5).b * 0.42 + streak.x * 0.33 + texture(ripple_tex, flung / vec2(0.8, 1.5) + 0.2).a * 0.25;
	ALPHA *= sheet.w * (1.0 - smoothstep(-0.08, 0.14, sheet.y - min(mix(0.25, 1.30, torn) + 0.2 * sheet.z, 0.84)));
	EMISSION += vec3(0.02, 0.085, 0.07) * (sheet.x * (0.1 + 0.6 * sheet.y) * (0.5 + 0.8 * streak.x) * (1.0 - foam)) * (0.5 * land_light + 2.0 * land_haze.rgb);
#endif
	if (from_below) {
		// Steeply up one sees out, through a round window 97 degrees wide. Past its rim the surface mirrors what's under it. The water
		// up to here is laid over by water_under_dim and water_under_haze.
		float steep = clamp(dot(look, n), 0.0, 1.0);
		float window = 1.0 - smoothstep(0.80, 1.0, 1.77 * (1.0 - steep * steep));
		vec2 out_at = SCREEN_UV + (VIEW_MATRIX * vec4(slope.x, 0.0, slope.y, 0.0)).xy * vec2(PROJECTION_MATRIX[0][0], PROJECTION_MATRIX[1][1]) * 0.5 * 0.4 * bend;
		vec3 above = textureLod(screen_tex, clamp(out_at, vec2(0.002), vec2(0.998)), 1.0).rgb;
		vec3 murky = deep_color * 4.0 * (land_light * max(sun.y, 0.0) * 0.6 + land_haze.rgb);
		if (window < 0.99 && trace_on) {
			vec3 down = (VIEW_MATRIX * vec4(reflect(look, -n), 0.0)).xyz;
			vec4 hit = trace(VERTEX, down, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, 0.5, 2.0, trace_steps);
			murky = mix(murky, hit.rgb, hit.a * 0.8);
		}
		ALBEDO = vec3(0.0);
		SPECULAR = 0.0;
		ROUGHNESS = 1.0;
		RADIANCE = vec4(0.0, 0.0, 0.0, 1.0);
		EMISSION = mix(mix(murky, above, window * 0.96), murky * 1.5 + above * 0.25, foam * 0.7);
		ALPHA = COLOR.r;
	}
#else
	ALBEDO = mix(body, white_color, foam);
#ifdef WATER_OWN
	vec3 own_color = ALBEDO;
	vec3 own_light = vec3(0.0);
	vec4 own_mirror = vec4(0.0);
	float own_rough = ROUGHNESS;
	water_own(at, at_rest, up_m, place, look, n_lean, slope, rest, away, sea_beat, own_color, own_light, own_mirror, own_rough);
	ALBEDO = own_color;
	EMISSION = own_light;
	RADIANCE = own_mirror;
	ROUGHNESS = own_rough;
#endif
#endif
}
