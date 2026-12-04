extends Control
## Cockpit instruments, drawn with the 2D canvas API. The airframe renders each one into
## a SubViewport that is mapped onto the instrument panel. Modes:
##   sixpack  airspeed · attitude · altimeter / turn coordinator · heading · vertical speed
##   tach     tachometer
##   clock    analogue clock (local time)
##   engine   fuel left and right, oil temperature and pressure, EGT, suction
##   radio    audio panel, GPS, COM/NAV, autopilot and transponder
##   annun    warning lights, flap position and trim
##   compass  the wet compass card
##   turbo    the twin turboprop's engine column: torque, ITT, prop rpm and gas generator
##            speed, left and right
##   pfd      the jet's primary flight display: attitude, speed and altitude tapes,
##            vertical speed, heading, autopilot modes
##   mfd      the jet's multi-function display: engines, fuel, flaps and gear, and a
##            heading-up moving map with terrain and airports
##   standby  the jet's small standby attitude, airspeed and altitude display

var aircraft: Node  # Aircraft. Left untyped so the airframe also loads in the editor.
var mode := "sixpack"

const R := 108.0
const BG := Color(0.12, 0.12, 0.13)
const FACE := Color(0.03, 0.03, 0.035)
const INK := Color(0.95, 0.95, 0.92)
const DIM := Color(1, 1, 1, 0.55)
const ORANGE := Color(1.0, 0.6, 0.1)

const LCD := Color(0.35, 1.0, 0.45)
const AMBER := Color(1.0, 0.68, 0.2)

var _font: Font
var _mono: Font
var _fuel := [24.0, 24.0]  # US gallons in each tank
var _oil_temp := 120.0     # °F (piston), °C (turbine)
var _fuel_init := false
var _trend := 0.0          # airspeed trend, kt per second
var _last_ias := -1.0
var _map_tex: ImageTexture
var _map_centre := Vector2.INF   # where the terrain map was sampled (absolute x, z)
var _map_metres := 0.0           # its width in metres
var _map_timer := 0.0


func _ready() -> void:
	_font = ThemeDB.fallback_font
	var mono := SystemFont.new()
	mono.font_names = PackedStringArray(["DejaVu Sans Mono", "Liberation Mono", "Noto Sans Mono", "monospace"])
	mono.font_weight = 600
	_mono = mono


func _process(delta: float) -> void:
	if aircraft and _fuel_init == false:
		_fuel_init = true
		if aircraft.engine_type == "turboprop":
			_fuel = [1500.0, 1500.0]   # pounds a side
		elif aircraft.engine_type == "jet":
			_fuel = [1200.0, 1200.0]
	if aircraft and mode in ["engine", "mfd"] and aircraft.engine_type != "piston":
		# Each engine burns from its own wing tank.
		for k in 2:
			_fuel[k] = maxf(_fuel[k] - aircraft.fuel_flow * delta / 3600.0, 0.0)
		_oil_temp = lerpf(_oil_temp, 60.0 + aircraft.n1 * 0.25, 1.0 - exp(-delta / 90.0))
	elif aircraft and mode == "engine":
		# Fuel burn (about 8.5 gal/h at cruise, from both tanks) and oil warming up.
		var rpm: float = aircraft.engine_rpm
		var burn: float = delta * lerpf(2.0, 9.5, clampf((rpm - 650.0) / 2000.0, 0.0, 1.0)) / 3600.0 / 2.0
		_fuel[0] = maxf(_fuel[0] - burn, 0.0)
		_fuel[1] = maxf(_fuel[1] - burn, 0.0)
		_oil_temp = lerpf(_oil_temp, 150.0 + rpm / 2700.0 * 45.0, 1.0 - exp(-delta / 90.0))
	if aircraft and mode == "pfd":
		var kt: float = aircraft.ias * 1.94384
		if _last_ias >= 0.0 and delta > 0.0:
			_trend = lerpf(_trend, (kt - _last_ias) / delta, 1.0 - exp(-delta / 1.5))
		_last_ias = kt
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	if mode == "tach":
		_tach(size / 2.0)
		return
	if mode == "clock":
		_clock(size / 2.0)
		return
	if aircraft == null:
		return
	match mode:
		"engine":
			if aircraft.engine_type == "turboprop":
				_engine_turboprop()
			else:
				_engine()
			return
		"turbo":
			_turbo()
			return
		"pfd":
			_pfd()
			return
		"mfd":
			_mfd()
			return
		"standby":
			_standby()
			return
		"radio":
			_radio()
			return
		"annun":
			_annunciators()
			return
		"compass":
			_compass()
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
	var v: Array = aircraft.v_speeds
	_asi_max = ceilf((float(v[4]) + 15.0) / 20.0) * 20.0
	draw_arc(c, R - 7, _asi(v[0]), _asi(v[1]), 24, INK, 6)                       # flap range
	draw_arc(c, R - 14, _asi(v[2]), _asi(v[3]), 32, Color(0.1, 0.75, 0.2), 8)    # normal
	draw_arc(c, R - 14, _asi(v[3]), _asi(v[4]), 16, Color(0.95, 0.8, 0.1), 8)    # caution
	_tick(c, _asi(v[4]), R - 24, R - 2, 4, Color(0.9, 0.1, 0.1))                 # never exceed
	var label_step := 20 if _asi_max <= 180.0 else 40
	for kt in range(40, int(_asi_max) + 1, 10):
		_tick(c, _asi(kt), R - (18 if kt % 20 == 0 else 11), R - 2, 2)
		if kt % label_step == 0 and kt <= _asi_max - 30.0:
			_text_at(c + Vector2.from_angle(_asi(kt)) * (R - 36), str(kt), 21)
	_caption(c, "AIRSPEED", "KNOTS")
	_needle(c, _asi(aircraft.ias * 1.94384), R - 10, 4)


var _asi_max := 180.0


func _asi(kt: float) -> float:
	return -PI / 2.0 + TAU * (0.04 + (clampf(kt, 30.0, _asi_max) - 40.0) / (_asi_max - 40.0) * 0.88)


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
		if absf(y) < R * 0.55:
			var w := 24.0 if p % 10 == 0 else 11.0
			draw_line(Vector2(-w, y), Vector2(w, y), INK, 2.0, true)
			if p % 10 == 0:
				draw_string(_font, Vector2(-w - 26, y + 5), str(absi(p)), HORIZONTAL_ALIGNMENT_RIGHT, 22, 13, INK)
				draw_string(_font, Vector2(w + 4, y + 5), str(absi(p)), HORIZONTAL_ALIGNMENT_LEFT, 22, 13, INK)
	# The bank scale ring turns with the horizon too: sky above, ground below, and the
	# sky pointer at its top.
	draw_set_transform_matrix(Transform2D.IDENTITY)
	var ring_in := R * 0.8
	# (In 3° segments, each coloured by which side of the horizon line it lies, in the
	# rolled frame: the line through the ring's centre, as on a real instrument.)
	for seg in 120:
		var a0 := TAU * seg / 120.0
		var a1 := TAU * (seg + 1) / 120.0
		var mid := Vector2.from_angle((a0 + a1) * 0.5)
		var up := mid.rotated(roll).y < 0.0
		draw_colored_polygon(PackedVector2Array([c + Vector2.from_angle(a0) * ring_in, c + Vector2.from_angle(a0) * R,
			c + Vector2.from_angle(a1) * R, c + Vector2.from_angle(a1) * ring_in]),
			Color(0.16, 0.38, 0.7) if up else Color(0.18, 0.12, 0.07))
	draw_set_transform_matrix(xf)
	draw_colored_polygon(PackedVector2Array([Vector2(0, -ring_in + 1), Vector2(-8, -ring_in + 14), Vector2(8, -ring_in + 14)]), ORANGE)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	# Fixed bank marks round the top: 10, 20, 30, 45 (triangles) and 60.
	for a in [-60, -45, -30, -20, -10, 10, 20, 30, 45, 60]:
		var r0 := R - (14.0 if absi(a) % 30 == 0 else 9.0)
		if absi(a) == 45:
			var d := Vector2.from_angle(deg_to_rad(a - 90))
			draw_colored_polygon(PackedVector2Array([c + d * (R - 12), c + d * R + d.orthogonal() * 4, c + d * R - d.orthogonal() * 4]), INK)
		else:
			_tick(c, deg_to_rad(a - 90), r0, R, 3.0 if absi(a) % 30 == 0 else 2.0)
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -R + 14), c + Vector2(-8, -R + 1), c + Vector2(8, -R + 1)]), INK)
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
	_text_at(c + Vector2(0, -40), "ALT", 13, DIM)
	_text_at(c + Vector2(0, -26), "100 FEET", 10, DIM)
	# Kollsman window: the pressure setting, in inches of mercury.
	var kw := Rect2(c + Vector2(30, -11), Vector2(44, 22))
	draw_rect(kw, Color(0.01, 0.01, 0.01))
	draw_rect(kw, Color(0.35, 0.35, 0.36), false, 2.0)
	draw_string(_font, kw.position + Vector2(3, 16), "29.92", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, INK)
	_text_at(c + Vector2(0, 46), "CALIBRATED TO", 9, DIM)
	_text_at(c + Vector2(0, 57), "20,000 FEET", 9, DIM)
	# Ten-thousands: a thin pointer with a triangle at its tip, reaching the dial's edge.
	var a10 := -PI / 2.0 + TAU * fposmod(ft, 100000.0) / 100000.0
	var d10 := Vector2.from_angle(a10)
	draw_line(c, c + d10 * (R - 6), INK, 1.5, true)
	draw_colored_polygon(PackedVector2Array([c + d10 * (R - 2), c + d10 * (R - 16) + d10.orthogonal() * 6,
		c + d10 * (R - 16) - d10.orthogonal() * 6]), INK)
	_needle(c, -PI / 2.0 + TAU * fposmod(ft, 10000.0) / 10000.0, R * 0.52, 7)  # thousands
	_needle(c, -PI / 2.0 + TAU * fposmod(ft, 1000.0) / 1000.0, R - 12, 3.5)    # hundreds


