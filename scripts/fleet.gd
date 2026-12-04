extends Node
## The aircraft you can fly: the trainer, the fast single, the amphibian (the trainer on
## floats), a twin turboprop and a light jet. Y switches to the next type and restarts the flight
## (the choice is remembered in user://settings.cfg); `-- --aircraft=fast` picks one
## for a single run.
##
## Each type is a set of overrides: "aircraft" for Aircraft's exported settings (flight
## model, engine, gear), "airframe" for the 3D model (Airframe reads these itself).
## Anything a type doesn't set keeps the trainer's value.

const SETTINGS := "user://settings.cfg"
const DEFAULT := "trainer"

const TYPES := {
	"trainer": {
		"name": "Trainer (high wing, fixed gear, 160 hp)",
		"aircraft": {},
		"airframe": {},
	},
	"fast": {
		"name": "Fast single (low wing, retractable gear, 300 hp)",
		"aircraft": {
			"mass": 1550.0,
			"inertia": Vector3(2700.0, 3900.0, 1900.0),
			"wing_area": 16.8,
			"wing_span": 10.2,
			"mean_chord": 1.65,
			"max_power_kw": 224.0,         # 300 hp
			"static_thrust": 4900.0,
			"prop_efficiency": 0.86,
			"prop_diameter": 2.03,
			"idle_rpm": 700.0,
			"static_rpm": 2700.0,
			"redline_rpm": 2700.0,
			"constant_speed": true,        # a governor holds the rpm
			"governor_rpm": 2500.0,        # cruise; full throttle takes it to the redline
			"left_turning": 1.3,
			"rigged_speed": 80.0,
			"rigged_throttle": 0.7,
			"cl_0": 0.18,
			"cl_alpha": 5.0,
			"stall_alpha_deg": 15.0,
			"cd_0": 0.0195,
			"induced_k": 0.05,
			"cm_0": 0.025,
			"cm_alpha": -1.0,
			"cm_q": -14.0,
			"cm_elevator": 1.1,
			"cl_beta": -0.11,              # more dihedral
			"cl_aileron": 0.17,
			"cn_beta": 0.07,
			"cn_rudder": 0.06,
			"retractable": true,
			"gear_drag": 0.014,
			"gear_points": [
				[Vector3(0, -0.62, -2.35), true, false, "nose"],
				[Vector3(-1.55, -0.55, 0.35), false, true, "left"],
				[Vector3(1.55, -0.55, 0.35), false, true, "right"],
			],
			"suspension_length": 0.55,
			"wheel_radius": 0.26,
			"spring_k": 52000.0,
			"damper_c": 6000.0,
			# Airspeed dial arcs (kt): white bottom, white top, green bottom, green top, red line.
			"v_speeds": [52.0, 122.0, 62.0, 167.0, 205.0],
			"air_spawn_speed": 70.0,
		},
		"airframe": {
			"low_wing": true,
			"prop_blades": 3,
			"long_nose": true,
			"paint": Color(0.95, 0.95, 0.93),
			"accent": Color(0.55, 0.06, 0.05),
		},
	},
	"seaplane": {
		"name": "Amphibian (floats, retractable wheels, 180 hp)",
		"aircraft": {
			"mass": 1180.0,
			"inertia": Vector3(2300.0, 3300.0, 1600.0),
			"max_power_kw": 134.0,         # 180 hp
			"static_thrust": 3500.0,
			"static_rpm": 2400.0,
			"redline_rpm": 2700.0,
			"cd_0": 0.045,                 # the floats are draggy
			"cn_beta": 0.09,               # a ventral fin and the float fins
			"cm_0": 0.03,
			"rigged_speed": 46.0,
			"rigged_throttle": 0.75,
			"retractable": true,
			"gear_drag": 0.004,            # the wheels only peek out of the floats
			"gear_time": 5.0,
			# Two nose wheels in the float bows, two mains behind the steps.
			"gear_points": [
				[Vector3(-1.35, -1.25, -2.3), true, false, "nose"],
				[Vector3(1.35, -1.25, -2.3), true, false, "nose"],
				[Vector3(-1.35, -1.2, 0.75), false, true, "left"],
				[Vector3(1.35, -1.2, 0.75), false, true, "right"],
			],
			"suspension_length": 0.45,
			"wheel_radius": 0.22,
			"spring_k": 30000.0,
			"damper_c": 3500.0,
			"floats": true,
			# Keel points, bow to stern on each float: [position, waterplane area m², aft].
			"float_points": [
				[Vector3(-1.35, -1.86, -2.5), 0.45, false],
				[Vector3(-1.35, -1.97, -1.2), 0.6, false],
				[Vector3(-1.35, -2.0, 0.25), 0.6, false],
				[Vector3(-1.35, -1.8, 1.7), 0.45, true],
				[Vector3(1.35, -1.86, -2.5), 0.45, false],
				[Vector3(1.35, -1.97, -1.2), 0.6, false],
				[Vector3(1.35, -2.0, 0.25), 0.6, false],
				[Vector3(1.35, -1.8, 1.7), 0.45, true],
			],
			"v_speeds": [36.0, 85.0, 48.0, 120.0, 155.0],
			"air_spawn_speed": 52.0,
		},
		"airframe": {
			"floats": true,
			"paint": Color(0.96, 0.96, 0.94),
			"accent": Color(0.0, 0.42, 0.5),
		},
	},
	"twin": {
		"name": "Twin turboprop (T-tail, 2 × 750 shp)",
		"aircraft": {
			"engine_type": "turboprop",
			"engine_count": 2,
			"mass": 4800.0,
			"inertia": Vector3(16000.0, 30000.0, 14000.0),
			"wing_area": 28.0,
			"wing_span": 16.6,
			"mean_chord": 1.75,
			"max_power_kw": 1120.0,        # two 750 shp turbines, flat rated
			"flat_rated_sigma": 0.72,      # full power up to about 11,000 ft
			"static_thrust": 19000.0,
			"prop_efficiency": 0.85,
			"prop_diameter": 2.3,
			"idle_rpm": 1150.0,
			"static_rpm": 1900.0,
			"redline_rpm": 2000.0,
			"constant_speed": true,
			"governor_rpm": 1800.0,
			"spool_time": 1.4,
			"idle_n1": 62.0,
			"left_turning": 0.25,          # two props, each well out on the wing
			"slipstream_tail": 0.1,        # the props don't blow over the T-tail
			"rigged_speed": 105.0,
			"rigged_throttle": 0.7,
			"cl_0": 0.15,
			"cl_alpha": 5.0,
			"stall_alpha_deg": 15.0,
			"cd_0": 0.024,
			"induced_k": 0.045,
			"cm_0": 0.03,
			"cm_alpha": -1.0,
			"cm_q": -16.0,
			"cm_elevator": 1.15,
			"cl_beta": -0.1,
			"cl_aileron": 0.17,
			"cn_beta": 0.08,
			"cn_rudder": 0.07,
			"flap_cl": [0.0, 0.3, 0.45, 0.55],
			"flap_cd": [0.0, 0.015, 0.035, 0.065],
			"flap_deg": [0.0, 14.0, 24.0, 35.0],
			"retractable": true,
			"gear_drag": 0.012,
			"gear_time": 6.0,
			"gear_points": [
				[Vector3(0, -0.62, -3.1), true, false, "nose"],
				[Vector3(-2.5, -0.55, 0.45), false, true, "left"],
				[Vector3(2.5, -0.55, 0.45), false, true, "right"],
			],
			"suspension_length": 0.55,
			"wheel_radius": 0.32,
			"spring_k": 160000.0,
			"damper_c": 20000.0,
			"v_speeds": [72.0, 150.0, 86.0, 245.0, 260.0],
			"vref_kt": 100.0,
			"air_spawn_speed": 85.0,
			"shapes": {
				"CabinShape": [Vector3(1.24, 1.5, 7.0), Vector3(0, 0.1, 0.5)],
				"TailShape": [Vector3(0.6, 0.7, 4.0), Vector3(0, 0.35, 6.6)],
				"WingShape": [Vector3(16.6, 0.25, 1.9), Vector3(0, -0.4, 0.5)],
				"FinShape": [Vector3(0.14, 2.4, 2.2), Vector3(0, 1.75, 8.3)],
			},
		},
		"airframe": {
			"layout": "twin",
			"low_wing": true,
			"prop_blades": 4,
			"paint": Color(0.95, 0.95, 0.94),
			"accent": Color(0.55, 0.42, 0.12),
		},
	},
	"jet": {
		"name": "Light jet (T-tail, 2 turbofans, 3,900 lbf)",
		"aircraft": {
			"engine_type": "jet",
			"engine_count": 2,
			"mass": 4500.0,
			"inertia": Vector3(15000.0, 27000.0, 12000.0),
			"wing_area": 22.3,
			"wing_span": 13.8,
			"mean_chord": 1.7,
			"max_power_kw": 0.0,
			"static_thrust": 17400.0,      # two 1,950 lbf turbofans
			"spool_time": 2.2,             # idle to full thrust in about 6 s
			"idle_n1": 24.0,
			"left_turning": 0.0,
			"slipstream_tail": 0.0,
			"rigged_speed": 120.0,
			"rigged_throttle": 0.6,
			"cl_0": 0.1,
			"cl_alpha": 5.2,
			"stall_alpha_deg": 14.0,
			"cd_0": 0.021,
			"induced_k": 0.045,
			"cm_0": 0.025,
			"cm_alpha": -1.1,
			"cm_q": -17.0,
			"cm_elevator": 1.15,
			"cl_beta": -0.1,
			"cl_aileron": 0.15,
			"cn_beta": 0.09,
			"cn_rudder": 0.07,
			"flap_cl": [0.0, 0.25, 0.4, 0.5],
			"flap_cd": [0.0, 0.012, 0.03, 0.07],
			"flap_deg": [0.0, 12.0, 26.0, 38.0],
			"retractable": true,
			"gear_drag": 0.012,
			"gear_time": 5.0,
			"gear_points": [
				[Vector3(0, -0.6, -3.5), true, false, "nose"],
				[Vector3(-1.9, -0.55, 0.85), false, true, "left"],
				[Vector3(1.9, -0.55, 0.85), false, true, "right"],
			],
			"suspension_length": 0.45,
			"wheel_radius": 0.3,
			"spring_k": 150000.0,
			"damper_c": 19000.0,
			"v_speeds": [80.0, 160.0, 93.0, 255.0, 265.0],
			"vref_kt": 110.0,
			"air_spawn_speed": 100.0,
			"shapes": {
				"CabinShape": [Vector3(1.24, 1.5, 7.0), Vector3(0, 0.1, -0.2)],
				"TailShape": [Vector3(2.8, 0.9, 3.4), Vector3(0, 0.4, 5.6)],
				"WingShape": [Vector3(13.8, 0.25, 1.9), Vector3(0, -0.4, 1.1)],
				"FinShape": [Vector3(0.14, 2.0, 2.2), Vector3(0, 1.5, 7.6)],
			},
		},
		"airframe": {
			"layout": "jet",
			"low_wing": true,
			"paint": Color(0.96, 0.96, 0.97),
			"accent": Color(0.08, 0.16, 0.36),
		},
	},
}

var ids: Array[String] = ["trainer", "fast", "seaplane", "twin", "jet"]
var id := DEFAULT
var start_in_air := false  # set by the start menu


func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS) == OK:
		id = cfg.get_value("world", "aircraft", DEFAULT)
		start_in_air = cfg.get_value("world", "start_in_air", false)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--aircraft="):
			id = arg.trim_prefix("--aircraft=")
	if not TYPES.has(id):
		id = DEFAULT


func display_name() -> String:
	return TYPES[id].name


func aircraft_settings() -> Dictionary:
	return TYPES[id].aircraft


func airframe_settings() -> Dictionary:
	return TYPES[id].airframe


## Make an aircraft type current and remember it (and the start choice).
func choose(type_id: String, in_air: bool) -> void:
	if TYPES.has(type_id):
		id = type_id
	start_in_air = in_air
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS)
	cfg.set_value("world", "aircraft", id)
	cfg.set_value("world", "start_in_air", start_in_air)
	cfg.save(SETTINGS)


func next_aircraft() -> void:
	choose(ids[(ids.find(id) + 1) % ids.size()], start_in_air)
	get_tree().reload_current_scene()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("aircraft") and get_tree().get_first_node_in_group("aircraft") != null:
		next_aircraft()
