// How spray looks, for sea_spray.gdshader and, with SPRAY_CURL, sea_curl_spray.gdshader.
//
// Spray off the open sea's crests (SeaSpray): handfuls of drops drawn out along their way, and mist. Each bit of mist is only a soft window on one
// field of wind-torn streaks that all of them share, so that they run together into veils and none shows its own outline.
uniform sampler2D ripple_tex : hint_default_black, repeat_enable, filter_linear_mipmap;
uniform vec3 land_light = vec3(1.0);    // the sun's colour times its strength, and the haze's colour: as in water_body.gdshaderinc
uniform vec4 land_haze = vec4(0.0);
varying vec4 about;     // CUSTOM of sea_spray_move.gdshader
varying float thick;
varying vec3 lit;
varying vec3 at;        // mist: in the world
uniform vec2 sea_way = vec2(1.0, 0.0);
uniform float larger = 1.0;         // times as large: SeaBursts' is torn water, not drops off a crest
#ifdef SPRAY_CURL
uniform vec4 curl_at = vec4(0.0);   // as in sea_waves.gdshaderinc
uniform float sea_level = 0.0;
const float NEARER = 0.25;          // it has to hide where the lip lands close up too
#else
const float NEARER = 1.0;           // how near the eye mist may come before it thins
#endif
uniform float blow = 20.0;          // as in sea_spray_move.gdshader

const float SHOWN = 0.85;           // only so much of a piece is drawn: there's next to nothing at its rim

void vertex() {
	about = INSTANCE_CUSTOM;
	bool mist = about.z > 0.5;
	float age = clamp(about.x, 0.0, 1.0);
	vec3 speed = (VIEW_MATRIX * vec4(COLOR.rgb, 0.0)).xyz;
	vec4 middle = VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0);
	float size = mist ? mix(1.6, 5.0, sqrt(age)) * (0.7 + 0.6 * about.w) : mix(0.7, 2.6, age) * (0.6 + 0.8 * about.w);
	size *= larger;
	vec2 way = speed.xy + vec2(1e-3, 0.0);
	float drawn_out = mist ? 1.5 + 2.6 * min(length(way) / blow, 1.0) : 1.0 + min(length(way) * 0.12, larger > 1.0 ? 0.8 : 1.8);
#ifdef SPRAY_CURL
	drawn_out = mist ? 1.15 : drawn_out;      // thrown up more than blown along
#endif
	way = normalize(way);
	vec2 p = (VERTEX.x * drawn_out * way + VERTEX.y * vec2(-way.y, way.x)) * size;
	p *= SHOWN;
	MODELVIEW_MATRIX = mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), middle);
	// close to the eye each would cover half the picture, which shows as a flat sheet and costs a lot
	float near = smoothstep(mist ? 16.0 * NEARER : 5.0, mist ? 75.0 * NEARER : 26.0, -middle.z);
	thick = COLOR.a * smoothstep(0.0, mist ? 0.25 : 0.06, age) * (1.0 - smoothstep(mist ? 0.3 : 0.45, 1.0, age)) * near;
	thick = max(thick - 0.07, 0.0) * 1.07;    // the last of it would be the largest pieces, and too thin to see
	VERTEX = about.x < 1.0 && thick > 0.005 ? vec3(p * mix(0.35, 1.0, near), 0.0) : vec3(0.0);
	at = (INV_VIEW_MATRIX * vec4(middle.xyz + VERTEX, 1.0)).xyz;
	lit = vec3(0.88, 0.90, 0.90) * (mist ? 0.92 : mix(0.62, 0.42, clamp(larger - 1.0, 0.0, 1.0)) + 0.40 * about.w) * (land_light * 0.42 + land_haze.rgb * 0.95);
	lit = mix(land_haze.rgb, lit, exp(-length(middle.xyz) * land_haze.a));
}

void fragment() {
	vec2 q = (UV * 2.0 - 1.0) * SHOWN;
	float puff = 1.0 - smoothstep(0.1, 1.0, length(q));
#ifdef SPRAY_CURL
	float shade = 1.0;
	if (about.z > 0.5) {
		// Torn by one field for all pieces again, so that where they lie over each other the holes stay holes. It's laid out along the crest and upward,
		// which is how it's mostly seen, rises with the spray and leans with the wind.
		float over = at.y - sea_level - (about.z - 11.0);      // metres over the water under it (sea_curl_drops.gdshader)
		vec2 off = at.xz - curl_at.xy;
		vec2 p = vec2(dot(off, curl_at.zw) + 0.15 * dot(off, vec2(-curl_at.w, curl_at.z)) + 0.45 * (at.y - sea_level), at.y - 2.2 * TIME);
		p.x += (texture(ripple_tex, p / vec2(7.0, 9.0)).b - 0.5) * 1.6;
		float veils = texture(ripple_tex, p / vec2(5.3, 10.0) + 0.37).b;
		float wisps = texture(ripple_tex, p / vec2(2.6, 5.9)).a;
		float grains = texture(ripple_tex, p / vec2(1.1, 1.9) + 0.6).a;
		float torn = veils * 0.56 + wisps * 0.32 + grains * 0.12;
		float soft = max(1.0 - dot(q, q), 0.0);
		// dense where the lip lands, wisps above
		float cut = 0.34 + 0.085 * clamp(over, 0.0, 5.0) + 0.12 * clamp(about.x, 0.0, 1.0);
		ALPHA = soft * smoothstep(cut, cut + 0.36, torn) * smoothstep(0.0, 0.9, over + (wisps - 0.5) * 0.8) * 0.36 * min(thick, 1.2);
		shade = mix(0.74, 1.22, smoothstep(cut, cut + 0.40, torn));
	} else {
#else
	if (about.z > 0.5) {
		// the streaks go with the wind, a little slower than the mist, so they tear as it passes
		vec2 p = vec2(dot(at.xz, sea_way) - blow * 0.6 * TIME, dot(at.xz, vec2(-sea_way.y, sea_way.x)) + at.y * 1.3);
		float torn = texture(ripple_tex, p / vec2(83.0, 41.0)).b * 0.6 + texture(ripple_tex, p / vec2(29.0, 9.0) + 0.37).b * 0.4;
		float soft = max(1.0 - dot(q, q), 0.0);
		ALPHA = soft * soft * smoothstep(0.0, 0.42, torn - mix(0.28, 0.52, clamp(about.x, 0.0, 1.0))) * 0.15 * thick;    // it thins from its holes
	} else {
#endif
		// drops: the foam pattern's brightest specks, the fewer the longer they fly
		vec2 on = UV * vec2(1.5, 1.9) + vec2(about.w * 13.0, about.w * 29.0);
		float specks = texture(ripple_tex, on).a * texture(ripple_tex, on.yx * 1.7 + 0.3).a;    // two webs across each other leave dots
		float clump = texture(ripple_tex, UV * 0.21 + about.w * 17.0).b;
		float cut = mix(0.12, 0.62, clamp(about.x, 0.0, 1.0)) + (1.0 - puff) * 0.3;
		ALPHA = smoothstep(cut, cut + 0.35, specks * 0.8 + clump * 0.3) * smoothstep(0.0, 0.4, puff) * 0.6 * thick;
	}
	if (ALPHA < 0.002) {
		discard;      // most of a piece is holes, and blending nothing costs as much as blending something
	}
#ifdef SPRAY_CURL
	ALBEDO = lit * shade;
#else
	ALBEDO = lit;
#endif
}
