@tool
extends Node
## Art pass tutorial: the editor pictures for docs/art-pass, taken in a running
## editor so they show what you'll actually see. Open the launcher scene with
## ART_TOUR set:
##
##   ART_TOUR=<absolute folder> godot -e --path . res://tools/art_pass/art_pass_tour.tscn
##
## ART_TOUR_ONLY=<prefix>[,<prefix>] retakes only those shots. It opens scenes
## and selects nodes but changes and saves nothing; it quits when done. The
## in-game pictures come from art_pass_tour.gd.

const ASSET := "res://scenes/tracks/hairpin_alley/assets/frontage/hp_frontage_L_B009/hp_frontage_L_B009.tscn"
const LAYOUT := "res://scenes/tracks/hairpin_alley/hairpin_layout.tscn"

var out := ""
var only := ""
var ei: Object
var tree: SceneTree


func _ready() -> void:
	if not Engine.is_editor_hint() or OS.get_environment("ART_TOUR") == "":
		return
	if get_parent() != get_tree().root:
		# Started by the launcher scene: move to the root so switching scene
		# tabs doesn't take this node out of the tree.
		var driver: Node = (load("res://tools/art_pass/art_pass_tour_editor.gd") as GDScript).new()
		get_tree().root.add_child.call_deferred(driver)
		return
	out = OS.get_environment("ART_TOUR")
	only = OS.get_environment("ART_TOUR_ONLY")
	DirAccess.make_dir_recursive_absolute(out)
	ei = Engine.get_singleton("EditorInterface")
	tree = get_tree()
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _wants(name: String) -> bool:
	if only == "":
		return true
	for p in only.split(","):
		if name.begins_with(p):
			return true
	return false


func _shot(name: String, area := Rect2()) -> void:
	if not _wants(name):
		return
	await _frames(8)
	await RenderingServer.frame_post_draw
	var img := tree.root.get_texture().get_image()
	if area.size != Vector2.ZERO:
		img = img.get_region(Rect2i(area))
	img.convert(Image.FORMAT_RGB8)
	var err := img.save_jpg("%s/%s.jpg" % [out, name], 0.88)
	print("ARTTOUR %s %s %s" % [name, img.get_size(), error_string(err)])


func _dock_rect(cls: String, height := 0.0) -> Rect2:
	var found: Array = ei.get_base_control().find_children("*", cls, true, false)
	var r := (found[0] as Control).get_global_rect() if not found.is_empty() else Rect2()
	if height > 0.0:
		r.size.y = minf(r.size.y, height)
	return r


## The Inspector with the node picker above it, cut to `height` if given.
func _inspector_rect(height := 0.0) -> Rect2:
	var r: Rect2 = (ei.get_inspector() as Control).get_global_rect()
	r = Rect2(r.position - Vector2(0, 46), r.size + Vector2(0, 46))
	if height > 0.0:
		r.size.y = minf(r.size.y, height)
	return r


func _select(n: Node) -> void:
	var sel: Object = ei.get_selection()
	sel.clear()
	sel.add_node(n)
	ei.edit_node(n)
	await _frames(6)


func _look(from: Vector3, to: Vector3) -> void:
	var cam: Camera3D = ei.get_editor_viewport_3d(0).get_camera_3d()
	cam.far = 30000.0
	cam.global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)


func _open(path: String) -> Node:
	ei.open_scene_from_path(path)
	await _frames(20)
	return ei.get_edited_scene_root()


## The split that sets the left docks' width, and its offset to put back.
var _split: SplitContainer
var _split_was := 0

func _widen_left(by: int) -> void:
	var n: Node = _dock_node("SceneTreeDock")
	while n and not (n is SplitContainer and not (n as SplitContainer).vertical):
		n = n.get_parent()
	if n == null:
		return
	_split = n
	_split_was = _split.split_offset
	_split.split_offset += by
	await _frames(6)


func _dock_node(cls: String) -> Control:
	var found: Array = ei.get_base_control().find_children("*", cls, true, false)
	return found[0] if not found.is_empty() else null


## Opens the Inspector's Metadata section, so the asset's tags show.
func _unfold_metadata() -> void:
	for sec: Node in (ei.get_inspector() as Node).find_children("*", "EditorInspectorSection", true, false):
		if String(sec.get("tooltip_text")).to_lower().contains("metadata") or str(sec.get("section")).contains("metadata"):
			sec.call("unfold")
	await _frames(6)


func _run() -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	await _frames(30)
	ei.set_main_screen_editor("3D")
	await _widen_left(150)

	# One asset scene: the root with its metadata, Greybox under it.
	var asset := await _open(ASSET)
	await _select(asset)
	await _unfold_metadata()
	var size: Vector3 = asset.get_meta("ftf_greybox_size", Vector3(60, 100, 60))
	var c := Vector3(0, size.y * 0.45, 0)
	_look(c + Vector3(1.1, 0.5, -1.0).normalized() * size.y * 1.6, c)
	await _shot("ed_asset")
	await _shot("ed_asset_tree", _dock_rect("SceneTreeDock", 150))
	await _shot("ed_asset_inspector", _inspector_rect(590))

	# The layout: one group per district, one instance per placement.
	var layout := await _open(LAYOUT)
	var bc := layout.get_node_or_null("Infill/BackgroundCity")
	var b009 := layout.find_child("hp_frontage_L_B009", true, false) as Node3D
	if b009:
		await _select(b009)
		var p := b009.global_position + Vector3(0, 50, 0)
		_look(p + Vector3(-1.0, 0.75, 1.0).normalized() * 420.0, p)
		await _shot("ed_layout")
		await _shot("ed_layout_tree", _dock_rect("SceneTreeDock"))
		await _shot("ed_layout_inspector", _inspector_rect(400))
	if bc:
		await _select(bc)
		await _shot("ed_scatter_inspector", _inspector_rect(310))

	# Where an asset's files live.
	var fs: Object = ei.get_file_system_dock()
	fs.call("navigate_to_path", ASSET)
	await _frames(10)
	await _shot("ed_filesystem", _dock_rect("FileSystemDock"))

	if _split:
		_split.split_offset = _split_was
		await _frames(4)
	print("ARTTOUR done")
	tree.quit()
