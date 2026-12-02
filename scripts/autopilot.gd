class_name Autopilot
extends Node
## A simple two-axis autopilot with direct-to navigation, like a basic GPS autopilot in
## a light aircraft. It flies the elevator, ailerons and a little rudder; the throttle
## stays yours, and it holds altitude by pitch, so watch the airspeed.
##
## Turning it on (P) always holds the heading and altitude you have, whether or not
## a destination is chosen. Navigating is a separate choice: H, or P while the map is open.
##
## Lateral modes:
##   HDG  hold the heading bug (set to the current heading when you engage)
##   NAV  fly direct to the destination airport, then circle overhead (left-hand)
## Vertical: always holds the target altitude (current altitude, rounded to 100 ft, when
## you engage), climbing or descending at up to 700 ft/min, and lowering the nose
## rather than letting the airspeed fall below about 65 kt.
##
## Push the stick past half travel, press the autopilot button again, or reset, and it
## disconnects.

const ORBIT_RADIUS := 900.0      # m
const ARRIVAL_DISTANCE := 2500.0 # m from the field where NAV starts circling
const MAX_BANK_DEG := 25.0
const MAX_VS := 3.5              # m/s (about 700 ft/min)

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

var _ac: Aircraft
var _pitch_int := 0.0
var _elev_int := 0.0
var _yaw_int := 0.0
var _repeat := {}
var _msa_timer := 0.0


func _ready() -> void:
	_ac = get_parent()


func _physics_process(delta: float) -> void:
	_msa_timer -= delta
	if _msa_timer <= 0.0:
		_msa_timer = 3.0
		_update_msa()
	if not _ac.player_controlled:
		return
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
			if lateral == "NAV":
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


## Switches between flying to the destination (NAV) and holding the current heading,
## turning the autopilot on first if needed.
func toggle_nav() -> void:
	if destination < 0:
		_ac.notice.emit("Autopilot: choose a destination first (N or the map)")
		return
	if not engaged and not engage():
		return
	if lateral == "NAV":
		_hold_heading()
		_ac.notice.emit("Autopilot: %s" % mode_text())
	else:
		lateral = "NAV"
		orbiting = false
		_ac.notice.emit("Autopilot: %s, ALT %d ft" % [mode_text(), altitude_ft()])


func _hold_heading() -> void:
	lateral = "HDG"
	orbiting = false
	heading_bug = roundf(_ac.heading_deg())


func disengage(reason: String) -> void:
	if engaged:
		engaged = false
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
	var err := wrapf(wanted - current, -180.0, 180.0)
	var bank_cmd := deg_to_rad(clampf(err * 1.5, -MAX_BANK_DEG, MAX_BANK_DEG))
	var aileron_cmd := clampf(1.6 * (bank_cmd - bank) - 0.35 * p, -0.5, 0.5)

	# Vertical: altitude error -> climb rate -> pitch attitude -> elevator.
	var vs := a.linear_velocity.y
	var kt := a.ias * 1.94384
	var vs_cmd := clampf((altitude_target - a.global_position.y) * 0.1, -MAX_VS, MAX_VS)
	# Don't climb into a stall, or dive into an overspeed (limits from the aircraft's
	# airspeed dial: a margin over the clean stall, and just past the top of the green).
	var v: Array = a.v_speeds
	vs_cmd = minf(vs_cmd, (kt - (float(v[2]) + 18.0)) * 0.4)
	vs_cmd = maxf(vs_cmd, (kt - (float(v[3]) + 6.0)) * 0.4)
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
