extends Node3D
## Streams real-world terrain around the aircraft. The default is the Bernese Oberland
## around Interlaken, with Lakes Thun and Brienz, Eiger, Mönch and Jungfrau to the south,
## and the airfield on the old Interlaken military field (LSMI, runway 06/24).
##
## How it works:
##  - Elevation comes from Dem (public AWS terrain tiles, cached on disk).
##  - Terrain is a quadtree of chunks: big and coarse far away, 16 m spacing close in.
##    Chunks have skirts to hide cracks between levels of detail, and are rebuilt
##    when better data arrives. All meshing runs on worker threads.
##  - Collision is a 2 km heightmap patch that follows the aircraft, plus a fixed slab
##    under the airfield so the runway is always solid.
##  - Trees and houses are scattered in 1 km cells near the aircraft. Further out,
##    forests are painted into the ground shader.
##  - Floating origin: when the aircraft gets 2 km from the origin, the whole world
##    shifts back, so 32-bit float precision never becomes a problem.
## World (Godot) position = absolute position − origin_offset. Heights are never shifted,
## so y stays metres above sea level (and the ISA atmosphere is correct).

@export_group("Location")
@export var origin_lat := 46.6766
@export var origin_lon := 7.8791
@export var field_elevation := 571.0
@export var runway_heading := 58.0  # true heading, from the +Z (take-off) end
@export var runway_length := 1200.0
@export var runway_width := 30.0
## Lakes, carved flat at their surface: [level m, lat min, lat max, lon min, lon max].
@export var lakes: Array = [
	[557.8, 46.635, 46.765, 7.58, 7.872],   # Thunersee
	[563.7, 46.68, 46.785, 7.887, 8.12],    # Brienzersee
]

@export_group("Streaming")
@export var view_distance := 30000.0
@export var root_size := 8192.0
@export var min_size := 512.0
## A chunk splits while the camera is closer than its size × this.
@export var lod_factor := 3.0
@export var chunk_cells := 48
@export var max_tasks := 6
@export var scenery_radius := 4000.0
@export var scenery_cell := 1024.0
@export var tree_attempts_per_cell := 1600

@export_group("Look")
@export var rock_height := 2000.0
@export var snow_height := 2750.0
@export var noise_seed := 1337

@export_group("Nodes")
@export var aircraft_path: NodePath = ^"../Aircraft"
@export var camera_path: NodePath = ^"../Camera"

var origin_offset := Vector3.ZERO
var dem: Dem

var _aircraft: Aircraft
var _camera: Camera3D
var _material: ShaderMaterial
var _chunk_root: Node3D
var _chunks := {}       # key -> {node, x, z, size, complete}
var _building := {}     # key -> true while a task is running
var _scenery := {}      # Vector2i -> Node3D (or null while building)
var _tasks := 0
var _lake_rects := []   # [level, Rect2]
var _airfield: Airfield
var _runway_spawn_abs: Transform3D
var _air_spawn_abs: Transform3D
var _collision: CollisionShape3D
var _collision_center := Vector2(INF, INF)
var _collision_complete := false
var _collision_busy := false
var _ready_to_fly := false
var _start_ms := 0
var _timer := 0.0
var _notice_timer := 0.0
var _rebuild_later := []
var _task_ids: Array[int] = []
var _missing := 0


## True when everything wanted around the camera is built.
func is_settled() -> bool:
	return _ready_to_fly and _missing == 0 and _tasks == 0 and _rebuild_later.is_empty() and dem.pending() == 0


