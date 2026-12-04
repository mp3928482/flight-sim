extends Node
## Aircraft sound, all synthesised at startup (no audio files):
##  - engine: a 4-cylinder firing pattern plus 2-blade propeller buzz, as two loops
##    (idle and cruise) cross-faded and pitched by RPM so neither is stretched too far
##  - wind: band-limited noise that grows with airspeed
##  - stall horn: the reedy tone a Cessna sounds a few knots before the stall
##  - tyres: rolling rumble on the ground and a screech on touchdown
##  - flap motor whine while the flaps move, and a low rumble in the stall buffet
## The turbine types replace the piston engine:
##  - turboprop: each engine's four-blade propeller buzz (the two never quite in step, so
##    they beat slowly against each other), the gas generator's whine and the
##    combustion roar
##  - jet: the fan's whine sweeping up and down with N1 as the engines spool, the core's
##    higher whine, the exhaust roar, and the fan's "buzz saw" at high power
##  - both: a stick shaker / clacker instead of the horn near the stall and over the
##    maximum speed
## Everything runs through an "Aircraft" bus with a low-pass filter that closes in the
## cockpit view, because you hear the engine through the cabin there. M mutes.

const RATE := 44100
const IDLE_PERIOD := 1654    # samples per firing at the idle loop's base (≈800 rpm)
const CRUISE_PERIOD := 550   # samples per firing at the cruise loop's base (≈2405 rpm)

@export var master_volume_db := -6.0

var _aircraft: Aircraft
var _bus := -1
var _lowpass: AudioEffectLowPassFilter
var _engine_idle: AudioStreamPlayer
var _engine_cruise: AudioStreamPlayer
var _wind: AudioStreamPlayer
var _horn: AudioStreamPlayer
var _rumble: AudioStreamPlayer
var _buffet: AudioStreamPlayer
var _flaps: AudioStreamPlayer
var _screech: AudioStreamPlayer
var _prop_l: AudioStreamPlayer
var _prop_r: AudioStreamPlayer
var _whine: AudioStreamPlayer
var _whine2: AudioStreamPlayer
var _roar: AudioStreamPlayer
var _buzz: AudioStreamPlayer
var _shaker: AudioStreamPlayer
var _clacker: AudioStreamPlayer
var _kind := "piston"
var _was_touching := {}
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	add_to_group("sound")
	_aircraft = get_parent()
	_rng.seed = 7
	_setup_bus()
	_kind = _aircraft.engine_type
	match _kind:
		"turboprop":
			_prop_l = _player(_prop_loop())
			_prop_r = _player(_prop_loop())
			_whine = _player(_tone_loop([[2900.0, 1.0], [5870.0, 0.35], [4410.0, 0.2]], 0.25))
			_roar = _player(_noise_loop(2.0, 900.0, 120.0, 0.0))
		"jet":
			_whine = _player(_tone_loop([[3600.0, 1.0], [7200.0, 0.25], [3640.0, 0.4]], 0.15))
			_whine2 = _player(_tone_loop([[5300.0, 1.0], [10600.0, 0.2]], 0.1))
			_roar = _player(_noise_loop(2.0, 650.0, 45.0, 0.0))
			_buzz = _player(_buzz_loop())
		_:
			_engine_idle = _player(_engine_loop(IDLE_PERIOD, 24))
			_engine_cruise = _player(_engine_loop(CRUISE_PERIOD, 64))
	if _kind != "piston":
		_shaker = _player(_shaker_loop())
		_clacker = _player(_clacker_loop())
	_wind = _player(_noise_loop(2.0, 2500.0, 350.0, 0.0))
	_horn = _player(_horn_loop())
	_rumble = _player(_noise_loop(2.0, 180.0, 0.0, 0.004))
	_buffet = _player(_noise_loop(1.5, 90.0, 0.0, 0.01))
	_flaps = _player(_flap_loop())
	_screech = AudioStreamPlayer.new()
	_screech.stream = _screech_sound()
	_screech.bus = AudioServer.get_bus_name(_bus)
	add_child(_screech)


