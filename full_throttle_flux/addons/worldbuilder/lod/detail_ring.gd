class_name DetailRing
extends Node3D
## The detail ring (G12, TDD 10; G17 "seamless detail"): pebbles, tufts, grass and bits around the
## camera (not the player, so it follows a chase camera). What a cell holds is DetailCells' pure
## function; this node only decides which cells exist, has them made and adds them.
##
## - Two kinds of unit, keyed Vector3i(x, z, level): level 0 a 16 m cell with every instance, within
##   the near band (the recipe's near_m times `reach`, plus NEAR_MARGIN_M); level 1 a 32 m far cell (a
##   2 x 2 block, DetailCells.make_block) with only the far band's instances, out to radius_m * reach.
##   A block is either one far cell or its cells, never half: a block any of whose cells is in the near
##   band is wanted as its cells. A unit being replaced stays until its replacement is wholly in (the
##   far instances are the same bytes in both, so the swap shows nothing).
## - (G17) Reach comes from the camera's height above the ground (StreamedMap.height_at under it): 1
##   up to full_height_m, falling to 0 at off_height_m. Not from speed: the ring stays on at every
##   speed. The kinds' shaders shrink their falloff and near band by the same reach.
## - (G17) Build ahead: the wanted area is the ring swept from the camera to a point lead_s seconds
##   ahead along its (smoothed) velocity, at most radius_m (near cells: NEAR_LEAD of that). Missing units are queued nearest first to a
##   point half that far ahead, so what the camera moves toward is made first; queued units no longer
##   wanted are dropped when the area is chosen again (every RECHOOSE_M of movement).
## - Units are made on build_threads threads of the ring's own (never WorkerThreadPool: streaming rule)
##   sharing one queue, cell function and MultiMeshes together.
## - On the main thread a unit goes in as several steps, best first, within budget_ms a frame, its own
##   budget beside the streamer's: (G14) first its empty Node3D, then one step per kind's MultiMesh.
##   Leaving is the same in reverse. Nothing is freed on the main thread: taken-out nodes go to the
##   ring's threads, which free them (G13 measured whole-cell add/free steps of up to 1.5 ms).
## - (G17) A unit that isn't replacing another grows in over FADE_S (the kinds' `fade` instance
##   uniform), so a cell that arrives late never pops. Units leave beyond the shaders' reach, already
##   shrunk to nothing, or once their replacement is in.
## - Without a screen (headless tests) there are no threads: update() makes every wanted unit at
##   once, because Godot's stand-in renderer breaks when meshes are made on threads.

const BakeThreads := preload("res://addons/worldbuilder/core/bake_threads.gd")
## A unit was added or freed on the main thread. For measuring.
signal stepped(what: String, took_ms: float)

@export var radius_m: float = 128.0:    ## Units whose nearest edge is this close are wanted.
	set(value):
		radius_m = value
		_look_again = true
## (G13) Quality presets: share of each kind's instances kept (0..1, through the kinds' shaders, so
## nothing is rebuilt and what remains is a subset). A smaller radius_m also shortens every kind's
## falloff in proportion (reach × radius_m / DEFAULT_RADIUS_M).
@export var density_scale: float = 1.0:
	set(value):
		density_scale = clampf(value, 0.0, 1.0)
		_trim_at = Vector3.INF
		if cells:
			cells.set_density(density_scale)
## New units go first, until there are this many times as many live as wanted: flying fast, the old ones would otherwise never
## leave, and Godot's buffer for `fade` (4,096 instances) overflows.
const CROWDED := 1.4
const DEFAULT_RADIUS_M := 128.0   ## (grass step 3: was 96) kinds reach their max_m at this radius
@export var keep_m: float = 8.0          ## Units stay until this much further.
@export var full_height_m: float = 12.0  ## (G17) Camera heights above the ground up to this get the whole ring...
@export var off_height_m: float = 70.0   ## ...falling to none at this.
@export var lead_s: float = 1.2          ## (G17) Seconds of travel the wanted area reaches ahead.
@export var budget_ms: float = 0.5       ## Main thread time for adding and freeing units, a frame.
## (G17) Threads making units. Takes effect at the next update (running threads finish their unit first).
@export var build_threads: int = 3:
	set(value):
		build_threads = clampi(value, 1, 4)