func _turn(c: Vector2) -> void:
	_bezel(c)
	# Standard rate (3°/s, a 2-minute full turn) shows as a 20° tilt.
	var rate := -rad_to_deg(aircraft.angular_velocity.y)
	var tilt := deg_to_rad(clampf(rate / 3.0 * 20.0, -40.0, 40.0))
	# Level marks, and the standard-rate marks 20° below them.
	for a in [0.0, 20.0, 160.0, 180.0]:
		_tick(c, deg_to_rad(a), R - 20, R - 3, 5)
	_text_at(c + Vector2(-R + 24, 44), "L", 19)
	_text_at(c + Vector2(R - 24, 44), "R", 19)
	# The little aeroplane, seen from behind: wings, fuselage and fin.
	draw_set_transform(c, tilt)
	draw_colored_polygon(PackedVector2Array([Vector2(-72, -3), Vector2(-12, -5), Vector2(12, -5), Vector2(72, -3),
		Vector2(72, 3), Vector2(12, 4), Vector2(-12, 4), Vector2(-72, 3)]), INK)
	draw_circle(Vector2.ZERO, 11, INK)
	draw_colored_polygon(PackedVector2Array([Vector2(-4, -8), Vector2(-2, -26), Vector2(2, -26), Vector2(4, -8)]), INK)
	draw_colored_polygon(PackedVector2Array([Vector2(-20, -10), Vector2(20, -10), Vector2(18, -6), Vector2(-18, -6)]), INK)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	_text_at(c + Vector2(0, 30), "D.C. ELEC.", 9, DIM)
	# Slip/skid ball, which settles toward the apparent gravity.
	var tube := Rect2(c + Vector2(-52, 46), Vector2(104, 22))
	draw_rect(tube, Color(0.85, 0.85, 0.78))
	draw_line(c + Vector2(-12, 46), c + Vector2(-12, 68), FACE, 2)
	draw_line(c + Vector2(12, 46), c + Vector2(12, 68), FACE, 2)
	var ball_x := clampf(-aircraft.lateral_g * 160.0, -41.0, 41.0)
	draw_circle(c + Vector2(ball_x, 57), 10, FACE)
	_text_at(c + Vector2(0, -56), "TURN COORDINATOR", 12, DIM)
	_text_at(c + Vector2(0, 82), "2 MIN", 12, DIM)
	_text_at(c + Vector2(0, 94), "NO PITCH INFORMATION", 8, DIM)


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
	# Lubber line at the top and white marks every 45° on the fixed bezel ring.
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -R + 16), c + Vector2(-7, -R + 1), c + Vector2(7, -R + 1)]), ORANGE)
	for k in range(1, 8):
		var d := Vector2.from_angle(-PI / 2.0 + TAU * k / 8.0)
		draw_colored_polygon(PackedVector2Array([c + d * (R - 2), c + d * (R + 9) + d.orthogonal() * 5, c + d * (R + 9) - d.orthogonal() * 5]), INK)
	# The aeroplane in the middle, pointing up the lubber line.
	var plane := PackedVector2Array([Vector2(0, -34), Vector2(4, -26), Vector2(4, -8), Vector2(30, 2), Vector2(30, 7),
		Vector2(4, 3), Vector2(3, 22), Vector2(12, 28), Vector2(12, 32), Vector2(0, 30), Vector2(-12, 32),
		Vector2(-12, 28), Vector2(-3, 22), Vector2(-4, 3), Vector2(-30, 7), Vector2(-30, 2), Vector2(-4, -8), Vector2(-4, -26)])
	var pts := PackedVector2Array()
	for q in plane:
		pts.append(c + q)
	draw_colored_polygon(pts, ORANGE)


func _vsi(c: Vector2) -> void:
	_bezel(c)
	for f in range(-2000, 2001, 100):
		var big := f % 500 == 0
		_tick(c, _vs(f), R - (18 if big else 9), R - 2, 3 if big else 2)
		if big and f != 0:
			_text_at(c + Vector2.from_angle(_vs(f)) * (R - 36), str(absi(f) / 100), 20)
	_text_at(c + Vector2.from_angle(_vs(0)) * (R - 34), "0", 22)
	_text_at(c + Vector2(-46, -26), "UP", 13, DIM)
	_text_at(c + Vector2(-46, 28), "DN", 13, DIM)
	_text_at(c + Vector2(22, -22), "VERTICAL SPEED", 10, DIM)
	_text_at(c + Vector2(22, 24), "100 FT PER MIN", 10, DIM)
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


func _clock(c: Vector2) -> void:
	_bezel(c)
	for n in 60:
		_tick(c, -PI / 2.0 + TAU * n / 60.0, R - (16 if n % 5 == 0 else 8), R - 2, 3 if n % 5 == 0 else 1)
	for h in range(1, 13):
		_text_at(c + Vector2.from_angle(-PI / 2.0 + TAU * h / 12.0) * (R - 32), str(h), 22)
	_text_at(c + Vector2(0, 40), "CLOCK", 13, DIM)
	var t := Time.get_time_dict_from_system()
	var sec: float = t.second
	var mins: float = t.minute + sec / 60.0
	var hrs: float = fmod(t.hour, 12.0) + mins / 60.0
	_needle(c, -PI / 2.0 + TAU * hrs / 12.0, R * 0.5, 7)
	_needle(c, -PI / 2.0 + TAU * mins / 60.0, R - 18, 4)
	_needle(c, -PI / 2.0 + TAU * sec / 60.0, R - 8, 2)


func _engine() -> void:
	# Six small gauges in a row, as in the engine cluster of a light aircraft.
	var rpm: float = aircraft.engine_rpm
	var pwr := clampf((rpm - 650.0) / 2000.0, 0.0, 1.0)
	var oil_p := clampf(25.0 + rpm / 2700.0 * 55.0, 0.0, 115.0)
	var egt := 0.25 + pwr * 0.6
	var w := size.x / 6.0
	var h := size.y
	var specs := [
		["FUEL L", "GAL", _fuel[0] / 26.0, [[0.0, 0.08, Color(0.9, 0.15, 0.1)]], ["0", "26"]],
		["FUEL R", "GAL", _fuel[1] / 26.0, [[0.0, 0.08, Color(0.9, 0.15, 0.1)]], ["0", "26"]],
		["OIL T", "°F", (_oil_temp - 75.0) / 175.0, [[0.43, 0.94, Color(0.1, 0.75, 0.2)]], ["", "H"]],
		["OIL P", "PSI", oil_p / 115.0, [[0.43, 0.78, Color(0.1, 0.75, 0.2)]], ["", "H"]],
		["EGT", "", egt, [], ["", ""]],
		["VAC", "IN HG", 0.55 if rpm > 500.0 else 0.0, [[0.35, 0.75, Color(0.1, 0.75, 0.2)]], ["", ""]],
	]
	_engine_row(specs, w, h)


## A row of small engine gauges: [title, unit, value 0..1, bands, end labels] each.
func _engine_row(specs: Array, w: float, h: float) -> void:
	for k in specs.size():
		var sp: Array = specs[k]
		var c := Vector2(w * (k + 0.5), h * 0.58)
		var r := minf(w * 0.42, h * 0.5)
		draw_rect(Rect2(c.x - r - 6, c.y - r * 0.95, 2 * r + 12, r * 1.6), Color(0.03, 0.03, 0.035))
		draw_rect(Rect2(c.x - r - 6, c.y - r * 0.95, 2 * r + 12, r * 1.6), Color(0.25, 0.25, 0.26), false, 3.0)
		# A 100° arc, left to right.
		var a0 := deg_to_rad(-140.0)
		var a1 := deg_to_rad(-40.0)
		draw_arc(c, r * 0.8, a0, a1, 24, INK, 2.0, true)
		for band in sp[3]:
			draw_arc(c, r * 0.72, lerpf(a0, a1, band[0]), lerpf(a0, a1, band[1]), 12, band[2], 7.0, true)
		for t in 5:
			_tick(c, lerpf(a0, a1, t / 4.0), r * 0.68, r * 0.84, 2)
		_text_at(c + Vector2(-r * 0.62, -r * 0.18), sp[4][0], 15)
		_text_at(c + Vector2(r * 0.62, -r * 0.18), sp[4][1], 15)
		_text_at(c + Vector2(0, r * 0.3), sp[0], 14, DIM)
		_text_at(c + Vector2(0, r * 0.52), sp[1], 11, DIM)
		var a := lerpf(a0, a1, clampf(sp[2], 0.0, 1.0))
		_needle(c, a, r * 0.86, 2.0)