func _ready() -> void:
	_aircraft = get_node(aircraft_path)
	_camera = get_node(camera_path)
	_start_ms = Time.get_ticks_msec()

	dem = Dem.new()
	dem.name = "Dem"
	add_child(dem)
	dem.setup(origin_lat, origin_lon)
	dem.tile_loaded.connect(_on_tile_loaded)
	for lake in lakes:
		var a := dem.latlon_to_local(lake[2], lake[3])  # north-west corner (lat max → smaller z)
		var b := dem.latlon_to_local(lake[1], lake[4])
		_lake_rects.append([float(lake[0]), Rect2(a, b - a).abs()])

	_material = ShaderMaterial.new()
	_material.shader = preload("res://shaders/terrain.gdshader")
	_material.set_shader_parameter("detail", Scenery.noise_texture(0.008, 5, false))
	_material.set_shader_parameter("detail_normal", Scenery.noise_texture(0.012, 4, true))
	_material.set_shader_parameter("macro", Scenery.noise_texture(0.005, 3, false))
	_material.set_shader_parameter("water_level", 560.0)
	_material.set_shader_parameter("rock_height", rock_height)
	_material.set_shader_parameter("snow_height", snow_height)

	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	add_child(_chunk_root)
	_build_airfield()
	_build_water()
	_build_collision_body()

	# Hold the aircraft still until the terrain around the field has loaded.
	_aircraft.freeze = true
	_aircraft.origin_offset = origin_offset
	_update_spawns()
	_aircraft.transform = _aircraft.air_spawn if _aircraft.start_in_air else _aircraft.runway_spawn

	# Far terrain first (a handful of coarse tiles), then the detail around the field.
	var r := view_distance
	dem.request_rect(dem.coarse_zoom, -r, -r, r, r)
	dem.request_rect(dem.fine_zoom, -4000, -4000, 4000, 4000)

	_camera.far = view_distance * 1.6
	var env_node := get_node_or_null(^"../WorldEnvironment") as WorldEnvironment
	if env_node:
		env_node.environment.fog_density = 0.00004


# ---------------------------------------------------------------- airfield, water, spawns

func _build_airfield() -> void:
	_airfield = Airfield.new()
	_airfield.name = "Airfield"
	_airfield.runway_length = runway_length
	_airfield.runway_width = runway_width
	_airfield.heading_deg = runway_heading
	_airfield.noise_seed = noise_seed
	_airfield.position = Vector3(0, field_elevation, 0)
	_airfield.rotation.y = -deg_to_rad(runway_heading)
	add_child(_airfield)
	# A solid slab under the whole field, so the runway never depends on streamed collision.
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(300, 20, runway_length + 600.0)
	cs.shape = box
	cs.position = Vector3(0, -10, 0)
	body.add_child(cs)
	_airfield.add_child(body)

	var t := _airfield.transform
	_runway_spawn_abs = t * Transform3D(Basis.IDENTITY, Vector3(0, 1.2, runway_length * 0.5 - 40.0))
	# Air start: 600 m above the field, heading up the runway towards Lake Brienz.
	_air_spawn_abs = t * Transform3D(Basis.IDENTITY, Vector3(0, 600, 400))


func _update_spawns() -> void:
	var shift := Transform3D(Basis.IDENTITY, -origin_offset)
	_aircraft.runway_spawn = shift * _runway_spawn_abs
	_aircraft.air_spawn = shift * _air_spawn_abs


func _build_water() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/water.gdshader")
	mat.set_shader_parameter("ripples", Scenery.noise_texture(0.03, 3, true))
	mat.set_shader_parameter("water_color", Color(0.06, 0.2, 0.22))  # glacial blue-green
	for lake in _lake_rects:
		var rect: Rect2 = lake[1]
		var plane := PlaneMesh.new()
		plane.size = rect.size
		plane.material = mat
		var mi := MeshInstance3D.new()
		mi.mesh = plane
		mi.position = Vector3(rect.get_center().x, lake[0] + 0.4, rect.get_center().y)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)


func _build_collision_body() -> void:
	var body := StaticBody3D.new()
	body.name = "TerrainCollision"
	_collision = CollisionShape3D.new()
	_collision.shape = HeightMapShape3D.new()
	_collision.scale = Vector3.ONE * 16.0
	body.add_child(_collision)
	add_child(body)


# ---------------------------------------------------------------- main loop

