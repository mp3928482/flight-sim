class_name Dem
extends Node
## Real-world elevation from the public AWS Terrain Tiles dataset ("terrarium" PNGs:
## https://registry.opendata.aws/terrain-tiles/). Tiles are downloaded on demand,
## cached in user://dem_cache, and decoded on worker threads.
##
## Positions are local metres around an origin latitude/longitude:
## +X = east, +Z = south, heights in metres above sea level.
## Builders sample through a View, a thread-safe snapshot of the tiles covering an area.

signal tile_loaded(key: Vector3i)  # key = (zoom, tile x, tile y)

const URL := "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/%d/%d/%d.png"
const CACHE_DIR := "user://dem_cache"
const MAX_REQUESTS := 6

var fine_zoom := 13    # ~13 m per pixel in the Alps
var coarse_zoom := 11  # ~52 m per pixel, for the distance and as a fallback
var failures := 0

var _px0 := {}  # zoom -> [x, y] origin in global mercator pixels (kept as 64-bit floats)
var _mpp := {}  # zoom -> metres per pixel at the origin
var _tiles := {}   # Vector3i -> PackedFloat32Array (256 × 256 heights)
var _wanted := {}  # Vector3i -> true, for every tile ever requested
var _failed := {}
var _queue: Array[Vector3i] = []
var _idle: Array[HTTPRequest] = []
var _task_ids: Array[int] = []


func setup(lat: float, lon: float) -> void:
	var lr := deg_to_rad(lat)
	for z in [fine_zoom, coarse_zoom]:
		var n := pow(2.0, z) * 256.0
		_px0[z] = [(lon + 180.0) / 360.0 * n, (1.0 - log(tan(lr) + 1.0 / cos(lr)) / PI) / 2.0 * n]
		_mpp[z] = 156543.03392 * cos(lr) / pow(2.0, z)
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	for k in MAX_REQUESTS:
		var r := HTTPRequest.new()
		r.use_threads = true
		r.timeout = 20.0
		add_child(r)
		r.request_completed.connect(_on_request_completed.bind(r))
		_idle.append(r)


## Local metres of a latitude/longitude (accurate to well under 1% across ~50 km).
func latlon_to_local(lat: float, lon: float) -> Vector2:
	var z := fine_zoom
	var n := pow(2.0, z) * 256.0
	var lr := deg_to_rad(lat)
	var px := (lon + 180.0) / 360.0 * n
	var py := (1.0 - log(tan(lr) + 1.0 / cos(lr)) / PI) / 2.0 * n
	return Vector2((px - _px0[z][0]) * _mpp[z], (py - _px0[z][1]) * _mpp[z])


## Queue every tile at `zoom` that covers the rectangle (local metres).
func request_rect(zoom: int, x0: float, z0: float, x1: float, z1: float) -> void:
	var a := _tile_of(zoom, x0, z0)
	var b := _tile_of(zoom, x1, z1)
	for ty in range(a.y, b.y + 1):
		for tx in range(a.x, b.x + 1):
			var key := Vector3i(zoom, tx, ty)
			if not _wanted.has(key):
				_wanted[key] = true
				_queue.append(key)


## True once every tile at `zoom` over the rectangle has loaded (or failed for good).
func rect_ready(zoom: int, x0: float, z0: float, x1: float, z1: float) -> bool:
	var a := _tile_of(zoom, x0, z0)
	var b := _tile_of(zoom, x1, z1)
	for ty in range(a.y, b.y + 1):
		for tx in range(a.x, b.x + 1):
			var key := Vector3i(zoom, tx, ty)
			if not _tiles.has(key) and not _failed.has(key):
				return false
	return true


func pending() -> int:
	return _wanted.size() - _tiles.size() - _failed.size()


## The area a tile covers, in local metres.
func tile_rect(key: Vector3i) -> Rect2:
	var m: float = _mpp[key.x]
	var x0: float = (key.y * 256.0 - _px0[key.x][0]) * m
	var z0: float = (key.z * 256.0 - _px0[key.x][1]) * m
	return Rect2(x0, z0, 256.0 * m, 256.0 * m)


## A snapshot of the loaded tiles over a rectangle, safe to sample from any thread.
func view(x0: float, z0: float, x1: float, z1: float, use_fine: bool) -> View:
	var v := View.new()
	v.px0 = _px0.duplicate(true)
	v.mpp = _mpp.duplicate()
	v.fine = fine_zoom
	v.coarse = coarse_zoom
	v.use_fine = use_fine
	v.fine_complete = true
	var zooms := [coarse_zoom, fine_zoom] if use_fine else [coarse_zoom]
	for zoom in zooms:
		var margin: float = _mpp[zoom] * 2.0
		var a := _tile_of(zoom, x0 - margin, z0 - margin)
		var b := _tile_of(zoom, x1 + margin, z1 + margin)
		for ty in range(a.y, b.y + 1):
			for tx in range(a.x, b.x + 1):
				var key := Vector3i(zoom, tx, ty)
				if _tiles.has(key):
					v.tiles[key] = _tiles[key]
				elif zoom == fine_zoom and not _failed.has(key):
					v.fine_complete = false
	return v