func _radio() -> void:
	var W := size.x
	var ap = aircraft.autopilot
	var y := 0.0
	# Audio panel: a row of push buttons.
	y = _unit(y, 80.0)
	var labels := ["COM1", "COM2", "NAV1", "MKR", "SPKR", "ICS"]
	for k in labels.size():
		var r := Rect2(28 + k * (W - 56) / 6.0, y - 62, (W - 56) / 6.0 - 10, 44)
		draw_rect(r, Color(0.16, 0.16, 0.17))
		var lit := k == 0 or k == 4
		draw_rect(Rect2(r.position + Vector2(8, 6), Vector2(r.size.x - 16, 5)), LCD if lit else Color(0.1, 0.2, 0.1))
		_text_at(r.get_center() + Vector2(0, 6), labels[k], 15, INK)

	# GPS: destination, distance, bearing, ground speed and time en route.
	var top := y + 6
	y = _unit(y, 330.0)
	var scr := Rect2(30, top + 34, W - 60, 330 - 70)
	draw_rect(scr, Color(0.02, 0.05, 0.04))
	_text_at(Vector2(W / 2, top + 18), "GPS", 15, DIM)
	var v: Vector3 = aircraft.linear_velocity
	var gs := Vector2(v.x, v.z).length() * 1.94384
	var trk := fposmod(rad_to_deg(atan2(v.x, -v.z)), 360.0)
	var info: Dictionary = ap.destination_info()
	var lx := scr.position.x + 20
	if info.is_empty():
		_lcd(Vector2(lx, scr.position.y + 50), "NO DESTINATION", 30, AMBER)
		_lcd(Vector2(lx, scr.position.y + 95), "PRESS N OR USE MAP", 22, LCD * Color(1, 1, 1, 0.7))
		_lcd(Vector2(lx, scr.position.y + 170), "GS  %3d KT" % roundi(gs), 30, LCD)
		_lcd(Vector2(lx, scr.position.y + 215), "TRK %03d°" % (roundi(trk) % 360), 30, LCD)
	else:
		var nm: float = info.distance / 1852.0
		_lcd(Vector2(lx, scr.position.y + 50), "→ %s" % info.icao, 36, Color(1, 0.4, 0.9))
		_lcd(Vector2(lx + 190, scr.position.y + 50), info.name.to_upper().substr(0, 10), 22, LCD)
		_lcd(Vector2(lx, scr.position.y + 105), "DIS %5.1f NM" % nm, 30, LCD)
		_lcd(Vector2(lx, scr.position.y + 150), "BRG %03d°  TRK %03d°" % [roundi(info.bearing) % 360, roundi(trk) % 360], 26, LCD)
		var ete := "--:--"
		if gs > 20.0:
			var mins := nm / gs * 60.0
			ete = "%d:%02d" % [int(mins), int(fmod(mins, 1.0) * 60.0)]
		_lcd(Vector2(lx, scr.position.y + 195), "GS %3d KT  ETE %s" % [roundi(gs), ete], 26, LCD)
		if ap.route_msa_ft > 0:
			_lcd(Vector2(lx, scr.position.y + 238), "MSA %d FT" % ap.route_msa_ft, 22, AMBER)

	# COM / NAV radio with active and standby frequencies.
	top = y + 6
	y = _unit(y, 140.0)
	for row in 2:
		var ry := top + 40 + row * 56
		_text_at(Vector2(60, ry - 4), ["COM", "NAV"][row], 15, DIM)
		draw_rect(Rect2(100, ry - 30, W - 130, 46), Color(0.02, 0.05, 0.04))
		_lcd(Vector2(114, ry + 4), ["122.475", "110.500"][row], 32, LCD)
		_lcd(Vector2(W - 210, ry + 4), ["121.500", "114.200"][row], 28, LCD * Color(1, 1, 1, 0.55))

	# Autopilot: mode annunciation, heading bug and altitude preselect.
	top = y + 6
	y = _unit(y, 140.0)
	_text_at(Vector2(W / 2, top + 16), "AUTOPILOT", 15, DIM)
	var lcd := Rect2(30, top + 30, W - 60, 60)
	draw_rect(lcd, Color(0.02, 0.05, 0.04))
	if ap.engaged:
		var lat: String = ap.lateral
		var vert := "ALT"
		if lat == "APR" and not ap.approach.is_empty():
			lat = "APR" if ap.approach_phase in ["POSN", "OUTB"] else "LOC"
			vert = {"GS": "GS", "LAND": "LND", "FLARE": "FLR", "ROLL": "RLL"}.get(ap.approach_phase, "ALT")
		_lcd(lcd.position + Vector2(16, 42), "AP", 32, LCD)
		_lcd(lcd.position + Vector2(90, 42), lat, 32, LCD)
		_lcd(lcd.position + Vector2(180, 42), vert, 32, LCD)
		var right := "%03d°" % (roundi(ap.heading_bug) % 360)
		if ap.lateral == "NAV":
			right = "%s" % ap.destination_info().get("icao", "")
		elif ap.lateral == "APR" and not ap.approach.is_empty():
			right = "%s%s" % [ap.approach.icao, ap.approach.runway]
		_lcd(lcd.position + Vector2(280, 42), "%s %5d" % [right, ap.altitude_ft()], 26, AMBER)
	else:
		_lcd(lcd.position + Vector2(16, 42), "AP OFF", 32, LCD * Color(1, 1, 1, 0.35))
	if ap.autothrottle:
		_lcd(lcd.position + Vector2(lcd.size.x - 120, 18), "A/T %3d" % roundi(ap.speed_target_kt), 18, AMBER)
	var buttons := ["AP", "HDG", "NAV", "APR", "ALT", "UP", "DN"]
	for k in buttons.size():
		var r := Rect2(30 + k * (W - 60) / 7.0, top + 98, (W - 60) / 7.0 - 8, 30)
		draw_rect(r, Color(0.16, 0.16, 0.17))
		_text_at(r.get_center(), buttons[k], 14, INK)

	# Transponder: the VFR code (7000 in Europe, 1200 in the Americas), mode C.
	top = y + 6
	y = _unit(y, 100.0)
	_text_at(Vector2(80, top + 50), "XPDR", 15, DIM)
	draw_rect(Rect2(130, top + 22, W - 160, 50), Color(0.02, 0.05, 0.04))
	var fl := roundi(aircraft.global_position.y * 3.28084 / 100.0)
	_lcd(Vector2(146, top + 60), "%s  ALT  FL%03d" % [_squawk(), maxi(fl, 0)], 28, LCD)
	var reply := int(Time.get_ticks_msec() / 400) % 5 == 0
	_lcd(Vector2(W - 70, top + 60), "R" if reply else " ", 28, AMBER)


## One radio in the stack: a plate with screws. Returns the y below it.
func _unit(y: float, h: float) -> float:
	var r := Rect2(8, y + 6, size.x - 16, h - 6)
	draw_rect(r, Color(0.07, 0.07, 0.075))
	draw_rect(r, Color(0.22, 0.22, 0.23), false, 2.0)
	for sx in [r.position.x + 12, r.end.x - 12]:
		for sy in [r.position.y + 12, r.end.y - 12]:
			draw_circle(Vector2(sx, sy), 4, Color(0.4, 0.4, 0.42))
	return y + h


func _lcd(p: Vector2, text: String, font_size: int, col: Color) -> void:
	draw_string(_mono, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)


func _annunciators() -> void:
	var W := size.x
	var rpm: float = aircraft.engine_rpm
	var turbine: bool = aircraft.engine_type != "piston"
	var down: bool = aircraft.n1 < aircraft.idle_n1 * 0.8 if turbine else rpm < 500.0
	var blink := int(Time.get_ticks_msec() / 300) % 2 == 0
	var lights := [
		["OIL PRESS", down, Color(1, 0.15, 0.1)],
		["FUEL PRESS" if turbine else "LOW VAC", down, AMBER],
		["GEAR DN" if aircraft.gear_position >= 1.0 else "GEAR",
			aircraft.retractable and (aircraft.gear_position > 0.0),
			Color(0.2, 0.9, 0.3) if aircraft.gear_position >= 1.0 else Color(1, 0.15, 0.1)]
			if aircraft.retractable else ["VOLTS", false, Color(1, 0.15, 0.1)],
		["STALL", aircraft.stalled and not aircraft.on_ground and blink, Color(1, 0.15, 0.1)],
		["AP", aircraft.autopilot.engaged, LCD],
		["FLAPS", aircraft.flap_position > 0.05, AMBER],
	]
	for k in lights.size():
		var l: Array = lights[k]
		var r := Rect2(14 + (k % 2) * (W - 28) / 2.0, 14 + (k / 2) * 52, (W - 28) / 2.0 - 8, 44)
		var col: Color = l[2] if l[1] else Color(0.12, 0.12, 0.12)
		draw_rect(r, col.darkened(0.15) if l[1] else col)
		draw_rect(r, Color(0.02, 0.02, 0.02), false, 2.0)
		_text_at(r.get_center(), l[0], 17, Color(0.05, 0.05, 0.05) if l[1] else Color(0.4, 0.4, 0.4))

	# Flap position: a slot with marks at 0, 10, 20 and 30 degrees.
	var top := 190.0
	var fx := W * 0.28
	draw_rect(Rect2(fx - 10, top, 20, 220), Color(0.02, 0.02, 0.02))
	var table: Array = aircraft.flap_deg
	var fp: float = aircraft.flap_position
	var i := mini(int(fp), table.size() - 2)
	var deg_now: float = lerpf(table[i], table[i + 1], fp - i)
	var full: float = table[-1]
	for d: float in table:
		var yy: float = top + 10 + d / full * 200.0
		draw_line(Vector2(fx + 14, yy), Vector2(fx + 30, yy), INK, 2.0)
		_lcd(Vector2(fx + 36, yy + 8), "%d°" % roundi(d) if d > 0 else "UP", 20, INK)
	var py := top + 10 + deg_now / full * 200.0
	draw_colored_polygon(PackedVector2Array([Vector2(fx - 12, py - 9), Vector2(fx + 12, py), Vector2(fx - 12, py + 9)]), ORANGE)
	_text_at(Vector2(fx + 10, top + 245), "FLAPS", 16, DIM)

	# Elevator trim.
	var tx := W * 0.75
	draw_rect(Rect2(tx - 10, top, 20, 220), Color(0.02, 0.02, 0.02))
	draw_rect(Rect2(tx - 10, top + 100, 20, 20), Color(0.1, 0.55, 0.2))
	_text_at(Vector2(tx, top - 12), "NOSE DN", 14, DIM)
	_text_at(Vector2(tx, top + 234), "NOSE UP", 14, DIM)
	var ty := top + 110 + clampf(aircraft.trim, -1.0, 1.0) * 100.0
	draw_colored_polygon(PackedVector2Array([Vector2(tx + 14, ty - 9), Vector2(tx - 12, ty), Vector2(tx + 14, ty + 9)]), INK)
	_text_at(Vector2(tx, top + 258), "TRIM", 16, DIM)


