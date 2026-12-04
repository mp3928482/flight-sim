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
##        autothrottle on, slows to approach speed.
##        Autoland (F4, on by default): at 100 ft, if the approach is stabilised, it lands:
##        it flares, closes the throttle, lines the nose up with the runway, touches down,
##        holds the centreline and brakes to taxi speed, then hands over. With autoland off,
##        or an approach that isn't stabilised, it hands over at 100 ft instead.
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
const ARRIVAL_DISTANCE := 2500.0 # m from the field where NAV starts circling (autoland off)
const AUTO_APPROACH_DISTANCE := 12000.0  # m: NAV with autoland on starts the approach here
const MAX_BANK_DEG := 25.0
const TURN_IN_BANK_DEG := 30.0   # the turn back inbound, slowed down: steeper, tighter
const MAX_VS := 3.5              # m/s (about 700 ft/min)
const FAF_DISTANCE := 7000.0     # m from the aiming point: where the glidepath starts
const MINIMUMS := 30.0           # m (100 ft) above the runway: autoland or hand over
const TOUCHDOWN_SINK := 0.35     # m/s (about 70 ft/min) the flare aims to touch down at
const TAXI_SPEED := 4.0          # m/s (8 kt): the rollout hands over below this

var engaged := false
var lateral := "HDG"
var heading_bug := 0.0       # degrees true
var altitude_target := 0.0   # m above sea level
var destination := -1        # index into airports(); -1 = none
var orbiting := false
var _auto_tried := false  # NAV has started the approach to this destination by itself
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
                            # centreline inbound, "GS" on the glidepath; then, autolanding,
                            # "LAND" below 100 ft, "FLARE" and "ROLL" (the rollout)
## Autoland: land from the approach instead of handing over at 100 ft.
var autoland := true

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
var _replanned := false   # planned again within 15 km, once the terrain there has loaded
var _circle_dir := 0.0     # climbing in circles: 1 right, -1 left, 0 not circling
var _circle_centre := Vector2.ZERO
var _circle_r := 0.0
var _climb_straight := false  # climbing straight ahead first, on _climb_track, while that's clear
var _climb_track := 0.0
var _climb_timer := 0.0
var _turning_back := false    # in the turn back inbound, from the outbound leg, until lined up
var _flare_h := 0.0        # wheel height (m) the flare began at
var _flare_sink := 0.0     # sink rate (m/s) when it began
var _roll_time := 0.0      # seconds since touchdown
var _air_time := 0.0       # seconds off the ground during the rollout (a bounce)
var _touchdown := {}       # for the touchdown report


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
	if Input.is_action_just_pressed("autoland"):
		if engaged and lateral == "NAV" and destination >= 0:
			# Flying to a destination: "land there". Autoland on, and the approach now.
			autoland = true
			_auto_tried = true
			start_approach()
		else:
			autoland = not autoland
			_ac.notice.emit("Autoland: on" if autoland else "Autoland: off (hands over at 100 ft)")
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
		_auto_tried = false
		var then := ", or by itself 12 km out" if autoland else ""
		_ac.notice.emit("Autopilot: %s, ALT %d ft  (H again or F4: approach and land%s)" % [mode_text(), altitude_ft(), then])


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
	_replanned = false
	_circle_dir = 0.0
	_climb_straight = false
	_turning_back = false
	_safe_timer = 0.0
	if autothrottle:
		speed_target_kt = approach.speeds[0]
	elif _ac.throttle_axis < 0 and not _ac.on_ground:
		# The approach (and autoland) needs the approach speeds: the autothrottle flies them.
		toggle_autothrottle()
	var msg := "Autopilot: approach runway %s at %s, glidepath %.1f°" % [approach.runway, approach.icao, approach.gs_deg]
	if approach.too_steep:
		msg += " (high ground on final: steep)"
	if _straight_in(approach):
		msg += ", straight in"
	else:
		# Lined up for a runway, but too high to get down from here: say so, or the
		# circuit it flies instead looks like it's ignoring the runway ahead.
		for e in [_plan_end(destination_info(), approach.heading), _plan_end(destination_info(), fposmod(approach.heading + 180.0, 360.0))]:
			var p3 := _ac.global_position + _ac.origin_offset
			var s: float = (Vector2(p3.x, p3.z) - (e.aim as Vector2)).dot(e.dir)
			var high := _too_high_by(e, s)
			if high > 0.0 and _straight_in_ignoring_height(e):
				msg += ". %d ft too high for a straight-in to runway %s: going round" % [roundi(high * 3.28084 / 100.0) * 100, e.runway]
				break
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
	# Already lined up for one end, with no more than 10 kt of tailwind: that one, straight in.
	for e in ends:
		if _straight_in(e) and head.call(e) > -10.0:
			return e
	return best


