extends Node3D
## Streams real-world terrain around the aircraft, at whichever location is chosen
## (see Locations and data/locations/). The exports below are the Bernese Oberland
## defaults; a location's location.json overrides them at start-up.
##  - alps: Interlaken (LSMI), Meiringen, Bern, Saanen, Reichenbach, the lakes, the Jungfrau.
##  - usvi: St. Thomas (TIST) and the islands around, with seaplane bases in the harbours.
##
## How it works:
##  - Elevation comes from Dem (public AWS terrain tiles, cached on disk).
##  - Terrain is a quadtree of chunks: big and coarse far away, 16 m spacing close in.
##    Chunks have skirts to hide cracks between levels of detail, and are rebuilt
##    when better data arrives. All meshing runs on worker threads.
##  - Collision is a 2 km heightmap patch that follows the aircraft, plus a fixed slab
##    under the airfield so the runway is always solid.
##  - Land cover (forests, fields, towns, rivers, rock, glaciers), roads and railways come
##    from OpenStreetMap, baked into each location's osm/ folder by tools/osm_bake.py (see LandCover).
##    Outside that area, land cover falls back to a procedural guess.
##  - Aerial photos, where the location has a source, are the ground texture (Imagery).
##  - Trees, real buildings (OpenStreetMap footprints, see Buildings) and road surfaces are
##    built in 1 km cells near the aircraft. Further out, forests and towns are painted into
##    the ground shader (and the photos show them).
##  - Seaplane bases: water lanes marked with buoys (airports of kind "water").
##  - Coasts and islands: an ocean surface at sea level, with the coastline taken from
##    the OSM land/sea mask (the elevation data alone is too coarse at the shore).
##    The sea surface is solid: touch it and you've ditched.
##  - Floating origin: when the aircraft gets 2 km from the origin, the whole world
##    shifts back, so 32-bit float precision never becomes a problem.
## World (Godot) position = absolute position − origin_offset. Heights are never shifted,
## so y stays metres above sea level (and the ISA atmosphere is correct).

@export_group("Location")
@export var origin_lat := 46.6766
@export var origin_lon := 7.8791
## Airports: [name, ICAO, latitude, longitude, elevation m, runway true heading (from the
## +Z end), runway length m, runway width m, runway numbers, kind]. The first is home:
## where you start. Kind "water" is a seaplane base: a water lane marked with buoys.
@export var airport_list: Array = [
	["Interlaken", "LSMI", 46.6766, 7.8791, 571.0, 58.0, 1200.0, 30.0],
	["Meiringen", "LSMM", 46.74234, 8.10891, 577.0, 96.6, 2000.0, 40.0],
]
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
@export var max_tasks := 8
@export var scenery_radius := 4000.0
@export var scenery_cell := 1024.0
@export var tree_attempts_per_cell := 1600

@export var sea := false

@export_group("Look")
@export var rock_height := 2000.0
@export var snow_height := 2750.0
@export var noise_seed := 1337
@export var trees := "alpine"      # or "tropical"
@export var houses := "alpine"     # or "caribbean", "american"
@export var water_color := Color(0.06, 0.2, 0.22)  # glacial blue-green
@export var shore_color := Color(0.44, 0.40, 0.29)
@export var map_heights := [800.0, 1900.0, 2900.0]
@export var bare_forest := 0.0     # tree cover on land OSM leaves blank
@export var boats := false         # sailboats in the bays and offshore
## Landmarks built in full detail wherever you are: [kind, name, lat, lon, facing °].
## Kinds: "beach_bar" (see CoastScenery.beach_bar).
@export var landmarks: Array = []
var prevailing_wind := 340.0
@export_range(0.0, 1.0) var dryness := 0.0  # sunburnt grass

@export_group("Nodes")
@export var aircraft_path: NodePath = ^"../Aircraft"
@export var camera_path: NodePath = ^"../Camera"

var origin_offset := Vector3.ZERO
var dem: Dem
var land_cover := LandCover.new()
var field_elevation := 0.0  # home airport
var location_name := "Swiss Alps"

var _aircraft: Aircraft
var _camera: Camera3D
var _material: ShaderMaterial
var _chunk_root: Node3D
var _chunks := {}       # key -> {node, x, z, size, complete}
var _building := {}     # key -> true while a task is running
var _scenery := {}      # Vector2i -> Node3D (or null while building)
var _tasks := 0
var _lake_rects := []   # [level, Rect2]
var _airports: Array[Airport] = []
var _air_spawn_abs: Transform3D
var _road_material: ShaderMaterial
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
var _ocean: MeshInstance3D
var _keepout := []            # [Vector2 centre, radius]: no trees or houses (landmarks)
var _boat_keepout := []       # [Vector2 centre, radius]: no sailboats (cruise ships, piers)
var _landmarks_pending := []  # [kind, name, Vector2 local, facing °] waiting for their ground
var _sea_body: StaticBody3D
var imagery: Imagery
var _imagery_spec := {}
var _location_id := "alps"


## True when everything wanted around the camera is built.
func is_settled() -> bool:
	return _ready_to_fly and _missing == 0 and _tasks == 0 and _rebuild_later.is_empty() and dem.pending() == 0


func _ready() -> void:
	add_to_group("world")
	add_to_group("night_aware")
	_aircraft = get_node(aircraft_path)
	_camera = get_node(camera_path)
	_start_ms = Time.get_ticks_msec()
	_apply_location()

	dem = Dem.new()
	dem.name = "Dem"
	add_child(dem)
	dem.setup(origin_lat, origin_lon)
	dem.tile_loaded.connect(_on_tile_loaded)
	var t0 := Time.get_ticks_msec()
	var osm_dir := "res://data/locations/alps/osm"
	var locs := get_node_or_null(^"/root/Locations")
	if locs and not locs.id.is_empty():
		osm_dir = locs.osm_dir()
	land_cover.bare_forest = bare_forest
	if land_cover.load_data(origin_lat, origin_lon, osm_dir):
		print("OpenStreetMap land cover: %d x %d px, %d roads and railways (%d ms)" % [
			land_cover.w, land_cover.h, land_cover.lines.size(), Time.get_ticks_msec() - t0])
	else:
		print("No baked OpenStreetMap data in %s; using procedural land cover" % osm_dir)
	for lm in landmarks:
		var lp := dem.latlon_to_local(lm[2], lm[3])
		_landmarks_pending.append([lm[0], lm[1], lp, float(lm[4]), lm])
		if lm[0] == "beach_bar":
			_keepout.append([lp, 45.0])
			if land_cover.loaded:
				land_cover.places.append([lm[1], lp, 2])  # labelled on the map
		else:
			_boat_keepout.append([lp, 200.0 if lm[0] == "cruise_ship" else float(lm[5]) * 0.5 + 40.0])
	for lake in lakes:
		var a := dem.latlon_to_local(lake[2], lake[3])  # north-west corner (lat max → smaller z)
		var b := dem.latlon_to_local(lake[1], lake[4])
		_lake_rects.append([float(lake[0]), Rect2(a, b - a).abs()])

	_material = ShaderMaterial.new()
	_material.shader = preload("res://shaders/terrain.gdshader")
	_material.set_shader_parameter("detail", Scenery.noise_texture(0.008, 5, false))
	_material.set_shader_parameter("detail_normal", Scenery.noise_texture(0.012, 4, true))
	_material.set_shader_parameter("macro", Scenery.noise_texture(0.005, 3, false))
	_material.set_shader_parameter("water_level", 0.0 if sea else (lakes[0][0] if not lakes.is_empty() else -100.0))
	_material.set_shader_parameter("shore_color", shore_color)
	_material.set_shader_parameter("dryness", dryness)
	_material.set_shader_parameter("rock_height", rock_height)
	_material.set_shader_parameter("snow_height", snow_height)
	_material.set_shader_parameter("use_cover", true)
	if not _imagery_spec.is_empty():
		imagery = Imagery.new()
		imagery.name = "Imagery"
		add_child(imagery)
		imagery.setup(_imagery_spec, dem, _material, _location_id)
	_road_material = ShaderMaterial.new()
	_road_material.shader = preload("res://shaders/road.gdshader")
	_road_material.set_shader_parameter("grain", Scenery.noise_texture(0.05, 3, false))

	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	add_child(_chunk_root)
	_build_airports()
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

