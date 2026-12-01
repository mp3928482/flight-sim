class_name Airfield
extends Node3D
## The home airfield: runway with markings, taxiway, apron, hangars, clubhouse, windsock.
## Built in local space with the runway along Z, centred on the origin. Aircraft take off
## from the +Z end towards -Z. Rotate and place the node to put the field anywhere.

@export var runway_length := 1200.0
@export var runway_width := 30.0
## True heading of a take-off from the +Z end, used for the runway numbers.
@export var heading_deg := 0.0
@export var noise_seed := 1337


func _ready() -> void:
	_build_airfield()
	var sock := Node3D.new()
	sock.name = "Windsock"
	sock.set_script(preload("res://scripts/windsock.gd"))
	sock.position = Vector3(-32, 0, 470)
	add_child(sock)


func _build_airfield() -> void:
	var asphalt := StandardMaterial3D.new()
	asphalt.albedo_color = Color(0.36, 0.36, 0.37)
	asphalt.albedo_texture = Scenery.noise_texture(0.06, 3, false)
	asphalt.uv1_triplanar = true
	asphalt.uv1_world_triplanar = true
	asphalt.uv1_scale = Vector3.ONE * 0.06
	asphalt.roughness = 0.92
	var apron_mat := asphalt.duplicate() as StandardMaterial3D
	apron_mat.albedo_color = Color(0.46, 0.46, 0.46)
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.92, 0.92, 0.9)
	paint.roughness = 0.7
	var yellow := StandardMaterial3D.new()
	yellow.albedo_color = Color(0.95, 0.75, 0.15)
	var rubber := StandardMaterial3D.new()
	rubber.albedo_color = Color(0.05, 0.05, 0.05, 0.35)
	rubber.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rubber.roughness = 0.6

	var hl := runway_length * 0.5
	var hw := runway_width * 0.5
	# Visual only. Wheels roll on the flat terrain collision just underneath.
	_box(Vector3(runway_width, 0.04, runway_length), Vector3(0, 0.0, 0), asphalt)
	# Centre-line dashes.
	var z := -hl + 90.0
	while z < hl - 90.0:
		_box(Vector3(0.9, 0.02, 24.0), Vector3(0, 0.025, z), paint)
		z += 50.0
	# Edge lines.
	for sx in [-1.0, 1.0]:
		_box(Vector3(0.9, 0.02, runway_length - 10.0), Vector3(sx * (hw - 1.2), 0.025, 0), paint)
	for end in [-1.0, 1.0]:
		# Threshold bars ("piano keys").
		for k in 8:
			var x := -hw + 3.0 + k * ((runway_width - 6.0) / 7.0)
			if absf(x) > 2.0:
				_box(Vector3(1.6, 0.02, 30.0), Vector3(x, 0.025, end * (hl - 22.0)), paint)
		# Aiming-point blocks.
		for sx in [-1.0, 1.0]:
			_box(Vector3(4.0, 0.02, 40.0), Vector3(sx * 6.5, 0.025, end * (hl - 260.0)), paint)
		# Tyre marks in the touchdown zone.
		var rng := RandomNumberGenerator.new()
		rng.seed = int(end * 7.0) + noise_seed
		for k in 40:
			var mz: float = end * (hl - rng.randf_range(150.0, 420.0))
			_box(Vector3(rng.randf_range(0.3, 0.7), 0.021, rng.randf_range(6.0, 30.0)),
				Vector3(rng.randf_range(-4.0, 4.0), 0.024, mz), rubber)
	# Runway numbers: the take-off end shows the heading, the far end its reciprocal.
	var num := int(round(fposmod(heading_deg, 360.0) / 10.0))
	num = 36 if num == 0 else num
	var opposite := (num + 17) % 36 + 1
	_runway_number("%02d" % num, Vector3(0, 0.03, hl - 62.0), 0.0)
	_runway_number("%02d" % opposite, Vector3(0, 0.03, -hl + 62.0), PI)

	# Taxiway from the runway to the apron, with a yellow centre line.
	var apron_center := Vector3(-100, 0, 420)
	_box(Vector3(85.0 - hw, 0.04, 12.0), Vector3(-(hw + (85.0 - hw) * 0.5) + 0.5, 0.0, 420), asphalt)
	_box(Vector3(85.0 - hw, 0.02, 0.3), Vector3(-(hw + (85.0 - hw) * 0.5) + 0.5, 0.025, 420), yellow)
	# Apron and hangars.
	_box(Vector3(80, 0.04, 110), apron_center, apron_mat)
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.72, 0.74, 0.76)
	metal.metallic = 0.5
	metal.roughness = 0.45
	var door := StandardMaterial3D.new()
	door.albedo_color = Color(0.25, 0.3, 0.36)
	door.metallic = 0.4
	door.roughness = 0.5
	for k in 2:
		var hz := 385.0 + k * 70.0
		_hangar(Vector3(-158, 0, hz), metal, door)
	# Small club house.
	var walls := StandardMaterial3D.new()
	walls.albedo_color = Color(0.9, 0.88, 0.82)
	var roof := StandardMaterial3D.new()
	roof.albedo_color = Color(0.45, 0.18, 0.12)
	_box(Vector3(10, 3.2, 14), Vector3(-80, 1.6, 495), walls)
	var prism := PrismMesh.new()
	prism.size = Vector3(11, 2.2, 15)
	prism.material = roof
	var pr := MeshInstance3D.new()
	pr.mesh = prism
	pr.position = Vector3(-80, 4.3, 495)
	add_child(pr)


func _hangar(pos: Vector3, metal: Material, door: Material) -> void:
	# Body plus a rounded roof (a half cylinder along the hangar's depth).
	_box(Vector3(24, 6.0, 26), pos + Vector3(0, 3.0, 0), metal)
	var roof := CylinderMesh.new()
	roof.top_radius = 12.0
	roof.bottom_radius = 12.0
	roof.height = 26.0
	roof.radial_segments = 24
	roof.material = metal
	var mi := MeshInstance3D.new()
	mi.mesh = roof
	mi.position = pos + Vector3(0, 6.0, 0)
	mi.rotation_degrees.x = 90.0
	mi.scale = Vector3(1, 1, 0.35)  # flatten the arch
	add_child(mi)
	_box(Vector3(0.2, 5.6, 20), pos + Vector3(12.05, 2.8, 0), door)  # doors face the runway
	# A matching collision box, so you can't taxi through it.
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(24, 10, 26)
	cs.shape = shape
	cs.position = pos + Vector3(0, 5, 0)
	body.add_child(cs)
	add_child(body)


func _runway_number(text: String, pos: Vector3, yaw: float) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = 256
	l.pixel_size = 0.075  # about 18 m tall
	l.outline_size = 0
	l.modulate = Color(0.92, 0.92, 0.9)
	l.shaded = true
	l.alpha_cut = Label3D.ALPHA_CUT_DISCARD
	l.position = pos
	l.rotation = Vector3(-PI / 2.0, yaw, 0)
	add_child(l)


func _box(size: Vector3, pos: Vector3, mat: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	add_child(mi)
