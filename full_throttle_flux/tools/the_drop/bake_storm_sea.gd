extends SceneTree
## The second half of make_storm_sea.py: turns what it worked out into what the game loads in a storm.
##
##   godot --headless --path . -s res://tools/the_drop/bake_storm_sea.gd
##
## Out: scenes/tracks/the_drop/land/sea/drop_storm_sea.res. drop_sea_map.res isn't touched.

const IN := "res://.godot/the_drop_sea"
const OUT := "res://scenes/tracks/the_drop/land/sea/drop_storm_sea.res"
const DropStormMap := preload("res://scenes/tracks/the_drop/land/sea/drop_storm_map.gd")


func _initialize() -> void:
	await process_frame
	var about: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(IN + "/storm.json"))
	var map := DropStormMap.new()
	var side := int(about.side)
	var image := Image.create_from_data(side, side, false, Image.FORMAT_RGBAF, FileAccess.get_file_as_bytes(IN + "/storm_places.f32"))
	image.convert(Image.FORMAT_RGBAH)
	map.places = ImageTexture.create_from_image(image)
	var n := int(about.shelter_side)
	var open := FileAccess.get_file_as_bytes(IN + "/storm_open.u8")
	var halves: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
	for half in 2:
		halves[half].resize(n * n * 4)
		for k in n * n:
			for c in 4:
				halves[half][k * 4 + c] = open[k * 8 + half * 4 + c]
	map.open_a = ImageTexture.create_from_image(Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, halves[0]))
	map.open_b = ImageTexture.create_from_image(Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, halves[1]))
	var numbers := FileAccess.get_file_as_bytes(IN + "/storm_steep.f32").to_float32_array()
	for k in range(0, numbers.size(), 5):
		map.steep.append(Vector4(numbers[k], numbers[k + 1], numbers[k + 2], numbers[k + 3]))
		map.wall_tops.append(numbers[k + 4])
	var err := ResourceSaver.save(map, OUT, ResourceSaver.FLAG_COMPRESS)
	print("STORM SEA BAKED: %d steep places, %s, %.1f MB" % [map.steep.size(), error_string(err), FileAccess.get_file_as_bytes(OUT).size() / 1048576.0])
	quit()
