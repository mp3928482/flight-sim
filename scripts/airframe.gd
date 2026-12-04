@tool
class_name Airframe
extends Node3D
## Builds a generic four-seat airframe entirely in code: by default a high-wing trainer
## (Cessna 172 class) with struts and faired fixed gear; with the "fast" type from Fleet,
## a low-wing retractable (Bonanza class) with a longer nose and a three-blade prop.
## It includes a lofted fuselage, NACA-airfoil wings and tail, hinged control surfaces,
## landing gear, a twisted propeller, nav lights and a cockpit with working instruments.
##
## It is a @tool script, so the model also shows in the editor. Change the numbers
## here and reopen the scene to see the result.
## Axes: -Z = nose, +Y = up, +X = right wing. The origin is the centre of gravity.

enum { BODY, SKIN, ACCENT, GLASS, DARK, INTERIOR, METAL, PROP, TIP, PANEL, ACCENT_RED }

const FUS_SEGMENTS := 48
const FUS_SQUARENESS := 2.6   # superellipse exponent: 2 = ellipse, higher = boxier
## Fuselage stations: [z, top, bottom, half-width]. Smoothly interpolated.
const FUSELAGE := [
	[-3.00, 0.12, -0.40, 0.34],
	[-2.70, 0.22, -0.52, 0.48],
	[-2.20, 0.28, -0.58, 0.54],
	[-1.80, 0.32, -0.60, 0.56],
	[-1.40, 0.62, -0.62, 0.57],
	[-1.00, 0.80, -0.62, 0.57],
	[-0.20, 0.83, -0.60, 0.57],
	[0.60, 0.81, -0.52, 0.55],
	[1.40, 0.73, -0.36, 0.45],
	[2.40, 0.63, -0.14, 0.32],
	[3.40, 0.56, 0.08, 0.20],
	[4.20, 0.52, 0.24, 0.12],
	[4.72, 0.50, 0.32, 0.04],
]
## The fast type's nose: a longer, slimmer cowling ahead of the same cabin.
const FUSELAGE_LONG_NOSE := [
	[-3.40, 0.06, -0.30, 0.25],
	[-3.10, 0.18, -0.45, 0.42],
	[-2.65, 0.26, -0.55, 0.52],
	[-2.15, 0.31, -0.60, 0.56],
	[-1.80, 0.34, -0.61, 0.57],
]
const HINGE := 0.76   # hinge line of flaps and ailerons, as a fraction of chord

# Type settings (see Fleet). Defaults are the trainer.
var low_wing := false
var prop_blades := 2
var long_nose := false
var floats := false
var paint := Color(0.94, 0.94, 0.92)
var accent := Color(0.1, 0.2, 0.45)
var _stations: Array = FUSELAGE
var _wing_y := 0.88
var _wing_te_z := 1.18
var _half_span := 5.45
var _gear_handle: Node3D
var _retractable := false

var propeller: Node3D

var _mats := {}
var _surfaces := {}   # name -> {pivot, axis}
var _yokes: Array[Node3D] = []
var _disc_mat: StandardMaterial3D
var _beacon_mat: StandardMaterial3D
var _time := 0.0
var _cockpit_panel: Node3D
var _viewports: Array[SubViewport] = []
var _gauge_mats: Array[StandardMaterial3D] = []
var _flood: OmniLight3D
var _throttle_knob: Node3D
var _flap_knob: Node3D
var _pedals: Array[Node3D] = []    # left and right pedal of each pair, [left, right, left, right]
var _trim_wheel: Node3D
var _trim_needle: Node3D
var _cockpit_on := true


func _ready() -> void:
	add_to_group("night_aware")
	var fleet := get_node_or_null(^"/root/Fleet") if not Engine.is_editor_hint() else null
	if fleet:
		var cfg: Dictionary = fleet.airframe_settings()
		for k in cfg:
			set(k, cfg[k])
		_retractable = fleet.aircraft_settings().get("retractable", false)
	if long_nose:
		_stations = FUSELAGE_LONG_NOSE + FUSELAGE.slice(4)
	if low_wing:
		_wing_y = -0.42
		_wing_te_z = 1.3
		_half_span = 5.1
	_make_materials()
	_build_fuselage()
	_build_wing()
	_build_tail()
	if not low_wing:
		_build_struts()
	if floats:
		_build_floats()
	_build_propeller()
	_build_lights()
	_build_cockpit()


## Called by Aircraft every frame. Angles are surface deflections in radians.
func update_visuals(elevator: float, aileron: float, rudder: float, flap: float,
		yoke_pitch: float, yoke_roll: float, throttle: float, delta: float) -> void:
	_time += delta
	_rotate("elevator_l", -elevator)   # positive elevator = trailing edge up
	_rotate("elevator_r", -elevator)
	_rotate("aileron_r", -aileron)     # positive = roll right: right TE up, left TE down
	_rotate("aileron_l", aileron)
	_rotate("rudder", rudder)          # positive = trailing edge right = nose right
	_rotate("flap_l", flap)
	_rotate("flap_r", flap)
	for y in _yokes:
		y.position.z = y.get_meta("base_z") + yoke_pitch * 0.08
		y.rotation.z = -yoke_roll * deg_to_rad(40.0)
	if _throttle_knob:
		_throttle_knob.position.z = (1.0 - throttle) * 0.05  # pulled out = idle
	var ac := get_parent()
	if ac and not Engine.is_editor_hint():
		# Rudder pedals: push the left one, the right comes back. Toe brakes tip them.
		var r: float = ac.get("rudder") if ac.get("rudder") != null else 0.0
		var brk: float = ac.get("brakes") if ac.get("brakes") != null else 0.0
		for k in _pedals.size():
			var pd := _pedals[k]
			var side := -1.0 if k % 2 == 0 else 1.0
			pd.position.z = pd.get_meta("base_z") - side * r * 0.06
			pd.rotation.x = deg_to_rad(-20.0 - 12.0 * brk)
		if _trim_wheel:
			var tr: float = ac.get("trim") if ac.get("trim") != null else 0.0
			_trim_wheel.rotation.x = tr * TAU * 1.5  # nose up = wheel rolled back
			_trim_needle.position.z = _trim_needle.get_meta("base_z") + tr * 0.05
	if _flap_knob:
		_flap_knob.position.y = -0.16 - clampf(flap / deg_to_rad(30.0), 0.0, 1.0) * 0.08
	if _gear_handle:
		var down: Variant = get_parent().get("gear_down")
		_gear_handle.position.y = -0.245 if down != false else -0.17
	# The panel textures only need redrawing while you are in the cockpit.
	var cam := get_viewport().get_camera_3d()
	var inside: bool = Engine.is_editor_hint() or (cam != null and cam.get("cockpit_view") == true)
	if inside != _cockpit_on:
		_cockpit_on = inside
		for vp in _viewports:
			vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if inside else SubViewport.UPDATE_DISABLED
	# The real prop turns 600-2700 rpm. Show a slow visual spin plus a blurred disc.
	propeller.rotate_z(-lerpf(4.0, 7.0, throttle) * TAU * delta)
	# The engine is always running, so the blades are drawn as a translucent blur.
	_disc_mat.albedo_color.a = lerpf(0.06, 0.28, throttle)
	_mats[PROP].albedo_color.a = lerpf(0.5, 0.2, throttle)
	_mats[TIP].albedo_color.a = lerpf(0.5, 0.2, throttle)
	var flash := fposmod(_time, 1.2) < 0.12
	_beacon_mat.emission_energy_multiplier = 6.0 if flash else 0.0


