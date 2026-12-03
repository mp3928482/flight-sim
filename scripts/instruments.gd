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
var _oil_temp := 120.0     # °F


func _ready() -> void:
	_font = ThemeDB.fallback_font
	var mono := SystemFont.new()
	mono.font_names = PackedStringArray(["DejaVu Sans Mono", "Liberation Mono", "Noto Sans Mono", "monospace"])
	mono.font_weight = 600
	_mono = mono


func _process(delta: float) -> void:
	if aircraft and mode == "engine":
		# Fuel burn (about 8.5 gal/h at cruise, from both tanks) and oil warming up.
		var rpm: float = aircraft.engine_rpm
		var burn: float = delta * lerpf(2.0, 9.5, clampf((rpm - 650.0) / 2000.0, 0.0, 1.0)) / 3600.0 / 2.0
		_fuel[0] = maxf(_fuel[0] - burn, 0.0)
		_fuel[1] = maxf(_fuel[1] - burn, 0.0)
		_oil_temp = lerpf(_oil_temp, 150.0 + rpm / 2700.0 * 45.0, 1.0 - exp(-delta / 90.0))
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
			_engine()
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
		if kt % label_step == 0:
			_text_at(c + Vector2.from_angle(_asi(kt)) * (R - 38), str(kt), 20)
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
		_text_at(c + Vector2(0, -r * 0.52), sp[0], 16, DIM)
		_text_at(c + Vector2(0, r * 0.4), sp[1], 13, DIM)
		var a := lerpf(a0, a1, clampf(sp[2], 0.0, 1.0))
		draw_line(c, c + Vector2.from_angle(a) * r * 0.86, INK, 3.0, true)
		draw_circle(c, 5, Color(0.2, 0.2, 0.2))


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
	var blink := int(Time.get_ticks_msec() / 300) % 2 == 0
	var lights := [
		["OIL PRESS", rpm < 500.0, Color(1, 0.15, 0.1)],
		["LOW VAC", rpm < 500.0, AMBER],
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
	for d in [0, 10, 20, 30]:
		var yy: float = top + 10 + d / 30.0 * 200.0
		draw_line(Vector2(fx + 14, yy), Vector2(fx + 30, yy), INK, 2.0)
		_lcd(Vector2(fx + 36, yy + 8), "%d°" % d if d > 0 else "UP", 20, INK)
	var py := top + 10 + deg_now / 30.0 * 200.0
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


func _compass() -> void:
	# The card turns behind a lubber line; numbers every 30°, ticks every 5°.
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.9, 0.88, 0.8))
	var hdg: float = aircraft.heading_deg()
	var px_per_deg := size.x / 60.0
	for d in range(int(hdg) - 40, int(hdg) + 41):
		if d % 5 != 0:
			continue
		var x := size.x / 2.0 + (d - hdg) * px_per_deg
		var big := d % 10 == 0
		draw_line(Vector2(x, 0), Vector2(x, 22 if big else 12), Color(0.05, 0.05, 0.05), 3.0 if big else 2.0)
		if posmod(d, 30) == 0:
			var a := posmod(d, 360)
			var label: String = {0: "N", 90: "E", 180: "S", 270: "W"}.get(a, str(a / 10))
			draw_string(_font, Vector2(x - 40, size.y * 0.72), label, HORIZONTAL_ALIGNMENT_CENTER, 80, 44, Color(0.05, 0.05, 0.05))
	draw_line(Vector2(size.x / 2.0, 0), Vector2(size.x / 2.0, size.y), Color(0.85, 0.1, 0.05), 4.0)


# ---------------------------------------------------------------- helpers

func _bezel(c: Vector2) -> void:
	# Square mounting plate with four screws, then the round bezel.
	draw_rect(Rect2(c - Vector2(R + 18, R + 18), Vector2(2 * R + 36, 2 * R + 36)), Color(0.075, 0.075, 0.08))
	for k in 4:
		var sp := c + Vector2(R + 4, R + 4) * Vector2([1, -1][k % 2], [1, -1][k / 2])
		draw_circle(sp, 6, Color(0.3, 0.3, 0.32))
		draw_line(sp - Vector2(4, 0), sp + Vector2(4, 0), Color(0.1, 0.1, 0.1), 2.0)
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


func _squawk() -> String:
	var locs := get_node_or_null(^"/root/Locations")
	return str(locs.get_value("squawk", "7000")) if locs else "7000"