func _build_airports() -> void:
	for spec in airport_list:
		var ap := Airport.new()
		ap.name = spec[0]
		ap.icao = spec[1]
		ap.center = dem.latlon_to_local(spec[2], spec[3])
		ap.elevation = spec[4]
		ap.heading = spec[5]
		ap.length = spec[6]
		ap.width = spec[7]
		ap.water = spec.size() > 9 and spec[9] == "water"
		ap.runways = spec[8] if spec.size() > 8 else ""
		ap.cos_h = cos(deg_to_rad(ap.heading))
		ap.sin_h = sin(deg_to_rad(ap.heading))
		_airports.append(ap)
		if ap.water:
			ap.transform = Transform3D(Basis(Vector3.UP, -deg_to_rad(ap.heading)), Vector3(ap.center.x, ap.elevation, ap.center.y))
			_build_water_lane(ap)
			continue

		var field := Airfield.new()
		field.name = ap.name.validate_node_name()
		field.runway_length = ap.length
		field.runway_width = ap.width
		field.heading_deg = ap.heading
		field.noise_seed = noise_seed + _airports.size()
		field.position = Vector3(ap.center.x, ap.elevation, ap.center.y)
		field.rotation.y = -deg_to_rad(ap.heading)
		add_child(field)
		ap.transform = field.transform
		# A solid slab under the whole field, so the runway never depends on streamed collision.
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(300, 20, ap.length + 600.0)
		cs.shape = box
		cs.position = Vector3(0, -10, 0)
		body.add_child(cs)
		field.add_child(body)
	field_elevation = _airports[0].elevation
	# Air start: 600 m above home, heading along the runway.
	_air_spawn_abs = _airports[0].transform * Transform3D(Basis.IDENTITY, Vector3(0, 600, 400))


## A seaplane base: buoys marking the corners and edges of the water lane.
func _build_water_lane(ap: Airport) -> void:
	var root := Node3D.new()
	root.name = ap.name.validate_node_name()
	root.transform = ap.transform
	add_child(root)
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 0.8
	mesh.radial_segments = 10
	mesh.rings = 5
	var xf: Array[Transform3D] = []
	var cols: Array[Color] = []
	var n := maxi(int(ap.length / 250.0), 2)
	for k in n + 1:
		var z := -ap.length * 0.5 + ap.length * k / n
		for x in [-ap.width * 0.5, ap.width * 0.5]:
			xf.append(Transform3D(Basis.IDENTITY, Vector3(x, 0.1, z)))
			cols.append(Color(1.0, 0.55, 0.05) if k == 0 or k == n else Color(1.0, 0.85, 0.1))
	var mm := Scenery.multimesh("Buoys", mesh, xf, cols)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/boat.gdshader")
	mat.set_shader_parameter("use_instance_color", true)
	mat.set_shader_parameter("motion", 0.6)
	mesh.material = mat
	root.add_child(mm)


## Water surface height under a point (local metres): sea level over the sea, the lake
## level over a lake, NAN on land. For seaplane floats.
func water_level(x: float, z: float) -> float:
	var h := terrain_height(x, z)
	for lake in _lake_rects:
		if (lake[1] as Rect2).has_point(Vector2(x, z)) and h < float(lake[0]) - 0.05:
			return lake[0]
	if sea and h < -0.05:
		return 0.0
	return NAN


## Dusk and night (from TimeOfDay): lights come on in some of the buildings' windows.
var _night := 0.0

func set_night(amount: float) -> void:
	_night = amount
	Buildings.set_night(amount)
	CoastScenery.set_night(amount)


## Airports for the map and the autopilot. pos is in local metres (add origin_offset to
## a world position to compare).
func airports() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for ap in _airports:
		out.append({name = ap.name, icao = ap.icao, pos = ap.center, elevation = ap.elevation,
			heading = ap.heading, length = ap.length, width = ap.width, water = ap.water,
			runways = ap.runways})
	return out


func _update_spawns() -> void:
	# R puts you on the runway of the nearest airport (or seaplane base, on floats).
	var p := _aircraft.global_position + origin_offset
	var best: Airport = null
	if not _ready_to_fly or _aircraft._pending_reset >= 0:
		# Not placed yet: start at home (the aircraft is still wherever it was put before it
		# knew its type).
		p = Vector3(_airports[0].center.x, 0.0, _airports[0].center.y)
	for ap in _airports:
		if ap.water and not _aircraft.floats:
			continue
		if best == null or Vector2(p.x, p.z).distance_to(ap.center) < Vector2(p.x, p.z).distance_to(best.center):
			best = ap
	if best == null:
		best = _airports[0]
	var on_water := best.water and _aircraft.floats
	_aircraft.spawn_on_water = on_water
	var runway := best.transform * Transform3D(Basis.IDENTITY,
		Vector3(0, _aircraft.spawn_height(on_water), best.length * 0.5 - 40.0))
	var shift := Transform3D(Basis.IDENTITY, -origin_offset)
	_aircraft.runway_spawn = shift * runway
	_aircraft.air_spawn = shift * _air_spawn_abs


func _build_water() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/water.gdshader")
	mat.set_shader_parameter("ripples", Scenery.noise_texture(0.03, 3, true))
	mat.set_shader_parameter("water_color", water_color)
	if sea:
		_build_ocean(mat.get_shader_parameter("ripples"))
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


## The sea: one big plane at sea level that follows the camera, shaded by how deep the
## water under it is (turquoise over sand, dark blue offshore). Plus a solid slab with
## its top at sea level that follows the aircraft, so ditching stops you at the surface
## instead of on the sea floor. (Jolt makes a WorldBoundaryShape3D only ~2 km across.)
func _build_ocean(ripples: Texture2D) -> void:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/ocean.gdshader")
	mat.set_shader_parameter("ripples", ripples)
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * view_distance * 3.2
	plane.subdivide_width = 31
	plane.subdivide_depth = 31
	plane.material = mat
	_ocean = MeshInstance3D.new()
	_ocean.name = "Ocean"
	_ocean.mesh = plane
	_ocean.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ocean)
	_sea_body = StaticBody3D.new()
	_sea_body.name = "SeaSurface"
	_sea_body.set_meta("water", true)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3000, 40, 3000)
	cs.shape = box
	cs.position = Vector3(0, -20, 0)
	_sea_body.add_child(cs)
	add_child(_sea_body)


