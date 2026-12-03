class_name Autopilot
extends Node
## A simple two-axis autopilot with direct-to navigation and an approach mode, like a
## GPS autopilot in a light aircraft, plus an autothrottle. It flies the elevator,
## ailerons and a little rudder; without the autothrottle the throttle stays yours.
##
## Turning it on (P) always holds the heading and altitude you have, whether or not
## a destination is chosen. Navigating is a separate choice: H, or P while the map is open.
##
## Lateral modes (H steps through them: HDG → NAV → APR → HDG):
##   HDG  hold the heading bug (set to the current heading when you engage)
##   NAV  fly direct to the destination airport, then circle overhead (left-hand)
##   APR  fly a straight-in approach to the destination's runway end that faces the wind:
##        line up with the extended centreline well out, hold a safe altitude until the
##        glidepath comes down to meet you, then follow it (3°, steeper if the terrain under
##        the final approach needs it). On the way it lowers the gear and flaps and, with the
##        autothrottle on, slows to approach speed. At 100 ft it hands over: you land it.
## Vertical: holds the target altitude (current altitude, rounded to 100 ft, when you
## engage), climbing or descending at up to 700 ft/min, and lowering the nose rather than
## letting the airspeed fall towards a stall. In APR the glidepath takes over.
##
## Autothrottle (F3): holds a target speed with the throttle, autopilot or not. Shift and
## Ctrl (the throttle keys) move the target 5 kt at a time while it's on; in APR it sets
## the approach speeds itself.
##
## Push the stick past half travel, press the autopilot button again, or reset, and it
## disconnects.

const ORBIT_RADIUS := 900.0      # m
const ARRIVAL_DISTANCE := 2500.0 # m from the field where NAV starts circling
const MAX_BANK_DEG := 25.0
const MAX_VS := 3.5              # m/s (about 700 ft/min)
const FAF_DISTANCE := 7000.0     # m from the aiming point: where the glidepath starts
const MINIMUMS := 30.0           # m (100 ft) above the runway: hand over to the pilot

var engaged := false
var lateral := "HDG"
var heading_bug := 0.0       # degrees true
var altitude_target := 0.0   # m above sea level
var destination := -1        # index into airports(); -1 = none
var orbiting := false
## Set by the map while it is open: the d-pad then picks a destination instead.
var map_open := false
## Minimum safe altitude for the straight line to the destination: the highest ground
## under it plus 1,000 ft, rounded up to 100 ft (0 when unknown).
var route_msa_ft := 0
## Autothrottle: holds speed_target_kt with the throttle.
var autothrottle := false
var speed_target_kt := 90.0
## Approach state (APR): which runway end, the path, and how far along we are.
var approach := {}          # see _plan_approach()
var approach_phase := ""    # "POSN" to the field, "OUTB" out along the approach, "LOC" on the
                            # centreline inbound, "GS" on the glidepath

var _ac: Aircraft
var _pitch_int := 0.0
var _elev_int := 0.0
var _yaw_int := 0.0
var _repeat := {}
var _msa_timer := 0.0
var _at_int := 0.0
var _last_kt := 0.0
var _accel_kt := 0.0
var _safe_timer := 0.0
var _safe_alt := 0.0       # terrain clearance on the way to the final approach
var _floor_alt := 0.0      # the ground just ahead, plus 500 ft


func _ready() -> void:
	_ac = get_parent()


func _physics_process(delta: float) -> void:
	_msa_timer -= delta
	if _msa_timer <= 0.0:
		_msa_timer = 3.0
		_update_msa()
	if autothrottle:
		_autothrottle(delta)
	if not _ac.player_controlled:
		return
	if Input.is_action_just_pressed("autothrottle"):
		toggle_autothrottle()
	if autothrottle and _ac.throttle_axis < 0 and not (engaged and lateral == "APR"):
		var dv := (5.0 if _repeat_pressed("throttle_up", delta) else 0.0) \
			- (5.0 if _repeat_pressed("throttle_down", delta) else 0.0)
		if dv != 0.0:
			speed_target_kt = clampf(speed_target_kt + dv, float(_ac.v_speeds[2]) * 1.25, float(_ac.v_speeds[3]))
	if Input.is_action_just_pressed("autopilot"):
		# With the map open the button means "fly there"; otherwise on/off.
		if map_open and destination >= 0:
			toggle_nav()
		else:
			toggle()
	if Input.is_action_just_pressed("ap_nav"):
		toggle_nav()
	if Input.is_action_just_pressed("destination"):
		next_destination(1)
	if map_open:
		if _repeat_pressed("hdg_right", delta):
			next_destination(1)
		if _repeat_pressed("hdg_left", delta):
			next_destination(-1)
	elif engaged:
		var turn := (5.0 if _repeat_pressed("hdg_right", delta) else 0.0) \
			- (5.0 if _repeat_pressed("hdg_left", delta) else 0.0)
		if turn != 0.0:
			if lateral != "HDG":
				heading_bug = roundf(_ac.heading_deg())
				lateral = "HDG"
				orbiting = false
			heading_bug = fposmod(heading_bug + turn, 360.0)
	if engaged:
		var climb := (1.0 if _repeat_pressed("ap_alt_up", delta) else 0.0) \
			- (1.0 if _repeat_pressed("ap_alt_down", delta) else 0.0)
		altitude_target += climb * 100.0 / 3.28084


