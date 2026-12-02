class_name TimeOfDay
extends Node
## Day, dusk and night, switched with L. Sets the sun, sky, ambient light and haze, and
## tells everything in the "night_aware" group (airfield lights, the cockpit) how dark
## it is through set_night(0..1).

@export var sun_path: NodePath = ^"../Sun"
@export var environment_path: NodePath = ^"../WorldEnvironment"

## [name, sun elevation °, sun colour, sun energy, sky top, sky horizon, ground, sky energy, ambient energy, night]
const PRESETS := [
	["Day", -1.0, Color(1, 1, 1), 1.2, Color(0.22, 0.42, 0.78), Color(0.68, 0.77, 0.88),
		Color(0.25, 0.28, 0.25), 1.0, 1.0, 0.0],
	["Dusk", 3.5, Color(1.0, 0.62, 0.38), 0.9, Color(0.16, 0.22, 0.42), Color(0.92, 0.6, 0.42),
		Color(0.12, 0.11, 0.12), 0.8, 0.55, 0.65],
	["Night", 40.0, Color(0.55, 0.65, 1.0), 0.07, Color(0.008, 0.012, 0.03), Color(0.03, 0.04, 0.07),
		Color(0.01, 0.012, 0.015), 0.6, 0.25, 1.0],
]

var current := "Day"
var _sun: DirectionalLight3D
var _env: Environment
var _sky: ProceduralSkyMaterial
var _day_basis := Basis.IDENTITY


func _ready() -> void:
	_sun = get_node_or_null(sun_path)
	var we := get_node_or_null(environment_path) as WorldEnvironment
	if we:
		_env = we.environment
		if _env.sky:
			_sky = _env.sky.sky_material as ProceduralSkyMaterial
	if _sun:
		_day_basis = _sun.basis
	# Let everything start in daylight once the scene is built.
	set_time.call_deferred(current)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("time_of_day"):
		var i := 0
		for k in PRESETS.size():
			if PRESETS[k][0] == current:
				i = (k + 1) % PRESETS.size()
		set_time(PRESETS[i][0])
		var ac := get_tree().get_first_node_in_group("aircraft")
		if ac:
			ac.notice.emit("Time: %s" % current)


func set_time(preset_name: String) -> void:
	var p: Array = PRESETS[0]
	for q in PRESETS:
		if q[0].to_lower() == preset_name.to_lower():
			p = q
	current = p[0]
	if _sun:
		if p[1] < 0.0:
			_sun.basis = _day_basis
		else:
			# Keep the day sun's compass direction, just lower or raise it.
			var fwd := -_day_basis.z
			var az := atan2(fwd.x, fwd.z)
			var el := deg_to_rad(p[1])
			var dir := Vector3(sin(az) * cos(el), -sin(el), cos(az) * cos(el))
			_sun.basis = Basis.looking_at(dir, Vector3.UP)
		_sun.light_color = p[2]
		_sun.light_energy = p[3]
	if _sky:
		_sky.sky_top_color = p[4]
		_sky.sky_horizon_color = p[5]
		_sky.ground_horizon_color = p[5]
		_sky.ground_bottom_color = p[6]
		_sky.sky_energy_multiplier = p[7]
		_sky.ground_energy_multiplier = p[7]
	if _env:
		_env.ambient_light_energy = p[8]
		_env.fog_light_color = p[5].lerp(p[4], 0.3 * p[9])
	get_tree().call_group("night_aware", "set_night", p[9])