## Builds one landing-gear unit (tire, fairing, leg). Aircraft moves it with the suspension.
## Retractable gear has no fairings: a bare tyre on a leg that folds up into the airframe.
func make_wheel(kind: String, radius: float, retractable := false) -> Node3D:
	if retractable:
		return _retractable_wheel(kind, radius)
	var root := Node3D.new()
	root.name = "Wheel_" + kind
	var tire_mesh := CylinderMesh.new()
	tire_mesh.top_radius = radius
	tire_mesh.bottom_radius = radius
	tire_mesh.height = 0.15
	tire_mesh.radial_segments = 20
	tire_mesh.material = _mats[DARK]
	var tire := MeshInstance3D.new()
	tire.mesh = tire_mesh
	tire.rotation_degrees.z = 90.0
	root.add_child(tire)

	var pant_mesh := SphereMesh.new()
	pant_mesh.radius = 0.5
	pant_mesh.height = 1.0
	pant_mesh.material = _mats[BODY]
	var pant := MeshInstance3D.new()
	pant.mesh = pant_mesh
	pant.position.y = 0.06
	root.add_child(pant)

	if kind == "nose":
		pant.scale = Vector3(0.28, 0.44, 0.8)
		_streamlined(Vector3(0, 0.1, 0), Vector3(0, 0.8, 0.05), 0.075, 0.075, METAL, root)
	else:
		pant.scale = Vector3(0.34, 0.5, 1.05)
		var sgn := -1.0 if kind == "left" else 1.0
		# Flat spring-steel leg running up and inboard into the fuselage.
		_streamlined(Vector3(0, 0.05, 0), Vector3(-sgn * 0.75, 0.62, 0.0), 0.035, 0.11, BODY, root)
	return root


func _retractable_wheel(kind: String, radius: float) -> Node3D:
	var root := Node3D.new()
	root.name = "Wheel_" + kind
	var tire_mesh := CylinderMesh.new()
	tire_mesh.top_radius = radius
	tire_mesh.bottom_radius = radius
	tire_mesh.height = 0.14 if kind == "nose" else 0.16
	tire_mesh.radial_segments = 20
	tire_mesh.material = _mats[DARK]
	var tire := MeshInstance3D.new()
	tire.mesh = tire_mesh
	tire.rotation_degrees.z = 90.0
	root.add_child(tire)
	var hub := _cyl(root, radius * 0.45, 0.17, Vector3.ZERO, METAL)
	hub.rotation_degrees.z = 90.0
	# Oleo leg up to the attach point, with a torque link and the gear door on the mains.
	var side := 0.0 if kind == "nose" else (0.1 if kind == "left" else -0.1)
	_streamlined(Vector3(side, 0.0, 0.0), Vector3(side, 0.62, 0.0), 0.06, 0.06, METAL, root)
	_streamlined(Vector3(side, 0.15, 0.05), Vector3(side, 0.4, 0.09), 0.02, 0.05, DARK, root)
	if kind != "nose":
		var door := MeshInstance3D.new()
		var b := BoxMesh.new()
		b.size = Vector3(0.02, 0.5, 0.42)
		b.material = _mats[BODY]
		door.mesh = b
		door.position = Vector3(side * 2.2, 0.38, 0.0)
		root.add_child(door)
	return root


# ---------------------------------------------------------------- materials

func _make_materials() -> void:
	_mats[BODY] = _mat(paint, 0.3)
	_mats[BODY].clearcoat_enabled = true
	_mats[ACCENT] = _mat(accent, 0.35)
	_mats[DARK] = _mat(Color(0.05, 0.05, 0.05), 0.85)
	_mats[METAL] = _mat(Color(0.72, 0.72, 0.74), 0.3)
	_mats[METAL].metallic = 0.8
	_mats[PROP] = _mat(Color(0.13, 0.13, 0.14, 0.5), 0.5)
	_mats[TIP] = _mat(Color(0.95, 0.75, 0.1, 0.5), 0.5)
	for m in [PROP, TIP]:
		_mats[m].transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mats[m].cull_mode = BaseMaterial3D.CULL_DISABLED
	var skin_shader: Shader = preload("res://shaders/fuselage.gdshader")
	var skin := ShaderMaterial.new()
	skin.shader = skin_shader
	skin.set_shader_parameter("paint", paint)
	skin.set_shader_parameter("accent", accent)
	_mats[SKIN] = skin
	var lining := ShaderMaterial.new()
	lining.shader = skin_shader
	lining.set_shader_parameter("interior", true)
	lining.set_shader_parameter("paint", Color(0.46, 0.42, 0.36))  # tan cabin lining
	lining.set_shader_parameter("roughness", 0.9)
	_mats[PANEL] = _mat(Color(0.16, 0.16, 0.17), 0.7)  # textured charcoal, like the real thing
	_mats[PANEL].albedo_texture = Scenery.noise_texture(0.5, 2, false, 91)
	_mats[PANEL].uv1_triplanar = true
	_mats[PANEL].uv1_scale = Vector3.ONE * 6.0
	_mats[ACCENT_RED] = _mat(Color(0.75, 0.08, 0.06), 0.5)
	_mats[INTERIOR] = lining
	var glass := _mat(Color(0.1, 0.14, 0.18, 0.3), 0.04)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	glass.metallic = 0.3
	glass.metallic_specular = 0.9
	_mats[GLASS] = glass


func _mat(c: Color, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m


# ---------------------------------------------------------------- fuselage

func _build_fuselage() -> void:
	var rings := []
	var z: float = _stations[0][0]
	var z_end: float = _stations[-1][0]
	while z < z_end:
		rings.append(_fus_ring(z))
		z += 0.035
	rings.append(_fus_ring(z_end))
	var tools := {}
	_loft(tools, rings, DARK, BODY, Vector3.ZERO, Callable(), SKIN, _in_cabin, _window_near)
	# Firewall: closes off the engine bay behind the instrument panel.
	var fw := _fus_ring(-1.92)
	var c := _centroid(fw)
	for k in fw.size():
		fw[k] = c + (fw[k] - c) * 0.96
	_cap(tools, INTERIOR, fw, Vector3(0, 0, 1), Vector3.ZERO)
	_commit(tools, self, "Fuselage")


func _fus_at(z: float) -> Vector3:  # returns (top, bottom, half_width)
	var st := _stations
	var n := st.size()
	var i := 0
	while i < n - 2 and z > st[i + 1][0]:
		i += 1
	var z0: float = st[i][0]
	var z1: float = st[i + 1][0]
	var u := clampf((z - z0) / (z1 - z0), 0.0, 1.0)
	var out := Vector3()
	for k in 3:
		out[k] = _catmull(st[maxi(i - 1, 0)][k + 1], st[i][k + 1],
			st[i + 1][k + 1], st[mini(i + 2, n - 1)][k + 1], u)
	return out


func _fus_ring(z: float) -> PackedVector3Array:
	var s := _fus_at(z)
	var cy := (s.x + s.y) * 0.5
	var hh := (s.x - s.y) * 0.5
	var ring := PackedVector3Array()
	for k in FUS_SEGMENTS:
		var t := TAU * k / FUS_SEGMENTS
		ring.append(Vector3(s.z * _spow(cos(t)), cy + hh * _spow(sin(t)), z))
	return ring


func _spow(v: float) -> float:
	return signf(v) * pow(absf(v), 2.0 / FUS_SQUARENESS)


## Window shapes. Must match is_window() in shaders/fuselage.gdshader, which cuts
## the holes. `margin` grows the shapes so the glass panes overlap the hole edges.
func _window(p: Vector3, n: Vector3, margin := 0.0) -> bool:
	if p.z > -1.78 - margin and p.z < -1.02 + margin and p.y > 0.34 - margin:
		return true
	if absf(n.x) < 0.3:
		return false
	var zy := Vector2(p.z, p.y)
	return _rounded_box(zy, Vector2(-0.58, 0.5), Vector2(0.35, 0.19), 0.07) < margin \
		or _rounded_box(zy, Vector2(0.24, 0.5), Vector2(0.35, 0.19), 0.07) < margin \
		or _rounded_box(zy, Vector2(1.12, 0.5), Vector2(0.32, 0.13), 0.08) < margin


func _window_near(p: Vector3, n: Vector3) -> bool:
	return _window(p, n, 0.06)


func _rounded_box(p: Vector2, center: Vector2, half_size: Vector2, r: float) -> float:
	var q := (p - center).abs() - half_size + Vector2(r, r)
	return Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0) - r


func _in_cabin(p: Vector3) -> bool:
	return p.z > -1.95 and p.z < 1.7  # cabin, back to the firewall


# ---------------------------------------------------------------- wing and tail

