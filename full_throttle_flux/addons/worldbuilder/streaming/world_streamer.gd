# Copied from godot-ai-playground @ 12c8411 (streaming/world_streamer.gd); owned by this repo now.
class_name WorldStreamer
extends Node3D
## Keeps the pieces of a StreamedMap around the player loaded, and everything else as cheap far
## ground. Loading happens on threads of its own. Adding the result to the world has to happen on the
## main thread, so it's done in small steps within a time budget.

const WaterDrawn := preload("res://addons/worldbuilder/water/water_drawn.gd")
const BakeThreads := preload("res://addons/worldbuilder/core/bake_threads.gd")
## A piece has loaded but isn't in the world yet. This is the moment to change it: remove what's
## been destroyed, open what was left open.
signal piece_entering(piece: StreamedPiece)
## Ground collision is in place.
signal piece_solid(piece: StreamedPiece)
signal piece_ready(piece: StreamedPiece)
signal piece_leaving(piece: StreamedPiece)
## The player got within guard_distance of ground that wasn't there yet, so the game waited for it.
signal was_late(at: Vector2i, waited_ms: float)
## One node was added or removed on the main thread. For measuring.
signal stepped(what: String, took_ms: float)

@export var map: StreamedMap
@export var focus: Node3D                  ## Whoever the world loads around.
@export var load_distance: float = 320.0   ## To the nearest edge of a piece, in metres.
@export var keep_distance: float = 64.0    ## Pieces stay this much further than they load at.
@export var budget_ms: float = 1.0         ## Main thread time for steps, each frame.
## (G15) Leaving, a node with more children than this loses its looks (children that aren't collision
## shapes, from the end) this many at a time, one step each, before it goes itself: freeing a 48-chunk
## holder, or a body with 128 chunk looks, at once broke the 1 ms rule.
const FREE_AT_ONCE := 8
@export var max_loading: int = 3           ## Threads, so also how many pieces load at once.
## If ground this close is missing, stop everything until it's there. 0 turns it off.
@export var guard_distance: float = 40.0

var pieces: Dictionary[Vector2i, StreamedPiece] = {}
var water: WaterDrawn   ## The map's water, near and far, or null if it has none.

var _far: Array[MeshInstance3D] = []
var _far_things: Array[PackedFloat32Array] = []   # copies of map.far_things, so hiding leaves the map alone
var _far_looks: Array[MultiMeshInstance3D] = []   # what shows them, by piece index (null if none)
var _far_thing_at: Dictionary[String, Vector2i] = {}   # promoted ID -> (piece index, instance)
# Not WorkerThreadPool: when two of its tasks load the same file, the engine can throw away a task
# before we've heard that it finished ("Invalid Task ID"), and that piece would never arrive.
var _threads: Array[Thread] = []
var _lock := Mutex.new()
var _work := Semaphore.new()
var _to_load: Array[StreamedPiece] = []   # behind the lock
var _loaded: Array[StreamedPiece] = []    # behind the lock
var _far_to_make: Array[Vector2i] = []    # behind the lock: far grounds whose impostors are still to be made
var _far_made: Array[Array] = []          # behind the lock: [piece index, node], to add one a frame
var _stopping: bool = false
var _chosen_at := Vector3.INF
var _look_again: bool = false   # something changed, so choose again even if nobody moved


const ShadowLevels := preload("res://addons/worldbuilder/lod/shadow_levels.gd")


func _ready() -> void:
	process_physics_priority = -100   # before anything stands on the ground
	map.use_far_textures(true)   # (G13) a QualityPreset may turn them off again
	for about in map.scatters:   # (clean foliage 3) shadows plant by plant: before any piece loads
		ShadowLevels.prepare(about)
		map.set_cast(about)
	for at in _all_pieces():
		var far := MeshInstance3D.new()
		var middle := map.piece_rect(at).get_center()
		far.position = Vector3(middle.x, 0.0, middle.y)
		far.mesh = map.far_meshes[map.piece_index(at)]
		far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_far.append(far)
		add_child(far)
		_add_far_things(at, far)
	if map.water:
		water = WaterDrawn.new(map)
		water.stepped.connect(stepped.emit)
		add_child(water)
	if can_use_threads() and map.scatters.any(func(each: Scatter) -> bool: return each.far_impostor):
		_far_to_make = _all_pieces()
		for at in _far_to_make:
			_work.post()
	for i in max_loading if can_use_threads() else 0:
		var thread := Thread.new()
		thread.start(_load_pieces)
		_threads.append(thread)


