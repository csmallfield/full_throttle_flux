extends SceneTree
## Turns make_trees.py's work folder into what the game loads, with no import step:
##   godot --headless --path . -s res://tools/the_drop/trees/build_trees.gd -- <work folder> [id ...]
## For each tree, in scenes/tracks/the_drop/assets/forest/<id>/: <id>.tres (a DropTree), <id>.tscn (one tree to place by
## hand), <id>_{near,mid,wide,far}.res and <id>_shadow_{near,far}.res (meshes, their materials inside), and five BC7 textures.

const TO := "res://scenes/tracks/the_drop/assets/forest/"
const SHARED := TO + "shared/"
const NAMES: Array[String] = ["near", "mid", "wide"]
## Where near, mid and wide hand on (metres) for a 25 m tree; smaller trees sooner, by the square root of their height.
const ENDS: Array[float] = [60.0, 130.0, 200.0]
## The small one is made of twigs, not boughs, and keeps them longer.
const ENDS_OF := {"td_forest_SpruceArctic": [45.0, 80.0, 115.0]}
const SHADOW_ENDS: Array[float] = [220.0, 1700.0]
const CROSS := 26.0
const SPREAD := 24.0
## Where the coverage is cut (0.5: as painted): lower is fuller. The last mesh, whose thin cards lose the most, and the flat
## picture are filled up to the same width, or the crown would jump as one becomes the other (test_trees.gd pop, match_far.py).
const CUTS := [0.5, 0.45, 0.30, 0.38]
## snow_amount of the kinds that differ from the shader's own 0.55: narrow crowns turn all white sooner.
const SNOW_OF := {"td_forest_SpruceArctic": 0.40, "td_forest_SpruceBlack": 0.46}
## Light the flat picture takes from every side: a thin crown lets more through (match_far.py).
const ALL_ROUND := {"td_forest_SpruceArctic": 0.38}
## How much the bare trunk is widened in the flat picture's mipmaps, where it differs from 1.3: a thin one breaks into dashes.
const TRUNKS := {"td_forest_SpruceBlack": 1.7}
const CUTS_OF := {"td_forest_PineLodgepole": [0.5, 0.40, 0.14, 0.36], "td_forest_SpruceArctic": [0.42, 0.33, 0.30, 0.30]}


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var ids: Array[String] = []
	for i in range(1, args.size()):
		ids.append(args[i])
	if ids.is_empty():
		for f in DirAccess.get_files_at(args[0]):
			if f.ends_with(".json"):
				ids.append(f.get_basename())
	for id in ids:
		_build(args[0], id)
	quit()


