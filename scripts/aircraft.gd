class_name Aircraft
extends RigidBody3D
## A simple 6-DOF light-aircraft flight model (roughly Cessna 172 class).
##
## Godot axes on the aircraft: -Z = nose (forward), +Y = up, +X = right wing.
## Aerodynamics use the usual coefficient build-up:
##   force  = q * S * C        (q = ½ρV², S = wing area)
##   moment = q * S * L * Cm   (L = chord for pitch, span for roll and yaw)
## Sign conventions follow aviation practice (nose-up pitch, right roll and
## right yaw are positive), then get mapped onto Godot's axes at the end.

const SEA_LEVEL_DENSITY := 1.225  # kg/m³, ISA

@export var player_controlled := true

@export_group("Weather")
@export var wind_speed_kt := 8.0
## Direction the wind blows FROM, in degrees (0 = north, along the runway).
@export var wind_from_deg := 340.0
## 0 = smooth air, 0.3 = light chop, 1 = moderate-to-severe turbulence.
@export_range(0.0, 1.0) var turbulence := 0.3

## Weather presets cycled with V: [name, wind kt, wind from (° from the location's
## prevailing wind), turbulence].
const WEATHER := [
	["Calm", 0.0, 0.0, 0.0],
	["Light breeze", 8.0, 0.0, 0.3],
	["Gusty crosswind", 16.0, -50.0, 0.6],
	["Rough day", 25.0, -20.0, 1.0],
]
## Where the wind usually blows from here (the location sets it: 340° in the Alps,
## the easterly trade wind in the Caribbean).
var prevailing_wind_deg := 340.0
var ditched := false
var weather_name := "Light breeze"

@export_group("Geometry")
@export var wing_area := 16.2      # m²
@export var wing_span := 11.0      # m
@export var mean_chord := 1.5      # m

@export_group("Engine")
## "piston", "turboprop" (a turbine driving a constant-speed prop) or "jet" (turbofans).
@export var engine_type := "piston"
@export var engine_count := 1
@export var max_power_kw := 120.0      # 160 hp at sea level
@export var static_thrust := 2600.0    # N at full power, standing still
@export var prop_efficiency := 0.8
@export var prop_diameter := 1.9       # m
@export var idle_rpm := 650.0
@export var static_rpm := 2300.0       # full throttle, standing still
@export var redline_rpm := 2700.0
## Constant-speed prop: a governor holds governor_rpm (redline at full throttle) by
## changing blade pitch, instead of the rpm following throttle and airspeed.
@export var constant_speed := false
@export var governor_rpm := 2500.0
## Scales the left-turning tendencies: engine torque, P-factor and slipstream swirl.
@export var left_turning := 1.0
@export var p_factor_arm := 0.12       # m of thrust offset at zero AoA (swirl over the fin)
@export var p_factor_alpha := 0.6      # extra offset per rad of AoA (P-factor)
## Share of propwash dynamic pressure that reaches the tail surfaces.
@export var slipstream_tail := 0.25
## The fin offset and trim tabs are rigged so the left-turning tendencies cancel
## at this airspeed (m/s) and throttle. Slower or with more power, you need right rudder.
@export var rigged_speed := 55.0
@export var rigged_throttle := 0.75
## Turbines: the gas generator (N1 / Ng, in %) follows the power lever with a lag. This
## is its time constant in seconds near full power; from idle it is slower still.
@export var spool_time := 0.0
@export var idle_n1 := 60.0
## A turboprop is flat rated: full power until the air thins to this density ratio.
@export var flat_rated_sigma := 1.0
## Collision box overrides for a bigger airframe: {shape node name: [size, position]}.
@export var shapes := {}
## Joystick axis used as an absolute throttle lever (-1 = off, use buttons).
@export var throttle_axis := -1
@export var throttle_axis_device := 0

@export_group("Lift and drag")
@export var cl_0 := 0.25           # lift coefficient at zero AoA
@export var cl_alpha := 4.8        # lift-curve slope (per rad)
@export var stall_alpha_deg := 15.0
@export var cd_0 := 0.032          # parasitic drag
@export var induced_k := 0.054     # induced drag factor: CD += k·CL²
@export var cy_beta := -0.35       # side force from sideslip
@export var flap_deg: Array[float] = [0.0, 10.0, 20.0, 30.0]
@export var flap_cl: Array[float] = [0.0, 0.35, 0.55, 0.7]
@export var flap_cd: Array[float] = [0.0, 0.02, 0.035, 0.06]
@export var flap_cm: Array[float] = [0.0, 0.012, 0.021, 0.03]  # nose-up "balloon" as flaps extend
@export var flap_stall_deg: Array[float] = [0.0, -1.0, -1.5, -2.0]  # flaps stall the wing a little earlier
@export var flap_rate := 0.4       # notches per second (flaps are electric and slow)

@export_group("Stability and control")
@export var cm_0 := 0.04           # pitch moment at zero AoA (sets trim speed)
@export var cm_alpha := -0.9       # pitch stiffness (negative = stable)
@export var cm_q := -12.0          # pitch damping
@export var cm_elevator := 1.28    # per rad of elevator
@export var cl_beta := -0.09       # dihedral effect (roll from sideslip)
@export var cl_p := -0.47          # roll damping
@export var cl_r := 0.10           # roll due to yaw rate
@export var cl_aileron := 0.18     # per rad of aileron
@export var cn_beta := 0.065       # weathervane stability
@export var cn_r := -0.10          # yaw damping
@export var cn_p := -0.03          # yaw due to roll rate
@export var cn_rudder := 0.065     # per rad of rudder
@export var cn_aileron := -0.012   # adverse yaw
@export var max_elevator_deg := 23.0
@export var max_aileron_deg := 17.0
@export var max_rudder_deg := 16.0
## Stick feel. Cycle the presets in game with X (keyboard) or by clicking the right stick.
@export var control_rate := 3.5    # how fast surfaces follow input (1/s)
## Response curve: 0 = linear, 1 = fully cubic. Higher values soften small stick
## movements without reducing full deflection.
@export_range(0.0, 1.0) var stick_expo := 0.75
## Share of full elevator / aileron travel that full stick gives.
@export_range(0.3, 1.0) var pitch_authority := 0.85
@export_range(0.3, 1.0) var roll_authority := 0.85