# ---------------------------------------------------------------- turbine engines

## A round engine gauge sweeping 240° (lower left to lower right): range vmin..vmax,
## numbers at `labels`, coloured `bands` [[from, to, colour]] and a red line.
func _dial(c: Vector2, r: float, title: String, unit: String, value: float, vmin: float, vmax: float,
		labels: Array, bands: Array, red: float, scale := 1.0) -> void:
	draw_circle(c, r + 6, Color(0.03, 0.03, 0.03))
	draw_circle(c, r, FACE)
	var ang := func(v: float) -> float:
		return deg_to_rad(150.0 + clampf((v - vmin) / (vmax - vmin), 0.0, 1.04) * 240.0)
	for b in bands:
		draw_arc(c, r - 9, ang.call(b[0]), ang.call(b[1]), 16, b[2], 7.0, true)
	var steps := 24
	for k in steps + 1:
		var v := lerpf(vmin, vmax, float(k) / steps)
		_tick(c, ang.call(v), r - (14.0 if k % 4 == 0 else 8.0), r - 2, 2.0)
	for l in labels:
		_text_at(c + Vector2.from_angle(ang.call(l)) * (r - 28), str(roundi(l / scale)), 17)
	if red > 0.0:
		_tick(c, ang.call(red), r - 20, r, 4.0, Color(0.95, 0.1, 0.1))
	_text_at(c + Vector2(0, r * 0.32), title, 13, DIM)
	_text_at(c + Vector2(0, r * 0.52), unit, 10, DIM)
	_needle(c, ang.call(value), r - 8, 3.0)


## The turboprop's engine column: four rows, left engine and right engine side by side.
func _turbo() -> void:
	var a = aircraft
	var green := Color(0.1, 0.75, 0.2)
	var rows := [
		["TORQUE", "FT-LB x100", a.torque, 0.0, 2500.0, [0.0, 500.0, 1000.0, 1500.0, 2000.0, 2500.0], [[400.0, 2230.0, green]], 2230.0, 100.0],
		["ITT", "°C x100", a.itt, 200.0, 1000.0, [200.0, 400.0, 600.0, 800.0, 1000.0], [[400.0, 800.0, green]], 805.0, 100.0],
		["PROP", "RPM x100", a.engine_rpm, 0.0, 2400.0, [0.0, 600.0, 1200.0, 1800.0, 2400.0], [[1600.0, 2000.0, green]], 2000.0, 100.0],
		["TURBINE", "% RPM", a.n1, 0.0, 110.0, [0.0, 20.0, 40.0, 60.0, 80.0, 100.0], [[62.0, 101.5, green]], 101.5, 1.0],
	]
	for row in rows.size():
		var sp: Array = rows[row]
		for col in 2:
			# (The two engines never read quite the same.)
			var v: float = float(sp[2]) * (1.0 if col == 0 else 1.006) + (0.0 if col == 0 else 0.3)
			_dial(Vector2(100 + 200 * col, 125 + 250 * row), 82, sp[0], sp[1], v, sp[3], sp[4], sp[5], sp[6], sp[7], sp[8])
	_text_at(Vector2(100, 994), "L", 14, DIM)
	_text_at(Vector2(300, 994), "R", 14, DIM)


## The turboprop's lower row: fuel each side, oil pressure and oil temperature.
func _engine_turboprop() -> void:
	var a = aircraft
	var running: bool = a.n1 > a.idle_n1 * 0.8
	var oil_p: float = (90.0 + float(a.n1) * 0.35) if running else 0.0
	var w := size.x / 6.0
	var h := size.y
	var g := Color(0.1, 0.75, 0.2)
	var specs := [
		["FUEL L", "LBS x100", _fuel[0] / 2000.0, [[0.0, 0.08, Color(0.9, 0.15, 0.1)]], ["0", "20"]],
		["FUEL R", "LBS x100", _fuel[1] / 2000.0, [[0.0, 0.08, Color(0.9, 0.15, 0.1)]], ["0", "20"]],
		["OIL P L", "PSI", oil_p / 200.0, [[0.525, 0.675, g]], ["0", "200"]],
		["OIL P R", "PSI", (oil_p + 1.5) / 200.0, [[0.525, 0.675, g]], ["0", "200"]],
		["OIL T L", "°C", (_oil_temp + 40.0) / 190.0, [[0.26, 0.73, g]], ["", "150"]],
		["OIL T R", "°C", (_oil_temp + 42.0) / 190.0, [[0.26, 0.73, g]], ["", "150"]],
	]
	_engine_row(specs, w, h)


# ---------------------------------------------------------------- glass cockpit

const MAGENTA := Color(0.95, 0.3, 0.95)
const CYAN := Color(0.25, 0.9, 1.0)
const SKY := Color(0.16, 0.42, 0.86)
const EARTH := Color(0.46, 0.3, 0.12)


## The part of a convex polygon on the side of a line (through p) that n points to.
func _clip(poly: PackedVector2Array, p: Vector2, n: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in poly.size():
		var a := poly[k]
		var b := poly[(k + 1) % poly.size()]
		var da := (a - p).dot(n)
		var db := (b - p).dot(n)
		if da >= 0.0:
			out.append(a)
		if (da >= 0.0) != (db >= 0.0):
			out.append(a.lerp(b, da / (da - db)))
	return out


func _mono_at(p: Vector2, text: String, font_size: int, col: Color, align := HORIZONTAL_ALIGNMENT_CENTER, width := 0.0) -> void:
	var w := width if width > 0.0 else _mono.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var x := p.x - w * 0.5 if align == HORIZONTAL_ALIGNMENT_CENTER else (p.x - w if align == HORIZONTAL_ALIGNMENT_RIGHT else p.x)
	draw_string(_mono, Vector2(x, p.y + font_size * 0.36), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)


## Sky and ground for an attitude display, clipped to `rect`, horizon through centre c.
func _horizon(rect: Rect2, c: Vector2, pitch: float, roll: float, k: float) -> Transform2D:
	var xf := Transform2D(-roll, c)
	var box := PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)])
	draw_colored_polygon(box, SKY)
	var p := xf * Vector2(0, pitch * k)
	var n := xf.basis_xform(Vector2(0, 1))
	var ground := _clip(box, p, n)
	if ground.size() >= 3:
		draw_colored_polygon(ground, EARTH)
	var along := xf.basis_xform(Vector2(1, 0))
	var line := _clip(_clip(box, p - n * 1.5, n), p + n * 1.5, -n)
	if line.size() >= 3:
		draw_colored_polygon(line, INK)
	return xf


func _pitch_roll() -> Vector2:
	var b: Basis = aircraft.global_basis
	return Vector2(rad_to_deg(asin(clampf(-b.z.y, -1.0, 1.0))), atan2(-b.x.y, b.y.y))