func _wing_frame(x: float) -> Dictionary:
	var ax := absf(x)
	var chord := 1.63 if ax <= 2.6 else lerpf(1.63, 1.13, (ax - 2.6) / 2.9)
	var dihedral := 1.7
	if low_wing:
		chord = lerpf(1.8, 1.05, clampf((ax - 0.6) / 4.5, 0.0, 1.0))  # tapered from the root
		dihedral = 6.0
	var inc := deg_to_rad(1.5)  # wing incidence
	var cdir := Vector3(0, -sin(inc), cos(inc))
	var tdir := Vector3(0, cos(inc), sin(inc))
	var y := _wing_y + maxf(ax - 0.57, 0.0) * tan(deg_to_rad(dihedral))
	var le := Vector3(x, y + 0.5 * chord * sin(inc), _wing_te_z - chord * cos(inc))
	return {le = le, chord = chord, cdir = cdir, tdir = tdir}


func _stab_frame(x: float) -> Dictionary:
	var chord := lerpf(1.25, 0.9, absf(x) / 1.7)
	return {le = Vector3(x, 0.42, 4.8 - chord), chord = chord,
		cdir = Vector3(0, 0, 1), tdir = Vector3(0, 1, 0)}


func _fin_frame(y: float) -> Dictionary:
	var u := clampf((y - 0.45) / 1.4, 0.0, 1.0)
	var chord := lerpf(1.6, 0.85, u)
	return {le = Vector3(0, y, lerpf(4.8, 4.95, u) - chord), chord = chord,
		cdir = Vector3(0, 0, 1), tdir = Vector3(1, 0, 0)}


func _build_wing() -> void:
	var tools := {}
	var wf := _wing_frame
	const CAMBER := 0.02   # NACA 2412
	var THICK := 0.14 if low_wing else 0.12
	var k := _half_span / 5.45  # stations below are for the trainer's span
	_loft(tools, _lifting_rings(wf, -0.6, 0.6, 0.0, 1.0, CAMBER, THICK), BODY, BODY)
	for sgn in [-1.0, 1.0]:
		var side := "l" if sgn < 0.0 else "r"
		_loft(tools, _lifting_rings(wf, 0.6 * sgn, 2.85 * k * sgn, 0.0, HINGE - 0.01, CAMBER, THICK, [2.6 * k * sgn]), BODY, BODY)
		_loft(tools, _lifting_rings(wf, 2.85 * k * sgn, 3.05 * k * sgn, 0.0, 1.0, CAMBER, THICK), BODY, BODY)
		_loft(tools, _lifting_rings(wf, 3.05 * k * sgn, 5.05 * k * sgn, 0.0, HINGE - 0.01, CAMBER, THICK), BODY, BODY)
		_loft(tools, _lifting_rings(wf, 5.05 * k * sgn, _half_span * sgn, 0.0, 1.0, CAMBER, THICK), BODY, ACCENT)
		_add_surface("flap_" + side, wf, 0.62 * sgn, 2.83 * k * sgn, HINGE, CAMBER, THICK, [2.6 * k * sgn])
		_add_surface("aileron_" + side, wf, 3.07 * k * sgn, 5.03 * k * sgn, HINGE, CAMBER, THICK)
	_commit(tools, self, "Wing")


func _build_tail() -> void:
	var tools := {}
	_loft(tools, _lifting_rings(_stab_frame, -1.7, 1.7, 0.0, 0.59, 0.0, 0.1, [0.0]), BODY, BODY)
	_add_surface("elevator_l", _stab_frame, -1.68, -0.08, 0.6, 0.0, 0.1)
	_add_surface("elevator_r", _stab_frame, 0.08, 1.68, 0.6, 0.0, 0.1)
	_loft(tools, _lifting_rings(_fin_frame, 0.4, 1.86, 0.0, 0.61, 0.0, 0.1), -1, BODY)
	_add_surface("rudder", _fin_frame, 0.56, 1.84, 0.62, 0.0, 0.1, [], ACCENT)
	_commit(tools, self, "Tail")


## A hinged control surface. It gets its own pivot node on the hinge line, so it
## can be rotated about the hinge.
func _add_surface(id: String, frame: Callable, s0: float, s1: float, c0: float,
		camber: float, thick: float, breaks := [], mat := BODY) -> void:
	var f0: Dictionary = frame.call(s0)
	var f1: Dictionary = frame.call(s1)
	var h0: Vector3 = f0.le + f0.chord * (c0 * f0.cdir + _camber(c0, camber) * f0.tdir)
	var h1: Vector3 = f1.le + f1.chord * (c0 * f1.cdir + _camber(c0, camber) * f1.tdir)
	var axis := (h1 - h0).normalized()
	if axis.dot(Vector3(1, 1, 0)) < 0.0:
		axis = -axis  # always points right (wings, elevator) or up (rudder)
	var pivot := Node3D.new()
	pivot.name = id
	pivot.position = (h0 + h1) * 0.5
	add_child(pivot)
	var tools := {}
	_loft(tools, _lifting_rings(frame, s0, s1, c0 + 0.005, 1.0, camber, thick, breaks), mat, mat, pivot.position)
	_commit(tools, pivot, "Mesh")
	_surfaces[id] = {pivot = pivot, axis = axis}


func _rotate(id: String, angle: float) -> void:
	var s = _surfaces.get(id)
	if s:
		s.pivot.basis = Basis(s.axis, angle)


func _lifting_rings(frame: Callable, s0: float, s1: float, c0: float, c1: float,
		camber: float, thick: float, breaks := []) -> Array:
	var ss: Array[float] = []
	var steps := maxi(2, ceili(absf(s1 - s0) / 0.2))
	for k in steps + 1:
		ss.append(lerpf(s0, s1, float(k) / steps))
	for b in breaks:
		if (b - s0) * (b - s1) < 0.0:
			ss.append(b)
	ss.sort()
	var prof := _airfoil(c0, c1, 14, camber, thick)
	var rings := []
	for s in ss:
		var f: Dictionary = frame.call(s)
		var ring := PackedVector3Array()
		for pt in prof:
			ring.append(f.le + f.chord * (pt.x * f.cdir + pt.y * f.tdir))
		rings.append(ring)
	return rings


## NACA 4-digit section between chord fractions c0..c1, as a closed loop.
func _airfoil(c0: float, c1: float, n: int, camber: float, thick: float) -> PackedVector2Array:
	var upper := PackedVector2Array()
	var lower := PackedVector2Array()
	for k in n + 1:
		var x := c0 + (c1 - c0) * 0.5 * (1.0 - cos(PI * k / n))
		var yt := 5.0 * thick * (0.2969 * sqrt(x) - 0.126 * x - 0.3516 * x * x
			+ 0.2843 * x * x * x - 0.1036 * x * x * x * x)
		var yc := _camber(x, camber)
		upper.append(Vector2(x, yc + yt))
		lower.append(Vector2(x, yc - yt))
	var loop := PackedVector2Array()
	for k in range(n, -1, -1):
		loop.append(upper[k])
	for k in range(1 if c0 <= 0.0 else 0, n if c1 >= 1.0 else n + 1):
		loop.append(lower[k])
	return loop


func _camber(x: float, m: float, p := 0.4) -> float:
	if m == 0.0:
		return 0.0
	if x < p:
		return m / (p * p) * (2.0 * p * x - x * x)
	return m / ((1.0 - p) * (1.0 - p)) * ((1.0 - 2.0 * p) + 2.0 * p * x - x * x)


# ---------------------------------------------------------------- struts, prop, lights

func _build_struts() -> void:
	for sgn in [-1.0, 1.0]:
		_streamlined(Vector3(0.56 * sgn, -0.36, 0.08), Vector3(3.0 * sgn, 0.86, 0.12), 0.035, 0.1, BODY, self)


func _streamlined(a: Vector3, b: Vector3, thick: float, chord: float, mat: int, parent: Node3D) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.5
	mesh.bottom_radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 12
	mesh.rings = 1
	mesh.material = _mats[mat]
	var y := b - a
	var yn := y.normalized()
	var z := Vector3(0, 0, 1)
	z = (z - yn * z.dot(yn)).normalized()
	var x := yn.cross(z).normalized()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = Transform3D(Basis(x * thick, y, z * chord), (a + b) * 0.5)
	parent.add_child(mi)
	return mi


