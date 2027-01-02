extends SceneTree
## check_clearance.gd's test for what that one can't see: its _meshes() only finds MeshInstance3D, not the trees and rocks of a
## DropForest (instances of the rendering server) or a MultiMeshInstance3D.
##
##   godot --headless --path . -s res://tools/the_drop/forest/check_forest.gd [-- <track scene> <city node>]
##
## The same envelope and the same box swept along the road, against the real triangles of every tree and rock near it, each at its own
## place, turn and size: all looks but the flat one, so branches count to their tips. Then again with the box SWAY m wider, higher
## and lower: the room the wind needs. Trees with no physics in the game get bodies only here.
## It tests the places (drop_forest_places.res); what the game draws is a part of them, and the check says if it was made from others.
## The track dressing (DropDressing, and the lamps on its start gantry) is left out: it belongs inside this envelope, and dressing/check_dressing.gd checks it.

const HALF_W := 31.0
const H_BOT := -2.0
const H_TOP := 19.0
const STEP := 2.0
const SWAY := 0.6
const BATCH := 4000         ## bodies at a time: Jolt silently leaves out what is over its limit (10,240 here)
const REACH := 90.0        ## metres in plan from the road's middle: nothing is wider than 60 m

var _waiting: Array[Array] = []      ## [shapes, transform, name]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var track: Node3D = load(args[0] if args.size() > 0 else "res://scenes/tracks/test_circuit_7_live.tscn").instantiate()
	root.add_child(track)
	await process_frame
	var city := track.get_node(args[1] if args.size() > 1 else "DropCity")
	var kit := UtopiaKit.new(track)
	var road: Dictionary[Vector2i, PackedVector3Array] = {}
	var d := 0.0
	while d < kit.length:
		var c := kit.center(d)
		var key := Vector2i(floori(c.x / REACH), floori(c.z / REACH))
		if not road.has(key):
			road[key] = PackedVector3Array()
		road[key].append(c)
		d += 6.0
	var tested := {"trees": 0, "rocks": 0, "other": 0}
	var all := 0
	for node in city.find_children("*", "", true, false):
		if node is DropForest:
			print("FOREST DRAWN: %s" % ("made from these places" if node.drawn.made_from == DropForestDrawn.hash_of(node.map) else "OLD, run see_forest.gd"))
			for kind in node.map.kinds.size():
				var tree: DropTree = node.map.kinds[kind]
				var shapes: Array[Shape3D] = []
				for look in tree.looks.size() - (1 if kind < node.map.tree_kinds else 0):
					shapes.append(tree.looks[look].create_trimesh_shape())
				var b: PackedFloat32Array = node.map.buffers[kind]
				for i in range(0, b.size(), 16):
					all += 1
					var t := Transform3D(Basis(Vector3(b[i], b[i + 4], b[i + 8]), Vector3(b[i + 1], b[i + 5], b[i + 9]), Vector3(b[i + 2], b[i + 6], b[i + 10])), Vector3(b[i + 3], b[i + 7], b[i + 11]))
					if _near(road, t.origin):
						_waiting.append([shapes, node.global_transform * t, "%s at (%.0f, %.0f, %.0f)" % [node.map.names[kind], t.origin.x, t.origin.y, t.origin.z]])
						tested["trees" if kind < node.map.tree_kinds else "rocks"] += 1
		elif node is MultiMeshInstance3D and node.multimesh and node.multimesh.mesh and not city.get_path_to(node).get_name(0) in [&"DropDressing", &"StartLights"]:
			var shapes: Array[Shape3D] = [node.multimesh.mesh.create_trimesh_shape()]
			for i in node.multimesh.instance_count:
				all += 1
				var t: Transform3D = node.global_transform * node.multimesh.get_instance_transform(i)
				if _near(road, t.origin):
					_waiting.append([shapes, t, "%s #%d" % [city.get_path_to(node), i]])
					tested.other += 1
	# a tree stood in the middle of the road: the check is only worth something if it finds this one
	var control := 0
	if not _waiting.is_empty():
		_waiting.append([_waiting[0][0], Transform3D(Basis.IDENTITY, kit.center(300.0) - Vector3.UP * 3.0), "CONTROL"])
	var hits: Array[Dictionary] = [{}, {}]
	var tested_bodies := 0
	for first in range(0, _waiting.size(), BATCH):
		var name_of := {}
		for each in _waiting.slice(first, first + BATCH):
			_body(each[0], each[1], each[2], name_of)
		await physics_frame
		await physics_frame
		tested_bodies += name_of.size()
		_sweep(kit, name_of, hits)
		for body in name_of:
			PhysicsServer3D.free_rid(body)
		await physics_frame
	for k in 2:
		control += int(hits[k].erase("CONTROL"))
		print("FOREST CLEARANCE%s: %s near the road of %d in all, %d intrusions" % [" with %.1f m to sway" % SWAY if k else "", tested, all, hits[k].size()])
		for key in hits[k]:
			print("  INTRUDES at %d m: %s" % [hits[k][key], key])
	print("FOREST CLEARANCE control tree in the road: %s (%d bodies in batches of %d)" % ["found" if control == 2 else "NOT FOUND, THE CHECK DOES NOT WORK", tested_bodies, BATCH])
	quit()


func _sweep(kit: UtopiaKit, name_of: Dictionary, hits: Array[Dictionary]) -> void:
	var space := root.get_world_3d().direct_space_state
	for k in 2:
		var grow := SWAY * k
		var shape := BoxShape3D.new()
		shape.size = Vector3((HALF_W + grow) * 2.0, H_TOP - H_BOT + grow * 2.0, STEP * 1.2)
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = shape
		var d := 0.0
		while d < kit.length:
			var basis := kit.frame(d)
			q.transform = Transform3D(basis, kit.center(d) + basis.y * ((H_TOP + H_BOT) * 0.5))
			for res in space.intersect_shape(q, 64):
				if name_of.has(res["rid"]) and not hits[k].has(name_of[res["rid"]]):
					hits[k][name_of[res["rid"]]] = d
			d += STEP


func _near(road: Dictionary[Vector2i, PackedVector3Array], p: Vector3) -> bool:
	var key := Vector2i(floori(p.x / REACH), floori(p.z / REACH))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			for c in road.get(key + Vector2i(dx, dz), PackedVector3Array()):
				if Vector2(c.x - p.x, c.z - p.z).length() < REACH:
					return true
	return false


func _body(shapes: Array[Shape3D], t: Transform3D, name: String, name_of: Dictionary) -> void:
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
	for shape in shapes:
		PhysicsServer3D.body_add_shape(body, shape.get_rid())
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, t)
	PhysicsServer3D.body_set_space(body, root.get_world_3d().space)
	name_of[body] = name
