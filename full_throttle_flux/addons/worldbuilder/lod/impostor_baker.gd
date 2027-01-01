class_name ImpostorBaker
extends RefCounted
## (G14) Makes the impostors of a map's kinds (TDD 14 "Impostors"): for every Scatter whose asset asks
## for one (`impostor` "octahedral" or "card"), an albedo atlas and a normal + coverage atlas of views
## of its mesh, captured in the running game with SubViewports (never raw RenderingDevice drawing),
## cached in the user folder (not committed: they don't affect gameplay), and handed to the Scatter
## as `impostor_material` (impostor.gdshader) and `impostor_mesh` (a quad). StreamedMap then gives
## each chunk of the kind an impostor MultiMesh and ends the mesh where the impostor takes over.
##
## Capture: one SubViewport per atlas, its own World3D, an orthographic camera looking down -z with no
## turn, and one copy of the mesh per frame laid out in a grid, each turned by the inverse of its
## frame's camera basis (frame_basis(frame_direction(cell))) so the fixed camera sees it from that
## direction, each in its own square of 2 × radius (the mesh's bounding sphere round its AABB centre).
## So a whole atlas is one render. Both atlases render the same frame, at SUPERSAMPLE × the size, and
## are shrunk (antialiasing). The albedo pass is opaque over the asset's mean colour (so mipmaps don't
## bleed black); the normal pass is transparent, and its alpha is the coverage the impostor cuts by.
## No depth atlas (cut: no parallax or depth offset needs it yet).
##
## Textured surfaces: a ShaderMaterial whose shader includes impostor_capture.gdshaderinc (it has an
## `impostor_pass` uniform) is captured as it is, on a copy with impostor_pass 1 (colour) or 2
## (normals), so its own textures and alpha cut make the atlas; the capture world has no lights and
## no ambient, so only the emission it writes counts. Other surfaces keep the flat colour. For a mesh
## with any such surface the albedo pass is transparent too, and the background it is laid over is
## the mean of the captured colour instead of the materials' colours.
##
## Headless (the dummy renderer can't render), `bake` does nothing and returns at once: kinds keep
## their meshes with no impostor, which is the path the tests take.

const FRAMES := 6          ## octahedral: 6 × 6 = 36 views from above the horizon
const CARD_FRAMES := 8     ## card: 8 views round the horizon
const FRAME_PX := 128
const SUPERSAMPLE := 2
const VERSION := 3         ## bump when the capture changes, so caches are remade (3: rims un-premultiplied, clean foliage 2)
const SHADER := preload("res://addons/worldbuilder/lod/impostor.gdshader")
const CAPTURE := preload("res://addons/worldbuilder/lod/impostor_capture.gdshader")

## What the last bake did: {made, loaded, seconds, bytes} (bytes: both atlases with mipmaps, all kinds).
static var last := {}


## Whether impostors can be made here (a real renderer).
static func can_capture() -> bool:
	return DisplayServer.get_name() != "headless" and RenderingServer.get_rendering_device() != null


## Makes (or loads from `folder`) every impostor `map`'s kinds ask for. `parent` is any node in the
## tree to hang the SubViewports from for the few frames a capture takes. Await it.
static func bake(map: StreamedMap, parent: Node, folder: String) -> Dictionary:
	var started := Time.get_ticks_usec()
	last = {"made": 0, "loaded": 0, "seconds": 0.0, "bytes": 0}
	if not can_capture() or map == null:
		return last
	DirAccess.make_dir_recursive_absolute(folder)
	for about in map.scatters:
		if about.impostor == "none" or about.mesh == null:
			continue
		var card: bool = about.impostor == "card"
		var path := folder.path_join("%s_%s.res" % [about.id, _key(about.mesh, card)])
		var atlases: Array[Image] = []
		if ResourceLoader.exists(path):
			var saved := load(path) as ImpostorAtlas
			if saved and saved.albedo and saved.normal:
				atlases = [saved.albedo, saved.normal]
				last.loaded += 1
		if atlases.is_empty():
			atlases = await capture(about.mesh, card, parent)
			var keep := ImpostorAtlas.new()
			keep.albedo = atlases[0]
			keep.normal = atlases[1]
			ResourceSaver.save(keep, path)
			last.made += 1
		last.bytes += atlases[0].get_data_size() + atlases[1].get_data_size()
		_hand_over(about, atlases, card)
		map.set_handover(about)
	last.seconds = (Time.get_ticks_usec() - started) / 1e6
	return last