## Amphibious floats: two long hulls with a V bottom and a step, on struts under the
## fuselage, with the wheels retracting into them (see Fleet "seaplane").
func _build_floats() -> void:
	# [z, half width, deck height, keel height]: bow to stern, with the step at z = 0.3.
	var stations := [
		[-3.35, 0.05, -1.56, -1.6], [-3.1, 0.2, -1.47, -1.72], [-2.7, 0.3, -1.41, -1.86],
		[-2.0, 0.36, -1.38, -1.96], [-0.8, 0.37, -1.37, -1.99], [0.3, 0.37, -1.37, -2.0],
		[0.32, 0.36, -1.37, -1.9], [1.3, 0.32, -1.39, -1.84], [2.4, 0.22, -1.43, -1.7],
		[3.35, 0.06, -1.5, -1.54],
	]
	var tools := {}
	for sgn in [-1.0, 1.0]:
		var x0: float = 1.35 * sgn
		var rings := []
		for st in stations:
			var z: float = st[0]
			var hw: float = st[1]
			var top: float = st[2]
			var keel: float = st[3]
			var chine := keel + (top - keel) * 0.38
			rings.append(PackedVector3Array([
				Vector3(x0 - hw, top, z), Vector3(x0 - hw * 0.6, top + 0.06, z), Vector3(x0 + hw * 0.6, top + 0.06, z),
				Vector3(x0 + hw, top, z), Vector3(x0 + hw, chine, z), Vector3(x0, keel, z), Vector3(x0 - hw, chine, z)]))
		_loft(tools, rings, BODY, BODY, Vector3.ZERO, func(p: Vector3) -> int:
			return ACCENT if p.y > -1.42 else BODY)
		# Struts: two pairs up to the fuselage, and the water rudder at the stern.
		for z in [-1.35, 0.55]:
			_streamlined(Vector3(x0, -1.33, z), Vector3(0.42 * sgn, -0.56, z + 0.1), 0.05, 0.14, METAL, self)
			_streamlined(Vector3(x0, -1.33, z), Vector3(0.42 * sgn, -0.56, z - 0.55), 0.035, 0.09, METAL, self)
		_box(self, Vector3(0.03, 0.32, 0.22), Vector3(x0, -1.62, 3.42), DARK)
	# Spreader bars between the floats.
	for z in [-1.35, 0.55]:
		_streamlined(Vector3(-1.3, -1.36, z), Vector3(1.3, -1.36, z), 0.04, 0.1, METAL, self)
	_commit(tools, self, "Floats")


func _build_propeller() -> void:
	propeller = Node3D.new()
	propeller.name = "Propeller"
	propeller.position = Vector3(0, -0.13, _stations[0][0] - 0.03)
	add_child(propeller)
	var tools := {}

	# Spinner: a lathed ogive.
	var rings := []
	for k in 13:
		var u := k / 12.0
		var r := maxf(0.2 * sqrt(1.0 - u * u), 0.012)
		var ring := PackedVector3Array()
		for j in 24:
			var t := TAU * j / 24.0
			ring.append(Vector3(cos(t) * r, sin(t) * r, -0.42 * u))
		rings.append(ring)
	_loft(tools, rings, BODY, BODY, Vector3.ZERO, Callable(), BODY)

	# Twisted blades (two or three), turning clockwise as seen from the cockpit.
	var dirs := []
	for b in prop_blades:
		dirs.append(Vector3.UP.rotated(Vector3(0, 0, 1), TAU * b / prop_blades))
	for d in dirs:
		_loft(tools, _blade_rings(d, 0.12, 0.86), -1, -1, Vector3.ZERO, Callable(), PROP)
		_loft(tools, _blade_rings(d, 0.86, 0.95), -1, TIP, Vector3.ZERO, Callable(), TIP)
	_commit(tools, propeller, "Blades")

	var disc := CylinderMesh.new()
	disc.top_radius = 0.95
	disc.bottom_radius = 0.95
	disc.height = 0.004
	disc.radial_segments = 48
	_disc_mat = _mat(Color(0.1, 0.1, 0.1, 0.2), 0.6)
	_disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_disc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	disc.material = _disc_mat
	var dmi := MeshInstance3D.new()
	dmi.name = "Disc"
	dmi.mesh = disc
	dmi.rotation_degrees.x = 90.0
	dmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	propeller.add_child(dmi)


func _blade_rings(d: Vector3, r0: float, r1: float) -> Array:
	var prof := _airfoil(0.0, 1.0, 8, 0.04, 0.12)
	var tang := d.cross(Vector3(0, 0, 1))   # direction of travel
	var rings := []
	var steps := maxi(2, ceili((r1 - r0) / 0.08))
	for k in steps + 1:
		var r := lerpf(r0, r1, float(k) / steps)
		var u := (r - 0.12) / 0.83
		var chord := lerpf(0.17, 0.09, u)
		var tw := deg_to_rad(lerpf(38.0, 12.0, u))
		var cdir := (-tang * cos(tw) + Vector3(0, 0, 1) * sin(tw)).normalized()
		var tdir := cdir.cross(d).normalized()
		var le := d * r - cdir * chord * 0.4
		var ring := PackedVector3Array()
		for pt in prof:
			ring.append(le + chord * (pt.x * cdir + pt.y * tdir))
		rings.append(ring)
	return rings


func _build_lights() -> void:
	for sgn in [-1.0, 1.0]:
		var f := _wing_frame((_half_span + 0.01) * sgn)
		var pos: Vector3 = f.le + f.cdir * f.chord * 0.12 + Vector3(0.02 * sgn, 0, 0)
		_light(pos, Color(1, 0.1, 0.05) if sgn < 0.0 else Color(0.1, 1, 0.2))
	_light(Vector3(0, 0.41, 4.74), Color(1, 1, 1))
	var top := _fin_frame(1.86)
	_beacon_mat = _light(top.le + top.cdir * top.chord * 0.45 + Vector3(0, 0.04, 0), Color(1, 0.1, 0.05))


func _light(pos: Vector3, color: Color) -> StandardMaterial3D:
	var mesh := SphereMesh.new()
	mesh.radius = 0.045
	mesh.height = 0.09
	var m := _mat(color, 0.3)
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = 4.0
	mesh.material = m
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	add_child(mi)
	return m


# ---------------------------------------------------------------- cockpit

const PANEL_Z := -1.66
const PANEL_TILT := -10.0   # degrees; the top leans away from the pilot
const PANEL_TOP := 0.27     # panel-local height of the glareshield edge
const PANEL_BOTTOM := -0.40


func _build_cockpit() -> void:
	var panel := Node3D.new()
	panel.name = "Panel"
	panel.position = Vector3(0, 0.0, PANEL_Z)
	panel.rotation_degrees.x = PANEL_TILT
	add_child(panel)
	_cockpit_panel = panel
	# Panel-local axes: +X right, +Y up the panel face, +Z towards the pilot.
	_build_panel_shell(panel)

	# Instruments, each drawn live into its own texture. The six-pack sits in front of
	# the pilot (left seat), the radio stack in the middle.
	_gauge(panel, "sixpack", Vector2i(1200, 500), 0.44, Vector3(-0.22, 0.095, 0.006))
	_gauge(panel, "engine", Vector2i(1200, 230), 0.40, Vector3(-0.22, -0.045, 0.006))
	_gauge(panel, "tach", Vector2i(256, 256), 0.08, Vector3(0.055, 0.14, 0.006))
	_gauge(panel, "clock", Vector2i(256, 256), 0.065, Vector3(0.055, 0.05, 0.006))
	_gauge(panel, "radio", Vector2i(600, 800), 0.20, Vector3(0.215, 0.03, 0.006))
	_gauge(panel, "annun", Vector2i(400, 480), 0.11, Vector3(0.40, 0.085, 0.006))

	_build_gauge_hardware(panel)
	_build_switches(panel)
	_build_engine_controls(panel)
	_build_compass(panel)

	# Circuit breakers, lower right.
	for k in 10:
		var cb := _cyl(panel, 0.006, 0.012, Vector3(0.235 + k * 0.024, -0.135, 0.008), DARK)
		cb.rotation_degrees.x = 90.0
	# Glovebox door with its latch.
	_box(panel, Vector3(0.24, 0.09, 0.01), Vector3(0.37, -0.22, 0.006), PANEL)
	_box(panel, Vector3(0.05, 0.012, 0.012), Vector3(0.37, -0.185, 0.014), METAL)

	# Cockpit flood light, only on at dusk and at night.
	_flood = OmniLight3D.new()
	_flood.position = Vector3(0, 0.62, -1.05)
	_flood.light_color = Color(1.0, 0.78, 0.6)
	_flood.light_energy = 0.0
	_flood.omni_range = 1.4
	_flood.shadow_enabled = false
	add_child(_flood)

	_build_yokes()
	_build_cabin_trim()