func _apply_location() -> void:
	var locs := get_node_or_null(^"/root/Locations")
	if locs == null or locs.data.is_empty():
		return
	var o: Array = locs.get_value("origin", [origin_lat, origin_lon])
	origin_lat = o[0]
	origin_lon = o[1]
	airport_list = locs.get_value("airports", airport_list)
	lakes = locs.get_value("lakes", lakes)
	sea = locs.get_value("sea", sea)
	rock_height = locs.get_value("rock_height", rock_height)
	snow_height = locs.get_value("snow_height", snow_height)
	trees = locs.get_value("trees", trees)
	houses = locs.get_value("houses", houses)
	map_heights = locs.get_value("map_heights", map_heights)
	var c: Array = locs.get_value("water_color", [water_color.r, water_color.g, water_color.b])
	water_color = Color(c[0], c[1], c[2])
	c = locs.get_value("shore_color", [shore_color.r, shore_color.g, shore_color.b])
	shore_color = Color(c[0], c[1], c[2])
	bare_forest = locs.get_value("bare_forest", bare_forest)
	boats = locs.get_value("boats", boats)
	landmarks = locs.get_value("landmarks", landmarks)
	prevailing_wind = float(locs.get_value("wind_from", prevailing_wind))
	dryness = locs.get_value("dryness", dryness)
	location_name = locs.display_name()
	_location_id = locs.id
	_imagery_spec = locs.get_value("imagery", {})
	# Start at the chosen airport: it becomes home (first in the list, and the origin).
	var idx: int = clampi(locs.start_airport, 0, airport_list.size() - 1)
	if idx > 0:
		var chosen: Array = airport_list[idx]
		var rest := airport_list.duplicate()
		rest.remove_at(idx)
		airport_list = [chosen] + rest
		origin_lat = chosen[2]
		origin_lon = chosen[3]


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
		_material.set_shader_parameter("photo_offset", Vector2(origin_offset.x, origin_offset.z))
		_update_spawns()
	if _sea_body:
		var a := _aircraft.global_position + origin_offset
		_sea_body.position = Vector3(snappedf(a.x, 250.0), 0.0, snappedf(a.z, 250.0))


func _process(delta: float) -> void:
	if not _ready_to_fly:
		_check_ready(delta)
	_timer -= delta
	if _timer <= 0.0:
		_timer = 0.1
		_prune_tasks()
		_update_spawns()
		if _ocean:
			var cam := _camera_abs()
			_ocean.position = Vector3(snappedf(cam.x, 1000.0), 0.0, snappedf(cam.z, 1000.0))
		_build_landmarks()
		if imagery:
			var cam := _camera_abs()
			imagery.update(Vector2(cam.x, cam.z), origin_offset)
		_update_scenery()  # first, so nearby trees and houses aren't stuck behind distant terrain
		_update_chunks()
		_update_collision()


func _check_ready(delta: float) -> void:
	var waited := (Time.get_ticks_msec() - _start_ms) / 1000.0
	var data_ok := dem.rect_ready(dem.fine_zoom, -3000, -3000, 3000, 3000) \
		and dem.rect_ready(dem.coarse_zoom, -view_distance, -view_distance, view_distance, view_distance)
	var near_built := _chunks.size() > 30 and _collision_complete
	if (data_ok and near_built) or waited > 40.0:
		if _airports[0].water and not _aircraft.floats and not _aircraft.start_in_air:
			_aircraft.start_in_air = true  # a seaplane base, and no floats: start overhead
			_aircraft.notice.emit("%s is a seaplane base: starting overhead" % _airports[0].name)
		_update_spawns()  # (at home, now that the aircraft knows what it is)
		_ready_to_fly = true
		_aircraft.freeze = false
		_aircraft._pending_reset = 1 if _aircraft.start_in_air else 0
		if dem.failures > 0 and dem.pending() == 0 and _chunks.is_empty():
			_aircraft.notice.emit("Couldn't download elevation data")
		return
	_notice_timer -= delta
	if _notice_timer <= 0.0:
		_notice_timer = 2.0
		_aircraft.notice.emit("Loading %s terrain… %d tiles to go" % [location_name, dem.pending()])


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
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
		Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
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
	var cover := PackedByteArray()
	var tangents := PackedFloat32Array()
	for j in n:
		for i in n:
			var k := (j + 1) * m + (i + 1)
			var h := hs[k]
			var nrm := Vector3(hs[k - 1] - hs[k + 1], 2.0 * step, hs[k - m] - hs[k + m]).normalized()
			verts.append(Vector3(i * step, h, j * step))
			normals.append(nrm)
			var both := s.surface(x0 + i * step, z0 + j * step, h, nrm, step)
			colors.append(both[0])
			var c: Color = both[1]
			cover.append_array(PackedByteArray([c.r8, c.g8, c.b8, c.a8]))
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
	# On steep hillsides a coarse neighbour's edge can be tens of metres off, so be generous
	# (over the sea a crack would show the ocean surface far below).
	var depth := step * 4.0 + 80.0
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
			cover.append_array(cover.slice(v * 4, v * 4 + 4))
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
	arrays[Mesh.ARRAY_CUSTOM0] = cover
	arrays[Mesh.ARRAY_INDEX] = idx
	return arrays


## Adds a triangle facing `outward` (Godot's front faces wind clockwise).
func _tri(idx: PackedInt32Array, verts: PackedVector3Array, a: int, b: int, c: int, outward: Vector3) -> void:
	if (verts[b] - verts[a]).cross(verts[c] - verts[a]).dot(outward) > 0.0:
		idx.append_array(PackedInt32Array([a, c, b]))
	else:
		idx.append_array(PackedInt32Array([a, b, c]))


func _on_tile_loaded(key: Vector3i) -> void:
	# terrain_height's sampler holds the tiles it was made with: take the new one too.
	if _probe != null and dem.tile_rect(key).grow(9000.0).has_point(_probe_center):
		_probe = null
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
	var wanted := []
	for j in range(cj - reach, cj + reach + 1):
		for i in range(ci - reach, ci + reach + 1):
			var cell := Vector2i(i, j)
			var d := _rect_distance(cam, i * scenery_cell, j * scenery_cell, scenery_cell)
			if d <= scenery_radius and not _scenery.has(cell):
				wanted.append([d, cell])
	wanted.sort_custom(func(a, b) -> bool: return a[0] < b[0])
	var started := 0
	for w in wanted:
		if started >= 2 or _tasks >= max_tasks:
			break
		var cell: Vector2i = w[1]
		var x0 := cell.x * scenery_cell
		var z0 := cell.y * scenery_cell
		dem.request_rect(dem.fine_zoom, x0, z0, x0 + scenery_cell, z0 + scenery_cell)
		if not dem.rect_ready(dem.fine_zoom, x0, z0, x0 + scenery_cell, z0 + scenery_cell):
			continue
		_start_scenery(cell, x0, z0)
		started += 1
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
	# A wide margin, so bridges can look up the ground at both ends.
	var sampler := _sampler(x0 - 400, z0 - 400, x0 + scenery_cell + 400, z0 + scenery_cell + 400, true)
	var attempts := tree_attempts_per_cell
	var size := scenery_cell
	var seed := hash(cell) ^ noise_seed
	_task_ids.append(WorkerThreadPool.add_task(func() -> void:
		var data := _scenery_data(x0, z0, size, attempts, seed, sampler)
		data.roads = _road_arrays(x0, z0, size, sampler)
		_scenery_done.call_deferred(cell, x0, z0, data)))