func _pfd() -> void:
	var a = aircraft
	var ap = a.autopilot
	var W := size.x
	var pr := _pitch_roll()
	var pitch := pr.x
	var roll := pr.y
	var c := Vector2(W / 2.0, 300.0)
	var k := 7.0  # px per degree
	var xf := _horizon(Rect2(0, 44, W, 516), c, pitch, roll, k)

	# Pitch ladder, within a circle round the centre.
	draw_set_transform_matrix(xf)
	for p10 in range(-80, 81, 25):
		var pd := p10 / 10.0
		if is_zero_approx(pd):
			continue
		var y := (pitch - pd) * k
		if absf(y) > 170.0:
			continue
		var big := p10 % 100 == 0
		var w := 90.0 if big else (45.0 if p10 % 50 == 0 else 22.0)
		draw_line(Vector2(-w, y), Vector2(w, y), INK, 2.0, true)
		if big:
			_mono_at(Vector2(-w - 26, y), str(absi(p10 / 10)), 20, INK)
			_mono_at(Vector2(w + 26, y), str(absi(p10 / 10)), 20, INK)
	# Roll pointer and slip/skid brick, turning with the horizon.
	var rr := 190.0
	draw_colored_polygon(PackedVector2Array([Vector2(0, -rr + 2), Vector2(-13, -rr + 24), Vector2(13, -rr + 24)]), INK)
	var slip := clampf(-float(a.lateral_g) * 250.0, -26.0, 26.0)
	draw_rect(Rect2(slip - 15, -rr + 28, 30, 8), INK)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	# Fixed bank scale.
	draw_arc(c, rr, deg_to_rad(-150), deg_to_rad(-30), 48, INK, 2.0, true)
	for bk in [-60, -45, -30, -20, -10, 10, 20, 30, 45, 60]:
		var d := Vector2.from_angle(deg_to_rad(bk - 90))
		if absi(bk) == 45:
			draw_colored_polygon(PackedVector2Array([c + d * rr, c + d * (rr + 14) + d.orthogonal() * 6, c + d * (rr + 14) - d.orthogonal() * 6]), INK)
		else:
			draw_line(c + d * rr, c + d * (rr + (24.0 if absi(bk) % 30 == 0 else 13.0)), INK, 3.0, true)
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -rr), c + Vector2(-12, -rr - 20), c + Vector2(12, -rr - 20)]), INK)
	# The aircraft symbol: yellow wing bars and a centre square.
	var yel := Color(1.0, 0.85, 0.1)
	for sx in [-1.0, 1.0]:
		draw_colored_polygon(PackedVector2Array([c + Vector2(sx * 190, -5), c + Vector2(sx * 80, -5), c + Vector2(sx * 80, 22),
			c + Vector2(sx * 92, 22), c + Vector2(sx * 92, 6), c + Vector2(sx * 190, 6)]), Color(0, 0, 0))
		draw_colored_polygon(PackedVector2Array([c + Vector2(sx * 186, -3), c + Vector2(sx * 83, -3), c + Vector2(sx * 83, 19),
			c + Vector2(sx * 89, 19), c + Vector2(sx * 89, 3), c + Vector2(sx * 186, 3)]), yel)
	draw_rect(Rect2(c - Vector2(7, 7), Vector2(14, 14)), Color(0, 0, 0))
	draw_rect(Rect2(c - Vector2(5, 5), Vector2(10, 10)), yel)

	_speed_tape(Rect2(60, 90, 140, 420), c.y)
	_alt_tape(Rect2(780, 90, 120, 420), c.y)
	_vsi_tape(Rect2(906, 120, 60, 360), c.y)
	_hsi(Vector2(W / 2.0, 830.0), 220.0)

	# Autopilot modes along the top.
	draw_rect(Rect2(0, 0, W, 44), Color(0.02, 0.02, 0.025))
	draw_line(Vector2(0, 44), Vector2(W, 44), Color(0.3, 0.3, 0.32), 2.0)
	if ap.engaged:
		var lat: String = ap.lateral
		var vert := "ALT"
		if lat == "APR" and not ap.approach.is_empty():
			lat = "APR" if ap.approach_phase in ["POSN", "OUTB"] else "LOC"
			vert = {"GS": "GS", "LAND": "GS", "FLARE": "FLARE", "ROLL": "ROLLOUT"}.get(ap.approach_phase, "ALT")
		elif absf(ap.altitude_target - a.global_position.y) > 30.0:
			vert = "VS" if a.linear_velocity.y < 0.0 else "VS"
		_mono_at(Vector2(330, 22), lat, 26, LCD)
		_mono_at(Vector2(512, 22), "AP", 26, LCD)
		_mono_at(Vector2(694, 22), vert, 26, LCD)
	if ap.autothrottle:
		_mono_at(Vector2(130, 22), "AT SPD", 22, LCD)
	_mono_at(Vector2(930, 22), "%dFT" % ap.altitude_ft() if ap.engaged else "", 22, CYAN)

	# Bottom corners: outside air temperature, true and ground speed; the destination.
	var alt_ft: float = a.global_position.y * 3.28084
	var v: Vector3 = a.linear_velocity
	var gs := Vector2(v.x, v.z).length() * 1.94384
	_mono_at(Vector2(20, 640), "OAT %d°C" % roundi(15.0 - alt_ft * 0.00198), 22, INK, HORIZONTAL_ALIGNMENT_LEFT)
	_mono_at(Vector2(20, 676), "TAS %dKT" % roundi(a.airspeed * 1.94384), 22, INK, HORIZONTAL_ALIGNMENT_LEFT)
	_mono_at(Vector2(20, 712), "GS  %dKT" % roundi(gs), 22, INK, HORIZONTAL_ALIGNMENT_LEFT)
	var info: Dictionary = ap.destination_info()
	if not info.is_empty():
		_mono_at(Vector2(1004, 640), "%s" % info.icao, 24, MAGENTA, HORIZONTAL_ALIGNMENT_RIGHT)
		_mono_at(Vector2(1004, 676), "%.1fNM" % (info.distance / 1852.0), 22, MAGENTA, HORIZONTAL_ALIGNMENT_RIGHT)
		_mono_at(Vector2(1004, 712), "BRG %03d°" % (roundi(info.bearing) % 360), 22, MAGENTA, HORIZONTAL_ALIGNMENT_RIGHT)
	_mono_at(Vector2(1004, 770), "29.92IN", 22, CYAN, HORIZONTAL_ALIGNMENT_RIGHT)


func _speed_tape(r: Rect2, cy: float) -> void:
	var a = aircraft
	var kt: float = a.ias * 1.94384
	var s := 4.2  # px per knot
	draw_rect(r, Color(0.25, 0.25, 0.28, 0.55))
	var yk := func(v: float) -> float:
		return cy - (v - kt) * s
	var v: Array = a.v_speeds
	var bx := r.end.x - 8
	var band := func(lo: float, hi: float, col: Color, x: float, w: float) -> void:
		var y0 := clampf(yk.call(hi), r.position.y, r.end.y)
		var y1 := clampf(yk.call(lo), r.position.y, r.end.y)
		if y1 > y0:
			draw_rect(Rect2(x, y0, w, y1 - y0), col)
	band.call(0.0, float(v[0]), Color(0.9, 0.1, 0.1), bx, 8)
	band.call(float(v[0]), float(v[1]), INK, bx - 8, 6)
	band.call(float(v[2]), float(v[3]), Color(0.1, 0.8, 0.2), bx, 8)
	band.call(float(v[3]), float(v[4]), Color(0.95, 0.85, 0.1), bx, 8)
	# The barber pole above the maximum speed.
	var top: float = yk.call(float(v[4]))
	var ystep := 16.0
	var y := top
	var red := true
	while y > r.position.y:
		var y0 := maxf(y - ystep, r.position.y)
		if y0 < r.end.y and y > r.position.y:
			draw_rect(Rect2(bx, y0, 8, minf(y, r.end.y) - y0), Color(0.9, 0.1, 0.1) if red else INK)
		y -= ystep
		red = not red
	for t in range(int(kt / 5.0) * 5 - 60, int(kt) + 65, 5):
		if t < 20:
			continue
		var ty: float = yk.call(t)
		if ty < r.position.y + 4 or ty > r.end.y - 4:
			continue
		draw_line(Vector2(r.end.x - 26 if t % 10 == 0 else r.end.x - 18, ty), Vector2(r.end.x - 10, ty), INK, 2.0)
		if t % 10 == 0:
			_mono_at(Vector2(r.end.x - 34, ty), str(t), 24, INK, HORIZONTAL_ALIGNMENT_RIGHT)
	# Trend vector: where the speed will be in 6 seconds.
	var tr := clampf(_trend * 6.0 * s, -200.0, 200.0)
	if absf(tr) > 4.0:
		draw_line(Vector2(r.end.x + 4, cy), Vector2(r.end.x + 4, cy - tr), MAGENTA, 5.0)
	var ap = a.autopilot
	if ap.autothrottle:
		var by := clampf(yk.call(ap.speed_target_kt), r.position.y, r.end.y)
		draw_rect(Rect2(r.end.x - 10, by - 10, 10, 20), CYAN)
		_mono_at(Vector2(r.get_center().x, r.position.y - 18), "%d" % roundi(ap.speed_target_kt), 24, CYAN)
	# The readout.
	var box := PackedVector2Array([Vector2(r.position.x - 4, cy - 26), Vector2(r.end.x - 22, cy - 26), Vector2(r.end.x - 22, cy - 12),
		Vector2(r.end.x - 8, cy), Vector2(r.end.x - 22, cy + 12), Vector2(r.end.x - 22, cy + 26), Vector2(r.position.x - 4, cy + 26)])
	draw_colored_polygon(box, Color(0, 0, 0))
	draw_polyline(box + PackedVector2Array([box[0]]), INK, 2.0)
	_mono_at(Vector2(r.end.x - 30, cy), "%d" % roundi(kt), 38, INK, HORIZONTAL_ALIGNMENT_RIGHT)
	if a.mach > 0.4:
		_mono_at(Vector2(r.get_center().x, r.end.y + 20), "M .%02d" % roundi(a.mach * 100.0), 22, INK)