## Stick presets: [name, expo, control rate, pitch authority, roll authority].
const STICK_PRESETS := [
	["Gentle", 0.85, 2.5, 0.7, 0.7],
	["Normal", 0.75, 3.5, 0.85, 0.85],
	["Sharp", 0.5, 5.0, 1.0, 1.0],
]
var stick_preset := "Normal"
## Auto-rudder assist (toggle with U): keeps the nose straight on the ground and the
## ball centred in the air, against engine torque, P-factor and crosswind. Your own
## rudder input still adds to it, and on the ground it holds whatever heading you
## steered to last.
@export var auto_rudder := true
var _auto_hdg := 0.0
var _auto_int := 0.0
## Short notices for the HUD ("Weather: Calm", "Stick: Gentle").
signal notice(text: String)

@export_group("Stall")
## How hard a wing drops in a stall. Above zero, holding the stall with
## rudder applied can enter a spin (recover: power idle, opposite rudder, stick forward).
@export_range(0.0, 2.0) var wing_drop := 1.0

@export_group("Landing gear")
## [attach point, steers, brakes, kind] for the nose wheel and the two mains.
@export var gear_points: Array = [
	[Vector3(0, -0.55, -2.2), true, false, "nose"],
	[Vector3(-1.3, -0.5, 0.4), false, true, "left"],
	[Vector3(1.3, -0.5, 0.4), false, true, "right"],
]
@export var retractable := false
@export var gear_drag := 0.0       # added to cd_0 with the gear down
@export var gear_time := 6.0       # seconds to go up or down
@export var suspension_length := 0.6
@export var wheel_radius := 0.3
@export var spring_k := 35000.0
@export var damper_c := 4000.0
@export var rolling_mu := 0.02
@export var brake_mu := 0.7
@export var side_mu := 0.8
@export var max_steer_deg := 25.0

@export_group("Floats")
## Floats (a seaplane or amphibian): the aircraft floats, taxis, takes off and lands on
## water. Each float point is [position on the keel, waterplane area m², aft (has a water
## rudder)]; see _apply_floats. With retractable wheels too, it's an amphibian: wheels
## up for water, down for runways (wheels down on the water dig in and flip you over).
@export var floats := false
@export var float_points: Array = []

## Airspeed dial arcs (kt): white bottom (Vso), white top (Vfe), green bottom (Vs1),
## green top (Vno) and the red line (Vne).
@export var v_speeds: Array = [33.0, 85.0, 44.0, 129.0, 163.0]
## Final approach speed (kt) for the autopilot. 0: 1.3 × the clean stall speed.
@export var vref_kt := 0.0

@export_group("Spawn")
@export var runway_spawn := Transform3D(Basis.IDENTITY, Vector3(0, 1.2, 560))
@export var air_spawn := Transform3D(Basis.IDENTITY, Vector3(0, 350, 1800))
@export var air_spawn_speed := 50.0
@export var start_in_air := false
var spawn_on_water := false  # the runway spawn is a seaplane base

# Control state (-1..1, throttle 0..1). Set directly when player_controlled is false.
var elevator := 0.0
var aileron := 0.0
var rudder := 0.0
var throttle := 0.0
var trim := 0.0
var brakes := 0.0
var flaps := 0              # selected notch
var flap_position := 0.0    # actual position, moving toward the selected notch

# Telemetry, for the HUD and instruments.
var airspeed := 0.0   # true airspeed, relative to the moving air (m/s)
var ias := 0.0        # indicated airspeed (m/s): TAS scaled by air density
var air_density := SEA_LEVEL_DENSITY
var height_agl := 0.0
var engine_rpm := 0.0
var n1 := 0.0         # turbine gas generator / fan speed, % (0 for a piston engine)
var itt := 0.0        # turbine temperature, °C
var fuel_flow := 0.0  # pounds per hour, each engine
var torque := 0.0     # ft·lb, each engine (turboprop)
var mach := 0.0
var thrust := 0.0
var buffet := 0.0     # 0..1 stall buffet, used for camera shake
var alpha := 0.0
var beta := 0.0
var g_load := 1.0
var lateral_g := 0.0  # sideways load; 0 when the turn is coordinated
var stalled := false
var on_ground := false
var afloat := false          # floats on the water
var gear_down := true        # where the handle is
var gear_position := 1.0     # 1 = down and locked, 0 = up
var gear_warning := false    # low, slow and power back with the gear up
var type_name := "Trainer"

var _wheels: Array[Wheel] = []
var _pending_reset := -1  # -1 none, 0 runway, 1 air
var _last_velocity := Vector3.ZERO
var _engine_power := 0.0   # W
var _stall_bias := 0.0     # which wing drops first in this stall (-1..1)
var _gust := FastNoiseLite.new()
var _time := 0.0
## Set by a streaming world with a floating origin: absolute position = global_position + this.
var origin_offset := Vector3.ZERO
var _rig_roll := 0.0  # counter-moments per unit dynamic pressure (N·m/Pa)
var _rig_yaw := 0.0

