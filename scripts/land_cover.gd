class_name LandCover
extends RefCounted
## OpenStreetMap land cover, roads, railways and map labels, baked into data/osm/
## by tools/osm_bake.py. Positions use the same local metres as Dem (+X east, +Z south).
##
## After load() nothing here changes, so worker threads can read it freely.
## Map data © OpenStreetMap contributors (ODbL).

const DIR := "res://data/osm"
enum { NONE, MEADOW, FARMLAND, FOREST, RESIDENTIAL, INDUSTRIAL, WATER, ROCK, GLACIER, ORCHARD, FARMYARD, SCRUB }
const ROAD_BIT := 128
enum { MOTORWAY, TRUNK, PRIMARY, SECONDARY, TERTIARY, MINOR, RAIL, LINK }
const LINE_WIDTH := [22.0, 13.0, 9.0, 7.5, 6.5, 5.0, 4.0, 6.0]
## Ground-shader weights per class: [farm, forest, town, water, rock, glacier].
const WEIGHTS := [
	[0.0, 0.0, 0.0, 0.0, 0.0, 0.0],   # NONE: open grass
	[0.45, 0.0, 0.0, 0.0, 0.0, 0.0],  # MEADOW: mown in strips, so a faint patchwork
	[1.0, 0.0, 0.0, 0.0, 0.0, 0.0],   # FARMLAND
	[0.0, 1.0, 0.0, 0.0, 0.0, 0.0],   # FOREST
	[0.0, 0.0, 1.0, 0.0, 0.0, 0.0],   # RESIDENTIAL
	[0.0, 0.0, 1.0, 0.0, 0.0, 0.0],   # INDUSTRIAL
	[0.0, 0.0, 0.0, 1.0, 0.0, 0.0],   # WATER
	[0.0, 0.0, 0.0, 0.0, 1.0, 0.0],   # ROCK
	[0.0, 0.0, 0.0, 0.0, 0.0, 1.0],   # GLACIER
	[0.5, 0.3, 0.0, 0.0, 0.0, 0.0],   # ORCHARD
	[0.3, 0.0, 0.5, 0.0, 0.0, 0.0],   # FARMYARD
	[0.0, 0.4, 0.0, 0.0, 0.0, 0.0],   # SCRUB
]
const CELL := 1024.0  # line index cell size (m)

var loaded := false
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


## Loads the baked data. Returns false (and the world falls back to procedural
## land cover) if it is missing.
func load_data(origin_lat: float, origin_lon: float) -> bool:
	var path := DIR + "/osm.json"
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
	_grid = FileAccess.get_file_as_bytes(DIR + "/landcover.bin").decompress(w * h, FileAccess.COMPRESSION_GZIP)
	if _grid.size() != w * h:
		push_warning("land cover data is damaged; using procedural land cover")
		return false

	var to_local := func(u: float, v: float) -> Vector2:
		return Vector2(_ox + u * mpp, _oz + v * mpp)
	var xy := FileAccess.get_file_as_bytes(DIR + "/lines.bin").to_float32_array()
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
	loaded = true
	return true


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
	var out := PackedFloat32Array([0, 0, 0, 0, 0, 0])
	var k := clampi(int(footprint / 30.0), 1, 3)
	var step := footprint / k
	var n := 0
	for j in k:
		for i in k:
			var c := class_at(x + (i - (k - 1) * 0.5) * step, z + (j - (k - 1) * 0.5) * step)
			if c < 0:
				continue
			var wt: Array = WEIGHTS[c]
			for m in 6:
				out[m] += wt[m]
			n += 1
	if n > 0:
		for m in 6:
			out[m] /= n
	return out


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
