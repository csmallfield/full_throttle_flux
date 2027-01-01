// The Drop's ground: wind-packed snow, layered dark rock, and ice and wet stone along the sea. Used by drop_ground.gdshader
// (the core map) and far_land.gdshader (the mountains beyond), which differ only in their map and tile sizes.
//
// Snow and rock come from one map-wide picture, `shape_map` (tools/the_drop/make_land.py, LAND_MAPS): the ground's normal at
// 1 m, how open it lies to the sky, and how bare it is. So every mesh distance shades the same, and the edge between snow and
// rock can follow ledges and cracks: the rock texture's own relief moves it (`rock_edge`).
//
// Rock is projected from two sides, with its layers dipping like the ledges in the land (folds() in make_land.py), and from above
// where the ground is gentle: layers seen from the side would be pulled out into swirls there. Each material is drawn at two sizes; the small one is left out where it would be finer than a pixel.
// Most samples on one pixel: 2 maps + 6 snow + 12 rock + 2 ice (and 2 for painted forest). Most of the ground takes 7 or 9.
//
// Nothing here reads the weather's frost: this ground is white already. Wetness only darkens the rock.

uniform sampler2D shape_map : filter_linear_mipmap_anisotropic, repeat_disable;
uniform float map_size = 3072.0;               // metres along a side; the map's middle is the scene's origin

uniform sampler2D snow_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;   // height in the alpha
uniform sampler2D snow_data : filter_linear_mipmap_anisotropic, repeat_enable;                  // normal xy, roughness, occlusion
uniform sampler2D rock_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_data : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ice_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ice_data : filter_linear_mipmap_anisotropic, repeat_enable;

group_uniforms sizes;
uniform vec2 snow_tile_m = vec2(9.0, 43.0);    // metres a repeat: small, large
uniform vec2 snow_patch_m = vec2(137.0, 460.0); // slow changes from glazed crust to loose snow
uniform vec2 rock_tile_m = vec2(10.0, 58.0);
uniform vec2 small_until_m = vec2(170.0, 420.0); // the small size fades out over these distances
uniform vec2 wind = vec2(0.643, -0.766);       // where it blows to (x, z), as drifts.wind_degrees in land_config.json

group_uniforms look;
uniform vec3 snow_tint : source_color = vec3(0.985, 0.98, 0.975);
uniform vec3 glaze_tint : source_color = vec3(0.86, 0.905, 0.955);   // hard old crust: bluer, darker
uniform vec3 shade_tint : source_color = vec3(0.80, 0.87, 0.95);     // hollows, lit by the sky and by snow round them
uniform float rock_bright = 1.3;
uniform float rock_grey = 0.88;                // how much of the texture's brown is taken out
uniform vec2 rock_relief = vec2(1.1, 0.9);     // strength of the rock's normals: small, large
uniform vec2 snow_relief = vec2(0.7, 0.75);
uniform float edge_blur = 1.0;
uniform float rock_edge = 1.0;                 // how far ledges and cracks move the edge of the snow

group_uniforms forest;
// tools/the_drop/forest: near the track how much of the sky the trees standing there take from the ground, on the far land how closed
// the forest is
uniform sampler2D forest_map : filter_linear_mipmap_anisotropic, repeat_disable, hint_default_black;
uniform float forest_shade = 0.0;              // how dark the snow under the trees gets
uniform float forest_paint = 0.0;              // 1: draw the forest itself, for land too far away for trees
uniform vec3 forest_dark : source_color = vec3(0.13, 0.19, 0.17);
uniform vec3 forest_snow : source_color = vec3(0.62, 0.68, 0.70);

#ifdef FAR_LAND
group_uniforms storm;
uniform float flat_light = 0.0;                // 1: under a storm's sky, without the sun's shadows that are painted into shape_map (drop_storm.gd)
uniform sampler2D open_map : filter_linear_mipmap_anisotropic, repeat_disable, hint_default_white;    // how open it lies to the sky (make_storm_light.py)
#endif

group_uniforms sea;
uniform float sea_level = -66.2;
uniform float shore = 1.0;                     // 0: no wet stone or ice

global uniform float env_wetness;

varying vec3 at;

void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec3 bent(vec4 data, vec3 along, vec3 up, float strength) {
	vec2 t = (data.xy * 2.0 - 1.0) * strength;
	return along * t.x + up * t.y;
}