@onready var _airframe: Airframe = $Airframe
var autopilot: Autopilot


class Wheel:
	var attach: Vector3  # local position of strut top
	var steers := false
	var brakes := false
	var kind := ""
	var compression := 0.0
	var in_contact := false
	var node: Node3D


func _ready() -> void:
	add_to_group("aircraft")
	_apply_type()
	# Engine-level damping would act as a huge extra drag force, so replace it.
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.3
	_build_gear()
	var sound := preload("res://scripts/sound.gd").new()
	sound.name = "Sound"
	add_child(sound)
	autopilot = Autopilot.new()
	autopilot.name = "Autopilot"
	add_child(autopilot)
	_gust.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_gust.frequency = 1.0
	_gust.fractal_octaves = 3
	_gust.seed = randi()
	engine_rpm = idle_rpm
	n1 = idle_n1 if engine_type != "piston" else 0.0
	_compute_rigging()
	var locs := get_node_or_null(^"/root/Locations")
	if locs and get_tree().get_first_node_in_group("world") != null:
		prevailing_wind_deg = float(locs.get_value("wind_from", prevailing_wind_deg))
	for preset in WEATHER:
		if preset[0] == weather_name:
			wind_from_deg = fposmod(prevailing_wind_deg + preset[2], 360.0)
	_pending_reset = 1 if start_in_air else 0
	if floats:
		_add_wake.call_deferred()


## Floats: a wake on the water, kept in the world node so it stays put as the
## floating origin moves.
func _add_wake() -> void:
	var world := get_tree().get_first_node_in_group("world")
	if world == null or not world.has_method("water_level"):
		return
	var wake: Node3D = preload("res://scripts/wake.gd").new()
	wake.name = "Wake"
	wake.aircraft = self
	world.add_child(wake)


## Takes this aircraft type's settings from Fleet (flight model, engine, gear), and
## moves the wing's collision box down for a low wing.
func _apply_type() -> void:
	var fleet := get_node_or_null(^"/root/Fleet")
	if fleet == null:
		return
	type_name = fleet.display_name()
	if fleet.start_in_air and player_controlled:
		start_in_air = true
	var cfg: Dictionary = fleet.aircraft_settings()
	for k in cfg:
		set(k, cfg[k])
	if fleet.airframe_settings().get("low_wing", false):
		var ws := get_node_or_null(^"WingShape") as Node3D
		if ws:
			ws.position.y = -0.42
	for shape_name in shapes:
		var cs := get_node_or_null(NodePath(shape_name)) as CollisionShape3D
		if cs:
			var box := BoxShape3D.new()
			box.size = shapes[shape_name][0]
			cs.shape = box
			cs.position = shapes[shape_name][1]


func _build_gear() -> void:
	# Nose gear, then the two mains. The mains sit just behind the CG, as on a tricycle-gear plane.
	for spec in gear_points:
		var w := Wheel.new()
		w.attach = spec[0]
		w.steers = spec[1]
		w.brakes = spec[2]
		w.kind = spec[3]
		w.node = _airframe.make_wheel(spec[3], wheel_radius, retractable)
		w.node.position = w.attach - Vector3(0, suspension_length, 0)
		add_child(w.node)
		_wheels.append(w)


func _physics_process(delta: float) -> void:
	if player_controlled:
		_read_input(delta)
	if autopilot.engaged:
		autopilot.fly(delta)
	if Input.is_action_just_pressed("reset_runway"):
		_pending_reset = 0
	elif Input.is_action_just_pressed("reset_air"):
		_pending_reset = 1
	if _pending_reset >= 0:
		autopilot.disengage("Autopilot off")
		autopilot.autothrottle = false
	if Input.is_action_just_pressed("weather"):
		cycle_weather()
		notice.emit("Weather: %s" % weather_name)
	if Input.is_action_just_pressed("auto_rudder") and player_controlled:
		toggle_auto_rudder()
	if Input.is_action_just_pressed("stick_sensitivity"):
		cycle_stick()
		notice.emit("Stick: %s" % stick_preset)
	if Input.is_action_just_pressed("gear") and player_controlled:
		toggle_gear()

	_time += delta
	flap_position = move_toward(flap_position, flaps, flap_rate * delta)
	if retractable:
		gear_position = move_toward(gear_position, 1.0 if gear_down else 0.0, delta / gear_time)
		# Like the real horn: power pulled back (or landing flap) with the gear not down.
		# (Not on an amphibian: wheels up is right for landing on water.)
		gear_warning = gear_position < 1.0 and not on_ground and height_agl < 300.0 \
			and (throttle < 0.25 or flaps >= 2) and not floats
	_update_atmosphere()
	_update_engine(delta)
	_apply_aerodynamics()
	_apply_gear(delta)
	if floats:
		_apply_floats()

	var accel := (linear_velocity - _last_velocity) / delta
	_last_velocity = linear_velocity
	# Load factor along the aircraft's up axis (1 g in level flight).
	var specific := accel + Vector3(0, 9.81, 0)
	g_load = lerpf(g_load, specific.dot(global_basis.y) / 9.81, 0.1)
	lateral_g = lerpf(lateral_g, specific.dot(global_basis.x) / 9.81, 0.1)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _pending_reset < 0:
		return
	var t := runway_spawn if _pending_reset == 0 else air_spawn
	state.transform = t
	state.angular_velocity = Vector3.ZERO
	state.linear_velocity = -t.basis.z * (air_spawn_speed if _pending_reset == 1 else 0.0)
	_last_velocity = state.linear_velocity
	flaps = 0
	flap_position = 0.0
	if _pending_reset == 1:
		throttle = 0.75
	else:
		throttle = 0.0
	# On the runway the gear is down; an air start begins cleaned up, and so does a
	# seaplane starting on the water.
	gear_down = not (retractable and (_pending_reset == 1 or (floats and spawn_on_water)))
	gear_position = 1.0 if gear_down else 0.0
	trim = 0.0
	engine_rpm = lerpf(idle_rpm, static_rpm, sqrt(throttle))
	n1 = _n1_for(throttle) if engine_type != "piston" else 0.0
	for w in _wheels:
		w.compression = 0.0
	ditched = false
	_pending_reset = -1
	reset_physics_interpolation()