func _alt_tape(r: Rect2, cy: float) -> void:
	var a = aircraft
	var ft: float = a.global_position.y * 3.28084
	var s := 0.42  # px per foot
	draw_rect(r, Color(0.25, 0.25, 0.28, 0.55))
	var base := int(ft / 100.0) * 100
	for t in range(base - 600, base + 700, 100):
		var ty := cy - (t - ft) * s
		if ty < r.position.y + 4 or ty > r.end.y - 4:
			continue
		draw_line(Vector2(r.position.x, ty), Vector2(r.position.x + (22 if t % 500 == 0 else 12), ty), INK, 2.0)
		_mono_at(Vector2(r.position.x + 28, ty), str(t), 22, INK, HORIZONTAL_ALIGNMENT_LEFT)
	var ap = a.autopilot
	var tgt: float = ap.altitude_ft()
	if ap.engaged:
		var by := clampf(cy - (tgt - ft) * s, r.position.y, r.end.y)
		draw_rect(Rect2(r.position.x, by - 12, 10, 24), CYAN)
		_mono_at(Vector2(r.get_center().x, r.position.y - 18), "%d" % int(tgt), 26, CYAN)
	var box := PackedVector2Array([Vector2(r.position.x + 6, cy), Vector2(r.position.x + 18, cy - 12), Vector2(r.position.x + 18, cy - 26),
		Vector2(r.end.x + 4, cy - 26), Vector2(r.end.x + 4, cy + 26), Vector2(r.position.x + 18, cy + 26), Vector2(r.position.x + 18, cy + 12)])
	draw_colored_polygon(box, Color(0, 0, 0))
	draw_polyline(box + PackedVector2Array([box[0]]), INK, 2.0)
	_mono_at(Vector2(r.end.x - 2, cy), "%d" % (roundi(ft / 10.0) * 10), 32, INK, HORIZONTAL_ALIGNMENT_RIGHT)


func _vsi_tape(r: Rect2, cy: float) -> void:
	var fpm: float = aircraft.linear_velocity.y * 196.85
	var h := r.size.y / 2.0
	var yv := func(v: float) -> float:
		var m := absf(v)
		var off := m / 2000.0 * h * 0.8 if m <= 2000.0 else h * 0.8 + (minf(m, 4000.0) - 2000.0) / 2000.0 * h * 0.2
		return cy - signf(v) * off
	draw_rect(r, Color(0.25, 0.25, 0.28, 0.55))
	for mk in [-4000, -2000, -1000, -500, 0, 500, 1000, 2000, 4000]:
		var y: float = yv.call(mk)
		draw_line(Vector2(r.position.x, y), Vector2(r.position.x + (16 if absi(mk) >= 1000 or mk == 0 else 9), y), INK, 2.0)
		if absi(mk) >= 1000:
			_mono_at(Vector2(r.position.x + 30, y), str(absi(mk) / 1000), 20, INK)
	var py: float = yv.call(fpm)
	var ptr := PackedVector2Array([Vector2(r.position.x + 2, py), Vector2(r.position.x + 14, py - 14), Vector2(r.end.x + 30, py - 14),
		Vector2(r.end.x + 30, py + 14), Vector2(r.position.x + 14, py + 14)])
	draw_colored_polygon(ptr, Color(0, 0, 0))
	draw_polyline(ptr + PackedVector2Array([ptr[0]]), INK, 2.0)
	if absf(fpm) > 100.0:
		_mono_at(Vector2(r.end.x + 26, py), str(roundi(fpm / 50.0) * 50), 18, INK, HORIZONTAL_ALIGNMENT_RIGHT)


## The compass rose at the bottom of the PFD, heading up, with the heading bug, the
## ground track and a bearing pointer to the destination.
func _hsi(c: Vector2, r: float) -> void:
	var a = aircraft
	var ap = a.autopilot
	draw_rect(Rect2(0, 560, size.x, size.y - 560), Color(0.05, 0.05, 0.06))
	draw_circle(c, r, Color(0.1, 0.1, 0.11))
	var hdg: float = a.heading_deg()
	for d in range(0, 360, 5):
		var ang := deg_to_rad(d - hdg) - PI / 2.0
		_tick(c, ang, r - (24.0 if d % 10 == 0 else 13.0), r, 2.0)
		if d % 30 == 0:
			var lab: String = {0: "N", 90: "E", 180: "S", 270: "W"}.get(d, str(d / 10))
			_mono_at(c + Vector2.from_angle(ang) * (r - 46), lab, 26, INK)
	# Destination bearing pointer and ground track diamond.
	var info: Dictionary = ap.destination_info()
	if not info.is_empty():
		var d := Vector2.from_angle(deg_to_rad(info.bearing - hdg) - PI / 2.0)
		draw_line(c - d * (r - 30), c + d * (r - 30), MAGENTA, 4.0, true)
		draw_colored_polygon(PackedVector2Array([c + d * (r - 10), c + d * (r - 40) + d.orthogonal() * 14,
			c + d * (r - 40) - d.orthogonal() * 14]), MAGENTA)
	var v: Vector3 = a.linear_velocity
	if Vector2(v.x, v.z).length() > 10.0:
		var trk := rad_to_deg(atan2(v.x, -v.z))
		var d := Vector2.from_angle(deg_to_rad(trk - hdg) - PI / 2.0)
		var q := c + d * (r - 8)
		draw_colored_polygon(PackedVector2Array([q + d * 9, q + d.orthogonal() * 7, q - d * 9, q - d.orthogonal() * 7]), MAGENTA)
	if ap.engaged and ap.lateral == "HDG":
		var d := Vector2.from_angle(deg_to_rad(ap.heading_bug - hdg) - PI / 2.0)
		var q := c + d * r
		draw_colored_polygon(PackedVector2Array([q - d.orthogonal() * 14, q + d.orthogonal() * 14,
			q + d.orthogonal() * 14 - d * 12, q - d * 4, q - d.orthogonal() * 14 - d * 12]), CYAN)
	# Heading readout and lubber line.
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r + 2), c + Vector2(-10, -r - 14), c + Vector2(10, -r - 14)]), INK)
	draw_rect(Rect2(c.x - 48, c.y - r - 52, 96, 38), Color(0, 0, 0))
	draw_rect(Rect2(c.x - 48, c.y - r - 52, 96, 38), INK, false, 2.0)
	_mono_at(Vector2(c.x, c.y - r - 33), "%03d°" % (roundi(hdg) % 360), 28, INK)
	# A small aeroplane in the middle.
	var pl := c + Vector2(0, -r * 0.48)
	draw_line(pl + Vector2(0, -16), pl + Vector2(0, 18), INK, 4.0)
	draw_line(pl + Vector2(-18, 0), pl + Vector2(18, 0), INK, 4.0)
	draw_line(pl + Vector2(-8, 16), pl + Vector2(8, 16), INK, 3.0)