func _tile_of(zoom: int, x: float, z: float) -> Vector2i:
	var px: float = _px0[zoom][0] + x / _mpp[zoom]
	var py: float = _px0[zoom][1] + z / _mpp[zoom]
	return Vector2i(floori(px / 256.0), floori(py / 256.0))


func _cache_path(key: Vector3i) -> String:
	return "%s/%d_%d_%d.png" % [CACHE_DIR, key.x, key.y, key.z]


func _process(_delta: float) -> void:
	# Start a few loads per frame: from the disk cache if possible, otherwise download.
	var started := 0
	while not _queue.is_empty() and started < 4:
		var key: Vector3i = _queue[0]
		var path := _cache_path(key)
		if FileAccess.file_exists(path):
			_queue.pop_front()
			_decode_async(key, FileAccess.get_file_as_bytes(path))
		elif not _idle.is_empty():
			_queue.pop_front()
			var r: HTTPRequest = _idle.pop_back()
			r.set_meta("key", key)
			if r.request(URL % [key.x, key.y, key.z]) != OK:
				_idle.append(r)
				_fail(key)
		else:
			break
		started += 1


func _on_request_completed(result: int, code: int, _headers: PackedStringArray,
		body: PackedByteArray, r: HTTPRequest) -> void:
	var key: Vector3i = r.get_meta("key")
	_idle.append(r)
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fail(key)
		return
	var f := FileAccess.open(_cache_path(key), FileAccess.WRITE)
	if f:
		f.store_buffer(body)
		f.close()
	_decode_async(key, body)


func _decode_async(key: Vector3i, bytes: PackedByteArray) -> void:
	_task_ids.append(WorkerThreadPool.add_task(func() -> void:
		var img := Image.new()
		if img.load_png_from_buffer(bytes) != OK:
			_fail.call_deferred(key)
			return
		img.convert(Image.FORMAT_RGB8)
		var data := img.get_data()
		var h := PackedFloat32Array()
		h.resize(65536)
		# Terrarium encoding: height = R·256 + G + B/256 − 32768.
		for i in 65536:
			h[i] = data[i * 3] * 256.0 + data[i * 3 + 1] + data[i * 3 + 2] / 256.0 - 32768.0
		_despike(h)
		_despike(h)  # twice, for spikes two pixels wide
		_store.call_deferred(key, h)))


## The tiles have the odd bad sample: a needle kilometres high in the middle of the sea.
## Replace any pixel that stands far above or below all its neighbours with their median.
## (Real cliffs never jump 250 m between neighbouring pixels on every side.)
static func _despike(h: PackedFloat32Array) -> void:
	const LIMIT := 250.0
	for y in range(1, 255):
		for x in range(1, 255):
			var i := y * 256 + x
			var c := h[i]
			var avg := (h[i - 1] + h[i + 1] + h[i - 256] + h[i + 256]) * 0.25
			if absf(c - avg) < LIMIT:
				continue
			var nb := [h[i - 257], h[i - 256], h[i - 255], h[i - 1], h[i + 1], h[i + 255], h[i + 256], h[i + 257]]
			nb.sort()
			if c > nb[7] + LIMIT or c < nb[0] - LIMIT:
				h[i] = (nb[3] + nb[4]) * 0.5


func _exit_tree() -> void:
	# Worker tasks reference this node; let them finish before it goes away.
	for id in _task_ids:
		WorkerThreadPool.wait_for_task_completion(id)
	_task_ids.clear()


func _store(key: Vector3i, h: PackedFloat32Array) -> void:
	_prune_tasks()
	_tiles[key] = h
	tile_loaded.emit(key)


func _prune_tasks() -> void:
	_task_ids = _task_ids.filter(func(id: int) -> bool:
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)  # releases the task
			return false
		return true)


func _fail(key: Vector3i) -> void:
	failures += 1
	_failed[key] = true


## Thread-safe height sampler over a fixed set of tiles.
class View:
	var tiles := {}
	var px0 := {}
	var mpp := {}
	var fine := 13
	var coarse := 10
	var use_fine := false
	var fine_complete := false

	## Height at local metres, or NAN where no data is loaded.
	func sample(x: float, z: float) -> float:
		if use_fine:
			var h := _sample_zoom(fine, x, z)
			if not is_nan(h):
				return h
		return _sample_zoom(coarse, x, z)

	func _sample_zoom(zoom: int, x: float, z: float) -> float:
		var px: float = px0[zoom][0] + x / mpp[zoom] - 0.5
		var py: float = px0[zoom][1] + z / mpp[zoom] - 0.5
		var ix := floori(px)
		var iy := floori(py)
		var fx := px - ix
		var fy := py - iy
		var h00 := _px(zoom, ix, iy)
		var h10 := _px(zoom, ix + 1, iy)
		var h01 := _px(zoom, ix, iy + 1)
		var h11 := _px(zoom, ix + 1, iy + 1)
		if is_nan(h00) or is_nan(h10) or is_nan(h01) or is_nan(h11):
			return NAN
		return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fy)

	func _px(zoom: int, gx: int, gy: int) -> float:
		var t = tiles.get(Vector3i(zoom, gx >> 8, gy >> 8))
		if t == null:
			return NAN
		return t[(gy & 255) * 256 + (gx & 255)]