## The far stand-ins of a piece's promoted things, shown and hidden with its far ground. Those the
## host says are gone start hidden.
func _add_far_things(at: Vector2i, far: MeshInstance3D) -> void:
	var index := map.piece_index(at)
	var data: PackedFloat32Array = map.far_things[index].duplicate() if map.far_things.size() > index else PackedFloat32Array()
	_far_looks.append(null)
	for k in map.promoted_ids[index].size() if not data.is_empty() else 0:
		var id := map.promoted_ids[index][k]
		_far_thing_at[id] = Vector2i(index, k)
		if map.host and map.host.is_gone(id):
			data = MapBaker.hide_far_thing(data, k)
	_far_things.append(data)
	if data.is_empty():
		return
	var look := MultiMeshInstance3D.new()
	look.name = "FarThings"
	look.multimesh = MapBaker.far_things_mesh(data)
	look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	look.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	far.add_child(look)
	_far_looks[index] = look


## Hides the far stand-in of a promoted thing that has gone (WorldHost.is_gone), at once. The game
## calls it when one goes in play; at start the streamer hides every gone one itself. Unknown IDs
## are ignored.
func forget_far(id: String) -> void:
	if not _far_thing_at.has(id):
		return
	var at := _far_thing_at[id]
	_far_things[at.x] = MapBaker.hide_far_thing(_far_things[at.x], at.y)
	_far_looks[at.x].multimesh.buffer = _far_things[at.x]


## Whether the far stand-in of a promoted thing is hidden (true for an unknown ID).
func is_far_hidden(id: String) -> bool:
	if not _far_thing_at.has(id):
		return true
	var at := _far_thing_at[id]
	return MapBaker.is_hidden(_far_things[at.x], at.y)


## (G13) After map.range_scale or shadow_scale changed (QualityPreset.apply): sets the visibility
## range, fade and shadows of every scatter look already in loaded pieces (StreamedMap.set_ranges);
## pieces loading later read the map's scales themselves. One pass on the main thread: a quality
## change is a one-off, not a streaming step. A kind's chunking stays what it was when it loaded.
func apply_ranges() -> int:
	var changed := 0
	for about in map.scatters:   # (clean foliage 2, 3) each tree's own hand-over and casting, in the kind's materials
		map.set_handover(about)
		map.set_cast(about)
	for piece: StreamedPiece in pieces.values():
		var looks: Array[Node] = []
		for step: Array in piece.steps:   # added or still waiting to be
			var top: Node = step[1] if is_instance_valid(step[1]) else null
			if top != null:
				looks.append(top)
				looks.append_array(top.find_children("*", "MultiMeshInstance3D", true, false))
		for node: Node in looks:
			if node is MultiMeshInstance3D and node.get_meta(&"role", "") == "impostor_far":
				map.set_impostor_range(node, map.scatters[node.get_meta(&"kind")])
			if not node is MultiMeshInstance3D or not node.has_meta(&"kind") or node.get_meta(&"role") != "look":
				continue
			var about := map.scatters[node.get_meta(&"kind")]
			var parent := node.get_parent()
			var shadow: Node = parent.get_node_or_null(NodePath(String(node.name) + "_shadow")) if parent else null
			var impostor: Node = parent.get_node_or_null(NodePath(String(node.name) + "_impostor")) if parent else null
			map.set_ranges(node, shadow as GeometryInstance3D, about, impostor as GeometryInstance3D)
			changed += 1
	return changed


func _exit_tree() -> void:
	_lock.lock()
	_stopping = true
	_to_load.clear()
	_lock.unlock()
	for thread in _threads:
		_work.post()
	for thread in _threads:
		thread.wait_to_finish()
	for made in _far_made:
		(made[1] as Node).free()
	_far_made.clear()
	for piece: StreamedPiece in pieces.values():
		_free_what_is_left(piece)
	pieces.clear()


## Is there ground collision everywhere within `margin` of here?
func is_solid_at(p: Vector3, margin: float = 0.0) -> bool:
	for at in _pieces_near(p, margin):
		if not pieces.has(at) or not pieces[at].is_solid():
			return false
	return true


func count(state: StreamedPiece.State) -> int:
	var total := 0
	for piece: StreamedPiece in pieces.values():
		total += int(piece.state == state)
	return total