## Window-sill trim, the door's front seam, an armrest and fresh-air vents on both walls.
func _build_cabin_trim() -> void:
	for sgn: float in [-1.0, 1.0]:
		var prev := Vector3.ZERO
		var z := -1.74
		while z <= -0.2:
			var p := Vector3(sgn * (_wall_x(z, 0.31) - 0.025), 0.31, z)
			if z > -1.74:
				_streamlined(prev, p, 0.03, 0.035, DARK, self)
			prev = p
			z += 0.08
		# Door seam, from the floor up to the sill.
		var seam_z := -1.42
		_streamlined(Vector3(sgn * (_wall_x(seam_z, -0.3) - 0.022), -0.3, seam_z),
			Vector3(sgn * (_wall_x(seam_z, 0.3) - 0.022), 0.3, seam_z), 0.008, 0.012, DARK, self)
		# Armrest along the door.
		var ax := sgn * (_wall_x(-0.9, 0.08) - 0.05)
		_box(self, Vector3(0.06, 0.045, 0.75), Vector3(ax, 0.08, -0.95), PANEL)
		# Eyeball vent in the corner by the panel.
		var vent := MeshInstance3D.new()
		var sph := SphereMesh.new()
		sph.radius = 0.016
		sph.height = 0.032
		sph.material = _mats[METAL]
		vent.mesh = sph
		vent.position = Vector3(sgn * (_wall_x(-1.56, 0.22) - 0.03), 0.22, -1.56)
		add_child(vent)
		var ring := _cyl(self, 0.022, 0.01, vent.position + Vector3(sgn * 0.008, 0, 0), DARK)
		ring.rotation_degrees.z = 90.0


## Inside wall of the cabin (x > 0) at a station and height.
func _wall_x(z: float, y: float) -> float:
	var s := _fus_at(z)
	var cy := (s.x + s.y) * 0.5
	var hh := (s.x - s.y) * 0.5
	var u := clampf(absf((y - cy) / hh), 0.0, 0.999)
	return s.z * pow(1.0 - pow(u, FUS_SQUARENESS), 1.0 / FUS_SQUARENESS) - 0.02


## The panel face, cut to fit the fuselage, with a padded glareshield along the top.
func _build_panel_shell(panel: Node3D) -> void:
	var outline := PackedVector2Array()
	var steps := 14
	for k in steps + 1:  # left edge, bottom to top
		var y := lerpf(PANEL_BOTTOM, PANEL_TOP, float(k) / steps)
		outline.append(Vector2(-_panel_half_width(y), y))
	for k in range(steps, -1, -1):  # right edge, top to bottom
		var y := lerpf(PANEL_BOTTOM, PANEL_TOP, float(k) / steps)
		outline.append(Vector2(_panel_half_width(y), y))
	var tri := Geometry2D.triangulate_polygon(outline)
	var tools := {}
	var n := Vector3(0, 0, 1)
	for i in range(0, tri.size(), 3):
		var p := [outline[tri[i]], outline[tri[i + 1]], outline[tri[i + 2]]]
		_tri(tools, PANEL, [Vector3(p[0].x, p[0].y, 0), Vector3(p[1].x, p[1].y, 0),
			Vector3(p[2].x, p[2].y, 0)], [n, n, n], Vector3.ZERO)
	_commit(tools, panel, "Face")

	# Glareshield: a rounded hood, swept across the panel.
	var w := _panel_half_width(PANEL_TOP + 0.02) - 0.01
	var prof := [Vector2(-0.006, 0.0), Vector2(0.022, 0.012), Vector2(0.03, 0.045), Vector2(0.024, 0.075),
		Vector2(0.004, 0.09), Vector2(-0.03, 0.092), Vector2(-0.04, 0.08), Vector2(-0.04, 0.0)]
	var rings := []
	for k in 13:
		var x := lerpf(-w, w, k / 12.0)
		# The hood is a little deeper in the middle.
		var depth := 1.0 - 0.25 * pow(x / w, 2.0)
		var ring := PackedVector3Array()
		for q in prof:
			ring.append(Vector3(x, PANEL_TOP + q.x, q.y * depth))
		rings.append(ring)
	var gtools := {}
	_loft(gtools, rings, DARK, DARK, Vector3.ZERO, Callable(), DARK)
	_commit(gtools, panel, "Glareshield")
	# A thin trim strip along the panel's lower edge.
	_box(panel, Vector3(_panel_half_width(PANEL_BOTTOM + 0.02) * 2.0, 0.02, 0.03),
		Vector3(0, PANEL_BOTTOM + 0.01, 0.015), DARK)


## Half the width of the cabin at a height on the panel, a little inside the skin.
func _panel_half_width(y: float) -> float:
	var t := deg_to_rad(PANEL_TILT)
	var z := PANEL_Z + y * sin(t)
	var ya := y * cos(t)
	var s := _fus_at(z)
	var cy := (s.x + s.y) * 0.5
	var hh := (s.x - s.y) * 0.5
	var u := absf((ya - cy) / hh)
	if u >= 1.0:
		return 0.05
	return s.z * pow(1.0 - pow(u, FUS_SQUARENESS), 1.0 / FUS_SQUARENESS) * 0.95


func _gauge(panel: Node3D, kind: String, px: Vector2i, width: float, pos: Vector3) -> void:
	var vp := SubViewport.new()
	vp.size = px
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var g: Control = preload("res://scripts/instruments.gd").new()
	g.set("mode", kind)
	g.size = Vector2(px)
	if not Engine.is_editor_hint():
		g.set("aircraft", get_parent())
	vp.add_child(g)
	add_child(vp)
	_viewports.append(vp)
	var quad := QuadMesh.new()
	quad.size = Vector2(width, width * px.y / px.x)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_texture = vp.get_texture()
	m.albedo_color = Color(0.85, 0.85, 0.85)
	quad.material = m
	_gauge_mats.append(m)
	var qi := MeshInstance3D.new()
	qi.name = kind.capitalize()
	qi.mesh = quad
	qi.position = pos
	qi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	panel.add_child(qi)


## Master switch, ignition key and a row of light switches with labels.
func _build_switches(panel: Node3D) -> void:
	var y := -0.125
	# Ignition: a round lock with a key, far left.
	var ign := _cyl(panel, 0.016, 0.012, Vector3(-0.44, y, 0.006), METAL)
	ign.rotation_degrees.x = 90.0
	_box(panel, Vector3(0.006, 0.026, 0.02), Vector3(-0.44, y, 0.02), DARK)
	_label(panel, "MAGS", Vector3(-0.44, y + 0.03, 0.004))
	# Master switch: a red split rocker.
	for k in 2:
		_box(panel, Vector3(0.014, 0.03, 0.014), Vector3(-0.395 + k * 0.016, y, 0.009), ACCENT_RED)
	_label(panel, "MASTER", Vector3(-0.387, y + 0.03, 0.004))
	var names := ["BCN", "LAND", "TAXI", "NAV", "STROBE", "AVIONICS"]
	for k in names.size():
		var x := -0.34 + k * 0.034
		var base := _cyl(panel, 0.006, 0.006, Vector3(x, y, 0.004), METAL)
		base.rotation_degrees.x = 90.0
		var lever := _cyl(panel, 0.0025, 0.022, Vector3(x, y + 0.006, 0.014), METAL)
		lever.rotation_degrees.x = 60.0  # flicked up: on
		_label(panel, names[k], Vector3(x, y + 0.03, 0.004))


