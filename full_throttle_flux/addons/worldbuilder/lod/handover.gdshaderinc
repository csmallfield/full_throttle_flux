
// (Clean foliage 2) Each instance hands over between its mesh and its impostor by its own distance, not its chunk's.
// Godot's visibility-range fade does nothing for alpha-cut surfaces and measures a whole MultiMesh from its middle,
// so StreamedMap.set_ranges keeps both the mesh chunk and the impostor chunk drawn through the hand-over (engine fade
// off) and StreamedMap.set_handover gives the kind's own materials (its mesh's surfaces and its impostor) the uniform
// below; here every instance works out how much of this look it shows, from the distance of its own origin to the
// main camera (MAIN_CAM_INV_VIEW_MATRIX, so the sun's shadow pass agrees with the view). A whole tree changes together;
// one that isn't drawn collapses to a point (no pixels). A material uniform, not an instance uniform: Godot keeps 16
// slots per instance of those in one global buffer, and with the grass's it ran out.
//
// wb_handover: x the hand-over distance (impostor_m x range_scale), y the spread (each instance's own distance is
// x +- y/2, by a hash of where it stands, so no ring of trees changes together), z the cross-over (metres over which
// one instance goes from all mesh to all impostor), w 1 for the mesh, -1 for the impostor, 0 off: everything shown,
// as for anything StreamedMap didn't set (the capture, previews, a kind with its impostors switched off). A kind's
// shadow-only copy shares its mesh's materials, so it hands over too (it only exists when casting ends near there). Through the middle of its
// cross-over both are whole (HANDOVER_OVERLAP); before and after it, the mesh's leaves and the impostor's coverage
// are eaten from their thin edges inward (ALPHA scaled under the alpha cut), so neither needs blending or MSAA.
// Keep handover_share in step with StreamedMap.handover_share (tests/impostor_tiling_test.gd checks the chain).
//
// In a tree shader, after the wind:
//	vertex():   wb_share = handover_vertex(VERTEX, MODEL_MATRIX, MAIN_CAM_INV_VIEW_MATRIX, INV_VIEW_MATRIX, 0.0);
//	            wb_spot = handover_spot(CUSTOM1.xyz);   (Godot won't let a function write a varying)
//	            (the last number: the share under which the surface is taken out whole; 0.5 for bark, which has no cut)
//	fragment(): ALPHA *= handover_alpha(wb_share, wb_spot);   (alpha-cut surfaces, after ALPHA is written)
//
// (Clean foliage 3) In the sun's shadow pass (the view isn't the main camera) the share also falls to nothing where the
// plant stops casting (cast.gdshaderinc's wb_cast_end), so a kind that casts through a shadow-only copy of its look
// thins its shadows out plant by plant, the leaves by branch as above, instead of a chunk stopping at once.

#include "res://addons/worldbuilder/lod/cast.gdshaderinc"

uniform vec4 wb_handover = vec4(0.0);

varying float wb_share;   // how much of this look the instance shows, 1 all, 0 none
varying float wb_spot;    // 0..1 per branch (the wind pivot in CUSTOM1), so branches don't all thin at once

const float HANDOVER_OVERLAP = 0.6;   // each look is whole over this share of the cross-over, both in its middle fifth

float handover_hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

// The share of this look an instance at `origin` shows to a camera at `eye`.
float handover_share(vec3 origin, vec3 eye) {
	if (wb_handover.w == 0.0) {
		return 1.0;
	}
	float at = wb_handover.x + (handover_hash(origin.xz) - 0.5) * wb_handover.y;
	float t = clamp((distance(origin, eye) - at) / max(wb_handover.z, 0.01) + 0.5, 0.0, 1.0);
	return clamp((wb_handover.w > 0.0 ? 1.0 - t : t) / HANDOVER_OVERLAP, 0.0, 1.0);
}

float handover_spot(vec3 pivot) {
	return handover_hash(pivot.xz + pivot.yy * 1.7);
}

float handover_vertex(inout vec3 vertex, mat4 model, mat4 main_cam, mat4 view, float whole_under) {
	float share = handover_share(model[3].xyz, main_cam[3].xyz);
	if (wb_cast_end.x > 0.0 && distance(view[3].xyz, main_cam[3].xyz) > 0.001) {
		share *= cast_share(model[3].xyz, main_cam[3].xyz);
	}
	if (share <= max(whole_under, 0.0001)) {
		vertex = vec3(0.0);
	}
	return share;
}

// What ALPHA is multiplied by: 1 when whole; thinning (by branch, wb_spot) as the share falls.
float handover_alpha(float share, float spot) {
	return smoothstep(spot * 0.5, spot * 0.5 + 0.5, share);
}