@export var enabled: bool = true:
	set(value):
		enabled = value
		_look_again = true
## The wind on every kind and on the terrain under them (Wind.apply sets the first two, with the trees'):
## where it blows to on the ground, the weather (0 calm, 1 a strong breeze, 2 a gale), gust share 0..1.
@export var wind_direction := Vector2(1.0, 0.35):
	set(value):
		wind_direction = value
		_set_wind()
@export var wind_strength: float = 0.4:
	set(value):
		wind_strength = value
		_set_wind()
@export var wind_gust: float = 0.6:
	set(value):
		wind_gust = value
		_set_wind()


func _set_wind() -> void:
	if cells:
		cells.set_wind(wind_direction, wind_strength, wind_gust)

## A camera move this long in one frame, or this fast, is a teleport (or a camera switch), not speed.
const JUMP_M := 30.0
const JUMP_MPS := 400.0
## A main-thread step longer than this is counted in slow_steps (G14: the 1 ms rule, with room to spare).
const SLOW_STEP_MS := 0.7
const NEAR_MARGIN_M := DetailCells.NEAR_MARGIN_M   ## Cells are wanted this far beyond the near band, so blocks swap in time.
const NEAR_LEAD := 0.5        ## Near cells are swept this share of the lead ahead (far cells the whole lead).
const RECHOOSE_M := 6.0       ## The wanted area is chosen again after this much movement.
const TRIM_FROM := 48         ## Looks with fewer instances than this aren't worth trimming.
const FADE_S := 0.3           ## A newly added unit grows in over this.
## (clean foliage 4) With one curve the terrain's tint toward the kinds fades in from this share of the near band.
const TINT_FROM := 0.2

var cells: DetailCells
var _pixel_angle: float = 0.0   # the last one-pixel angle handed to the kinds (radians)
## Whoever the ring is around; null: the viewport's current camera.
var camera: Node3D
var reach: float = 1.0          ## From height above the ground (0 when switched off).
var speed: float = 0.0
var velocity := Vector3.ZERO    ## Smoothed, on the ground.
var lead := Vector2.ZERO        ## The wanted area reaches this far ahead (x, z).
var live: Dictionary[Vector3i, Node3D] = {}
var instances: int = 0
## Tests: when true, missing units are queued but not made (headless) or taken (threads).
var hold_building: bool = false
## Measuring: worst single step, the busiest frame's step time, and the totals for an average over
## frames that had steps (reset_stats clears them).
var worst_step_ms: float = 0.0
var worst_frame_ms: float = 0.0
var step_frames: int = 0
var step_ms_total: float = 0.0
var worst_update_ms: float = 0.0
var cells_made: int = 0
var slow_steps: int = 0   ## Steps over SLOW_STEP_MS since the start.

var _counts: Dictionary[Vector3i, int] = {}
var _threads: Array[Thread] = []
var _lock := Mutex.new()
var _work := Semaphore.new()
var _queue: Array[Vector3i] = []            # behind the lock, best first
var _built: Array[Array] = []               # behind the lock: [key, node, count, kind nodes]
var _trash: Array[Node] = []                # behind the lock: out of the tree, for a thread to free
var _adding: Array = []                     # [key, node, kind nodes still to add, fade]: a unit going in
var _removing: Array = []                   # [key, node]: a unit coming out, one kind at a time
var _in_flight: Dictionary[Vector3i, bool] = {}   # queued, being made or arrived (main thread only)
var _arrived: Array[Array] = []             # made, waiting to be added
var _fading: Array = []                     # [key, look, since usec]
var _stopping: bool = false
var _chosen_at := Vector3.INF
var _chosen_reach: float = -1.0
var _chosen_lead := Vector2.ZERO
var _look_again: bool = true
var _shown_reach: float = -1.0   # what the kinds' shaders were last given
var _shown_near: float = -1.0
var _tint_on: int = -1
var _last_at := Vector3.INF
var _wanted: Dictionary[Vector3i, bool] = {}
var _unwanted: Array[Vector3i] = []         # live units not wanted at the last choice
var _trim_at := Vector3.INF      # where the camera was when the last round of trimming began
var _to_trim: Array[Vector3i] = []   # units this round has still to do
var _priority_at := Vector2.ZERO
var _priority: Dictionary[Vector3i, float] = {}   # main thread: each queued unit's rank at the last choice


