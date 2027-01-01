// Where a tree or rock stands, for everything DropForest draws (the meshes, the flat picture, the shadows and the rocks).
// A MultiMesh of its own for every square would take 64 KB of video memory each, however few trees are in it (D3D12), and there are
// thousands. So all squares share a few MultiMeshes that hold nothing, and read their trees from one picture: a square's instance
// stands at x = the number of its first texel (DropForest gives it a box that puts it back where the trees are).
// td_baked off: an ordinary mesh or MultiMesh, as in the single trees and the test stand.
// A shader that uses this has skip_vertex_transform and takes `world` instead of MODEL_MATRIX.

uniform bool td_baked = false;
uniform sampler2D td_places : filter_nearest, repeat_disable;
const int TD_WIDE = 1024;           // DropForestDrawn.WIDE

vec4 td_texel(int i) {
	return texelFetch(td_places, ivec2(i % TD_WIDE, i / TD_WIDE), 0);
}

// Two texels a tree: foot and scale; cosine and sine of its turn, its snow.
void td_tree_at(mat4 model, vec4 custom, int n, out mat4 world, out vec4 own) {
	if (td_baked) {
		int i = int(model[3].x + 0.5) + n * 2;
		vec4 a = td_texel(i);
		vec4 b = td_texel(i + 1) * vec4(a.w, a.w, 1.0, 1.0);
		world = mat4(vec4(b.x, 0.0, -b.y, 0.0), vec4(0.0, a.w, 0.0, 0.0), vec4(b.y, 0.0, b.x, 0.0), vec4(a.xyz, 1.0));
		own = b.zwww;
	} else {
		world = model;
		own = custom;
	}
}

// Four texels a rock, as a MultiMesh has them: three rows of its transform, and its custom data.
void td_rock_at(mat4 model, vec4 custom, int n, out mat4 world, out vec4 own) {
	if (td_baked) {
		int i = int(model[3].x + 0.5) + n * 4;
		world = transpose(mat4(td_texel(i), td_texel(i + 1), td_texel(i + 2), vec4(0.0, 0.0, 0.0, 1.0)));
		own = td_texel(i + 3);
	} else {
		world = model;
		own = custom;
	}
}
