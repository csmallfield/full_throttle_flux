class_name AssetBuilder
## Makes the Scatter (mesh, shared collision shape, far colour) of one asset file, once per bake;
## every instance of the asset shares them (streaming rule: one shared shape per asset, scaled).
## The asset was checked by RuleChecks. The generators are neutral shapes whose parameters carry the
## look; their seeds come from Hash64 (recipe seed, asset ID), never from a RandomNumberGenerator.
##
##   lumpy_blob        a low-poly sphere of radius_m, stretched, each vertex pushed out by
##                     lump_base + lump_amount * noise (one wave every lump_wavelength_m)
##   branching_trunk   a tapering trunk with `branches` thinner limbs tilted out of it
##   trunk_and_crown   a tapering trunk with crown_blobs lumpy blobs around crown_at_m (two surfaces:
##                     color for the trunk, crown_color for the crown)
##   box_parts         boxes, each {size_m, at_m}
##   ring              a torus lying flat on the ground: radius_m to the middle of the tube, tube_m
##                     thick (radius), `segments` around and `sides` around the tube (G4)
##   blade_clump       (G12) `blades` thin upright triangles around the origin, each height_m [low,
##                     high] tall and width_m wide at the base, standing within spread_m of the middle
##                     and leaning out by `lean` (0 upright .. 1 about 45 degrees). Normals point mostly
##                     up, so a clump shades softly from both sides (draw it without back-face culling)
##   blade_patch       `blades` grass blades standing within spread_m of the middle, each a strip of
##                     `segments` rows narrowing to a single tip vertex. Not shaped here: every vertex
##                     carries its blade's data and lod/blades.gdshader bends each blade into a curve
##                     (height_m [low, high] and width_m at the root, lean 0..1 how far the tip goes
##                     over, bend 0..1 how curved). Data: VERTEX the blade's root (y = the share along
##                     the blade × its nominal height, for bounds), UV (across -1..1, along 0..1), UV2
##                     (facing 0..1, a random 0..1 for colour), COLOR (height 0..1 within height_m, lean,
##                     bend, a second random). Draw it with blades.gdshader, without culling
##   mesh              (instead of generator) a mesh resource; its own materials are kept
##
## (G14) `lods` (default true for generators): the mesh is indexed and given simplified LODs with
## ImporterMesh.generate_lods, the simplifier Godot's importer uses (deterministic, CPU, works
## headless); Godot then picks a LOD by screen size. A MultiMesh picks one LOD for its whole batch, so
## this helps most on chunked looks. `impostor` and `impostor_m` are copied onto the Scatter.


const IMPOSTOR_M := 80.0   ## (G14) default hand-over distance from mesh to impostor


static func build(id: String, asset: Dictionary, map_seed: int) -> Scatter:
	var scatter := Scatter.new()
	scatter.name = id
	scatter.id = id
	scatter.blocks_walking = asset.blocks_walking
	scatter.footprint = float(asset.footprint_radius_m)
	scatter.lies_m = float(asset.get("lies_m", 0.0))
	scatter.tags = PackedStringArray(asset.get("tags", []))
	scatter.far_color = _color(asset.far_color)
	scatter.promoted = asset.get("promoted", false)
	scatter.thing = asset.get("thing", "")
	var seed_hash := Hash64.absorb_string(map_seed, id)
	if asset.has("mesh"):
		scatter.mesh = load(asset.mesh)
	else:
		scatter.mesh = mesh(asset.generator, seed_hash, _material(_color(asset.color)))
		if asset.get("lods", true):
			scatter.mesh = with_lods(scatter.mesh)
	if asset.has("shadow_mesh"):
		scatter.shadow_mesh = load(asset.shadow_mesh)
	if asset.has("shape"):
		var shape: Dictionary = asset.shape
		match shape.kind:
			"mesh":   # a small mesh made to fit, for a thing no single simple shape fits
				scatter.shape = (load(shape.mesh) as Mesh).create_trimesh_shape()
			"convex":
				scatter.shape = scatter.mesh.create_convex_shape(true, true)
			"cylinder":
				var cylinder := CylinderShape3D.new()
				cylinder.radius = float(shape.radius_m)
				cylinder.height = float(shape.height_m)
				scatter.shape = cylinder
				scatter.shape_at = _vec3(shape.at_m)
			"box":
				var box := BoxShape3D.new()
				box.size = _vec3(shape.size_m)
				scatter.shape = box
				scatter.shape_at = _vec3(shape.at_m)
	scatter.impostor = asset.get("impostor", "none")
	scatter.impostor_m = float(asset.get("impostor_m", IMPOSTOR_M)) if scatter.impostor != "none" else 0.0
	scatter.far_impostor = asset.get("far_impostor", false)
	var ranges := default_ranges(scatter)
	scatter.visible_m = float(asset.get("visible_m", ranges.x))
	scatter.shadow_m = float(asset.get("shadow_m", ranges.y))
	if scatter.visible_m > 0.0 and (scatter.shadow_m < 0.0 or scatter.shadow_m > scatter.visible_m):
		scatter.shadow_m = scatter.visible_m
	return scatter