func _ready() -> void:
	if cells:
		cells.set_wind(wind_direction, wind_strength, wind_gust)


func _exit_tree() -> void:
	_stop_threads()
	_lock.lock()
	_queue.clear()
	for made in _built:
		_free_made(made)
	_built.clear()
	for node in _trash:
		node.free()
	_trash.clear()
	_lock.unlock()
	for made in _arrived:
		_free_made(made)
	_arrived.clear()
	if not _adding.is_empty():
		for node: Node in _adding[2]:
			node.free()
		_adding.clear()


func _stop_threads() -> void:
	if _threads.is_empty():
		return
	_lock.lock()
	_stopping = true
	_lock.unlock()
	for thread in _threads:
		_work.post()
	for thread in _threads:
		thread.wait_to_finish()
	_threads.clear()
	_lock.lock()
	_stopping = false
	var waiting := _queue.size()
	_lock.unlock()
	for i in waiting:   # the new threads' share of what's queued
		_work.post()


func _start_threads() -> void:
	if not WorldStreamer.can_use_threads() or _threads.size() == build_threads:
		return
	_stop_threads()
	for i in build_threads:
		var thread := Thread.new()
		thread.start(_make_units)
		_threads.append(thread)


static func _free_made(made: Array) -> void:
	for node: Node in made[3]:
		node.free()
	(made[1] as Node).free()


func _process(delta: float) -> void:
	update(delta)


## One frame of the ring: velocity and reach, which units are wanted, collect made ones, take steps.
## Tests call it with their own delta.
func update(delta: float) -> void:
	if cells == null:
		return
	var started := Time.get_ticks_usec()
	var eye := _eye()
	if eye == null:
		return
	_start_threads()
	var here := eye.global_position
	if _last_at != Vector3.INF and delta > 0.0:
		var move := here - _last_at
		move.y = 0.0
		var moved := move.length()
		if moved < JUMP_M and moved / delta < JUMP_MPS:
			velocity = velocity.lerp(move / delta, 1.0 - exp(-delta * 4.0))
			speed = velocity.length()
	_last_at = here
	reach = height_reach(here.y - cells.map.height_at(here.x, here.z)) if enabled else 0.0
	var lead_m := minf(speed * lead_s, radius_m)
	lead = Vector2(velocity.x, velocity.z).normalized() * lead_m if speed > 0.5 else Vector2.ZERO
	_show(here)
	_choose(here)
	_collect()
	_fade_in()
	_trim(here)
	_take_steps(budget_ms - (Time.get_ticks_usec() - started) / 1000.0)
	worst_update_ms = maxf(worst_update_ms, (Time.get_ticks_usec() - started) / 1000.0)


## Has the units draw only what can show from here (DetailCells.trim): a round over every unit, an
## eighth of them a frame, each time the camera has moved two metres or the reach or density changed.
func _trim(here: Vector3) -> void:
	if _to_trim.is_empty():
		if here.distance_to(_trim_at) < 2.0:
			return
		_trim_at = here
		_to_trim = live.keys()
	@warning_ignore("integer_division")
	for i in mini(live.size() / 8 + 1, _to_trim.size()):
		var key: Vector3i = _to_trim.pop_back()
		if live.has(key):
			for look: MultiMeshInstance3D in live[key].get_children():
				if look.multimesh.instance_count > TRIM_FROM:
					cells.trim(look, _trim_distance(key))


## Metres from the camera to a unit's nearest point, less what the camera may move before the next round
## reaches it.
func _trim_distance(key: Vector3i) -> float:
	return maxf(_rect_point(unit_rect(key), Vector2(_last_at.x, _last_at.z)) - 4.0 - speed * 0.3, 0.0)


## 1 up to full_height_m above the ground, falling to 0 at off_height_m.
func height_reach(above: float) -> float:
	return 1.0 - smoothstep(full_height_m, off_height_m, above)


