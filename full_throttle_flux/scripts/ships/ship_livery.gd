@tool
extends Resource
class_name ShipLivery

## Paint scheme of a ship: five colours the ship shader puts on the areas marked
## in the model's Team and MRCW maps. See shaders/ships/kestrel_paint.gdshader.
##
## Kept off ShipProfile on purpose: looks must never touch handling_hash().

@export var display_name: String = ""
## Main hull.
@export var shell := Color("20a6c6")
## Large upper panels: shoulders and the back half of the prongs.
@export var panels := Color("e79f07")
@export var trim := Color("20a6c6")
@export var stripes := Color("de1a22")
## The band between the two stripes. Keep it light: dark bands go muddy,
## because the map under them is painted near-white.
@export var band := Color("dce3e5")