func _setup_bus() -> void:
	_bus = AudioServer.get_bus_index("Aircraft")
	if _bus < 0:
		AudioServer.add_bus()
		_bus = AudioServer.bus_count - 1
		AudioServer.set_bus_name(_bus, "Aircraft")
		AudioServer.set_bus_send(_bus, "Master")
		_lowpass = AudioEffectLowPassFilter.new()
		_lowpass.cutoff_hz = 20000.0
		AudioServer.add_bus_effect(_bus, _lowpass)
		var limiter := AudioEffectHardLimiter.new()
		limiter.ceiling_db = -1.0
		AudioServer.add_bus_effect(_bus, limiter)
	else:
		_lowpass = AudioServer.get_bus_effect(_bus, 0)


func _player(stream: AudioStream) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.bus = AudioServer.get_bus_name(_bus)
	p.volume_db = -80.0
	add_child(p)
	p.play()  # not autoplay: autoplayed generated streams leak at exit in Godot 4.7
	return p


func _exit_tree() -> void:
	# Stop the loops so the audio server releases their playbacks before shutdown.
	for p in get_children():
		if p is AudioStreamPlayer:
			p.stop()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_M:
		var muted := not AudioServer.is_bus_mute(_bus)
		AudioServer.set_bus_mute(_bus, muted)
		_aircraft.notice.emit("Sound off" if muted else "Sound on")


func _process(delta: float) -> void:
	_t += delta
	var a := _aircraft
	var k := 1.0 - exp(-8.0 * delta)  # smoothing for volume changes

	# Cabin muffling in the cockpit view.
	var cam := get_viewport().get_camera_3d()
	var inside: bool = cam != null and cam.get("cockpit_view") == true
	# (A turbine's whine is high-pitched, so the cabin lets more of it through.)
	var cutoff := {"piston": 2200.0, "turboprop": 3800.0, "jet": 4500.0}.get(_kind, 2200.0) as float
	_lowpass.cutoff_hz = lerpf(_lowpass.cutoff_hz, cutoff if inside else 16000.0, k)
	AudioServer.set_bus_volume_db(_bus, master_volume_db + (2.0 if inside else 0.0))

	var rpm := a.engine_rpm
	match _kind:
		"turboprop":
			_turboprop_sound(a, inside, k)
		"jet":
			_jet_sound(a, inside, k)
		_:
			# Engine: louder with power, pitched by RPM, cross-fading idle → cruise loops.
			var power := clampf(0.15 + 0.85 * a.throttle, 0.0, 1.0)
			var blend := smoothstep(1000.0, 1900.0, rpm)
			_mix(_engine_idle, (1.0 - blend) * (0.55 + 0.45 * power), rpm / (RATE * 30.0 / IDLE_PERIOD / 1.0), k)
			_mix(_engine_cruise, blend * (0.45 + 0.55 * power), rpm / (RATE * 30.0 / CRUISE_PERIOD), k)

	# Wind rush grows with the square of airspeed; quieter inside.
	var w := clampf(a.airspeed / 60.0, 0.0, 1.6)
	_mix(_wind, w * w * (0.35 if inside else 0.6), 0.75 + 0.4 * w, k)

	# Stall horn: from about 5° before the stall, in the air only.
	var warn := a.airspeed > 12.0 and not a.on_ground \
		and absf(a.alpha) > deg_to_rad(a.stall_alpha_deg - 5.0)
	# The same horn sounds for the gear: low and slow with it still up.
	var gear_horn := a.gear_warning and int(Time.get_ticks_msec() / 400) % 2 == 0
	if _kind == "jet":
		# A jet shakes the stick instead, and sounds the horn only for the gear.
		_mix(_shaker, 0.6 if warn else 0.0, 1.0, 1.0 - exp(-25.0 * delta))
		warn = gear_horn
	else:
		warn = warn or gear_horn
	_mix(_horn, 0.35 if warn else 0.0, 1.0, 1.0 - exp(-25.0 * delta))
	if _clacker:
		var over := a.ias * 1.94384 > float(a.v_speeds[4]) + 2.0
		_mix(_clacker, 0.4 if over else 0.0, 1.0, 1.0 - exp(-25.0 * delta))

	# Tyres rolling, and the airframe rumbling in the buffet.
	var gs := Vector2(a.linear_velocity.x, a.linear_velocity.z).length()
	var rolling := clampf(gs / 30.0, 0.0, 1.0) if a.on_ground else 0.0
	_mix(_rumble, rolling * 0.8, 0.6 + 0.8 * rolling, k)
	_mix(_buffet, 0.0 if a.on_ground else a.buffet * 0.9, 0.8 + 0.3 * a.buffet, k)

	# Flap motor while the flaps travel.
	var moving := absf(a.flap_position - a.flaps) > 0.001
	_mix(_flaps, 0.25 if moving else 0.0, 1.0, 1.0 - exp(-20.0 * delta))


