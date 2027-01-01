extends RefCounted
## (No class_name: preloaded as LeafEdges where used, so no editor scan is needed to register it.)
## (Clean foliage 5) How alpha-cut foliage (leaf cards, plant cards, impostors) meets the pixels round it, for every
## material whose shader includes leaf_edge.gdshaderinc. QualityPreset.apply calls `apply` with whether the viewport has
## MSAA; it sets three material uniforms, so no shader code is rewritten:
##
## - wb_leaf_edge: 1 the edge is sharpened to about a pixel and handed to alpha to coverage (MSAA's samples smooth it;
##   since clean foliage 6 the shader works the coverage out itself, wb_edge_sharp times steeper than a pixel, so small
##   leaves are fully covered inside and fill Godot's depth prepass), 0 a plain cut (no MSAA: coverage then has one
##   sample), 2 before clean foliage 5, 3 clean foliage 5 as built (Godot sharpens; for the F1 comparison).
## - wb_mip_cover: per mip level of the cut-out texture, what alpha is multiplied by so that level covers as much at the
##   cut as the full-size one (Castaño's coverage-preserving mipmaps, done as a table read in the shader because the
##   textures are imported and can't be rebuilt here). Measured from the texture itself once per texture.
## - wb_crown: the mesh's bounds centre, which far leaves' normals lean away from (a round crown, calmer light).
##
## Godot only turns alpha to coverage on in its transparent pass, and anything writing ALPHA_ANTIALIASING_EDGE goes there,
## so leaves stay in that pass as they were (DECISIONS, "Leaf edges"). Main thread.

const MIPS := 14                 ## table length: a 8192 px texture's levels
const EDGE_ABOVE_CUT := 0.3      ## where the edge's middle sits above alpha_cut on leaves (as shipped: scissor + 0.3)

## Levers (the demo's F1 rows; defaults are the shipped behaviour): -1 the edge as `apply` is told, 0 plain cut,
## 1 sharpened, 2 as before clean foliage 5, 3 clean foliage 5 as built. Whether the measured mip table is used (else the old 0.25 per level guess).
## How much far leaves calm down.
static var edge_override := -1
static var mip_cover := true
static var far_calm := 1.0
## (Clean foliage 6) How many times steeper than a pixel the edge is: x near, y far, from z to w metres.
static var sharp := Vector4(1.0, 1.0, 20.0, 60.0)

static var _tables: Dictionary[int, PackedFloat32Array] = {}   # texture instance id + cut -> table
static var measured_ms := 0.0    ## time spent measuring textures so far (for the report)


## Sets the uniforms on every leaf, plant card and impostor material the map and the ring draw.
## `map` a StreamedMap, `ring` a DetailRing or null (untyped: this script is preloaded by QualityPreset, and naming
## those classes here made a load cycle that left other scripts' static variables empty).
static func apply(map: Object, sharpened: bool, ring: Object = null) -> void:
	if map == null:
		return
	var known := _tables.size()
	for about in map.scatters:
		if about.mesh:
			var centre: Vector3 = about.mesh.get_aabb().get_center()
			for i in about.mesh.get_surface_count():
				_give(about.mesh.surface_get_material(i), sharpened, &"albedo_tex", centre)
		if about.impostor_material:
			_give(about.impostor_material, sharpened, &"normal_atlas", Vector3.ZERO)
	if ring and ring.cells:
		for m in ring.cells.materials:
			_give(m, sharpened, &"albedo_tex", Vector3.ZERO)
	if _tables.size() > known:
		print("Leaf edges: %d cut-out textures measured for their mips (%.0f ms in all so far)." % [_tables.size() - known, measured_ms])


## Whether a material's shader takes these uniforms.
static func uses(material: Material) -> bool:
	var sm := material as ShaderMaterial
	return sm != null and sm.shader != null and sm.shader.code.contains("lod/leaf_edge.gdshaderinc")