## The cache key: the mesh's vertices and the capture settings, so a changed asset gets a new atlas.
static func _key(mesh: Mesh, card: bool) -> String:
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(("v%d %s %d %d %d" % [VERSION, card, FRAMES, CARD_FRAMES, FRAME_PX]).to_utf8_buffer())
	for i in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(i)
		hashing.update((arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).to_byte_array())
		var material := mesh.surface_get_material(i)
		if material is BaseMaterial3D:
			hashing.update(var_to_bytes((material as BaseMaterial3D).albedo_color))
		elif captures_itself(material):
			var sm := material as ShaderMaterial
			hashing.update(sm.shader.code.to_utf8_buffer())
			for u in sm.shader.get_shader_uniform_list():
				if String(u.name).begins_with("wind_") or String(u.name).begins_with("wb_"):
					continue   # the weather (Wind.apply), the hand-over and casting (StreamedMap.set_handover, set_cast) don't change what is captured
				var v: Variant = sm.get_shader_parameter(u.name)
				hashing.update((v.resource_path if v is Resource else var_to_str(v)).to_utf8_buffer())
	return hashing.finish().hex_encode().substr(0, 16)


## Whether a surface material takes part in the capture itself (includes impostor_capture.gdshaderinc).
static func captures_itself(material: Material) -> bool:
	if not material is ShaderMaterial or (material as ShaderMaterial).shader == null:
		return false
	for u in (material as ShaderMaterial).shader.get_shader_uniform_list():
		if u.name == "impostor_pass":
			return true
	return false


static func _textured(mesh: Mesh) -> bool:
	for i in mesh.get_surface_count():
		if captures_itself(mesh.surface_get_material(i)):
			return true
	return false


## Frame `cell`'s view direction in the asset's own axes (keep in step with impostor.gdshader).
static func frame_direction(cell: Vector2i, card: bool) -> Vector3:
	if card:
		var a := TAU * cell.x / CARD_FRAMES
		return Vector3(sin(a), 0.0, cos(a))
	var t := Vector2(cell) / float(FRAMES - 1) * 2.0 - Vector2.ONE
	var p := Vector2(t.x + t.y, t.x - t.y) * 0.5
	return Vector3(p.x, 1.0 - absf(p.x) - absf(p.y), p.y).normalized()


## The camera basis that looks at the asset from `z` (keep in step with impostor.gdshader).
static func frame_basis(z: Vector3) -> Basis:
	var x := Vector3.RIGHT if absf(z.y) > 0.999 else Vector3.UP.cross(z).normalized()
	return Basis(x, z.cross(x), z)


## The middle and bounding radius of what's captured.
static func bounds(mesh: Mesh) -> Array:
	var box := mesh.get_aabb()
	var centre := box.get_center()
	var radius := 0.0
	for i in mesh.get_surface_count():
		for v: Vector3 in mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]:
			radius = maxf(radius, v.distance_to(centre))
	return [centre, maxf(radius * 1.02, 0.01)]