## True when nothing is loading, entering or leaving.
func is_settled() -> bool:
	return not _look_again and _chosen_at.distance_to(focus.global_position) < 2.0 and count(StreamedPiece.State.READY) == pieces.size()


## Metres from a point to the nearest edge of a piece, ignoring height. 0 inside it.
func distance_to(at: Vector2i, p: Vector3) -> float:
	var rect := map.piece_rect(at)
	var flat := Vector2(p.x, p.z)
	return flat.distance_to(flat.clamp(rect.position, rect.end))


func _process(_delta: float) -> void:
	_collect_loaded()
	_choose()
	_take_steps()
	_add_far_impostors()


func _physics_process(_delta: float) -> void:
	if guard_distance > 0.0 and focus:
		for at in _pieces_near(focus.global_position, guard_distance):
			if not pieces.has(at) or not pieces[at].is_solid():
				_wait_for(at)


# === what should be loaded ===

func _choose() -> void:
	var here := focus.global_position
	if not _look_again and here.distance_to(_chosen_at) < 1.0:
		return
	_look_again = false
	_chosen_at = here
	for piece: StreamedPiece in pieces.values():
		if piece.state == StreamedPiece.State.READY \
				and distance_to(piece.at, here) > load_distance + keep_distance:
			_start_leaving(piece)
	var loading := count(StreamedPiece.State.LOADING)
	if loading >= max_loading:
		_look_again = true
		return
	var missing: Array[Vector2i] = []
	for at in _pieces_near(here, load_distance):
		if not pieces.has(at):
			missing.append(at)
	missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return distance_to(a, here) < distance_to(b, here))
	for at: Vector2i in missing.slice(0, max_loading - loading):
		_start_loading(at)
	if missing.size() > max_loading - loading:
		_look_again = true


func _pieces_near(p: Vector3, distance: float) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	var low := map.piece_at(p - Vector3(distance, 0.0, distance)).clampi(0, map.pieces - 1)
	var high := map.piece_at(p + Vector3(distance, 0.0, distance)).clampi(0, map.pieces - 1)
	for z in range(low.y, high.y + 1):
		for x in range(low.x, high.x + 1):
			if distance_to(Vector2i(x, z), p) <= distance:
				found.append(Vector2i(x, z))
	return found


func _all_pieces() -> Array[Vector2i]:
	var all: Array[Vector2i] = []
	for z in map.pieces:
		for x in map.pieces:
			all.append(Vector2i(x, z))
	return all


# === loading ===

func _start_loading(at: Vector2i) -> void:
	var piece := StreamedPiece.new()
	piece.at = at
	pieces[at] = piece
	if not can_use_threads():
		map.load_piece(piece)
		_loaded.append(piece)
		return
	_lock.lock()
	_to_load.append(piece)
	_lock.unlock()
	_work.post()


## Without a screen, as in the automatic tests, Godot's stand-in for the graphics card breaks when meshes are made on threads.
static func can_use_threads() -> bool:
	return DisplayServer.get_name() != "headless"


## Far impostors, one piece's a frame, as a child of its far ground, which shows and hides them.
func _add_far_impostors() -> void:
	_lock.lock()
	var made: Array = [] if _far_made.is_empty() else _far_made.pop_front()
	_lock.unlock()
	if not made.is_empty():
		var started := Time.get_ticks_usec()
		_far[made[0]].add_child(made[1])
		stepped.emit("add FarImpostors", (Time.get_ticks_usec() - started) / 1000.0)


## Runs on each loading thread: pieces first, then what stands on the far ground.
func _load_pieces() -> void:
	while true:
		_work.wait()
		_lock.lock()
		var piece: StreamedPiece = null if _to_load.is_empty() else _to_load.pop_front()
		var far_at: Vector2i = _far_to_make.pop_front() if piece == null and not _far_to_make.is_empty() else Vector2i(-1, -1)
		var stop := _stopping
		_lock.unlock()
		if stop:
			return
		if far_at.x >= 0:
			var far := map.far_impostors(far_at)
			if far:
				_lock.lock()
				_far_made.append([map.piece_index(far_at), far])
				_lock.unlock()
		if piece:
			BakeThreads.first_alone(&"piece", map.load_piece.bind(piece))
			_lock.lock()
			_loaded.append(piece)
			_lock.unlock()


