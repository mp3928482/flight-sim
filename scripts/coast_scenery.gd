class_name CoastScenery
extends RefCounted
## Things by and on the sea: sailboats and catamarans, and beach landmarks (a beach bar
## with umbrellas, loungers and palms). Meshes are cached like Scenery's.
##
## Boats are built bow towards -Z, waterline at y = 0, and ride the swell in
## shaders/boat.gdshader. Kinds:
##   "moored"     a 12 m sloop, sails furled under a blue cover
##   "sailing"    the same under main and jib, sheeted out to port (wind from starboard);
##                place it heeled, and mirrored in x for the other tack
##   "catamaran"  a 13 m charter catamaran, moored

static var _cache := {}

const HULL_COLORS := [Color(1, 1, 1), Color(1, 1, 1), Color(1, 1, 1), Color(0.95, 0.95, 0.92),
	Color(0.12, 0.16, 0.32), Color(0.1, 0.25, 0.2), Color(0.55, 0.12, 0.1), Color(0.8, 0.88, 0.95)]


static func boat_mesh(kind: String) -> ArrayMesh:
	if _cache.has(kind):
		return _cache[kind]
	var hull := SurfaceTool.new()
	hull.begin(Mesh.PRIMITIVE_TRIANGLES)
	var deck := SurfaceTool.new()
	deck.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rig := SurfaceTool.new()
	rig.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sails := SurfaceTool.new()
	sails.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cover := SurfaceTool.new()
	cover.begin(Mesh.PRIMITIVE_TRIANGLES)

	var mast_h := 16.0
	var deck_y := 1.2
	var mast_z := -1.4
	if kind == "catamaran":
		mast_h = 17.0
		for sx in [-2.7, 2.7]:
			_hull(hull, deck, 13.0, 1.5, 0.7, 1.4, sx, false)
		# Bridge deck and the saloon on it.
		_box(deck, Vector3(0, 1.45, 0.6), Vector3(5.6, 0.3, 8.5))
		_box(deck, Vector3(0, 2.15, 0.2), Vector3(5.0, 1.1, 4.6))
		_box(rig, Vector3(0, 2.75, -2.2), Vector3(4.6, 0.12, 0.3))  # windows band
		deck_y = 1.6
		mast_z = -1.2
	else:
		_hull(hull, deck, 12.0, 3.9, 1.1, 1.2, 0.0, true)
		_box(deck, Vector3(0, 1.55, 0.2), Vector3(2.3, 0.6, 4.2))  # coachroof
		_box(rig, Vector3(0, 1.62, -1.0), Vector3(2.32, 0.2, 1.6))  # dark windows

	# Mast, forestay, boom.
	rig.append_from(_cyl(0.09, 0.07, mast_h), 0, Transform3D(Basis.IDENTITY, Vector3(0, deck_y + mast_h * 0.5, mast_z)))
	var bow := Vector3(0, deck_y + 0.3, -6.3 if kind != "catamaran" else -5.8)
	var mast_top := Vector3(0, deck_y + mast_h * 0.88, mast_z)
	_strut(rig, bow, mast_top, 0.025)
	var boom_y := deck_y + 1.9
	var boom_len := 4.8
	var boom_angle := deg_to_rad(-22.0) if kind == "sailing" else 0.0  # out to port
	var boom_dir := Vector3(sin(boom_angle), 0, cos(boom_angle))
	var boom_end := Vector3(0, boom_y, mast_z) + boom_dir * boom_len
	_strut(rig, Vector3(0, boom_y, mast_z), boom_end, 0.07)

	if kind == "sailing":
		# Mainsail: luff up the mast, foot along the boom, a little belly to leeward.
		_sail(sails, Vector3(0, boom_y + 0.1, mast_z), Vector3(0, deck_y + mast_h * 0.97, mast_z),
			boom_end + Vector3(0, 0.1, 0), Vector3(-1, 0, 0), 0.55)
		# Jib: tack at the bow, head on the forestay, clew sheeted aft to port.
		var head := bow.lerp(mast_top, 0.92)
		_sail(sails, bow + Vector3(0, 0.3, 0), head, Vector3(-1.5, deck_y + 0.9, mast_z + 1.2), Vector3(-1, 0, 0), 0.45)
	else:
		# Sail furled on the boom under its cover.
		var c := CylinderMesh.new()
		c.top_radius = 0.22
		c.bottom_radius = 0.28
		c.height = boom_len * 0.9
		c.radial_segments = 8
		c.rings = 1
		cover.append_from(c, 0, Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3(0, boom_y + 0.3, mast_z + boom_len * 0.47)))

	hull.index()
	hull.generate_normals()
	var mesh := hull.commit()
	mesh.surface_set_material(0, _mat(Color(1, 1, 1), true, 0.35))
	deck.generate_normals()
	deck.commit(mesh)
	mesh.surface_set_material(1, _mat(Color(0.92, 0.9, 0.85), false, 0.6))
	rig.generate_normals()
	rig.commit(mesh)
	mesh.surface_set_material(2, _mat(Color(0.25, 0.26, 0.28), false, 0.4))
	if kind == "sailing":
		sails.commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _mat(Color(0.97, 0.96, 0.92), false, 0.8))
	else:
		cover.commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _mat(Color(0.08, 0.15, 0.4), false, 0.8))
	_cache[kind] = mesh
	return mesh