## Throttle, mixture and carb heat knobs, and the flap lever.
func _build_engine_controls(panel: Node3D) -> void:
	var y := -0.19
	_throttle_knob = Node3D.new()
	_throttle_knob.position = Vector3(0.0, y, 0.0)
	panel.add_child(_throttle_knob)
	var shaft := _cyl(_throttle_knob, 0.0045, 0.08, Vector3(0, 0, 0.04), METAL)
	shaft.rotation_degrees.x = 90.0
	# A big black knob, flared at the front, like a Cessna's.
	_tube(_throttle_knob, [Vector3(0, 0, 0.068), Vector3(0, 0, 0.09)], 0.016, DARK, 16)
	_tube(_throttle_knob, [Vector3(0, 0, 0.088), Vector3(0, 0, 0.098)], 0.019, DARK, 16)
	# The friction lock: a knurled ring on the panel round the shaft.
	var lock := _cyl(panel, 0.012, 0.008, Vector3(0.0, y, 0.006), METAL)
	lock.rotation_degrees.x = 90.0
	_label(panel, "THROTTLE", Vector3(0.0, y + 0.03, 0.004))
	# Mixture: red, ribbed all round so you can find it by feel, with its lock button.
	var mshaft := _cyl(panel, 0.004, 0.02, Vector3(0.06, y, 0.01), METAL)
	mshaft.rotation_degrees.x = 90.0
	_tube(panel, [Vector3(0.06, y, 0.02), Vector3(0.06, y, 0.042)], 0.0125, ACCENT_RED, 16)
	for k in 10:
		var a := TAU * k / 10.0
		_box(panel, Vector3(0.003, 0.003, 0.02), Vector3(0.06 + cos(a) * 0.0128, y + sin(a) * 0.0128, 0.031), ACCENT_RED)
	var btn := _cyl(panel, 0.005, 0.004, Vector3(0.06, y, 0.044), DARK)
	btn.rotation_degrees.x = 90.0
	_label(panel, "MIXTURE", Vector3(0.06, y + 0.03, 0.004))
	var carb := _cyl(panel, 0.011, 0.02, Vector3(-0.06, y, 0.014), METAL)
	carb.rotation_degrees.x = 90.0
	_label(panel, "CARB HEAT", Vector3(-0.06, y + 0.03, 0.004))

	# Flap lever in its slot, with the knob shaped like a little flap.
	_box(panel, Vector3(0.012, 0.09, 0.004), Vector3(0.15, -0.2, 0.003), DARK)
	_flap_knob = Node3D.new()
	_flap_knob.position = Vector3(0.15, -0.16, 0.0)
	panel.add_child(_flap_knob)
	_box(_flap_knob, Vector3(0.004, 0.004, 0.02), Vector3(0, 0, 0.01), METAL)
	_box(_flap_knob, Vector3(0.03, 0.01, 0.016), Vector3(0, 0, 0.025), BODY)
	_label(panel, "FLAPS", Vector3(0.15, -0.14, 0.004))

	if _retractable:
		# Gear handle: a white knob shaped like a little wheel, in a slot left of the
		# throttle quadrant. Up = gear up.
		_box(panel, Vector3(0.012, 0.1, 0.004), Vector3(-0.17, -0.207, 0.003), DARK)
		_gear_handle = Node3D.new()
		_gear_handle.position = Vector3(-0.17, -0.245, 0.0)
		panel.add_child(_gear_handle)
		_box(_gear_handle, Vector3(0.004, 0.004, 0.03), Vector3(0, 0, 0.015), METAL)
		var wheel := _cyl(_gear_handle, 0.014, 0.012, Vector3(0, 0, 0.034), BODY)
		wheel.rotation_degrees.z = 90.0
		_label(panel, "GEAR", Vector3(-0.17, -0.145, 0.004))


## Each round instrument as a real one is mounted: a raised black bezel ring, a glass
## cover that catches the light, its adjustment knobs, and the screws holding it in.
func _build_gauge_hardware(panel: Node3D) -> void:
	# [centre in the panel, dial radius, knobs: angles (°, 0 = right, clockwise) on the bezel]
	var six_px := 0.44 / 1200.0
	var six := func(px: float, py: float) -> Vector3:
		return Vector3(-0.22 + (px - 600.0) * six_px, 0.095 - (py - 250.0) * six_px, 0.006)
	var r6 := 108.0 * six_px
	var gauges := [
		[six.call(200, 125), r6, []],              # airspeed
		[six.call(600, 125), r6, [90.0]],          # attitude: the caging knob at the bottom
		[six.call(1000, 125), r6, [135.0]],        # altimeter: the pressure-setting knob
		[six.call(200, 375), r6, []],              # turn coordinator
		[six.call(600, 375), r6, [135.0, 45.0]],   # heading: set knob and heading bug
		[six.call(1000, 375), r6, []],             # vertical speed
		[Vector3(0.055, 0.14, 0.006), 0.08 * 108.0 / 256.0, []],     # tach
		[Vector3(0.055, 0.05, 0.006), 0.065 * 108.0 / 256.0, [135.0]],  # clock: its winder
	]
	var bezel_mat := _mat(Color(0.06, 0.06, 0.065), 0.45)
	var glass := _mat(Color(0.7, 0.75, 0.8, 0.035), 0.04)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.metallic_specular = 1.0
	glass.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	for g in gauges:
		var c: Vector3 = g[0]
		var r: float = g[1]
		var ring := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = r * 0.99
		tm.outer_radius = r * 1.16
		tm.rings = 32
		tm.ring_segments = 8
		tm.material = bezel_mat
		ring.mesh = tm
		ring.rotation_degrees.x = 90.0
		ring.scale = Vector3(1.0, 0.45, 1.0)   # flattened against the panel
		ring.position = c + Vector3(0, 0, 0.004)
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		panel.add_child(ring)
		var gl := MeshInstance3D.new()
		var disc := CylinderMesh.new()
		disc.top_radius = r * 1.02
		disc.bottom_radius = r * 1.02
		disc.height = 0.0006
		disc.radial_segments = 32
		disc.material = glass
		gl.mesh = disc
		gl.rotation_degrees.x = 90.0
		gl.position = c + Vector3(0, 0, 0.0065)
		gl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		panel.add_child(gl)
		for a: float in g[2]:
			var d := Vector2.from_angle(deg_to_rad(a))
			var kp := c + Vector3(d.x, -d.y, 0) * r * 1.3 + Vector3(0, 0, 0.008)
			var knob := _cyl(panel, r * 0.17, 0.014, kp, DARK)
			knob.rotation_degrees.x = 90.0
			for k in 10:   # knurling
				var ka := TAU * k / 10.0
				_box(panel, Vector3(0.0012, 0.0012, 0.012), kp + Vector3(cos(ka), sin(ka), 0) * r * 0.17, DARK)
		# Mounting screws in the corners.
		for q in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			var sp := c + Vector3(q.x, q.y, 0) * r * 1.13 + Vector3(0, 0, 0.002)
			var screw := _cyl(panel, r * 0.06, 0.003, sp, METAL)
			screw.rotation_degrees.x = 90.0


## The wet compass, on a bracket on the glareshield: a black drum-shaped case with the
## card floating behind a curved window, a lubber line, and the deviation card under it.
func _build_compass(panel: Node3D) -> void:
	var c := Vector3(0.0, PANEL_TOP + 0.062, 0.045)
	# Bracket: a foot on the glareshield and a short post.
	_box(panel, Vector3(0.05, 0.006, 0.04), c - Vector3(0, 0.047, 0), DARK)
	_box(panel, Vector3(0.014, 0.03, 0.014), c - Vector3(0, 0.03, 0), DARK)
	# The case: a drum lying across the aircraft, with flat ends and a filler cap on top.
	var drum := _cyl(panel, 0.03, 0.07, c, DARK)
	drum.rotation_degrees.z = 90.0
	drum.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for sx in [-1.0, 1.0]:
		var end_cap := _cyl(panel, 0.031, 0.004, c + Vector3(sx * 0.036, 0, 0), METAL)
		end_cap.rotation_degrees.z = 90.0
	var filler := _cyl(panel, 0.006, 0.006, c + Vector3(0, 0.031, 0), METAL)
	filler.rotation_degrees.x = 0.0
	# Window frame round the card.
	_box(panel, Vector3(0.058, 0.004, 0.006), c + Vector3(0, 0.0135, 0.0285), DARK)
	_box(panel, Vector3(0.058, 0.004, 0.006), c + Vector3(0, -0.0135, 0.0285), DARK)
	# The card (drawn by Instruments, "compass").
	var vp := SubViewport.new()
	vp.size = Vector2i(300, 110)
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var g: Control = preload("res://scripts/instruments.gd").new()
	g.set("mode", "compass")
	g.size = Vector2(vp.size)
	if not Engine.is_editor_hint():
		g.set("aircraft", get_parent())
	vp.add_child(g)
	add_child(vp)
	_viewports.append(vp)
	var quad := QuadMesh.new()
	quad.size = Vector2(0.052, 0.019)
	var m := StandardMaterial3D.new()
	m.albedo_texture = vp.get_texture()
	m.roughness = 0.5
	quad.material = m
	_gauge_mats.append(m)
	var qi := MeshInstance3D.new()
	qi.mesh = quad
	qi.position = c + Vector3(0, 0, 0.0302)
	panel.add_child(qi)
	# Curved glass over the window.
	var glass := _mat(Color(0.75, 0.8, 0.85, 0.1), 0.03)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.metallic_specular = 1.0
	var gm := MeshInstance3D.new()
	var gc := CylinderMesh.new()
	gc.top_radius = 0.0322
	gc.bottom_radius = 0.0322
	gc.height = 0.056
	gc.radial_segments = 24
	gc.material = glass
	gm.mesh = gc
	gm.rotation_degrees.z = 90.0
	gm.position = c
	gm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	panel.add_child(gm)
	# Deviation card in its holder below: "FOR N 30 60 ... STEER ...".
	_box(panel, Vector3(0.05, 0.014, 0.002), c + Vector3(0, -0.048, 0.022), BODY)
	var dl := Label3D.new()
	dl.text = "FOR  N  30  60  E  120 150\nSTEER 0  29  58  91 121 152"
	dl.font_size = 24
	dl.pixel_size = 0.00007
	dl.modulate = Color(0.1, 0.1, 0.1)
	dl.outline_size = 0
	dl.position = c + Vector3(0, -0.048, 0.0235)
	panel.add_child(dl)


