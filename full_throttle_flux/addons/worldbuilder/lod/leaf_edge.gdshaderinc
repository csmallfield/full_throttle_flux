// (Clean foliage 5) Cleaner edges and calmer far light for alpha-cut foliage: leaf cards, plant cards, impostors.
// LeafEdges.apply (QualityPreset.apply) sets the uniforms; at their defaults a shader looks as it did before.
//
// Edges: the shader's render_mode has alpha_to_coverage_and_one (MSAA's samples take the edge; "and one" then writes
// the covered samples whole, so nothing is blended and draw order doesn't matter) and depth_draw_always. In fragment():
//	float cover = <texture alpha> * leaf_cover_scale(textureQueryLod(<texture>, UV).x, mip_alpha_boost) * <hand-over>;
//	ALPHA = leaf_alpha(cover, alpha_cut, <above>, VERTEX);
//	ALPHA_SCISSOR_THRESHOLD = leaf_scissor(cover, alpha_cut, <above>, VERTEX);
//	ALPHA_ANTIALIASING_EDGE = leaf_edge(cover, alpha_cut, <above>, VERTEX);
//	ALPHA_TEXTURE_COORDINATE = leaf_edge_uv(UV, vec2(textureSize(<texture>, 0).xy));
// <above>: where the edge's middle sits over the cut: 0.3 on leaves and plant cards (as they always were), 0 on impostors.
// Godot sharpens the edge itself, alpha' = (alpha - middle) / fwidth(alpha) + 0.5 (scene_forward_aa_inc.glsl), so
// it is about a pixel wide whatever the distance. The scissor sits just above 0, so a far leaf's coverage falls
// smoothly instead of stepping to nothing at the cut. Near, where fwidth is small, the outline is where it always was.
// The hand-over's ALPHA scaling (handover.gdshaderinc) goes into `cover`, so a thinning tree still erodes from its edges.
//
// (Clean foliage 6) Mode 1 works the coverage out here instead of leaving it to Godot. Godot's sharpened edge never
// reaches full coverage inside a leaf a few pixels across, and its depth prepass keeps only fragments it fully covers
// (alpha >= 0.99), so far crowns wrote almost no depth before their colour pass and every leaf behind was lit in full:
// 3-4 ms in the forest on high (clean foliage 5 as built, now mode 3). Here the edge is a ramp `wb_edge_sharp` times
// steeper than a pixel ((cover - middle) x sharp / fwidth + 0.5; sharp 1 is Godot's own), so the inside of a small
// leaf is fully covered, writes depth early and hides what's behind; the colour and prepass agree because both run
// this. The coverage is handed to Godot shrunk to LEAF_UNIT (1e-4, the floor of its fwidth), where its own sharpening,
// (alpha - edge) / max(fwidth(alpha), 1e-4) + 0.5, gives it back unchanged (scene_forward_aa_inc.glsl). Fragments with
// no coverage are thrown away by the scissor, before the lights.
//
// Far calm: past about 25 m (FAR_CALM_FROM), normal-map strength, sheen and per-card normals are eased toward the round
// crown (wb_crown), and roughness rises a little, by 80 m (FAR_CALM_TO). Nothing changes nearer.

uniform float wb_leaf_edge = 2.0;      // 1 coverage worked out here (MSAA), 0 plain cut, 2 as before clean foliage 5,
                                       // 3 sharpened by Godot as clean foliage 5 built it (slow: see above)
uniform float wb_mip_cover[14];        // per mip level: alpha x this keeps the full-size coverage at the cut (LeafEdges); 0s unset
uniform vec4 wb_edge_sharp = vec4(1.0, 1.0, 20.0, 60.0);   // (clean foliage 6) mode 1: how many times steeper than a
                                       // pixel the edge is, x near, y far, from z to w metres (LeafEdges sets them)
uniform float wb_far_calm = 0.0;       // 0..1: how much far leaves calm down (LeafEdges sets 1)
uniform vec3 wb_crown = vec3(0.0, 4.0, 0.0);   // the mesh's middle, which the crown's round normal points away from