## The near band in metres at the current reach. (clean foliage 4) With one curve it also follows radius_m, as
## the curve does, so a longer reach in the settings scales everything, near cells included.
func near_band() -> float:
	if DetailCells.one_curve:
		return cells.near_m * reach * radius_m / DEFAULT_RADIUS_M
	return minf(cells.near_m * reach, radius_m * reach)


## The kinds' shaders and the terrain's tint follow reach.
func _show(_here: Vector3) -> void:
	# blades keep at least a pixel's width: the angle of one pixel for the current camera and window, (clean foliage 5)
	# in the pixels the 3D is drawn at (render scale), so a scale under 1 doesn't make them thinner than a pixel
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam and cells:
		var rows := get_viewport().get_visible_rect().size.y * get_viewport().scaling_3d_scale
		var px := 2.0 * tan(deg_to_rad(cam.fov) * 0.5) / maxf(rows, 1.0)
		if absf(px - _pixel_angle) > _pixel_angle * 0.02:
			_pixel_angle = px
			cells.set_pixel_angle(px)
	var shown := reach * radius_m / DEFAULT_RADIUS_M
	var near := cells.near_m * (shown if DetailCells.one_curve else reach)
	if absf(shown - _shown_reach) > 0.002 or absf(near - _shown_near) > 0.05:
		_shown_reach = shown
		_shown_near = near
		cells.set_reach(shown, near)
		_trim_at = Vector3.INF
		# The tint fades in where the kinds start thinning: the near band at this reach (or, without
		# one in reach, where the ring ends). (clean foliage 4) With one curve, from TINT_FROM of it: the curve
		# starts thinning well inside the band.
		var n := DetailCells.band_near(near, DEFAULT_RADIUS_M * shown)
		cells.set_ground_tint(n * (TINT_FROM if DetailCells.one_curve else DetailCells.NEAR_START), n, enabled)
		_tint_on = int(enabled)
	elif _tint_on != int(enabled):
		_tint_on = int(enabled)
		_shown_reach = -1.0


func _eye() -> Node3D:
	if camera and is_instance_valid(camera):
		return camera
	return get_viewport().get_camera_3d() if is_inside_tree() else null


## Metres on the ground from `p` to the nearest edge of a cell; 0 inside it.
static func distance_to(cell: Vector2i, p: Vector3) -> float:
	return _rect_point(DetailCells.cell_rect(cell), Vector2(p.x, p.z))


static func _rect_point(rect: Rect2, p: Vector2) -> float:
	return p.distance_to(p.clamp(rect.position, rect.end))


## Metres from a rectangle to the segment a..b (0 where they touch).
static func _rect_segment(rect: Rect2, a: Vector2, b: Vector2) -> float:
	var d := minf(_rect_point(rect, a), _rect_point(rect, b))
	if d <= 0.0 or a.is_equal_approx(b):
		return d
	for corner: Vector2 in [rect.position, rect.end, Vector2(rect.position.x, rect.end.y), Vector2(rect.end.x, rect.position.y)]:
		d = minf(d, corner.distance_to(Geometry2D.get_closest_point_to_segment(corner, a, b)))
	if rect.has_point(Geometry2D.get_closest_point_to_segment(rect.get_center(), a, b)):
		return 0.0
	return d


static func unit_rect(key: Vector3i) -> Rect2:
	return DetailCells.block_rect(Vector2i(key.x, key.y)) if key.z == 1 else DetailCells.cell_rect(Vector2i(key.x, key.y))


## The wanted area: the ring swept from the camera to `lead` ahead.
func _sweep_distance(key: Vector3i, here: Vector3) -> float:
	var a := Vector2(here.x, here.z)
	return _rect_segment(unit_rect(key), a, a + _chosen_lead)