func _physics_process(_delta: float) -> void:
	# Floating origin: keep the aircraft within 2 km of the world origin.
	var p := _aircraft.global_position
	if Vector2(p.x, p.z).length() > 2000.0:
		var s := Vector3(p.x, 0, p.z)
		origin_offset += s
		position = -origin_offset
		_aircraft.global_position -= s
		_aircraft.origin_offset = origin_offset
		_aircraft.reset_physics_interpolation()
		_camera.global_position -= s
		_update_spawns()


func _process(delta: float) -> void:
	if not _ready_to_fly:
		_check_ready(delta)
	_timer -= delta
	if _timer <= 0.0:
		_timer = 0.2
		_prune_tasks()
		_update_chunks()
		_update_scenery()
		_update_collision()


func _check_ready(delta: float) -> void:
	var waited := (Time.get_ticks_msec() - _start_ms) / 1000.0
	var data_ok := dem.rect_ready(dem.fine_zoom, -3000, -3000, 3000, 3000) \
		and dem.rect_ready(dem.coarse_zoom, -view_distance, -view_distance, view_distance, view_distance)
	var near_built := _chunks.size() > 30 and _collision_complete
	if (data_ok and near_built) or waited > 40.0:
		_ready_to_fly = true
		_aircraft.freeze = false
		_aircraft._pending_reset = 1 if _aircraft.start_in_air else 0
		if dem.failures > 0 and dem.pending() == 0 and _chunks.is_empty():
			_aircraft.notice.emit("Couldn't download elevation data")
		return
	_notice_timer -= delta
	if _notice_timer <= 0.0:
		_notice_timer = 2.0
		_aircraft.notice.emit("Loading Swiss Alps terrain… %d tiles to go" % dem.pending())


func _exit_tree() -> void:
	# Worker tasks reference this node; let them finish before it goes away.
	for id in _task_ids:
		WorkerThreadPool.wait_for_task_completion(id)
	_task_ids.clear()


func _prune_tasks() -> void:
	_task_ids = _task_ids.filter(func(id: int) -> bool:
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			return false
		return true)


func _camera_abs() -> Vector3:
	return _camera.global_position + origin_offset


# ---------------------------------------------------------------- chunks (quadtree LOD)

func _update_chunks() -> void:
	var cam := _camera_abs()
	var desired := {}
	var r := view_distance
	var i0 := floori((cam.x - r) / root_size)
	var i1 := floori((cam.x + r) / root_size)
	var j0 := floori((cam.z - r) / root_size)
	var j1 := floori((cam.z + r) / root_size)
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			var x0 := i * root_size
			var z0 := j * root_size
			if _rect_distance(cam, x0, z0, root_size) < r:
				_split(x0, z0, root_size, cam, desired)
	# Keep coarse data coming for wherever the camera goes.
	dem.request_rect(dem.coarse_zoom, cam.x - r, cam.z - r, cam.x + r, cam.z + r)

	# Build what's missing, nearest first.
	var missing := []
	for key in desired:
		if not _chunks.has(key) and not _building.has(key):
			missing.append(key)
	_missing = missing.size()
	missing.sort_custom(func(a, b) -> bool:
		return _rect_distance(cam, desired[a][0], desired[a][1], desired[a][2]) \
			< _rect_distance(cam, desired[b][0], desired[b][1], desired[b][2]))
	for key in missing:
		if _tasks >= max_tasks:
			break
		var d: Array = desired[key]
		if d[2] <= 2048.0:
			dem.request_rect(dem.fine_zoom, d[0], d[1], d[0] + d[2], d[1] + d[2])
		_start_chunk(key, d[0], d[1], d[2])

	# Remove chunks that are no longer wanted once their replacements are in place.
	for key in _chunks.keys():
		if desired.has(key):
			continue
		var c: Dictionary = _chunks[key]
		var covered := true
		for dk in desired:
			var d: Array = desired[dk]
			if _overlaps(c.x, c.z, c.size, d[0], d[1], d[2]) and not _chunks.has(dk):
				covered = false
				break
		if covered:
			c.node.queue_free()
			_chunks.erase(key)