static func _mat(color: Color, tinted: bool, rough: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/boat.gdshader")
	m.set_shader_parameter("color", color)
	m.set_shader_parameter("use_instance_color", tinted)
	m.set_shader_parameter("roughness", rough)
	return m


## A hull from bow (-Z) to a transom stern (+Z): fine entry, full sections aft, a sheer that
## rises towards the bow. The deck goes into `deck`.
static func _hull(st: SurfaceTool, deck: SurfaceTool, length: float, beam: float, draft: float,
		freeboard: float, x_off: float, transom: bool) -> void:
	var n := 14
	var rings := []
	for k in n + 1:
		var t := float(k) / n
		var z := -length * 0.5 + length * t
		var hb := beam * 0.5 * pow(sin(PI * 0.5 * minf(t / 0.55, 1.0)), 0.75) * (1.0 - 0.2 * maxf(t - 0.55, 0.0) / 0.45)
		if not transom:
			hb *= 0.35 + 0.65 * sin(PI * clampf(t, 0.0, 1.0)) if t > 0.55 else 1.0
		var sheer := freeboard + 0.35 * (1.0 - t) * (1.0 - t)
		var keel := -draft * pow(maxf(sin(PI * (t * 0.92 + 0.04)), 0.0), 0.5)
		rings.append([
			Vector3(x_off + hb, sheer, z),
			Vector3(x_off + hb * 0.93, keel * 0.35, z),
			Vector3(x_off, keel, z),
			Vector3(x_off - hb * 0.93, keel * 0.35, z),
			Vector3(x_off - hb, sheer, z),
		])
	for k in n:
		var a: Array = rings[k]
		var b: Array = rings[k + 1]
		for j in 4:
			_quad(st, a[j], b[j], b[j + 1], a[j + 1])
		_quad(deck, a[4], b[4], b[0], a[0])
	var last: Array = rings[n]
	for j in range(1, 4):
		st.add_vertex(last[0])
		st.add_vertex(last[j])
		st.add_vertex(last[j + 1])


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for v in [a, b, c, a, c, d]:
		st.add_vertex(v)


static func _box(st: SurfaceTool, center: Vector3, size: Vector3) -> void:
	var b := BoxMesh.new()
	b.size = size
	st.append_from(b, 0, Transform3D(Basis.IDENTITY, center))


static func _cyl(top: float, bottom: float, h: float) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = top
	c.bottom_radius = bottom
	c.height = h
	c.radial_segments = 6
	c.rings = 1
	return c


## A thin rod from a to b.
static func _strut(st: SurfaceTool, a: Vector3, b: Vector3, r: float) -> void:
	var d := b - a
	var up := d.normalized()
	var side := up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD).normalized()
	var basis := Basis(side, up, side.cross(up))
	st.append_from(_cyl(r, r, d.length()), 0, Transform3D(basis, (a + b) * 0.5))


## A triangular sail (tack, head, clew) with a curved belly pushed towards `belly_dir`.
static func _sail(st: SurfaceTool, tack: Vector3, head: Vector3, clew: Vector3, belly_dir: Vector3, belly: float) -> void:
	var rows := 6
	var cols := 4
	var grid := []
	for i in rows + 1:
		var a := float(i) / rows  # up the luff
		var row := []
		for j in cols + 1:
			var b := float(j) / cols  # across, luff to leech
			var luff := tack.lerp(head, a)
			var leech := clew.lerp(head, a)
			var p := luff.lerp(leech, b)
			p += belly_dir * belly * sin(PI * b) * (1.0 - a)
			row.append(p)
		grid.append(row)
	for i in rows:
		for j in cols:
			var p00: Vector3 = grid[i][j]
			var p01: Vector3 = grid[i][j + 1]
			var p10: Vector3 = grid[i + 1][j]
			var p11: Vector3 = grid[i + 1][j + 1]
			var nrm := (p01 - p00).cross(p10 - p00).normalized()
			for v in [p00, p01, p11, p00, p11, p10]:
				st.set_normal(nrm)
				st.add_vertex(v)