func _choose(here: Vector3) -> void:
	if not _look_again and here.distance_to(_chosen_at) < RECHOOSE_M and absf(reach - _chosen_reach) < 0.03 \
			and lead.distance_to(_chosen_lead) < RECHOOSE_M:
		return
	_look_again = false
	_chosen_at = here
	_chosen_reach = reach
	_chosen_lead = lead
	var radius := radius_m * reach
	var near := near_band() + NEAR_MARGIN_M if reach > 0.05 else 0.0
	var a := Vector2(here.x, here.z)
	var b := a + lead
	var b_near := a + lead * NEAR_LEAD
	_priority_at = a + lead * 0.5
	_priority.clear()
	_wanted.clear()
	var missing: Array[Vector3i] = []
	if reach > 0.05:
		var side := DetailCells.CELL_M * DetailCells.BLOCK
		var low := Vector2i(((a.min(b) - Vector2.ONE * radius) / side).floor())
		var high := Vector2i(((a.max(b) + Vector2.ONE * radius) / side).floor())
		for z in range(low.y, high.y + 1):
			for x in range(low.x, high.x + 1):
				var block := Vector2i(x, z)
				var rect := DetailCells.block_rect(block)
				# Cheap first: the middle's distance less half a diagonal is never more than the true one.
				var middle := rect.get_center()
				if middle.distance_to(Geometry2D.get_closest_point_to_segment(middle, a, b)) - side * 0.7072 > radius:
					continue
				var d := _rect_segment(rect, a, b)
				if d > radius:
					continue
				var inside := cells.block_cells(block)
				if inside.is_empty():
					continue
				if d <= near and (lead.is_zero_approx() or _rect_segment(rect, a, b_near) <= near):
					for cell in inside:
						_wanted[Vector3i(cell.x, cell.y, 0)] = true
				else:
					_wanted[Vector3i(x, z, 1)] = true
	for key: Vector3i in _wanted:
		if not live.has(key) and not _in_flight.has(key):
			missing.append(key)
	_unwanted.clear()
	for key: Vector3i in live:
		if not _wanted.has(key):
			_unwanted.append(key)
	_lock.lock()
	# Units queued earlier and no longer wanted are dropped; the rest are sorted again with the new ones.
	var kept: Array[Vector3i] = []
	for key in _queue:
		if _wanted.has(key):
			kept.append(key)
		else:
			_in_flight.erase(key)
	for key in missing:
		kept.append(key)
		_in_flight[key] = true
	for key in kept:
		_priority[key] = _rect_point(unit_rect(key), _priority_at)
	kept.sort_custom(_better)
	_queue = kept
	_lock.unlock()
	if _threads.is_empty():
		if not hold_building:   # headless: made at once, best first
			_make_queued_now()
		return
	if not hold_building:
		for key in missing:
			_work.post()


## Headless: makes everything queued, in queue order.
func _make_queued_now() -> void:
	var queued := _queue.duplicate()
	_queue.clear()
	for key in queued:
		_arrived.append(_make(key))


## Order of the build queue: nearest to a point ahead of the camera first.
func _better(p: Vector3i, q: Vector3i) -> bool:
	return _rank(p) < _rank(q)


func _rank(key: Vector3i) -> float:
	var r: Variant = _priority.get(key)
	return r if r != null else _rect_point(unit_rect(key), _priority_at)


## A copy of the build queue, best first (tests).
func queued() -> Array[Vector3i]:
	_lock.lock()
	var out := _queue.duplicate()
	_lock.unlock()
	return out


## Lets held building go on (tests: see hold_building).
func release() -> void:
	hold_building = false
	if _threads.is_empty():
		_lock.lock()
		_make_queued_now()
		_lock.unlock()
	else:
		for i in queued().size():
			_work.post()


## [key, empty Node3D, instances, its kind MultiMeshes taken off it] (any thread: none is in the tree).
func _make(key: Vector3i) -> Array:
	var at := Vector2i(key.x, key.y)
	var far := key.z == 1
	var buffers := cells.make_block(at) if far else cells.make_cell(at)
	var node := cells.make_node(at, buffers, far)
	var kinds: Array[Node] = []
	for child in node.get_children():
		node.remove_child(child)
		kinds.append(child)
	return [key, node, DetailCells.count(buffers), kinds]


## Hands a node that is out of the tree to a ring thread to free (headless: freed now).
func _throw(node: Node) -> void:
	if _threads.is_empty():
		node.free()
		return
	_lock.lock()
	_trash.append(node)
	_lock.unlock()
	_work.post()