func _split(x0: float, z0: float, size: float, cam: Vector3, out: Dictionary) -> void:
	if size > min_size and _rect_distance(cam, x0, z0, size) < size * lod_factor:
		var h := size * 0.5
		_split(x0, z0, h, cam, out)
		_split(x0 + h, z0, h, cam, out)
		_split(x0, z0 + h, h, cam, out)
		_split(x0 + h, z0 + h, h, cam, out)
	else:
		out["%d:%d:%d" % [size, x0, z0]] = [x0, z0, size]


func _rect_distance(p: Vector3, x0: float, z0: float, size: float) -> float:
	var dx := maxf(maxf(x0 - p.x, p.x - (x0 + size)), 0.0)
	var dz := maxf(maxf(z0 - p.z, p.z - (z0 + size)), 0.0)
	# Height above the terrain counts too, so detail drops off when flying high.
	var dy := maxf(p.y - field_elevation - 1500.0, 0.0)
	return sqrt(dx * dx + dz * dz + dy * dy)


func _overlaps(ax: float, az: float, asz: float, bx: float, bz: float, bsz: float) -> bool:
	return ax < bx + bsz and bx < ax + asz and az < bz + bsz and bz < az + asz


func _start_chunk(key: String, x0: float, z0: float, size: float) -> void:
	var step := size / chunk_cells
	var sampler := _sampler(x0 - step, z0 - step, x0 + size + step, z0 + size + step, size <= 2048.0)
	_building[key] = true
	_tasks += 1
	_task_ids.append(WorkerThreadPool.add_task(func() -> void:
		var arrays := _chunk_arrays(x0, z0, size, sampler)
		_chunk_done.call_deferred(key, x0, z0, size, arrays, sampler.view.fine_complete or not sampler.view.use_fine)))


func _chunk_done(key: String, x0: float, z0: float, size: float, arrays: Array, complete: bool) -> void:
	_tasks -= 1
	_building.erase(key)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _material)
	var mi: MeshInstance3D
	if _chunks.has(key):
		mi = _chunks[key].node  # a rebuild with better data: swap the mesh in place
	else:
		mi = MeshInstance3D.new()
		mi.position = Vector3(x0, 0, z0)
		_chunk_root.add_child(mi)
	mi.mesh = mesh
	_chunks[key] = {node = mi, x = x0, z = z0, size = size, complete = complete}


## Builds one chunk's mesh arrays. Runs on a worker thread: touches no nodes.
func _chunk_arrays(x0: float, z0: float, size: float, s: Sampler) -> Array:
	var n := chunk_cells + 1
	var m := n + 2  # one extra sample around the edge, for normals
	var step := size / chunk_cells
	var hs := PackedFloat32Array()
	hs.resize(m * m)
	for j in m:
		for i in m:
			hs[j * m + i] = s.height(x0 + (i - 1) * step, z0 + (j - 1) * step)

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var tangents := PackedFloat32Array()
	for j in n:
		for i in n:
			var k := (j + 1) * m + (i + 1)
			var h := hs[k]
			var nrm := Vector3(hs[k - 1] - hs[k + 1], 2.0 * step, hs[k - m] - hs[k + m]).normalized()
			verts.append(Vector3(i * step, h, j * step))
			normals.append(nrm)
			colors.append(s.masks(x0 + i * step, z0 + j * step, h, nrm))
			var t := (Vector3.RIGHT - nrm * nrm.x).normalized()
			tangents.append_array(PackedFloat32Array([t.x, t.y, t.z, 1.0]))

	var idx := PackedInt32Array()
	for j in n - 1:
		for i in n - 1:
			var a := j * n + i
			var b := a + 1
			var c := a + n
			var d := c + 1
			idx.append_array(PackedInt32Array([a, b, c, b, d, c]))

	# Skirts: a strip hanging down from each edge hides cracks against coarser neighbours.
	var depth := step * 2.0 + 15.0
	var edges := [
		[range(0, n), Vector3.FORWARD],                       # north edge (j = 0), faces -Z
		[range((n - 1) * n, n * n), Vector3.BACK],            # south edge, faces +Z
		[range(0, n * n, n), Vector3.LEFT],                   # west edge, faces -X
		[range(n - 1, n * n, n), Vector3.RIGHT],              # east edge, faces +X
	]
	for e in edges:
		var seq: Array = e[0]
		var outward: Vector3 = e[1]
		var base := verts.size()
		for v in seq:
			verts.append(verts[v] - Vector3(0, depth, 0))
			normals.append(normals[v])
			colors.append(colors[v])
			tangents.append_array(PackedFloat32Array([tangents[v * 4], tangents[v * 4 + 1], tangents[v * 4 + 2], 1.0]))
		for t in seq.size() - 1:
			_tri(idx, verts, seq[t], base + t, seq[t + 1], outward)
			_tri(idx, verts, seq[t + 1], base + t, base + t + 1, outward)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = idx
	return arrays