## Which way a thing's heavy side points: the middle of its surface (weighted by area) seen from its own
## y axis, as the turn that would bring +z there (radians, from +z toward +x). NAN where that middle is
## within 2 % of its half width from the axis: as heavy all round.
static func heavy_side(of: Mesh) -> float:
	if of == null:
		return NAN
	var sum := Vector2.ZERO
	var area := 0.0
	for s in of.get_surface_count():
		var arrays := of.surface_get_arrays(s)
		var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] else PackedInt32Array(range(v.size()))
		for i in range(0, index.size() - 2, 3):
			var a := v[index[i]]
			var b := v[index[i + 1]]
			var c := v[index[i + 2]]
			var twice := (b - a).cross(c - a).length()
			area += twice
			sum += Vector2(a.x + b.x + c.x, a.z + b.z + c.z) * (twice / 3.0)
	var box := of.get_aabb()
	if area <= 0.0 or sum.length() / area < 0.02 * maxf(box.size.x, box.size.z) * 0.5:
		return NAN
	return atan2(sum.x, sum.y)


## (G13) Default (visible_m, shadow_m) of a kind by its size (the mesh's diagonal at scale 1), for an
## asset file that doesn't say. A kind that blocks walking has no end (0): it shows until its piece
## unloads, when the far ground takes over (with a lump for the big ones, MapBaker's 2.5 m rule, which
## depends on each instance's scale, so no solid thing can fade out before its lump appears). A
## look-only kind ends at 100 m per metre of size, 200..300 m, rounded to 10 m, where the far ground's
## speckle (FarTextures) stands in. Small things stop casting first: under 1.5 m at 40 m, under 4 m
## at 120 m, bigger ones wherever they're seen (the sun's own shadow distance still applies).
static func default_ranges(scatter: Scatter) -> Vector2:
	var size := scatter.mesh.get_aabb().size.length() if scatter.mesh else 1.0
	var visible := 0.0 if scatter.blocks_walking else clampf(snappedf(100.0 * size, 10.0), 200.0, 300.0)
	var shadow := 40.0 if size < 1.5 else (120.0 if size < 4.0 else -1.0)
	return Vector2(visible, shadow)


## (G14) The same mesh, indexed, with simplified LODs per surface (materials kept). Meshes too small
## to simplify come back with no LODs, which is fine.
static func with_lods(source: Mesh) -> ArrayMesh:
	return lod_importer(source).get_mesh()


## The ImporterMesh with_lods makes its mesh from (the tests read its LODs from it).
static func lod_importer(source: Mesh) -> ImporterMesh:
	var importer := ImporterMesh.new()
	for i in source.get_surface_count():
		var tool := SurfaceTool.new()
		tool.create_from(source, i)
		tool.index()
		importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, tool.commit_to_arrays(), [], {}, source.surface_get_material(i))
	# A normal merge angle of 90 degrees: our faceted (flat-shaded) blobs have a vertex per face, which
	# the importer's 25 leaves unsimplified (no LODs at all for a 108-triangle rock); LOD 0 is untouched.
	importer.generate_lods(90.0, 60.0, [])
	return importer


## The mesh of one checked generator block, seeded by `seed_hash` (G12: the detail ring makes its
## kinds' meshes through this too).
static func mesh(g: Dictionary, seed_hash: int, material: Material) -> Mesh:
	match g.kind:
		"lumpy_blob":
			return _blob_mesh(g, Vector3.ZERO, float(g.radius_m), _vec3(g.stretch), seed_hash, material, null)
		"branching_trunk":
			return _branching(g, seed_hash, material)
		"trunk_and_crown":
			return _trunk_and_crown(g, seed_hash, material)
		"box_parts":
			return _boxes(g, material)
		"ring":
			return _ring(g, material)
		"blade_clump":
			return _blades(g, seed_hash, material)
		"blade_patch":
			return blade_patch(g, seed_hash, material)
	return null


