extends Node
## Autoload that registers the input map in code, so the bindings are easy to
## read and edit here. Remapping in Project Settings > Input Map also works;
## any action already defined there is left alone and only gets these as extras.
##
## Joystick axis numbers vary by device. These defaults suit an Xbox-style
## gamepad or a basic stick. On a HOTAS, check axis numbers with a joystick
## tester and change them below (or set Aircraft.throttle_axis for an absolute
## throttle lever).

func _ready() -> void:
	get_tree().auto_accept_quit = false  # quit_game() handles closing the window
	# Primary flight controls. Stick back = nose up.
	_add("pitch_up", [_key(KEY_S), _key(KEY_DOWN), _axis(JOY_AXIS_LEFT_Y, 1.0)])
	_add("pitch_down", [_key(KEY_W), _key(KEY_UP), _axis(JOY_AXIS_LEFT_Y, -1.0)])
	_add("roll_left", [_key(KEY_A), _key(KEY_LEFT), _axis(JOY_AXIS_LEFT_X, -1.0)])
	_add("roll_right", [_key(KEY_D), _key(KEY_RIGHT), _axis(JOY_AXIS_LEFT_X, 1.0)])
	_add("yaw_left", [_key(KEY_Q), _axis(JOY_AXIS_RIGHT_X, -1.0)])
	_add("yaw_right", [_key(KEY_E), _axis(JOY_AXIS_RIGHT_X, 1.0)])

	# Throttle (incremental). Triggers on a gamepad.
	_add("throttle_up", [_key(KEY_SHIFT), _key(KEY_EQUAL), _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)])
	_add("throttle_down", [_key(KEY_CTRL), _key(KEY_MINUS), _axis(JOY_AXIS_TRIGGER_LEFT, 1.0)])

	# Elevator trim.
	_add("trim_up", [_key(KEY_BRACKETRIGHT), _btn(JOY_BUTTON_DPAD_DOWN)])
	_add("trim_down", [_key(KEY_BRACKETLEFT), _btn(JOY_BUTTON_DPAD_UP)])

	# Systems.
	_add("brakes", [_key(KEY_B), _key(KEY_SPACE), _btn(JOY_BUTTON_A)])
	_add("flaps_down", [_key(KEY_F), _btn(JOY_BUTTON_RIGHT_SHOULDER)])
	_add("flaps_up", [_key(KEY_G), _btn(JOY_BUTTON_LEFT_SHOULDER)])
	_add("camera_toggle", [_key(KEY_C), _btn(JOY_BUTTON_Y)])
	# Look around: J / K (or hold the right mouse button and drag). On a gamepad, hold Y and
	# use the right stick; a quick tap of Y still switches camera.
	_add("look_left", [_key(KEY_J)])
	_add("look_right", [_key(KEY_K)])
	_add("look_hold", [_btn(JOY_BUTTON_Y)])
	_add("look_pad_left", [_axis(JOY_AXIS_RIGHT_X, -1.0)], 0.15)
	_add("look_pad_right", [_axis(JOY_AXIS_RIGHT_X, 1.0)], 0.15)
	_add("look_pad_up", [_axis(JOY_AXIS_RIGHT_Y, -1.0)], 0.15)
	_add("look_pad_down", [_axis(JOY_AXIS_RIGHT_Y, 1.0)], 0.15)
	_add("reset_runway", [_key(KEY_R), _btn(JOY_BUTTON_BACK)])
	_add("reset_air", [_key(KEY_T), _btn(JOY_BUTTON_START)])
	_add("weather", [_key(KEY_V)])
	_add("gear", [_key(KEY_I), _btn(JOY_BUTTON_LEFT_STICK)])
	_add("aircraft", [_key(KEY_Y)])
	_add("time_of_day", [_key(KEY_L)])
	_add("location", [_key(KEY_O)])
	_add("imagery", [_key(KEY_F2)])
	_add("autothrottle", [_key(KEY_F3)])
	_add("autoland", [_key(KEY_F4)])
	_add("auto_rudder", [_key(KEY_U)])
	_add("stick_sensitivity", [_key(KEY_X), _btn(JOY_BUTTON_RIGHT_STICK)])
	# Autopilot and navigation. P holds the current heading and altitude; H (or P while the
	# map is open) flies to the destination. While the autopilot is on, the d-pad sets its
	# altitude (up/down) and heading (left/right); while the map is open, left/right pick a destination.
	_add("autopilot", [_key(KEY_P), _btn(JOY_BUTTON_X)])
	_add("ap_alt_up", [_key(KEY_PAGEUP), _btn(JOY_BUTTON_DPAD_UP)])
	_add("ap_alt_down", [_key(KEY_PAGEDOWN), _btn(JOY_BUTTON_DPAD_DOWN)])
	_add("hdg_left", [_key(KEY_COMMA), _btn(JOY_BUTTON_DPAD_LEFT)])
	_add("hdg_right", [_key(KEY_PERIOD), _btn(JOY_BUTTON_DPAD_RIGHT)])
	_add("ap_nav", [_key(KEY_H)])
	_add("destination", [_key(KEY_N)])
	_add("map", [_key(KEY_TAB), _btn(JOY_BUTTON_B)])
	# Map zoom: Z cycles, the mouse wheel and the right stick (up/down) zoom in and out.
	_add("map_zoom", [_key(KEY_Z)])
	_add("map_zoom_in", [_axis(JOY_AXIS_RIGHT_Y, -1.0)], 0.2)
	_add("map_zoom_out", [_axis(JOY_AXIS_RIGHT_Y, 1.0)], 0.2)
	_add("quit", [_key(KEY_ESCAPE)])


const MENU_SCENE := "res://scenes/menu.tscn"


## Esc: from a flight, back to the start menu; from the menu, quit.
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("quit"):
		var scene := get_tree().current_scene
		if scene and scene.scene_file_path != MENU_SCENE and ResourceLoader.exists(MENU_SCENE):
			get_tree().call_group("sound", "queue_free")
			await get_tree().process_frame
			get_tree().change_scene_to_file(MENU_SCENE)
		else:
			quit_game()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		quit_game()


## Release audio before the scene is torn down (playing sounds freed during the final
## teardown leak warnings in Godot 4.7), then quit.
func quit_game() -> void:
	get_tree().call_group("sound", "queue_free")
	await get_tree().process_frame
	get_tree().quit()


func _add(action: StringName, events: Array, deadzone := 0.12) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, deadzone)
	for e in events:
		InputMap.action_add_event(action, e)


func _key(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	return e


func _axis(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = value
	return e


func _btn(button: JoyButton) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	return e
