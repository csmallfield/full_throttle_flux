extends SceneTree
## Bootstrap for track_camera_baker.gd (typed script, loaded after autoloads exist).
func _initialize() -> void:
	await process_frame
	var d: Node = load("res://tools/dev/track_camera_baker.gd").new()
	d.name = "TrackCameraBaker"
	root.add_child(d)