func _build(from: String, id: String) -> void:
	var about: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(from.path_join(id + ".json")))
	var to := TO + id + "/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(to))
	var maps := {}
	var frames := []
	var trunk: float = TRUNKS.get(id, 1.3)
	for row in 3:
		for column in 16:
			for band in 8:            # by height: the bare trunk and the tip would lose to the crown
				frames.append([column * 64, row * 341 + roundi(band * 42.625), 64, 43, [0.7, 0.8, 0.9, 0.9, 0.9, 1.1, trunk, trunk][band]])
	for map in ["color", "data", "far_color", "far_data", "far_snow"]:
		maps[map] = _texture(from.path_join("%s_%s.png" % [id, map]), to + "%s_%s.res" % [id, map], {"color": about.pictures, "far_color": frames}.get(map, []))
	var bytes := FileAccess.get_file_as_bytes(from.path_join(id + ".bin"))
	var tree := DropTree.new()
	tree.height = about.height_m
	tree.radius = about.radius_m
	var nearer := clampf(sqrt(tree.height / 25.0), 0.5, 1.05)
	var ends: Array = ENDS_OF.get(id, ENDS.map(func(m: float) -> float: return roundf(m * nearer)))
	tree.ends = PackedFloat32Array(ends)
	tree.shadow_ends = PackedFloat32Array(SHADOW_ENDS)
	tree.slack = (CROSS + SPREAD) * 0.5
	var at := 0
	var counts: Array[int] = []
	for l in about.levels.size():
		var n := int(about.levels[l][0])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _vectors(bytes, at, n); at += n * 12
		arrays[Mesh.ARRAY_NORMAL] = _vectors(bytes, at, n); at += n * 12
		arrays[Mesh.ARRAY_TANGENT] = bytes.slice(at, at + n * 16).to_float32_array(); at += n * 16
		arrays[Mesh.ARRAY_TEX_UV] = bytes.slice(at, at + n * 8).to_vector2_array(); at += n * 8
		arrays[Mesh.ARRAY_COLOR] = bytes.slice(at, at + n * 16).to_color_array(); at += n * 16
		arrays[Mesh.ARRAY_INDEX] = bytes.slice(at, at + int(about.levels[l][1]) * 4).to_int32_array(); at += int(about.levels[l][1]) * 4
		counts.append(int(about.levels[l][1]) / 3)
		var material := _material("td_forest_tree", tree, {"color_tex": maps.color, "data_tex": maps.data, "wb_leaf_edge": 1.0,
				"lod_from": ends[l - 1] if l > 0 else 0.0, "lod_to": ends[l], "wind_amount": 1.0 if l < 2 else 0.0}, id)
		tree.looks.append(_mesh(arrays, material, to + "%s_%s.res" % [id, NAMES[l]]))
	var quad := []
	quad.resize(Mesh.ARRAY_MAX)
	quad[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 1, 0), Vector3(0.5, 1, 0), Vector3(0.5, 0, 0), Vector3(-0.5, 0, 0)])
	quad[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	quad[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	quad[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	tree.looks.append(_mesh(quad, _material("td_forest_far", tree, {"color_tex": maps.far_color, "data_tex": maps.far_data, "snow_tex": maps.far_snow, "wb_leaf_edge": 1.0,
			"lod_from": ends[2], "wind_amount": 0.0, "tree_radius": tree.radius, "all_round": ALL_ROUND.get(id, 0.13)}, id), to + "%s_far.res" % id,
			AABB(Vector3(-tree.radius, 0, -tree.radius), Vector3(tree.radius * 2, tree.height, tree.radius * 2))))
	for s in about.shadows.size():
		var n := int(about.shadows[s][0])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _vectors(bytes, at, n); at += n * 12
		arrays[Mesh.ARRAY_INDEX] = bytes.slice(at, at + int(about.shadows[s][1]) * 4).to_int32_array(); at += int(about.shadows[s][1]) * 4
		var material := ShaderMaterial.new()
		material.shader = load(SHARED + "td_forest_shadow.gdshader")
		material.set_shader_parameter("lod_from", SHADOW_ENDS[0] if s == 1 else 0.0)
		material.set_shader_parameter("lod_to", SHADOW_ENDS[s])
		tree.shadows.append(_mesh(arrays, material, to + "%s_shadow_%s.res" % [id, ["near", "far"][s]]))
	ResourceSaver.save(tree, to + id + ".tres")
	_scene(load(to + id + ".tres"), to, id)
	print("%s: %.1f m, triangles %s, hands on at %s m" % [id, tree.height, counts, ends])


## One tree to place by hand: every look as a node, the shaders choosing between them as in the forest.
func _scene(tree: DropTree, to: String, id: String) -> void:
	var root := Node3D.new()
	root.name = id
	var box := AABB(Vector3(-tree.radius, -1, -tree.radius), Vector3(tree.radius * 2, tree.height + 1, tree.radius * 2))
	var reach := box.size.length() * 0.5
	for i in tree.looks.size() + tree.shadows.size():
		var one := MeshInstance3D.new()
		var casts := i >= tree.looks.size()
		var k := i - tree.looks.size()
		one.name = ["Shadow_near", "Shadow_far"][k] if casts else ["Near", "Mid", "Wide", "Far"][i]
		one.mesh = tree.shadows[k] if casts else tree.looks[i]
		one.custom_aabb = box
		one.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		one.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if casts else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var band := tree.band(i) if not casts else Vector2(maxf(tree.shadow_ends[k - 1] - tree.slack, 0.0) if k > 0 else 0.0, tree.shadow_ends[k] + tree.slack)
		one.visibility_range_begin = maxf(band.x - reach, 0.0)
		one.visibility_range_end = band.y + reach if band.y > 0.0 else 0.0
		root.add_child(one)
		one.owner = root
	var scene := PackedScene.new()
	scene.pack(root)
	ResourceSaver.save(scene, to + id + ".tscn")
	root.free()


func _material(shader: String, tree: DropTree, values: Dictionary, id: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(SHARED + shader + ".gdshader")
	values.merge({"tree_height": tree.height, "lod_cross": CROSS, "lod_spread": SPREAD})
	values["snow_amount"] = SNOW_OF.get(id, 0.55)
	values["alpha_cut"] = CUTS_OF.get(id, CUTS)[tree.looks.size()]
	for k in values:
		m.set_shader_parameter(k, values[k])
	return m


func _mesh(arrays: Array, material: Material, path: String, box := AABB()) -> Mesh:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	if box.has_volume():
		mesh.custom_aabb = box
	ResourceSaver.save(mesh, path, ResourceSaver.FLAG_COMPRESS)
	mesh.take_over_path(path)
	return mesh


func _vectors(bytes: PackedByteArray, at: int, n: int) -> PackedVector3Array:
	return bytes.slice(at, at + n * 12).to_vector3_array()


func _texture(from: String, to: String, pictures: Array) -> Texture2D:
	var image := Image.load_from_file(from)
	image.convert(Image.FORMAT_RGBA8)
	image.generate_mipmaps()
	var is_color := not pictures.is_empty()
	if is_color:
		image = _keep_cover(image, pictures)
	image.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_SRGB if is_color else Image.COMPRESS_SOURCE_GENERIC)
	var texture := ImageTexture.create_from_image(image)
	ResourceSaver.save(texture, to, ResourceSaver.FLAG_COMPRESS)
	texture.take_over_path(to)
	return texture


## Scales the coverage of each picture in each mip so as much of it passes the cut as at full size: far trees neither thin out
## nor clot. By picture, because long thin ones lose far more to the mips than round ones.
func _keep_cover(image: Image, pictures: Array) -> Image:
	var before := image.get_data()
	var data := before.duplicate()
	var wide := image.get_width()
	for p in pictures:
		var want := 0.0
		for level in image.get_mipmap_count() + 1:
			var from := image.get_mipmap_offset(level)
			var across := maxi(wide >> level, 1)
			var size := float(1 << level)
			var x0 := floori(p[0] / size)
			var x1 := mini(ceili((p[0] + p[2]) / size), across)
			var y0 := floori(p[1] / size)
			var y1 := mini(ceili((p[1] + p[3]) / size), across)
			var counts := PackedInt32Array()
			counts.resize(256)
			for y in range(y0, y1):
				for x in range(x0, x1):
					counts[before[from + (y * across + x) * 4 + 3]] += 1
			if level == 0:
				for v in range(128, 256):
					want += counts[v]
				# p[4]: a trunk a texel wide never fills one and gets more, or it breaks into dashes; the tip less, to stay a point
				if p.size() > 4:
					want *= p[4]
				continue
			var above := 0
			var cut := 255
			while cut > 12 and above < want / (size * size):
				above += counts[cut]
				cut -= 1
			for y in range(y0, y1):
				for x in range(x0, x1):
					var i := from + (y * across + x) * 4 + 3
					data[i] = maxi(data[i], mini(int(before[i] * 128.0 / minf(cut, 128)), 255))
	return Image.create_from_data(wide, image.get_height(), true, Image.FORMAT_RGBA8, data)