## Whether the aircraft is lined up for a straight-in to this runway end: on its extended
## centreline (within 1 km and 30°), 1.5–20 km out, and not so high it can't get down
## (a path of 7° at most).
func _straight_in_ignoring_height(e: Dictionary) -> bool:
	var a := _ac
	if a.on_ground:
		return false
	var p3 := a.global_position + a.origin_offset
	var rel := Vector2(p3.x, p3.z) - (e.aim as Vector2)
	var s: float = rel.dot(e.dir)
	var x: float = rel.dot(e.right)
	var v := Vector2(a.linear_velocity.x, a.linear_velocity.z)
	var trk := rad_to_deg(atan2(v.x, -v.y)) if v.length() > 15.0 else a.heading_deg()
	if absf(wrapf(trk - float(e.heading), -180.0, 180.0)) > 30.0:
		return false
	if s > -1500.0 or s < -20000.0 or absf(x) > maxf(1000.0, -s * 0.15):
		return false
	return true


func _straight_in(e: Dictionary) -> bool:
	if not _straight_in_ignoring_height(e):
		return false
	var p3 := _ac.global_position + _ac.origin_offset
	return _too_high_by(e, (Vector2(p3.x, p3.z) - (e.aim as Vector2)).dot(e.dir)) <= 0.0


## How far above the steepest path it could still come down (7°, or the glidepath plus
## 1°, if steeper) it is, `s` metres along runway end `e`'s final approach.
func _too_high_by(e: Dictionary, s: float) -> float:
	var above: float = _ac.global_position.y - float(e.elev)
	return above + s * tan(deg_to_rad(maxf(7.0, float(e.gs_deg) + 1.0)))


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
	var v: Array = _ac.v_speeds
	var speeds := [roundf(float(v[2]) * 1.6), roundf(float(v[2]) * 1.45), roundf(float(v[2]) * 1.3)]
	if _ac.vref_kt > 0.0:
		speeds = [roundf(_ac.vref_kt * 1.35), roundf(_ac.vref_kt * 1.2), _ac.vref_kt]
	# Fly the outbound leg off to the other side of the centreline, by the width of the
	# turn back inbound, so that turn ends on the centreline instead of a turn's width
	# past it: as far over as the ground there doesn't make the outbound leg fly higher.
	var offset := 0.0
	if world and world.has_method("terrain_height"):
		var r := turn_radius(float(speeds[2]), TURN_IN_BANK_DEG)
		var line_top := func(off: float) -> float:
			var top := -INF
			for k in int((faf + 2000.0) / 250.0) + 1:
				var q: Vector2 = aim - dir * (k * 250.0) - right * turn * off
				top = maxf(top, world.terrain_height(q.x, q.y))
			return top
		# (Outbound it flies at the final approach fix's height, or 300 m over the ground.)
		var out_alt := maxf(elev + faf * tan(deg_to_rad(minf(gs, 7.0))), float(line_top.call(0.0)) + 300.0)
		for f in [1.0, 0.75, 0.5, 0.25]:
			var off: float = 2.0 * r * float(f)
			if float(line_top.call(off)) + 300.0 <= out_alt + 30.0 and float(line_top.call(off + 300.0)) + 200.0 <= out_alt + 30.0:
				offset = -turn * off
				break
	var n := int(roundf(land / 10.0))
	var runway := "%02d" % (36 if n == 0 else n)
	var names: PackedStringArray = str(info.get("runways", "")).split("/")
	if names.size() == 2:
		runway = names[0] if is_equal_approx(land, float(info.heading)) else names[1]
	return {
		field = info.pos, turn = turn, offset = offset, faf = faf, width = float(info.get("width", 25.0)),
		icao = info.icao, name = info.name, runway = runway, heading = land,
		water = info.get("water", false),
		dir = dir, right = right, aim = aim, elev = elev,
		gs_deg = minf(gs, 7.0), tan_gs = tan(deg_to_rad(minf(gs, 7.0))), too_steep = gs > 4.5,
		speeds = speeds,
	}


