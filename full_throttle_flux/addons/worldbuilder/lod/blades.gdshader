// Grass blades for the detail ring (a detail kind with the blade_patch generator, AssetBuilder):
// each instance is a patch of blades whose vertices carry blade data; this shapes every blade, after
// Ghost of Tsushima's procedural grass (GDC 2021): a curved, tapering blade per few numbers.
//
// - Blade: a quadratic Bezier from the root up and over toward its lean direction, width tapering to
//   the tip. Height from height_lo..height_hi (the blade's own share) times its clump's height; lean
//   and bend from the blade's randoms, lean leaning partly away from the clump's middle.
// - Clumps: world-space Voronoi cells (clump_m) shared by neighbouring patches, each with its own
//   height, hue and brightness, so the meadow reads in patches, not per instance.
// - Colour: the kind's colour, shifted per clump and per blade (variation), a share of blades dry
//   (dry_share, dry_color), the root darker and taking the ground's colour (root_ground, sampled from
//   the map's far colour texture at the root), the tip lighter (tip_bright).
// - Shading: the normal comes from the curve, rounded across the blade's width so it reads as a
//   cylinder, and leans toward up (normal_up; more with distance), so the meadow shades as a surface,
//   not as noise. Light through the blades from behind (translucency).
// - Distance (detail_falloff.gdshaderinc): as a patch's threshold passes the falloff it sinks (its
//   blades get shorter, not the whole patch smaller), and where the falloff has thinned the patches the
//   survivors' blades are wider (1 / sqrt(density left), at most max_widen), so the ground stays
//   covered (Outerra, AMD's procedural grass). Patches grow far_scale apart as before.
// - Wind (the weather from Wind.apply, wind_bend_m the tip push at strength 1 for sway 1): gust fronts
//   from the shared field (gusts.gdshaderinc) push the tips over, and each patch and blade sways on
//   its own phase within that. Where a gust is, the grass is lighter (gust_shade, wave_shade), as bent
//   blades show their sides; the terrain under the grass takes the same shade, so the waves carry on
//   past where the blades end.
//
// - Transitions: custom data x is the density where the patch stands, as a share of the kind's
//   largest (DetailCells). Thin ground takes PATCH_BOOST times more patches than full ground would at
//   that density, and each keeps share / that of its blades (by each blade's own random), so edges
//   thin out blade by blade instead of in round tufts; blades also get shorter there (edge_height at
//   no grass, full height from edge_share up).
//
// Instance custom data: x the density share, y sway amount, z falloff threshold, w brightness
// (1 +- the kind's tint). The sway phase comes from the patch's position.
shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;
#include "res://addons/worldbuilder/lod/detail_falloff.gdshaderinc"
#include "res://addons/worldbuilder/lod/clumps.gdshaderinc"
#include "res://addons/worldbuilder/lod/gusts.gdshaderinc"

uniform vec3 albedo : source_color = vec3(0.3, 0.44, 0.17);
uniform float height_m = 0.5;          // the mesh's nominal height (for the detail ring's bounds)
uniform float height_lo = 0.25;        // a blade's height range at scale 1, before its clump
uniform float height_hi = 0.5;
uniform float width_m = 0.012;         // at the root
uniform float lean = 0.35;             // 0 upright .. 1 the tip over by its height
uniform float bend = 0.5;              // 0 straight .. 1 strongly curved
uniform float patch_boost = 2.5;       // DetailCells.PATCH_BOOST
uniform float edge_height = 0.45;      // blade height where the density share is 0 ...
uniform float edge_share = 0.6;        // ... full from this share up
uniform float max_widen = 2.5;
uniform float min_angle = 0.0012;      // a blade's root is at least this wide in radians: one pixel (DetailRing sets it)
uniform float clump_m = 1.2;           // Voronoi clump size
uniform vec2 clump_height = vec2(0.6, 1.25);
uniform float clump_lean = 0.4;        // share of the lean pointing away from the clump's middle
uniform float variation = 0.35;        // hue/brightness spread per clump and blade
uniform vec3 dry_color : source_color = vec3(0.62, 0.55, 0.3);
uniform float dry_share = 0.12;
uniform float tip_bright = 1.25;
uniform float root_dark = 0.55;
uniform float root_ground = 0.6;       // how much the root takes the ground's colour
uniform sampler2D ground_color : source_color, filter_linear_mipmap, repeat_disable;
uniform bool has_ground = false;
uniform vec3 ground_texel = vec3(0.0, 0.0, 2.0);   // the map's corner (x, z), metres per texel
uniform float ground_texels = 1.0;
uniform float normal_up = 0.35;
uniform float translucency = 0.45;
uniform float roughness = 0.65;
uniform float specular = 0.3;
uniform vec2 wind_direction = vec2(1.0, 0.0);
uniform float wind_strength = 0.4;
uniform float wind_bend_m = 0.35;
uniform float gust = 0.6;
uniform float gust_size_m = 14.0;
uniform float gust_speed_mps = 6.0;
uniform float sway_hz = 0.9;
uniform float wave_shade = 0.3;