func _physics_process(_delta: float) -> void:
	# Touchdown screech when a wheel meets the ground with some speed.
	for w in _aircraft._wheels:
		var was: bool = _was_touching.get(w, true)
		if w.in_contact and not was:
			var sink := -_aircraft.linear_velocity.y
			var speed := _aircraft.linear_velocity.length()
			if speed > 12.0:
				_screech.volume_db = linear_to_db(clampf(0.25 + sink * 0.25, 0.25, 1.0))
				_screech.pitch_scale = _rng.randf_range(0.9, 1.1)
				_screech.play()
		_was_touching[w] = w.in_contact


## Twin turboprop: the props' buzz carries the power (torque) and rpm; the turbine whine
## follows the gas generator; outside you hear more whine and roar, inside more buzz.
func _turboprop_sound(a: Aircraft, inside: bool, k: float) -> void:
	var load := clampf(a.torque / 2230.0, 0.0, 1.2)
	var prop := a.engine_rpm / 1800.0
	var buzz := (0.35 + 0.65 * load) * (1.0 if inside else 0.8)
	# Unsynchronised props drift a few tenths of a percent apart: a slow "wow-wow".
	var drift := 1.0 + 0.0035 * sin(_t * 0.07)
	_mix(_prop_l, buzz, prop, k)
	_mix(_prop_r, buzz * 0.9, prop * drift, k)
	var ng := a.n1 / 100.0
	_mix(_whine, (0.22 if inside else 0.45) * (0.6 + 0.4 * ng), ng, k)
	_mix(_roar, (0.15 if inside else 0.4) * (0.3 + 0.7 * load), 0.8 + 0.4 * ng, k)


## Twin turbofans at the tail: whine pitched by N1 (so it sweeps as they spool), roar
## by thrust, buzz saw at high N1. Far behind the cockpit, so quiet inside.
func _jet_sound(a: Aircraft, inside: bool, k: float) -> void:
	var n := a.n1 / 100.0
	var thrust := clampf(a.thrust / maxf(a.static_thrust, 1.0), 0.0, 1.0)
	var vol := 0.45 if inside else 1.0
	_mix(_whine, vol * (0.35 + 0.35 * n), n, k)
	_mix(_whine2, vol * 0.3 * clampf(n * 1.3, 0.0, 1.0), 0.55 + 0.45 * n, k)
	_mix(_roar, vol * (0.12 + 0.75 * thrust * thrust), 0.7 + 0.5 * n, k)
	_mix(_buzz, vol * 0.5 * smoothstep(0.82, 0.97, n), n, k)


var _t := 0.0


func _mix(p: AudioStreamPlayer, volume: float, pitch: float, k: float) -> void:
	var current := db_to_linear(p.volume_db)
	var v := lerpf(current, volume, k)
	p.volume_db = linear_to_db(maxf(v, 0.0001))
	p.pitch_scale = clampf(pitch, 0.05, 4.0)


# ---------------------------------------------------------------- synthesis

