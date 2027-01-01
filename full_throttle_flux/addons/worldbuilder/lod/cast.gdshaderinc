
// (Clean foliage 3) What each plant casts, by its own distance from the main camera, not its chunk's. Godot picks a mesh's
// level of detail once for a whole MultiMesh, and ends a visibility range for a whole chunk in one frame, so a crown's
// shadow beside the camera could be the coarsest shape, and a square of shrubs could stop casting at once.
// StreamedMap.set_cast fills the three uniforms below on a kind's own material copies (main thread); every plant then
// works out, from where it stands (MAIN_CAM_INV_VIEW_MATRIX, so the sun's shadow pass agrees with the view):
//	- which level of its shadow mesh casts: each level is its own mesh (ShadowLevels.split), drawn by its own chunk
//	  copy, and casts between wb_cast_from and wb_cast_to;
//	- where it stops casting at all: wb_cast_end (the kind's shadow_m).
// Each plant's own distance is its distance less a hash of where it stands times the spread, so neighbours change
// a few metres apart; over the cross a plant goes from none to all. A shadow mesh made of separate triangles (mode 2)
// gives up or takes on its triangles one by one in a fixed random order, so a level thins in while the other thins
// out; any other mesh (mode 1) changes whole half way through the cross.
//
// wb_cast_from: x the distance it starts at (0: from the camera), y spread, z cross, w mode (0 1 2, above)
// wb_cast_to:   x the distance it hands on at (0: never), y spread, z cross
// wb_cast_end:  x the distance it stops casting at (0: never), y spread, z cross
// All zero (anything StreamedMap didn't set): everything casts, as before.
//
// A shadow level's vertex():
//	float share = cast_share(MODEL_MATRIX[3].xyz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz);
//	if (cast_keeps(share, VERTEX_ID, MODEL_MATRIX[3].xyz)) { ...wind... } else { VERTEX = vec3(0.0); }
// A look that casts through its own shadow-only copy uses wb_cast_end in the shadow pass only (handover.gdshaderinc).

uniform vec4 wb_cast_from = vec4(0.0);
uniform vec4 wb_cast_to = vec4(0.0);
uniform vec4 wb_cast_end = vec4(0.0);

float cast_hash(vec2 p) {
	return fract(sin(dot(p, vec2(39.3468, 11.1357))) * 43758.5453);
}

// 0 before `at.x`, 1 past it, over at.z metres, at this plant's own distance (h in -0.5..0.5).
float cast_ramp(float d, float h, vec4 at) {
	return clamp((d + h * at.y - at.x) / max(at.z, 0.01) + 0.5, 0.0, 1.0);
}

// How much of this level a plant at `origin` casts (1 all, 0 none) for a camera at `eye`.
float cast_share(vec3 origin, vec3 eye) {
	if (wb_cast_from.x <= 0.0 && wb_cast_to.x <= 0.0 && wb_cast_end.x <= 0.0) {
		return 1.0;
	}
	float d = distance(origin, eye);
	float h = cast_hash(origin.xz) - 0.5;
	float share = 1.0;
	if (wb_cast_from.x > 0.0) {
		share *= cast_ramp(d, h, wb_cast_from);
	}
	if (wb_cast_to.x > 0.0) {
		share *= 1.0 - cast_ramp(d, h, wb_cast_to);
	}
	if (wb_cast_end.x > 0.0) {
		share *= 1.0 - cast_ramp(d, h, wb_cast_end);
	}
	return share;
}

// Whether the triangle `vertex_id` belongs to is kept at this share (the same for its three corners).
bool cast_keeps(float share, int vertex_id, vec3 origin) {
	if (share >= 1.0) {
		return true;
	}
	if (share <= 0.0) {
		return false;
	}
	if (wb_cast_from.w < 1.5) {
		return share >= 0.5;
	}
	uint x = uint(vertex_id / 3) * 2654435769u ^ uint(cast_hash(origin.zx) * 16777215.0);
	x ^= x >> 16u;
	x *= 2146121005u;
	x ^= x >> 15u;
	x *= 2221713035u;
	x ^= x >> 16u;
	return float(x) * (1.0 / 4294967296.0) < share;
}