## Adds a triangle facing `outward` (Godot's front faces wind clockwise).
func _tri(idx: PackedInt32Array, verts: PackedVector3Array, a: int, b: int, c: int, outward: Vector3) -> void:
	if (verts[b] - verts[a]).cross(verts[c] - verts[a]).dot(outward) > 0.0:
		idx.append_array(PackedInt32Array([a, c, b]))
	else:
		idx.append_array(PackedInt32Array([a, b, c]))


func _on_tile_loaded(key: Vector3i) -> void:
	# Rebuild chunks that were made before this tile's data arrived.
	var rect := dem.tile_rect(key)
	for ck in _chunks:
		var c: Dictionary = _chunks[ck]
		if not c.complete and not _building.has(ck) \
				and rect.intersects(Rect2(c.x, c.z, c.size, c.size)):
			c.complete = true  # don't queue twice; the rebuild sets the real value
			_rebuild_later.append([ck, c.x, c.z, c.size])
	_collision_complete = _collision_complete and not rect.intersects(
		Rect2(_collision_center - Vector2(1024, 1024), Vector2(2048, 2048)))
	if not _collision_complete:
		_collision_center = Vector2(INF, INF)  # forces a rebuild with the new data


func _flush_rebuilds() -> void:
	while not _rebuild_later.is_empty() and _tasks < max_tasks:
		var r: Array = _rebuild_later.pop_front()
		if _chunks.has(r[0]):
			_start_chunk(r[0], r[1], r[2], r[3])


# ---------------------------------------------------------------- collision

func _update_collision() -> void:
	_flush_rebuilds()
	if _collision_busy:
		return
	var p := _aircraft.global_position + origin_offset
	var c := Vector2(snappedf(p.x, 256.0), snappedf(p.z, 256.0))
	if c == _collision_center:
		return
	_collision_busy = true
	dem.request_rect(dem.fine_zoom, c.x - 1100, c.y - 1100, c.x + 1100, c.y + 1100)
	var sampler := _sampler(c.x - 1100, c.y - 1100, c.x + 1100, c.y + 1100, true)
	_task_ids.append(WorkerThreadPool.add_task(func() -> void:
		var w := 129
		var data := PackedFloat32Array()
		data.resize(w * w)
		for j in w:
			for i in w:
				data[j * w + i] = sampler.height(c.x + (i - 64) * 16.0, c.y + (j - 64) * 16.0) / 16.0
		_collision_done.call_deferred(c, data, sampler.view.fine_complete)))


func _collision_done(c: Vector2, data: PackedFloat32Array, complete: bool) -> void:
	_collision_busy = false
	var shape := HeightMapShape3D.new()
	shape.map_width = 129
	shape.map_depth = 129
	shape.map_data = data
	_collision.shape = shape
	_collision.position = Vector3(c.x, 0, c.y)
	_collision_center = c if complete else Vector2(INF, INF)
	_collision_complete = complete


# ---------------------------------------------------------------- trees and houses

