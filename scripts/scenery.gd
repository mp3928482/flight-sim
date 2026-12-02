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


## A coconut palm: a slender trunk that curves as it leans, ringed with old leaf scars and
## swollen at the foot; a crown of feathery fronds (each a curved, V-folded strip with
## leaflets drawn into an alpha-cut texture): young ones rising, old ones drooping; and a
## cluster of coconuts under the crown. About 7–9 m tall before instance scaling.
static func palm_mesh() -> ArrayMesh:
	if _cache.has("palm"):
		return _cache["palm"]
	var bark := StandardMaterial3D.new()
	bark.albedo_texture = _palm_bark_texture()
	bark.roughness = 0.95
	var fronds := StandardMaterial3D.new()
	fronds.albedo_texture = _palm_frond_texture()
	fronds.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	fronds.alpha_scissor_threshold = 0.4
	fronds.alpha_antialiasing_mode = BaseMaterial3D.ALPHA_ANTIALIASING_ALPHA_TO_COVERAGE
	fronds.cull_mode = BaseMaterial3D.CULL_DISABLED
	fronds.vertex_color_use_as_albedo = true  # per-tree tint
	fronds.roughness = 0.75
	fronds.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var nuts := plain_mat(Color(0.36, 0.3, 0.12), false)

	# Trunk: a curve leaning towards +X, with a tapering ring of 7 sides at each station.
	var st_trunk := SurfaceTool.new()
	st_trunk.begin(Mesh.PRIMITIVE_TRIANGLES)
	var height := 7.5
	var lean := 1.6
	var stations := 10
	var sides := 7
	var spine := func(t: float) -> Vector3:
		return Vector3(lean * t * t, height * t, 0.0)
	var rings := []
	for k in stations + 1:
		var t := float(k) / stations
		var r := lerpf(0.24, 0.16, t) + 0.14 * exp(-t * 14.0)  # flared foot
		var c: Vector3 = spine.call(t)
		var tangent: Vector3 = (spine.call(minf(t + 0.01, 1.0)) - spine.call(maxf(t - 0.01, 0.0))).normalized()
		var side := tangent.cross(Vector3.FORWARD).normalized()
		var fwd := side.cross(tangent).normalized()
		var ring := []
		for j in sides + 1:
			var a := TAU * j / sides
			ring.append([c + (side * cos(a) + fwd * sin(a)) * r, (side * cos(a) + fwd * sin(a)), Vector2(float(j) / sides, t * height / 0.9)])
		rings.append(ring)
	for k in stations:
		for j in sides:
			var q := [rings[k][j], rings[k][j + 1], rings[k + 1][j + 1], rings[k + 1][j]]
			for idx in [0, 1, 2, 0, 2, 3]:
				st_trunk.set_normal(q[idx][1])
				st_trunk.set_uv(q[idx][2])
				st_trunk.add_vertex(q[idx][0])
	var top: Vector3 = spine.call(1.0) + Vector3(0, 0.15, 0)

	# Fronds.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 15
	for k in count:
		var yaw := TAU * k / count + 0.4 * sin(k * 2.7)
		var age := fposmod(k * 0.618, 1.0)  # 0 young (upright) .. 1 old (drooping)
		var length := lerpf(3.4, 4.8, sin(age * PI) * 0.7 + 0.3)
		var rise := lerpf(1.6, -0.2, age)
		var droop := lerpf(0.6, 3.2, age)
		var dir := Vector3(cos(yaw), 0, sin(yaw))
		var across := Vector3(-dir.z, 0, dir.x)
		var segs := 7
		var prev := []
		for i in segs + 1:
			var t := float(i) / segs
			var centre := top + dir * (length * t) + Vector3.UP * (rise * t - droop * t * t)
			# Leaflets are widest a third of the way out; the frond folds into a shallow V.
			var half := 0.85 * sin(PI * minf(t * 1.25 + 0.06, 1.0)) * (1.0 - 0.35 * t) + 0.05
			var fold := Vector3.UP * (-0.28 * half)
			var l := centre - across * half + fold
			var r := centre + across * half + fold
			var cur := [l, centre, r, t]
			if not prev.is_empty():
				for half_side in [[0, 1], [1, 2]]:
					var a0: Vector3 = prev[half_side[0]]
					var a1: Vector3 = prev[half_side[1]]
					var b0: Vector3 = cur[half_side[0]]
					var b1: Vector3 = cur[half_side[1]]
					var u0: float = prev[3]
					var u1: float = t
					var v0 := 0.0 if half_side[0] == 0 else 0.5
					var v1 := 0.5 if half_side[0] == 0 else 1.0
					var n := (b0 - a0).cross(a1 - a0).normalized()
					if n.y < 0.0:
						n = -n
					for vtx in [[a0, Vector2(u0, v0)], [b0, Vector2(u1, v0)], [b1, Vector2(u1, v1)],
							[a0, Vector2(u0, v0)], [b1, Vector2(u1, v1)], [a1, Vector2(u0, v1)]]:
						st.set_normal((n + Vector3.UP * 0.6).normalized())  # soft, foliage-like light
						st.set_uv(vtx[1])
						st.add_vertex(vtx[0])
			prev = cur

	# Coconuts.
	var st_nuts := SurfaceTool.new()
	st_nuts.begin(Mesh.PRIMITIVE_TRIANGLES)
	var nut := SphereMesh.new()
	nut.radius = 0.13
	nut.height = 0.28
	nut.radial_segments = 6
	nut.rings = 3
	for k in 5:
		var a := TAU * k / 5.0
		st_nuts.append_from(nut, 0, Transform3D(Basis.IDENTITY, top + Vector3(cos(a) * 0.22, -0.35 - 0.1 * (k % 2), sin(a) * 0.22)))

	var mesh := st_trunk.commit()
	mesh.surface_set_material(0, bark)
	st.commit(mesh)
	mesh.surface_set_material(1, fronds)
	st_nuts.commit(mesh)
	mesh.surface_set_material(2, nuts)
	_cache["palm"] = mesh
	return mesh


