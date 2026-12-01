extends Control
## The classic "six-pack" flight instruments, drawn with the 2D canvas API.
## The airframe renders this into a SubViewport that is mapped onto the cockpit panel.
##   Row 1: airspeed · attitude · altimeter
##   Row 2: turn coordinator · heading · vertical speed

var aircraft: Node  # Aircraft. Left untyped so the airframe also loads in the editor.
## "sixpack" draws the six flight instruments; "tach" draws just the tachometer.
var mode := "sixpack"

const R := 108.0
const BG := Color(0.12, 0.12, 0.13)
const FACE := Color(0.03, 0.03, 0.035)
const INK := Color(0.95, 0.95, 0.92)
const DIM := Color(1, 1, 1, 0.55)
const ORANGE := Color(1.0, 0.6, 0.1)

var _font: Font


func _ready() -> void:
	_font = ThemeDB.fallback_font


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	if mode == "tach":
		_tach(size / 2.0)
		return
	if aircraft == null:
		return
	_airspeed(Vector2(200, 125))
	_attitude(Vector2(600, 125))
	_altimeter(Vector2(1000, 125))
	_turn(Vector2(200, 375))
	_heading(Vector2(600, 375))
	_vsi(Vector2(1000, 375))


# ---------------------------------------------------------------- gauges

func _airspeed(c: Vector2) -> void:
	_bezel(c)
	draw_arc(c, R - 7, _asi(33), _asi(85), 24, INK, 6)                       # flap range
	draw_arc(c, R - 14, _asi(44), _asi(129), 32, Color(0.1, 0.75, 0.2), 8)   # normal
	draw_arc(c, R - 14, _asi(129), _asi(163), 16, Color(0.95, 0.8, 0.1), 8)  # caution
	_tick(c, _asi(163), R - 24, R - 2, 4, Color(0.9, 0.1, 0.1))              # never exceed
	for kt in range(40, 181, 10):
		_tick(c, _asi(kt), R - (18 if kt % 20 == 0 else 11), R - 2, 2)
		if kt % 20 == 0:
			_text_at(c + Vector2.from_angle(_asi(kt)) * (R - 38), str(kt), 20)
	_caption(c, "AIRSPEED", "KNOTS")
	_needle(c, _asi(aircraft.ias * 1.94384), R - 10, 4)


func _asi(kt: float) -> float:
	return -PI / 2.0 + TAU * (0.04 + (clampf(kt, 30.0, 180.0) - 40.0) / 140.0 * 0.88)


func _attitude(c: Vector2) -> void:
	_bezel(c)
	var b: Basis = aircraft.global_basis
	var pitch := rad_to_deg(asin(clampf(-b.z.y, -1.0, 1.0)))
	var roll := atan2(-b.x.y, b.y.y)
	var k := 3.0  # pixels per degree of pitch
	var xf := Transform2D(-roll, c)
	var horizon_y := pitch * k

	draw_circle(c, R, Color(0.2, 0.48, 0.85))
	var ground := PackedVector2Array([Vector2(-3 * R, horizon_y), Vector2(3 * R, horizon_y),
		Vector2(3 * R, 4 * R), Vector2(-3 * R, 4 * R)])
	for poly in Geometry2D.intersect_polygons(_circle(c, R), xf * ground):
		draw_colored_polygon(poly, Color(0.5, 0.32, 0.15))

	draw_set_transform_matrix(xf)
	if absf(horizon_y) < R:
		var half := sqrt(R * R - horizon_y * horizon_y)
		draw_line(Vector2(-half, horizon_y), Vector2(half, horizon_y), INK, 2.0, true)
	for p in [-20, -15, -10, -5, 5, 10, 15, 20]:
		var y := (pitch - float(p)) * k
		if absf(y) < R * 0.62:
			var w := 26.0 if p % 10 == 0 else 12.0
			draw_line(Vector2(-w, y), Vector2(w, y), INK, 2.0, true)
	# The bank pointer turns with the horizon.
	draw_colored_polygon(PackedVector2Array([Vector2(0, -R + 3), Vector2(-8, -R + 17), Vector2(8, -R + 17)]), INK)
	draw_set_transform_matrix(Transform2D.IDENTITY)

	for a in [-60, -30, -20, -10, 0, 10, 20, 30, 60]:
		_tick(c, deg_to_rad(a - 90), R, R + 9, 3 if a % 30 == 0 else 2)
	# Fixed miniature aircraft.
	draw_line(c + Vector2(-62, 0), c + Vector2(-22, 0), ORANGE, 5.0, true)
	draw_line(c + Vector2(22, 0), c + Vector2(62, 0), ORANGE, 5.0, true)
	draw_line(c + Vector2(-22, 0), c + Vector2(-22, 8), ORANGE, 5.0, true)
	draw_line(c + Vector2(22, 0), c + Vector2(22, 8), ORANGE, 5.0, true)
	draw_circle(c, 5, ORANGE)


