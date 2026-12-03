class_name LandCover
extends RefCounted
## OpenStreetMap land cover, roads, railways and map labels, baked into each location's
## osm/ folder (data/locations/<id>/osm) by tools/osm_bake.py. Positions use the same local metres as Dem (+X east, +Z south).
##
## After load() nothing here changes, so worker threads can read it freely.
## Map data © OpenStreetMap contributors (ODbL).

enum { NONE, MEADOW, FARMLAND, FOREST, RESIDENTIAL, INDUSTRIAL, WATER, ROCK, GLACIER, ORCHARD, FARMYARD, SCRUB, SEA, SAND }
const ROAD_BIT := 128
enum { MOTORWAY, TRUNK, PRIMARY, SECONDARY, TERTIARY, MINOR, RAIL, LINK }
const LINE_WIDTH := [22.0, 13.0, 9.0, 7.5, 6.5, 5.0, 4.0, 6.0]
## Ground-shader weights per class: [farm, forest, town, water, rock, glacier, sand].
const NW := 7
const WEIGHTS := [
	[0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],   # NONE: open grass
	[0.45, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],  # MEADOW: mown in strips, so a faint patchwork
	[1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],   # FARMLAND
	[0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0],   # FOREST
	[0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0],   # RESIDENTIAL
	[0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0],   # INDUSTRIAL
	[0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0],   # WATER
	[0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0],   # ROCK
	[0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0],   # GLACIER
	[0.5, 0.3, 0.0, 0.0, 0.0, 0.0, 0.0],   # ORCHARD
	[0.3, 0.0, 0.5, 0.0, 0.0, 0.0, 0.0],   # FARMYARD
	[0.0, 0.4, 0.0, 0.0, 0.0, 0.0, 0.0],   # SCRUB
	[0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],   # SEA (under the ocean surface; sand at the edge)
	[0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],   # SAND: beaches
]
const CELL := 1024.0  # line index cell size (m)

var loaded := false
var dir := ""
var has_sea := false    # the bake has a land/sea mask
## Extra forest weight on land OSM says nothing about (tropical islands are mostly
## unmapped scrub forest, where the Alps are mostly unmapped pasture).
var bare_forest := 0.0
var attribution := ""
var w := 0
var h := 0
var mpp := 1.0          # metres per land-cover pixel
var bounds := Rect2()   # covered area in local metres
var lines: Array[PackedVector2Array] = []  # local metres, at most 12 m between points
var line_kind := PackedByteArray()
var line_bridge := PackedByteArray()
var places := []        # [name, Vector2, rank 0 city / 1 town / 2 village]
var peaks := []         # [name, Vector2, elevation m]
var lakes := []         # [name, Vector2]

var _grid := PackedByteArray()
var _ox := 0.0
var _oz := 0.0
var _cells := {}        # Vector2i -> PackedInt32Array of line ids
var _seadist := PackedByteArray()  # distance from shore, coarse grid
var _sd_w := 0
var _sd_h := 0
var _sd_mpp := 1.0      # metres per seadist pixel
var _sd_unit := 20.0    # metres per seadist step
## Real building footprints (see tools/osm_bake.py, buildings.bin): oriented rectangles.
var building_count := 0
var _bld := PackedByteArray()
var _bld_rec := 21
var _bld_cells := {}    # Vector2i -> PackedInt32Array of building ids (by centre)