func _read_input(delta: float) -> void:
	var step := control_rate * delta
	# A firm push on the stick takes over from the autopilot.
	if autopilot.engaged and (absf(Input.get_axis("pitch_down", "pitch_up")) > 0.5
			or absf(Input.get_axis("roll_left", "roll_right")) > 0.5):
		autopilot.disengage("Autopilot off")
	if not autopilot.engaged:  # otherwise the autopilot moves the surfaces
		elevator = move_toward(elevator, _expo(Input.get_axis("pitch_down", "pitch_up")) * pitch_authority, step)
		aileron = move_toward(aileron, _expo(Input.get_axis("roll_left", "roll_right")) * roll_authority, step)
		# While Y is held the right stick looks around instead of steering.
		var yaw_in := 0.0 if Input.is_action_pressed("look_hold") else Input.get_axis("yaw_left", "yaw_right")
		var assist := auto_rudder_command(delta, yaw_in) if auto_rudder else 0.0
		rudder = move_toward(rudder, clampf(_expo(yaw_in) + assist, -1.0, 1.0), step)

	if throttle_axis >= 0:
		# Most throttle levers read -1 at full power and +1 at idle.
		throttle = clampf(0.5 - 0.5 * Input.get_joy_axis(throttle_axis_device, throttle_axis), 0.0, 1.0)
	elif not autopilot.autothrottle and not autopilot.has_throttle():  # (with it on, the throttle keys set its speed)
		throttle = clampf(throttle + Input.get_axis("throttle_down", "throttle_up") * 0.5 * delta, 0.0, 1.0)

	if not autopilot.engaged:  # the trim buttons set the autopilot's altitude instead
		trim = clampf(trim + Input.get_axis("trim_down", "trim_up") * 0.25 * delta, -0.5, 0.5)
	brakes = Input.get_action_strength("brakes")
	if Input.is_action_just_pressed("flaps_down"):
		flaps = mini(flaps + 1, flap_cl.size() - 1)
	if Input.is_action_just_pressed("flaps_up"):
		flaps = maxi(flaps - 1, 0)


func toggle_gear() -> void:
	if not retractable:
		notice.emit("This aircraft's gear is fixed")
		return
	if gear_down and on_ground and not afloat:
		notice.emit("Gear stays down on the ground (squat switch)")
		return
	gear_down = not gear_down
	notice.emit("Gear %s" % ("down" if gear_down else "up"))


func cycle_weather() -> void:
	var i := 0
	for k in WEATHER.size():
		if WEATHER[k][0] == weather_name:
			i = (k + 1) % WEATHER.size()
	weather_name = WEATHER[i][0]
	wind_speed_kt = WEATHER[i][1]
	wind_from_deg = fposmod(prevailing_wind_deg + WEATHER[i][2], 360.0)
	turbulence = WEATHER[i][3]


## The auto-rudder's share of the rudder for this step. pilot_in is your own rudder input.
func auto_rudder_command(delta: float, pilot_in: float) -> float:
	var r := rad_to_deg(-(global_basis.inverse() * angular_velocity).y)  # yaw rate, nose right +, °/s
	var hv := Vector2(linear_velocity.x, linear_velocity.z).length()
	if on_ground:
		_auto_int = 0.0
		# Steering yourself, or nearly stopped: the heading to hold follows you.
		if absf(pilot_in) > 0.05 or hv < 2.0:
			_auto_hdg = heading_deg()
			return 0.0
		var err := wrapf(_auto_hdg - heading_deg(), -180.0, 180.0)
		return clampf(0.12 * err - 0.12 * r, -0.8, 0.8)
	# In the air: centre the ball (cancel sideslip), as the autopilot's yaw damper does.
	_auto_hdg = heading_deg()
	_auto_int = clampf(_auto_int + beta * 1.5 * delta, -0.4, 0.4)
	return clampf(3.0 * beta + _auto_int, -0.6, 0.6)


func toggle_auto_rudder() -> void:
	auto_rudder = not auto_rudder
	_auto_int = 0.0
	_auto_hdg = heading_deg()
	notice.emit("Auto-rudder: %s" % ("on" if auto_rudder else "off"))


func cycle_stick() -> void:
	var i := 0
	for k in STICK_PRESETS.size():
		if STICK_PRESETS[k][0] == stick_preset:
			i = (k + 1) % STICK_PRESETS.size()
	stick_preset = STICK_PRESETS[i][0]
	stick_expo = STICK_PRESETS[i][1]
	control_rate = STICK_PRESETS[i][2]
	pitch_authority = STICK_PRESETS[i][3]
	roll_authority = STICK_PRESETS[i][4]


func _expo(x: float) -> float:
	return x * (1.0 - stick_expo) + x * x * x * stick_expo


