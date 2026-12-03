extends Control
## Pop-up moving map: Tab (keyboard) or B (gamepad).
##
## North-up and centred on the aircraft. Shows shaded relief with OpenStreetMap land
## cover, roads and railways, towns, peaks, airports, your track, and the line to the
## autopilot destination. Z zooms out a step (wrapping round to the closest view after the
## widest); the mouse wheel or the right stick up/down zoom either way;
## N, or the d-pad left/right while the map is open, picks a destination.

const ZOOMS := [5000.0, 10000.0, 20000.0, 40000.0]  # metres across the map
const IMAGE_SIZE := 1200
const IMAGE_SPAN := 60000.0  # metres across the background image
const DETAIL_SIZE := 1024     # a sharper image around the aircraft for the close zooms
const DETAIL_SPAN := 12000.0
const DEST_COLOR := Color(0.85, 0.15, 0.75)

var aircraft: Aircraft

var _zoom := 1
var _view: Control
var _tex: ImageTexture
var _tex_center := Vector2(INF, INF)
var _tex_partial := false
var _building := false
var _detail_tex: ImageTexture
var _detail_center := Vector2(INF, INF)
var _detail_building := false
var _track := PackedVector2Array()
var _track_timer := 0.0
var _stick_zoom_armed := true
var _roads := {}  # style index -> PackedVector2Array of segment pairs (local metres)
var _roads_built := false
var _font: Font

# Road styles: [kinds, colour, width px, widest zoom (m) it shows at].
const ROAD_STYLES := [
	[[6], Color(0.25, 0.25, 0.28), 1.5, 40000.0],             # railways
	[[5], Color(1, 1, 1, 0.9), 1.0, 5000.0],                  # minor roads
	[[4, 7], Color(1, 1, 1), 1.5, 10000.0],                   # tertiary, links
	[[3], Color(1.0, 0.95, 0.7), 2.0, 20000.0],               # secondary
	[[2], Color(1.0, 0.85, 0.4), 2.5, 40000.0],               # primary
	[[0, 1], Color(0.95, 0.5, 0.25), 3.0, 40000.0],           # motorway, trunk
]


func _ready() -> void:
	visible = false
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font
	_view = Control.new()
	_view.clip_contents = true
	_view.mouse_filter = MOUSE_FILTER_IGNORE
	_view.draw.connect(_draw_view)
	add_child(_view)


func _process(delta: float) -> void:
	if Input.is_action_just_pressed("map"):
		visible = not visible
		aircraft.autopilot.map_open = visible
	_track_timer -= delta
	if _track_timer <= 0.0:
		_track_timer = 2.0
		var p := _abs_pos()
		if _track.is_empty() or _track[-1].distance_to(p) > 30.0:
			_track.append(p)
			if _track.size() > 2000:
				_track = _track.slice(500)
	var world := _world()
	if world and world.has_method("request_map") and not _building:
		var pending: int = world.dem.pending()
		var far := _abs_pos().distance_to(_tex_center) > 8000.0
		if (_tex == null and world.is_settled()) or far or (_tex_partial and pending == 0):
			_building = true
			_tex_partial = pending > 0
			world.request_map(_abs_pos(), IMAGE_SPAN, IMAGE_SIZE, _on_map_image)
		elif _tex != null and not _detail_building and ZOOMS[_zoom] <= 10000.0 \
				and _abs_pos().distance_to(_detail_center) > 2500.0:
			_detail_building = true
			world.request_map(_abs_pos(), DETAIL_SPAN, DETAIL_SIZE, _on_detail_image, true)
	if not visible:
		return
	if Input.is_action_just_pressed("map_zoom"):
		# Each press zooms out a step; past the widest view it starts again from the closest.
		_zoom = (_zoom + 1) % ZOOMS.size()
	# Right stick: one step per deliberate push straight up or down. The same stick is the
	# rudder, so sideways or half-way pushes (and holding it there) must not zoom; it has
	# to come back to the middle before the next step.
	var sy := Input.get_axis("map_zoom_in", "map_zoom_out")  # + = down = zoom out
	var sx := absf(Input.get_axis("yaw_left", "yaw_right"))
	if _stick_zoom_armed and absf(sy) > 0.85 and sx < absf(sy) * 0.4:
		_zoom = clampi(_zoom + (1 if sy > 0.0 else -1), 0, ZOOMS.size() - 1)
		_stick_zoom_armed = false
	elif absf(sy) < 0.3:
		_stick_zoom_armed = true
	var side := minf(size.x, size.y) - 110.0
	_view.position = (size - Vector2(side, side)) * 0.5 + Vector2(0, 10)
	_view.size = Vector2(side, side)
	queue_redraw()
	_view.queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom = maxi(_zoom - 1, 0)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom = mini(_zoom + 1, ZOOMS.size() - 1)


func _on_map_image(img: Image, center: Vector2, _span: float) -> void:
	_building = false
	_tex = ImageTexture.create_from_image(img)
	_tex_center = center