const float SINK_FROM = 0.4;   // DetailCells.SINK_FROM
// (clean foliage 4) the demo's F1 view: blades coloured by the share the distance keeps
uniform bool debug_curve = false;

varying float along;
varying vec3 blade_color;
varying vec3 root_color;
varying float far_t;
varying float end_t;   // (clean foliage 4) 0 .. 1 over the sink: the blades become the ground they sink into
varying vec3 canopy_color;
varying float gust_v;
varying float debug_c;   // the falloff's share here

void vertex() {
	vec3 root = vec3(VERTEX.x, 0.0, VERTEX.z);
	float t = UV.y;
	float across = UV.x;
	along = t;
	vec3 world_root = (MODEL_MATRIX * vec4(root, 1.0)).xyz;
	vec3 origin = MODEL_MATRIX[3].xyz;
	float d = distance(origin.xz, CAMERA_POSITION_WORLD.xz);
	far_t = smoothstep(max_m * reach * 0.25, max_m * reach * 0.8, d);
	float wind_reach = curve > 0.5 ? reach : 1.0;   // (clean foliage 4) the sway fades with the reach too
	end_t = curve > 0.5 ? smoothstep(max_m * reach * (1.0 - SINK_FROM), max_m * reach, d) : 0.0;
	float show = detail_show(d, INSTANCE_CUSTOM.z) * fade;
	debug_c = limit(d) * density;

	float share = INSTANCE_CUSTOM.x;
	float keep = share / max(min(1.0, share * patch_boost), 1e-3);
	bool dropped = fract(UV2.y * 13.7 + COLOR.a * 5.31 + COLOR.r * 2.17) >= keep;
	if (dropped || show <= 0.0) {
		VERTEX = root;   // no width: nothing is drawn, so don't work out the rest
	} else {
		// clump
		vec4 cl = clump_of(world_root.xz / clump_m);
		vec2 cr = clump_randoms(cl.xy);
		float ch = cr.x;
		float ch2 = cr.y;
		float clump_h = mix(clump_height.x, clump_height.y, ch);
		vec3 away = normalize(vec3(-cl.z, 0.0, -cl.w) + vec3(1e-4));   // from the clump's middle out
		away = normalize((transpose(mat3(MODEL_MATRIX)) * away) + vec3(1e-4));

		// blade
		float facing = UV2.x * 6.2832;
		vec3 wide = vec3(cos(facing), 0.0, sin(facing));             // across the blade
		vec3 forward = vec3(-wide.z, 0.0, wide.x) * (COLOR.a < 0.5 ? -1.0 : 1.0);
		vec3 lean_dir = normalize(mix(forward, vec3(away.x, 0.0, away.z), clump_lean) + vec3(1e-4));
		float h = mix(height_lo, height_hi, COLOR.r) * clump_h * mix(edge_height, 1.0, smoothstep(0.0, edge_share, share)) * show;
		// (clean foliage 4) every blade sinks into the ground over the outer SINK_FROM of the reach, not only the
		// instances the falloff's last fifth takes
		h *= curve > 0.5 ? 1.0 - smoothstep(max_m * reach * (1.0 - SINK_FROM), max_m * reach, d) : 1.0;
		float tip_over = lean * (0.3 + 0.7 * COLOR.g) * h;
		vec3 p2 = vec3(0.0, h * (1.0 - 0.45 * lean * COLOR.g), 0.0) + lean_dir * tip_over;
		vec3 p1 = vec3(0.0, h * mix(0.75, 0.45, bend * COLOR.b), 0.0) + lean_dir * tip_over * mix(0.1, 0.5, bend * COLOR.b);

		// wind: gust fronts push the tip and middle over; each patch and blade sways on its own phase
		float g = gust_field(world_root.xz, wind_direction, TIME, wind_strength, gust_size_m, gust_speed_mps);
		gust_v = g;
		float sway = INSTANCE_CUSTOM.y;
		if (sway > 0.0 && wind_strength > 0.0 && h > 0.0) {
			float phase = fract(sin(dot(origin.xz, vec2(12.9898, 78.233))) * 43758.5453);
			float hz = sway_hz * mix(0.8, 1.5, clamp(wind_strength * 0.5, 0.0, 1.0));
			float wave = sin(6.2832 * (TIME * hz + phase + 0.15 * COLOR.a + 0.3 * UV2.y));
			float amount = wind_bend_m * wind_strength * sway * ((1.0 - gust) + gust * 1.6 * g) * (0.8 + 0.2 * wave)
					* (1.0 - smoothstep(max_m * wind_reach * 0.4, max_m * wind_reach * 0.8, d));
			// a push in object space, at most about the blade's height; the tip drops as it bends over
			vec3 push = transpose(mat3(MODEL_MATRIX)) * vec3(wind_direction.x, 0.0, wind_direction.y);
			float reach_m = min(amount * (h / max(height_hi, 0.01)), h * 1.1);
			push = normalize(vec3(push.x, 0.0, push.z) + vec3(1e-4)) * reach_m;
			float drop = min(0.5 * reach_m * reach_m / max(h, 0.01), p2.y * 0.75);
			p2 += push - vec3(0.0, drop, 0.0);
			p1 += push * 0.4 - vec3(0.0, drop * 0.3, 0.0);
		}

		// Bezier point and tangent
		float s = 1.0 - t;
		vec3 c = 2.0 * s * t * p1 + t * t * p2;
		vec3 tangent = normalize(2.0 * s * (p1) + 2.0 * t * (p2 - p1) + vec3(0.0, 1e-4, 0.0));
		float widen = clamp(inversesqrt(max(limit(d) * density, 0.04)), 1.0, max_widen);
		// Anti-aliasing: a blade thinner than a pixel flickers under MSAA, so the root is kept at least
		// min_pixels wide on screen (Ghost of Tsushima widens blades in view space the same way). The width
		// is in object units: divide out the instance's scale. (DetailRing hands in one pixel's angle from the
		// camera; reading the pixel size from the projection here gave metre-wide blades.)
		float view_d = distance(world_root, CAMERA_POSITION_WORLD);
		float inst_scale = max(length(MODEL_MATRIX[0].xyz), 1e-3);
		float w = max(width_m * widen, view_d * min_angle / inst_scale) * pow(1.0 - t, 0.8);
		vec3 offset = c + wide * across * w * 0.5;
		VERTEX = root * detail_scale(d) + offset;

		// normal: across the curve, rounded across the width, leaning up
		vec3 n = normalize(cross(wide, tangent));
		n = normalize(n + wide * sign(across) * 0.6);
		NORMAL = normalize(mix(n, vec3(0.0, 1.0, 0.0), clamp(normal_up + far_t * 0.4 + end_t, 0.0, 1.0)));

		// colour: clump and blade variation, dry blades, tip and root
		vec3 col = albedo * INSTANCE_CUSTOM.w;
		col = clump_tint(col, cr, variation);
		col = clump_hue_shift(col, (UV2.y - 0.5) * variation * 0.25) * (1.0 + (UV2.y - 0.5) * variation * 0.3);
		col = mix(col, dry_color, step(1.0 - dry_share, fract(UV2.y * 7.31 + ch2 * 3.7)) * 0.85);
		blade_color = col;
		// what the terrain shows under the kind at this spot (its tint colour with the same clump), for
		// the far blades to meet: DetailCells sets the terrain's tint to the kind's colour x 0.9
		canopy_color = clump_tint(albedo * 0.9, cr, variation);
		vec3 ground = albedo * root_dark;
		if (has_ground) {
			vec2 uv = ((world_root.xz - ground_texel.xy) / ground_texel.z + 0.5) / ground_texels;
			ground = mix(ground, textureLod(ground_color, uv, 0.0).rgb, root_ground);
		}
		root_color = ground;
	}
}

