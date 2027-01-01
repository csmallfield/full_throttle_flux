@tool
extends Resource
## What the sea has to know of the land in a storm (tools/the_drop/make_storm_sea.py): laid over drop_sea_map.res for as long as the
## storm lasts. Made by tools/the_drop/bake_storm_sea.gd, never by hand.

@export var places: Texture2D              ## As DropSeaMap.places, over the same square.
@export var open_a: Texture2D
@export var open_b: Texture2D
@export var steep: PackedVector4Array      ## Where waves beat on something: x, z, the way ashore as an angle, the highest wave thrown up, metres.
@export var wall_tops: PackedFloat32Array  ## For each of them how high over the sea the road's wall ends there, metres; 0: no road there.