## Interpolates a per-notch flap table at the current (moving) flap position.
func _flap_value(table: Array[float]) -> float:
	var i := mini(int(flap_position), table.size() - 2)
	return lerpf(table[i], table[i + 1], flap_position - i)


func _lift_coefficient(a: float, stall: float) -> float:
	var cl_linear := cl_0 + cl_alpha * a
	# Past the stall, blend toward a flat plate (CL ≈ sin 2α) over 10°.
	var excess := absf(a) - stall
	if excess <= 0.0:
		return cl_linear
	var cl_at_stall := cl_0 + cl_alpha * stall * signf(a)
	var t := clampf(excess / deg_to_rad(10.0), 0.0, 1.0)
	return lerpf(cl_at_stall, sin(2.0 * a), t)


# ---------------------------------------------------------------- atmosphere

func _update_atmosphere() -> void:
	# ISA troposphere: density falls about 10% per 1000 m.
	var h := maxf(global_position.y, 0.0)
	air_density = SEA_LEVEL_DENSITY * pow(1.0 - 2.25577e-5 * h, 4.25588)

	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		global_position, global_position - Vector3(0, 1000, 0), collision_mask, [get_rid()])
	var hit := space.intersect_ray(query)
	height_agl = global_position.y - hit.position.y if not hit.is_empty() else 1000.0


## Steady wind at this point, including the slowdown near the ground.
func wind_at(pos: Vector3, agl: float) -> Vector3:
	var from := deg_to_rad(wind_from_deg)
	# Heading convention: north = -Z, east = +X. Wind blows toward the opposite direction.
	var toward := Vector3(-sin(from), 0, cos(from))
	# Logarithmic boundary layer: about 35% of the free wind at 1 m, 100% by ~300 m.
	var profile := clampf(log(maxf(agl, 0.5) / 0.05) / log(300.0 / 0.05), 0.0, 1.0)
	return toward * wind_speed_kt * 0.514444 * profile


## Turbulence as "frozen" gusts the aircraft flies through (m/s, world space).
func _gust_at(pos: Vector3) -> Vector3:
	if turbulence <= 0.0:
		return Vector3.ZERO
	var p := (pos + origin_offset) / 120.0  # gust length scale (m)
	var sigma := turbulence * 3.0
	# Less vertical gusting right next to the ground.
	var w_scale := clampf(height_agl / 60.0, 0.2, 1.0)
	return Vector3(
		_gust.get_noise_3d(p.x, p.y, p.z),
		_gust.get_noise_3d(p.x + 71.3, p.y, p.z) * w_scale,
		_gust.get_noise_3d(p.x, p.y + 37.9, p.z)) * sigma * 1.8


# ---------------------------------------------------------------- engine

func _update_engine(delta: float) -> void:
	var sigma := air_density / SEA_LEVEL_DENSITY
	var forward_speed := -(global_basis.inverse() * (linear_velocity - wind_at(global_position, height_agl))).z
	# Speed of sound from the ISA temperature (constant above 11 km).
	var temp_k := maxf(288.15 - 0.0065 * maxf(global_position.y, 0.0), 216.65)
	mach = maxf(forward_speed, 0.0) / sqrt(1.4 * 287.05 * temp_k)
	var lever := throttle
	if engine_type != "piston":
		# The gas generator spools towards what the lever asks for: slowly from idle
		# (a jet takes 5-8 s to reach take-off thrust), quicker near the top.
		var target := _n1_for(throttle)
		var up := clampf((n1 - idle_n1) / (100.0 - idle_n1), 0.0, 1.0)
		var tau := spool_time * (lerpf(1.8, 0.7, up) if target > n1 else 0.8)
		n1 = move_toward(n1, target, absf(target - n1) * (1.0 - exp(-delta / maxf(tau, 0.05))) + 0.0)
		lever = clampf((n1 - idle_n1) / (100.0 - idle_n1), 0.0, 1.0)
	if engine_type == "jet":
		_update_jet(sigma, forward_speed, lever)
		return
	var power_frac := (0.05 + 0.95 * throttle) * (sigma - (1.0 - sigma) / 7.55)
	if engine_type == "turboprop":
		# Flat rated: the turbine could make more than the gearbox takes, so full power
		# holds until the air is thin enough, then falls with density.
		power_frac = (0.04 + 0.96 * pow(lever, 1.25)) * minf(1.0, sigma / flat_rated_sigma)
		itt = lerpf(520.0, 735.0, pow(lever, 1.2)) + (1.0 - minf(1.0, sigma / flat_rated_sigma)) * 40.0
		fuel_flow = lerpf(110.0, 410.0, power_frac / maxf(minf(1.0, sigma / flat_rated_sigma), 0.3))
	_engine_power = max_power_kw * 1000.0 * power_frac

	# Fixed-pitch prop: rpm rises with power and with airspeed (the prop "unloads").
	var target_rpm := lerpf(idle_rpm, static_rpm, sqrt(throttle)) + maxf(forward_speed, 0.0) * 6.0
	target_rpm = minf(target_rpm, redline_rpm + 300.0)
	if constant_speed:
		# The governor holds its rpm, except at low power and low speed where the blades
		# are already at fine pitch and can't take any less bite.
		var gov := redline_rpm if throttle > 0.9 else governor_rpm
		target_rpm = lerpf(idle_rpm, gov, clampf(throttle * 2.5 + maxf(forward_speed, 0.0) / 60.0, 0.0, 1.0))
	engine_rpm = lerpf(engine_rpm, target_rpm, 1.0 - exp(-1.5 * delta))

	# Static thrust at low speed, power-limited thrust (η·P/V) at high speed,
	# blended smoothly where the two cross.
	var t_static := static_thrust * power_frac
	var t_power := prop_efficiency * _engine_power / maxf(forward_speed, 1.0)
	thrust = pow(pow(t_static, -3.0) + pow(t_power, -3.0), -1.0 / 3.0) if t_static > 0.0 else 0.0
	if engine_type == "turboprop":
		torque = _engine_power / engine_count / maxf(engine_rpm * TAU / 60.0, 50.0) * 0.7376  # N·m → ft·lb
	apply_central_force(-global_basis.z * thrust)