func _scenery_done(cell: Vector2i, x0: float, z0: float, data: Dictionary) -> void:
	_tasks -= 1
	if not _scenery.has(cell):
		return  # dropped while building
	var root := Node3D.new()
	root.position = Vector3(x0, 0, z0)
	var caribbean := houses == "caribbean"
	var specs := [
		["conifers", Scenery.conifer_mesh()],
		["broadleaf", Scenery.broadleaf_mesh()],
		["palms", Scenery.palm_mesh()],
		["boats_moored", CoastScenery.boat_mesh("moored")],
		["boats_sailing", CoastScenery.boat_mesh("sailing")],
		["catamarans", CoastScenery.boat_mesh("catamaran")],
		["houses_red", Scenery.house_mesh(Color(0.6, 0.22, 0.15) if caribbean else Color(0.55, 0.2, 0.13), Vector3(8, 5, 11))],
		["houses_grey", Scenery.house_mesh(Color(0.86, 0.86, 0.83) if caribbean else Color(0.3, 0.31, 0.33), Vector3(8, 5, 11))],
		["barns", Scenery.house_mesh(Color(0.35, 0.36, 0.37), Vector3(12, 6, 20))],
		["sheds", Scenery.house_mesh(Color(0.5, 0.51, 0.52), Vector3(30, 8, 45))],
	]
	for spec in specs:
		var xf: Array[Transform3D] = data[spec[0]][0]
		var cols: Array[Color] = data[spec[0]][1]
		if not xf.is_empty():
			root.add_child(Scenery.multimesh(spec[0], spec[1], xf, cols))
	if not data.buildings.is_empty():
		root.add_child(Buildings.multimesh(houses, data.buildings))
	var roads: Array = data.roads
	if not roads.is_empty():
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, roads)
		mesh.surface_set_material(0, _road_material)
		var mi := MeshInstance3D.new()
		mi.name = "Roads"
		mi.mesh = mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
	add_child(root)
	_scenery[cell] = root


## Scatters trees, houses and farms over one cell. Runs on a worker thread.
## With OpenStreetMap data they follow the real forests, towns and farmyards;
## without it, villages and farmsteads are made up.
func _scenery_data(x0: float, z0: float, size: float, attempts: int, seed: int, s: Sampler) -> Dictionary:
	var out := {}
	var tropical := trees == "tropical"
	for k in ["conifers", "broadleaf", "palms", "boats_moored", "boats_sailing", "catamarans",
			"houses_red", "houses_grey", "barns", "sheds"]:
		var xf: Array[Transform3D] = []
		var cols: Array[Color] = []
		out[k] = [xf, cols]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var lc := s.lc
	var osm := lc.covers(x0 + size * 0.5, z0 + size * 0.5)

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
		if s.sea and h < 0.6:
			continue
		var nrm := s.normal(x, z)
		var forest := 1.0 - s.masks(x, z, h, nrm, 0.0).a
		var coast := false
		if osm:
			var v := lc.value_at(x, z)
			if v >= LandCover.ROAD_BIT or v & 127 == LandCover.SEA:
				continue
			# Lone trees in meadows and gardens.
			if v in [LandCover.NONE, LandCover.MEADOW, LandCover.RESIDENTIAL, LandCover.FARMYARD]:
				forest = maxf(forest, (0.08 if tropical else 0.04) * smoothstep(1900.0, 1600.0, h))
			# Palms along the beaches.
			if tropical and v == LandCover.SAND:
				coast = true
				forest = 0.12
		if rng.randf() > forest * 0.95 or nrm.y < 0.6:
			continue
		var sc := rng.randf_range(0.7, 1.4)
		var tint := rng.randf_range(0.8, 1.15)
		if tropical:
			# Palms by the shore and in town; dry broadleaf woodland up the hills.
			var palm_odds := 0.85 if coast else (0.35 if lc.class_at(x, z) == LandCover.RESIDENTIAL else 0.08)
			if h < 30.0:
				palm_odds = maxf(palm_odds, 0.4)
			if rng.randf() < palm_odds:
				place.call("palms", x, z, rng.randf() * TAU, Vector3(sc, rng.randf_range(0.8, 1.3), sc), Color(tint, tint, tint))
			else:
				place.call("broadleaf", x, z, rng.randf() * TAU, Vector3(sc * 0.9, sc * rng.randf_range(0.6, 0.9), sc * 0.9),
					Color(tint * 0.95, tint * rng.randf_range(1.0, 1.12), tint * 0.75))
			continue
		if rng.randf() < 0.1 + 0.85 * smoothstep(700.0, 1500.0, h):
			place.call("conifers", x, z, rng.randf() * TAU, Vector3(sc, sc * rng.randf_range(0.9, 1.4), sc), Color(tint, tint, tint))
		else:
			var autumn := rng.randf() < 0.06
			place.call("broadleaf", x, z, rng.randf() * TAU, Vector3(sc, sc * rng.randf_range(0.85, 1.2), sc),
				Color(2.6, 1.2, 0.4) * tint if autumn else Color(tint, tint * rng.randf_range(0.95, 1.1), tint * 0.9))

	if boats and osm and lc.has_sea:
		_scatter_boats(out, x0, z0, size, rng, s)

	var tints := [Color(1, 1, 1), Color(1, 0.95, 0.85), Color(0.95, 0.9, 0.78), Color(0.85, 0.85, 0.85)]
	if houses == "caribbean":
		# Pastel walls: white, butter yellow, coral, mint, sky blue, peach.
		tints = [Color(1, 1, 1), Color(1, 0.93, 0.6), Color(1, 0.7, 0.62), Color(0.68, 0.92, 0.8),
			Color(0.7, 0.85, 1.0), Color(1, 0.82, 0.66)]
	var house := func(x: float, z: float, yaw: float) -> void:
		var kind := "houses_red" if rng.randf() < 0.5 else "houses_grey"
		place.call(kind, x, z, yaw, Vector3.ONE, tints[rng.randi() % tints.size()])
	var farmstead := func(x: float, z: float, yaw: float) -> void:
		house.call(x, z, yaw)
		var side := Vector3(cos(yaw), 0, -sin(yaw)) * 18.0
		place.call("barns", x + side.x, z + side.z, yaw + PI / 2.0, Vector3.ONE,
			Color(0.62, 0.2, 0.14) if rng.randf() < 0.5 else Color(0.55, 0.55, 0.52))

	out.buildings = []
	if osm and lc.building_count > 0:
		_place_buildings(out.buildings, x0, z0, size, s)
		return out

	if osm:
		# Houses on a jittered grid through residential areas, lined up with the nearest
		# road; sheds on industrial land; a farmhouse and barn on each farmyard.
		var step := 24.0
		var cells := int(size / step)
		for gj in cells:
			for gi in cells:
				var x := x0 + (gi + 0.5) * step + rng.randf_range(-5.0, 5.0)
				var z := z0 + (gj + 0.5) * step + rng.randf_range(-5.0, 5.0)
				var c := lc.class_at(x, z)
				if c != LandCover.RESIDENTIAL and c != LandCover.INDUSTRIAL and c != LandCover.FARMYARD:
					continue
				if s.in_corridor(x, z) or _near_road(lc, x, z, 8.0 if c != LandCover.INDUSTRIAL else 26.0) \
						or s.normal(x, z).y < 0.85:
					continue
				var dir := lc.road_direction(x, z)
				var yaw := rng.randf() * TAU if is_nan(dir) else PI / 2.0 - dir + (PI / 2.0 if rng.randf() < 0.3 else 0.0)
				if c == LandCover.RESIDENTIAL and rng.randf() < 0.7:
					house.call(x, z, yaw + rng.randf_range(-0.06, 0.06))
				elif c == LandCover.INDUSTRIAL and gi % 2 == 0 and gj % 2 == 0 and rng.randf() < 0.6:
					var sc := rng.randf_range(0.6, 1.1)
					place.call("sheds", x, z, yaw, Vector3(sc, rng.randf_range(0.8, 1.3), sc), tints[rng.randi() % tints.size()])
				elif c == LandCover.FARMYARD and rng.randf() < 0.12:
					farmstead.call(x, z, yaw)
		return out

	# Farmsteads on open farmland.
	for a in 24:
		var x := x0 + rng.randf() * size
		var z := z0 + rng.randf() * size
		var h := s.height(x, z)
		if s.in_corridor(x, z) or s.masks(x, z, h, s.normal(x, z), 0.0).r < 0.85 or rng.randf() > 0.35:
			continue
		farmstead.call(x, z, rng.randf() * TAU)

	# A village where the valley floor is wide and flat.
	var cx := x0 + size * 0.5 + rng.randf_range(-200.0, 200.0)
	var cz := z0 + size * 0.5 + rng.randf_range(-200.0, 200.0)
	var ch := s.height(cx, cz)
	var village := s.macro.get_noise_2d(cx * 3.0, cz * 3.0) > 0.0 and ch < 1300.0 \
		and s.normal(cx, cz).y > 0.97 and not s.in_corridor(cx, cz) and s.masks(cx, cz, ch, Vector3.UP, 0.0).g < 0.1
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
					if s.masks(p.x, p.z, ph, Vector3.UP, 0.0).g > 0.1:
						continue  # not in the lake
					house.call(p.x, p.z, atan2(street[1].x, street[1].z) + (0.0 if side < 0.0 else PI))
	return out


