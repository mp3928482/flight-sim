class_name Wake
extends Node3D
## The wake behind floats on the water: a band of churned white water straight behind the
## floats, the two arms of a Kelvin wake spreading out at about 19.5° either side (each
## piece of it moves out at a third of the speed it was made at), spray from the bows,
## and a splash when the floats touch down.
##
## It lives in the world node (which the floating origin moves), so its points are in the
## world's local metres: the aircraft's position plus origin_offset. The aircraft adds it.

const LIFETIME := 30.0       # s a piece of wake lasts
const FOAM_LIFE := 9.0       # s the white water behind the floats lasts
const SAMPLE_DT := 0.1       # s between wake points
const KELVIN_TAN := 0.35     # tan(19.5°): how fast the wake arms spread, per unit speed

var aircraft: Aircraft

## Wake points: {pos: Vector3, right: Vector3, speed: float, age: float, strength: float, run: int}
var _points: Array[Dictionary] = []
var _timer := 0.0
var _run := 0              # a new run each time the floats leave the water
var _was_afloat := false
var _mesh := ImmediateMesh.new()
var _sprays: Array[GPUParticles3D] = []
var _splash: GPUParticles3D
var _world: Node


func _ready() -> void:
	_world = get_parent()
	var mi := MeshInstance3D.new()
	mi.mesh = _mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/wake.gdshader")
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	noise.frequency = 0.03
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.normalize = true
	tex.generate_mipmaps = true
	tex.noise = noise
	mat.set_shader_parameter("foam_noise", tex)
	mat.render_priority = 2  # after the water surface, which is transparent too
	mi.material_override = mat
	add_child(mi)
	# Spray from each float's bow, and one splash for touchdown, in world space.
	var bows: Array[Vector3] = []
	for fp in aircraft.float_points:
		var p: Vector3 = fp[0]
		var side_bow := true
		for other in aircraft.float_points:
			var o: Vector3 = other[0]
			if signf(o.x) == signf(p.x) and o.z < p.z:
				side_bow = false
		if side_bow:
			bows.append(p)
	for p in bows:
		var s := _particles(48, 0.9, Vector3(signf(p.x), 1.2, 0.6), 25.0, 2.5, 5.0)
		s.position = p + Vector3(0, 0.15, 0.3)
		aircraft.add_child(s)
		_sprays.append(s)
	_splash = _particles(160, 1.4, Vector3.UP, 70.0, 3.0, 7.0)
	_splash.one_shot = true
	_splash.explosiveness = 0.9
	var pm := _splash.process_material as ParticleProcessMaterial
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(1.6, 0.1, 2.0)
	_splash.position = Vector3(0, -1.9, 0)
	aircraft.add_child(_splash)


## White spray: billboards thrown out along `dir` (in the aircraft's frame), falling,
## growing and fading.
func _particles(amount: int, life: float, dir: Vector3, spread: float, v_min: float, v_max: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.local_coords = false  # the spray stays where it was thrown, not with the aircraft
	p.emitting = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-20, -10, -20), Vector3(40, 20, 40))
	var pm := ParticleProcessMaterial.new()
	pm.direction = dir.normalized()
	pm.spread = spread
	pm.initial_velocity_min = v_min
	pm.initial_velocity_max = v_max
	pm.gravity = Vector3(0, -9.8, 0)
	pm.damping_min = 0.5
	pm.damping_max = 1.5
	pm.scale_min = 0.5
	pm.scale_max = 1.2
	var curve := Curve.new()
	curve.add_point(Vector2(0, 0.5))
	curve.add_point(Vector2(1, 1.0))
	var ct := CurveTexture.new()
	ct.curve = curve
	pm.scale_curve = ct
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1, 1, 1, 0.75))
	ramp.set_color(1, Color(1, 1, 1, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = ramp
	pm.color_ramp = gt
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.5, 0.5)
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.92, 0.95, 0.97)
	# A soft round puff rather than a square.
	var puff := GradientTexture2D.new()
	puff.fill = GradientTexture2D.FILL_RADIAL
	puff.fill_from = Vector2(0.5, 0.5)
	puff.fill_to = Vector2(1.0, 0.5)
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	puff.gradient = g
	m.albedo_texture = puff
	quad.material = m
	p.draw_pass_1 = quad
	return p


