extends Node3D
## Builds the world: a procedural heightmap with hills, ridged mountains, a river
## valley and a lake; its collision; water; the airfield; forests; and farms and villages.
## The world is centred on the origin. The runway runs north–south (along Z) at height 0.
##
## Ground colouring is done per pixel in shaders/terrain.gdshader. This script passes
## it masks through vertex colours: r = farmland, g = shore, b = airfield lawn.
##
## The default world is about 8 km across, small enough that 32-bit float
## precision is not a problem. For bigger worlds, add a floating origin (see README).

@export var grid_size := 513          # vertices per side
@export var cell_size := 16.0         # metres between vertices
@export var hill_height := 380.0
@export var mountain_height := 520.0
@export var edge_mountain_height := 650.0
@export var noise_seed := 1337
@export var runway_length := 1200.0
@export var runway_width := 30.0
@export var water_level := -1.5
@export var river_offset := 1900.0    # metres east of the runway
@export var tree_count := 30000
@export var farm_count := 160
@export var village_count := 7

var _noise := FastNoiseLite.new()     # rolling hills
var _ridge := FastNoiseLite.new()     # sharp mountain ridges
var _macro := FastNoiseLite.new()     # where mountains, farmland and forest go
var _fine := FastNoiseLite.new()      # small bumps on the valley floor
var _heights := PackedFloat32Array()
var _normals := PackedVector3Array()
var _masks := PackedColorArray()
var _half := 0.0
var _lake := Vector2.ZERO


func _ready() -> void:
	_setup_noise()
	_half = (grid_size - 1) * cell_size * 0.5
	_lake = Vector2(_river_x(-1700.0) + 120.0, -1700.0)

	var n := grid_size
	_heights.resize(n * n)
	for j in n:
		for i in n:
			_heights[j * n + i] = _height_at(i * cell_size - _half, j * cell_size - _half)
	_compute_normals_and_masks()

	_build_mesh()
	_build_collision()
	_build_water()
	var airfield := Airfield.new()
	airfield.name = "Airfield"
	airfield.runway_length = runway_length
	airfield.runway_width = runway_width
	airfield.noise_seed = noise_seed
	add_child(airfield)
	_build_trees()
	_build_settlements()


func _setup_noise() -> void:
	_noise.seed = noise_seed
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.00035
	_noise.fractal_octaves = 5
	_ridge.seed = noise_seed + 1
	_ridge.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ridge.frequency = 0.00045
	_ridge.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_ridge.fractal_octaves = 6
	_macro.seed = noise_seed + 2
	_macro.frequency = 0.0004
	_macro.fractal_octaves = 2
	_fine.seed = noise_seed + 3
	_fine.frequency = 0.004
	_fine.fractal_octaves = 2


## The river meanders north–south east of the airfield.
func _river_x(z: float) -> float:
	return river_offset + 420.0 * sin(z / 870.0 + 1.0) + 160.0 * sin(z / 290.0)


func _airfield_distance(x: float, z: float, margin_x: float, margin_z: float) -> float:
	var dx := maxf(absf(x) - margin_x, 0.0)
	var dz := maxf(absf(z) - runway_length * 0.5 - margin_z, 0.0)
	return sqrt(dx * dx + dz * dz)