## Runs on each of the ring's threads.
func _make_units() -> void:
	while true:
		_work.wait()
		_lock.lock()
		var stop := _stopping
		var has := not _queue.is_empty() and not hold_building and not stop
		var key: Vector3i = _queue.pop_front() if has else Vector3i.ZERO
		var trash := _trash.duplicate()
		_trash.clear()
		_lock.unlock()
		for node: Node in trash:
			node.free()
		if stop:
			return
		if not has:
			continue
		var made: Array = []
		BakeThreads.first_alone(&"detail", func() -> void: made.append_array(_make(key)))
		_lock.lock()
		_built.append(made)
		_lock.unlock()


func _collect() -> void:
	_lock.lock()
	var built := _built.duplicate()
	_built.clear()
	_lock.unlock()
	_arrived.append_array(built)


## Live and wholly in (not still having its kinds added).
func _whole(key: Vector3i) -> bool:
	return live.has(key) and (_adding.is_empty() or _adding[0] != key)


## Whether a live unit that isn't wanted may go now: once what replaces it is wholly in, or when it's
## beyond the wanted area and keep_m.
func _may_leave(key: Vector3i, here: Vector3) -> bool:
	if key.z == 0:
		var block := DetailCells.block_of(Vector2i(key.x, key.y))
		var parent := Vector3i(block.x, block.y, 1)
		if _wanted.has(parent):
			return _whole(parent)
	else:
		var inside := cells.block_cells(Vector2i(key.x, key.y))
		if not inside.is_empty() and _wanted.has(Vector3i(inside[0].x, inside[0].y, 0)):
			for cell in inside:
				if not _whole(Vector3i(cell.x, cell.y, 0)):
					return false
			return true
	return reach <= 0.05 or _sweep_distance(key, here) > radius_m * reach + keep_m


## Whether something live of the other level already covers this unit's ground (then it needn't fade in).
func _replaces(key: Vector3i) -> bool:
	if key.z == 0:
		var block := DetailCells.block_of(Vector2i(key.x, key.y))
		return live.has(Vector3i(block.x, block.y, 1))
	for cell in cells.block_cells(Vector2i(key.x, key.y)):
		if live.has(Vector3i(cell.x, cell.y, 0)):
			return true
	return false


func _fade_in() -> void:
	if _fading.is_empty():
		return
	var now := Time.get_ticks_usec()
	var still: Array = []
	for entry: Array in _fading:
		var look: GeometryInstance3D = entry[1]
		var f := clampf((now - int(entry[2])) / (FADE_S * 1e6), 0.0, 1.0)
		look.set_instance_shader_parameter(&"fade", f)
		if f < 1.0:
			still.append(entry)
	_fading = still