## The radius of a turn at this airspeed and bank (with a margin for wind).
func turn_radius(kt: float, bank_deg: float) -> float:
	var ms := kt / 1.94384 + 3.0
	return ms * ms / (9.81 * tan(deg_to_rad(bank_deg)))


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
	_auto_tried = false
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
		return "%s %s %s" % [{"POSN": "APR", "OUTB": "APR OUTB", "LOC": "LOC", "GS": "GS", "LAND": "LAND",
			"FLARE": "FLARE", "ROLL": "ROLLOUT"}.get(approach_phase, "APR"),
			approach.icao, approach.runway]
	if lateral == "NAV":
		var info := destination_info()
		if not info.is_empty():
			return ("CIRCLE " if orbiting else "NAV ") + info.icao
	return "HDG %03d" % (int(roundf(heading_bug)) % 360)


## Called by the aircraft every physics step while engaged: sets the control surfaces.
func fly(delta: float) -> void:
	var a := _ac
	if lateral == "APR" and approach_phase in ["LAND", "FLARE", "ROLL"]:
		if a.on_ground or approach_phase != "LAND":
			_autoland(delta)
			return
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
			if autoland and not _auto_tried and info.distance < AUTO_APPROACH_DISTANCE:
				# Nearly there, with autoland on: fly the approach and land, rather than
				# circle the field waiting to be told to.
				_auto_tried = true
				a.notice.emit("Nearing %s: starting the approach to land" % info.icao)
				start_approach()
			if lateral == "NAV" and not orbiting and info.distance < ARRIVAL_DISTANCE:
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
	var bank_limit := MAX_BANK_DEG
	var max_climb := MAX_VS
	if lateral == "APR":
		var g := _approach_guidance(delta)
		if g.is_empty():
			return
		wanted = g.track
		vs_ff = g.vs_ff
		max_descent = g.max_descent
		bank_limit = g.bank
		max_climb = g.max_climb
		var v := Vector2(a.linear_velocity.x, a.linear_velocity.z)
		if v.length() > 15.0:
			current = rad_to_deg(atan2(v.x, -v.y))
	var err := wrapf(wanted - current, -180.0, 180.0)
	var bank_cmd := deg_to_rad(clampf(err * 1.5, -bank_limit, bank_limit))
	var aileron_cmd := clampf(1.6 * (bank_cmd - bank) - 0.35 * p, -0.5, 0.5)

	# Vertical: altitude error -> climb rate -> pitch attitude -> elevator.
	var vs := a.linear_velocity.y
	var kt := a.ias * 1.94384
	var vs_cmd := clampf(vs_ff + (altitude_target - a.global_position.y) * 0.1, -max_descent, max_climb)
	# Don't climb into a stall, or dive into an overspeed (limits from the aircraft's
	# airspeed dial: a margin over the stall, clean or with flaps, and just past the top
	# of the green).
	var v: Array = a.v_speeds
	var stall := lerpf(float(v[2]), float(v[0]), clampf(a.flap_position / 3.0, 0.0, 1.0))
	vs_cmd = minf(vs_cmd, (kt - (stall + (18.0 if a.flap_position < 0.5 else 10.0))) * 0.4)
	vs_cmd = maxf(vs_cmd, (kt - (float(v[3]) + 6.0)) * 0.4)
	if a.flap_position > 0.1:
		# Flaps out: ease the descent before passing the top of the white arc.
		vs_cmd = maxf(vs_cmd, (kt - (float(v[1]) - 4.0)) * 0.5)
	if autothrottle:
		# Climbing with the power at its limit: let the climb rate give way to hold speed.
		vs_cmd = minf(vs_cmd, maxf((kt - (speed_target_kt - 6.0)) * 0.3, -0.5))
	_pitch_int = clampf(_pitch_int + (vs_cmd - vs) * 0.012 * delta, deg_to_rad(-8.0), deg_to_rad(12.0))
	# (Down to 12° nose down when catching a glidepath from above, otherwise 10°.)
	var nose_down := 12.0 if max_descent > MAX_VS + 0.5 else 10.0
	var pitch_cmd := clampf(_pitch_int + (vs_cmd - vs) * 0.02, deg_to_rad(-nose_down), deg_to_rad(15.0))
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
	# Planned from far away, the terrain near the field may not have loaded yet (it then
	# reads as flat): plan the same runway end again once within 15 km, before the glidepath.
	if not _replanned and approach_phase != "GS" and approach_phase not in ["LAND", "FLARE", "ROLL"]:
		var info := destination_info()
		if not info.is_empty() and info.distance < 15000.0:
			_replanned = true
			var again := _plan_end(info, approach.heading)
			if absf(again.gs_deg - approach.gs_deg) > 0.05 or again.faf != approach.faf:
				var msg := "Approach to runway %s re-planned for the terrain: glidepath %.1f°" % [again.runway, again.gs_deg]
				if again.too_steep:
					msg += " (steep)"
				a.notice.emit(msg)
			approach = again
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
			var off: Vector2 = approach.right * float(approach.get("offset", 0.0)) if approach_phase == "OUTB" else Vector2.ZERO
			var n := clampi(int(a0.distance_to(a1) / 200.0), 1, 150)
			for k in n + 1:
				var q := a0.lerp(a1, float(k) / n)
				_safe_alt = maxf(_safe_alt, world.terrain_height(q.x, q.y) + 300.0)
				if off != Vector2.ZERO:
					q += off
					_safe_alt = maxf(_safe_alt, world.terrain_height(q.x, q.y) + 300.0)
			if approach_phase == "OUTB":
				# And where the turn back inbound will go: from the outbound leg (off to one
				# side) to 900 m past the centreline the other way. Climb for it before
				# getting there.
				var side: Vector2 = approach.right * float(approach.turn)
				var from := -absf(float(approach.get("offset", 0.0)))
				for k in int((900.0 - from) / 300.0) + 1:
					for e in [-300.0, 0.0, 300.0, 600.0]:
						var q: Vector2 = a1 + side * (from + k * 300.0) + (approach.dir as Vector2) * float(e)
						_safe_alt = maxf(_safe_alt, world.terrain_height(q.x, q.y) + 200.0)

	var track := course
	var phase := approach_phase
	var here := Vector2(p3.x, p3.z)
	var cur_track := rad_to_deg(atan2(v.x, -v.y)) if v.length() > 15.0 else a.heading_deg()
	var lined_up := absf(x) < 150.0 and absf(wrapf(cur_track - course, -180.0, 180.0)) < 20.0
	# (Or under 400 ft over the ground, as just after taking off: no turns that low.)
	var low := a.height_agl < 120.0 and not a.on_ground
	var climbing_first := (a.global_position.y < _safe_alt - 60.0 or low) and phase != "GS" and phase != "LAND" \
		and not (phase == "LOC" and s > -faf_d)
	if phase == "POSN":
		# Already lined up on the approach side: turn in. Otherwise, to the field first
		# (in the mountains, the way in is usually along the valley the runway lies in).
		var to_field: Vector2 = approach.field - here
		var heading_ok := absf(wrapf(cur_track - course, -180.0, 180.0)) < 100.0
		if (s < -faf_d * 0.8 and (heading_ok or absf(x) > 1500.0)) or _straight_in(approach):
			phase = "LOC"
		elif to_field.length() < 1500.0:
			phase = "OUTB"
			a.notice.emit("Overhead %s: outbound along the approach to runway %s" % [approach.icao, approach.runway])
		else:
			track = _valley_heading(here, rad_to_deg(atan2(to_field.x, -to_field.y)), delta)
		altitude_target = maxf(faf_alt, _safe_alt)
	if phase == "OUTB":
		# Out alongside the extended centreline (off to the side away from the turn, so the
		# turn back in ends on it), then a 180° turn back in.
		var off: float = approach.get("offset", 0.0)
		track = course + 180.0 + clampf((x - off) / 1000.0 * 45.0, -45.0, 45.0)
		altitude_target = maxf(faf_alt, _safe_alt)
		if s < -faf_d - 1500.0:
			phase = "LOC"
			_turning_back = true
			a.notice.emit("Turning inbound")
	if phase == "LOC" or phase == "GS" or phase == "LAND":
		# Intercept at up to 45°, closing in proportionally within a kilometre. A turn of
		# more than 100° goes the planned way (towards the lower ground).
		# Tighter close in, so it crosses the threshold on the centreline.
		var gain_m := lerpf(200.0, 1000.0, clampf(-s / 4000.0, 0.0, 1.0))
		track = course - clampf(x / gain_m * 45.0, -45.0, 45.0)
		if absf(wrapf(track - cur_track, -180.0, 180.0)) > 100.0:
			track = cur_track - approach.turn * 60.0  # (outbound, a left turn heads to the approach's right)
	if climbing_first and _circle_dir == 0.0:
		# Too low to head off across the terrain. Climb out on the heading nearest the way
		# it's going whose ground ahead stays under a steady climb: straight ahead if that's
		# clear. Low down (just after taking off, say) always, and on until there's room
		# to circle: a steep turn low down, near hills, is how it would hit them.
		# Re-checked every second.
		_climb_timer -= delta
		if _climb_timer <= 0.0:
			_climb_timer = 1.0
			var y := a.global_position.y
			var e := _escape_heading(here, cur_track, y, 0.06)
			var r := 1.3 * v.length_squared() / (9.81 * tan(deg_to_rad(MAX_BANK_DEG)))
			if low or float(e[1]) >= 40.0 or (_climb_straight and _ground_around(here, 2.0 * r + 200.0) + 60.0 > y):
				# Stay on the heading already chosen while it still clears the ground: changing
				# its mind every second, it would weave about low down.
				var keep := _climb_margin(here, _climb_track, y, 0.06) if _climb_straight else -INF
				if not (keep >= 20.0 or keep >= float(e[1]) - 20.0):
					_climb_track = e[0]
				_climb_straight = true
			else:
				_climb_straight = false
		if _climb_straight:
			track = _climb_track
	if not climbing_first:
		_climb_straight = false
		_climb_timer = 0.0
	if climbing_first and not _climb_straight:
		# Otherwise climb in circles here, around a fixed point so the circle doesn't
		# drift. Already turning: keep turning that way (reversing a turn in a valley is
		# the dangerous move). Otherwise towards the side with the lower ground.
		if _circle_dir == 0.0:
			var bank := atan2(-a.global_basis.x.y, a.global_basis.y.y)
			_circle_r = maxf(1.3 * v.length_squared() / (9.81 * tan(deg_to_rad(MAX_BANK_DEG))), 300.0)
			if absf(bank) > deg_to_rad(10.0):
				_circle_dir = signf(bank)
			else:
				_circle_dir = _circle_side(here, cur_track, _circle_r)
			var rad := deg_to_rad(cur_track)
			_circle_centre = here + Vector2(cos(rad), sin(rad)) * _circle_dir * _circle_r
		var to_c := _circle_centre - here
		var bearing := rad_to_deg(atan2(to_c.x, -to_c.y))
		track = bearing - _circle_dir * (90.0 - clampf((to_c.length() - _circle_r) / _circle_r * 90.0, -45.0, 90.0))
	else:
		_circle_dir = 0.0
	if phase != "GS" and phase != "LAND":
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
	if phase == "GS" or phase == "LAND":
		altitude_target = gs_alt
		vs_ff = -gspeed * approach.tan_gs
		# Well above the glidepath (turning in high, in the mountains): come down faster to
		# catch it, up to about 1,300 ft/min, rather than reach minimums still high.
		var high := a.global_position.y - gs_alt
		# (Only once established: lined up, near the centreline. Not in the turn onto it.)
		max_descent = maxf(MAX_VS, -vs_ff + 2.0 + (clampf(high / 20.0, 0.0, 3.0) if lined_up else 0.0))
		if not lined_up:
			# Still turning onto the final approach: not below the ground ahead plus 500 ft.
			altitude_target = maxf(altitude_target, _floor_alt)
	if phase != approach_phase:
		if phase == "LOC":
			a.notice.emit("On the final approach course to runway %s" % approach.runway)
		approach_phase = phase

	# Configure: flaps 10 lining up, 20 on the glidepath, full on short final.
	var want_flaps := 1 if phase == "LOC" and s > -faf_d - 4000.0 else 0
	# Slowed down, with flaps 20, for the turn back inbound: a tighter turn.
	# (From the end of the outbound leg until lined up on the final approach.)
	if lined_up or phase not in ["LOC", "GS"]:
		_turning_back = false
	var turning_in := (phase == "OUTB" and s < -faf_d - 300.0) or _turning_back
	if turning_in:
		want_flaps = maxi(want_flaps, 2)
	if phase == "GS" or phase == "LAND":
		# Full flap on short final, or sooner to get down to a glidepath it's above.
		want_flaps = 3 if s > -2500.0 or a.global_position.y - gs_alt > 25.0 else 2
	want_flaps = mini(want_flaps, a.flap_cl.size() - 1)
	if a.flaps < want_flaps and kt < vfe - 3.0:
		a.flaps += 1
		a.notice.emit("Flaps %d°" % int(a.flap_deg[a.flaps]))
	if autothrottle:
		var on_gs := phase == "GS" or phase == "LAND"
		speed_target_kt = speeds[0] if not on_gs else (speeds[2] if s > -2500.0 else speeds[1])
		if phase == "LOC" and s < -faf_d - 500.0:
			speed_target_kt = speeds[1]
		if turning_in:
			speed_target_kt = speeds[2]
		if a.flaps == 0 and not on_gs:
			speed_target_kt = maxf(speed_target_kt, minf(speeds[0], vfe - 5.0))

	# Minimums: land, if it's stabilised and autoland is on; otherwise hand over.
	if phase == "GS" and a.global_position.y - approach.elev < MINIMUMS:
		var why := _unstabilised(x, a.global_position.y - gs_alt, kt)
		if autoland and why == "":
			approach_phase = "LAND"
			a.notice.emit("Minimums: autoland. Hands off, or push the stick to take over")
		else:
			var at := autothrottle
			var msg := "Minimums: autopilot off. Your airplane: power back, flare and land"
			if autoland:
				msg = "Minimums: not stabilised (%s). Your airplane" % why
			disengage(msg)
			if at:
				autothrottle = false
			return {}
	# Low enough: the flare.
	if approach_phase == "LAND":
		var h := wheel_height()
		var sink := maxf(-a.linear_velocity.y, 0.5)
		if h < clampf(sink * 3.5, 4.0, 10.0):
			_start_flare(h, sink)
	var bank := TURN_IN_BANK_DEG if turning_in and phase != "OUTB" and not climbing_first else MAX_BANK_DEG
	# (Climbing out low: as steeply as it can, the speed limits permitting.)
	var max_climb := 6.0 if _climb_straight and climbing_first else MAX_VS
	return {track = track, vs_ff = vs_ff, max_descent = max_descent, bank = bank, max_climb = max_climb}