func _build_yokes() -> void:
	# Pilot and co-pilot yokes, as in a Cessna: a chrome shaft out of a rubber boot in the
	# panel, a centre plate, and ram's-horn arms curling up into moulded grips.
	for x in [-0.25, 0.25]:
		var yoke := Node3D.new()
		yoke.position = Vector3(x, -0.1, -1.42)  # low enough not to hide the gauges
		yoke.set_meta("base_z", yoke.position.z)
		add_child(yoke)
		# The shaft, long enough to stay in the panel when pulled back.
		_tube(yoke, [Vector3(0, 0, -0.3), Vector3(0, 0, -0.02)], 0.014, METAL)
		# Centre plate: a rounded block with a badge and the trim/PTT switch housing.
		_tube(yoke, [Vector3(-0.045, -0.005, 0), Vector3(0.045, -0.005, 0)], 0.028, DARK, 14)
		_box(yoke, Vector3(0.07, 0.03, 0.006), Vector3(0, 0.0, 0.027), DARK)
		_box(yoke, Vector3(0.04, 0.012, 0.002), Vector3(0, 0.002, 0.0305), ACCENT)
		for sgn: float in [-1.0, 1.0]:
			# The arm: out from the plate, sweeping down a little, then up and forward.
			var arm := PackedVector3Array()
			for k in 9:
				var t := k / 8.0
				arm.append(Vector3(sgn * (0.04 + 0.095 * sin(t * PI * 0.5)),
					-0.012 - 0.018 * sin(t * PI) + 0.03 * t * t, -0.004 * t))
			_tube(yoke, arm, 0.011, DARK, 10)
			# The grip: thicker, with finger ridges, tilted out a little.
			var g0 := Vector3(sgn * 0.135, 0.018, -0.004)
			var g1 := Vector3(sgn * 0.15, 0.13, -0.016)
			_tube(yoke, [g0, g0.lerp(g1, 0.5), g1], 0.017, DARK, 12)
			for k in 4:
				var rp := g0.lerp(g1, 0.2 + k * 0.17)
				_tube(yoke, [rp + (g1 - g0).normalized() * 0.006, rp - (g1 - g0).normalized() * 0.006], 0.0195, DARK, 12)
			# Rounded end cap.
			var end_cap := MeshInstance3D.new()
			var sph := SphereMesh.new()
			sph.radius = 0.019
			sph.height = 0.03
			sph.material = _mats[DARK]
			end_cap.mesh = sph
			end_cap.position = g1
			yoke.add_child(end_cap)
		# Push-to-talk on the left horn, electric trim rocker on the left grip's top.
		_box(yoke, Vector3(0.012, 0.008, 0.012), Vector3(-0.12, 0.03, 0.016), ACCENT_RED)
		_box(yoke, Vector3(0.008, 0.016, 0.008), Vector3(-0.146, 0.135, -0.004), METAL)
		_yokes.append(yoke)
		# The rubber boot where the shaft goes into the panel.
		var boot := _cyl(self, 0.03, 0.03, Vector3(x, -0.1, PANEL_Z + 0.1 * sin(deg_to_rad(PANEL_TILT)) + 0.02), DARK)
		boot.rotation_degrees.x = 90.0
	_build_floor_controls()


## Rudder pedals with toe brakes for both seats, the elevator trim wheel and its
## indicator, and the fuel selector on the floor between the seats.
func _build_floor_controls() -> void:
	for seat_x in [-0.27, 0.27]:
		for sgn: float in [-1.0, 1.0]:
			var x: float = seat_x + sgn * 0.085
			# Hung from just under the panel's lower edge, in the footwell.
			var z := -1.5
			var pivot := Node3D.new()
			pivot.position = Vector3(x, PANEL_BOTTOM + 0.02, z)
			pivot.set_meta("base_z", z)
			add_child(pivot)
			# Arm down from the pivot under the panel, and the pedal face on it.
			_tube(pivot, [Vector3.ZERO, Vector3(0, -0.16, 0.03)], 0.008, METAL)
			_box(pivot, Vector3(0.075, 0.12, 0.012), Vector3(0, -0.17, 0.05), METAL)
			# Tread strips on the pedal face.
			for k in 4:
				_box(pivot, Vector3(0.07, 0.006, 0.004), Vector3(0, -0.215 + k * 0.03, 0.058), DARK)
			pivot.rotation.x = deg_to_rad(-20.0)
			_pedals.append(pivot)
	# Trim wheel: upright in the centre console below the panel, half showing through a
	# slot, with the white tab-position mark moving beside it.
	var console_z := -1.38
	var cy: float = _fus_at(console_z).y + 0.12
	_box(self, Vector3(0.12, 0.16, 0.36), Vector3(0, cy, console_z), PANEL)
	_trim_wheel = Node3D.new()
	_trim_wheel.position = Vector3(-0.025, cy + 0.08, console_z)
	add_child(_trim_wheel)
	var wheel := _cyl(_trim_wheel, 0.075, 0.022, Vector3.ZERO, DARK)
	wheel.rotation_degrees.z = 90.0
	for k in 16:
		var a := TAU * k / 16.0
		var rib := _cyl(_trim_wheel, 0.004, 0.026, Vector3(0, sin(a) * 0.075, cos(a) * 0.075), DARK)
		rib.rotation_degrees.z = 90.0
	_box(_trim_wheel, Vector3(0.024, 0.01, 0.012), Vector3(0, 0.074, 0), METAL)  # white index on the rim
	_box(self, Vector3(0.006, 0.004, 0.12), Vector3(0.03, cy + 0.081, console_z), DARK)   # the scale
	_trim_needle = Node3D.new()
	_trim_needle.position = Vector3(0.03, cy + 0.085, console_z)
	_trim_needle.set_meta("base_z", console_z)
	add_child(_trim_needle)
	_box(_trim_needle, Vector3(0.012, 0.006, 0.006), Vector3.ZERO, BODY)
	_label(self, "NOSE DN", Vector3(0.05, cy + 0.084, console_z - 0.07))
	# Fuel selector, on the floor further back: a plate and a handle pointing at BOTH.
	var fz := -1.05
	var fy: float = _fus_at(fz).y + 0.1
	_box(self, Vector3(0.12, 0.01, 0.12), Vector3(0, fy, fz), PANEL)
	_box(self, Vector3(0.02, 0.025, 0.09), Vector3(0, fy + 0.017, fz), ACCENT_RED)
	var fl := Label3D.new()
	fl.text = "LEFT  BOTH  RIGHT"
	fl.font_size = 32
	fl.pixel_size = 0.00028
	fl.modulate = Color(0.9, 0.9, 0.86)
	fl.position = Vector3(0, fy + 0.006, fz - 0.05)
	fl.rotation_degrees.x = -90.0
	add_child(fl)