## Turbofans: thrust grows steeply with fan speed, falls off with altitude and a little
## with airspeed (ram drag), and the engine burns fuel in proportion.
func _update_jet(sigma: float, _forward_speed: float, lever: float) -> void:
	var frac := 0.035 + 0.965 * pow(lever, 1.6)
	var lapse := pow(sigma, 0.8) * (1.0 - 0.5 * mach + 0.25 * mach * mach)
	thrust = static_thrust * frac * lapse
	_engine_power = 0.0
	engine_rpm = n1 * 10.0
	itt = lerpf(480.0, 790.0, pow(lever, 1.3))
	fuel_flow = lerpf(140.0, 760.0, frac) * maxf(lapse, 0.35)
	apply_central_force(-global_basis.z * thrust)


## Where the gas generator settles for a power lever position.
func _n1_for(lever: float) -> float:
	return lerpf(idle_n1, 100.0, lever)


## Works out the fixed counter-moments that cancel engine torque and P-factor at
## the rigged cruise condition, as the factory does with fin offset and trim tabs.
func _compute_rigging() -> void:
	var power := max_power_kw * 1000.0 * (0.05 + 0.95 * rigged_throttle)
	var rpm := lerpf(idle_rpm, static_rpm, sqrt(rigged_throttle)) + rigged_speed * 6.0
	if constant_speed:
		rpm = governor_rpm
	var t_static := static_thrust * (0.05 + 0.95 * rigged_throttle)
	var t_power := prop_efficiency * power / rigged_speed
	var t := pow(pow(t_static, -3.0) + pow(t_power, -3.0), -1.0 / 3.0)
	var q := 0.5 * SEA_LEVEL_DENSITY * rigged_speed * rigged_speed
	var cruise_alpha := (9.81 * mass / (q * wing_area) - cl_0) / cl_alpha
	_rig_roll = power / (rpm * TAU / 60.0) / q
	_rig_yaw = t * (p_factor_arm + p_factor_alpha * cruise_alpha) / q


# ---------------------------------------------------------------- aerodynamics