func _process(delta: float) -> void:
	if aircraft == null or not is_instance_valid(aircraft):
		queue_free()
		return
	for pt in _points:
		pt.age += delta
	while not _points.is_empty() and _points[0].age > LIFETIME:
		_points.pop_front()

	var afloat := aircraft.afloat
	var v := aircraft.linear_velocity
	var hv := Vector2(v.x, v.z).length()
	if afloat and not _was_afloat:
		# Touchdown on the water: a splash, bigger the faster and harder it comes down.
		var hit := clampf(hv / 25.0 + -v.y / 3.0, 0.2, 1.0)
		_splash.amount_ratio = hit
		_splash.restart()
		_splash.emitting = true
	if not afloat and _was_afloat:
		_run += 1
	_was_afloat = afloat

	# Bow spray: most around the "hump" (ploughing, 10–18 kt), less once up on the step.
	var hump := exp(-pow((hv - 7.0) / 4.0, 2.0))
	var spray := clampf((hv - 1.5) / 4.0, 0.0, 1.0) * clampf(0.35 + hump, 0.0, 1.0)
	for s in _sprays:
		s.emitting = afloat and spray > 0.05
		s.amount_ratio = spray

	_timer -= delta
	if afloat and hv > 0.8 and _timer <= 0.0:
		_timer = SAMPLE_DT
		var b := aircraft.global_basis
		# Where the wake starts: behind the floats' steps, on the water.
		var stern := aircraft.global_position + b * Vector3(0, 0, 1.2) + aircraft.origin_offset
		var level := NAN
		if _world and _world.has_method("water_level"):
			level = _world.water_level(stern.x, stern.z)
		if not is_nan(level):
			var right := Vector3(b.x.x, 0, b.x.z).normalized()
			_points.append({pos = Vector3(stern.x, level + 0.06, stern.z), right = right,
				speed = hv, age = 0.0, strength = clampf(hv / 6.0, 0.15, 1.0), run = _run})
	_build_mesh()


func _build_mesh() -> void:
	_mesh.clear_surfaces()
	if _points.size() < 2:
		return
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in _points.size() - 1:
		var a: Dictionary = _points[i]
		var c: Dictionary = _points[i + 1]
		if a.run != c.run or (a.pos as Vector3).distance_to(c.pos) > 20.0:
			continue
		# White water straight behind the floats, widening as it settles.
		var fa := _foam(a)
		var fc := _foam(c)
		if fa.y > 0.01 or fc.y > 0.01:
			_ribbon(a.pos, a.right, 0.0, fa.x, fa.y, c.pos, c.right, 0.0, fc.x, fc.y)
		# The two Kelvin arms.
		var ka := _arm(a)
		var kc := _arm(c)
		if ka.z > 0.01 or kc.z > 0.01:
			for side in [-1.0, 1.0]:
				_ribbon(a.pos, a.right, side * ka.x, ka.y, ka.z, c.pos, c.right, side * kc.x, kc.y, kc.z)
	_mesh.surface_end()


## (half width, alpha) of the white water behind the floats at this point.
func _foam(p: Dictionary) -> Vector2:
	var t: float = p.age
	return Vector2(1.8 + t * 0.35, p.strength * 0.7 * clampf(1.0 - t / FOAM_LIFE, 0.0, 1.0))


## (offset to the side, half width, alpha) of a wake arm at this point.
func _arm(p: Dictionary) -> Vector3:
	var t: float = p.age
	var off: float = minf(1.8 + t * p.speed * KELVIN_TAN, 80.0)
	var fade := clampf(1.0 - t / LIFETIME, 0.0, 1.0)
	var a: float = p.strength * 0.45 * fade * fade * clampf(p.speed / 4.0, 0.0, 1.0)
	return Vector3(off, 0.6 + t * 0.12, a)


## A soft-edged strip between two cross-sections: clear at the edges, `alpha` in the middle.
func _ribbon(pa: Vector3, ra: Vector3, oa: float, wa: float, aa: float,
		pc: Vector3, rc: Vector3, oc: float, wc: float, ac: float) -> void:
	var ca := pa + ra * oa
	var cc := pc + rc * oc
	var la := ca - ra * wa
	var xa := ca + ra * wa
	var lc := cc - rc * wc
	var xc := cc + rc * wc
	var clear := Color(1, 1, 1, 0)
	var col_a := Color(0.95, 0.97, 0.98, aa)
	var col_c := Color(0.95, 0.97, 0.98, ac)
	for half in [[la, ca, lc, cc, clear, col_a, clear, col_c], [ca, xa, cc, xc, col_a, clear, col_c, clear]]:
		# (Wound so the faces point up: lit from above, like the water.)
		_tri(half[0], half[4], half[3], half[7], half[1], half[5])
		_tri(half[0], half[4], half[2], half[6], half[3], half[7])


func _tri(p0: Vector3, c0: Color, p1: Vector3, c1: Color, p2: Vector3, c2: Color) -> void:
	_mesh.surface_set_normal(Vector3.UP)
	_mesh.surface_set_color(c0)
	_mesh.surface_add_vertex(p0)
	_mesh.surface_set_normal(Vector3.UP)
	_mesh.surface_set_color(c1)
	_mesh.surface_add_vertex(p1)
	_mesh.surface_set_normal(Vector3.UP)
	_mesh.surface_set_color(c2)
	_mesh.surface_add_vertex(p2)