func _height_at(x: float, z: float) -> float:
	var h := pow(_noise.get_noise_2d(x, z) * 0.5 + 0.5, 1.8) * hill_height
	# Ridged mountains, kept away from the middle of the map.
	var r := sqrt(x * x + z * z)
	var mtn := smoothstep(0.3 * _half, 0.85 * _half, r) * clampf(0.55 + _macro.get_noise_2d(x, z) * 1.5, 0.0, 1.0)
	h += pow(_ridge.get_noise_2d(x, z) * 0.5 + 0.5, 1.6) * mountain_height * mtn
	# Mountains around the map edge, so the world does not just end at a cliff.
	var edge := clampf((maxf(absf(x), absf(z)) - _half * 0.65) / (_half * 0.35), 0.0, 1.0)
	h += edge * edge * edge_mountain_height

	# A broad, flat river valley with gentle sides, then the river channel itself.
	# Both fade out into the edge mountains, so the map edge never shows through a gorge.
	var inland := 1.0 - smoothstep(0.55, 0.75, maxf(absf(x), absf(z)) / _half)
	var dr := absf(x - _river_x(z))
	h *= lerpf(1.0, smoothstep(60.0, 800.0, dr), inland)
	h += (_fine.get_noise_2d(x, z) * 0.5 + 0.5) * 3.0
	h = lerpf(h, -4.0, smoothstep(34.0, 14.0, dr) * inland)
	# A lake where the river widens out.
	var lake_r := 300.0 + _fine.get_noise_2d(x * 0.1, z * 0.1) * 90.0
	var dl := Vector2(x, z).distance_to(_lake)
	h = lerpf(h, -5.0, smoothstep(lake_r, lake_r - 120.0, dl))

	# Keep the approach and climb-out paths clear: nothing above a 2° slope from either end
	# (a normal approach is 3°).
	var beyond := maxf(absf(z) - runway_length * 0.5, 0.0)
	h = lerpf(h, minf(h, beyond * 0.035 + maxf(absf(x) - 250.0, 0.0) * 0.35), inland)
	# Flatten the airfield and blend smoothly into the hills.
	h *= smoothstep(0.0, 700.0, _airfield_distance(x, z, 120.0, 300.0))
	return h


func _compute_normals_and_masks() -> void:
	var n := grid_size
	_normals.resize(n * n)
	_masks.resize(n * n)
	for j in n:
		for i in n:
			var k := j * n + i
			var hl := _heights[j * n + maxi(i - 1, 0)]
			var hr := _heights[j * n + mini(i + 1, n - 1)]
			var hd := _heights[maxi(j - 1, 0) * n + i]
			var hu := _heights[mini(j + 1, n - 1) * n + i]
			var nrm := Vector3(hl - hr, 2.0 * cell_size, hd - hu).normalized()
			_normals[k] = nrm
			var x := i * cell_size - _half
			var z := j * cell_size - _half
			var h := _heights[k]
			var af := _airfield_distance(x, z, 60.0, 80.0)
			# Farmland on flat, low ground, in patches, clear of the airfield and the river.
			var farm := smoothstep(0.975, 0.992, nrm.y) * smoothstep(140.0, 90.0, h) \
				* smoothstep(-0.25, -0.05, _macro.get_noise_2d(x * 2.0 + 900.0, z * 2.0)) \
				* smoothstep(220.0, 380.0, af) * smoothstep(50.0, 90.0, absf(x - _river_x(z))) \
				* smoothstep(0.3, 1.0, h)
			var shore := smoothstep(1.2, -0.8, h)
			var lawn := smoothstep(140.0, 60.0, af)
			_masks[k] = Color(farm, shore, lawn)


func _build_mesh() -> void:
	var n := grid_size
	var verts := PackedVector3Array()
	var tangents := PackedFloat32Array()
	verts.resize(n * n)
	tangents.resize(n * n * 4)
	for j in n:
		for i in n:
			var k := j * n + i
			verts[k] = Vector3(i * cell_size - _half, _heights[k], j * cell_size - _half)
			# Tangent along +X across the surface, for the detail normal map.
			var t := Vector3(1, 0, 0)
			t = (t - _normals[k] * t.dot(_normals[k])).normalized()
			tangents[k * 4] = t.x
			tangents[k * 4 + 1] = t.y
			tangents[k * 4 + 2] = t.z
			tangents[k * 4 + 3] = 1.0

	var indices := PackedInt32Array()
	indices.resize((n - 1) * (n - 1) * 6)
	var idx := 0
	for j in n - 1:
		for i in n - 1:
			var a := j * n + i
			var b := a + 1
			var c := a + n
			var d := c + 1
			indices[idx] = a; indices[idx + 1] = b; indices[idx + 2] = c
			indices[idx + 3] = b; indices[idx + 4] = d; indices[idx + 5] = c
			idx += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = _normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_COLOR] = _masks
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/terrain.gdshader")
	mat.set_shader_parameter("detail", Scenery.noise_texture(0.008, 5, false))
	mat.set_shader_parameter("detail_normal", Scenery.noise_texture(0.012, 4, true))
	mat.set_shader_parameter("macro", Scenery.noise_texture(0.005, 3, false))
	mat.set_shader_parameter("water_level", water_level)
	mesh.surface_set_material(0, mat)

	var mi := MeshInstance3D.new()
	mi.name = "TerrainMesh"
	mi.mesh = mesh
	add_child(mi)


