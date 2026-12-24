@tool
extends Resource
class_name ShipLivery

## Paint scheme of a ship: five colours the ship shader puts on the areas marked
## in the model's Team and MRCW maps. See shaders/ships/ship_paint.gdshader.
##
## Kept off ShipProfile on purpose: looks must never touch handling_hash().

@export var display_name: String = ""
## Main hull.
@export var shell := Color("20a6c6")
## Kestrel: shoulders and the back half of the prongs. Tiburon: lower return of the hull.
@export var panels := Color("e79f07")
## Tiburon: the engine collars.
@export var trim := Color("20a6c6")
## Kestrel: the two stripes. Tiburon: the dark nose panels and the airbrakes.
@export var stripes := Color("de1a22")
## Kestrel: the band between the two stripes. Tiburon: the light nose bands. Keep it light: dark bands go muddy,
## because the map under them is painted near-white.
@export var band := Color("dce3e5")