## Renders both atlases of `mesh` ([albedo RGB8 sRGB with mipmaps, normal + coverage RGBA8 with
## mipmaps]). A few frames.
static func capture(mesh: Mesh, card: bool, parent: Node) -> Array[Image]:
	var columns := CARD_FRAMES if card else FRAMES
	var rows := 1 if card else FRAMES
	var b := bounds(mesh)
	var mean := _mean_color(mesh)
	var textured := _textured(mesh)
	var views: Array[SubViewport] = [_stage(mesh, card, columns, rows, b, false, mean, textured),
		_stage(mesh, card, columns, rows, b, true, mean, textured)]
	for view in views:
		parent.add_child(view)
		view.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var out: Array[Image] = []
	for k in 2:
		var image := views[k].get_texture().get_image()
		image.convert(Image.FORMAT_RGBA8)
		image.resize(columns * FRAME_PX, rows * FRAME_PX, Image.INTERPOLATE_CUBIC)
		if k == 0 and textured:
			_lay_over_mean(image)
		if k == 1:
			_unpremultiply_normals(image)
		if k == 0:
			image.convert(Image.FORMAT_RGB8)
		image.generate_mipmaps()
		out.append(image)
		views[k].queue_free()
	return out


## One capture viewport: copies of the mesh in a grid, all in the given pass's material.
static func _stage(mesh: Mesh, card: bool, columns: int, rows: int, b: Array, normals: bool, mean: Color,
		textured: bool = false) -> SubViewport:
	var centre: Vector3 = b[0]
	var radius: float = b[1]
	var view := SubViewport.new()
	view.own_world_3d = true
	view.transparent_bg = normals or textured
	view.size = Vector2i(columns, rows) * FRAME_PX * SUPERSAMPLE
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.msaa_3d = Viewport.MSAA_DISABLED
	var environment := Environment.new()
	environment.background_mode = Environment.BG_CLEAR_COLOR if normals or textured else Environment.BG_COLOR
	environment.background_color = mean
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	# no light but emission (materials capturing themselves are lit materials writing EMISSION)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.size = rows * 2.0 * radius
	camera.near = 0.01
	camera.far = radius * 8.0
	camera.position = Vector3(0.0, 0.0, radius * 4.0)
	camera.environment = environment
	view.add_child(camera)
	var materials: Array[ShaderMaterial] = []
	for i in mesh.get_surface_count():
		var source := mesh.surface_get_material(i)
		if captures_itself(source):
			var own := source.duplicate() as ShaderMaterial
			own.set_shader_parameter(&"impostor_pass", 2 if normals else 1)
			own.set_shader_parameter(&"wb_handover", Vector4.ZERO)   # every tree whole in the capture
			materials.append(own)
			continue
		var m := ShaderMaterial.new()
		m.shader = CAPTURE
		m.set_shader_parameter(&"normals", normals)
		m.set_shader_parameter(&"albedo", (source as BaseMaterial3D).albedo_color if source is BaseMaterial3D else mean)
		materials.append(m)
	for j in rows:
		for i in columns:
			var cell := Vector2i(i, j)
			var basis := frame_basis(frame_direction(cell, card))
			var at := Vector3((i + 0.5) * 2.0 * radius - columns * radius, rows * radius - (j + 0.5) * 2.0 * radius, 0.0)
			var copy := MeshInstance3D.new()
			copy.mesh = mesh
			for s in materials.size():
				copy.set_surface_override_material(s, materials[s])
			copy.transform = Transform3D(basis.transposed(), at) * Transform3D(Basis(), -centre)
			copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			view.add_child(copy)
	return view


## (Clean foliage 2) After the shrink, a normal texel on the rim holds normal × coverage, which reads as a normal
## turned away from the eye and down, and lit the rim pale. Divided back out; uncovered texels face the eye, so the
## mipmaps fade toward a neutral normal instead of a wrong one.
static func _unpremultiply_normals(image: Image) -> void:
	for y in image.get_height():
		for x in image.get_width():
			var c := image.get_pixel(x, y)
			if c.a < 0.004:
				image.set_pixel(x, y, Color(0.5, 0.5, 1.0, 0.0))
			elif c.a < 0.999:
				image.set_pixel(x, y, Color(minf(c.r / c.a, 1.0), minf(c.g / c.a, 1.0), minf(c.b / c.a, 1.0), c.a))