func toggle() -> void:
	if engaged:
		disengage("Autopilot off")
	else:
		engage()


## Turns the autopilot on, holding the current heading and altitude.
func engage() -> bool:
	if _ac.on_ground or _ac.height_agl < 30.0:
		_ac.notice.emit("Autopilot: climb above 100 ft first")
		return false
	engaged = true
	_hold_heading()
	altitude_target = roundf(_ac.global_position.y * 3.28084 / 100.0) * 100.0 / 3.28084
	_pitch_int = _pitch()
	_elev_int = _ac.elevator
	_yaw_int = 0.0
	_ac.notice.emit("Autopilot on: %s, ALT %d ft" % [mode_text(), altitude_ft()])
	return true


## Steps the lateral mode HDG → NAV → APR → HDG, turning the autopilot on first if
## needed (and going straight to NAV).
func toggle_nav() -> void:
	if destination < 0:
		_ac.notice.emit("Autopilot: choose a destination first (N or the map)")
		return
	if not engaged and not engage():
		return
	if lateral == "NAV":
		start_approach()
	elif lateral == "APR":
		_hold_heading()
		_ac.notice.emit("Autopilot: %s" % mode_text())
	else:
		lateral = "NAV"
		orbiting = false
		_ac.notice.emit("Autopilot: %s, ALT %d ft  (H again: approach)" % [mode_text(), altitude_ft()])


## Approach mode to the destination: plans the approach and arms it.
func start_approach() -> void:
	approach = _plan_approach()
	if approach.is_empty():
		return
	if approach.water and not _ac.floats:
		_ac.notice.emit("Autopilot: %s is a seaplane base. No approach without floats" % approach.icao)
		approach = {}
		return
	lateral = "APR"
	orbiting = false
	approach_phase = "POSN"
	_safe_timer = 0.0
	if autothrottle:
		speed_target_kt = approach.speeds[0]
	var msg := "Autopilot: approach runway %s at %s, glidepath %.1f°" % [approach.runway, approach.icao, approach.gs_deg]
	if approach.too_steep:
		msg += " (high ground on final: steep)"
	_ac.notice.emit(msg)


## The approach to the destination's runway, normally the end that faces the wind:
## {icao, runway, dir (Vector2 along the landing direction), right, aim (Vector2, local
## metres: where the glidepath meets the runway), elev, gs_deg, tan_gs, speeds [pattern,
## approach, final] kt, too_steep}.
func _plan_approach() -> Dictionary:
	var info := destination_info()
	if info.is_empty():
		return {}
	var h: float = info.heading
	var ends := [_plan_end(info, h), _plan_end(info, fposmod(h + 180.0, 360.0))]
	# Into the wind, unless high ground makes that end steep and the other end is
	# gentler with no more than 10 kt of tailwind.
	var head := func(e: Dictionary) -> float:
		return cos(deg_to_rad(_ac.wind_from_deg - e.heading)) * _ac.wind_speed_kt
	ends.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return head.call(a) > head.call(b))
	var best: Dictionary = ends[0]
	if best.gs_deg > 4.0 and ends[1].gs_deg < best.gs_deg - 0.5 and head.call(ends[1]) > -10.0:
		best = ends[1]
	return best