func _apply_aerodynamics() -> void:
	var basis := global_basis
	var air_velocity := linear_velocity - wind_at(global_position, height_agl) - _gust_at(global_position)
	var v_local := basis.inverse() * air_velocity
	airspeed = air_velocity.length()
	ias = airspeed * sqrt(air_density / SEA_LEVEL_DENSITY)
	var stall := deg_to_rad(stall_alpha_deg + _flap_value(flap_stall_deg))

	var q := 0.5 * air_density * airspeed * airspeed
	var qS := q * wing_area
	# Propwash over the tail keeps the rudder and elevator working at low speed.
	var disk_area := PI * prop_diameter * prop_diameter / 4.0
	var qS_tail := (q + slipstream_tail * thrust / disk_area) * wing_area

	var av := basis.inverse() * angular_velocity
	var p := -av.z  # roll rate, right wing down +
	var qr := av.x  # pitch rate, nose up +
	var r := -av.y  # yaw rate, nose right +
	var de := clampf(elevator + trim, -1.0, 1.0) * deg_to_rad(max_elevator_deg)
	var da := aileron * deg_to_rad(max_aileron_deg)
	var dr := rudder * deg_to_rad(max_rudder_deg)

	# Engine reactions (aviation convention): torque rolls left, and P-factor plus
	# the slipstream spiralling onto the fin yaw left. Both need right rudder/aileron.
	var omega := maxf(engine_rpm, 100.0) * TAU / 60.0
	var roll_m := -left_turning * (_engine_power / omega - _rig_roll * q)
	var yaw_m := -left_turning * (thrust * (p_factor_arm + p_factor_alpha * clampf(alpha, -0.1, 0.35)) - _rig_yaw * q)
	var pitch_m := 0.0
	# Tail-surface control power comes from the propwash-boosted pressure.
	pitch_m += qS_tail * mean_chord * cm_elevator * de
	yaw_m += qS_tail * wing_span * cn_rudder * dr

	if airspeed < 1.0:
		alpha = 0.0
		beta = 0.0
		stalled = false
		buffet = 0.0
		apply_torque(basis * Vector3(pitch_m, -yaw_m, -roll_m))
		return

	alpha = atan2(-v_local.y, -v_local.z)
	beta = asin(clampf(v_local.x / airspeed, -1.0, 1.0))
	var was_stalled := stalled
	stalled = absf(alpha) > stall
	if stalled and not was_stalled:
		# One wing always lets go first. Sideslip and yaw rate decide which, plus some luck.
		_stall_bias = clampf(randf_range(-0.6, 0.6) + beta * 8.0 + r * 2.0, -1.0, 1.0)
	# 0 before the stall, 1 when 4° past it.
	var deep := clampf((absf(alpha) - stall) / deg_to_rad(4.0), 0.0, 1.0)
	# Buffet starts a couple of degrees before the break.
	buffet = clampf((absf(alpha) - stall + deg_to_rad(2.0)) / deg_to_rad(4.0), 0.0, 1.0) \
		* clampf(airspeed / 25.0, 0.0, 1.0)

	# Ground effect: within about one span of the ground, induced drag drops and
	# lift rises a little. (The wing sits ~0.9 m above the CG on a high-wing.)
	var hb := 16.0 * (height_agl + 0.9) / wing_span
	var ge := hb * hb / (1.0 + hb * hb)  # 1 = no ground effect

	# --- Forces ---
	var vel_dir := air_velocity / airspeed
	var right := basis.x
	var lift_dir := right.cross(vel_dir)
	if lift_dir.length_squared() > 1e-6:
		lift_dir = lift_dir.normalized()

	var cl := (_lift_coefficient(alpha, stall) + _flap_value(flap_cl)) * (1.0 + 0.08 * (1.0 - ge))
	# Extra flat-plate drag once the wing is stalled.
	var stall_drag := 1.2 * maxf(0.0, pow(sin(alpha), 2) - pow(sin(stall), 2))
	var cd := cd_0 + induced_k * ge * cl * cl + _flap_value(flap_cd) + stall_drag + 0.3 * beta * beta \
		+ gear_drag * gear_position
	# Compressibility: drag rises steeply past the drag-divergence Mach number.
	if mach > 0.68:
		cd += 12.0 * pow(mach - 0.68, 2.0)
	var cy := cy_beta * beta

	var force := lift_dir * cl * qS - vel_dir * cd * qS + right * cy * qS
	apply_central_force(force)

	# --- Moments (aviation convention) ---
	var v_ref := maxf(airspeed, 10.0)
	var span_rate := wing_span / (2.0 * v_ref)
	# A stalled wing loses its roll damping and autorotates; yaw damping weakens too.
	var roll_damp := lerpf(cl_p, cl_p * (1.0 - 0.85 * wing_drop), deep)
	var yaw_damp := lerpf(cn_r, cn_r * 0.4, deep)
	# The ailerons work poorly once the wing has stalled.
	var aileron_power := cl_aileron * lerpf(1.0, 0.35, deep)

	var cm := cm_0 + cm_alpha * alpha + cm_q * qr * mean_chord / (2.0 * v_ref) + _flap_value(flap_cm)
	var c_roll := cl_beta * beta + (roll_damp * p + cl_r * r) * span_rate + aileron_power * da \
		+ 0.006 * wing_drop * deep * _stall_bias
	var cn := cn_beta * beta + (yaw_damp * r + cn_p * p) * span_rate + cn_aileron * da

	pitch_m += qS * mean_chord * cm
	roll_m += qS * wing_span * c_roll
	yaw_m += qS * wing_span * cn

	# Turbulence also bumps the wings unevenly. Model it as a random roll and pitch rate
	# the aircraft has to damp out.
	if turbulence > 0.0:
		var g := (global_position + origin_offset) / 40.0
		var p_gust := _gust.get_noise_3d(g.x + 300.0, g.y, g.z) * turbulence * 0.35
		var q_gust := _gust.get_noise_3d(g.x, g.y + 300.0, g.z) * turbulence * 0.12
		roll_m += qS * wing_span * -cl_p * p_gust * span_rate
		pitch_m += qS * mean_chord * -cm_q * q_gust * mean_chord / (2.0 * v_ref)

	# Map to Godot local axes: +X pitch up, -Z roll right, -Y yaw right.
	apply_torque(basis * Vector3(pitch_m, -yaw_m, -roll_m))


func _apply_gear(delta: float) -> void:
	var space := get_world_3d().direct_space_state
	var up := global_basis.y
	var reach := suspension_length + wheel_radius
	on_ground = false
	for w in _wheels:
		if gear_position < 1.0:
			# Retracting or extending: the leg swings about its attach point (mains fold
			# inwards into the wing, the nose wheel back into the nose) and carries no load.
			w.in_contact = false
			w.compression = 0.0
			var fold := (1.0 - gear_position) * PI * 0.5
			var b := Basis(Vector3.RIGHT, -fold) if w.kind == "nose" \
				else Basis(Vector3.BACK, fold if w.attach.x < 0.0 else -fold)
			w.node.transform = Transform3D(b, w.attach + b * Vector3(0, -suspension_length, 0))
			w.node.visible = gear_position > 0.02
			continue
		w.node.visible = true
		w.node.basis = Basis.IDENTITY
		var origin := global_transform * w.attach
		var query := PhysicsRayQueryParameters3D.create(origin, origin - up * reach, collision_mask, [get_rid()])
		var hit := space.intersect_ray(query)
		w.in_contact = not hit.is_empty()
		if not w.in_contact:
			w.compression = 0.0
			w.node.position = w.attach - Vector3(0, suspension_length, 0)
			continue
		on_ground = true
		var on_water: bool = hit.collider != null and hit.collider.has_meta("water")
		if on_water and not ditched:
			ditched = true
			notice.emit("Ditched in the sea!  R for the runway, T to start in the air")

		var dist: float = origin.distance_to(hit.position) - wheel_radius
		var comp := clampf(suspension_length - dist, 0.0, suspension_length)
		var comp_vel := (comp - w.compression) / delta
		w.compression = comp
		w.node.position = w.attach - Vector3(0, suspension_length - comp, 0)
		var normal_force := clampf(spring_k * comp + damper_c * comp_vel, 0.0, 80000.0)

		var n: Vector3 = hit.normal
		var offset: Vector3 = hit.position - global_position
		var point_vel := linear_velocity + angular_velocity.cross(offset)

		var fwd := -global_basis.z
		if w.steers:
			fwd = fwd.rotated(up, -rudder * deg_to_rad(max_steer_deg))
		fwd = (fwd - n * fwd.dot(n)).normalized()
		var side := fwd.cross(n).normalized()

		var long_limit := (rolling_mu + (brake_mu * brakes if w.brakes else 0.0)) * normal_force
		if on_water:
			long_limit = 0.9 * normal_force  # the wheels dig in
		var f_long := clampf(-point_vel.dot(fwd) * 6000.0, -long_limit, long_limit)
		var side_limit := side_mu * normal_force
		var f_side := clampf(-point_vel.dot(side) * 9000.0, -side_limit, side_limit)

		apply_force(n * normal_force + fwd * f_long + side * f_side, offset)