# ---------------------------------------------------------------- beach landmarks

## A beach bar on stilts above the sand: a timber deck, posts, a tin hip roof, the bar
## counter with stools, and a sign on the roof facing the sea. Front (the sea side) is -Z.
static func beach_bar(title: String) -> Node3D:
	var root := Node3D.new()
	root.name = title.validate_node_name()
	var wood := Scenery.plain_mat(Color(0.55, 0.4, 0.26), false)
	var pale := Scenery.plain_mat(Color(0.93, 0.9, 0.82), false)
	var roof := Scenery.plain_mat(Color(0.18, 0.55, 0.5), false)
	var dark := Scenery.plain_mat(Color(0.2, 0.15, 0.1), false)
	var add := func(mesh: Mesh, mat: Material, pos: Vector3, rot: Basis) -> void:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.transform = Transform3D(rot, pos)
		root.add_child(mi)
	var box := func(size: Vector3) -> BoxMesh:
		var b := BoxMesh.new()
		b.size = size
		return b
	# Deck and posts.
	add.call(box.call(Vector3(14, 0.3, 8)), wood, Vector3(0, 0.6, 0), Basis.IDENTITY)
	for x in [-6.6, -2.2, 2.2, 6.6]:
		for z in [-3.6, 3.6]:
			add.call(box.call(Vector3(0.25, 3.4, 0.25)), pale, Vector3(x, 2.3, z), Basis.IDENTITY)
	# Back wall (the kitchen), the rest open to the sea.
	add.call(box.call(Vector3(14, 2.8, 0.2)), pale, Vector3(0, 2.1, 3.8), Basis.IDENTITY)
	# Hip roof with deep eaves.
	var pr := PrismMesh.new()
	pr.size = Vector3(10, 1.9, 16)
	add.call(pr, roof, Vector3(0, 4.95, 0), Basis(Vector3.UP, PI / 2.0))
	add.call(box.call(Vector3(16.2, 0.15, 10.2)), roof, Vector3(0, 4.0, 0), Basis.IDENTITY)
	# The bar counter and stools.
	add.call(box.call(Vector3(9, 1.1, 0.8)), wood, Vector3(0, 1.3, 1.6), Basis.IDENTITY)
	add.call(box.call(Vector3(9.4, 0.08, 1.1)), dark, Vector3(0, 1.9, 1.6), Basis.IDENTITY)
	for k in 8:
		add.call(_cyl(0.22, 0.22, 0.08), dark, Vector3(-3.9 + k * 1.1, 1.55, 0.6), Basis.IDENTITY)
		add.call(_cyl(0.04, 0.04, 0.8), dark, Vector3(-3.9 + k * 1.1, 1.15, 0.6), Basis.IDENTITY)
	# Steps down to the sand.
	add.call(box.call(Vector3(3, 0.25, 1.2)), wood, Vector3(0, 0.25, -4.6), Basis.IDENTITY)
	# The sign, on a board along the front of the roof.
	add.call(box.call(Vector3(9.5, 1.3, 0.15)), pale, Vector3(0, 4.55, -5.15), Basis.IDENTITY)
	var label := Label3D.new()
	label.text = title.to_upper()
	label.font_size = 96
	label.outline_size = 0
	label.pixel_size = 0.0085
	label.modulate = Color(0.12, 0.3, 0.55)
	label.position = Vector3(0, 4.55, -5.24)
	label.rotation.y = PI  # read from the sea
	label.double_sided = false
	label.shaded = true
	root.add_child(label)
	return root