## Climbing out: of the headings up to 120° either side of `track_deg`, the nearest
## one whose ground for the next 3 km (and 100 m either side) stays under a climb of
## `grad` from `alt` with 40 m to spare. [heading, margin]; if none, the one with the
## most margin (how far under that climb its highest ground is).
func _escape_heading(here: Vector2, track_deg: float, alt: float, grad: float) -> Array:
	var world := get_tree().get_first_node_in_group("world")
	if world == null or not world.has_method("terrain_height"):
		return [track_deg, INF]
	var best := [track_deg, -INF]
	var best_score := -INF
	for k in 17:
		var off := 15.0 * floorf((k + 1) / 2.0) * (1.0 if k % 2 == 1 else -1.0)
		var margin := _climb_margin(here, track_deg + off, alt, grad)
		if margin >= 40.0:
			return [track_deg + off, margin]
		# (Failing that, the most margin, less 1 m for every 5° of turn.)
		var score := margin - absf(off) * 0.2
		if score > best_score:
			best_score = score
			best = [track_deg + off, margin]
	return best


## How far under a climb of `grad` from `alt` the highest ground is, for the next 3 km
## along `track_deg` (and 100 m either side).
func _climb_margin(here: Vector2, track_deg: float, alt: float, grad: float) -> float:
	var world := get_tree().get_first_node_in_group("world")
	if world == null or not world.has_method("terrain_height"):
		return INF
	var rad := deg_to_rad(track_deg)
	var fwd := Vector2(sin(rad), -cos(rad))
	var right := Vector2(cos(rad), sin(rad))
	var margin := INF
	for j in range(1, 13):
		var d := j * 250.0
		for side in [-100.0, 0.0, 100.0]:
			var q: Vector2 = here + fwd * d + right * float(side)
			margin = minf(margin, alt + d * grad - world.terrain_height(q.x, q.y))
	return margin