func _collect_loaded() -> void:
	_lock.lock()
	var arrived := _loaded.duplicate()
	_loaded.clear()
	_lock.unlock()
	for piece in arrived:
		piece.state = StreamedPiece.State.ENTERING
		piece_entering.emit(piece)
		add_child(piece.root)


func _start_leaving(piece: StreamedPiece) -> void:
	piece.state = StreamedPiece.State.LEAVING
	piece_leaving.emit(piece)
	_far[map.piece_index(piece.at)].show()


# === steps on the main thread ===

func _take_steps() -> void:
	var busy: Array[StreamedPiece] = []
	for piece: StreamedPiece in pieces.values():
		if piece.state == StreamedPiece.State.ENTERING or piece.state == StreamedPiece.State.LEAVING:
			busy.append(piece)
	if busy.is_empty():
		return
	var here := focus.global_position
	# Nearest arrivals first. Tidying up behind can wait.
	var urgency := func(piece: StreamedPiece) -> float:
		return distance_to(piece.at, here) + (1e6 if piece.state == StreamedPiece.State.LEAVING else 0.0)
	busy.sort_custom(func(a: StreamedPiece, b: StreamedPiece) -> bool: return urgency.call(a) < urgency.call(b))
	var started := Time.get_ticks_usec()
	for piece in busy:
		while pieces.get(piece.at) == piece and piece.state != StreamedPiece.State.READY:
			if (Time.get_ticks_usec() - started) / 1000.0 >= budget_ms:
				return
			_take_step(piece)


func _take_step(piece: StreamedPiece) -> void:
	var started := Time.get_ticks_usec()
	var what: String
	if piece.state == StreamedPiece.State.ENTERING:
		var step: Array = piece.steps[piece.done]
		if is_instance_valid(step[0]) and is_instance_valid(step[1]):   # it may have been removed on the way in
			what = "add " + (step[1] as Node).name
			(step[0] as Node).add_child(step[1])
		piece.done += 1
		if piece.done == piece.collision_steps:
			piece_solid.emit(piece)
		if piece.done == piece.steps.size():
			piece.state = StreamedPiece.State.READY
			_far[map.piece_index(piece.at)].hide()
			_look_again = true   # the player may have gone already
			piece_ready.emit(piece)
	else:
		# Last in, first out, so the visible ground goes as the far ground comes back.
		var last: Node = piece.steps[piece.done - 1][1] if is_instance_valid(piece.steps[piece.done - 1][1]) else null
		if last != null and last.get_child_count() > FREE_AT_ONCE and not last.get_child(-1) is CollisionShape3D:
			# (G15) A holder of many chunk MultiMeshes (a look-only kind with its shadow and impostor
			# copies, up to 48), or a body with many chunk looks after its shapes (a wood: 64 chunks and
			# their impostors), took 1.3 ms or more to free in one go. Its looks go a few at a time
			# first; a body's collision shapes go with it.
			what = "remove part of " + last.name
			for i in FREE_AT_ONCE:
				var child := last.get_child(-1)
				if child is CollisionShape3D:
					break
				child.free()
			stepped.emit(what, (Time.get_ticks_usec() - started) / 1000.0)
			return
		piece.done -= 1
		if last != null:   # the game may have removed it already
			what = "remove " + last.name
			last.free()
		if piece.done == 0:
			piece.root.free()
			pieces.erase(piece.at)
			_look_again = true   # it may be wanted again
	stepped.emit(what, (Time.get_ticks_usec() - started) / 1000.0)


func _wait_for(at: Vector2i) -> void:
	var started := Time.get_ticks_usec()
	if pieces.has(at) and pieces[at].state == StreamedPiece.State.LEAVING:
		while pieces.has(at):
			_take_step(pieces[at])
	if not pieces.has(at):
		_start_loading(at)
	var piece := pieces[at]
	while piece.state == StreamedPiece.State.LOADING:
		OS.delay_usec(200)
		_collect_loaded()
	while not piece.is_solid():
		_take_step(piece)
	was_late.emit(at, (Time.get_ticks_usec() - started) / 1000.0)


func _free_what_is_left(piece: StreamedPiece) -> void:
	if piece.state == StreamedPiece.State.LOADING and piece.root:
		piece.root.free()
	if piece.state != StreamedPiece.State.LEAVING:
		for i in range(piece.steps.size() - 1, piece.done - 1, -1):
			if is_instance_valid(piece.steps[i][1]):
				(piece.steps[i][1] as Node).free()