func _plan_end(info: Dictionary, land: float) -> Dictionary:
	var rad := deg_to_rad(land)
	var dir := Vector2(sin(rad), -cos(rad))
	var right := Vector2(cos(rad), sin(rad))
	var length: float = info.length
	var aim: Vector2 = info.pos - dir * length * 0.5 + dir * clampf(length * 0.2, 60.0, 300.0)
	var elev: float = info.elevation
	# The final approach: as long as it can be (up to FAF_DISTANCE) with a glidepath of
	# 3–4° that keeps clear of the ground under it and a little either side. Where
	# the valley bends (the Alps), a shorter final; failing that, a steeper one (up to 7°).
	var world := get_tree().get_first_node_in_group("world")
	var need_deg := []   # angle needed to clear the ground at each 250 m out
	if world and world.has_method("terrain_height"):
		for k in range(2, int(FAF_DISTANCE / 250.0) + 1):
			var d := k * 250.0
			var top := -INF
			for side in [-100.0, 0.0, 100.0]:
				var q: Vector2 = aim - dir * d + right * side
				top = maxf(top, world.terrain_height(q.x, q.y))
			# Clearance grows with distance: 200 ft from 2 km out, less close in.
			need_deg.append(rad_to_deg(atan2(top + clampf(d * 0.03, 10.0, 60.0) - elev, d)) + 0.2)
	var faf := FAF_DISTANCE
	var gs := 99.0
	for f in [FAF_DISTANCE, 5000.0, 4000.0, 3000.0]:
		var g := 3.0
		for k in need_deg.size():
			if (k + 2) * 250.0 <= f:
				g = maxf(g, need_deg[k])
		if g < gs - 0.3:
			gs = g
			faf = f
		if g <= 4.0:
			break
	# Turn inbound towards whichever side of the final approach has the lower ground.
	var turn := 1.0
	if world and world.has_method("terrain_height"):
		var gate: Vector2 = aim - dir * (faf + 1500.0)
		var hr: float = world.terrain_height((gate + right * 900.0).x, (gate + right * 900.0).y)
		var hl: float = world.terrain_height((gate - right * 900.0).x, (gate - right * 900.0).y)
		turn = 1.0 if hr <= hl else -1.0
	var n := int(roundf(land / 10.0))
	var runway := "%02d" % (36 if n == 0 else n)
	var names: PackedStringArray = str(info.get("runways", "")).split("/")
	if names.size() == 2:
		runway = names[0] if is_equal_approx(land, float(info.heading)) else names[1]
	var v: Array = _ac.v_speeds
	return {
		field = info.pos, turn = turn, faf = faf,
		icao = info.icao, name = info.name, runway = runway, heading = land,
		water = info.get("water", false),
		dir = dir, right = right, aim = aim, elev = elev,
		gs_deg = minf(gs, 7.0), tan_gs = tan(deg_to_rad(minf(gs, 7.0))), too_steep = gs > 4.5,
		speeds = [roundf(float(v[2]) * 1.6), roundf(float(v[2]) * 1.45), roundf(float(v[2]) * 1.3)],
	}


func toggle_autothrottle() -> void:
	if autothrottle:
		autothrottle = false
		_ac.notice.emit("Autothrottle off")
		return
	if _ac.throttle_axis >= 0:
		_ac.notice.emit("Autothrottle: not with a throttle lever")
		return
	if _ac.on_ground:
		_ac.notice.emit("Autothrottle: take off first")
		return
	autothrottle = true
	var kt := _ac.ias * 1.94384
	speed_target_kt = clampf(roundf(kt / 5.0) * 5.0, float(_ac.v_speeds[2]) * 1.25, float(_ac.v_speeds[3]))
	if engaged and lateral == "APR" and not approach.is_empty():
		speed_target_kt = approach.speeds[1] if approach_phase == "GS" else approach.speeds[0]
	_at_int = _ac.throttle
	_last_kt = kt
	_ac.notice.emit("Autothrottle on: %d kt  (Shift/Ctrl: ±5 kt)" % speed_target_kt)


## Throttle to hold speed_target_kt: proportional on the speed error, damped by how fast
## the speed is changing, with an integral for the steady power.
func _autothrottle(delta: float) -> void:
	var a := _ac
	if a.on_ground:
		autothrottle = false
		a.notice.emit("Autothrottle off")
		return
	var kt := a.ias * 1.94384
	_accel_kt = lerpf(_accel_kt, (kt - _last_kt) / maxf(delta, 1e-4), 0.05)
	_last_kt = kt
	var err := speed_target_kt - kt
	_at_int = clampf(_at_int + err * 0.006 * delta, 0.0, 1.0)
	var cmd := clampf(_at_int + err * 0.04 - _accel_kt * 0.08, 0.0, 1.0)
	a.throttle = move_toward(a.throttle, cmd, 0.3 * delta)