func _mfd() -> void:
	var a = aircraft
	var ap = a.autopilot
	var W := size.x
	var H := size.y
	_moving_map(Rect2(300, 0, W - 300, H))

	# Engine indication on the left.
	draw_rect(Rect2(0, 0, 300, H), Color(0.05, 0.05, 0.06))
	draw_line(Vector2(300, 0), Vector2(300, H), Color(0.35, 0.35, 0.38), 3.0)
	_mono_at(Vector2(150, 22), "ENGINE", 22, DIM)
	var n1v: float = a.n1
	for e in 2:
		var c := Vector2(78 + 144 * e, 120)
		var v: float = n1v + (0.0 if e == 0 else 0.2)
		var a0 := deg_to_rad(150.0)
		var a1 := deg_to_rad(150.0 + 240.0 * clampf(v / 110.0, 0.0, 1.0))
		draw_arc(c, 58, deg_to_rad(150.0), deg_to_rad(150.0 + 240.0), 40, INK, 3.0, true)
		if a1 > a0 + 0.01:
			draw_arc(c, 50, a0, a1, 40, Color(0.12, 0.7, 0.25), 12.0, true)
		_tick(c, deg_to_rad(150.0 + 240.0 * 104.0 / 110.0), 46, 66, 4.0, Color(0.95, 0.1, 0.1))
		draw_line(c, c + Vector2.from_angle(a1) * 60, INK, 3.0, true)
		draw_rect(Rect2(c.x - 50, c.y + 26, 100, 34), Color(0, 0, 0))
		draw_rect(Rect2(c.x - 50, c.y + 26, 100, 34), Color(0.5, 0.5, 0.52), false, 2.0)
		_mono_at(Vector2(c.x, c.y + 43), "%.1f" % v, 26, Color(0.2, 1.0, 0.4))
	_mono_at(Vector2(150, 205), "N1 %", 18, DIM)
	# ITT: a scale with a pointer for each engine.
	var bar := func(y: float, title: String, lo: float, hi: float, gl: float, gh: float, red: float, vals: Array, unit: String) -> void:
		_mono_at(Vector2(150, y - 30), title, 18, DIM)
		var x0 := 34.0
		var x1 := 266.0
		draw_line(Vector2(x0, y), Vector2(x1, y), INK, 2.0)
		draw_line(Vector2(lerpf(x0, x1, (gl - lo) / (hi - lo)), y), Vector2(lerpf(x0, x1, (gh - lo) / (hi - lo)), y), Color(0.12, 0.75, 0.25), 7.0)
		if red > 0.0:
			var rx := lerpf(x0, x1, (red - lo) / (hi - lo))
			draw_line(Vector2(rx, y - 10), Vector2(rx, y + 10), Color(0.95, 0.1, 0.1), 4.0)
		for e in 2:
			var px := lerpf(x0, x1, clampf((float(vals[e]) - lo) / (hi - lo), 0.0, 1.0))
			var dy := -1.0 if e == 0 else 1.0
			draw_colored_polygon(PackedVector2Array([Vector2(px, y + dy * 3), Vector2(px - 8, y + dy * 18), Vector2(px + 8, y + dy * 18)]), INK)
			_mono_at(Vector2(px, y + dy * 28), "LR"[e], 14, INK)
		_mono_at(Vector2(150, y + 48), "%d  %d %s" % [roundi(vals[0]), roundi(vals[1]), unit], 18, INK)
	var itt_v: float = a.itt
	bar.call(270.0, "ITT °C", 100.0, 900.0, 300.0, 800.0, 815.0, [itt_v, itt_v + 6.0], "")
	var oil_p := 25.0 + n1v * 0.55
	bar.call(390.0, "OIL PSI", 0.0, 120.0, 40.0, 100.0, 110.0, [oil_p, oil_p + 1.0], "")
	_mono_at(Vector2(20, 480), "N2 %", 20, DIM, HORIZONTAL_ALIGNMENT_LEFT)
	var n2 := 55.0 + n1v * 0.43
	_mono_at(Vector2(280, 480), "%.1f  %.1f" % [n2, n2 + 0.1], 22, Color(0.2, 1.0, 0.4), HORIZONTAL_ALIGNMENT_RIGHT)
	_mono_at(Vector2(20, 515), "FF PPH", 20, DIM, HORIZONTAL_ALIGNMENT_LEFT)
	var ff: float = a.fuel_flow
	_mono_at(Vector2(280, 515), "%d  %d" % [roundi(ff / 5.0) * 5, roundi(ff / 5.0) * 5], 22, Color(0.2, 1.0, 0.4), HORIZONTAL_ALIGNMENT_RIGHT)
	_mono_at(Vector2(20, 550), "FUEL LBS", 20, DIM, HORIZONTAL_ALIGNMENT_LEFT)
	_mono_at(Vector2(280, 550), "%d  %d" % [roundi(_fuel[0] / 10.0) * 10, roundi(_fuel[1] / 10.0) * 10], 22, Color(0.2, 1.0, 0.4), HORIZONTAL_ALIGNMENT_RIGHT)
	_mono_at(Vector2(20, 585), "TOTAL", 20, DIM, HORIZONTAL_ALIGNMENT_LEFT)
	_mono_at(Vector2(280, 585), "%d" % (roundi((_fuel[0] + _fuel[1]) / 10.0) * 10), 22, Color(0.2, 1.0, 0.4), HORIZONTAL_ALIGNMENT_RIGHT)
	# Flaps, gear and trim.
	draw_line(Vector2(10, 615), Vector2(290, 615), Color(0.35, 0.35, 0.38), 2.0)
	var fl: int = roundi(a.flap_position)
	_mono_at(Vector2(20, 650), "FLAPS", 20, DIM, HORIZONTAL_ALIGNMENT_LEFT)
	_mono_at(Vector2(280, 650), ["UP", "1", "2", "LAND"][clampi(fl, 0, 3)] if absf(a.flap_position - fl) < 0.05 else "--",
		22, INK if fl == 0 else CYAN, HORIZONTAL_ALIGNMENT_RIGHT)
	_mono_at(Vector2(20, 700), "GEAR", 20, DIM, HORIZONTAL_ALIGNMENT_LEFT)
	var gp: float = a.gear_position
	for g in 3:
		var gr := Rect2(130 + g * 52, 683, 44, 34)
		var gc := Color(0.15, 0.85, 0.3) if gp >= 1.0 else (Color(0.9, 0.15, 0.1) if gp > 0.0 else Color(0.2, 0.2, 0.22))
		draw_rect(gr, gc if gp > 0.0 else Color(0, 0, 0))
		draw_rect(gr, Color(0.5, 0.5, 0.52), false, 2.0)
		_mono_at(gr.get_center(), ["L", "N", "R"][g] if gp >= 1.0 else ("UP" if gp <= 0.0 else "--"), 18, Color(0, 0, 0) if gp > 0.0 else INK)
	_mono_at(Vector2(20, 750), "TRIM", 20, DIM, HORIZONTAL_ALIGNMENT_LEFT)
	var tx := 130.0 + (clampf(a.trim, -0.5, 0.5) + 0.5) * 150.0
	draw_line(Vector2(130, 750), Vector2(280, 750), INK, 2.0)
	draw_rect(Rect2(186, 744, 38, 12), Color(0.12, 0.75, 0.25))
	draw_colored_polygon(PackedVector2Array([Vector2(tx, 746), Vector2(tx - 8, 732), Vector2(tx + 8, 732)]), INK)
	_mono_at(Vector2(130, 774), "DN", 14, DIM)
	_mono_at(Vector2(280, 774), "UP", 14, DIM)


## The map half of the MFD: terrain and sea, airports with their runways, a line to the
## destination, a range ring; heading up, the aircraft near the bottom.
func _moving_map(r: Rect2) -> void:
	var a = aircraft
	var ap = a.autopilot
	draw_rect(r, Color(0.03, 0.05, 0.08))
	var here3: Vector3 = a.global_position + a.origin_offset
	var here := Vector2(here3.x, here3.z)
	var info: Dictionary = ap.destination_info()
	var range_nm := 20.0
	if not info.is_empty():
		for rg in [5.0, 10.0, 20.0, 40.0, 80.0]:
			range_nm = rg
			if info.distance / 1852.0 < rg * 0.95:
				break
	var c := Vector2(r.position.x + r.size.x * 0.5, r.position.y + r.size.y * 0.72)
	var px_m := r.size.y * 0.62 / (range_nm * 1852.0)   # pixels per metre: the range reaches the top
	var hdg := deg_to_rad(a.heading_deg())
	var to_screen := func(p: Vector2) -> Vector2:
		var d := p - here
		var east := d.x
		var north := -d.y
		var x := east * cos(hdg) - north * sin(hdg)
		var y := east * sin(hdg) + north * cos(hdg)
		return c + Vector2(x, -y) * px_m
	_update_terrain_map(here, range_nm * 1852.0 * 2.6)
	if _map_tex:
		var half := _map_metres * 0.5
		var tl: Vector2 = to_screen.call(_map_centre + Vector2(-half, -half))
		draw_set_transform(tl, -hdg, Vector2(_map_metres * px_m, _map_metres * px_m) / Vector2(_map_tex.get_size()))
		draw_texture(_map_tex, Vector2.ZERO, Color(0.75, 0.75, 0.75))
		draw_set_transform_matrix(Transform2D.IDENTITY)
	# Range ring (half range) and the compass arc at the full range.
	draw_arc(c, range_nm * 0.5 * 1852.0 * px_m, 0.0, TAU, 64, Color(1, 1, 1, 0.35), 2.0, true)
	_mono_at(c + Vector2(-range_nm * 0.5 * 1852.0 * px_m * 0.7, -range_nm * 0.5 * 1852.0 * px_m * 0.7), str(range_nm / 2.0).trim_suffix(".0"), 18, INK)
	var rr := range_nm * 1852.0 * px_m
	for d in range(0, 360, 10):
		var ang := deg_to_rad(d) - hdg - PI / 2.0
		_tick(c, ang, rr - (14.0 if d % 30 == 0 else 7.0), rr, 2.0, Color(1, 1, 1, 0.6))
		if d % 90 == 0:
			_mono_at(c + Vector2.from_angle(ang) * (rr - 30), ["N", "E", "S", "W"][d / 90], 22, INK)
	# Airports.
	for apt in ap.airports():
		var q: Vector2 = to_screen.call(apt.pos)
		if not r.grow(-10).has_point(q):
			continue
		var rh := deg_to_rad(float(apt.heading)) - hdg
		var dir := Vector2(sin(rh), -cos(rh)) * maxf(float(apt.length) * px_m * 0.5, 6.0)
		var col := MAGENTA if (not info.is_empty() and apt.icao == info.icao) else CYAN
		draw_circle(q, 13, Color(col, 0.25))
		draw_line(q - dir, q + dir, col, 4.0, true)
		_mono_at(q + Vector2(0, 24), apt.icao, 18, col)
	if not info.is_empty():
		var q: Vector2 = to_screen.call(info.pos)
		var d := q - c
		if d.length() > 1.0:
			draw_line(c, c + d.limit_length(r.size.y * 1.5), MAGENTA, 3.0, true)
	# The aircraft.
	var plane := PackedVector2Array([Vector2(0, -22), Vector2(4, -14), Vector2(4, -4), Vector2(20, 6), Vector2(20, 10),
		Vector2(4, 6), Vector2(3, 16), Vector2(9, 20), Vector2(9, 23), Vector2(0, 21), Vector2(-9, 23), Vector2(-9, 20),
		Vector2(-3, 16), Vector2(-4, 6), Vector2(-20, 10), Vector2(-20, 6), Vector2(-4, -4), Vector2(-4, -14)])
	var pts := PackedVector2Array()
	for p in plane:
		pts.append(c + p)
	draw_colored_polygon(pts, INK)
	# Top line: track, ground speed, range.
	var v: Vector3 = a.linear_velocity
	var gs := Vector2(v.x, v.z).length() * 1.94384
	var trk := fposmod(rad_to_deg(atan2(v.x, -v.z)), 360.0)
	draw_rect(Rect2(r.position.x, 0, r.size.x, 40), Color(0, 0, 0, 0.7))
	_mono_at(Vector2(r.position.x + 16, 20), "TRK %03d°  GS %dKT" % [roundi(trk) % 360, roundi(gs)], 20, INK, HORIZONTAL_ALIGNMENT_LEFT)
	_mono_at(Vector2(r.end.x - 16, 20), "HDG UP  %d NM" % roundi(range_nm), 20, CYAN, HORIZONTAL_ALIGNMENT_RIGHT)
	if not info.is_empty():
		var nm: float = info.distance / 1852.0
		var ete := "--:--"
		if gs > 20.0:
			var mins := nm / gs * 60.0
			ete = "%d:%02d" % [int(mins), int(fmod(mins, 1.0) * 60.0)]
		draw_rect(Rect2(r.position.x, r.end.y - 40, r.size.x, 40), Color(0, 0, 0, 0.7))
		_mono_at(Vector2(r.position.x + 16, r.end.y - 20), "→ %s  %.1fNM  BRG %03d°  ETE %s" % [info.icao, nm, roundi(info.bearing) % 360, ete],
			20, MAGENTA, HORIZONTAL_ALIGNMENT_LEFT)


