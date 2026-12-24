extends SceneTree
## Loads CS_SCRIPT once the autoloads exist (a -s script compiles before them).
func _initialize() -> void:
	var n := Node.new()
	n.set_script(load(get_script().resource_path.get_base_dir().path_join(OS.get_environment("CS_SCRIPT"))))
	root.add_child.call_deferred(n)
