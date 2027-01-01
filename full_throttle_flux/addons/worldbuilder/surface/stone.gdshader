shader_type spatial;
// Stones, boulders and driftwood: a layer of a recipe's packed ground set (LayerTextures) laid on from three sides, so a boulder is of the
// same rock as the ground it lies on, with no texture of its own. Water wets it (wet.gdshaderinc). The foot can also be wet for good (wet_to_m
// over the thing's own origin), for what stands in water or at its edge.

uniform sampler2DArray albedo_height : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_rough_ao : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float slot = 0.0;
uniform float tile_m = 3.0;
uniform vec3 tint : source_color = vec3(1.0);
uniform float grey : hint_range(0.0, 1.0) = 0.0;   // how far its colours go to plain grey
uniform float relief : hint_range(0.0, 2.0) = 1.0;
uniform vec3 stretch = vec3(1.0);                  // the texture along the thing's own axes: grain along z has a small z
uniform float wet_to_m = -10.0;                    // wet below this, metres over the origin at scale 1
uniform float wet_fade_m = 0.15;

#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"
#include "res://addons/worldbuilder/surface/wet.gdshaderinc"

varying vec3 at;
varying vec3 place;
varying vec3 facing;
varying float stone_seed;
varying vec3 own_normal;      // these two for light(), in the view
varying float polish;

void vertex() {
	float size = length(MODEL_MATRIX[1].xyz);
	place = VERTEX * size;
	facing = NORMAL;
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	stone_seed = fract(dot(MODEL_MATRIX[3].xz, vec2(0.137, 0.731)));
}

void fragment() {
	vec3 n = normalize(facing);
	vec3 b = pow(abs(n), vec3(5.0));
	b /= b.x + b.y + b.z;
	vec3 p = place * stretch / tile_m + stone_seed * vec3(3.1, 7.7, 5.3);
	vec4 ax = texture(albedo_height, vec3(p.zy, slot));
	vec4 ay = texture(albedo_height, vec3(p.xz, slot));
	vec4 az = texture(albedo_height, vec3(p.xy, slot));
	vec4 mx = texture(normal_rough_ao, vec3(p.zy, slot));
	vec4 my = texture(normal_rough_ao, vec3(p.xz, slot));
	vec4 mz = texture(normal_rough_ao, vec3(p.xy, slot));
	vec3 c = ax.rgb * b.x + ay.rgb * b.y + az.rgb * b.z;
	vec2 ra = mx.zw * b.x + my.zw * b.y + mz.zw * b.z;
	vec2 tx = (mx.xy * 2.0 - 1.0) * relief;
	vec2 ty = (my.xy * 2.0 - 1.0) * relief;
	vec2 tz = (mz.xy * 2.0 - 1.0) * relief;
	vec3 bent = normalize(vec3(0.0, tx.y, tx.x) * b.x + vec3(ty.x, 0.0, ty.y) * b.y + vec3(tz.x, tz.y, 0.0) * b.z + n);
	c = mix(c, vec3(dot(c, vec3(0.3, 0.5, 0.2))), grey) * tint * mix(0.8, 1.2, fract(stone_seed * 17.3));
	float size_up = place.y + (ay.a - 0.5) * 0.06;
	float wet = 1.0 - smoothstep(wet_to_m, wet_to_m + wet_fade_m, size_up);
	float rough = max(ra.x, 0.6);
	float shine = 0.25;
	float proud = ax.a * b.x + ay.a * b.y + az.a * b.z;
	vec2 now = wet_at(at, proud, 0.0, CAMERA_POSITION_WORLD);
	now = vec2(max(now.x, wet), max(now.y, wet * 0.6));
	wet_look(now * vec2(0.8, 1.0), proud, 0.0, c, rough, shine);     // dense rock darkens less than pebbles
	ALBEDO = c;
	ROUGHNESS = rough;
	SPECULAR = shine;
	polish = shine;
	AO = ra.y;
	AO_LIGHT_AFFECT = 0.3;
	vec3 in_world = normalize((MODEL_MATRIX * vec4(bent, 0.0)).xyz);
	if (!FRONT_FACING) {
		in_world = -in_world;
	}
	own_normal = normalize((VIEW_MATRIX * vec4(in_world, 0.0)).xyz);
	// The sky's light also comes up from the ground round it, which nothing else here knows: without that its sides are lit by the sky's
	// dark lower half only, and it looks like a hole. So for that light it faces up a little more than it does.
	vec3 lit_from = normalize(in_world + vec3(0.0, 0.75 * smoothstep(-0.9, 0.2, in_world.y), 0.0));
	NORMAL = normalize((VIEW_MATRIX * vec4(lit_from, 0.0)).xyz);
	EMISSION = 0.35 * wet_sheen(now, proud, in_world, normalize(CAMERA_POSITION_WORLD - at));
}

const float BACK = 0.6;    // more than rock throws back: it stands in for the sky's light on that ground too, which is missing as well

// The engine's own way (Burley's rough diffuse left out), plus what the ground round a stone throws back onto its sides.
void light() {
	float toward = max(dot(own_normal, LIGHT), 0.0);
	DIFFUSE_LIGHT += toward * ATTENUATION * LIGHT_COLOR / PI;
	vec3 up = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	if (LIGHT_IS_DIRECTIONAL) {
		float aside = 0.5 - 0.5 * dot(own_normal, up);
		DIFFUSE_LIGHT += BACK * aside * max(dot(up, LIGHT), 0.0) * mix(0.35, 1.0, ATTENUATION) * LIGHT_COLOR / PI;
	}
	vec3 between = normalize(VIEW + LIGHT);
	float a = ROUGHNESS * ROUGHNESS;
	float nh = max(dot(own_normal, between), 0.0);
	float nv = max(dot(own_normal, VIEW), 1e-3);
	float d = nh * nh * (a * a - 1.0) + 1.0;
	float spread = a * a / (PI * d * d);
	float shade = 0.5 / max(mix(2.0 * toward * nv, toward + nv, a), 1e-3);
	float mirrors = 0.16 * polish * polish + (1.0 - 0.16 * polish * polish) * pow(1.0 - max(dot(between, LIGHT), 0.0), 5.0);
	SPECULAR_LIGHT += spread * shade * mirrors * toward * ATTENUATION * SPECULAR_AMOUNT * LIGHT_COLOR;
}
