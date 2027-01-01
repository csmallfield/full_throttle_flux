extends RefCounted
## Shares a bake stage's items (rows, candidates, pieces) out over the WorkerThreadPool, and keeps the
## threads clear of a Godot bug that crashed about one bake in fifty.
##
## The bug (4.7.2, gdscript_vm.cpp, OPCODE_OPERATOR): the first time a line runs an operator on a value
## whose type the compiler doesn't know (`a[0] < b[0]` on plain Arrays), GDScript stores a shortcut in the
## compiled code, first "ready", then the function to call. A second thread at that same line in between
## calls a function that isn't there yet. It can only happen while a line is new to the process.
##
## So: one item (the middle one: the map's edge is mostly skipped) is worked out alone before the threads
## start, which fills in the shortcuts. That can't reach every branch, so the other half of the fix is
## to write typed operators in anything threads run: `var low: float = each[1]`, then `v < low`.
## Reproduced by tools/thread_race.gd. Files that use this preload it as BakeThreads.

## How many times each kind of streaming job runs alone in a process before several may run at once.
const ALONE := 4

static var _gate := Mutex.new()
static var _runs: Dictionary[StringName, int] = {}


## The same care for threads that take jobs as they come (the streamer's, the detail ring's): the first
## few jobs of a kind run one at a time, later ones freely.
static func first_alone(kind: StringName, work: Callable) -> void:
	_gate.lock()
	var runs: int = _runs.get(kind, 0)
	if runs < ALONE:
		work.call()
		_runs[kind] = runs + 1
		_gate.unlock()
		return
	_gate.unlock()
	work.call()


## Starts `work.call(k, i)` for every i in 0..items-1 on `threads` threads: thread k takes every
## threads-th item. Returns the group task, for wait() (or for is_group_task_completed first).
static func start(items: int, threads: int, work: Callable, what: String) -> int:
	if items <= 0:
		return -1
	var alone := items >> 1
	work.call(0, alone)
	var share := func(k: int) -> void:
		for i in range(k, items, threads):
			if i != alone:
				work.call(k, i)
	return WorkerThreadPool.add_group_task(share, threads, threads, true, what)


static func is_done(task: int) -> bool:
	return task < 0 or WorkerThreadPool.is_group_task_completed(task)


static func wait(task: int) -> void:
	if task >= 0:
		WorkerThreadPool.wait_for_group_task_completion(task)


static func run(items: int, threads: int, work: Callable, what: String) -> void:
	wait(start(items, threads, work, what))