void fragment() {
	float rise = smoothstep(0.0, 0.45, along);
	// the bright tips fade with distance (far patches would read as specks)
	vec3 col = mix(root_color, blade_color, rise) * mix(1.0, mix(tip_bright, 1.0, far_t), along * along);
	// far blades take the colour of the ground they give way to, and lose their root shading
	col = mix(col, canopy_color, max(far_t * 0.6, end_t));
	// a passing gust lightens the grass, most at the tips (the terrain beyond does the same)
	col *= gust_shade(gust_v, wind_strength, wave_shade * mix(0.4, 1.0, along));
	ALBEDO = col;
	AO = mix(mix(mix(0.55, 1.0, far_t), 1.0, rise), 1.0, end_t);
	AO_LIGHT_AFFECT = 0.25;
	// thin, far blades glint from pixel to pixel: rougher and less specular with distance
	ROUGHNESS = mix(roughness, 0.95, far_t);
	SPECULAR = specular * mix(0.6, 1.0, along) * (1.0 - 0.7 * far_t);
	BACKLIGHT = col * translucency * (1.0 - 0.6 * far_t) * (1.0 - end_t);
	if (debug_curve) {   // white at full density through yellow and red to black
		float c = debug_c;
		ALBEDO = mix(mix(vec3(0.0), vec3(1.0, 0.1, 0.0), smoothstep(0.0, 0.35, c)),
				mix(vec3(1.0, 0.9, 0.0), vec3(1.0), smoothstep(0.7, 1.0, c)), smoothstep(0.3, 0.7, c));
		BACKLIGHT = vec3(0.0);
	}
}
