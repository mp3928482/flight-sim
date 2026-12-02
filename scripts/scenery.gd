class_name Scenery
extends RefCounted
## Shared builders for world scenery: trees, houses, noise textures.
## Meshes are cached, so every world chunk shares the same few meshes.

static var _cache := {}


static func noise_texture(freq: float, octaves: int, normal_map: bool, seed := 1337) -> NoiseTexture2D:
	var nz := FastNoiseLite.new()
	nz.seed = seed + octaves * 17
	nz.frequency = freq
	nz.fractal_octaves = octaves
	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = nz
	if normal_map:
		tex.as_normal_map = true
		tex.bump_strength = 6.0
	else:
		tex.normalize = true
	return tex


static func conifer_mesh() -> ArrayMesh:
	if _cache.has("conifer"):
		return _cache["conifer"]
	var bark := plain_mat(Color(0.3, 0.22, 0.15), false)
	var needles := plain_mat(Color(0.13, 0.25, 0.14), true)
	var st_trunk := SurfaceTool.new()
	st_trunk.begin(Mesh.PRIMITIVE_TRIANGLES)
	st_trunk.append_from(_cylinder(0.22, 0.3, 3.0, 6), 0, Transform3D(Basis.IDENTITY, Vector3(0, 1.5, 0)))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Three stacked tiers.
	for tier in [[2.8, 5.0, 4.0], [2.1, 4.2, 7.0], [1.3, 3.6, 9.6]]:
		st.append_from(_cylinder(0.0, tier[0], tier[1], 8), 0, Transform3D(Basis.IDENTITY, Vector3(0, tier[2], 0)))
	var mesh := st_trunk.commit()
	mesh.surface_set_material(0, bark)
	st.commit(mesh)
	mesh.surface_set_material(1, needles)
	_cache["conifer"] = mesh
	return mesh


static func broadleaf_mesh() -> ArrayMesh:
	if _cache.has("broadleaf"):
		return _cache["broadleaf"]
	var bark := plain_mat(Color(0.32, 0.25, 0.18), false)
	var leaves := plain_mat(Color(0.2, 0.33, 0.13), true)
	var st_trunk := SurfaceTool.new()
	st_trunk.begin(Mesh.PRIMITIVE_TRIANGLES)
	st_trunk.append_from(_cylinder(0.25, 0.4, 4.5, 6), 0, Transform3D(Basis.IDENTITY, Vector3(0, 2.25, 0)))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sphere := SphereMesh.new()
	sphere.radial_segments = 7
	sphere.rings = 3
	sphere.radius = 1.0
	sphere.height = 2.0
	# A crown made of a few overlapping blobs.
	for blob in [[Vector3(0, 6.2, 0), Vector3(3.2, 2.6, 3.2)], [Vector3(1.4, 5.2, 0.6), Vector3(2.2, 2.0, 2.2)],
			[Vector3(-1.2, 5.4, -0.9), Vector3(2.3, 2.1, 2.3)], [Vector3(0.2, 7.6, -0.4), Vector3(2.0, 1.8, 2.0)]]:
		st.append_from(sphere, 0, Transform3D(Basis.from_scale(blob[1]), blob[0]))
	var mesh := st_trunk.commit()
	mesh.surface_set_material(0, bark)
	st.commit(mesh)
	mesh.surface_set_material(1, leaves)
	_cache["broadleaf"] = mesh
	return mesh