func _hold_heading() -> void:
	lateral = "HDG"
	orbiting = false
	heading_bug = roundf(_ac.heading_deg())


func disengage(reason: String) -> void:
	if engaged:
		engaged = false
		if lateral == "APR":
			lateral = "HDG"
		_ac.notice.emit(reason)


func next_destination(step: int) -> void:
	var list := airports()
	if list.is_empty():
		return
	# Cycle: none, then airports nearest first, except that one you're already at
	# (within 3 km) comes last, so the first press picks somewhere to fly to.
	var p := _ac.global_position + _ac.origin_offset
	var here := Vector2(p.x, p.z)
	var order := range(list.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var da: float = here.distance_to(list[a].pos)
		var db: float = here.distance_to(list[b].pos)
		return (da >= 3000.0 and db < 3000.0) or ((da < 3000.0) == (db < 3000.0) and da < db))
	order.push_front(-1)
	destination = order[posmod(order.find(destination) + step, order.size())]
	orbiting = false
	_update_msa()
	if lateral == "APR":
		lateral = "NAV"  # a new destination: navigate there first
	if destination < 0:
		if lateral == "NAV":
			_hold_heading()
		_ac.notice.emit("Destination: none")
		return
	# Picking a destination doesn't change what the autopilot is doing, except that
	# while it is navigating it heads for the new one.
	var ap: Dictionary = list[destination]
	var hint := "" if (engaged and lateral == "NAV") else "  (H to fly there)"
	_ac.notice.emit("Destination: %s (%s)%s" % [ap.name, ap.icao, hint])


func airports() -> Array:
	var world := get_tree().get_first_node_in_group("world")
	return world.airports() if world and world.has_method("airports") else []


## Destination airport plus distance (m) and bearing (degrees true) from the aircraft.
func destination_info() -> Dictionary:
	var list := airports()
	if destination < 0 or destination >= list.size():
		return {}
	var ap: Dictionary = list[destination].duplicate()
	var p := _ac.global_position + _ac.origin_offset
	var d: Vector2 = ap.pos - Vector2(p.x, p.z)
	ap.distance = d.length()
	ap.bearing = fposmod(rad_to_deg(atan2(d.x, -d.y)), 360.0)
	return ap


func _update_msa() -> void:
	route_msa_ft = 0
	var info := destination_info()
	var world := get_tree().get_first_node_in_group("world")
	if info.is_empty() or world == null or not world.has_method("terrain_height"):
		return
	var p := _ac.global_position + _ac.origin_offset
	var a := Vector2(p.x, p.z)
	var b: Vector2 = info.pos
	var top := 0.0
	var steps := clampi(int(a.distance_to(b) / 150.0), 1, 400)
	for k in steps + 1:
		var q := a.lerp(b, float(k) / steps)
		top = maxf(top, world.terrain_height(q.x, q.y))
	route_msa_ft = int(ceilf((top * 3.28084 + 1000.0) / 100.0) * 100.0)


func altitude_ft() -> int:
	return int(roundf(altitude_target * 3.28084))


func mode_text() -> String:
	if lateral == "APR" and not approach.is_empty():
		return "%s %s %s" % [{"POSN": "APR", "OUTB": "APR OUTB", "LOC": "LOC", "GS": "GS"}.get(approach_phase, "APR"),
			approach.icao, approach.runway]
	if lateral == "NAV":
		var info := destination_info()
		if not info.is_empty():
			return ("CIRCLE " if orbiting else "NAV ") + info.icao
	return "HDG %03d" % (int(roundf(heading_bug)) % 360)