// As folds() in make_land.py: how far the layers are lifted at a place.
float folds(vec2 q) {
	return 0.10 * q.x - 0.05 * q.y + 21.0 * sin(0.0071 * q.x + 0.0043 * q.y + 0.8) + 13.0 * sin(-0.0052 * q.x + 0.0105 * q.y + 2.1)
			+ 2.5 * sin(0.0213 * q.x + 0.0171 * q.y + 4.0);
}

// The projections of the rock at one size: colour and height, roughness and occlusion, and how far it bends the normal.
// side: how much of the one along x, the one along z, and the one from above.
void rock_at(vec3 p, vec3 dx, vec3 dy, float tile, vec3 side, float strength, out vec4 color, out vec2 ra, out vec3 bend) {
	p /= tile;
	dx /= tile;
	dy /= tile;
	color = vec4(0.0);
	ra = vec2(0.0);
	bend = vec3(0.0);
	if (side.x > 0.01) {
		vec4 d = textureGrad(rock_data, vec2(p.z, -p.y), vec2(dx.z, -dx.y), vec2(dy.z, -dy.y));
		color += textureGrad(rock_color, vec2(p.z, -p.y), vec2(dx.z, -dx.y), vec2(dy.z, -dy.y)) * side.x;
		ra += d.zw * side.x;
		bend += bent(d, vec3(0.0, 0.0, 1.0), vec3(0.0, 1.0, 0.0), strength) * side.x;
	}
	if (side.y > 0.01) {
		vec4 d = textureGrad(rock_data, vec2(p.x + 0.37, -p.y), vec2(dx.x, -dx.y), vec2(dy.x, -dy.y));
		color += textureGrad(rock_color, vec2(p.x + 0.37, -p.y), vec2(dx.x, -dx.y), vec2(dy.x, -dy.y)) * side.y;
		ra += d.zw * side.y;
		bend += bent(d, vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), strength) * side.y;
	}
	if (side.z > 0.01) {
		vec4 d = textureGrad(rock_data, p.xz + 0.61, dx.xz, dy.xz);
		color += textureGrad(rock_color, p.xz + 0.61, dx.xz, dy.xz) * side.z;
		ra += d.zw * side.z;
		bend += bent(d, vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, -1.0), strength) * side.z;
	}
}

