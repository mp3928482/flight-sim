class_name Imagery
extends Node
## Aerial photos as the ground texture around the aircraft, streamed from a web map tile
## service (Web Mercator, 256 px tiles) and cached on disk in user://imagery_cache.
## A location turns it on with an "imagery" entry in its location.json:
##   "imagery": {"url": "https://…/{z}/{x}/{y}.jpeg", "zoom": 16, "credit": "…"}
##   - Alps: swisstopo SWISSIMAGE (free to use, credit "© swisstopo").
##   - Virgin Islands: USGS National Map imagery (public domain).
##
## Three nested levels follow the camera, each an 8 × 8 tile window: `zoom` (about
## 3 km across), zoom − 2 (13 km) and zoom − 4 (55 km). Each window is a wrap-around
## texture: a tile at (x, y) always lives in slot (x mod 8, y mod 8), so when the camera
## moves only the new row of tiles is fetched and written. The terrain shader blends the
## finest level that has data over the procedural ground, and fades out at the window edges.
## Tiles the service doesn't have (outside its country, say) stay transparent, or come
## from a second service, "fallback": {"url": …, "credit": …}, where the location has one
## (the Virgin Islands: Sentinel-2 satellite imagery for the British islands, which the
## USGS photos stop short of). The USGS tiles at the edge of its coverage are part photo,
## part plain white: the white is cut out and the fallback shows through there.
##
## F2 turns the photos on and off.

const SLOTS := 8
const TILE := 256
const SIZE := SLOTS * TILE
const CACHE_DIR := "user://imagery_cache"
const MAX_REQUESTS := 6

var url := ""
var zoom := 16
var credit := ""
var fallback_url := ""
var fallback_credit := ""
var enabled := true

var _cache := ""
var _dem: Dem
var _material: ShaderMaterial
var _levels: Array[Level] = []
var _queue: Array = []        # [level index, Vector2i tile], nearest first
var _idle: Array[HTTPRequest] = []
var _in_flight := {}          # "z/x/y" -> true
var _missing := {}            # "z/x/y" -> true: the service has no such tile
var _task_ids: Array[int] = []


class Level:
	var zoom := 0
	var texture: ImageTexture
	var base: Image                  # level 0 of the texture; only touched by the rebuild task
	var slot_tile := {}              # Vector2i slot -> Vector2i tile
	var window := Vector2i(1 << 30, 0)  # tile index of the window's north-west corner
	var ops: Array = []              # ["clear", slot] / ["blit", slot, Image], waiting for a rebuild
	var busy := false


## `dem` gives the projection (local metres are Web Mercator pixels scaled to metres).
func setup(spec: Dictionary, dem: Dem, material: ShaderMaterial, location_id: String) -> void:
	url = spec.get("url", "")
	zoom = int(spec.get("zoom", 16))
	credit = spec.get("credit", "")
	var fb: Dictionary = spec.get("fallback", {})
	fallback_url = fb.get("url", "")
	fallback_credit = fb.get("credit", "")
	_dem = dem
	_material = material
	_cache = "%s/%s" % [CACHE_DIR, location_id]
	var cfg := ConfigFile.new()
	if cfg.load("user://settings.cfg") == OK:
		enabled = cfg.get_value("world", "imagery", true)
	for k in 3:
		var lv := Level.new()
		lv.zoom = zoom - 2 * k
		var img := Image.create_empty(SIZE, SIZE, true, Image.FORMAT_RGBA8)
		lv.texture = ImageTexture.create_from_image(img)
		lv.base = Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
		_levels.append(lv)
		_material.set_shader_parameter("photo%d" % k, lv.texture)
	for k in MAX_REQUESTS:
		var r := HTTPRequest.new()
		r.use_threads = true
		r.timeout = 20.0
		add_child(r)
		r.request_completed.connect(_on_request_completed.bind(r))
		_idle.append(r)
	_material.set_shader_parameter("photo_on", enabled)


func _exit_tree() -> void:
	for id in _task_ids:
		WorkerThreadPool.wait_for_task_completion(id)
	_task_ids.clear()
	# Let go of the textures now, rather than leaving them to uploads still queued.
	for k in _levels.size():
		_material.set_shader_parameter("photo%d" % k, null)
		_levels[k].texture = null
		_levels[k].base = null
		_levels[k].ops.clear()
	_levels.clear()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("imagery") and not url.is_empty():
		enabled = not enabled
		_material.set_shader_parameter("photo_on", enabled)
		var cfg := ConfigFile.new()
		cfg.load("user://settings.cfg")
		cfg.set_value("world", "imagery", enabled)
		cfg.save("user://settings.cfg")
		var ac := get_tree().get_first_node_in_group("aircraft")
		if ac:
			ac.notice.emit("Aerial photos " + ("on" if enabled else "off"))


## Mercator pixel (64-bit) at `z` of a local position.
func _global_px(local: Vector2, z: int) -> Vector2:
	var p0: Array = _dem._px0[_dem.fine_zoom]
	var mpp: float = _dem._mpp[_dem.fine_zoom]
	var s := pow(2.0, z - _dem.fine_zoom)
	return Vector2((p0[0] + local.x / mpp) * s, (p0[1] + local.y / mpp) * s)