static func _blades(g: Dictionary, seed_hash: int, material: Material) -> Mesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var width := float(g.width_m)
	var spread := float(g.spread_m)
	var lean := float(g.lean)
	for i in int(g.blades):
		var h := Hash64.absorb(seed_hash, 300 + i)
		var angle := Hash64.to_unit(Hash64.absorb(h, 0)) * TAU
		var out := Vector3(cos(angle), 0.0, sin(angle))
		var foot := out * spread * sqrt(Hash64.to_unit(Hash64.absorb(h, 1)))
		var tall := _between(g.height_m, Hash64.to_unit(Hash64.absorb(h, 2)))
		var face := angle + PI * 0.5 + (Hash64.to_unit(Hash64.absorb(h, 3)) - 0.5) * 1.2
		var side := Vector3(cos(face), 0.0, sin(face)) * width * 0.5
		var tip := foot + Vector3.UP * tall + out * tall * lean * (0.5 + 0.5 * Hash64.to_unit(Hash64.absorb(h, 4)))
		var normal := (Vector3.UP * 2.0 + out).normalized()
		for v in [foot - side, tip, foot + side]:
			surface.set_normal(normal)
			surface.set_uv(Vector2(0.0, 1.0 - v.y / maxf(tall, 0.001)))
			surface.add_vertex(v)
	surface.set_material(material)
	return surface.commit()


## The blade_patch mesh (see the list at the top): blade data per vertex, shaped by blades.gdshader.
## `wide` scales the blades' width (UV.x is ±wide): the detail ring's far cells use fewer, wider
## blades (DetailCells), so the ground stays covered for less.
static func blade_patch(g: Dictionary, seed_hash: int, material: Material, wide: float = 1.0) -> Mesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var spread := float(g.spread_m)
	var rows := maxi(int(g.segments), 1)
	var tall := float(g.height_m[1])
	var index := 0
	for i in int(g.blades):
		var h := Hash64.absorb(seed_hash, 500 + i)
		var angle := Hash64.to_unit(Hash64.absorb(h, 0)) * TAU
		# roots spread evenly over the disk (square root), so no ring or centre clustering
		var foot := Vector3(cos(angle), 0.0, sin(angle)) * spread * sqrt(Hash64.to_unit(Hash64.absorb(h, 1)))
		var facing := Hash64.to_unit(Hash64.absorb(h, 2))
		var data := Color(Hash64.to_unit(Hash64.absorb(h, 3)), Hash64.to_unit(Hash64.absorb(h, 4)),
				Hash64.to_unit(Hash64.absorb(h, 5)), Hash64.to_unit(Hash64.absorb(h, 6)))
		var rand := Hash64.to_unit(Hash64.absorb(h, 7))
		var first := index
		for r in rows:
			var t := float(r) / rows
			for across in [-wide, wide]:
				surface.set_color(data)
				surface.set_uv(Vector2(across, t))
				surface.set_uv2(Vector2(facing, rand))
				surface.set_normal(Vector3.UP)
				surface.add_vertex(foot + Vector3.UP * t * tall)
				index += 1
		surface.set_color(data)
		surface.set_uv(Vector2(0.0, 1.0))
		surface.set_uv2(Vector2(facing, rand))
		surface.set_normal(Vector3.UP)
		surface.add_vertex(foot + Vector3.UP * tall)
		index += 1
		for r in rows - 1:
			var a := first + r * 2
			surface.add_index(a)
			surface.add_index(a + 2)
			surface.add_index(a + 1)
			surface.add_index(a + 1)
			surface.add_index(a + 2)
			surface.add_index(a + 3)
		var last := first + (rows - 1) * 2
		surface.add_index(last)
		surface.add_index(index - 1)
		surface.add_index(last + 1)
	surface.set_material(material)
	return surface.commit()


static func _blob_mesh(g: Dictionary, centre: Vector3, radius: float, stretch: Vector3, seed_hash: int,
		material: Material, into: SurfaceTool) -> Mesh:
	var lumps := FastNoiseLite.new()
	lumps.seed = Hash64.absorb(seed_hash, 1) & 0x7FFFFFFF
	lumps.frequency = 1.0 / float(g.get("lump_wavelength_m", 1.1))
	lumps.fractal_type = FastNoiseLite.FRACTAL_FBM
	lumps.fractal_octaves = 2
	lumps.fractal_gain = 0.4
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = int(g.get("segments", 9))
	sphere.rings = int(g.get("rings", 5))
	var surface := into
	if surface == null:
		surface = SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_smooth_group(-1)
	var base := float(g.get("lump_base", 1.0))
	var amount := float(g.lump_amount)
	for v in sphere.get_faces():
		surface.add_vertex(centre + v * stretch * radius * (base + amount * lumps.get_noise_3dv(v)))
	if into != null:
		return null
	surface.generate_normals()
	surface.set_material(material)
	return surface.commit()


