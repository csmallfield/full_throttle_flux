class_name WorldHost
extends RefCounted
## Everything the addon needs from the game that uses it. The addon never names a game class: a game
## extends this, overrides what it needs and passes it to the baker and the streamer. Every method
## has a harmless default, so `WorldHost.new()` works for tests. See docs/ADAPTATION.md section 3.
##
## Some of these are called on loading or bake threads (noted below): keep them free of scene-tree
## access and quick.


## (G5) Builds the node for a promoted thing as its piece loads. Called on a loading thread: no
## scene-tree access. `record`: id, kind, asset (asset ID), transform (in the piece; its root is at the
## piece's middle), position (world). `asset`: id, thing (scene path), tags, and the shared mesh,
## shape and shape_at of the kind. Return null to leave it out. The node must carry the ID in "id"
## metadata (the loader sets it if not) so StreamedPiece.find_thing finds it.
## Default: instantiates the thing scene at the record's transform, with the ID in "id" metadata; a
## MeshInstance3D child called "Look" with no mesh gets the kind's shared mesh, and a CollisionShape3D
## child called "Shape" with no shape gets the shared shape (at shape_at), so a thing scene can stay
## a small frame around the generated look.
func make_promoted(record: Dictionary, asset: Dictionary) -> Node:
	var path: String = asset.get("thing", "")
	if path == "" or not ResourceLoader.exists(path):
		return null
	var node := (load(path) as PackedScene).instantiate()
	node.set_meta(&"id", record.get("id", ""))
	if node is Node3D:
		(node as Node3D).transform = record.get("transform", Transform3D.IDENTITY)
	var look := node.get_node_or_null(^"Look") as MeshInstance3D
	if look and look.mesh == null:
		look.mesh = asset.get("mesh")
	var shape := node.get_node_or_null(^"Shape") as CollisionShape3D
	if shape and shape.shape == null:
		shape.shape = asset.get("shape")
		shape.position = asset.get("shape_at", Vector3.ZERO)
	return node


## (G5) Whether an ID is one the game accepts. Default: any non-empty ID.
func is_valid_id(id: String) -> bool:
	return not id.is_empty()


## (G1) Places that want level ground. Default: none.
func levels() -> Array[LevelArea]:
	return []


## (G1) Where a named road stop is, in world XZ. Default: unknown stops are an error.
func resolve_stop(id: String) -> Vector2:
	push_error("WorldHost: no road stop called '%s'. Override resolve_stop()." % id)
	return Vector2.ZERO


## (G3) Footprints of what the game built inside `rect` (world XZ), which scatter keeps off. Default: none.
func exclusions(_rect: Rect2) -> Array[Footprint]:
	return []


## (G4) Tagged places that spread influence. Default: none.
func tag_sources() -> Array[TagSource]:
	return []


## (G5) Whether a promoted thing with this ID is gone for good (taken, destroyed). Default: never.
## Asked on a loading thread for each promoted thing as its piece loads (a gone one is never built),
## and by WorldStreamer for the far stand-ins when it starts: keep it quick and thread-safe. When one
## goes in play, the game frees its node and calls WorldStreamer.forget_far(id).
func is_gone(_id: String) -> bool:
	return false


## The deepest water people walk into, in metres: navigation ends there (MapBaker), and GroundFields.can_stand asks it. Below
## 1.9. Changing it remakes the map. Default: 0.9, about the waist.
func deepest_wade_m() -> float:
	return 0.9


## (G1) Where baked maps are kept. Default: user://worldbuilder/<recipe name>.
func cache_folder(recipe_name: String) -> String:
	return "user://worldbuilder".path_join(recipe_name)


## (G1) The game's own inputs that should remake the map when they change, as name -> text or hash.
## Default: none.
func extra_stamps() -> Dictionary:
	return {}


## (G1) Folder of hand-built places scenes (X_Z.tscn), or "" for none. Default: none.
func places_folder() -> String:
	return ""


## (G1) Whether a node in a places scene should be dropped as its piece loads, because the game puts
## it in the world some other way (people, vehicles). Called on a loading thread. Default: keep all.
func leave_out(_node: Node) -> bool:
	return false