## Real buildings from OpenStreetMap whose centres fall in this cell. Each sits on the
## lowest corner of its footprint, with its walls reaching down into slopes. Worker thread.
func _place_buildings(items: Array, x0: float, z0: float, size: float, s: Sampler) -> void:
	var lc := s.lc
	var tints: Array = Buildings.STYLES.get(houses, Buildings.STYLES.alpine).walls
	for id in lc.buildings_in_cell(Vector2i(floori((x0 + 1.0) / LandCover.CELL), floori((z0 + 1.0) / LandCover.CELL))):
		var b := lc.building(id)
		var c: Vector2 = b.pos
		if s.airfield_distance(c.x, c.y, 50.0, 60.0) < 1.0 or s.in_keepout(c.x, c.y):
			continue
		var ang: float = b.angle
		var bl: float = b.l
		var bw: float = b.w
		var along := Vector2(cos(ang), sin(ang)) * (bl * 0.5)
		var across := Vector2(-sin(ang), cos(ang)) * (bw * 0.5)
		var lo := INF
		var hi := -INF
		for p in [c, c + along + across, c + along - across, c - along + across, c - along - across]:
			var h := s.height(p.x, p.y)
			lo = minf(lo, h)
			hi = maxf(hi, h)
		if s.sea and lo < 0.2 and s.height(c.x, c.y) < 0.4:
			continue  # (a jetty or boathouse over the water)
		var walls: float = b.h + (hi - lo)
		var rng := hash(id) % 997
		var col: Color = tints[rng % tints.size()]
		if b.kind == 3 or b.kind == 6:
			col = col.lerp(Color(0.62, 0.62, 0.6), 0.6)  # industrial and sheds: grey
		var windows: bool = b.kind != 3 and b.kind != 6 and b.kind != 4
		col.a = ((rng / 7) % 4 + (8 if windows else 0)) / 255.0
		var xf := Transform3D(Basis(Vector3.UP, PI / 2.0 - ang), Vector3(c.x - x0, lo, c.y - z0))
		items.append([xf, col, Vector4(b.w, b.l, walls, b.rise)])


## Sailboats and catamarans: moored in sheltered bays with their bows into the wind, and
## a few sailing offshore on a reach, heeled to leeward. Worker thread.
func _scatter_boats(out: Dictionary, x0: float, z0: float, size: float, rng: RandomNumberGenerator, s: Sampler) -> void:
	var lc := s.lc
	var placed := PackedVector2Array()
	for a in 160:
		var x := x0 + rng.randf() * size
		var z := z0 + rng.randf() * size
		if lc.class_at(x, z) != LandCover.SEA or s.in_corridor(x, z):
			continue
		var kept := false
		for ko in _boat_keepout:
			if Vector2(x, z).distance_to(ko[0]) < ko[1]:
				kept = true
				break
		if kept:
			continue
		var d := lc.shore_distance(x, z)
		if d < 35.0:
			continue
		var p := Vector2(x, z)
		var crowded := false
		for q in placed:
			if q.distance_squared_to(p) < 35.0 * 35.0:
				crowded = true
				break
		if crowded:
			continue
		var moored := false
		if d < 600.0:
			# How sheltered: land on how many of eight sides within 900 m.
			var sides := 0
			for k in 8:
				var dir := Vector2.from_angle(TAU * k / 8.0)
				for r in [250.0, 550.0, 900.0]:
					var q: Vector2 = p + dir * r
					if lc.land_fraction(q.x, q.y) > 0.5:
						sides += 1
						break
			var shelter := sides / 8.0
			moored = rng.randf() < 0.9 * shelter * shelter * exp(-d / 260.0)
		if not moored and not (d > 300.0 and rng.randf() < 0.012):
			continue
		placed.append(p)
		var col: Color = CoastScenery.HULL_COLORS[rng.randi() % CoastScenery.HULL_COLORS.size()]
		var pos := Vector3(x - x0, 0.0, z - z0)
		if moored:
			# Bow into the wind (heading = where the wind comes from), swinging a little.
			var hdg := prevailing_wind + rng.randf_range(-15.0, 15.0)
			var kind := "catamarans" if rng.randf() < 0.35 else "boats_moored"
			out[kind][0].append(Transform3D(Basis(Vector3.UP, -deg_to_rad(hdg)), pos))
			out[kind][1].append(col)
		else:
			# On a reach: the wind 50–110° off the bow, on either side.
			var rel := rng.randf_range(50.0, 110.0)
			var starboard := rng.randf() < 0.5
			var hdg := prevailing_wind - rel if starboard else prevailing_wind + rel
			var heel := Basis(Vector3.BACK, deg_to_rad(rng.randf_range(8.0, 16.0)))  # to port
			var b := Basis(Vector3.UP, -deg_to_rad(hdg)) * heel
			if not starboard:
				b = b * Basis.from_scale(Vector3(-1, 1, 1))  # mirrored: sails and heel to starboard
			out["boats_sailing"][0].append(Transform3D(b, pos))
			out["boats_sailing"][1].append(col)


