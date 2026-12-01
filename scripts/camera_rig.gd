extends Camera3D
## Chase camera and cockpit camera. Press C (or gamepad Y) to switch.

@export var target_path: NodePath
@export var chase_offset := Vector3(0, 3.0, 14.0)
@export var chase_stiffness := 6.0
@export var chase_fov := 70.0
@export var cockpit_fov := 80.0

var _mode := 0  # 0 = chase, 1 = cockpit
var cockpit_view: bool:
	get: return _mode == 1
@onready var _target: Aircraft = get_node(target_path)
@onready var _cockpit: Marker3D = _target.get_node("CockpitCamera")


func _ready() -> void:
	# This camera moves in _process, so turn interpolation off and read the
	# aircraft's interpolated transform instead.
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _process(delta: float) -> void:
	if Input.is_action_just_pressed("camera_toggle"):
		_mode = (_mode + 1) % 2

	var t := _target.get_global_transform_interpolated()
	if _mode == 1:
		global_transform = t * _cockpit.transform
		# Stall buffet shakes the cockpit view.
		if _target.buffet > 0.0:
			var k := _target.buffet * 0.006
			var ms := Time.get_ticks_msec() * 0.001
			rotate_object_local(Vector3.RIGHT, sin(ms * 71.0) * k)
			rotate_object_local(Vector3.FORWARD, sin(ms * 53.0 + 1.3) * k * 0.7)
		fov = cockpit_fov
		return

	fov = chase_fov
	var desired := t * chase_offset
	global_position = global_position.lerp(desired, 1.0 - exp(-chase_stiffness * delta))
	var up := t.basis.y.lerp(Vector3.UP, 0.5).normalized()
	var look_at_point := t * Vector3(0, 1.0, -8.0)
	if not global_position.is_equal_approx(look_at_point):
		look_at(look_at_point, up)
	if _target.buffet > 0.0:
		rotate_object_local(Vector3.RIGHT, sin(Time.get_ticks_msec() * 0.071) * _target.buffet * 0.004)
