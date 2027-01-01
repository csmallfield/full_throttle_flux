extends "res://addons/worldbuilder/water/sea_waves.gd"
## The world builder's waves over places worked out beforehand (drop_sea_map.gd) instead of a map's water: nothing is baked in
## the game. White crests are left out: they need another two compute passes a frame, and in this sea next to nothing breaks.

const DropSeaMap := preload("res://scenes/tracks/the_drop/land/sea/drop_sea_map.gd")

var _about: DropSeaMap


func _init(about: DropSeaMap) -> void:
	super(null)
	_about = about
	level = about.level
	_corner = about.corner
	_side = about.places.get_width()
	_step = about.size / (_side - 1)
	_open_side = about.open_a.get_width()
	textures = [about.places, about.open_a, about.open_b]
	_places = PackedFloat32Array([0.0])     # only height_at and lift_at need them: ready_for_heights
	if _dice.is_empty():
		_throw_dice()
	foam = 0.0       # its setter makes the table


## Before height_at or lift_at (the tools' checks; the game asks for no heights).
func ready_for_heights() -> void:
	var image := _about.places.get_image()
	image.convert(Image.FORMAT_RGBAF)
	_places = image.get_data().to_float32_array()
	var a := _about.open_a.get_image().get_data()
	var b := _about.open_b.get_image().get_data()
	_open.resize(a.size() * 2)
	for k in a.size():
		@warning_ignore("integer_division")
		_open[(k / 4) * 8 + k % 4] = a[k]
		@warning_ignore("integer_division")
		_open[(k / 4) * 8 + 4 + k % 4] = b[k]


## The numbers of the wave table and the weather, for tools/the_drop/sea_clearance.py.
func numbers() -> Dictionary:
	return {"kx": _kx.duplicate(), "kz": _kz.duplicate(), "tall": _tall.duplicate(), "lean": _lean.duplicate(), "table": _waves(), "coast": [_coast.x, _coast.y], "surf": _surf,
			"crowd": [_crowd.x, _crowd.y, _crowd.z, _crowd.w], "way": [_direction.x, _direction.y],
			"wind_weights": _wind_weights, "swell_weights": _swell_weights, "level": level, "corner": [_corner.x, _corner.y],
			"step": _step, "side": _side, "open_side": _open_side}