static func _branching(g: Dictionary, seed_hash: int, material: Material) -> Mesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk: Array = g.trunk_radius_m
	var segments := int(g.segments)
	_limb(surface, Transform3D(), float(trunk[0]), float(trunk[1]), float(g.height_m), segments)
	var turn0 := Hash64.to_unit(Hash64.absorb(seed_hash, 2)) * TAU
	for i in int(g.branches):
		var h := Hash64.absorb(seed_hash, 100 + i)
		var at := _between(g.branch_from_m, Hash64.to_unit(Hash64.absorb(h, 0)))
		var tilt := deg_to_rad(_between(g.branch_tilt_degrees, Hash64.to_unit(Hash64.absorb(h, 1))))
		var length := _between(g.branch_length_m, Hash64.to_unit(Hash64.absorb(h, 2)))
		var from := Transform3D(Basis(Vector3.UP, turn0 + i * 2.4), Vector3.UP * at)
		_limb(surface, from.rotated_local(Vector3.RIGHT, tilt), float(g.branch_radius_m[0]), float(g.branch_radius_m[1]),
				length, segments)
	surface.set_material(material)
	return surface.commit()


static func _trunk_and_crown(g: Dictionary, seed_hash: int, material: Material) -> Mesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk: Array = g.trunk_radius_m
	_limb(surface, Transform3D(), float(trunk[0]), float(trunk[1]), float(g.height_m), int(g.segments))
	surface.set_material(material)
	var mesh := surface.commit()
	var crown := SurfaceTool.new()
	crown.begin(Mesh.PRIMITIVE_TRIANGLES)
	crown.set_smooth_group(-1)
	var radius := float(g.crown_radius_m)
	var blobs := int(g.crown_blobs)
	for i in blobs:
		var h := Hash64.absorb(seed_hash, 200 + i)
		var centre := Vector3.UP * float(g.crown_at_m)
		var size := radius
		if i > 0:   # the first blob sits in the middle, the others around it, smaller
			var angle := Hash64.to_unit(Hash64.absorb(h, 0)) * TAU
			centre += Vector3(cos(angle), 0.0, sin(angle)) * radius * 0.55 \
					+ Vector3.UP * radius * (Hash64.to_unit(Hash64.absorb(h, 1)) - 0.5) * 0.6
			size = radius * (0.55 + 0.25 * Hash64.to_unit(Hash64.absorb(h, 2)))
		_blob_mesh(g, centre, size, _vec3(g.crown_stretch), h, null, crown)
	crown.generate_normals()
	crown.set_material(_material(_color(g.crown_color)))
	return crown.commit(mesh)


static func _boxes(g: Dictionary, material: Material) -> Mesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for part: Dictionary in g.parts:
		var box := BoxMesh.new()
		box.size = _vec3(part.size_m)
		surface.append_from(box, 0, Transform3D(Basis(), _vec3(part.at_m)))
	surface.set_material(material)
	return surface.commit()


static func _ring(g: Dictionary, material: Material) -> Mesh:
	var big := float(g.radius_m)
	var tube := float(g.tube_m)
	var around: int = int(g.segments)
	var sides: int = int(g.sides)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var point := func(i: int, k: int) -> Vector3:
		var a := TAU * i / around
		var b := TAU * k / sides
		var r := big + tube * cos(b)
		return Vector3(r * cos(a), tube + tube * sin(b), r * sin(a))
	for i in around:
		for k in sides:
			var p00: Vector3 = point.call(i, k)
			var p10: Vector3 = point.call(i + 1, k)
			var p01: Vector3 = point.call(i, k + 1)
			var p11: Vector3 = point.call(i + 1, k + 1)
			for v in [p00, p10, p01, p10, p11, p01]:   # clockwise seen from outside (Godot front faces)
				surface.add_vertex(v)
	surface.generate_normals()
	surface.set_material(material)
	return surface.commit()


static func _limb(surface: SurfaceTool, at: Transform3D, thick: float, thin: float, length: float, segments: int) -> void:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = thick
	mesh.top_radius = thin
	mesh.height = length
	mesh.radial_segments = segments
	mesh.rings = 0
	surface.append_from(mesh, 0, at.translated_local(Vector3.UP * length * 0.5))


static func _between(pair: Array, u: float) -> float:
	return lerpf(float(pair[0]), float(pair[1]), u)


static func _vec3(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))


static func _color(value: Array) -> Color:
	return Color(float(value[0]), float(value[1]), float(value[2]))


static func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 1.0
	return material