func _build_collision() -> void:
	# Use a uniform scale on the shape: height values are divided by cell_size,
	# because non-uniform scaling of collision shapes is unreliable.
	var data := PackedFloat32Array()
	data.resize(_heights.size())
	for k in _heights.size():
		data[k] = _heights[k] / cell_size
	var shape := HeightMapShape3D.new()
	shape.map_width = grid_size
	shape.map_depth = grid_size
	shape.map_data = data

	var body := StaticBody3D.new()
	body.name = "TerrainBody"
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.scale = Vector3.ONE * cell_size
	body.add_child(cs)
	add_child(body)


func _build_water() -> void:
	# One sheet at the water level. The terrain hides it everywhere except the river and lake.
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * (grid_size - 1) * cell_size
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/water.gdshader")
	mat.set_shader_parameter("ripples", Scenery.noise_texture(0.03, 3, true))
	plane.material = mat
	var mi := MeshInstance3D.new()
	mi.name = "Water"
	mi.mesh = plane
	mi.position.y = water_level
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


# ---------------------------------------------------------------- vegetation

func _build_trees() -> void:
	var conifers: Array[Transform3D] = []
	var broadleaf: Array[Transform3D] = []
	var conifer_colors: Array[Color] = []
	var broadleaf_colors: Array[Color] = []
	var forest := FastNoiseLite.new()
	forest.seed = noise_seed + 9
	forest.frequency = 0.0012
	forest.fractal_octaves = 3
	var rng := RandomNumberGenerator.new()
	rng.seed = noise_seed
	var tries := 0
	while conifers.size() + broadleaf.size() < tree_count and tries < tree_count * 12:
		tries += 1
		var x := rng.randf_range(-_half * 0.95, _half * 0.95)
		var z := rng.randf_range(-_half * 0.95, _half * 0.95)
		if absf(x) < 260.0 and absf(z) < runway_length * 0.5 + 400.0:
			continue  # keep the airfield and its approaches clear
		var k := _nearest(x, z)
		var mask := _masks[k]
		var h := _sample_height(x, z)
		if mask.r > 0.25 or mask.g > 0.05 or _normals[k].y < 0.72 or h > 470.0:
			continue
		# Mostly forests, with the odd lone tree.
		var dense := forest.get_noise_2d(x, z)
		if dense < 0.0 and rng.randf() > 0.04:
			continue
		var s := rng.randf_range(0.7, 1.4)
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.85, 1.3), s))
		var t := Transform3D(b, Vector3(x, h - 0.3, z))
		var tint := rng.randf_range(0.8, 1.15)
		# Conifers take over with altitude.
		if rng.randf() < 0.15 + 0.8 * smoothstep(80.0, 300.0, h):
			conifers.append(t)
			conifer_colors.append(Color(tint, tint * rng.randf_range(0.95, 1.05), tint))
		else:
			broadleaf.append(t)
			var autumn := rng.randf() < 0.08
			broadleaf_colors.append(Color(2.6, 1.2, 0.4) * tint if autumn else Color(tint, tint * rng.randf_range(0.95, 1.1), tint * 0.9))
	add_child(Scenery.multimesh("Conifers", Scenery.conifer_mesh(), conifers, conifer_colors))
	add_child(Scenery.multimesh("Broadleaf", Scenery.broadleaf_mesh(), broadleaf, broadleaf_colors))


# ---------------------------------------------------------------- farms and villages