## Loads the baked data. Returns false (and the world falls back to procedural
## land cover) if it is missing.
func load_data(origin_lat: float, origin_lon: float, data_dir: String) -> bool:
	dir = data_dir
	var path := dir + "/osm.json"
	if not FileAccess.file_exists(path):
		return false
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var z: int = meta.zoom
	var n := pow(2.0, z) * 256.0
	var lr := deg_to_rad(origin_lat)
	var px0 := (origin_lon + 180.0) / 360.0 * n
	var py0 := (1.0 - log(tan(lr) + 1.0 / cos(lr)) / PI) / 2.0 * n
	mpp = 156543.03392 * cos(lr) / pow(2.0, z)
	_ox = (float(meta.x0) - px0) * mpp
	_oz = (float(meta.y0) - py0) * mpp
	w = meta.w
	h = meta.h
	bounds = Rect2(_ox, _oz, w * mpp, h * mpp)
	attribution = meta.attribution
	_grid = FileAccess.get_file_as_bytes(dir + "/landcover.bin").decompress(w * h, FileAccess.COMPRESSION_GZIP)
	if _grid.size() != w * h:
		push_warning("land cover data is damaged; using procedural land cover")
		return false

	var to_local := func(u: float, v: float) -> Vector2:
		return Vector2(_ox + u * mpp, _oz + v * mpp)
	var xy := FileAccess.get_file_as_bytes(dir + "/lines.bin").to_float32_array()
	for e in meta.lines:
		var start: int = e[1]
		var count: int = e[2]
		var pts := PackedVector2Array()
		var prev: Vector2 = to_local.call(xy[start * 2], xy[start * 2 + 1])
		pts.append(prev)
		for k in range(1, count):
			var p: Vector2 = to_local.call(xy[(start + k) * 2], xy[(start + k) * 2 + 1])
			var steps := ceili(prev.distance_to(p) / 12.0)
			for s in range(1, steps + 1):
				pts.append(prev.lerp(p, float(s) / steps))
			prev = p
		var id := lines.size()
		lines.append(pts)
		line_kind.append(int(e[0]))
		line_bridge.append(int(e[3]))
		var seen := {}
		for p in pts:
			var c := Vector2i(floori(p.x / CELL), floori(p.y / CELL))
			if not seen.has(c):
				seen[c] = true
				if not _cells.has(c):
					_cells[c] = PackedInt32Array()
				_cells[c].append(id)
	for p in meta.places:
		places.append([p[0], to_local.call(p[1], p[2]), int(p[3])])
	for p in meta.peaks:
		peaks.append([p[0], to_local.call(p[1], p[2]), float(p[3])])
	for p in meta.lakes:
		lakes.append([p[0], to_local.call(p[1], p[2])])
	if meta.has("sea_distance") and FileAccess.file_exists(dir + "/seadist.bin"):
		var sd: Dictionary = meta.sea_distance
		_sd_w = sd.w
		_sd_h = sd.h
		_sd_mpp = mpp * float(sd.step)
		_sd_unit = sd.unit
		_seadist = FileAccess.get_file_as_bytes(dir + "/seadist.bin").decompress(_sd_w * _sd_h, FileAccess.COMPRESSION_GZIP)
		if _seadist.size() != _sd_w * _sd_h:
			_seadist = PackedByteArray()
	if meta.has("buildings") and FileAccess.file_exists(dir + "/buildings.bin"):
		var b: Dictionary = meta.buildings
		_bld_rec = b.record
		_bld = FileAccess.get_file_as_bytes(dir + "/buildings.bin").decompress(int(b.count) * _bld_rec, FileAccess.COMPRESSION_GZIP)
		if _bld.size() == int(b.count) * _bld_rec:
			building_count = b.count
			for i in building_count:
				var o := i * _bld_rec
				var c := Vector2i(floori((_ox + _bld.decode_float(o) * mpp) / CELL), floori((_oz + _bld.decode_float(o + 4) * mpp) / CELL))
				if not _bld_cells.has(c):
					_bld_cells[c] = PackedInt32Array()
				_bld_cells[c].append(i)
		else:
			_bld = PackedByteArray()
	# A coastal bake marks the sea; check a corner row for it rather than trusting a flag.
	for i in range(0, w, maxi(1, w / 64)):
		if _grid[i] & 127 == SEA or _grid[(h - 1) * w + i] & 127 == SEA:
			has_sea = true
			break
	loaded = true
	return true


## Buildings whose centre is in a CELL-sized cell.
func buildings_in_cell(c: Vector2i) -> PackedInt32Array:
	return _bld_cells.get(c, PackedInt32Array())


## One building: {pos (local metres), w (across), l (along the ridge), angle (of the long
## side, radians from +X towards +Z), h (walls), rise (roof, 0 = flat), kind}.
func building(i: int) -> Dictionary:
	var o := i * _bld_rec
	return {
		pos = Vector2(_ox + _bld.decode_float(o) * mpp, _oz + _bld.decode_float(o + 4) * mpp),
		w = _bld.decode_half(o + 8), l = _bld.decode_half(o + 10), angle = _bld.decode_half(o + 12),
		h = _bld.decode_half(o + 14), rise = _bld.decode_half(o + 16), kind = _bld[o + 18],
	}


func covers(x: float, z: float) -> bool:
	return loaded and bounds.has_point(Vector2(x, z))