## Called by the aircraft every physics step while engaged: sets the control surfaces.
func fly(delta: float) -> void:
	var a := _ac
	if a.on_ground:
		disengage("Autopilot off")
		return
	var basis := a.global_basis
	var pitch := _pitch()
	var bank := atan2(-basis.x.y, basis.y.y)  # right wing down is positive
	var av := basis.inverse() * a.angular_velocity
	var p := -av.z  # roll rate
	var q := av.x   # pitch rate

	# Lateral: turn towards the wanted heading (or ground track, when navigating).
	var wanted := heading_bug
	var current := a.heading_deg()
	if lateral == "NAV":
		var info := destination_info()
		if info.is_empty():
			lateral = "HDG"
		else:
			if not orbiting and info.distance < ARRIVAL_DISTANCE:
				orbiting = true
				a.notice.emit("Over %s: circling. Take over to land" % info.name)
			wanted = info.bearing
			if orbiting:
				# Keep the field on the left, nudging in or out to hold the circle.
				wanted = info.bearing + 90.0 - clampf((info.distance - ORBIT_RADIUS) / ORBIT_RADIUS * 90.0, -45.0, 90.0)
			var v := Vector2(a.linear_velocity.x, a.linear_velocity.z)
			if v.length() > 15.0:
				current = rad_to_deg(atan2(v.x, -v.y))
	var vs_ff := 0.0   # feed-forward climb rate (glidepath)
	var max_descent := MAX_VS
	if lateral == "APR":
		var g := _approach_guidance(delta)
		if g.is_empty():
			return
		wanted = g.track
		vs_ff = g.vs_ff
		max_descent = g.max_descent
		var v := Vector2(a.linear_velocity.x, a.linear_velocity.z)
		if v.length() > 15.0:
			current = rad_to_deg(atan2(v.x, -v.y))
	var err := wrapf(wanted - current, -180.0, 180.0)
	var bank_cmd := deg_to_rad(clampf(err * 1.5, -MAX_BANK_DEG, MAX_BANK_DEG))
	var aileron_cmd := clampf(1.6 * (bank_cmd - bank) - 0.35 * p, -0.5, 0.5)

	# Vertical: altitude error -> climb rate -> pitch attitude -> elevator.
	var vs := a.linear_velocity.y
	var kt := a.ias * 1.94384
	var vs_cmd := clampf(vs_ff + (altitude_target - a.global_position.y) * 0.1, -max_descent, MAX_VS)
	# Don't climb into a stall, or dive into an overspeed (limits from the aircraft's
	# airspeed dial: a margin over the stall, clean or with flaps, and just past the top
	# of the green).
	var v: Array = a.v_speeds
	var stall := lerpf(float(v[2]), float(v[0]), clampf(a.flap_position / 3.0, 0.0, 1.0))
	vs_cmd = minf(vs_cmd, (kt - (stall + (18.0 if a.flap_position < 0.5 else 10.0))) * 0.4)
	vs_cmd = maxf(vs_cmd, (kt - (float(v[3]) + 6.0)) * 0.4)
	if autothrottle:
		# Climbing with the power at its limit: let the climb rate give way to hold speed.
		vs_cmd = minf(vs_cmd, maxf((kt - (speed_target_kt - 6.0)) * 0.3, -0.5))
	_pitch_int = clampf(_pitch_int + (vs_cmd - vs) * 0.012 * delta, deg_to_rad(-8.0), deg_to_rad(12.0))
	var pitch_cmd := clampf(_pitch_int + (vs_cmd - vs) * 0.02, deg_to_rad(-10.0), deg_to_rad(15.0))
	var e := pitch_cmd - pitch
	_elev_int = clampf(_elev_int + e * 0.6 * delta, -0.6, 0.6)
	var elevator_cmd := clampf(_elev_int + 2.2 * e - 0.5 * q, -0.7, 0.7)

	# Yaw damper: keep the ball centred.
	_yaw_int = clampf(_yaw_int + a.beta * 1.5 * delta, -0.4, 0.4)
	var rudder_cmd := clampf(3.0 * a.beta + _yaw_int, -0.5, 0.5)

	var rate := 1.5 * delta  # servo speed
	a.aileron = move_toward(a.aileron, aileron_cmd, rate)
	a.elevator = move_toward(a.elevator, elevator_cmd, rate)
	var pilot_rudder := Input.get_axis("yaw_left", "yaw_right") if a.player_controlled and not Input.is_action_pressed("look_hold") else 0.0
	a.rudder = clampf(pilot_rudder + rudder_cmd, -1.0, 1.0)