func _update_scenery() -> void:
	var cam := _camera_abs()
	var ci := floori(cam.x / scenery_cell)
	var cj := floori(cam.z / scenery_cell)
	var reach := ceili(scenery_radius / scenery_cell)
	for j in range(cj - reach, cj + reach + 1):
		for i in range(ci - reach, ci + reach + 1):
			var cell := Vector2i(i, j)
			var x0 := i * scenery_cell
			var z0 := j * scenery_cell
			var d := _rect_distance(cam, x0, z0, scenery_cell)
			if d > scenery_radius or _scenery.has(cell) or _tasks >= max_tasks:
				continue
			dem.request_rect(dem.fine_zoom, x0, z0, x0 + scenery_cell, z0 + scenery_cell)
			if not dem.rect_ready(dem.fine_zoom, x0, z0, x0 + scenery_cell, z0 + scenery_cell):
				continue
			_start_scenery(cell, x0, z0)
	# Drop cells that are well out of range.
	for cell in _scenery.keys():
		var x0: float = cell.x * scenery_cell
		var z0: float = cell.y * scenery_cell
		if _rect_distance(cam, x0, z0, scenery_cell) > scenery_radius + scenery_cell and _scenery[cell] != null:
			_scenery[cell].queue_free()
			_scenery.erase(cell)


func _start_scenery(cell: Vector2i, x0: float, z0: float) -> void:
	_scenery[cell] = null
	_tasks += 1
	var sampler := _sampler(x0 - 16, z0 - 16, x0 + scenery_cell + 16, z0 + scenery_cell + 16, true)
	var attempts := tree_attempts_per_cell
	var size := scenery_cell
	var seed := hash(cell) ^ noise_seed
	_task_ids.append(WorkerThreadPool.add_task(func() -> void:
		var data := _scenery_data(x0, z0, size, attempts, seed, sampler)
		_scenery_done.call_deferred(cell, x0, z0, data)))


func _scenery_done(cell: Vector2i, x0: float, z0: float, data: Dictionary) -> void:
	_tasks -= 1
	if not _scenery.has(cell):
		return  # dropped while building
	var root := Node3D.new()
	root.position = Vector3(x0, 0, z0)
	var specs := [
		["conifers", Scenery.conifer_mesh()],
		["broadleaf", Scenery.broadleaf_mesh()],
		["houses_red", Scenery.house_mesh(Color(0.55, 0.2, 0.13), Vector3(8, 5, 11))],
		["houses_grey", Scenery.house_mesh(Color(0.3, 0.31, 0.33), Vector3(8, 5, 11))],
		["barns", Scenery.house_mesh(Color(0.35, 0.36, 0.37), Vector3(12, 6, 20))],
	]
	for spec in specs:
		var xf: Array[Transform3D] = data[spec[0]][0]
		var cols: Array[Color] = data[spec[0]][1]
		if not xf.is_empty():
			root.add_child(Scenery.multimesh(spec[0], spec[1], xf, cols))
	add_child(root)
	_scenery[cell] = root