func _altimeter(c: Vector2) -> void:
	_bezel(c)
	var ft: float = aircraft.global_position.y * 3.28084
	for n in 50:
		_tick(c, -PI / 2.0 + TAU * n / 50.0, R - (16 if n % 5 == 0 else 9), R - 2, 2)
	for n in 10:
		_text_at(c + Vector2.from_angle(-PI / 2.0 + TAU * n / 10.0) * (R - 34), str(n), 24)
	_caption(c, "ALT", "%05d FT" % maxi(int(ft), 0))
	_needle(c, -PI / 2.0 + TAU * fposmod(ft, 10000.0) / 10000.0, R * 0.5, 8)  # thousands
	_needle(c, -PI / 2.0 + TAU * fposmod(ft, 1000.0) / 1000.0, R - 12, 4)    # hundreds


func _turn(c: Vector2) -> void:
	_bezel(c)
	# Standard rate (3°/s, a 2-minute full turn) shows as a 20° tilt.
	var rate := -rad_to_deg(aircraft.angular_velocity.y)
	var tilt := deg_to_rad(clampf(rate / 3.0 * 20.0, -40.0, 40.0))
	for a in [0.0, 20.0, 160.0, 180.0]:
		_tick(c, deg_to_rad(a), R - 22, R - 4, 4)
	_text_at(c + Vector2(-R + 22, 38), "L", 20)
	_text_at(c + Vector2(R - 22, 38), "R", 20)
	draw_set_transform(c, tilt)
	draw_line(Vector2(-70, 0), Vector2(70, 0), INK, 5.0, true)
	draw_line(Vector2(0, -8), Vector2(0, -24), INK, 4.0, true)
	draw_circle(Vector2.ZERO, 9, INK)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	# Slip/skid ball, which settles toward the apparent gravity.
	var tube := Rect2(c + Vector2(-52, 46), Vector2(104, 22))
	draw_rect(tube, Color(0.85, 0.85, 0.78))
	draw_line(c + Vector2(-12, 46), c + Vector2(-12, 68), FACE, 2)
	draw_line(c + Vector2(12, 46), c + Vector2(12, 68), FACE, 2)
	var ball_x := clampf(-aircraft.lateral_g * 160.0, -41.0, 41.0)
	draw_circle(c + Vector2(ball_x, 57), 10, FACE)
	_text_at(c + Vector2(0, -58), "TURN COORDINATOR", 13, DIM)
	_text_at(c + Vector2(0, 88), "2 MIN", 13, DIM)