## (G15) `budget`: what's left of budget_ms after choosing units this frame, so the whole update()
## stays near budget_ms. At least one step is taken a frame, so the ring never stalls.
func _take_steps(budget: float) -> void:
	var here := _last_at
	var leaving: Array[Vector3i] = []
	for key in _unwanted:
		if live.has(key) and (_adding.is_empty() or _adding[0] != key) and _may_leave(key, here):
			leaving.append(key)
	if _arrived.is_empty() and leaving.is_empty() and _adding.is_empty() and _removing.is_empty():
		return
	if _arrived.size() > 8:
		_drop_passed()
	if _arrived.size() > 1:
		_arrived.sort_custom(func(p: Array, q: Array) -> bool: return _better(p[0], q[0]))
	var started := Time.get_ticks_usec()
	var spent := 0.0
	var first := true
	while first or spent < budget:
		first = false
		var t := Time.get_ticks_usec()
		if not _removing.is_empty():
			# One kind out per step, then the empty unit.
			var node: Node3D = _removing[1]
			if node.get_child_count() > 0:
				var kind := node.get_child(node.get_child_count() - 1)
				node.remove_child(kind)
				_throw(kind)
				_step("remove kind", t)
			else:
				remove_child(node)
				_throw(node)
				_removing.clear()
				_step("remove", t)
		elif not _adding.is_empty():
			# One kind in per step.
			var kinds: Array = _adding[2]
			var look: GeometryInstance3D = kinds.pop_front()
			if _adding[3]:
				look.set_instance_shader_parameter(&"fade", 0.0)
				_fading.append([_adding[0], look, Time.get_ticks_usec()])
			if (look as MultiMeshInstance3D).multimesh.instance_count > TRIM_FROM:
				cells.trim(look as MultiMeshInstance3D, _trim_distance(_adding[0]))
			(_adding[1] as Node3D).add_child(look)
			if kinds.is_empty():
				_adding.clear()
			_step("add kind", t)
		elif not _arrived.is_empty() and (leaving.is_empty() or live.size() < _wanted.size() * CROWDED + 24.0):
			var made: Array = _arrived.pop_front()
			var key: Vector3i = made[0]
			_in_flight.erase(key)
			if live.has(key) or not _wanted.has(key):
				for node: Node in made[3]:   # not wanted any more
					_throw(node)
				_throw(made[1])
				_step("drop", t)
			else:
				add_child(made[1])
				live[key] = made[1]
				_counts[key] = made[2]
				instances += made[2]
				cells_made += 1
				if not (made[3] as Array).is_empty():
					_adding = [key, made[1], made[3], not _replaces(key)]
				_step("add", t)
		elif not leaving.is_empty():
			var key: Vector3i = leaving.pop_back()
			if not live.has(key):
				continue
			_removing = [key, live[key]]
			live.erase(key)
			instances -= _counts[key]
			_counts.erase(key)
			_unwanted.erase(key)
			if not _fading.is_empty():
				_fading = _fading.filter(func(entry: Array) -> bool: return entry[0] != key)
			continue   # its first step is taken next round
		else:
			break
		spent = (Time.get_ticks_usec() - started) / 1000.0
	step_frames += 1
	step_ms_total += spent
	worst_frame_ms = maxf(worst_frame_ms, spent)


## Throws away what arrived too late to be wanted. Flying fast these would pile up at the back of the line, each still holding its
## place in Godot's buffer.
func _drop_passed() -> void:
	var still: Array[Array] = []
	for made: Array in _arrived:
		var key: Vector3i = made[0]
		if _wanted.has(key) and not live.has(key):
			still.append(made)
			continue
		_in_flight.erase(key)
		for node: Node in made[3]:
			_throw(node)
		_throw(made[1])
	_arrived.assign(still)


func _step(what: String, since_usec: int) -> void:
	var took := (Time.get_ticks_usec() - since_usec) / 1000.0
	worst_step_ms = maxf(worst_step_ms, took)
	if took > SLOW_STEP_MS:
		slow_steps += 1   # (G15) counted, not printed: printing to the console took 10-17 ms of the frame
	stepped.emit(what, took)


## True when every wanted unit is in and nothing is being made or waiting to be added.
func is_settled() -> bool:
	if not _arrived.is_empty() or not _in_flight.is_empty() or not _adding.is_empty() or not _removing.is_empty():
		return false
	for key in _wanted:
		if not live.has(key):
			return false
	return true


## (G17) Measuring holes: of the 16 m cells on the map within `within_m` of the camera and inside the
## shaders' reach, [cells no live unit covers, cells within the near band covered only by a far cell].
func holes(within_m: float) -> Vector2i:
	if _last_at == Vector3.INF:
		return Vector2i.ZERO
	var here := _last_at
	var radius := minf(within_m, radius_m * reach)
	var near := near_band()
	var empty := 0
	var thin := 0
	var low := DetailCells.cell_of(Vector2(here.x, here.z) - Vector2.ONE * radius)
	var high := DetailCells.cell_of(Vector2(here.x, here.z) + Vector2.ONE * radius)
	for z in range(low.y, high.y + 1):
		for x in range(low.x, high.x + 1):
			var cell := Vector2i(x, z)
			var d := distance_to(cell, here)
			if d > radius or not cells.on_map(cell):
				continue
			if _whole(Vector3i(x, z, 0)):
				continue
			var block := DetailCells.block_of(cell)
			if _whole(Vector3i(block.x, block.y, 1)):
				if d < near * DetailCells.NEAR_START:
					thin += 1
				continue
			empty += 1
	return Vector2i(empty, thin)


func reset_stats() -> void:
	worst_step_ms = 0.0
	worst_frame_ms = 0.0
	step_frames = 0
	step_ms_total = 0.0
	worst_update_ms = 0.0
