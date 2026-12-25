extends CanvasLayer
class_name DebugHUD
## Live readout of the player's ship, for test builds. F2 or the Debug page of
## the pause menu switches it on; each group has its own switch there. The
## weather group is a separate panel, see EnvDebugOverlay.

const GROUPS := {
	"debug/frame_rate": "Frame rate", "debug/speed": "Speed", "debug/hover": "Hover",
	"debug/track": "Track", "debug/handling": "Handling", "debug/input": "Input",
	"debug/visuals": "Visuals", "debug/orientation": "Orientation",
	"debug/position": "Position", "debug/respawn": "Respawn", "debug/weather": "Weather",
}

var ship: ShipController
var _label: Label
var _panel: PanelContainer


func _ready() -> void:
	_panel = PanelContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_theme_stylebox_override("panel", MenuStyle.pad(
			MenuStyle.box(Color(MenuStyle.DARK, 0.75), 20), 24, 12, 24, 12))
	ScreenFit.pin(_panel, Vector2(1, 0), Rect2(1860, 220, 0, 0))
	_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	add_child(_panel)
	_label = MenuStyle.label("", 20)
	_panel.add_child(_label)
	_show_or_hide()
	Settings.changed.connect(func(key: String, _v: Variant) -> void:
		if key.begins_with("debug/"):
			_show_or_hide())
	DebugKeys.bind(KEY_F2, "Debug readout", func() -> void: Settings.put("debug/on", not Settings.get_value("debug/on")),
		func() -> String: return "on" if Settings.get_value("debug/on") else "off", self)


func _show_or_hide() -> void:
	_panel.visible = Settings.get_value("debug/on")


func _process(_delta: float) -> void:
	if not _panel.visible:
		return
	var lines := PackedStringArray()
	if Settings.get_value("debug/frame_rate"):
		var fps := maxf(Engine.get_frames_per_second(), 1.0)
		lines.append("%d fps, %.1f ms" % [fps, 1000.0 / fps])
	if is_instance_valid(ship):
		for key: String in GROUPS:
			if Settings.get_value(key):
				_add_group(key.get_slice("/", 1), lines)
	_label.text = "\n".join(lines)


func _add_group(group: String, lines: PackedStringArray) -> void:
	match group:
		"speed":
			var speed := ship.velocity.length()
			lines.append("Speed %.1f of %.1f (%.0f%%)" % [speed, ship.max_speed, speed / ship.max_speed * 100.0])
			lines.append("Velocity %s" % _v(ship.velocity))
		"hover":
			lines.append("Grounded %s, airborne %.2f s" % ["yes" if ship.is_grounded else "no", ship.time_since_grounded])
			lines.append("Height %.2f, target %.2f, error %+.2f" % [
				ship.ground_distance, ship._hover_height, ship._hover_height - ship.ground_distance])
		"track":
			var n := ship.current_track_normal
			lines.append("Track normal %s" % _v(n))
			lines.append("Slope %.1f°, %s" % [rad_to_deg(n.angle_to(Vector3.UP)), _slope_kind(n)])
		"handling":
			lines.append("Grip %.2f of %.2f (%.0f%%)" % [ship.current_grip, ship._grip, ship.current_grip / ship._grip * 100.0])
			lines.append("Airbrakes left %.0f%%, right %.0f%%" % [ship.airbrake_left * 100.0, ship.airbrake_right * 100.0])
		"input":
			lines.append("Throttle %+.2f, steering %+.2f, pitch %+.2f" % [ship.throttle_input, ship.steer_input, ship.pitch_input])
		"visuals":
			lines.append("Model pitch %+.1f°, roll %+.1f°, accel %+.1f°" % [
				rad_to_deg(ship.visual_pitch), rad_to_deg(ship.visual_roll), rad_to_deg(ship.visual_accel_pitch)])
		"orientation":
			var up := ship.global_transform.basis.y
			var fwd := -ship.global_transform.basis.z
			lines.append("Up %s, forward %s" % [_v(up), _v(fwd)])
			lines.append("Body pitch %+.1f°, roll %+.1f°" % [rad_to_deg(asin(clampf(-fwd.y, -1, 1))), rad_to_deg(asin(clampf(up.x, -1, 1)))])
		"position":
			lines.append("Position %s" % _v(ship.global_position))
		"respawn":
			lines.append("Safe position %s, lowest %.1f" % [_v(ship.last_safe_position), ship.respawn_y_threshold])


func _slope_kind(normal: Vector3) -> String:
	var side := Vector3(normal.x, 0, normal.z)
	var fwd := -ship.global_transform.basis.z
	fwd.y = 0.0
	if rad_to_deg(normal.angle_to(Vector3.UP)) <= 2.0 or side.length() < 0.01:
		return "flat"
	var along := fwd.normalized().dot(side.normalized())
	return "uphill" if along < -0.3 else "downhill" if along > 0.3 else "banking"


static func _v(v: Vector3) -> String:
	return "(%.1f, %.1f, %.1f)" % [v.x, v.y, v.z]
