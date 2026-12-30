extends SceneTree
## Bootstrap for ai_parity_check.gd (typed script, loaded after autoloads exist).
func _initialize() -> void:
	await process_frame
	var d: Node = load("res://tools/dev/ai_parity_check.gd").new()
	d.name = "AIParityCheck"
	root.add_child(d)