## The highest ground within `radius` of here.
func _ground_around(here: Vector2, radius: float) -> float:
	var world := get_tree().get_first_node_in_group("world")
	if world == null or not world.has_method("terrain_height"):
		return -INF
	var top: float = world.terrain_height(here.x, here.y)
	for k in 12:
		var ang := TAU * k / 12.0
		for f in [0.33, 0.67, 1.0]:
			var q: Vector2 = here + Vector2(cos(ang), sin(ang)) * radius * float(f)
			top = maxf(top, world.terrain_height(q.x, q.y))
	return top


## Why the approach isn't stabilised at minimums (empty if it is): off the centreline,
## off the glidepath, or too fast or slow for the final approach speed.
func _unstabilised(x: float, gs_dev: float, kt: float) -> String:
	var final_kt: float = approach.speeds[2]
	if absf(x) > float(approach.width) * 0.5 + 10.0:
		return "%d m %s of the centreline" % [roundi(absf(x)), "right" if x > 0.0 else "left"]
	if absf(gs_dev) > 15.0:
		return "%d ft %s the glidepath" % [roundi(absf(gs_dev) * 3.28084), "above" if gs_dev > 0.0 else "below"]
	if kt < final_kt - 6.0 or kt > final_kt + 15.0:
		return "%d kt, wants %d" % [roundi(kt), roundi(final_kt)]
	return ""