## Local metres of a mercator pixel at `z`.
func _local_of_px(px: Vector2, z: int) -> Vector2:
	var p0: Array = _dem._px0[_dem.fine_zoom]
	var mpp: float = _dem._mpp[_dem.fine_zoom]
	var s := pow(2.0, _dem.fine_zoom - z)
	return Vector2((px.x * s - p0[0]) * mpp, (px.y * s - p0[1]) * mpp)


## Call a few times a second with the camera's local position (absolute, not shifted).
func update(cam: Vector2, _origin_offset: Vector3) -> void:
	if url.is_empty() or not enabled:
		return
	_task_ids = _task_ids.filter(func(id: int) -> bool:
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			return false
		return true)
	var wanted := []
	for k in _levels.size():
		var lv := _levels[k]
		var gp := _global_px(cam, lv.zoom) / TILE
		var w := Vector2i(roundi(gp.x) - SLOTS / 2, roundi(gp.y) - SLOTS / 2)
		if w != lv.window:
			lv.window = w
			var corner := _local_of_px(Vector2(w) * TILE, lv.zoom)
			var far := _local_of_px(Vector2(w + Vector2i(SLOTS, SLOTS)) * TILE, lv.zoom)
			_material.set_shader_parameter("photo_rect%d" % k, Vector4(corner.x, corner.y, far.x - corner.x, far.y - corner.y))
			_material.set_shader_parameter("photo_wrap%d" % k,
				Vector2(posmod(w.x, SLOTS), posmod(w.y, SLOTS)) / float(SLOTS))
			for j in SLOTS:
				for i in SLOTS:
					var t := w + Vector2i(i, j)
					var slot := Vector2i(posmod(t.x, SLOTS), posmod(t.y, SLOTS))
					if lv.slot_tile.get(slot, Vector2i(-1, -1)) != t:
						lv.slot_tile[slot] = t
						lv.ops.append(["clear", slot])
						wanted.append([k, t, (Vector2(t) + Vector2(0.5, 0.5) - gp).length()])
		_rebuild(lv)
	if not wanted.is_empty():
		# Finest level first, then nearest to the camera.
		wanted.sort_custom(func(a, b) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[2] < b[2]))
		_queue = wanted.map(func(e): return [e[0], e[1]]) + _queue
	_pump()


func _key(z: int, t: Vector2i) -> String:
	return "%d/%d/%d" % [z, t.x, t.y]


func _pump() -> void:
	if not is_inside_tree():
		return  # (the world is closing)
	while not _queue.is_empty() and not _idle.is_empty():
		var e: Array = _queue.pop_front()
		var lv := _levels[e[0]]
		var t: Vector2i = e[1]
		# Source 0: the main service. 1: the fallback, under what the main one had (e[3]).
		var src: int = e[2] if e.size() > 2 else 0
		var under: Image = e[3] if e.size() > 3 else null
		var key := _key(lv.zoom, t) if src == 0 else "fb/" + _key(lv.zoom, t)
		if not _still_wanted(lv, t) or _in_flight.has(key):
			continue
		if _missing.has(key):
			if src == 0 and not fallback_url.is_empty():
				_queue.push_front([e[0], t, 1, null])
			continue
		var path := "%s/%s.jpg" % [_cache, key]
		if FileAccess.file_exists(path):
			var bytes := FileAccess.get_file_as_bytes(path)
			_decode(e[0], t, bytes, src, under)
			continue
		var r: HTTPRequest = _idle.pop_back()
		_in_flight[key] = true
		r.set_meta("tile", [e[0], t, src, under])
		var u := (url if src == 0 else fallback_url).replace("{z}", str(lv.zoom)).replace("{x}", str(t.x)).replace("{y}", str(t.y))
		if r.request(u) != OK:
			_in_flight.erase(key)
			_idle.append(r)


func _still_wanted(lv: Level, t: Vector2i) -> bool:
	return lv.slot_tile.get(Vector2i(posmod(t.x, SLOTS), posmod(t.y, SLOTS)), Vector2i(-1, -1)) == t


func _on_request_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, r: HTTPRequest) -> void:
	var e: Array = r.get_meta("tile")
	_idle.append(r)
	if e[0] >= _levels.size():
		return
	var lv := _levels[e[0]]
	var src: int = e[2]
	var key := _key(lv.zoom, e[1]) if src == 0 else "fb/" + _key(lv.zoom, e[1])
	_in_flight.erase(key)
	if result == HTTPRequest.RESULT_SUCCESS and code == 200 and body.size() > 100:
		var path := "%s/%s.jpg" % [_cache, key]
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f:
			f.store_buffer(body)
		_decode(e[0], e[1], body, src, e[3])
	elif result == HTTPRequest.RESULT_SUCCESS and code in [204, 400, 404]:
		_missing[key] = true  # outside the service's coverage
		if src == 0 and not fallback_url.is_empty():
			_queue.push_front([e[0], e[1], 1, null])
	elif src == 1 and e[3] != null:
		_tile_ready(e[0], e[1], e[3])  # (no fallback after all: what the main service had)
	_pump()