## A beach umbrella (straw or striped) and a pair of loungers under it. Front is -Z.
static func umbrella_set(seed: int) -> Node3D:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var root := Node3D.new()
	var colors := [Color(0.78, 0.68, 0.45), Color(0.9, 0.3, 0.25), Color(0.2, 0.5, 0.75), Color(0.95, 0.95, 0.9)]
	var canopy := CylinderMesh.new()
	canopy.top_radius = 0.05
	canopy.bottom_radius = 1.6
	canopy.height = 0.6
	canopy.radial_segments = 10
	canopy.rings = 1
	var cmi := MeshInstance3D.new()
	cmi.mesh = canopy
	cmi.material_override = Scenery.plain_mat(colors[rng.randi() % colors.size()], false)
	cmi.position = Vector3(0, 2.4, 0)
	root.add_child(cmi)
	var pole := MeshInstance3D.new()
	pole.mesh = _cyl(0.04, 0.04, 2.4)
	pole.material_override = Scenery.plain_mat(Color(0.5, 0.4, 0.3), false)
	pole.position = Vector3(0, 1.2, 0)
	root.add_child(pole)
	for sx in [-0.6, 0.6]:
		var lounger := MeshInstance3D.new()
		var b := BoxMesh.new()
		b.size = Vector3(0.65, 0.12, 1.9)
		lounger.mesh = b
		lounger.material_override = Scenery.plain_mat(Color(0.95, 0.95, 0.93), false)
		lounger.position = Vector3(sx, 0.35, 0.2)
		lounger.rotation.x = -0.12
		root.add_child(lounger)
	return root


# ---------------------------------------------------------------- cruise ships

## Paint schemes: [boot top, waterline stripe, funnel, funnel top].
const CRUISE_STYLES := [
	[Color(0.07, 0.1, 0.22), Color(0.07, 0.25, 0.55), Color(0.08, 0.2, 0.5), Color(0.05, 0.05, 0.06)],
	[Color(0.45, 0.08, 0.06), Color(0.85, 0.15, 0.1), Color(0.88, 0.12, 0.1), Color(0.08, 0.08, 0.1)],
	[Color(0.06, 0.12, 0.2), Color(0.05, 0.55, 0.65), Color(0.95, 0.75, 0.1), Color(0.06, 0.06, 0.07)],
]

static var _ship_mats: Array[ShaderMaterial] = []


## Lights in the cabins at dusk and night (0..1).
static func set_night(amount: float) -> void:
	for m in _ship_mats:
		m.set_shader_parameter("night", amount)