# ---------------------------------------------------------------- landmarks

## Builds each landmark once the detailed ground under it has loaded.
func _build_landmarks() -> void:
	for lm in _landmarks_pending.duplicate():
		var c: Vector2 = lm[2]
		dem.request_rect(dem.fine_zoom, c.x - 400, c.y - 400, c.x + 400, c.y + 400)
		if not dem.rect_ready(dem.fine_zoom, c.x - 400, c.y - 400, c.x + 400, c.y + 400):
			continue
		_landmarks_pending.erase(lm)
		var s := _sampler(c.x - 600, c.y - 600, c.x + 600, c.y + 600, true)
		match lm[0]:
			"beach_bar":
				_build_beach_bar(lm[1], c, lm[3], s)
			"cruise_ship":
				# [kind, name, lat, lon, heading of the bow, paint scheme]
				var ship := CoastScenery.cruise_ship(int(lm[4][5]) if lm[4].size() > 5 else 0)
				ship.name = "Landmark_" + str(lm[1]).validate_node_name()
				ship.transform = Transform3D(Basis(Vector3.UP, -deg_to_rad(lm[3])), Vector3(c.x, 0.0, c.y))
				add_child(ship)
				print("Landmark: %s" % lm[1])
			"pier":
				# [kind, name, lat, lon, heading along it, length m, width m]: a concrete pier
				# 2 m above the water, from its centre.
				var pier := Node3D.new()
				pier.name = "Landmark_" + str(lm[1]).validate_node_name()
				var size := Vector3(float(lm[4][6]), 5.0, float(lm[4][5]))
				var mi := MeshInstance3D.new()
				var bm := BoxMesh.new()
				bm.size = size
				mi.mesh = bm
				mi.material_override = Scenery.plain_mat(Color(0.72, 0.71, 0.68), false)
				pier.add_child(mi)
				var body := StaticBody3D.new()
				var shape := CollisionShape3D.new()
				var bs := BoxShape3D.new()
				bs.size = size
				shape.shape = bs
				body.add_child(shape)
				pier.add_child(body)
				pier.transform = Transform3D(Basis(Vector3.UP, -deg_to_rad(lm[3])), Vector3(c.x, -0.5, c.y))
				add_child(pier)


## A beach bar facing `facing` (compass °, towards the sea), with umbrellas and loungers on
## the sand in front, palms around it and boats anchored off the beach.
func _build_beach_bar(title: String, c: Vector2, facing: float, s: Sampler) -> void:
	var root := Node3D.new()
	root.name = "Landmark_" + title.validate_node_name()
	add_child(root)
	# Local frame: -Z towards the sea.
	var yaw := -deg_to_rad(facing)
	var basis := Basis(Vector3.UP, yaw)
	var fwd := basis * Vector3.FORWARD
	var right := basis * Vector3.RIGHT
	var ground := func(p: Vector2) -> float:
		return s.height(p.x, p.y)
	var bar := CoastScenery.beach_bar(title)
	var h0: float = maxf(ground.call(c), 0.8)
	bar.transform = Transform3D(basis, Vector3(c.x, h0 - 0.2, c.y))
	root.add_child(bar)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(title)
	# Umbrellas in two loose rows on the sand, as long as it is sand and not sea.
	for row in 2:
		for k in range(-5, 6):
			var p := c + Vector2(fwd.x, fwd.z) * (16.0 + row * 9.0 + rng.randf_range(-1.5, 1.5)) 				+ Vector2(right.x, right.z) * (k * 8.0 + rng.randf_range(-1.5, 1.5))
			var h: float = ground.call(p)
			if h < 0.6 or s.lc.class_at(p.x, p.y) == LandCover.SEA:
				continue
			var u := CoastScenery.umbrella_set(k * 7 + row)
			u.transform = Transform3D(Basis(Vector3.UP, yaw + rng.randf_range(-0.3, 0.3)), Vector3(p.x, h, p.y))
			root.add_child(u)
	# Palms behind and beside the bar.
	var palms: Array[Transform3D] = []
	var white: Array[Color] = []
	for k in 14:
		var p := c + Vector2(fwd.x, fwd.z) * rng.randf_range(-22.0, 6.0) 			+ Vector2(right.x, right.z) * rng.randf_range(-45.0, 45.0)
		if p.distance_to(c) < 11.0:
			continue
		var h: float = ground.call(p)
		if h < 0.6:
			continue
		var sc := rng.randf_range(0.9, 1.3)
		palms.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc, sc)), Vector3(p.x, h - 0.2, p.y)))
		white.append(Color(1, 1, 1))
	root.add_child(Scenery.multimesh("Palms", Scenery.palm_mesh(), palms, white))
	# Boats at anchor in the bay: the famous view from the bar.
	var moored: Array[Transform3D] = []
	var cats: Array[Transform3D] = []
	var mc: Array[Color] = []
	var cc: Array[Color] = []
	for k in 40:
		var p := c + Vector2(fwd.x, fwd.z) * rng.randf_range(70.0, 420.0) 			+ Vector2(right.x, right.z) * rng.randf_range(-380.0, 380.0)
		if s.lc.class_at(p.x, p.y) != LandCover.SEA or s.lc.shore_distance(p.x, p.y) < 40.0:
			continue
		var t := Transform3D(Basis(Vector3.UP, -deg_to_rad(prevailing_wind + rng.randf_range(-20.0, 20.0))), Vector3(p.x, 0.0, p.y))
		var col: Color = CoastScenery.HULL_COLORS[rng.randi() % CoastScenery.HULL_COLORS.size()]
		if rng.randf() < 0.4:
			cats.append(t)
			cc.append(col)
		else:
			moored.append(t)
			mc.append(col)
	if not moored.is_empty():
		root.add_child(Scenery.multimesh("Boats", CoastScenery.boat_mesh("moored"), moored, mc))
	if not cats.is_empty():
		root.add_child(Scenery.multimesh("Catamarans", CoastScenery.boat_mesh("catamaran"), cats, cc))
	print("Landmark: %s (ground %.1f m, %d boats)" % [title, h0, moored.size() + cats.size()])


func _near_road(lc: LandCover, x: float, z: float, r: float) -> bool:
	for o in [Vector2.ZERO, Vector2(r, 0), Vector2(-r, 0), Vector2(0, r), Vector2(0, -r)]:
		if lc.road_at(x + o.x, z + o.y):
			return true
	return false