func _decode(k: int, t: Vector2i, bytes: PackedByteArray, src := 0, under: Image = null) -> void:
	var fb := not fallback_url.is_empty()
	_task_ids.append(WorkerThreadPool.add_task(func() -> void:
		var img := Image.new()
		var err := ERR_FILE_UNRECOGNIZED
		if bytes.size() > 4 and bytes[0] == 0xFF and bytes[1] == 0xD8:
			err = img.load_jpg_from_buffer(bytes)
		elif bytes.size() > 4 and bytes[0] == 0x89 and bytes[1] == 0x50:
			err = img.load_png_from_buffer(bytes)  # (blank tiles over the sea are transparent PNGs)
		elif bytes.size() > 12 and bytes.slice(8, 12).get_string_from_ascii() == "WEBP":
			err = img.load_webp_from_buffer(bytes)
		if err != OK or img.get_width() != TILE or img.get_height() != TILE:
			return
		img.convert(Image.FORMAT_RGBA8)
		if src == 1:
			_soften_highlights(img)
			if under != null:
				img.blend_rect(under, Rect2i(0, 0, TILE, TILE), Vector2i.ZERO)
			_tile_ready.call_deferred(k, t, img)
		elif _cut_white(img) and fb:
			_want_fallback.call_deferred(k, t, img)
		else:
			_tile_ready.call_deferred(k, t, img)))


## Makes the plain white fill of a tile at the edge of the service's coverage transparent
## (and a pixel round it, the JPEG's fringe); some tiles come already transparent there. Leaves white roofs and surf alone: only a
## tile with a large white area counts. Whether it cut anything.
static func _cut_white(img: Image) -> bool:
	var data := img.get_data()
	var n := TILE * TILE
	var white := PackedByteArray()
	white.resize(n)
	var count := 0
	for i in n:
		var o := i * 4
		if data[o + 3] < 16 or mini(data[o], mini(data[o + 1], data[o + 2])) > 236:
			white[i] = 1
			count += 1
	if count < n / 50:
		return false
	for y in TILE:
		for x in TILE:
			var i := y * TILE + x
			var near := white[i] == 1
			if not near:
				for d in [Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, -2), Vector2i(0, 2), Vector2i(-1, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1)]:
					var q: Vector2i = Vector2i(x, y) + (d as Vector2i)
					if q.x >= 0 and q.y >= 0 and q.x < TILE and q.y < TILE and white[q.y * TILE + q.x] == 1:
						near = true
						break
			if near:
				data[i * 4 + 3] = 0
	img.set_data(TILE, TILE, false, Image.FORMAT_RGBA8, data)
	return true


## The fallback is satellite imagery at 10 m a pixel: white roofs blur into bright
## blotches that read as snow. Pull the brightest pixels down towards the land around them.
static func _soften_highlights(img: Image) -> void:
	var data := img.get_data()
	for i in range(0, data.size(), 4):
		var lum := (data[i] * 3 + data[i + 1] * 6 + data[i + 2]) / 10
		if lum > 125:
			# Scaled as a whole, so the colour stays (sand stays sandy, only darker).
			var k := (125.0 + (lum - 125) * 0.25) / lum
			for c in 3:
				data[i + c] = int(data[i + c] * k)
	img.set_data(TILE, TILE, false, Image.FORMAT_RGBA8, data)


func _want_fallback(k: int, t: Vector2i, img: Image) -> void:
	_queue.push_front([k, t, 1, img])
	_pump()


func _tile_ready(k: int, t: Vector2i, img: Image) -> void:
	if k >= _levels.size():
		return
	var lv := _levels[k]
	if _still_wanted(lv, t):
		lv.ops.append(["blit", Vector2i(posmod(t.x, SLOTS), posmod(t.y, SLOTS)), img])


## Applies the waiting tile changes and rebuilds the mipmaps on a worker thread, then
## uploads the result. One rebuild per level at a time.
func _rebuild(lv: Level) -> void:
	if lv.busy or lv.ops.is_empty():
		return
	lv.busy = true
	var ops := lv.ops
	lv.ops = []
	var base := lv.base
	_task_ids.append(WorkerThreadPool.add_task(func() -> void:
		for op in ops:
			var at: Vector2i = op[1] * TILE
			if op[0] == "clear":
				base.fill_rect(Rect2i(at, Vector2i(TILE, TILE)), Color(0, 0, 0, 0))
			else:
				base.blit_rect(op[2], Rect2i(0, 0, TILE, TILE), at)
		var full := base.duplicate() as Image
		full.generate_mipmaps()
		_upload.call_deferred(lv, full)))


func _upload(lv: Level, img: Image) -> void:
	lv.busy = false
	if lv.texture == null or not is_inside_tree():
		return
	lv.texture.update(img)
	_rebuild(lv)