## A round tube along `points` (a polyline), its rings kept from twisting.
func _tube(parent: Node3D, points: Array, radius: float, mat: int, segments := 8) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := points.size()
	var rings := []
	var up := Vector3.UP
	for k in n:
		var p: Vector3 = points[k]
		var d: Vector3 = ((points[mini(k + 1, n - 1)] as Vector3) - (points[maxi(k - 1, 0)] as Vector3)).normalized()
		if absf(d.dot(up)) > 0.95:
			up = Vector3.FORWARD
		var side := d.cross(up).normalized()
		up = side.cross(d).normalized()
		var ring := []
		for j in segments:
			var a := TAU * j / segments
			var nrm := side * cos(a) + up * sin(a)
			ring.append([p + nrm * radius, nrm])
		rings.append(ring)
	for k in n - 1:
		for j in segments:
			var a: Array = rings[k][j]
			var b: Array = rings[k][(j + 1) % segments]
			var c: Array = rings[k + 1][(j + 1) % segments]
			var d: Array = rings[k + 1][j]
			for v in [a, c, b, a, d, c]:
				st.set_normal(v[1])
				st.add_vertex(v[0])
	# End caps.
	for k in [0, n - 1]:
		var p: Vector3 = points[k]
		var dir: Vector3 = ((points[1] as Vector3) - (points[0] as Vector3)).normalized() * (-1.0 if k == 0 else 1.0)
		if k == n - 1:
			dir = ((points[n - 1] as Vector3) - (points[n - 2] as Vector3)).normalized()
		for j in segments:
			var a: Array = rings[k][j]
			var b: Array = rings[k][(j + 1) % segments]
			for v in [[p, dir], [a[0], dir], [b[0], dir]]:
				st.set_normal(v[1])
				st.add_vertex(v[0])
	st.set_material(_mats[mat])
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


func _cyl(parent: Node3D, radius: float, height: float, pos: Vector3, mat: int) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 12
	mesh.rings = 1
	mesh.material = _mats[mat]
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _label(parent: Node3D, text: String, pos: Vector3) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = 32
	l.pixel_size = 0.00022
	l.outline_size = 0
	l.modulate = Color(0.85, 0.85, 0.82)
	l.shaded = true
	l.position = pos
	parent.add_child(l)


## Called by the time-of-day switch: 0 = day, 1 = night. Dims the instrument lighting
## to a comfortable level and turns on the cockpit flood light.
func set_night(amount: float) -> void:
	for m in _gauge_mats:
		m.albedo_color = Color(0.85, 0.85, 0.85).lerp(Color(0.55, 0.52, 0.48), amount)
	if _flood:
		_flood.light_energy = 0.2 * amount


func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: int) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = _mats[mat]
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	parent.add_child(mi)


# ---------------------------------------------------------------- mesh building

## Skins a list of rings (closed loops with the same point count) into a smooth
## mesh. Points are in airframe space; `origin` is subtracted (for meshes under a
## pivot). cap_start/cap_end take a material id for an end cap, or -1 for none.
## mat_fn(point) picks a material per patch. liner_fn(point) adds an inner
## cabin wall behind that patch. glass_fn(point, normal) adds a glass pane just
## inside it (the skin shader cuts the window hole).
func _loft(tools: Dictionary, rings: Array, cap_start: int, cap_end: int,
		origin := Vector3.ZERO, mat_fn := Callable(), mat := BODY, liner_fn := Callable(),
		glass_fn := Callable()) -> void:
	var nr := rings.size()
	var nc: int = rings[0].size()
	var centroids: Array[Vector3] = []
	for ring in rings:
		centroids.append(_centroid(ring))

	var normals := []
	var far := -1.0
	var fi := 0
	var fj := 0
	for i in nr:
		var row := PackedVector3Array()
		row.resize(nc)
		var r0: PackedVector3Array = rings[maxi(i - 1, 0)]
		var r1: PackedVector3Array = rings[mini(i + 1, nr - 1)]
		var ri: PackedVector3Array = rings[i]
		for j in nc:
			row[j] = (r1[j] - r0[j]).cross(ri[(j + 1) % nc] - ri[(j - 1 + nc) % nc])
			var d := ri[j].distance_squared_to(centroids[i])
			if d > far:
				far = d
				fi = i
				fj = j
		normals.append(row)
	# Orient every normal outward, using the point farthest from its ring centre as reference.
	var s := 1.0 if normals[fi][fj].dot(rings[fi][fj] - centroids[fi]) >= 0.0 else -1.0
	for i in nr:
		var row: PackedVector3Array = normals[i]
		var ri: PackedVector3Array = rings[i]
		for j in nc:
			var n: Vector3 = row[j] * s
			if n.length_squared() < 1e-14:
				n = ri[j] - centroids[i]
			row[j] = n.normalized()
		normals[i] = row

	for i in nr - 1:
		for j in nc:
			var j2 := (j + 1) % nc
			var p := [rings[i][j], rings[i][j2], rings[i + 1][j], rings[i + 1][j2]]
			var n := [normals[i][j], normals[i][j2], normals[i + 1][j], normals[i + 1][j2]]
			var center: Vector3 = (p[0] + p[1] + p[2] + p[3]) * 0.25
			var m: int = mat_fn.call(center) if mat_fn.is_valid() else mat
			_tri(tools, m, [p[0], p[1], p[2]], [n[0], n[1], n[2]], origin)
			_tri(tools, m, [p[1], p[3], p[2]], [n[1], n[3], n[2]], origin)
			if liner_fn.is_valid() and liner_fn.call(center):
				_inset_quad(tools, INTERIOR, p, n, 0.02, true, origin)
			if glass_fn.is_valid() and glass_fn.call(center, (n[0] + n[1] + n[2] + n[3]).normalized()):
				_inset_quad(tools, GLASS, p, n, 0.008, false, origin)

	if cap_start >= 0:
		_cap(tools, cap_start, rings[0], (centroids[0] - centroids[1]).normalized(), origin)
	if cap_end >= 0:
		_cap(tools, cap_end, rings[nr - 1], (centroids[nr - 1] - centroids[nr - 2]).normalized(), origin)


func _inset_quad(tools: Dictionary, mat: int, p: Array, n: Array, depth: float,
		inward: bool, origin: Vector3) -> void:
	var q := []
	var qn := []
	for k in 4:
		q.append(p[k] - n[k] * depth)
		qn.append(-n[k] if inward else n[k])
	_tri(tools, mat, [q[0], q[1], q[2]], [qn[0], qn[1], qn[2]], origin)
	_tri(tools, mat, [q[1], q[3], q[2]], [qn[1], qn[3], qn[2]], origin)


func _cap(tools: Dictionary, mat: int, ring: PackedVector3Array, dir: Vector3, origin: Vector3) -> void:
	var c := _centroid(ring)
	for j in ring.size():
		_tri(tools, mat, [c, ring[j], ring[(j + 1) % ring.size()]], [dir, dir, dir], origin)


func _tri(tools: Dictionary, mat: int, p: Array, n: Array, origin: Vector3) -> void:
	if not tools.has(mat):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		tools[mat] = st
	var st: SurfaceTool = tools[mat]
	# Godot treats clockwise triangles as front-facing, which means the cross
	# product points away from the outward normal.
	var face: Vector3 = (p[1] - p[0]).cross(p[2] - p[0])
	var order := [0, 2, 1] if face.dot(n[0] + n[1] + n[2]) > 0.0 else [0, 1, 2]
	for k in order:
		st.set_normal(n[k])
		st.add_vertex(p[k] - origin)


func _commit(tools: Dictionary, parent: Node3D, node_name: String) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	for m in tools:
		var st: SurfaceTool = tools[m]
		st.index()
		st.set_material(_mats[m])
		st.commit(mesh)
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	parent.add_child(mi)
	return mi


func _centroid(ring: PackedVector3Array) -> Vector3:
	var c := Vector3.ZERO
	for p in ring:
		c += p
	return c / ring.size()


func _catmull(p0: float, p1: float, p2: float, p3: float, u: float) -> float:
	return 0.5 * (2.0 * p1 + (p2 - p0) * u + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * u * u
		+ (3.0 * p1 - p0 - 3.0 * p2 + p3) * u * u * u)