## Road and railway surfaces over one cell: strips draped on the ground (bridges run
## straight between their ends). Runs on a worker thread. Returns mesh arrays, or [].
func _road_arrays(x0: float, z0: float, size: float, s: Sampler) -> Array:
	var lc := s.lc
	if not lc.loaded:
		return []
	var ids := {}
	for cj in range(floori(z0 / LandCover.CELL), floori((z0 + size - 0.01) / LandCover.CELL) + 1):
		for ci in range(floori(x0 / LandCover.CELL), floori((x0 + size - 0.01) / LandCover.CELL) + 1):
			for id in lc.lines_in_cell(Vector2i(ci, cj)):
				ids[id] = true
	if ids.is_empty():
		return []
	var rect := Rect2(x0, z0, size, size)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for id in ids:
		var pts: PackedVector2Array = lc.lines[id]
		var kind: int = lc.line_kind[id]
		var hw: float = LandCover.LINE_WIDTH[kind] * 0.5
		var bridge: bool = lc.line_bridge[id] == 1
		var n := pts.size()
		# Major roads sit on top where they cross minor ones.
		var lift := 0.15 + (7 - kind) * 0.03 if kind != LandCover.LINK else 0.25
		var col := Color((kind + 0.5) / 8.0, hw / 16.0, 1.0 if bridge else 0.0)
		var total := 0.0
		var h_start := 0.0
		var h_end := 0.0
		if bridge:
			for k in n - 1:
				total += pts[k].distance_to(pts[k + 1])
			h_start = s.height(pts[0].x, pts[0].y)
			h_end = s.height(pts[n - 1].x, pts[n - 1].y)
		var dist := 0.0
		for k in n - 1:
			var a := pts[k]
			var b := pts[k + 1]
			var seg := a.distance_to(b)
			if rect.has_point((a + b) * 0.5):
				var base := verts.size()
				for e in 2:
					var i := k + e
					var d := (pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)]).normalized()
					var side := Vector2(-d.y, d.x) * hw
					var along := dist + seg * e
					for sgn in [-1.0, 1.0]:
						var q: Vector2 = pts[i] + side * sgn
						var y := lerpf(h_start, h_end, along / maxf(total, 1.0)) + 0.6 if bridge \
							else s.height(q.x, q.y) + lift
						verts.append(Vector3(q.x - x0, y, q.y - z0))
						normals.append(Vector3.UP)
						colors.append(col)
						uvs.append(Vector2(0.5 + sgn * 0.5, along))
				idx.append_array(PackedInt32Array([base, base + 2, base + 1, base + 1, base + 2, base + 3]))
			dist += seg
	if verts.is_empty():
		return []
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	return arrays


# ---------------------------------------------------------------- queries

var _probe: Sampler
var _probe_center := Vector2(INF, INF)

## Ground height (m above sea level) at local metres, from whatever data is loaded.
## For the terrain warning; uses a snapshot refreshed as the aircraft moves.
func terrain_height(x: float, z: float) -> float:
	var p := Vector2(x, z)
	if _probe == null or p.distance_to(_probe_center) > 4000.0:
		_probe_center = p
		_probe = _sampler(x - 9000.0, z - 9000.0, x + 9000.0, z + 9000.0, false)
	return _probe.height(x, z)


# ---------------------------------------------------------------- map

## Renders a shaded relief map with land cover, `px` pixels square, centred on `center`
## (local metres) and `size_m` across. Runs on a worker; calls done(image, center, size_m).
func request_map(center: Vector2, size_m: float, px: int, done: Callable, fine := false) -> void:
	var half := size_m * 0.5
	var sampler := _sampler(center.x - half, center.y - half, center.x + half, center.y + half, fine)
	var lakes := _lake_rects
	if sea:
		lakes = lakes + [[0.0, Rect2(-1e9, -1e9, 2e9, 2e9)]]  # the sea: water wherever it's below sea level
	_task_ids.append(WorkerThreadPool.add_task(func() -> void:
		var img := _map_image(center, size_m, px, sampler, lakes)
		done.call_deferred(img, center, size_m)))


func _map_image(center: Vector2, size_m: float, px: int, s: Sampler, lakes: Array) -> Image:
	var mpp_map := size_m / px
	var x0 := center.x - size_m * 0.5
	var z0 := center.y - size_m * 0.5
	var hs := PackedFloat32Array()
	hs.resize(px * px)
	for j in px:
		for i in px:
			hs[j * px + i] = s.height(x0 + (i + 0.5) * mpp_map, z0 + (j + 0.5) * mpp_map)
	var lc := s.lc
	var data := PackedByteArray()
	data.resize(px * px * 3)
	var light := Vector3(-1, 1.6, -1).normalized()  # from the north-west, as on paper maps
	for j in px:
		for i in px:
			var k := j * px + i
			var h := hs[k]
			var hx := hs[k + 1] - hs[k - 1] if i > 0 and i < px - 1 else 0.0
			var hz := hs[k + px] - hs[k - px] if j > 0 and j < px - 1 else 0.0
			var nrm := Vector3(-hx, 2.0 * mpp_map, -hz).normalized()
			var shade := clampf(0.55 + 0.75 * (nrm.dot(light) - 0.6), 0.25, 1.25)
			# Elevation tint: green valleys, tan slopes, grey rock, white peaks.
			var mh: Array = map_heights
			var col := Color(0.72, 0.82, 0.6).lerp(Color(0.84, 0.8, 0.66), smoothstep(mh[0], mh[0] * 2.0, h))
			col = col.lerp(Color(0.8, 0.78, 0.76), smoothstep(mh[1], mh[1] * 1.3, h))
			col = col.lerp(Color(0.97, 0.97, 0.99), smoothstep(mh[2], mh[2] * 1.15, h))
			var x := x0 + (i + 0.5) * mpp_map
			var z := z0 + (j + 0.5) * mpp_map
			var water := false
			for lake in lakes:
				if (lake[1] as Rect2).has_point(Vector2(x, z)) and h < lake[0] + 0.5:
					water = true
			var c := lc.class_at(x, z) if lc.loaded else -1
			match c:
				LandCover.FOREST: col = Color(0.5, 0.66, 0.44)
				LandCover.SCRUB: col = col.lerp(Color(0.6, 0.72, 0.5), 0.5)
				LandCover.RESIDENTIAL, LandCover.FARMYARD: col = Color(0.88, 0.74, 0.68)
				LandCover.INDUSTRIAL: col = Color(0.8, 0.74, 0.8)
				LandCover.FARMLAND, LandCover.ORCHARD: col = col.lerp(Color(0.9, 0.88, 0.66), 0.5)
				LandCover.ROCK: col = Color(0.8, 0.78, 0.75)
				LandCover.GLACIER: col = Color(0.9, 0.95, 1.0)
				LandCover.WATER, LandCover.SEA: water = true
				LandCover.SAND: col = Color(0.93, 0.88, 0.72)
			if water:
				col = Color(0.55, 0.72, 0.88)
				shade = 1.0
			data[k * 3] = clampi(int(col.r * shade * 255.0), 0, 255)
			data[k * 3 + 1] = clampi(int(col.g * shade * 255.0), 0, 255)
			data[k * 3 + 2] = clampi(int(col.b * shade * 255.0), 0, 255)
	return Image.create_from_data(px, px, false, Image.FORMAT_RGB8, data)


# ---------------------------------------------------------------- sampling

func _sampler(x0: float, z0: float, x1: float, z1: float, fine: bool) -> Sampler:
	var s := Sampler.new(noise_seed)
	s.view = dem.view(x0, z0, x1, z1, fine)
	s.airports = _airports
	s.lakes = _lake_rects
	s.lc = land_cover
	s.sea = sea
	s.keepout = _keepout
	return s


