extends Node
## The aircraft you can fly: the trainer, the fast single and the amphibian (the trainer on
## floats). Y switches to the next type and restarts the flight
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
}

var ids: Array[String] = ["trainer", "fast", "seaplane"]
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
