extends Camera3D
## Chase camera and cockpit camera. Press C (or tap gamepad Y) to switch.
##
## Looking around works in both views:
##   J / K               look left / right while held
##   right mouse drag    look anywhere while the button is held
##   hold Y + right stick look anywhere (gamepad); the stick doesn't steer meanwhile
## Let go and the view swings back to straight ahead. In the chase view the camera
## orbits the aircraft, so a full look to the side or back shows the plane from there.

@export var target_path: NodePath
@export var chase_offset := Vector3(0, 3.0, 14.0)
@export var chase_stiffness := 6.0
@export var chase_fov := 70.0
@export var cockpit_fov := 80.0
@export var key_look_deg := 90.0       # how far J / K turn your head
@export var cockpit_max_yaw_deg := 140.0
@export var chase_max_yaw_deg := 180.0
@export var mouse_sensitivity := 0.005  # radians per pixel

var _mode := 0  # 0 = chase, 1 = cockpit
var cockpit_view: bool:
	get: return _mode == 1
var _look := Vector2.ZERO        # yaw (+ = left), pitch (+ = up), radians, smoothed
var _mouse_look := Vector2.ZERO
var _mouse_held := false
var _pad_looked := false         # Y was used to look, so its release doesn't switch camera
@onready var _target: Aircraft = get_node(target_path)
@onready var _cockpit: Marker3D = _target.get_node("CockpitCamera")


func _ready() -> void:
	# This camera moves in _process, so turn interpolation off and read the
	# aircraft's interpolated transform instead.
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		_mouse_held = event.pressed
		if not event.pressed:
			_mouse_look = Vector2.ZERO
	elif event is InputEventMouseMotion and _mouse_held:
		_mouse_look -= event.relative * mouse_sensitivity
		_mouse_look.x = clampf(_mouse_look.x, -PI, PI)
		_mouse_look.y = clampf(_mouse_look.y, deg_to_rad(-60.0), deg_to_rad(60.0))


func _process(delta: float) -> void:
	# The keyboard C switches on press; the gamepad Y on release, unless it was held to look.
	var pad_stick := Vector2(Input.get_axis("look_pad_right", "look_pad_left"),
		Input.get_axis("look_pad_down", "look_pad_up"))
	if Input.is_action_pressed("look_hold") and pad_stick.length() > 0.3:
		_pad_looked = true
	if Input.is_action_just_released("look_hold"):
		if not _pad_looked:
			_mode = (_mode + 1) % 2
		_pad_looked = false
	elif Input.is_action_just_pressed("camera_toggle") and not Input.is_action_pressed("look_hold"):
		_mode = (_mode + 1) % 2

	# Where to look: keys, the gamepad stick (while Y is held), then the mouse.
	var max_yaw := deg_to_rad(cockpit_max_yaw_deg if _mode == 1 else chase_max_yaw_deg)
	var want := Vector2(Input.get_axis("look_right", "look_left") * deg_to_rad(key_look_deg), 0.0)
	if Input.is_action_pressed("look_hold"):
		want += Vector2(pad_stick.x * max_yaw, pad_stick.y * deg_to_rad(50.0))
	if _mouse_held:
		want += _mouse_look
	want.x = clampf(want.x, -max_yaw, max_yaw)
	want.y = clampf(want.y, deg_to_rad(-60.0), deg_to_rad(60.0))
	# The mouse follows directly; keys and stick swing the view smoothly.
	_look = _look.lerp(want, 1.0 - exp(-(30.0 if _mouse_held else 7.0) * delta))

	var t := _target.get_global_transform_interpolated()
	if _mode == 1:
		# Turn the head (yaw about the aircraft's up axis, then pitch), leaning a little
		# towards the side you look at.
		var yaw := Basis(Vector3.UP, _look.x)
		var eye := _cockpit.position + Vector3(-0.07 * sin(_look.x), 0.0, 0.03 * (1.0 - cos(_look.x)))
		global_transform = t * Transform3D(yaw * _cockpit.basis * Basis(Vector3.RIGHT, _look.y), eye)
		# Stall buffet shakes the cockpit view.
		if _target.buffet > 0.0:
			var k := _target.buffet * 0.006
			var ms := Time.get_ticks_msec() * 0.001
			rotate_object_local(Vector3.RIGHT, sin(ms * 71.0) * k)
			rotate_object_local(Vector3.FORWARD, sin(ms * 53.0 + 1.3) * k * 0.7)
		fov = cockpit_fov
		return

	fov = chase_fov
	# Orbit: swing the chase position round the aircraft; looking up lowers the camera.
	# (Not too far, or the camera would end up underground.)
	var orbit := Basis(Vector3.UP, _look.x) * Basis(Vector3.RIGHT, clampf(_look.y, deg_to_rad(-60.0), deg_to_rad(10.0)))
	var desired := t * (orbit * chase_offset)
	global_position = global_position.lerp(desired, 1.0 - exp(-chase_stiffness * delta))
	var up := t.basis.y.lerp(Vector3.UP, 0.5).normalized()
	var look_at_point := t * (Basis(Vector3.UP, _look.x) * Vector3(0, 1.0, -8.0))
	if not global_position.is_equal_approx(look_at_point):
		look_at(look_at_point, up)
	if _target.buffet > 0.0:
		rotate_object_local(Vector3.RIGHT, sin(Time.get_ticks_msec() * 0.071) * _target.buffet * 0.004)