func _build_settlements() -> void:
	var houses_red: Array[Transform3D] = []
	var houses_grey: Array[Transform3D] = []
	var barns: Array[Transform3D] = []
	var c_red: Array[Color] = []
	var c_grey: Array[Color] = []
	var c_barn: Array[Color] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = noise_seed + 5
	var wall_tints := [Color(1, 1, 1), Color(1, 0.95, 0.85), Color(0.95, 0.9, 0.78), Color(0.85, 0.85, 0.85)]

	var add_house := func(x: float, z: float, yaw: float) -> void:
		var t := Transform3D(Basis(Vector3.UP, yaw), Vector3(x, _sample_height(x, z) - 0.2, z))
		var tint: Color = wall_tints[rng.randi() % wall_tints.size()]
		if rng.randf() < 0.55:
			houses_red.append(t)
			c_red.append(tint)
		else:
			houses_grey.append(t)
			c_grey.append(tint)

	# Lone farmsteads: a house and a barn or two.
	var placed := 0
	var tries := 0
	while placed < farm_count and tries < farm_count * 60:
		tries += 1
		var x := rng.randf_range(-_half * 0.9, _half * 0.9)
		var z := rng.randf_range(-_half * 0.9, _half * 0.9)
		if _masks[_nearest(x, z)].r < 0.9:
			continue
		var yaw := rng.randf() * TAU
		var fwd := Vector3(sin(yaw), 0, cos(yaw))
		var side := Vector3(cos(yaw), 0, -sin(yaw))
		add_house.call(x, z, yaw)
		for b in rng.randi_range(1, 2):
			var p := Vector3(x, 0, z) + side * (16.0 + b * 20.0) + fwd * rng.randf_range(-6.0, 6.0)
			barns.append(Transform3D(Basis(Vector3.UP, yaw + PI / 2.0), Vector3(p.x, _sample_height(p.x, p.z) - 0.2, p.z)))
			c_barn.append(Color(0.62, 0.2, 0.14) if rng.randf() < 0.6 else Color(0.55, 0.55, 0.52))
		placed += 1

	# Villages: houses along a couple of streets.
	placed = 0
	tries = 0
	while placed < village_count and tries < 4000:
		tries += 1
		var cx := rng.randf_range(-_half * 0.8, _half * 0.8)
		var cz := rng.randf_range(-_half * 0.8, _half * 0.8)
		if _masks[_nearest(cx, cz)].r < 0.95:
			continue
		var yaw := rng.randf() * TAU
		var along := Vector3(sin(yaw), 0, cos(yaw))
		var across := Vector3(cos(yaw), 0, -sin(yaw))
		for street in [[along, across], [across, along]]:
			for s in range(-8, 9):
				for side in [-1.0, 1.0]:
					if rng.randf() < 0.25:
						continue
					var p: Vector3 = Vector3(cx, 0, cz) + street[0] * (s * 22.0 + rng.randf_range(-3.0, 3.0)) \
						+ street[1] * side * rng.randf_range(14.0, 18.0)
					var k := _nearest(p.x, p.z)
					if _masks[k].r < 0.5 or absf(s) < 1.0:
						continue
					var face: float = atan2(street[1].x, street[1].z) + (0.0 if side < 0.0 else PI)
					add_house.call(p.x, p.z, face)
		placed += 1

	add_child(Scenery.multimesh("HousesRedRoof", Scenery.house_mesh(Color(0.55, 0.2, 0.13), Vector3(8, 5, 11)), houses_red, c_red))
	add_child(Scenery.multimesh("HousesGreyRoof", Scenery.house_mesh(Color(0.3, 0.31, 0.33), Vector3(8, 5, 11)), houses_grey, c_grey))
	add_child(Scenery.multimesh("Barns", Scenery.house_mesh(Color(0.35, 0.36, 0.37), Vector3(12, 6, 20)), barns, c_barn))


# ---------------------------------------------------------------- lookups

func _nearest(x: float, z: float) -> int:
	var i := clampi(int(round((x + _half) / cell_size)), 0, grid_size - 1)
	var j := clampi(int(round((z + _half) / cell_size)), 0, grid_size - 1)
	return j * grid_size + i


## Bilinear height lookup on the generated grid (matches the collision).
func _sample_height(x: float, z: float) -> float:
	var fx := clampf((x + _half) / cell_size, 0.0, grid_size - 1.001)
	var fz := clampf((z + _half) / cell_size, 0.0, grid_size - 1.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var h00 := _heights[j * grid_size + i]
	var h10 := _heights[j * grid_size + i + 1]
	var h01 := _heights[(j + 1) * grid_size + i]
	var h11 := _heights[(j + 1) * grid_size + i + 1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)