## Floats on the water: buoyancy at each float point, heave damping, planing lift once
## the floats are moving fast, water drag with its "hump" before the floats get up on
## the step, a strong sideways grip from the keels, and water rudders for taxiing.
## On land (wheels up), the keels are skids.
const WATER_DENSITY := 1025.0

func _apply_floats() -> void:
	afloat = false
	var world := get_tree().get_first_node_in_group("world")
	var level := NAN
	if world and world.has_method("water_level"):
		var p := global_position + origin_offset
		level = world.water_level(p.x, p.z)
	var space := get_world_3d().direct_space_state
	var up := global_basis.y
	var fwd := -global_basis.z
	var fwd_h := Vector3(fwd.x, 0.0, fwd.z).normalized()
	var side_h := Vector3(-fwd_h.z, 0.0, fwd_h.x)
	for fp in float_points:
		var local: Vector3 = fp[0]
		var area: float = fp[1]
		var aft: bool = fp[2]
		var wp := global_transform * local
		var offset := wp - global_position
		var vp := linear_velocity + angular_velocity.cross(offset)
		if not is_nan(level) and wp.y < level:
			afloat = true
			on_ground = true
			var depth := minf(level - wp.y, 0.7)
			var u := vp.dot(fwd_h)           # forward through the water
			var vs := vp.dot(side_h)         # sideways
			var f := Vector3.ZERO
			# Buoyancy, and damping of the bobbing.
			f.y += WATER_DENSITY * 9.81 * area * depth - 2600.0 * area * vp.y
			# Planing: the faster the floats go, the more the water holds them up.
			f.y += 0.5 * WATER_DENSITY * u * u * 0.012 * area
			# Water drag: the hump (around 14 kt) while ploughing, then much less on the step.
			var support := WATER_DENSITY * 9.81 * area * depth
			var mu := 0.04 + 0.16 * exp(-pow((absf(u) - 7.0) / 3.5, 2.0))
			# (Skin friction on the wetted bottom, which shrinks as the floats rise onto the step.)
			var wetted := area * clampf(depth / 0.35, 0.0, 1.0) * 0.5
			f -= fwd_h * signf(u) * (support * mu + 0.5 * WATER_DENSITY * 0.003 * wetted * u * u)
			# The keels resist sliding sideways; the water rudders steer when slow.
			var dir := side_h
			if aft:
				var steer := -rudder * deg_to_rad(28.0) * clampf(1.0 - absf(u) / 12.0, 0.0, 1.0)
				dir = side_h.rotated(Vector3.UP, steer)
				vs = vp.dot(dir)
			f -= dir * vs * (900.0 + 500.0 * absf(vs)) * area * clampf(depth / 0.3, 0.2, 1.0)
			apply_force(f, offset)
			continue
		if gear_position > 0.0:
			continue  # on land the wheels do the work
		# Keels as skids on land.
		var from := wp + up * 0.5
		var query := PhysicsRayQueryParameters3D.create(from, wp - up * 0.05, collision_mask, [get_rid()])
		var hit := space.intersect_ray(query)
		if hit.is_empty() or (hit.collider != null and hit.collider.has_meta("water")):
			continue
		on_ground = true
		var pen: float = 0.55 - from.distance_to(hit.position)
		var n: Vector3 = hit.normal
		var normal_force := clampf(60000.0 * pen - 5000.0 * vp.dot(n), 0.0, 60000.0)
		var slide := vp - n * vp.dot(n)
		var friction := -slide.normalized() * minf(0.35 * normal_force, slide.length() * 4000.0) if slide.length() > 1e-3 else Vector3.ZERO
		apply_force(n * normal_force + friction, offset)


## Height of the centre of gravity above the runway for a start on the wheels (or, for
## a seaplane at a water base, above the water).
func spawn_height(on_water: bool) -> float:
	if on_water and floats:
		var keel := 0.0
		for fp in float_points:
			keel = minf(keel, (fp[0] as Vector3).y)
		return -keel - 0.2
	var low := 0.0
	for gp in gear_points:
		low = minf(low, (gp[0] as Vector3).y)
	return -low + suspension_length + wheel_radius - 0.2


func _process(delta: float) -> void:
	var pitch_cmd := clampf(elevator + trim, -1.0, 1.0)
	_airframe.update_visuals(
		pitch_cmd * deg_to_rad(max_elevator_deg),
		aileron * deg_to_rad(max_aileron_deg),
		rudder * deg_to_rad(max_rudder_deg),
		deg_to_rad(_flap_value(flap_deg)),
		elevator, aileron, throttle, delta)
	for w in _wheels:
		if w.steers and gear_position >= 1.0:
			w.node.rotation.y = -rudder * deg_to_rad(max_steer_deg)


## Heading in degrees, 0 = north (-Z), 90 = east (+X).
func heading_deg() -> float:
	var f := -global_basis.z
	return fposmod(rad_to_deg(atan2(f.x, -f.z)), 360.0)