## Grey-brown bark with the rings left by fallen leaves.
static func _palm_bark_texture() -> ImageTexture:
	var img := Image.create(16, 64, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for y in 64:
		var ring := 0.75 if y % 8 < 2 else 1.0
		for x in 16:
			var g := (0.42 + rng.randf_range(-0.04, 0.04)) * ring
			img.set_pixel(x, y, Color(g * 1.05, g, g * 0.86))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## One frond, seen flat: a yellow-green midrib along the middle (v = 0.5) and dense,
## narrow leaflets angled out towards the tip, shortest at the base and the tip.
## u runs from the base (0) to the tip (1). Transparent between the leaflets.
static func _palm_frond_texture() -> ImageTexture:
	const W := 256
	const H := 64
	var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.2, 0.32, 0.1, 0.0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var x := 4.0
	while x < W - 2:
		var t := x / W
		var reach := (H * 0.5 - 2.0) * sin(PI * minf(t * 1.15 + 0.08, 1.0))
		for side: float in [-1.0, 1.0]:
			var leaf_len := reach * rng.randf_range(0.85, 1.0)
			var shade := rng.randf_range(0.8, 1.1)
			var col := Color(0.2 * shade, 0.36 * shade, 0.1 * shade, 1.0)
			# A leaflet: a slightly curved line slanting towards the tip, two pixels wide.
			var steps := int(leaf_len)
			for i in steps:
				var f := float(i) / maxf(steps, 1.0)
				var px := x + f * leaf_len * 0.55
				var py := H * 0.5 + side * (f * leaf_len)
				for w in 3:
					var ix := int(px) + w
					var iy := int(py)
					if ix >= 0 and ix < W and iy >= 0 and iy < H:
						img.set_pixel(ix, iy, col.lerp(Color(0.5, 0.48, 0.2, 1.0), f * f * 0.35))
		x += rng.randf_range(2.1, 2.7)
	for i in W:
		for dy in [-1, 0, 1]:
			img.set_pixel(i, H / 2 + dy, Color(0.55, 0.55, 0.28, 1.0))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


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