## Raw cell value (class + ROAD_BIT), or -1 outside the data.
func value_at(x: float, z: float) -> int:
	var i := floori((x - _ox) / mpp)
	var j := floori((z - _oz) / mpp)
	if i < 0 or j < 0 or i >= w or j >= h:
		return -1
	return _grid[j * w + i]


func class_at(x: float, z: float) -> int:
	var v := value_at(x, z)
	return v if v < 0 else v & 127


func road_at(x: float, z: float) -> bool:
	return value_at(x, z) >= ROAD_BIT


## Ground-shader weights averaged over a square footprint (m), so distant, coarse
## terrain gets a blend rather than a speckle of single pixels.
func weights(x: float, z: float, footprint: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(NW)
	var k := clampi(int(footprint / 30.0), 1, 3)
	var step := footprint / k
	var n := 0
	for j in k:
		for i in k:
			var c := class_at(x + (i - (k - 1) * 0.5) * step, z + (j - (k - 1) * 0.5) * step)
			if c < 0:
				continue
			var wt: Array = WEIGHTS[c]
			for m in NW:
				out[m] += wt[m]
			if c == NONE:
				out[1] += bare_forest
			n += 1
	if n > 0:
		for m in NW:
			out[m] /= n
	return out


## How much of the ground here is land rather than sea, 0..1, interpolated between
## pixels so the coastline is smooth. 1 outside the data or without a sea mask.
func land_fraction(x: float, z: float) -> float:
	if not has_sea:
		return 1.0
	if not bounds.has_point(Vector2(x, z)):
		return 1.0
	# Clamp at the edges of the data (returning "land" there drew a thin false shoreline
	# all along the boundary).
	var u := clampf((x - _ox) / mpp - 0.5, 0.0, w - 1.001)
	var v := clampf((z - _oz) / mpp - 0.5, 0.0, h - 1.001)
	var i := floori(u)
	var j := floori(v)
	var fu := u - i
	var fv := v - j
	var a := 0.0 if _grid[j * w + i] & 127 == SEA else 1.0
	var b := 0.0 if _grid[j * w + i + 1] & 127 == SEA else 1.0
	var c := 0.0 if _grid[(j + 1) * w + i] & 127 == SEA else 1.0
	var d := 0.0 if _grid[(j + 1) * w + i + 1] & 127 == SEA else 1.0
	return lerpf(lerpf(a, b, fu), lerpf(c, d, fu), fv)


## Distance (m) from here out to the nearest shore, interpolated; 0 on land, and
## -1 where the bake has no such data.
func shore_distance(x: float, z: float) -> float:
	if _seadist.is_empty():
		return -1.0
	var u := (x - _ox) / _sd_mpp
	var v := (z - _oz) / _sd_mpp
	var i := floori(u)
	var j := floori(v)
	if i < 0 or j < 0 or i >= _sd_w - 1 or j >= _sd_h - 1:
		return -1.0
	var fu := u - i
	var fv := v - j
	var a := float(_seadist[j * _sd_w + i])
	var b := float(_seadist[j * _sd_w + i + 1])
	var c := float(_seadist[(j + 1) * _sd_w + i])
	var d := float(_seadist[(j + 1) * _sd_w + i + 1])
	return lerpf(lerpf(a, b, fu), lerpf(c, d, fu), fv) * _sd_unit


## Direction (radians, atan2(z, x)) of the road nearest this point within ~25 m, or NAN.
func road_direction(x: float, z: float) -> float:
	# Principal axis of the road pixels around the point.
	var sx := 0.0
	var sz := 0.0
	var sxx := 0.0
	var szz := 0.0
	var sxz := 0.0
	var cnt := 0
	for j in range(-4, 5):
		for i in range(-4, 5):
			if road_at(x + i * mpp, z + j * mpp):
				sx += i
				sz += j
				sxx += i * i
				szz += j * j
				sxz += i * j
				cnt += 1
	if cnt < 3:
		return NAN
	var mx := sx / cnt
	var mz := sz / cnt
	return 0.5 * atan2(2.0 * (sxz / cnt - mx * mz), (sxx / cnt - mx * mx) - (szz / cnt - mz * mz))


## Ids of the lines that pass through a CELL-sized square.
func lines_in_cell(cell: Vector2i) -> PackedInt32Array:
	return _cells.get(cell, PackedInt32Array())