void fragment() {
	float dist = length(VERTEX);
	vec3 dx = dFdx(at);
	vec3 dy = dFdy(at);
	vec4 shape = texture(shape_map, at.xz / map_size + 0.5);
	vec2 nxz = shape.xy * 2.0 - 1.0;
	vec3 n = normalize(vec3(nxz.x, sqrt(max(1.0 - dot(nxz, nxz), 0.02)), nxz.y));
	float small = 1.0 - smoothstep(small_until_m.x, small_until_m.y, dist);
	float high = at.y - sea_level;

	// slow patches, also used to break the shore line
	vec2 q = at.xz;
	float patch_a = textureGrad(snow_color, q / snow_patch_m.x, dx.xz / snow_patch_m.x, dy.xz / snow_patch_m.x).a;
	float patch_b = textureGrad(snow_color, vec2(q.y, -q.x) / snow_patch_m.y + 0.31, vec2(dx.z, -dx.x) / snow_patch_m.y,
			vec2(dy.z, -dy.x) / snow_patch_m.y).a;

	// how bare: -1 deep snow .. 1 bare rock, before the rock's own relief is known
	float bare = (shape.a - 0.5) * 2.0;
	float washed = shore * (1.0 - smoothstep(0.9, 2.6, high + (patch_a - 0.5) * 2.4));
	// snow drifts lie on gentle ground just over the waves' reach, behind the ice foot
	float drift = shore * smoothstep(0.55, 0.75, n.y) * smoothstep(0.35, 0.75, high) * (1.0 - smoothstep(1.7, 3.0, high + (patch_a - 0.5) * 3.0));
	washed *= 1.0 - drift;
	bare = max(mix(bare, min(bare, -0.55), drift), mix(-1.0, 0.9, washed));

	vec3 color = vec3(0.0);
	float rough = 0.0;
	float ao = 0.0;
	vec3 normal = n;
	float rock = 0.0;
	if (bare > -0.75) {
		vec3 side = vec3(abs(n.xz) + 0.001, 0.0);
		side = side * side * side;
		side /= side.x + side.y;
		float top = smoothstep(mix(0.62, 0.38, washed), mix(0.82, 0.62, washed), n.y);
		side = vec3(side.xy * (1.0 - top), top);
		vec3 p = at;
		p.y += folds(q) + (patch_b - 0.5) * 6.0;
		vec2 dip = vec2(folds(q + dx.xz), folds(q + dy.xz)) - folds(q);
		vec3 dpx = dx + vec3(0.0, dip.x, 0.0);
		vec3 dpy = dy + vec3(0.0, dip.y, 0.0);
		vec4 c;
		vec2 ra;
		vec3 bend;
		rock_at(p, dpx, dpy, rock_tile_m.y, side, rock_relief.y, c, ra, bend);
		vec3 tone = c.rgb;
		float relief = c.a;
		if (small > 0.01) {
			vec4 c2;
			vec2 ra2;
			vec3 bend2;
			rock_at(p, dpx, dpy, rock_tile_m.x, side, rock_relief.x * small, c2, ra2, bend2);
			tone = mix(tone, sqrt(tone * c2.rgb) * 1.05, 0.75 * small);
			relief = mix(relief, relief * 0.55 + c2.a * 0.45, small);
			ra = mix(ra, vec2(ra2.x, ra.y * ra2.y), small);
			bend += bend2;
		}
		vec3 rn = normalize(n + bend);
		// ledges that face up hold snow, faces and proud edges lose it
		float move = (relief - 0.5) * 1.0 - (rn.y - n.y) * 2.6;
		// but cracks don't draw lines across open snow, and a sheer face holds only a little snow on its ledges
		move *= move > 0.0 ? smoothstep(-0.35, 0.15, bare) : 1.0 - 0.5 * smoothstep(0.3, 0.8, bare);
		float edge = bare * 1.35 + rock_edge * move;
		// softer the more ground a pixel covers, or ledges smaller than a pixel would sparkle and crawl
		float soft = 0.10 + min(sqrt(length(dx) * length(dy)) * edge_blur * 10.0 / rock_tile_m.x, 0.4);
		rock = smoothstep(-soft, soft, edge);
		tone = mix(tone, vec3(dot(tone, vec3(0.3, 0.6, 0.1))), rock_grey);
		color = tone * rock_bright * (0.55 + 0.9 * patch_a) * mix(vec3(0.90, 0.97, 1.10), vec3(1.05, 1.0, 0.95), patch_b);
		color *= 0.75 + 0.25 * smoothstep(0.0, 0.8, edge);              // meltwater and shade right under the snow
		rough = ra.x;
		ao = ra.y;
		normal = rn;
	}
	if (rock < 0.995) {
		vec2 across = vec2(-wind.y, wind.x);
		mat2 turn = mat2(vec2(wind.x, across.x), vec2(wind.y, across.y));  // to (along the wind, across it)
		vec2 u = turn * q;
		vec2 ux = turn * dx.xz;
		vec2 uy = turn * dy.xz;
		vec3 along = vec3(wind.x, 0.0, wind.y);
		vec3 up = -vec3(across.x, 0.0, across.y);
		vec4 c = textureGrad(snow_color, u / snow_tile_m.y + 0.17, ux / snow_tile_m.y, uy / snow_tile_m.y);
		vec4 d = textureGrad(snow_data, u / snow_tile_m.y + 0.17, ux / snow_tile_m.y, uy / snow_tile_m.y);
		// crust in some places, loose snow in others
		float loose = smoothstep(0.30, 0.72, patch_a * 0.45 + patch_b * 0.55 + (shape.b - 0.8) * -0.35);
		vec3 bend = bent(d, along, up, snow_relief.y * mix(1.0, 0.55, loose));
		vec2 ra = d.zw;
		vec3 tone = c.rgb;
		if (small > 0.01) {
			vec4 c2 = textureGrad(snow_color, u / snow_tile_m.x, ux / snow_tile_m.x, uy / snow_tile_m.x);
			vec4 d2 = textureGrad(snow_data, u / snow_tile_m.x, ux / snow_tile_m.x, uy / snow_tile_m.x);
			bend += bent(d2, along, up, snow_relief.x * small * mix(1.0, 0.45, loose));
			ra = mix(ra, vec2(d2.z, ra.y * d2.w), small);
			tone = mix(tone, tone * c2.rgb * 1.2, 0.6 * small);
		}
		tone *= mix(glaze_tint, snow_tint, clamp(loose * 0.75 + c.a * 0.4, 0.0, 1.0));
		vec3 sn = normalize(n + bend);
		color = mix(tone, color, rock);
		rough = mix(max(ra.x, 0.55), rough, rock);
		ao = mix(mix(1.0, ra.y, 0.5), ao, rock);
		normal = normalize(mix(sn, normal, rock));
	}

	// the shore: stone that waves keep wet, and ice where spray and slush freeze onto gentle ground above it
	float spec = mix(0.28, 0.35, rock);
	if (shore > 0.0 && high < 9.0) {
		float wet = 1.0 - smoothstep(0.4, 1.9, high + (patch_a - 0.5) * 1.6);
		color *= mix(1.0, 0.42, wet * rock);
		rough = mix(rough, clamp(rough * 0.62, 0.32, 0.6), wet * rock);
		spec = mix(spec, 0.5, wet);
		// projected from above, so only where the ground is gentle: on a slope it would be pulled out into streaks
		float flat_here = smoothstep(0.74, 0.86, n.y);
		if (flat_here > 0.0) {
			vec4 c = textureGrad(ice_color, q / 8.0, dx.xz / 8.0, dy.xz / 8.0);
			vec4 d = textureGrad(ice_data, q / 8.0, dx.xz / 8.0, dy.xz / 8.0);
			float line = high + (patch_a - 0.5) * 5.0 + (c.a - 0.5) * 1.2;
			float ice = smoothstep(0.3, 0.6, line) * (1.0 - smoothstep(3.2, 4.8, line)) * smoothstep(0.3, 0.6, flat_here * 0.8 + (c.a - 0.5) * 0.6);
			ice *= 1.0 - rock;
			color = mix(color, c.rgb, ice);
			rough = mix(rough, max(d.z, 0.3), ice);
			ao = mix(ao, d.w, ice);
			normal = normalize(mix(normal, normalize(n + bent(d, vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, -1.0), 0.8)), ice));
			rock *= 1.0 - ice;
		}
	}

	float open_sky = shape.b;