## Height of the lowest wheel (or float keel, wheels up) above the ground or water.
func wheel_height() -> float:
	var a := _ac
	var low := 0.0
	if a.gear_position >= 1.0:
		for gp in a.gear_points:
			low = minf(low, (gp[0] as Vector3).y - a.suspension_length - a.wheel_radius)
	if a.floats:
		for fp in a.float_points:
			low = minf(low, (fp[0] as Vector3).y)
	return a.height_agl + low


## True while autoland has the throttle (the flare and rollout): the throttle keys do nothing.
func has_throttle() -> bool:
	return engaged and lateral == "APR" and approach_phase in ["FLARE", "ROLL"]


func _start_flare(h: float, sink: float) -> void:
	approach_phase = "FLARE"
	_flare_h = maxf(h, 1.0)
	_flare_sink = sink
	autothrottle = false
	if _ac.throttle_axis >= 0:
		_ac.notice.emit("Flare: close the throttle")
	else:
		_ac.notice.emit("Flare")


## The flare, touchdown and rollout. Flare: the sink rate eases off in proportion to the
## height (an exponential flare), down to TOUCHDOWN_SINK at the runway, with the throttle
## closing; the rudder lines the nose up with the runway and the ailerons hold the track
## (wing down into any crosswind). Rollout: nose down, steer along the centreline, brake
## to taxi speed, hand over.
func _autoland(delta: float) -> void:
	var a := _ac
	var basis := a.global_basis
	var pitch := _pitch()
	var bank := atan2(-basis.x.y, basis.y.y)
	var av := basis.inverse() * a.angular_velocity
	var p := -av.z
	var q := av.x
	var r := rad_to_deg(-av.y)  # yaw rate, nose right +, °/s
	var p3 := a.global_position + a.origin_offset
	var rel := Vector2(p3.x, p3.z) - (approach.aim as Vector2)
	var s: float = rel.dot(approach.dir)
	var x: float = rel.dot(approach.right)
	var course := rad_to_deg(atan2(approach.dir.x, -approach.dir.y))
	var v := Vector2(a.linear_velocity.x, a.linear_velocity.z)
	var gspeed := v.length()
	var h := wheel_height()
	var vs := a.linear_velocity.y
	var pilot_rudder := Input.get_axis("yaw_left", "yaw_right") if a.player_controlled and not Input.is_action_pressed("look_hold") else 0.0

	if a.on_ground and approach_phase != "ROLL":
		approach_phase = "ROLL"
		_roll_time = 0.0
		_air_time = 0.0
		_touchdown = {kt = a.ias * 1.94384, fpm = -vs * 196.85, x = x, s = s}
		a.notice.emit("Touchdown: %d kt, %d ft/min, %d m %s of the centreline, %d m past the aiming point" % [
			roundi(_touchdown.kt), roundi(maxf(_touchdown.fpm, 0.0)), roundi(absf(x)),
			"right" if x > 0.0 else "left", roundi(s)])
	elif approach_phase == "ROLL":
		# Bounced (off the ground for a while, well clear of it): flare again from here.
		_air_time = 0.0 if a.on_ground else _air_time + delta
		if _air_time > 0.3 and h > 1.0 and h < 30.0:
			approach_phase = "FLARE"
			_flare_h = h + 0.5
			_flare_sink = maxf(-vs, 0.5)
	a.throttle = move_toward(a.throttle, 0.0, 0.3 * delta)

	if approach_phase == "FLARE":
		# Track: along the centreline, closing gently on it. Bank no more than 8°.
		var cur_track := rad_to_deg(atan2(v.x, -v.y)) if gspeed > 5.0 else a.heading_deg()
		var want_track := course - clampf(x / 150.0 * 20.0, -10.0, 10.0)
		var bank_cmd := deg_to_rad(clampf(wrapf(want_track - cur_track, -180.0, 180.0) * 1.5, -8.0, 8.0))
		var aileron_cmd := clampf(1.6 * (bank_cmd - bank) - 0.35 * p, -0.5, 0.5)
		# Nose along the runway (decrab).
		var herr := wrapf(course - a.heading_deg(), -180.0, 180.0)
		var rudder_cmd := clampf(0.06 * herr - 0.08 * r, -0.7, 0.7)
		# Sink rate in proportion to the height.
		var vs_cmd := -lerpf(TOUCHDOWN_SINK, _flare_sink, clampf(h / _flare_h, 0.0, 1.0))
		_pitch_int = clampf(_pitch_int + (vs_cmd - vs) * 0.12 * delta, deg_to_rad(-5.0), deg_to_rad(12.0))
		var pitch_cmd := clampf(_pitch_int + (vs_cmd - vs) * 0.12, deg_to_rad(-5.0), deg_to_rad(12.0))
		var e := pitch_cmd - pitch
		_elev_int = clampf(_elev_int + e * 0.8 * delta, -0.7, 0.7)
		var elevator_cmd := clampf(_elev_int + 2.5 * e - 0.5 * q, -0.85, 0.85)
		var rate := 2.0 * delta
		a.aileron = move_toward(a.aileron, aileron_cmd, rate)
		a.elevator = move_toward(a.elevator, elevator_cmd, rate)
		a.rudder = clampf(pilot_rudder + rudder_cmd, -1.0, 1.0)
		return

	# Rollout.
	_roll_time += delta
	var on_water: bool = a.afloat
	a.aileron = move_toward(a.aileron, clampf(-1.2 * bank - 0.3 * p, -0.5, 0.5), 1.5 * delta)
	# Lower the nose gently (on floats, keep the stick back to keep the bows up), with a
	# little forward stick while the nose is still high, so a fast touchdown doesn't
	# fly off again.
	var lower := -0.2 if pitch > deg_to_rad(2.5) and a.ias > 20.0 else 0.0
	a.elevator = move_toward(a.elevator, 0.3 if on_water else lower, 0.5 * delta)
	var want := course - clampf(x * 1.5, -8.0, 8.0)
	var err := wrapf(want - a.heading_deg(), -180.0, 180.0)
	a.rudder = clampf(pilot_rudder + 0.12 * err - 0.12 * r, -1.0, 1.0)
	if not on_water and _roll_time > 1.5 and pitch < deg_to_rad(3.0):
		# Firmer while fast, easing off towards taxi speed.
		a.brakes = maxf(a.brakes, clampf(0.15 + gspeed / 25.0, 0.15, 0.6))
	if gspeed < TAXI_SPEED:
		var landed := "Landed at %s. Autopilot off: your airplane" % approach.icao
		disengage(landed)
		approach_phase = ""
		_pitch_int = 0.0


## Which way to circle from here: the side (1 right, -1 left) whose circle of radius r,
## plus a margin, has the lower highest ground. On a tie, the approach's planned turn.
func _circle_side(here: Vector2, track_deg: float, r: float) -> float:
	var world := get_tree().get_first_node_in_group("world")
	if world == null or not world.has_method("terrain_height"):
		return -1.0
	var rad := deg_to_rad(track_deg)
	var right := Vector2(cos(rad), sin(rad))
	var tops := {}
	for side in [1.0, -1.0]:
		var centre: Vector2 = here + right * float(side) * r
		var top := -INF
		for k in 16:
			var ang := TAU * k / 16.0
			for radius in [r, r + 200.0]:
				var q: Vector2 = centre + Vector2(cos(ang), sin(ang)) * float(radius)
				top = maxf(top, world.terrain_height(q.x, q.y))
		tops[side] = top
	if absf(tops[1.0] - tops[-1.0]) < 20.0:
		return float(approach.get("turn", -1.0))
	return 1.0 if tops[1.0] < tops[-1.0] else -1.0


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