## Samples the terrain round the aircraft, north up, into a small image: sea blue,
## land shaded from green to brown to white with height. Redone every couple of
## seconds, or when the aircraft has moved well off its middle.
func _update_terrain_map(here: Vector2, metres: float) -> void:
	_map_timer -= get_process_delta_time()
	var stale := _map_tex == null or not is_equal_approx(metres, _map_metres) or here.distance_to(_map_centre) > metres * 0.12
	if not stale or _map_timer > 0.0:
		return
	var world := get_tree().get_first_node_in_group("world")
	if world == null or not world.has_method("terrain_height"):
		return
	_map_timer = 2.0
	var n := 72
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	for j in n:
		for i in n:
			var x := here.x + ((i + 0.5) / n - 0.5) * metres
			var z := here.y + ((j + 0.5) / n - 0.5) * metres
			var h: float = world.terrain_height(x, z)
			var col: Color
			if h <= 0.5:
				col = Color(0.05, 0.13, 0.3)
			elif h < 600.0:
				col = Color(0.14, 0.32, 0.12).lerp(Color(0.42, 0.34, 0.18), h / 600.0)
			else:
				col = Color(0.42, 0.34, 0.18).lerp(Color(0.85, 0.85, 0.85), clampf((h - 600.0) / 2400.0, 0.0, 1.0))
			img.set_pixel(i, j, col)
	_map_tex = ImageTexture.create_from_image(img)
	_map_centre = here
	_map_metres = metres


## The jet's standby instrument: a small attitude display, speed and altitude.
func _standby() -> void:
	var a = aircraft
	var c := size / 2.0
	var pr := _pitch_roll()
	draw_circle(c, R + 12, Color(0.03, 0.03, 0.03))
	_horizon(Rect2(c - Vector2(R, R), Vector2(2 * R, 2 * R)), c, pr.x, pr.y, 3.0)
	# Mask the corners back to a round screen.
	for k in 24:
		var a0 := TAU * k / 24.0
		var a1 := TAU * (k + 1) / 24.0
		var pa := c + Vector2.from_angle(a0) * R
		var pb := c + Vector2.from_angle(a1) * R
		var ca := c + Vector2.from_angle(a0) * R * 1.5
		var cb := c + Vector2.from_angle(a1) * R * 1.5
		draw_colored_polygon(PackedVector2Array([pa, ca, cb, pb]), Color(0.03, 0.03, 0.03))
	var yel := Color(1.0, 0.85, 0.1)
	draw_line(c + Vector2(-34, 0), c + Vector2(-12, 0), yel, 5.0)
	draw_line(c + Vector2(12, 0), c + Vector2(28, 0), yel, 5.0)
	draw_rect(Rect2(c - Vector2(4, 4), Vector2(8, 8)), yel)
	draw_rect(Rect2(c.x - 100, c.y - 15, 62, 30), Color(0, 0, 0, 0.85))
	_mono_at(Vector2(c.x - 69, c.y), "%d" % roundi(a.ias * 1.94384), 22, INK)
	draw_rect(Rect2(c.x + 30, c.y - 15, 74, 30), Color(0, 0, 0, 0.85))
	_mono_at(Vector2(c.x + 67, c.y), "%d" % (roundi(a.global_position.y * 3.28084 / 10.0) * 10), 18, INK)
	_mono_at(Vector2(c.x, c.y + 86), "%03d°" % (roundi(a.heading_deg()) % 360), 20, INK)


var _card := -1.0       # the wet compass card's heading, swinging after the aircraft's
var _card_rate := 0.0


func _compass() -> void:
	# The card floats in liquid: it lags a turn, overshoots and settles, and swings about
	# in turbulence. Numbers every 30° (the 0 dropped: 3 for 030), ticks every 5°.
	var truth: float = aircraft.heading_deg()
	var dt := get_process_delta_time()
	if _card < 0.0:
		_card = truth
	var err := wrapf(truth - _card, -180.0, 180.0)
	_card_rate += (err * 6.0 - _card_rate * 2.4) * dt
	_card = fposmod(_card + _card_rate * dt, 360.0)
	var hdg := _card
	# The card, lit from above: darker towards the bottom edge, curving away at the sides.
	for k in 10:
		draw_rect(Rect2(0, size.y * k / 10.0, size.x, size.y / 10.0 + 1), Color(0.93, 0.91, 0.84).darkened(k * 0.025))
	var px_per_deg := size.x / 60.0
	for d in range(int(hdg) - 40, int(hdg) + 41):
		if d % 5 != 0:
			continue
		# A drum: marks bunch up towards the sides.
		var u := clampf((d - hdg) / 40.0, -1.0, 1.0)
		var x := size.x / 2.0 + sin(u * PI * 0.5) * size.x * 0.5
		var big := d % 10 == 0
		var ink := Color(0.06, 0.06, 0.06, 1.0 - absf(u) * 0.5)
		draw_line(Vector2(x, 0), Vector2(x, 26 if big else 14), ink, 3.0 if big else 2.0)
		if posmod(d, 30) == 0:
			var a := posmod(d, 360)
			var label: String = {0: "N", 90: "E", 180: "S", 270: "W"}.get(a, str(a / 10))
			var fs := int(46 * (1.0 - absf(u) * 0.35))
			draw_string(_font, Vector2(x - 40, size.y * 0.78), label, HORIZONTAL_ALIGNMENT_CENTER, 80, fs, ink)
	# The lubber line, a wire across the window in front of the card.
	draw_line(Vector2(size.x / 2.0, 0), Vector2(size.x / 2.0, size.y), Color(0.12, 0.12, 0.12), 3.0)
	draw_line(Vector2(size.x / 2.0 + 2, 0), Vector2(size.x / 2.0 + 2, size.y), Color(0, 0, 0, 0.25), 2.0)
	# Shading at the window's ends, where the drum turns away.
	for k in 8:
		var w := size.x * 0.03
		draw_rect(Rect2(k * w * 0.5, 0, w, size.y), Color(0, 0, 0, 0.09))
		draw_rect(Rect2(size.x - w - k * w * 0.5, 0, w, size.y), Color(0, 0, 0, 0.09))


# ---------------------------------------------------------------- helpers

func _bezel(c: Vector2) -> void:
	# Square mounting plate with four screws, then the round bezel.
	draw_rect(Rect2(c - Vector2(R + 18, R + 18), Vector2(2 * R + 36, 2 * R + 36)), Color(0.075, 0.075, 0.08))
	for k in 4:
		var sp := c + Vector2(R + 4, R + 4) * Vector2([1, -1][k % 2], [1, -1][k / 2])
		draw_circle(sp, 6, Color(0.3, 0.3, 0.32))
		draw_line(sp - Vector2(4, 0), sp + Vector2(4, 0), Color(0.1, 0.1, 0.1), 2.0)
	draw_circle(c, R + 12, Color(0.03, 0.03, 0.03))
	draw_circle(c, R, FACE)
	# A faint sheen towards the middle of the dial, and the shadow the bezel casts on it.
	for k in 6:
		draw_circle(c + Vector2(-R * 0.15, -R * 0.2), R * (0.75 - k * 0.11), Color(1, 1, 1, 0.012))
	for k in 5:
		draw_circle(c, R - k * 1.6, Color(0, 0, 0, 0.18), false, 2.0, true)


func _tick(c: Vector2, a: float, r0: float, r1: float, w: float, col := INK) -> void:
	var d := Vector2.from_angle(a)
	draw_line(c + d * r0, c + d * r1, col, w, true)


## A tapered white pointer with a black counterweight tail and a domed hub.
func _needle(c: Vector2, a: float, length: float, w: float, col := INK) -> void:
	var d := Vector2.from_angle(a)
	var n := d.orthogonal()
	var half := w * 0.9 + 1.5
	# Soft shadow first: the pointer stands a little off the dial.
	var sh := Vector2(2.5, 3.5)
	draw_colored_polygon(PackedVector2Array([c + sh - d * 22.0 + n * half, c + sh + d * (length - 8.0) + n * half * 0.55,
		c + sh + d * length, c + sh + d * (length - 8.0) - n * half * 0.55, c + sh - d * 22.0 - n * half]), Color(0, 0, 0, 0.35))
	draw_colored_polygon(PackedVector2Array([c - d * 22.0 + n * half * 1.3, c - d * 6.0 + n * half,
		c - d * 6.0 - n * half, c - d * 22.0 - n * half * 1.3]), Color(0.08, 0.08, 0.08))
	draw_colored_polygon(PackedVector2Array([c - d * 6.0 + n * half, c + d * (length - 9.0) + n * half * 0.55,
		c + d * length, c + d * (length - 9.0) - n * half * 0.55, c - d * 6.0 - n * half]), col)
	draw_circle(c, 9, Color(0.1, 0.1, 0.1))
	draw_circle(c + Vector2(-2, -2), 5, Color(0.3, 0.3, 0.32))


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


func _squawk() -> String:
	var locs := get_node_or_null(^"/root/Locations")
	return str(locs.get_value("squawk", "7000")) if locs else "7000"