## A coconut palm: a leaning, slightly curved trunk and a crown of drooping fronds.
static func palm_mesh() -> ArrayMesh:
	if _cache.has("palm"):
		return _cache["palm"]
	var bark := plain_mat(Color(0.45, 0.38, 0.28), false)
	var fronds := plain_mat(Color(0.22, 0.4, 0.14), true)
	fronds.cull_mode = BaseMaterial3D.CULL_DISABLED
	# Trunk: four segments, each leaning a little more.
	var st_trunk := SurfaceTool.new()
	st_trunk.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Vector3.ZERO
	var seg := 2.4
	for k in 4:
		var lean := 0.06 + 0.05 * k
		var b := Basis(Vector3.FORWARD, -lean)
		var mid := top + b * Vector3(0, seg * 0.5, 0)
		st_trunk.append_from(_cylinder(0.17, 0.2 - 0.01 * k, seg, 6), 0, Transform3D(b, mid))
		top += b * Vector3(0, seg, 0)
	# Fronds: long, narrow, bent quads radiating from the top, each two segments long.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 9:
		var yaw := TAU * k / 9.0 + 0.3 * sin(k * 2.1)
		var dir := Vector3(cos(yaw), 0, sin(yaw))
		var side := Vector3(-dir.z, 0, dir.x)
		var p0 := top
		var p1 := top + dir * 2.0 + Vector3(0, 0.6, 0)
		var p2 := top + dir * 4.0 + Vector3(0, -0.6, 0)
		var w0 := 0.15
		var w1 := 0.75
		var w2 := 0.1
		for q in [[p0, p1, w0, w1], [p1, p2, w1, w2]]:
			var a: Vector3 = q[0]
			var c: Vector3 = q[1]
			var wa: float = q[2]
			var wc: float = q[3]
			var a_l := a - side * wa
			var a_r := a + side * wa
			var c_l := c - side * wc
			var c_r := c + side * wc
			for v in [a_l, c_l, c_r, a_l, c_r, a_r]:
				st.set_normal(Vector3.UP)
				st.add_vertex(v - Vector3(0, absf((v - top).dot(side)) * 0.3, 0))
	var mesh := st_trunk.commit()
	mesh.surface_set_material(0, bark)
	st.commit(mesh)
	mesh.surface_set_material(1, fronds)
	_cache["palm"] = mesh
	return mesh


static func _cylinder(top: float, bottom: float, height: float, segments: int) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = top
	c.bottom_radius = bottom
	c.height = height
	c.radial_segments = segments
	c.rings = 1
	c.cap_bottom = false
	return c


static func plain_mat(color: Color, tinted: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 1.0
	# Tinted surfaces pick up the per-instance colour (variety between trees and houses).
	m.vertex_color_use_as_albedo = tinted
	return m


static func multimesh(node_name: String, mesh: Mesh, xforms: Array[Transform3D], colors: Array[Color]) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for k in xforms.size():
		mm.set_instance_transform(k, xforms[k])
		mm.set_instance_color(k, colors[k])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	return mmi


## A box with a gable roof. Walls take the instance colour; the roof keeps its own.
static func house_mesh(roof_color: Color, size: Vector3) -> ArrayMesh:
	var key := "house%s%s" % [roof_color, size]
	if _cache.has(key):
		return _cache[key]
	var walls := BoxMesh.new()
	walls.size = Vector3(size.x, size.y * 0.6, size.z)
	var roof := PrismMesh.new()
	roof.size = Vector3(size.x + 1.0, size.y * 0.45, size.z + 0.6)
	var st_w := SurfaceTool.new()
	st_w.begin(Mesh.PRIMITIVE_TRIANGLES)
	st_w.append_from(walls, 0, Transform3D(Basis.IDENTITY, Vector3(0, size.y * 0.3, 0)))
	var st_r := SurfaceTool.new()
	st_r.begin(Mesh.PRIMITIVE_TRIANGLES)
	st_r.append_from(roof, 0, Transform3D(Basis.IDENTITY, Vector3(0, size.y * 0.6 + size.y * 0.225, 0)))
	var mesh := st_w.commit()
	mesh.surface_set_material(0, plain_mat(Color(1, 1, 1), true))
	st_r.commit(mesh)
	mesh.surface_set_material(1, plain_mat(roof_color, false))
	_cache[key] = mesh
	return mesh