func _on_detail_image(img: Image, center: Vector2, _span: float) -> void:
	_detail_building = false
	_detail_tex = ImageTexture.create_from_image(img)
	_detail_center = center


func _world() -> Node:
	return get_tree().get_first_node_in_group("world")


func _abs_pos() -> Vector2:
	var p := aircraft.global_position + aircraft.origin_offset
	return Vector2(p.x, p.z)


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	# Frame, title and help around the map.
	var r := Rect2(_view.position - Vector2(8, 40), _view.size + Vector2(16, 80))
	draw_rect(r, Color(0.08, 0.09, 0.1, 0.92))
	var ap := aircraft.autopilot
	var title := "MAP"
	var info := ap.destination_info()
	if not info.is_empty():
		title += "    →  %s (%s)   %.1f nm   %03d°" % [info.name, info.icao, info.distance / 1852.0,
			int(roundf(info.bearing)) % 360]
		if ap.route_msa_ft > 0:
			title += "   MSA %d ft" % ap.route_msa_ft
	title += "    AP " + ("%s  %d ft" % [ap.mode_text(), ap.altitude_ft()] if ap.engaged else "off")
	draw_string(_font, r.position + Vector2(12, 26), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(1, 1, 1))
	draw_string(_font, r.position + Vector2(12, r.size.y - 14),
		"Tab close · Z zoom out · wheel zoom · N or d-pad ← → destination · P (gamepad X) fly there on autopilot", HORIZONTAL_ALIGNMENT_LEFT, -1, 14,
		Color(1, 1, 1, 0.7))
	var world := _world()
	var lc: LandCover = world.land_cover if world and "land_cover" in world else null
	if lc and lc.loaded:
		draw_string(_font, r.position + Vector2(0, r.size.y - 14), lc.attribution,
			HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 12, 12, Color(1, 1, 1, 0.6))
	if world and "imagery" in world and world.imagery and world.imagery.enabled:
		draw_string(_font, r.position + Vector2(0, r.size.y - 27), world.imagery.credit,
			HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 12, 12, Color(1, 1, 1, 0.6))