## One loop of a 4-cylinder, 4-stroke engine and 2-blade prop: one exhaust pulse per
## firing (2 per revolution), cylinders slightly uneven, the prop's blade-pass buzz
## at the same rate, all softened by a low-pass filter.
func _engine_loop(period: int, firings: int) -> AudioStreamWAV:
	var n := period * firings
	var buf := PackedFloat32Array()
	buf.resize(n)
	var cyl := [1.0, 0.82, 0.95, 0.78]  # firing order 1-3-4-2, each a little different
	for f in firings:
		var amp: float = cyl[f % 4] * _rng.randf_range(0.9, 1.1)
		for i in period:
			var t := float(i) / RATE
			var tp := float(i) / period  # 0..1 through this firing
			var pulse := exp(-t * 55.0) * (sin(TAU * 140.0 * t) * 0.8 + sin(TAU * 410.0 * t) * 0.35)
			var crack := exp(-t * 400.0) * _rng.randf_range(-1.0, 1.0) * 0.6
			var prop := (tp * 2.0 - 1.0) * 0.25 + sin(TAU * tp) * 0.35  # blade-pass saw + fundamental
			buf[f * period + i] = amp * (pulse + crack) + prop
	_lowpass_buffer(buf, 2200.0, 2)
	return _wav(buf, true)


## One second of the propeller's blade-pass buzz: four blades at 1,800 rpm is 120 Hz.
## Each pass is a sharp pressure pulse (rich in harmonics), a little uneven from blade
## to blade, over the gearbox's growl.
func _prop_loop() -> AudioStreamWAV:
	var n := RATE
	var buf := PackedFloat32Array()
	buf.resize(n)
	var f := 120.0
	var blades := [1.0, 0.92, 0.97, 0.9]
	for i in n:
		var t := float(i) / RATE
		var ph := fmod(t * f, 1.0)
		var b: float = blades[int(t * f) % 4]
		# A pulse: quick rise, slower fall.
		var pulse := exp(-ph * 9.0) - 0.12
		var hum := sin(TAU * 60.0 * t) * 0.25 + sin(TAU * 240.0 * t) * 0.12
		buf[i] = b * pulse + hum + _rng.randf_range(-0.08, 0.08)
	_lowpass_buffer(buf, 3000.0, 1)
	return _wav(buf, true)


## One second of turbine whine: a few tones (whole numbers of Hz, so the loop is
## seamless) with a slow shimmer, over a little hiss.
func _tone_loop(tones: Array, hiss: float) -> AudioStreamWAV:
	var n := RATE
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in n:
		var t := float(i) / RATE
		var v := 0.0
		for tn in tones:
			v += sin(TAU * roundf(tn[0]) * t) * float(tn[1]) * (0.85 + 0.15 * sin(TAU * 3.0 * t + float(tn[0])))
		buf[i] = v + _rng.randf_range(-1.0, 1.0) * hiss
	return _wav(buf, true)


## The fan's buzz saw at high power: shock waves off the blade tips make a rasping
## tone at the shaft rate and its harmonics.
func _buzz_loop() -> AudioStreamWAV:
	var n := RATE
	var buf := PackedFloat32Array()
	buf.resize(n)
	var amps := []
	for h in 24:
		amps.append(_rng.randf_range(0.3, 1.0) / sqrt(h + 1.0))
	for i in n:
		var t := float(i) / RATE
		var v := 0.0
		for h in 24:
			v += sin(TAU * 165.0 * (h + 1) * t + h * 1.7) * float(amps[h])
		buf[i] = v
	_lowpass_buffer(buf, 3500.0, 1)
	return _wav(buf, true)


## The stick shaker: a motor rattling the column about 25 times a second.
func _shaker_loop() -> AudioStreamWAV:
	var n := RATE
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in n:
		var t := float(i) / RATE
		var env := maxf(sin(TAU * 25.0 * t), 0.0)
		buf[i] = env * (_rng.randf_range(-1.0, 1.0) * 0.7 + sin(TAU * 75.0 * t) * 0.5)
	_lowpass_buffer(buf, 900.0, 1)
	return _wav(buf, true)


