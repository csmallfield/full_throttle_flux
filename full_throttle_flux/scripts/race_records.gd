class_name RaceRecords
extends RefCounted
## The best times on this computer, saved as JSON. RaceManager owns the one
## instance and adds what is known about the current race.
##
## One list per track, mode and category ("utopia/time_trial/best_lap"), fastest
## first, with the best PER_SHIP times of every ship. So the list of one ship and
## the list of all ships are both complete.

const PER_SHIP := 10

var _path: String
var _lists := {}


func _init(path: String) -> void:
	_path = path
	_load()


## Up to PER_SHIP entries, fastest first; of every ship when `ship_id` is empty.
## An entry has initials, time, ship_id and date.
func board(track_id: String, mode: String, category: String, ship_id := "") -> Array:
	var list: Array = _lists.get(_key(track_id, mode, category), [])
	return _of_ship(list, ship_id).slice(0, PER_SHIP)


func qualifies(track_id: String, mode: String, category: String, ship_id: String, time: float) -> bool:
	var own := board(track_id, mode, category, ship_id)
	return _is_time(time) and (own.size() < PER_SHIP or time < own[-1].time)


## 0-based place of `time` among all ships, or -1 outside the top PER_SHIP.
func rank(track_id: String, mode: String, category: String, time: float) -> int:
	var place := _place(board(track_id, mode, category), time)
	return place if _is_time(time) and place < PER_SHIP else -1


## Does nothing when the time isn't good enough. Call save() after the last one.
func add(track_id: String, mode: String, category: String, ship_id: String, initials: String, time: float) -> void:
	if qualifies(track_id, mode, category, ship_id, time):
		_insert(_key(track_id, mode, category), {
			"initials": initials,
			"time": time,
			"ship_id": ship_id,
			"date": Time.get_datetime_string_from_system(),
		})


func erase_all() -> void:
	_lists.clear()
	save()


func save() -> void:
	# Write beside the real file and swap, so a crash can't leave half a file.
	var tmp := _path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	var err := FileAccess.get_open_error()
	if file:
		file.store_string(JSON.stringify(_lists, "\t", true, true))
		err = file.get_error()
		file.close()
	if err == OK:
		err = DirAccess.rename_absolute(tmp, _path)
	if err != OK:
		push_error("RaceRecords: could not save %s (%s)" % [_path, error_string(err)])


func _load() -> void:
	if not FileAccess.file_exists(_path):
		return
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(_path)) != OK or not json.data is Dictionary:
		push_warning("RaceRecords: %s is damaged; kept as .bad, starting empty" % _path)
		DirAccess.rename_absolute(_path, _path + ".bad")
		return
	for key: String in json.data:
		var list: Variant = json.data[key]
		if not list is Array:
			continue
		for entry: Variant in list:
			if _is_entry(entry):
				_insert(key, entry)


func _insert(key: String, entry: Dictionary) -> void:
	var list: Array = _lists.get_or_add(key, [])
	list.insert(_place(list, entry.time), entry)
	var own := _of_ship(list, entry.ship_id)
	if own.size() > PER_SHIP:
		list.remove_at(list.rfind(own[-1]))


## Behind equal times: whoever was first keeps the place.
func _place(list: Array, time: float) -> int:
	for i in list.size():
		if time < list[i].time:
			return i
	return list.size()


func _of_ship(list: Array, ship_id: String) -> Array:
	return list.filter(func(e: Dictionary) -> bool: return ship_id == "" or e.ship_id == ship_id)


func _key(track_id: String, mode: String, category: String) -> String:
	return "%s/%s/%s" % [track_id, mode, category]


func _is_time(time: float) -> bool:
	return is_finite(time) and time > 0.0


func _is_entry(entry: Variant) -> bool:
	return entry is Dictionary and entry.get("initials") is String and entry.get("ship_id") is String \
			and entry.get("time") is float and _is_time(entry.time)
