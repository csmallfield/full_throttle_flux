extends Resource
## What The Drop's sea knows of the land, made by tools/the_drop/make_sea.py and bake_sea.gd (make_sea.py says what's in the pictures).

@export var level: float = 0.0
@export var corner := Vector2.ZERO      ## Of the core map, x and z.
@export var size: float = 0.0           ## Its side, metres.
@export var parts: Array[ArrayMesh] = []     ## The sea's mesh, WaterSurfaces.sea_parts() with only what drop_sea.gdshader reads.
@export var places: Texture2D
@export var open_a: Texture2D
@export var open_b: Texture2D
@export var land: Texture2D
@export var deck: Texture2D             ## How high the road hangs over the water where it's low, in shares of deck_most.
@export var deck_at := Vector4.ZERO     ## Its corner x, z and its size, metres.
@export var deck_most: float = 16.0
@export var land_size: float = 0.0      ## The mirrored picture's side, metres; its middle is the origin.
