// What every look of The Drop's trees shares: snow, wind, and the change from one distance version to the next.
// Used by td_forest_tree (the meshes), td_forest_far (the flat picture) and td_forest_shadow.

global uniform float env_frost;    // the weather's cold, 0..1 (EnvironmentState)
global uniform vec4 env_wind;      // xy where the wind blows to (world x, z), z metres a second

// --- snow ---------------------------------------------------------------------------------------------------------
// Each texel holds the amount at which it turns white (tools/the_drop/trees/make_trees.py). The amount wanted here is
// snow_amount + INSTANCE_CUSTOM.x (each tree's own, for the forest) + a little for the weather's frost.
// 0 bare, 0.3 a dusting, 0.55 the level's normal, 0.8 heavily loaded.
uniform float snow_amount : hint_range(0.0, 1.0) = 0.55;
uniform float snow_from_frost : hint_range(0.0, 1.0) = 0.12;
uniform vec3 snow_color : source_color = vec3(0.86, 0.89, 0.93);   // the weather's own snow colour (env_surface.gdshaderinc)

float td_snow_wanted(float own) {
	return clamp(snow_amount + own + snow_from_frost * env_frost, 0.0, 1.0);
}

// How wide the step from green to white is (the meshes' snow: the flat picture reads its white from a map of its own). A small
// mip holds the middle of many thresholds, so there the step widens to `spread`: the texel turns as white as the part of it that
// would be, not all or nothing. Measured on the boughs' atlas: 0.45.
float td_soft(float mip, float spread) {
	return mix(0.10, spread, clamp(mip / 2.5, 0.0, 1.0));
}

// threshold: the texel's. open: how open to the sky it is, 0 for an underside.
float td_snow(float threshold, float open, float wanted, float soft) {
	float at = 1.0 - (1.0 - threshold) * open;
	float t = clamp((wanted - at) / (2.0 * soft) + 0.5, 0.0, 1.0);
	// the shade between the clumps, which lies on their snow too, is lost in the small mips: made up for here
	return t * step(0.001, open) * mix(1.0, 0.68, smoothstep(0.10, 0.30, soft));
}

// --- distance versions --------------------------------------------------------------------------------------------
// Each version is its own mesh. Every tree changes by its own distance, a hash of where it stands moving it up to half
// `lod_spread` either way, so no ring of trees changes at once. Over `lod_cross` metres the new version grows in while the
// old one is whole, then the old one thins out: never less than one whole tree. x of each: metres, 0 for no end there.
uniform float lod_from = 0.0;
uniform float lod_to = 0.0;
uniform float lod_cross = 26.0;
uniform float lod_spread = 24.0;

float td_hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

// How much of this version a tree standing at `origin` shows, 0..1. A tree planted smaller changes nearer by as much (down to half), so
// every tree changes at the same size in the picture.
float td_share(vec3 origin, vec3 eye, float size) {
	float d = distance(origin, eye) / clamp(size, 0.5, 1.0) + (td_hash(floor(origin.xz * 8.0)) - 0.5) * lod_spread;
	float come = lod_from > 0.0 ? clamp((d - lod_from) / lod_cross + 0.5, 0.0, 1.0) : 1.0;
	float go = lod_to > 0.0 ? 1.0 - clamp((d - lod_to) / lod_cross + 0.5, 0.0, 1.0) : 1.0;
	return clamp(min(come, go) / 0.6, 0.0, 1.0);
}

// What the coverage is multiplied by as a version comes or goes: it is eaten from its thin edges, card by card.
float td_thin(float share, float seed) {
	return smoothstep(seed * 0.5, seed * 0.5 + 0.5, share);
}

// --- wind ---------------------------------------------------------------------------------------------------------
// Two sines a vertex: the whole tree leans and sways, most at the top, and boughs bob, most at their tips.
// Follows the weather's wind. wind_amount 0 turns it off (the two far versions have it at 0: there it is under a pixel).
uniform float wind_amount : hint_range(0.0, 4.0) = 1.0;
uniform float tree_height = 25.0;

vec3 td_wind(vec3 v, float tip, float seed, mat4 model, float time) {
	float w = env_wind.z * wind_amount;
	if (w <= 0.0) {
		return v;
	}
	float own = td_hash(floor(model[3].xz * 8.0)) * 6.2832;
	float h = clamp(v.y / tree_height, 0.0, 1.0);
	float sway = 0.6 + 0.4 * sin(time * 0.9 + own) + 0.2 * sin(time * 2.1 + own * 1.7);
	vec2 dir = normalize((transpose(mat3(model)) * vec3(env_wind.x, 0.0, env_wind.y)).xz + vec2(1e-5));
	v.xz += dir * (h * h * sway * w * tree_height * 0.0009);
	v.y += tip * w * 0.008 * sin(time * 1.9 + seed * 6.2832 + own);
	return v;
}