## Scatters trees, farmsteads and villages over one cell. Runs on a worker thread.
func _scenery_data(x0: float, z0: float, size: float, attempts: int, seed: int, s: Sampler) -> Dictionary:
	var out := {}
	for k in ["conifers", "broadleaf", "houses_red", "houses_grey", "barns"]:
		var xf: Array[Transform3D] = []
		var cols: Array[Color] = []
		out[k] = [xf, cols]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed

	var place := func(kind: String, x: float, z: float, yaw: float, scale: Vector3, col: Color) -> void:
		var h := s.height(x, z)
		var b := Basis(Vector3.UP, yaw).scaled(scale)
		out[kind][0].append(Transform3D(b, Vector3(x - x0, h - 0.3, z - z0)))
		out[kind][1].append(col)

	for a in attempts:
		var x := x0 + rng.randf() * size
		var z := z0 + rng.randf() * size
		if s.in_corridor(x, z):
			continue
		var h := s.height(x, z)
		var nrm := s.normal(x, z)
		var forest := 1.0 - s.masks(x, z, h, nrm).a
		if rng.randf() > forest * 0.95 or nrm.y < 0.6:
			continue
		var sc := rng.randf_range(0.7, 1.4)
		var tint := rng.randf_range(0.8, 1.15)
		if rng.randf() < 0.1 + 0.85 * smoothstep(700.0, 1500.0, h):
			place.call("conifers", x, z, rng.randf() * TAU, Vector3(sc, sc * rng.randf_range(0.9, 1.4), sc), Color(tint, tint, tint))
		else:
			var autumn := rng.randf() < 0.06
			place.call("broadleaf", x, z, rng.randf() * TAU, Vector3(sc, sc * rng.randf_range(0.85, 1.2), sc),
				Color(2.6, 1.2, 0.4) * tint if autumn else Color(tint, tint * rng.randf_range(0.95, 1.1), tint * 0.9))

	var tints := [Color(1, 1, 1), Color(1, 0.95, 0.85), Color(0.95, 0.9, 0.78), Color(0.85, 0.85, 0.85)]
	var house := func(x: float, z: float, yaw: float) -> void:
		var kind := "houses_red" if rng.randf() < 0.5 else "houses_grey"
		place.call(kind, x, z, yaw, Vector3.ONE, tints[rng.randi() % tints.size()])

	# Farmsteads on open farmland.
	for a in 24:
		var x := x0 + rng.randf() * size
		var z := z0 + rng.randf() * size
		var h := s.height(x, z)
		if s.in_corridor(x, z) or s.masks(x, z, h, s.normal(x, z)).r < 0.85 or rng.randf() > 0.35:
			continue
		var yaw := rng.randf() * TAU
		house.call(x, z, yaw)
		var side := Vector3(cos(yaw), 0, -sin(yaw)) * 18.0
		place.call("barns", x + side.x, z + side.z, yaw + PI / 2.0, Vector3.ONE,
			Color(0.62, 0.2, 0.14) if rng.randf() < 0.5 else Color(0.55, 0.55, 0.52))

	# A village where the valley floor is wide and flat.
	var cx := x0 + size * 0.5 + rng.randf_range(-200.0, 200.0)
	var cz := z0 + size * 0.5 + rng.randf_range(-200.0, 200.0)
	var ch := s.height(cx, cz)
	var village := s.macro.get_noise_2d(cx * 3.0, cz * 3.0) > 0.0 and ch < 1300.0 \
		and s.normal(cx, cz).y > 0.97 and not s.in_corridor(cx, cz) and s.masks(cx, cz, ch, Vector3.UP).g < 0.1
	if village:
		var yaw := rng.randf() * TAU
		var along := Vector3(sin(yaw), 0, cos(yaw))
		var across := Vector3(cos(yaw), 0, -sin(yaw))
		for street in [[along, across], [across, along]]:
			for st in range(-9, 10):
				for side in [-1.0, 1.0]:
					if rng.randf() < 0.2 or st == 0:
						continue
					var p: Vector3 = Vector3(cx, 0, cz) + street[0] * (st * 22.0 + rng.randf_range(-3.0, 3.0)) \
						+ street[1] * side * rng.randf_range(14.0, 18.0)
					if s.in_corridor(p.x, p.z) or s.normal(p.x, p.z).y < 0.95:
						continue
					var ph := s.height(p.x, p.z)
					if s.masks(p.x, p.z, ph, Vector3.UP).g > 0.1:
						continue  # not in the lake
					house.call(p.x, p.z, atan2(street[1].x, street[1].z) + (0.0 if side < 0.0 else PI))
	return out


# ---------------------------------------------------------------- sampling

func _sampler(x0: float, z0: float, x1: float, z1: float, fine: bool) -> Sampler:
	var s := Sampler.new(noise_seed)
	s.view = dem.view(x0, z0, x1, z1, fine)
	s.field_elevation = field_elevation
	s.cos_h = cos(deg_to_rad(runway_heading))
	s.sin_h = sin(deg_to_rad(runway_heading))
	s.runway_length = runway_length
	s.lakes = _lake_rects
	return s