## Approach guidance for this step: {track (°), vs_ff (m/s), max_descent (m/s)}. Sets
## altitude_target, lowers gear and flaps, sets the approach speeds and hands over at
## minimums. Empty when it has handed over.
func _approach_guidance(delta: float) -> Dictionary:
	var a := _ac
	if approach.is_empty():
		approach = _plan_approach()
		if approach.is_empty():
			_hold_heading()
			return {}
	var faf_d: float = approach.faf
	var p3 := a.global_position + a.origin_offset
	var rel := Vector2(p3.x, p3.z) - (approach.aim as Vector2)
	var s: float = rel.dot(approach.dir)     # along the final course (negative before the aiming point)
	var x: float = rel.dot(approach.right)   # right of the centreline
	var course := rad_to_deg(atan2(approach.dir.x, -approach.dir.y))
	var gs_alt: float = approach.elev + maxf(-s, 0.0) * approach.tan_gs
	var faf_alt: float = approach.elev + faf_d * approach.tan_gs
	var v := Vector2(a.linear_velocity.x, a.linear_velocity.z)
	var gspeed := maxf(v.dot(approach.dir), 10.0)
	var speeds: Array = approach.speeds
	var kt := a.ias * 1.94384
	var vfe := float(a.v_speeds[1])

	# Terrain clearance while lining up: the highest ground between here and the start of
	# the final approach, plus 1,000 ft.
	_safe_timer -= delta
	if _safe_timer <= 0.0:
		_safe_timer = 2.0
		var world := get_tree().get_first_node_in_group("world")
		# Whatever the leg, never lower than 500 ft over the ground of the next 2 km.
		_floor_alt = 0.0
		if world and world.has_method("terrain_height"):
			var ahead := v.normalized() if v.length() > 5.0 else Vector2(sin(deg_to_rad(a.heading_deg())), -cos(deg_to_rad(a.heading_deg())))
			for k in 9:
				var q := Vector2(p3.x, p3.z) + ahead * (k * 250.0)
				_floor_alt = maxf(_floor_alt, world.terrain_height(q.x, q.y) + 150.0)
		if approach_phase == "POSN":
			world = null  # (in POSN, _valley_heading sets _safe_alt)
		else:
			_safe_alt = 0.0
		if world and world.has_method("terrain_height"):
			# Along the leg being flown: to the field, out along the final approach, or in.
			var a0 := Vector2(p3.x, p3.z)
			var a1: Vector2 = approach.field
			if approach_phase == "OUTB":
				a0 = approach.field
				a1 = approach.aim - approach.dir * (faf_d + 1500.0)
			elif approach_phase != "POSN":
				a1 = approach.aim - approach.dir * faf_d
			var n := clampi(int(a0.distance_to(a1) / 200.0), 1, 150)
			for k in n + 1:
				var q := a0.lerp(a1, float(k) / n)
				_safe_alt = maxf(_safe_alt, world.terrain_height(q.x, q.y) + 300.0)

	var track := course
	var phase := approach_phase
	var here := Vector2(p3.x, p3.z)
	var cur_track := rad_to_deg(atan2(v.x, -v.y)) if v.length() > 15.0 else a.heading_deg()
	var climbing_first := a.global_position.y < _safe_alt - 60.0 and phase != "GS" \
		and not (phase == "LOC" and s > -faf_d)
	if phase == "POSN":
		# Already lined up on the approach side: turn in. Otherwise, to the field first
		# (in the mountains, the way in is usually along the valley the runway lies in).
		var to_field: Vector2 = approach.field - here
		var heading_ok := absf(wrapf(cur_track - course, -180.0, 180.0)) < 100.0
		if s < -faf_d * 0.8 and (heading_ok or absf(x) > 1500.0):
			phase = "LOC"
		elif to_field.length() < 1500.0:
			phase = "OUTB"
			a.notice.emit("Overhead %s: outbound along the approach to runway %s" % [approach.icao, approach.runway])
		else:
			track = _valley_heading(here, rad_to_deg(atan2(to_field.x, -to_field.y)), delta)
		altitude_target = maxf(faf_alt, _safe_alt)
	if phase == "OUTB":
		# Out along the extended centreline, then a procedure turn back in.
		track = course + 180.0 + clampf(x / 1000.0 * 45.0, -45.0, 45.0)
		altitude_target = maxf(faf_alt, _safe_alt)
		if s < -faf_d - 1500.0:
			phase = "LOC"
			a.notice.emit("Turning inbound")
	if phase == "LOC" or phase == "GS":
		# Intercept at up to 45°, closing in proportionally within a kilometre. A turn of
		# more than 100° goes the planned way (towards the lower ground).
		track = course - clampf(x / 1000.0 * 45.0, -45.0, 45.0)
		if absf(wrapf(track - cur_track, -180.0, 180.0)) > 100.0:
			track = cur_track + approach.turn * 60.0
	if climbing_first:
		# Too low to head off across the terrain: climb in circles here first.
		track = cur_track - 40.0
	if phase != "GS":
		altitude_target = maxf(altitude_target, _floor_alt)
	if phase == "LOC":
		# Outside the final approach fix: down to its altitude (terrain permitting). Inside it,
		# hold altitude until the glidepath comes down to meet us.
		if s < -faf_d:
			altitude_target = maxf(faf_alt, _safe_alt)
		elif approach_phase != "LOC":
			altitude_target = maxf(altitude_target, faf_alt)
		if absf(x) < 600.0 and gs_alt <= a.global_position.y + 15.0 and s > -faf_d - 3000.0:
			phase = "GS"
			var gear := ""
			if approach.water and a.gear_down and a.retractable:
				a.toggle_gear()
				gear = ", wheels up for the water"
			elif not approach.water and a.retractable and not a.gear_down:
				a.toggle_gear()
				gear = ", gear down"
			a.notice.emit("Glidepath: descending" + gear)
	var vs_ff := 0.0
	var max_descent := MAX_VS
	if phase == "GS":
		altitude_target = gs_alt
		vs_ff = -gspeed * approach.tan_gs
		max_descent = maxf(MAX_VS, -vs_ff + 2.0)
	if phase != approach_phase:
		if phase == "LOC":
			a.notice.emit("On the final approach course to runway %s" % approach.runway)
		approach_phase = phase

	# Configure: flaps 10 lining up, 20 on the glidepath, full on short final.
	var want_flaps := 1 if phase == "LOC" and s > -faf_d - 4000.0 else 0
	if phase == "GS":
		want_flaps = 3 if s > -2500.0 else 2
	want_flaps = mini(want_flaps, a.flap_cl.size() - 1)
	if a.flaps < want_flaps and kt < vfe - 3.0:
		a.flaps += 1
		a.notice.emit("Flaps %d°" % int(a.flap_deg[a.flaps]))
	if autothrottle:
		speed_target_kt = speeds[0] if phase != "GS" else (speeds[2] if s > -2500.0 else speeds[1])
		if a.flaps == 0 and phase != "GS":
			speed_target_kt = maxf(speed_target_kt, minf(speeds[0], vfe - 5.0))

	# Minimums: hand over.
	if phase == "GS" and a.global_position.y - approach.elev < MINIMUMS:
		var at := autothrottle
		disengage("Minimums: autopilot off. Your airplane: power back, flare and land")
		if at:
			autothrottle = false
		return {}
	return {track = track, vs_ff = vs_ff, max_descent = max_descent}