## The overspeed clacker: about eight sharp clicks a second.
func _clacker_loop() -> AudioStreamWAV:
	var n := RATE / 2
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in n:
		var t := fmod(float(i) / RATE, 0.125)
		buf[i] = exp(-t * 300.0) * (sin(TAU * 1800.0 * t) + _rng.randf_range(-0.6, 0.6))
	return _wav(buf, true)


## Seamlessly looping noise, low-passed (and optionally high-passed), with random thumps.
func _noise_loop(seconds: float, low_hz: float, high_hz: float, thumps: float) -> AudioStreamWAV:
	var n := int(seconds * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in n:
		buf[i] = _rng.randf_range(-1.0, 1.0)
		if thumps > 0.0 and _rng.randf() < thumps:
			buf[i] += _rng.randf_range(-6.0, 6.0)
	var lp := buf.duplicate()
	_lowpass_buffer(lp, low_hz, 2)
	if high_hz > 0.0:
		var hp := lp.duplicate()
		_lowpass_buffer(hp, high_hz, 2)
		for i in n:
			lp[i] -= hp[i]
	return _wav(lp, true)


## The Cessna stall warning is a reed horn: a buzzy tone around 1.5 kHz with a wobble.
func _horn_loop() -> AudioStreamWAV:
	var n := 7350  # 1/6 s: a whole number of tone cycles (30 samples) and of the 6 Hz wobble
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in n:
		var ph := float(i % 30) / 30.0
		var tone := sin(TAU * ph) + 0.5 * sin(TAU * 2.0 * ph) + 0.3 * sin(TAU * 3.0 * ph)
		var wobble := 0.8 + 0.2 * sin(TAU * 6.0 * i / RATE)
		buf[i] = tone * wobble
	return _wav(buf, true)


func _flap_loop() -> AudioStreamWAV:
	var n := 245 * 90  # whole cycles of a 180 Hz motor tone
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in n:
		var ph := float(i % 245) / 245.0
		buf[i] = sin(TAU * ph) * 0.6 + sin(TAU * 2.0 * ph) * 0.3 + sin(TAU * 5.0 * ph) * 0.1 \
			+ _rng.randf_range(-0.15, 0.15)
	_lowpass_buffer(buf, 3000.0, 1)
	return _wav(buf, true)


## A short tyre chirp: a falling squeal over scrubbing noise.
func _screech_sound() -> AudioStreamWAV:
	var n := int(0.45 * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var phase := 0.0
	for i in n:
		var t := float(i) / RATE
		phase += TAU * lerpf(1100.0, 750.0, t / 0.45) / RATE
		var env := minf(t * 200.0, 1.0) * exp(-t * 7.0)
		buf[i] = env * (sin(phase) * 0.5 + _rng.randf_range(-1.0, 1.0) * 0.5)
	_lowpass_buffer(buf, 4000.0, 1)
	return _wav(buf, false)


## In-place one-pole low-pass. The first pass warms the filter state up on the buffer's
## end, so a looping buffer stays seamless at the wrap.
func _lowpass_buffer(buf: PackedFloat32Array, cutoff: float, passes: int) -> void:
	var a := 1.0 - exp(-TAU * cutoff / RATE)
	for p in passes:
		var y := 0.0
		for i in range(maxi(buf.size() - 2000, 0), buf.size()):
			y += a * (buf[i] - y)
		for i in buf.size():
			y += a * (buf[i] - y)
			buf[i] = y


func _wav(buf: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var peak := 0.0001
	for v in buf:
		peak = maxf(peak, absf(v))
	var data := PackedByteArray()
	data.resize(buf.size() * 2)
	for i in buf.size():
		data.encode_s16(i * 2, int(clampf(buf[i] / peak * 0.9, -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.stereo = false
	wav.data = data
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = buf.size()
	return wav
