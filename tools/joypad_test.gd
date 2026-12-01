extends SceneTree
## Controller diagnostic. Run from the project folder:
##   godot --headless --path . -s res://tools/joypad_test.gd
## It lists connected controllers and whether Godot knows their layout. Then for
## 25 seconds it prints every action the flight sim sees, so you can move each
## stick and press each button to check the bindings.

var _t := 0.0
var _last := {}
const ACTIONS := ["pitch_up", "pitch_down", "roll_left", "roll_right", "yaw_left", "yaw_right",
	"throttle_up", "throttle_down", "trim_up", "trim_down", "brakes", "flaps_down",
	"flaps_up", "camera_toggle", "reset_runway", "reset_air"]


func _initialize() -> void:
	if not InputMap.has_action("pitch_up"):
		root.add_child(load("res://scripts/controls.gd").new())
	Input.joy_connection_changed.connect(_on_joy_changed)
	_report()
	print("\nMove the sticks and press buttons for the next 25 s...\n")


func _on_joy_changed(device: int, connected: bool) -> void:
	print("Controller %d %s" % [device, "connected" if connected else "DISCONNECTED"])
	if connected:
		_report()


func _report() -> void:
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		print("No controllers detected.")
	for d in pads:
		print("Device %d: '%s'  guid=%s  known_layout=%s" % [d, Input.get_joy_name(d), Input.get_joy_guid(d), Input.is_joy_known(d)])
		print("  info: ", Input.get_joy_info(d))


func _process(delta: float) -> bool:
	_t += delta
	for a in ACTIONS:
		var v := snappedf(Input.get_action_strength(a), 0.1)
		if v != _last.get(a, 0.0):
			_last[a] = v
			print("%-14s %.1f" % [a, v])
	# Raw device state as well, so unmapped buttons and axes still show up.
	for d in Input.get_connected_joypads():
		for b in JOY_BUTTON_SDL_MAX:
			var pressed := Input.is_joy_button_pressed(d, b)
			if pressed != _last.get("b%d_%d" % [d, b], false):
				_last["b%d_%d" % [d, b]] = pressed
				print("  raw button %d %s" % [b, "down" if pressed else "up"])
		for ax in JOY_AXIS_SDL_MAX:
			var v := snappedf(Input.get_joy_axis(d, ax), 0.5)
			if v != _last.get("a%d_%d" % [d, ax], 0.0):
				_last["a%d_%d" % [d, ax]] = v
				print("  raw axis %d = %.1f" % [ax, v])
	return _t > float(OS.get_environment("JOY_SECS") if OS.has_environment("JOY_SECS") else "25")