func _heading(c: Vector2) -> void:
	_bezel(c)
	var hdg: float = aircraft.heading_deg()
	for d in range(0, 360, 5):
		var a := deg_to_rad(d - hdg) - PI / 2.0
		_tick(c, a, R - (16 if d % 10 == 0 else 8), R - 2, 2)
		if d % 30 == 0:
			var label: String = {0: "N", 90: "E", 180: "S", 270: "W"}.get(d, str(d / 10))
			draw_set_transform(c, a + PI / 2.0)
			draw_string(_font, Vector2(-30, -R + 44), label, HORIZONTAL_ALIGNMENT_CENTER, 60, 22, INK)
			draw_set_transform_matrix(Transform2D.IDENTITY)
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -R + 2), c + Vector2(-7, -R - 10), c + Vector2(7, -R - 10)]), ORANGE)
	draw_line(c + Vector2(0, -30), c + Vector2(0, 30), ORANGE, 4.0, true)
	draw_line(c + Vector2(-26, -4), c + Vector2(26, -4), ORANGE, 4.0, true)
	draw_line(c + Vector2(-11, 24), c + Vector2(11, 24), ORANGE, 3.0, true)


func _vsi(c: Vector2) -> void:
	_bezel(c)
	for f in range(-2000, 2001, 100):
		var big := f % 500 == 0
		_tick(c, _vs(f), R - (18 if big else 9), R - 2, 3 if big else 2)
		if big and f != 0:
			_text_at(c + Vector2.from_angle(_vs(f)) * (R - 36), str(absi(f) / 100), 20)
	_text_at(c + Vector2.from_angle(_vs(0)) * (R - 34), "0", 22)
	_text_at(c + Vector2(18, -30), "UP", 14, DIM)
	_text_at(c + Vector2(18, 32), "DN", 14, DIM)
	_caption(c, "VERT SPEED", "100 FT/MIN")
	_needle(c, _vs(aircraft.linear_velocity.y * 196.85), R - 10, 4)


func _vs(fpm: float) -> float:
	return PI + clampf(fpm, -2000.0, 2000.0) / 2000.0 * deg_to_rad(170.0)


func _tach(c: Vector2) -> void:
	_bezel(c)
	draw_arc(c, R - 14, _rpm(2100), _rpm(2700), 24, Color(0.1, 0.75, 0.2), 10)
	_tick(c, _rpm(2700), R - 26, R - 2, 5, Color(0.9, 0.1, 0.1))
	for k in range(0, 36, 5):
		_tick(c, _rpm(k * 100), R - (20 if k % 10 == 0 else 12), R - 2, 3)
		if k % 5 == 0:
			_text_at(c + Vector2.from_angle(_rpm(k * 100)) * (R - 40), str(k), 24)
	_caption(c, "RPM", "x100")
	var rpm: float = aircraft.engine_rpm if aircraft else 0.0
	_needle(c, _rpm(rpm), R - 10, 5)


func _rpm(rpm: float) -> float:
	# 0 at lower left, 3500 at lower right, sweeping 270° clockwise.
	return deg_to_rad(135.0) + clampf(rpm, 0.0, 3500.0) / 3500.0 * deg_to_rad(270.0)


# ---------------------------------------------------------------- helpers

func _bezel(c: Vector2) -> void:
	draw_circle(c, R + 12, Color(0.2, 0.2, 0.21))
	draw_circle(c, R + 12, Color(0.05, 0.05, 0.05), false, 2.0, true)
	draw_circle(c, R, FACE)


func _tick(c: Vector2, a: float, r0: float, r1: float, w: float, col := INK) -> void:
	var d := Vector2.from_angle(a)
	draw_line(c + d * r0, c + d * r1, col, w, true)


func _needle(c: Vector2, a: float, length: float, w: float) -> void:
	draw_line(c - Vector2.from_angle(a) * 14.0, c + Vector2.from_angle(a) * length, INK, w, true)
	draw_circle(c, 7, Color(0.18, 0.18, 0.18))


func _text_at(p: Vector2, text: String, font_size: int, col := INK) -> void:
	draw_string(_font, p + Vector2(-110, font_size * 0.36), text, HORIZONTAL_ALIGNMENT_CENTER, 220, font_size, col)


func _caption(c: Vector2, top: String, bottom: String) -> void:
	_text_at(c + Vector2(0, -36), top, 13, DIM)
	_text_at(c + Vector2(0, 40), bottom, 13, DIM)


func _circle(c: Vector2, r: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for k in 48:
		pts.append(c + Vector2.from_angle(TAU * k / 48.0) * r)
	return pts