#ifdef FAR_LAND
	if (flat_light > 0.0) {
		// light comes from all of a storm's sky: no side of a mountain is the sunny one, and only hollows are darker
		open_sky = mix(open_sky, texture(open_map, at.xz / map_size + 0.5).r, flat_light);
		normal = normalize(mix(normal, vec3(0.0, 1.0, 0.0), 0.6 * flat_light));
	}
#endif
	color *= mix(mix(shade_tint, vec3(0.6), rock), vec3(1.0), open_sky);
	color *= 1.0 - 0.3 * env_wetness * rock;
	// small bumps average out with distance; the highlight they spread has to widen instead
	rough = mix(rough, max(rough, 0.8), smoothstep(120.0, 700.0, dist) * (1.0 - step(high, 2.5) * shore));

	float wood = texture(forest_map, at.xz / map_size + 0.5).r;
	color *= mix(vec3(1.0), mix(vec3(0.62, 0.66, 0.70), vec3(0.5, 0.5, 0.52), rock), wood * forest_shade);
	ao *= 1.0 - 0.55 * wood * forest_shade;
	if (forest_paint > 0.0 && wood > 0.01) {
		// crowns: dark gaps and snowy tops, as clumps of a few trees; edges break up along them
		vec2 a = q / 61.0;
		vec2 b = vec2(q.y, -q.x) / 173.0;
		float crowns = textureGrad(rock_data, a, dx.xz / 61.0, dy.xz / 61.0).x;
		float clumps = textureGrad(rock_color, b, vec2(dx.z, -dx.x) / 173.0, vec2(dy.z, -dy.x) / 173.0).a;
		float closed = smoothstep(0.34, 0.72, wood + (clumps - 0.5) * 1.1 + (crowns - 0.5) * 0.5) * forest_paint;
		vec3 trees = mix(forest_dark, forest_snow, clamp(0.14 + 1.1 * (crowns - 0.5) + 0.5 * (clumps - 0.5) + 0.25 * smoothstep(80.0, 340.0, at.y), 0.0, 0.75));
		color = mix(color, trees, closed * 0.94);
		normal = normalize(mix(normal, n, closed));
		rough = mix(rough, 0.95, closed);
		spec *= 1.0 - 0.8 * closed;
	}

	ALBEDO = color;
	ROUGHNESS = rough;
	SPECULAR = spec * mix(1.0, 0.6, smoothstep(200.0, 1500.0, dist));
	AO = ao * mix(0.45, 1.0, open_sky);
	AO_LIGHT_AFFECT = 0.25;
	NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
}