## A transparent albedo capture laid over the mean of its covered texels (so mipmaps fade into the
## asset's own colour, not black). After the shrink, edge texels hold colour × coverage: (clean foliage 2) they
## get their own colour back (÷ coverage) rather than a share of the mean, which drew a pale rim.
static func _lay_over_mean(image: Image) -> void:
	var sum := Color(0, 0, 0, 0)
	var n := 0
	var w := image.get_width()
	var h := image.get_height()
	for y in h:
		for x in w:
			var c := image.get_pixel(x, y)
			if c.a > 0.99:
				sum += c
				n += 1
	var mean := Color(sum.r / n, sum.g / n, sum.b / n) if n > 0 else Color(0.5, 0.5, 0.5)
	for y in h:
		for x in w:
			var c := image.get_pixel(x, y)
			if c.a >= 0.02:
				image.set_pixel(x, y, Color(minf(c.r / c.a, 1.0), minf(c.g / c.a, 1.0), minf(c.b / c.a, 1.0), 1.0))
				continue
			var k := 1.0 - clampf(c.a, 0.0, 1.0)
			image.set_pixel(x, y, Color(minf(c.r + mean.r * k, 1.0), minf(c.g + mean.g * k, 1.0), minf(c.b + mean.b * k, 1.0), 1.0))


## The surfaces' colours weighted by their vertex counts: the background the albedo is cut from.
static func _mean_color(mesh: Mesh) -> Color:
	var sum := Color(0, 0, 0, 0)
	var total := 0.0
	for i in mesh.get_surface_count():
		var source := mesh.surface_get_material(i)
		var c: Color = (source as BaseMaterial3D).albedo_color if source is BaseMaterial3D else Color(0.5, 0.5, 0.5)
		var n := float(mesh.surface_get_array_len(i))
		sum += c * n
		total += n
	return (sum / maxf(total, 1.0)) if total > 0.0 else Color(0.5, 0.5, 0.5)


## Gives the Scatter its impostor material and quad.
static func _hand_over(about: Scatter, atlases: Array[Image], card: bool) -> void:
	var b := bounds(about.mesh)
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter(&"albedo_atlas", ImageTexture.create_from_image(atlases[0]))
	material.set_shader_parameter(&"normal_atlas", ImageTexture.create_from_image(atlases[1]))
	material.set_shader_parameter(&"frames", CARD_FRAMES if card else FRAMES)
	material.set_shader_parameter(&"card", card)
	material.set_shader_parameter(&"centre", b[0])
	material.set_shader_parameter(&"radius", b[1])
	about.impostor_material = material
	about.impostor_mesh = quad(b[0], b[1])
	about.impostor_hands_over = hands_over(about.mesh)
	if about.impostor_hands_over and not about.mesh.has_meta(&"own_materials"):
		about.mesh = own_materials(about.mesh)


## (Clean foliage 2) A copy of `mesh` with its own copies of its surface materials (sharing shaders and textures), so a
## kind's hand-over distance (StreamedMap.set_handover) can't reach another kind that uses the same mesh or material.
static func own_materials(mesh: Mesh) -> Mesh:
	var copy := mesh.duplicate() as Mesh
	for i in copy.get_surface_count():
		var m := copy.surface_get_material(i)
		if m:
			copy.surface_set_material(i, m.duplicate())
	copy.set_meta(&"own_materials", true)
	return copy


## (Clean foliage 2) Whether every surface of `mesh` hands over tree by tree (its shader includes handover.gdshaderinc).
static func hands_over(mesh: Mesh) -> bool:
	if mesh == null or mesh.get_surface_count() == 0:
		return false
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i) as ShaderMaterial
		if m == null or m.shader == null or not m.shader.code.contains("lod/handover.gdshaderinc"):
			return false
	return true


## A unit quad (UV (0, 0) top left) whose bounds are the asset's sphere box, so culling and the
## visibility range's middle are right however the shader turns it.
static func quad(centre: Vector3, radius: float) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 0.5, 0), Vector3(0.5, 0.5, 0), Vector3(0.5, -0.5, 0), Vector3(-0.5, -0.5, 0)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(centre - Vector3.ONE * radius, Vector3.ONE * radius * 2.0)
	return mesh
