shader_type spatial;
// What The Drop's trees cast: a few opaque kites a bough and a three-sided trunk, no texture. Drawn in shadow passes only.
// The near one changes to the far one at lod_to / lod_from, whole trees at a time. No wind: the shadow stays still.
render_mode skip_vertex_transform, cull_disabled, unshaded;
#include "td_forest.gdshaderinc"
#include "td_places.gdshaderinc"

void vertex() {
	mat4 world;
	vec4 own;
	td_tree_at(MODEL_MATRIX, INSTANCE_CUSTOM, INSTANCE_ID, world, own);
	if (td_share(world[3].xyz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz, length(world[1].xyz)) < 0.5) {
		VERTEX = vec3(0.0);
	}
	VERTEX = (VIEW_MATRIX * (world * vec4(VERTEX, 1.0))).xyz;
	NORMAL = mat3(VIEW_MATRIX) * (mat3(world) * NORMAL);
}

void fragment() {
	ALBEDO = vec3(0.1);
}