## Terrain height and ground masks at a point: DEM data plus the airfield and lakes.
## Each worker task gets its own Sampler, so nothing is shared between threads.
class Sampler:
	var view: Dem.View
	var field_elevation := 0.0
	var cos_h := 1.0
	var sin_h := 0.0
	var runway_length := 1200.0
	var lakes := []
	var macro := FastNoiseLite.new()
	var forest := FastNoiseLite.new()

	func _init(seed: int) -> void:
		macro.seed = seed + 2
		macro.frequency = 0.0004
		macro.fractal_octaves = 2
		forest.seed = seed + 9
		forest.frequency = 0.0012
		forest.fractal_octaves = 3

	## Position in the runway's frame: x across, y along (+ towards the take-off end).
	func runway_local(x: float, z: float) -> Vector2:
		return Vector2(x * cos_h + z * sin_h, -x * sin_h + z * cos_h)

	func airfield_distance(x: float, z: float, margin_x: float, margin_z: float) -> float:
		var l := runway_local(x, z)
		var dx := maxf(absf(l.x) - margin_x, 0.0)
		var dz := maxf(absf(l.y) - runway_length * 0.5 - margin_z, 0.0)
		return sqrt(dx * dx + dz * dz)

	## Approach and departure paths: no trees or houses here.
	func in_corridor(x: float, z: float) -> bool:
		var l := runway_local(x, z)
		return absf(l.x) < 120.0 + maxf(absf(l.y) - runway_length * 0.5, 0.0) * 0.15 \
			and absf(l.y) < runway_length * 0.5 + 1500.0

	func height(x: float, z: float) -> float:
		var h := view.sample(x, z)
		if is_nan(h):
			h = field_elevation
		for lake in lakes:
			var rect: Rect2 = lake[1]
			if rect.has_point(Vector2(x, z)):
				var lv: float = lake[0]
				# The lake surface in the data is flat but noisy; carve a bed under the water.
				h = lerpf(h, lv - 4.0, smoothstep(lv + 2.5, lv + 0.6, h))
		return lerpf(field_elevation, h, smoothstep(0.0, 500.0, airfield_distance(x, z, 120.0, 300.0)))

	func normal(x: float, z: float) -> Vector3:
		var e := 8.0
		return Vector3(height(x - e, z) - height(x + e, z), 2.0 * e, height(x, z - e) - height(x, z + e)).normalized()

	## r = farmland, g = shore, b = airfield lawn, a = 1 − forest.
	func masks(x: float, z: float, h: float, n: Vector3) -> Color:
		var af := airfield_distance(x, z, 60.0, 80.0)
		var shore := 0.0
		for lake in lakes:
			if (lake[1] as Rect2).has_point(Vector2(x, z)):
				shore = maxf(shore, smoothstep(lake[0] + 2.0, lake[0] + 0.3, h))
		var farm := smoothstep(0.975, 0.992, n.y) * smoothstep(1150.0, 950.0, h) \
			* smoothstep(-0.25, -0.05, macro.get_noise_2d(x * 2.0 + 900.0, z * 2.0)) \
			* smoothstep(220.0, 380.0, af) * (1.0 - shore)
		var fn := forest.get_noise_2d(x, z)
		var slope_forest := smoothstep(0.55, 0.7, n.y) * smoothstep(0.995, 0.965, n.y) * smoothstep(-0.35, -0.1, fn)
		var flat_forest := smoothstep(0.25, 0.4, fn)
		var f := maxf(slope_forest, flat_forest) * smoothstep(1950.0, 1750.0, h) \
			* (1.0 - farm) * (1.0 - shore) * smoothstep(250.0, 400.0, af)
		var lawn := smoothstep(140.0, 60.0, af)
		return Color(farm, shore, lawn, 1.0 - f)
