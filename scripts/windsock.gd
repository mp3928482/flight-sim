extends Node3D
## A runway windsock that shows the aircraft's current wind and gusts.
## It hangs limp in calm air and stands out fully at about 15 kt.

var _pivot: Node3D
var _aircraft: Node3D


func _ready() -> void:
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.85, 0.85, 0.85)
	pole_mat.metallic = 0.6
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.06
	pm.bottom_radius = 0.08
	pm.height = 6.0
	pm.material = pole_mat
	pole.mesh = pm
	pole.position.y = 3.0
	add_child(pole)

	_pivot = Node3D.new()
	_pivot.position.y = 5.9
	add_child(_pivot)
	# Alternating orange and white bands, tapering away from the pole.
	for k in 5:
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(1.0, 0.38, 0.05) if k % 2 == 0 else Color(0.95, 0.95, 0.95)
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		var cm := CylinderMesh.new()
		cm.top_radius = 0.45 - k * 0.055
		cm.bottom_radius = 0.45 - (k + 1) * 0.055
		cm.height = 0.7
		cm.cap_top = false
		cm.cap_bottom = false
		cm.material = m
		var seg := MeshInstance3D.new()
		seg.mesh = cm
		# The cylinder's axis is Y. Lay it along -Z (away from the pole).
		seg.rotation_degrees.x = 90.0
		seg.position = Vector3(0, 0, -0.35 - k * 0.7)
		_pivot.add_child(seg)


func _process(delta: float) -> void:
	if _aircraft == null:
		_aircraft = get_tree().get_first_node_in_group("aircraft")
		if _aircraft == null:
			return
	var wind: Vector3 = _aircraft.call("wind_at", global_position + Vector3(0, 6, 0), 6.0)
	wind += _aircraft.call("_gust_at", global_position + Vector3(0, 6, 0))
	wind.y = 0.0
	var speed_kt := wind.length() / 0.514444
	var stand := clampf(speed_kt / 15.0, 0.0, 1.0)
	var target := _pivot.basis
	if wind.length() > 0.2:
		# Point the sock downwind (-Z along the wind), drooping more in light wind.
		var yaw := atan2(-wind.x, -wind.z)
		target = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -deg_to_rad(lerpf(80.0, 3.0, stand)))
	else:
		target = Basis(Vector3.RIGHT, -deg_to_rad(85.0))
	_pivot.basis = _pivot.basis.slerp(target.orthonormalized(), 1.0 - exp(-3.0 * delta)).orthonormalized()
