extends SceneTree
## Gives the cloud noise its smaller copies (each texel the mean of eight), which the sky's shader reads for light and for far clouds. Run once after making
## the noise anew; a file that has them is left alone:
##   Godot --path . --resolution 320x180 --script res://tools/utopia/add_mips.gd     (NOT --headless: the pictures come back empty there)

func _init() -> void:
	if RenderingServer.get_rendering_device() == null:
		push_error("Needs a window.")
		quit(1)
		return
	for name: String in ["cloud_shape_128", "cloud_detail_64"]:
		var path := "res://scenes/tracks/utopia/sky/%s.res" % name
		var from: ImageTexture3D = load(path)
		if from.has_mipmaps():
			print(name, ": has them already")
			continue
		var all := from.get_data()
		var side := from.get_width()
		var data := PackedByteArray()
		for image in all:
			image.convert(Image.FORMAT_L8)
			data.append_array(image.get_data())
		var images: Array[Image] = []
		while true:
			for z in side:
				images.append(Image.create_from_data(side, side, false, Image.FORMAT_L8, data.slice(z * side * side, (z + 1) * side * side)))
			if side == 1:
				break
			@warning_ignore("integer_division")
			var half := side / 2
			var next := PackedByteArray()
			next.resize(half * half * half)
			for z in half:
				for y in half:
					var a := (z * 2 * side + y * 2) * side
					for x in half:
						var b := a + x * 2
						var sum := data[b] + data[b + 1] + data[b + side] + data[b + side + 1]
						b += side * side
						sum += data[b] + data[b + 1] + data[b + side] + data[b + side + 1]
						@warning_ignore("integer_division")
						next[(z * half + y) * half + x] = (sum + 4) / 8
			data = next
			side = half
		var made := ImageTexture3D.new()
		var problem := made.create(Image.FORMAT_L8, from.get_width(), from.get_width(), from.get_width(), true, images)
		if problem == OK:
			problem = ResourceSaver.save(made, path, ResourceSaver.FLAG_COMPRESS)
		print(name, ": ", error_string(problem), ", ", images.size(), " pictures")
	quit()