const float LEAF_SCISSOR = 0.004;
const float LEAF_UNIT = 1e-4;          // Godot's floor for fwidth(alpha) in its edge (scene_forward_aa_inc.glsl)
const float FAR_CALM_FROM = 25.0;
const float FAR_CALM_TO = 80.0;

varying vec3 wb_crown_n;   // view space

// What alpha is multiplied by at this mip level: the measured table, or the old guess (1 + level x boost) without one.
float leaf_cover_scale(float lod, float boost) {
	if (wb_mip_cover[0] <= 0.0) {
		return 1.0 + max(lod, 0.0) * boost;
	}
	float l = clamp(lod, 0.0, 13.0);
	int i = int(floor(l));
	int j = min(i + 1, 13);
	return mix(wb_mip_cover[i], wb_mip_cover[j], l - float(i));
}

bool leaf_before() {
	return wb_leaf_edge > 1.5 && wb_leaf_edge < 2.5;
}

bool leaf_own() {
	return wb_leaf_edge > 0.5 && wb_leaf_edge < 1.5;
}

bool leaf_loose() {
	return wb_leaf_edge > 2.5;
}

// Mode 1: the coverage, 0..1, for a fragment `vertex` (view space, VERTEX) away.
float leaf_coverage(float cover, float cut, float above, vec3 vertex) {
	float w = max(fwidth(cover), 1e-4);
	float sharp = mix(wb_edge_sharp.x, wb_edge_sharp.y, smoothstep(wb_edge_sharp.z, wb_edge_sharp.w, length(vertex)));
	return clamp((cover - cut - above) * sharp / w + 0.5, 0.0, 1.0);
}

// ALPHA: mode 1 its coverage shrunk to LEAF_UNIT; Godot's sharpening (mode 3) and before take the cover as it is;
// a plain cut 0 or 1 at the edge's middle.
float leaf_alpha(float cover, float cut, float above, vec3 vertex) {
	if (leaf_own()) {
		return LEAF_UNIT * (1.0 + leaf_coverage(cover, cut, above, vertex));
	}
	return leaf_loose() || leaf_before() ? cover : step(cut + above, cover);
}

// ALPHA_SCISSOR_THRESHOLD: before, the cut itself (a far leaf's coverage stepped to nothing there); mode 1 just over no
// coverage; mode 3 and the plain cut just over 0.
float leaf_scissor(float cover, float cut, float above, vec3 vertex) {
	if (leaf_own()) {
		return LEAF_UNIT * (1.0 + 0.5 / 255.0);
	}
	return leaf_before() ? cut : LEAF_SCISSOR;
}

// ALPHA_ANTIALIASING_EDGE (Godot adds the scissor to it): mode 1 half a LEAF_UNIT up, so Godot gives the coverage back;
// mode 3 and before the edge's middle, cut + above; a plain cut the scissor (alpha is 0 or 1 and stays so).
float leaf_edge(float cover, float cut, float above, vec3 vertex) {
	if (leaf_own()) {
		return LEAF_UNIT * 1.5 - leaf_scissor(cover, cut, above, vertex);
	}
	if (leaf_before()) {
		return above;
	}
	return leaf_loose() ? cut + above - LEAF_SCISSOR : 0.0;
}

// ALPHA_TEXTURE_COORDINATE: before, texels (Godot then raised alpha by its own mip guess on top of ours); now a
// coordinate whose derivatives stay under 1, so Godot's guess stays 0 and the table alone does it.
vec2 leaf_edge_uv(vec2 uv, vec2 texels) {
	return leaf_before() ? uv * texels : uv * 1e-3;
}

// In vertex(), with VERTEX in the mesh's own space (after the wind): wb_crown_n = leaf_crown_normal(VERTEX, MODELVIEW_MATRIX);
vec3 leaf_crown_normal(vec3 vertex, mat4 modelview) {
	return normalize((modelview * vec4(vertex - wb_crown + vec3(0.0, 1e-4, 0.0), 0.0)).xyz);
}

// 0 near, 1 far; `vertex` the fragment's view-space position (VERTEX in fragment()).
float leaf_far(vec3 vertex) {
	return wb_far_calm * smoothstep(FAR_CALM_FROM, FAR_CALM_TO, length(vertex));
}