## On the way to the field: of the headings within 60° of `direct`, the one with the
## lowest ground over the next 4 km, with a small cost for wandering off the direct
## line, so it follows lakes and valleys instead of crossing ridges. Re-chosen every
## couple of seconds. Also sets _safe_alt for that heading.
var _valley_timer := 0.0
var _valley_track := 0.0

func _valley_heading(here: Vector2, direct: float, delta: float) -> float:
	_valley_timer -= delta
	if _valley_timer > 0.0:
		return _valley_track
	_valley_timer = 2.0
	var world := get_tree().get_first_node_in_group("world")
	if world == null or not world.has_method("terrain_height"):
		_valley_track = direct
		return direct
	var best := INF
	var reach := minf(4000.0, here.distance_to(approach.field))
	for off in range(-60, 61, 10):
		var hdg := direct + off
		var dir := Vector2(sin(deg_to_rad(hdg)), -cos(deg_to_rad(hdg)))
		var top := -INF
		for k in range(1, 11):
			var q := here + dir * (reach * k / 10.0)
			top = maxf(top, world.terrain_height(q.x, q.y))
		var cost := top + absf(off) * 6.0
		if cost < best:
			best = cost
			_valley_track = hdg
			_safe_alt = top + 300.0
	return _valley_track


func _pitch() -> float:
	return asin(clampf(-_ac.global_basis.z.y, -1.0, 1.0))


## True on the first press, then repeatedly while held.
func _repeat_pressed(action: StringName, delta: float) -> bool:
	if Input.is_action_just_pressed(action):
		_repeat[action] = 0.45
		return true
	if Input.is_action_pressed(action):
		_repeat[action] = _repeat.get(action, 0.45) - delta
		if _repeat[action] <= 0.0:
			_repeat[action] = 0.1
			return true
	return false
