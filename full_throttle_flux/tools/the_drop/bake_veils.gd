extends SceneTree
## The cube of blown snow that make_veils.py made, as a texture with smaller copies.
## godot --headless --path . -s res://tools/the_drop/bake_veils.gd

const SIDE := 128
const OUT := "res://scenes/tracks/the_drop/weather/drop_veils.res"


func _initialize() -> void:
	var raw := FileAccess.get_file_as_bytes("res://.godot/the_drop_sea/veils.raw")
	if raw.size() != SIDE * SIDE * SIDE * 3:
		push_error("run tools/the_drop/make_veils.py first")
		quit(1)
		return
	var layers: Array[Image] = []
	for z in SIDE:
		layers.append(Image.create_from_data(SIDE, SIDE, false, Image.FORMAT_RGB8, raw.slice(z * SIDE * SIDE * 3, (z + 1) * SIDE * SIDE * 3)))
	var all: Array[Image] = layers.duplicate()
	while layers.size() > 1:
		var less: Array[Image] = []
		for z in range(0, layers.size(), 2):
			var a := layers[z].get_data()
			var b := layers[z + 1].get_data()
			for k in a.size():
				a[k] = (a[k] + b[k] + 1) >> 1
			var both := Image.create_from_data(layers[z].get_width(), layers[z].get_height(), false, Image.FORMAT_RGB8, a)
			both.resize(maxi(both.get_width() >> 1, 1), maxi(both.get_height() >> 1, 1), Image.INTERPOLATE_BILINEAR)
			less.append(both)
		layers = less
		all.append_array(layers)
	var cube := ImageTexture3D.new()
	var bad := cube.create(Image.FORMAT_RGB8, SIDE, SIDE, SIDE, true, all)
	if bad == OK:
		bad = ResourceSaver.save(cube, OUT, ResourceSaver.FLAG_COMPRESS)
	print("veils: ", error_string(bad), ", ", FileAccess.get_file_as_bytes(OUT).size() / 1e6, " MB")
	quit(0 if bad == OK else 1)
