extends SceneTree
## Bootstrap for hover_drop_probe.gd (typed script, loaded after autoloads exist).
func _initialize() -> void:
	await process_frame
	var scr = load("res://tools/dev/hover_drop_probe.gd")
	if scr == null or not scr.can_instantiate():
		push_error("hover_drop_probe.gd failed to load")
		quit(1)
		return
	var d: Node = scr.new()
	d.name = "HoverDropProbe"
	root.add_child(d)