static func _give(material: Material, sharpened: bool, texture_name: StringName, centre: Vector3) -> void:
	if not uses(material):
		return
	var sm := material as ShaderMaterial
	sm.set_shader_parameter(&"wb_leaf_edge", float(edge_override) if edge_override >= 0 else (1.0 if sharpened else 0.0))
	sm.set_shader_parameter(&"wb_far_calm", far_calm)
	sm.set_shader_parameter(&"wb_edge_sharp", sharp)
	if centre != Vector3.ZERO:
		sm.set_shader_parameter(&"wb_crown", centre)
	var texture: Variant = sm.get_shader_parameter(texture_name)
	if texture is Texture:
		var cut: float = sm.get_shader_parameter(&"alpha_cut") if sm.get_shader_parameter(&"alpha_cut") != null else 0.5
		var at := cut + (EDGE_ABOVE_CUT if texture_name == &"albedo_tex" else 0.0)
		var t := table(texture, minf(at, 0.95))
		if not mip_cover:
			t = PackedFloat32Array()
			t.resize(MIPS)   # zeros: the shader's old guess
		sm.set_shader_parameter(&"wb_mip_cover", t)


## The table for a texture (cached by texture and cut). All ones when it can't be read.
static func table(texture: Texture, cut: float) -> PackedFloat32Array:
	var key := hash([texture.get_instance_id(), snappedf(cut, 0.001)])
	if _tables.has(key):
		return _tables[key]
	var started := Time.get_ticks_usec()
	var levels: Array[PackedByteArray] = []
	if texture is Texture2D:
		levels = alpha_levels((texture as Texture2D).get_image())
	elif texture is TextureLayered:
		var layered := texture as TextureLayered
		for layer in layered.get_layers():
			var each := alpha_levels(layered.get_layer_data(layer))
			for i in each.size():
				if i < levels.size():
					levels[i].append_array(each[i])
				else:
					levels.append(each[i])
	var out := cover_scales(levels, cut)
	_tables[key] = out
	measured_ms += (Time.get_ticks_usec() - started) / 1000.0
	return out


## Each mip level's alpha bytes, largest first. Empty when the image is missing or has no alpha.
static func alpha_levels(source: Image) -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	if source == null or source.is_empty():
		return out
	var image := source.duplicate() as Image
	if image.is_compressed():
		image.decompress()
	if image.get_format() != Image.FORMAT_RGBA8:
		image.convert(Image.FORMAT_RGBA8)
	var data := image.get_data()
	var w := image.get_width()
	var h := image.get_height()
	for level in image.get_mipmap_count() + 1:
		var lw := maxi(w >> level, 1)
		var lh := maxi(h >> level, 1)
		var at := image.get_mipmap_offset(level)
		# shifted by three bytes, each texel's alpha becomes the red of an RGBA8 image, which R8 keeps
		var shifted := data.slice(at + 3, at + lw * lh * 4)
		shifted.resize(lw * lh * 4)
		var red := Image.create_from_data(lw, lh, false, Image.FORMAT_RGBA8, shifted)
		red.convert(Image.FORMAT_R8)
		out.append(red.get_data())
	return out


## For alpha bytes per mip level (largest first), what each level's alpha is multiplied by so the share of texels at or
## over `cut` is the largest level's (MIPS entries, the last level's value repeated past the end).
static func cover_scales(levels: Array[PackedByteArray], cut: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(MIPS)
	out.fill(1.0)
	if levels.is_empty() or levels[0].is_empty():
		return out
	var sorted: Array[PackedByteArray] = []
	for level in levels:
		var s := level.duplicate()
		s.sort()
		sorted.append(s)
	var want := share_over(sorted[0], cut, 1.0)
	if want <= 0.0:
		return out
	var last := 1.0
	for i in mini(sorted.size(), MIPS):
		var scale := 1.0
		if i > 0:
			# the smallest scale that covers as much, and the largest that covers no more; 1 if it lies between
			var lo := 0.25
			var hi := 16.0
			for step in 24:
				var mid := sqrt(lo * hi)
				if share_over(sorted[i], cut, mid) < want:
					lo = mid
				else:
					hi = mid
			var least := hi
			lo = least
			hi = 16.0
			for step in 24:
				var mid := sqrt(lo * hi)
				if share_over(sorted[i], cut, mid) <= want:
					lo = mid
				else:
					hi = mid
			scale = clampf(1.0, least, maxf(least, lo))
		out[i] = scale
		last = scale
	for i in range(mini(sorted.size(), MIPS), MIPS):
		out[i] = last
	return out


## The share of `sorted` (ascending) alpha bytes whose value × scale is at or over cut.
static func share_over(sorted: PackedByteArray, cut: float, scale: float) -> float:
	if sorted.is_empty():
		return 0.0
	var need := ceili(cut * 255.0 / scale - 1e-6)
	if need <= 0:
		return 1.0
	if need > 255:
		return 0.0
	return float(sorted.size() - sorted.bsearch(need, true)) / sorted.size()
