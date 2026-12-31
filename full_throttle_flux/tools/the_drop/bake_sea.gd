extends SceneTree
## Step 5 of The Drop's land: turns what make_sea.py worked out into what the game loads.
##
##   godot --headless --path . -s res://tools/the_drop/bake_sea.gd
##
## Out, both in scenes/tracks/the_drop/land/sea/:
##   drop_sea_map.res   the sea's mesh, its depths, shores and shelter, and the picture of the land it mirrors
##   drop_ice.scn       the ice foot along the shore and the floes, in squares

const IN := "res://.godot/the_drop_sea"
const OUT := "res://scenes/tracks/the_drop/land/sea"
const DropSeaMap := preload("res://scenes/tracks/the_drop/land/sea/drop_sea_map.gd")
const WaterSurfaces := preload("res://addons/worldbuilder/water/water_surfaces.gd")
const FOOT_END := 2600.0        ## Beyond this a kind isn't drawn, metres.
const FLOES_END := 6000.0
const SMALL_END := 900.0


func _initialize() -> void:
	await process_frame
	var about: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(IN + "/about.json"))
	_sea(about)
	_ice(about)
	quit()


func _bytes(file: String) -> PackedByteArray:
	return FileAccess.get_file_as_bytes(IN.path_join(file))


func _sea(about: Dictionary) -> void:
	var map := DropSeaMap.new()
	map.level = about.level
	map.size = about.size_m
	map.corner = Vector2.ONE * -0.5 * float(about.size_m)
	var side := int(about.side)
	var image := Image.create_from_data(side, side, false, Image.FORMAT_RGBAF, _bytes("places.f32"))
	image.convert(Image.FORMAT_RGBAH)
	map.places = ImageTexture.create_from_image(image)
	var n := int(about.shelter_side)
	var open := _bytes("open.u8")
	var halves: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
	for half in 2:
		halves[half].resize(n * n * 4)
		for k in n * n:
			for c in 4:
				halves[half][k * 4 + c] = open[k * 8 + half * 4 + c]
	map.open_a = ImageTexture.create_from_image(Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, halves[0]))
	map.open_b = ImageTexture.create_from_image(Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, halves[1]))
	var px := int(about.mirror_px)
	image = Image.create_from_data(px, px, false, Image.FORMAT_RGBAF, _bytes("land.f32"))
	image.convert(Image.FORMAT_RGBAH)
	map.land = ImageTexture.create_from_image(image)
	map.land_size = about.mirror_m
	var deck: Array = about.deck_at
	map.deck = ImageTexture.create_from_image(Image.create_from_data(int(deck[2]), int(deck[3]), false, Image.FORMAT_L8, _bytes("deck.u8")))
	map.deck_at = Vector4(deck[0], deck[1], deck[2], deck[3])
	map.deck_most = about.deck_m
	var points := 0
	for part in WaterSurfaces.sea_parts():
		var from := part.surface_get_arrays(0)
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		for what: int in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_INDEX]:
			arrays[what] = from[what]
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		map.parts.append(mesh)
		points += from[Mesh.ARRAY_VERTEX].size()
	_save(map, "drop_sea_map.res", "%d points in the sea's mesh" % points)


func _ice(about: Dictionary) -> void:
	var top := Node3D.new()
	top.name = "Ice"
	var foot: Material = load(OUT + "/drop_ice_foot.tres")
	var floe: Material = load(OUT + "/drop_floe.tres")
	var triangles := 0
	for piece: Dictionary in about.pieces:
		var numbers := _bytes(piece.name + ".vtx").to_float32_array()
		var each := int(piece.numbers)
		var vertices := PackedVector3Array()
		var normals := PackedVector3Array()
		var custom := PackedFloat32Array()
		var colors := PackedColorArray()
		var middle := Vector3.ZERO
		for k in int(piece.vertices):
			var a := k * each
			vertices.append(Vector3(numbers[a], numbers[a + 1], numbers[a + 2]))
			normals.append(Vector3(numbers[a + 3], numbers[a + 4], numbers[a + 5]).normalized())
			if each > 6:
				custom.append_array(numbers.slice(a + 6, a + 10))
				colors.append(Color(numbers[a + 10], numbers[a + 11], 0.0))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_INDEX] = _bytes(piece.name + ".idx").to_int32_array()
		if each > 6:
			arrays[Mesh.ARRAY_CUSTOM0] = custom
			arrays[Mesh.ARRAY_COLOR] = colors
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) if each > 6 else 0)
		mesh.surface_set_material(0, foot if piece.kind == "foot" else floe)
		var look := MeshInstance3D.new()
		look.name = piece.name
		look.mesh = mesh
		if piece.kind != "foot":
			look.position.y = float(about.level)
			look.custom_aabb = mesh.get_aabb().grow(1.5)
			look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF     # they lie too low for one to show
		look.visibility_range_end = {"foot": FOOT_END, "floes": FLOES_END, "small": SMALL_END}[piece.kind]
		look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		top.add_child(look)
		look.owner = top
		triangles += arrays[Mesh.ARRAY_INDEX].size() / 3
	var packed := PackedScene.new()
	packed.pack(top)
	_save(packed, "drop_ice.scn", "%d meshes, %d triangles" % [top.get_child_count(), triangles])
	top.free()


func _save(what: Resource, file: String, about: String) -> void:
	var path := OUT.path_join(file)
	var err := ResourceSaver.save(what, path, ResourceSaver.FLAG_COMPRESS)
	print("SEA BAKED: %s, %s, %s, %.1f MB" % [file, about, error_string(err), FileAccess.get_file_as_bytes(path).size() / 1048576.0])
