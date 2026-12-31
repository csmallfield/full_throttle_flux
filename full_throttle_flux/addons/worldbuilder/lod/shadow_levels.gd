extends RefCounted
# No class_name (a new one needs the editor's scan to register): preload it, as WorldStreamer does.
## (Clean foliage 3) A kind's shadow mesh cut into one mesh for each of its levels of detail, so each plant can cast from
## the level of its own distance (lod/cast.gdshaderinc) instead of Godot picking one level for a whole chunk.
## `prepare` is called once for every kind on the main thread before pieces load (WorldStreamer._ready); StreamedMap._looks
## then draws each level as its own shadow-only copy of a chunk, and StreamedMap.set_cast tells each level's material
## where it casts.

## A level of detail's edge length (Mesh LOD) × this is the distance, in metres, the level begins at. Godot's own choice
## would land at 1000 (a pixel at 1080p and 75 degrees; tools/trees/make_shadow_mesh.gd makes them that way: 15, 75, 150 m),
## but that cost 0.5-2.8 ms more than before on high; 400 (6, 30, 60 m) costs 0.1-1.0 ms (clean foliage 3).
const M_PER_EDGE := 400.0


## Fills about.shadow_levels, shadow_level_m and shadow_soup from about.shadow_mesh (once; nothing without one), and gives
## a kind that casts through a copy of its look its own materials (about.mesh), so its cast end reaches no other kind.
static func prepare(about: Scatter) -> void:
	if about.shadow_mesh == null:
		# a look that stops casting somewhere casts through a shadow-only copy, which thins out in its own shaders
		about.cast_fades = about.shadow_m > 0.0 and reads_cast(about.mesh)
		if about.cast_fades and not about.mesh.has_meta(&"own_materials"):
			about.mesh = ImpostorBaker.own_materials(about.mesh)
		return
	if about.shadow_levels.is_empty() and reads_cast(about.shadow_mesh):
		var cut := split(about.shadow_mesh)
		about.shadow_levels = cut.meshes
		about.shadow_level_m = cut.from_m
		about.shadow_soup = cut.soup
	about.cast_fades = not about.shadow_levels.is_empty()


## Whether every surface of `mesh` reads lod/cast.gdshaderinc (itself, or through handover.gdshaderinc).
static func reads_cast(mesh: Mesh) -> bool:
	if mesh == null or mesh.get_surface_count() == 0:
		return false
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i) as ShaderMaterial
		if m == null or m.shader == null or not (m.shader.code.contains("lod/cast.gdshaderinc")
				or m.shader.code.contains("lod/handover.gdshaderinc")):
			return false
	return true


## `mesh` cut by its levels of detail: {meshes: one mesh per level, each with only that level's triangles and vertices, its
## own copies of the materials and the whole mesh's bounds; from_m: where each begins (0 for the first); soup: true when
## every level is separate triangles (three vertices of its own each, in order), so a level can thin out triangle by
## triangle}. A mesh without levels comes back as itself, alone.
static func split(mesh: Mesh) -> Dictionary:
	var out := {"meshes": [] as Array[Mesh], "from_m": PackedFloat32Array([0.0]), "soup": false}
	var lods: Array = []   # per surface: its levels' index arrays, finest first
	var levels := 1 << 20
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var each: Array[PackedInt32Array] = [arrays[Mesh.ARRAY_INDEX] as PackedInt32Array]
		var wide := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() > 65535
		var edges: Array[float] = []
		for l: Dictionary in RenderingServer.mesh_get_surface(mesh.get_rid(), s).get("lods", []):
			each.append(_indices(l.index_data, wide))
			edges.append(l.edge_length)
		if s == 0:
			for e in edges:
				out.from_m.append(e * M_PER_EDGE)
		levels = mini(levels, each.size())   # the levels every surface has
		lods.append(each)
	if levels <= 1 or mesh.get_surface_count() == 0 or not mesh is ArrayMesh:
		out.meshes.append(ImpostorBaker.own_materials(mesh))
		out.from_m = PackedFloat32Array([0.0])
		return out
	var soup := true
	for level in levels:
		var one := ArrayMesh.new()
		for s in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(s)
			var index: PackedInt32Array = lods[s][level]
			var first := index[0]
			var last := index[0]
			for i in index:
				first = mini(first, i)
				last = maxi(last, i)
			var count := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			for a in Mesh.ARRAY_MAX:
				if a == Mesh.ARRAY_INDEX or arrays[a] == null:
					continue
				@warning_ignore("integer_division")
				var stride: int = arrays[a].size() / count
				arrays[a] = arrays[a].slice(first * stride, (last + 1) * stride)
			var rebased := PackedInt32Array()
			rebased.resize(index.size())
			for i in index.size():
				rebased[i] = index[i] - first
				soup = soup and rebased[i] == i
			arrays[Mesh.ARRAY_INDEX] = rebased
			one.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, _custom_formats(mesh.surface_get_format(s)))
			one.surface_set_name(s, mesh.surface_get_name(s))
			var material := mesh.surface_get_material(s)
			if material:
				one.surface_set_material(s, material.duplicate())
		one.custom_aabb = mesh.get_aabb()   # every level culls and measures its range as the whole tree does
		out.meshes.append(one)
	out.from_m = out.from_m.slice(0, levels)
	out.soup = soup
	return out


static func _custom_formats(format: int) -> int:
	var flags := 0
	for c in 4:
		var shift := Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT + c * Mesh.ARRAY_FORMAT_CUSTOM_BITS
		flags |= format & (Mesh.ARRAY_FORMAT_CUSTOM_MASK << shift)
	return flags


static func _indices(bytes: PackedByteArray, wide: bool) -> PackedInt32Array:
	if wide:
		return bytes.to_int32_array()
	var out := PackedInt32Array()
	out.resize(bytes.size() >> 1)
	for i in out.size():
		out[i] = bytes.decode_u16(i * 2)
	return out
