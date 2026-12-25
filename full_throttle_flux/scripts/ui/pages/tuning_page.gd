class_name TuningPage
extends MenuPage
## Dead zones, sensitivity and pitch direction of one controller.

var _device: String


func _init(device: String) -> void:
	_device = device


func _build() -> void:
	build_list("Tuning", Controls.device_name(_device), [
		_slider("Steering dead zone", "steer_start")
				.with_help("How far you move before steering or pitch starts. Raise it if the ship drifts by itself."),
		_slider("Steering sensitivity", "steer_sensitivity")
				.with_help("Higher turns more for the same movement. Full steering stays the same."),
		_slider("Pedal and trigger start", "pedal_start")
				.with_help("How far you press before a pedal or trigger counts."),
		MenuRow.choice("Flip pitch", ["Off", "On"], int(Controls.tuning(_device, "flip_pitch")), func(v: int) -> void:
			Controls.set_tuning(_device, "flip_pitch", v == 1))
				.with_help("Swaps nose up and nose down."),
	], 78)
	if not MenuStyle.is_wide():
		add_dark_panel(Rect2(1330, 584, 530, 0)).add_child(LiveBar.game_input())


func _slider(text: String, key: String) -> MenuRow:
	return MenuRow.slider(text, Controls.tuning(_device, key), func(v: int) -> void:
		Controls.set_tuning(_device, key, v))
