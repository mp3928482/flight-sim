class_name Buildings
extends RefCounted
## Real buildings from OpenStreetMap footprints (baked by tools/osm_bake.py into each
## location's buildings.bin, read by LandCover). Each building is an oriented box with a
## gabled or flat roof, all drawn as instances of one unit mesh that building.gdshader
## stretches to each footprint, height and roof pitch. Walls get windows.

const SHADER := preload("res://shaders/building.gdshader")

## Roof colours (and wall tints) for each style of houses ("alpine", "caribbean", "american").
const STYLES := {
	"alpine": {
		roofs = [Color(0.42, 0.2, 0.14), Color(0.27, 0.27, 0.29), Color(0.36, 0.26, 0.2), Color(0.5, 0.27, 0.18)],
		walls = [Color(0.93, 0.91, 0.86), Color(0.9, 0.86, 0.76), Color(0.82, 0.82, 0.8), Color(0.95, 0.9, 0.72),
			Color(0.5, 0.34, 0.2), Color(0.62, 0.45, 0.28)],
		flat = Color(0.55, 0.54, 0.52),
	},
	"caribbean": {
		roofs = [Color(0.62, 0.2, 0.15), Color(0.9, 0.9, 0.88), Color(0.25, 0.45, 0.32), Color(0.7, 0.72, 0.74)],
		walls = [Color(1, 1, 1), Color(1, 0.93, 0.6), Color(1, 0.72, 0.64), Color(0.7, 0.92, 0.8),
			Color(0.72, 0.86, 1.0), Color(1, 0.84, 0.68)],
		flat = Color(0.8, 0.79, 0.76),
	},
	"american": {
		# Asphalt shingles and the odd red metal barn roof; vinyl siding and brick.
		roofs = [Color(0.22, 0.22, 0.23), Color(0.31, 0.28, 0.25), Color(0.17, 0.18, 0.2), Color(0.5, 0.18, 0.13)],
		walls = [Color(0.95, 0.95, 0.93), Color(0.9, 0.87, 0.78), Color(0.78, 0.8, 0.8), Color(0.72, 0.8, 0.86),
			Color(0.93, 0.89, 0.72), Color(0.6, 0.3, 0.22)],
		flat = Color(0.5, 0.5, 0.49),
	},
}

static var _mesh: ArrayMesh
static var _materials := {}


## Wall and roof materials for a style (shared, so night lighting can be set once).
static func materials(style: String) -> Array[ShaderMaterial]:
	if _materials.has(style):
		return _materials[style]
	var st: Dictionary = STYLES.get(style, STYLES.alpine)
	var walls := ShaderMaterial.new()
	walls.shader = SHADER
	var roof := ShaderMaterial.new()
	roof.shader = SHADER
	roof.set_shader_parameter("is_roof", true)
	var cols := PackedVector3Array()
	for c: Color in st.roofs:
		cols.append(Vector3(c.r, c.g, c.b))
	roof.set_shader_parameter("roof_colors", cols)
	var f: Color = st.flat
	roof.set_shader_parameter("flat_roof_color", Vector3(f.r, f.g, f.b))
	var out: Array[ShaderMaterial] = [walls, roof]
	walls.set_shader_parameter("night", _night)
	_materials[style] = out
	return out


## Lights windows at night (0 day … 1 night).
static var _night := 0.0

static func set_night(amount: float) -> void:
	_night = amount
	for style in _materials:
		_materials[style][0].set_shader_parameter("night", amount)


## The unit building: walls x, z in −0.5..0.5, y 0..1 (plus gable ends up to y = 2), and
## the two roof planes from the eaves (y = 1) to the ridge (y = 2) along z.
static func mesh(style: String) -> ArrayMesh:
	if _mesh == null:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var quad := func(a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
			for p in [a, b, c, a, c, d]:
				st.set_normal(n)
				st.add_vertex(p)
		# Walls, wound to face outwards (clockwise seen from outside).
		quad.call(Vector3(-0.5, 0, 0.5), Vector3(-0.5, 1, 0.5), Vector3(0.5, 1, 0.5), Vector3(0.5, 0, 0.5), Vector3.BACK)
		quad.call(Vector3(0.5, 0, -0.5), Vector3(0.5, 1, -0.5), Vector3(-0.5, 1, -0.5), Vector3(-0.5, 0, -0.5), Vector3.FORWARD)
		quad.call(Vector3(0.5, 0, 0.5), Vector3(0.5, 1, 0.5), Vector3(0.5, 1, -0.5), Vector3(0.5, 0, -0.5), Vector3.RIGHT)
		quad.call(Vector3(-0.5, 0, -0.5), Vector3(-0.5, 1, -0.5), Vector3(-0.5, 1, 0.5), Vector3(-0.5, 0, 0.5), Vector3.LEFT)
		# Gable ends.
		for z in [0.5, -0.5]:
			var n := Vector3.BACK if z > 0 else Vector3.FORWARD
			var tri := [Vector3(-0.5, 1, z), Vector3(0, 2, z), Vector3(0.5, 1, z)]
			if z < 0:
				tri.reverse()
			for p in tri:
				st.set_normal(n)
				st.add_vertex(p)
		var walls := st.commit()
		var rt := SurfaceTool.new()
		rt.begin(Mesh.PRIMITIVE_TRIANGLES)
		for side in [1.0, -1.0]:
			var e0 := Vector3(0.5 * side, 1, 0.5)
			var e1 := Vector3(0.5 * side, 1, -0.5)
			var r0 := Vector3(0, 2, 0.5)
			var r1 := Vector3(0, 2, -0.5)
			var pts := [e0, r0, r1, e0, r1, e1] if side > 0 else [e0, r1, r0, e0, e1, r1]
			for p in pts:
				rt.set_normal(Vector3(side, 1, 0).normalized())
				rt.add_vertex(p)
		rt.commit(walls)
		# The shader stretches the unit mesh to each building, so culling needs room for that.
		walls.custom_aabb = AABB(Vector3(-60, -10, -60), Vector3(120, 140, 120))
		_mesh = walls
	var m: ArrayMesh = _mesh.duplicate()
	var mats := materials(style)
	m.surface_set_material(0, mats[0])
	m.surface_set_material(1, mats[1])
	return m


## A MultiMeshInstance3D for one scenery cell. `items` = [[Transform3D, Color, Vector4 custom], …].
static func multimesh(style: String, items: Array) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh(style)
	mm.instance_count = items.size()
	for k in items.size():
		mm.set_instance_transform(k, items[k][0])
		mm.set_instance_color(k, items[k][1])
		var c: Vector4 = items[k][2]
		mm.set_instance_custom_data(k, Color(c.x, c.y, c.z, c.w))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Buildings"
	mmi.multimesh = mm
	return mmi
