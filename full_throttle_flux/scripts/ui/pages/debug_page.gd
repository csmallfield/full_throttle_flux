class_name DebugPage
extends MenuPage
## Switches for the debug readout (DebugHUD), in test builds only.


func _build() -> void:
	var list: Array[MenuRow] = [MenuRow.on_off("Debug readout", "debug/on")]
	for key: String in DebugHUD.GROUPS:
		list.append(MenuRow.on_off(DebugHUD.GROUPS[key], key))
	list[1].separated()
	build_side_list("Debug", "Test builds", list, 58)