## One airport's runway, for flattening the ground and keeping the approaches clear.
class Airport:
	var name := ""
	var icao := ""
	var water := false  # a seaplane base
	var runways := ""   # "10/28": the names of the two ends (optional)
	var center := Vector2.ZERO  # local metres
	var elevation := 0.0
	var heading := 0.0
	var length := 1200.0
	var width := 30.0
	var cos_h := 1.0
	var sin_h := 0.0
	var transform := Transform3D.IDENTITY

	## Position in the runway's frame: x across, y along (+ towards the take-off end).
	func runway_local(x: float, z: float) -> Vector2:
		var dx := x - center.x
		var dz := z - center.y
		return Vector2(dx * cos_h + dz * sin_h, -dx * sin_h + dz * cos_h)

	func distance(x: float, z: float, margin_x: float, margin_z: float) -> float:
		var l := runway_local(x, z)
		var dx := maxf(absf(l.x) - margin_x, 0.0)
		var dz := maxf(absf(l.y) - length * 0.5 - margin_z, 0.0)
		return sqrt(dx * dx + dz * dz)

	func in_corridor(x: float, z: float) -> bool:
		var l := runway_local(x, z)
		return absf(l.x) < 120.0 + maxf(absf(l.y) - length * 0.5, 0.0) * 0.15 \
			and absf(l.y) < length * 0.5 + 1500.0


## Terrain height and ground masks at a point: DEM data, airports, lakes and land cover.
## Each worker task gets its own Sampler; the airports and land cover it points to are
## never changed after start-up, so sharing them between threads is safe.
class Sampler:
	var view: Dem.View
	var airports: Array[Airport] = []
	var lakes := []
	var lc: LandCover
	var sea := false
	var keepout := []
	var macro := FastNoiseLite.new()
	var forest := FastNoiseLite.new()

	func _init(seed: int) -> void:
		macro.seed = seed + 2
		macro.frequency = 0.0004
		macro.fractal_octaves = 2
		forest.seed = seed + 9
		forest.frequency = 0.0012
		forest.fractal_octaves = 3

	func airfield_distance(x: float, z: float, margin_x: float, margin_z: float) -> float:
		var d := INF
		for ap in airports:
			if not ap.water:
				d = minf(d, ap.distance(x, z, margin_x, margin_z))
		return d

	func in_keepout(x: float, z: float) -> bool:
		for k in keepout:
			if Vector2(x, z).distance_to(k[0]) < k[1]:
				return true
		return false

	## Approach and departure paths, and landmarks: no trees or houses here.
	func in_corridor(x: float, z: float) -> bool:
		for ap in airports:
			if ap.in_corridor(x, z):
				return true
		for k in keepout:
			if Vector2(x, z).distance_to(k[0]) < k[1]:
				return true
		return false

	func height(x: float, z: float) -> float:
		var h := view.sample(x, z)
		if is_nan(h):
			h = airports[0].elevation
		for lake in lakes:
			var rect: Rect2 = lake[1]
			if rect.has_point(Vector2(x, z)):
				var lv: float = lake[0]
				# The lake surface in the data is flat but noisy; carve a bed under the water.
				h = lerpf(h, lv - 4.0, smoothstep(lv + 2.5, lv + 0.6, h))
		for ap in airports:
			if not ap.water:
				h = lerpf(ap.elevation, h, smoothstep(0.0, 500.0, ap.distance(x, z, 120.0, 300.0)))
		if sea and lc.has_sea and lc.covers(x, z):
			# The coastline comes from OSM: keep land above the water and the sea below it.
			var f := lc.land_fraction(x, z)
			if f < 1.0:
				h = lerpf(minf(h, -sea_depth(x, z)), maxf(h, 0.7), smoothstep(0.3, 0.7, f))
			else:
				h = maxf(h, 0.7)
		elif sea and h < 1.5:
			# Beyond the baked area the tiles read 0–1 m over the sea: call that open sea.
			h = lerpf(-45.0, h, smoothstep(0.8, 1.5, h))
		return h

	## Made-up sea floor: a sandy shallow band along the shore, shelving to tens of
	## metres a couple of kilometres out, with patches of reef and deeper holes.
	## (The public elevation tiles are flat at 0 m over most of this sea.)
	func sea_depth(x: float, z: float) -> float:
		var d := lc.shore_distance(x, z)
		if d < 0.0:
			return 45.0
		var depth := 1.2 + 8.0 * (1.0 - exp(-d / 140.0)) + 30.0 * (1.0 - exp(-d / 1500.0)) + 0.005 * maxf(d - 3000.0, 0.0)
		var patch := forest.get_noise_2d(x * 0.7, z * 0.7)
		return depth * (1.0 + 0.55 * patch * smoothstep(80.0, 400.0, d))

	func normal(x: float, z: float) -> Vector3:
		var e := 8.0
		return Vector3(height(x - e, z) - height(x + e, z), 2.0 * e, height(x, z - e) - height(x, z + e)).normalized()

	## Both mask sets for a terrain vertex, looking the land cover up only once.
	func surface(x: float, z: float, h: float, n: Vector3, footprint: float) -> Array[Color]:
		if not lc.covers(x, z):
			return [masks(x, z, h, n, footprint), Color(0, 0, 0, 0)]
		var w := lc.weights(x, z, footprint)
		var af := airfield_distance(x, z, 60.0, 80.0)
		return [_masks(x, z, h, n, af, w), Color(w[2] * smoothstep(150.0, 300.0, af), w[3], w[4], w[5])]

	## r = farmland, g = shore, b = airfield lawn, a = 1 − forest.
	## `footprint` is the vertex spacing: land cover is averaged over it.
	func masks(x: float, z: float, h: float, n: Vector3, footprint: float) -> Color:
		var af := airfield_distance(x, z, 60.0, 80.0)
		var w := lc.weights(x, z, footprint) if lc.covers(x, z) else PackedFloat32Array()
		return _masks(x, z, h, n, af, w)

	func _masks(x: float, z: float, h: float, n: Vector3, af: float, w: PackedFloat32Array) -> Color:
		var shore := 0.0
		for lake in lakes:
			if (lake[1] as Rect2).has_point(Vector2(x, z)):
				shore = maxf(shore, smoothstep(lake[0] + 2.0, lake[0] + 0.3, h))
		var lawn := smoothstep(140.0, 60.0, af)
		if sea:
			# Sand on the beaches and on the sea floor.
			shore = maxf(shore, smoothstep(1.6, 0.8, h))
			if w.size() > 6:
				shore = maxf(shore, w[6])
			shore *= 1.0 - lawn
		if not w.is_empty():
			var farm_osm := w[0] * smoothstep(220.0, 380.0, af) * (1.0 - shore)
			var f_osm := w[1] * (1.0 - shore) * smoothstep(250.0, 400.0, af)
			return Color(farm_osm, shore, lawn, 1.0 - f_osm)
		var farm := smoothstep(0.975, 0.992, n.y) * smoothstep(1150.0, 950.0, h) \
			* smoothstep(-0.25, -0.05, macro.get_noise_2d(x * 2.0 + 900.0, z * 2.0)) \
			* smoothstep(220.0, 380.0, af) * (1.0 - shore)
		var fn := forest.get_noise_2d(x, z)
		var slope_forest := smoothstep(0.55, 0.7, n.y) * smoothstep(0.995, 0.965, n.y) * smoothstep(-0.35, -0.1, fn)
		var flat_forest := smoothstep(0.25, 0.4, fn)
		var f := maxf(slope_forest, flat_forest) * smoothstep(1950.0, 1750.0, h) \
			* (1.0 - farm) * (1.0 - shore) * smoothstep(250.0, 400.0, af)
		return Color(farm, shore, lawn, 1.0 - f)