## A 290 m cruise ship, bow towards -Z, waterline at y = 0: a hull with a raked bow and a
## flat transom, ten decks of balcony cabins stepping back at both ends, the bridge with
## its wings, lifeboats along both sides, a sun deck with pools, and the funnel aft.
## About the size of the ships that call at St. Thomas and Tortola.
static func cruise_ship(style: int) -> Node3D:
	var sc: Array = CRUISE_STYLES[posmod(style, CRUISE_STYLES.size())]
	var root := Node3D.new()
	root.name = "CruiseShip"
	var length := 290.0
	var beam := 36.0
	var draft := 8.0
	var main_deck := 15.0
	var bow := -length * 0.5
	var mat := func(part: int) -> ShaderMaterial:
		var m := ShaderMaterial.new()
		m.shader = preload("res://shaders/cruise_ship.gdshader")
		m.set_shader_parameter("part", part)
		m.set_shader_parameter("boot", sc[0])
		m.set_shader_parameter("trim", sc[1])
		_ship_mats.append(m)
		return m
	var add := func(mesh: Mesh, m: Material) -> void:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = m
		root.add_child(mi)

	# The hull: rings from the bow to the stern, each from the starboard deck edge down
	# round the bilge to the port one.
	var hull := SurfaceTool.new()
	hull.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 40
	var rings := []
	for k in n + 1:
		var t := float(k) / n
		var fine := minf(t / 0.2, 1.0)
		var hb := beam * 0.5 * pow(sin(fine * PI * 0.5), 0.65) * (1.0 - 0.04 * maxf(t - 0.85, 0.0) / 0.15)
		var top := main_deck + 3.0 * pow(1.0 - minf(t / 0.25, 1.0), 2.0)
		# The stem rakes forward above the water: the bottom of the bow starts further aft.
		var z := bow + length * t
		var zb := bow + 10.0 + (length - 10.0) * t
		var bb := beam * 0.5 * pow(sin(minf((zb - bow) / length / 0.2, 1.0) * PI * 0.5), 0.65)
		rings.append([
			Vector3(hb, top, z), Vector3(hb, 2.0, z), Vector3(bb * 0.97, -draft * 0.55, zb),
			Vector3(bb * 0.75, -draft * 0.95, zb), Vector3(0.0, -draft, zb),
			Vector3(-bb * 0.75, -draft * 0.95, zb), Vector3(-bb * 0.97, -draft * 0.55, zb),
			Vector3(-hb, 2.0, z), Vector3(-hb, top, z),
		])
	for k in n:
		var a: Array = rings[k]
		var b: Array = rings[k + 1]
		for j in a.size() - 1:
			_quad(hull, a[j], a[j + 1], b[j + 1], b[j])
		_quad(hull, a[a.size() - 1], a[0], b[0], b[b.size() - 1])  # the deck
	var last: Array = rings[n]
	for j in range(1, last.size() - 1):
		hull.add_vertex(last[0])
		hull.add_vertex(last[j + 1])
		hull.add_vertex(last[j])
	hull.generate_normals()
	add.call(hull.commit(), mat.call(0))

	# The superstructure: three tiers of cabin decks, terraced fore and aft.
	var sup := SurfaceTool.new()
	sup.begin(Mesh.PRIMITIVE_TRIANGLES)
	var dh := 2.9
	var tiers := [[0, 4, -95.0, 132.0, beam - 0.6], [4, 8, -88.0, 126.0, beam - 0.6], [8, 10, -80.0, 118.0, beam - 3.0]]
	for tr in tiers:
		var y0: float = main_deck + tr[0] * dh
		var y1: float = main_deck + tr[1] * dh
		_box(sup, Vector3(0, (y0 + y1) * 0.5, (tr[2] + tr[3]) * 0.5), Vector3(tr[4], y1 - y0, tr[3] - tr[2]))
	# The bridge and its wings, across the front of the middle tier.
	_box(sup, Vector3(0, main_deck + 7.5 * dh, -88.0 - 2.5), Vector3(beam + 4.0, dh, 5.0))
	add.call(sup.commit(), mat.call(1))

	var white := Scenery.plain_mat(Color(0.94, 0.94, 0.93), false)
	var deck := Scenery.plain_mat(Color(0.72, 0.6, 0.45), false)
	var pool := Scenery.plain_mat(Color(0.1, 0.55, 0.75), false)
	var orange := Scenery.plain_mat(Color(0.95, 0.45, 0.08), false)
	var funnel := Scenery.plain_mat(sc[2], false)
	var cap := Scenery.plain_mat(sc[3], false)
	var top_y := main_deck + 10.0 * dh
	var parts := {}
	var put := func(m: Material, center: Vector3, size: Vector3) -> void:
		if not parts.has(m):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			parts[m] = st
		_box(parts[m], center, size)
	# Sun deck, pools and the lido's roof.
	put.call(deck, Vector3(0, top_y + 0.6, 10.0), Vector3(30.0, 1.2, 170.0))
	put.call(pool, Vector3(0, top_y + 1.25, -15.0), Vector3(12.0, 0.2, 20.0))
	put.call(pool, Vector3(0, top_y + 1.25, 35.0), Vector3(10.0, 0.2, 14.0))
	put.call(white, Vector3(0, top_y + 4.0, -45.0), Vector3(26.0, 5.0, 30.0))
	# Mast and radar over the bridge.
	put.call(white, Vector3(0, top_y + 5.5, -68.0), Vector3(1.2, 11.0, 1.2))
	put.call(white, Vector3(0, top_y + 9.0, -68.0), Vector3(7.0, 0.5, 1.0))
	# The funnel, aft, with its dark top.
	put.call(funnel, Vector3(0, top_y + 7.5, 78.0), Vector3(10.0, 13.0, 20.0))
	put.call(cap, Vector3(0, top_y + 14.5, 79.0), Vector3(10.4, 1.5, 19.0))
	# Lifeboats along both sides, just above the main deck.
	for side in [-1.0, 1.0]:
		for k in 11:
			var z := -72.0 + k * 16.0
			put.call(orange, Vector3(side * (beam * 0.5 + 1.6), main_deck + 3.2, z), Vector3(3.4, 2.4, 11.0))
			put.call(white, Vector3(side * (beam * 0.5 + 1.6), main_deck + 4.6, z), Vector3(3.0, 0.6, 10.0))
	for m in parts:
		add.call(parts[m].commit(), m)

	# Solid: fly into it and you hit it.
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(beam, top_y + 2.0, length * 0.92)
	shape.shape = box
	shape.position = Vector3(0, (top_y + 2.0) * 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	return root