func _draw_view() -> void:
	var v := _view
	var side := v.size.x
	var span: float = ZOOMS[_zoom]
	var k := side / span  # pixels per metre
	var centre := _abs_pos()
	var to_screen := func(p: Vector2) -> Vector2:
		return (p - centre) * k + v.size * 0.5
	var view_rect := Rect2(centre - Vector2(span, span) * 0.5, Vector2(span, span))

	v.draw_rect(Rect2(Vector2.ZERO, v.size), Color(0.75, 0.8, 0.7))
	if _tex:
		for layer in [[_tex, _tex_center, IMAGE_SPAN, IMAGE_SIZE], [_detail_tex, _detail_center, DETAIL_SPAN, DETAIL_SIZE]]:
			if layer[0] == null or (layer[2] == DETAIL_SPAN and span > 10000.0):
				continue
			var tex_rect := Rect2(layer[1] - Vector2(layer[2], layer[2]) * 0.5, Vector2(layer[2], layer[2]))
			var part := view_rect.intersection(tex_rect)
			if part.has_area():
				var src := Rect2((part.position - tex_rect.position) / layer[2] * layer[3], part.size / layer[2] * layer[3])
				v.draw_texture_rect_region(layer[0], Rect2(to_screen.call(part.position), part.size * k), src)
	else:
		v.draw_string(_font, v.size * 0.5 + Vector2(-80, -60), "Drawing the map…", HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(0.2, 0.2, 0.2))

	var world := _world()
	var lc: LandCover = world.land_cover if world and "land_cover" in world else null
	if lc and lc.loaded:
		_build_roads(lc)
		# Draw in map metres through a transform, so the road batches never need rebuilding.
		v.draw_set_transform(v.size * 0.5 - centre * k, 0.0, Vector2(k, k))
		for i in ROAD_STYLES.size():
			var style: Array = ROAD_STYLES[i]
			if span <= style[3] and _roads[i].size() > 0:
				v.draw_multiline(_roads[i], style[1], style[2] / k)
		if _track.size() > 1:
			var trail := _track.duplicate()
			trail.append(centre)
			v.draw_polyline(trail, Color(0.1, 0.2, 0.9, 0.8), 2.0 / k)
		v.draw_set_transform(Vector2.ZERO)
		for lake in lc.lakes:
			if span >= 10000.0 and view_rect.has_point(lake[1]):
				_label(v, to_screen.call(lake[1]), lake[0], 15, Color(0.15, 0.3, 0.6), true)
		for place in lc.places:
			if view_rect.has_point(place[1]) and (place[2] < 2 or span <= 10000.0):
				var sp: Vector2 = to_screen.call(place[1])
				v.draw_circle(sp, 3.0 if place[2] < 2 else 2.0, Color(0.15, 0.15, 0.15))
				_label(v, sp + Vector2(5, -4), place[0], 15 if place[2] < 2 else 13, Color(0.1, 0.1, 0.1), false)
		for peak in lc.peaks:
			var min_ele := 3400.0 if span > 20000.0 else (2600.0 if span > 5000.0 else 1800.0)
			if peak[2] >= min_ele and view_rect.has_point(peak[1]):
				var sp: Vector2 = to_screen.call(peak[1])
				v.draw_colored_polygon(PackedVector2Array([sp + Vector2(0, -5), sp + Vector2(4.5, 3), sp + Vector2(-4.5, 3)]),
					Color(0.35, 0.2, 0.1))
				_label(v, sp + Vector2(6, 4), "%s %d" % [peak[0], peak[2]], 12, Color(0.3, 0.15, 0.05), false)
	elif _track.size() > 1:
		var pts := PackedVector2Array()
		for p in _track:
			pts.append(to_screen.call(p))
		v.draw_polyline(pts, Color(0.1, 0.2, 0.9, 0.8), 2.0)

	# Airports, and the line to the destination.
	var ap := aircraft.autopilot
	var list := ap.airports()
	for i in list.size():
		var a: Dictionary = list[i]
		var sp: Vector2 = to_screen.call(a.pos)
		var dir := Vector2(sin(deg_to_rad(a.heading)), -cos(deg_to_rad(a.heading)))
		var half: Vector2 = dir * maxf(a.length * 0.5 * k, 6.0)
		var col := DEST_COLOR if i == ap.destination else Color(0.1, 0.2, 0.45)
		v.draw_arc(sp, 14.0, 0.0, TAU, 32, col, 2.0)
		v.draw_line(sp - half, sp + half, col, 4.0)
		_label(v, sp + Vector2(17, 5), "%s %s" % [a.icao, a.name], 15, col, false)
	var info := ap.destination_info()
	if not info.is_empty():
		v.draw_dashed_line(v.size * 0.5, to_screen.call(info.pos), DEST_COLOR, 2.0, 10.0)

	# The aircraft, pointing along its heading.
	var hd := deg_to_rad(aircraft.heading_deg())
	var plane := PackedVector2Array([Vector2(0, -13), Vector2(3, -2), Vector2(12, 3), Vector2(12, 6), Vector2(3, 3),
		Vector2(2, 9), Vector2(6, 12), Vector2(-6, 12), Vector2(-2, 9), Vector2(-3, 3), Vector2(-12, 6), Vector2(-12, 3), Vector2(-3, -2)])
	var xf := Transform2D(hd, v.size * 0.5)
	var outline := PackedVector2Array()
	for p in plane:
		outline.append(xf * (p * 1.15))
	var body := PackedVector2Array()
	for p in plane:
		body.append(xf * p)
	v.draw_colored_polygon(outline, Color(1, 1, 1))
	v.draw_colored_polygon(body, Color(0.05, 0.05, 0.05))

	# North arrow and scale bar.
	var na := Vector2(side - 30, 36)
	v.draw_colored_polygon(PackedVector2Array([na + Vector2(0, -16), na + Vector2(8, 8), na + Vector2(0, 3), na + Vector2(-8, 8)]),
		Color(0.1, 0.1, 0.1))
	_label(v, na + Vector2(-5, 26), "N", 14, Color(0.1, 0.1, 0.1), false)
	var nm: float = [0.5, 1.0, 2.0, 5.0][_zoom]
	var bar := nm * 1852.0 * k
	var b0 := Vector2(20, side - 24)
	v.draw_line(b0, b0 + Vector2(bar, 0), Color(0.1, 0.1, 0.1), 3.0)
	for x in [0.0, bar]:
		v.draw_line(b0 + Vector2(x, -6), b0 + Vector2(x, 0), Color(0.1, 0.1, 0.1), 2.0)
	_label(v, b0 + Vector2(0, -10), "%s nm" % str(nm), 13, Color(0.1, 0.1, 0.1), false)


func _label(v: Control, pos: Vector2, text: String, font_size: int, col: Color, centred: bool) -> void:
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var p := pos - Vector2(w * 0.5, 0) if centred else pos
	v.draw_string_outline(_font, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 4, Color(1, 1, 1, 0.75))
	v.draw_string(_font, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)


## Batches every road and railway into one segment list per style (once).
func _build_roads(lc: LandCover) -> void:
	if _roads_built:
		return
	_roads_built = true
	for st in ROAD_STYLES.size():
		var kinds: Array = ROAD_STYLES[st][0]
		var out := PackedVector2Array()
		for id in lc.lines.size():
			if not kinds.has(int(lc.line_kind[id])):
				continue
			var pts: PackedVector2Array = lc.lines[id]
			# The stored lines have a point every 12 m or less; every third is plenty here.
			var prev := pts[0]
			var i := 3
			while true:
				var p := pts[mini(i, pts.size() - 1)]
				out.append(prev)
				out.append(p)
				prev = p
				if i >= pts.size() - 1:
					break
				i += 3
		_roads[st] = out
