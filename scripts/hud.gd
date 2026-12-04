extends CanvasLayer
## A minimal text HUD: flight data plus a stall warning.

@export var aircraft_path: NodePath

@onready var _aircraft: Aircraft = get_node(aircraft_path)
var _data: Label
var _panel: PanelContainer
var _warning: Label
var _notice: Label
var _notice_time := 0.0
var _ap: Label
var _help: Label
var _map: Control
var _terrain: Label
var _terrain_timer := 0.0
var _terrain_alert := false


func _ready() -> void:
	var panel := PanelContainer.new()
	_panel = panel
	panel.position = Vector2(16, 16)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.45)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)

	_data = Label.new()
	_data.add_theme_font_size_override("font_size", 18)
	_data.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6))
	panel.add_child(_data)

	_warning = Label.new()
	_warning.text = "STALL"
	_warning.add_theme_font_size_override("font_size", 40)
	_warning.add_theme_color_override("font_color", Color(1, 0.25, 0.2))
	_warning.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_warning.position.y = 40
	add_child(_warning)

	_notice = Label.new()
	_notice.add_theme_font_size_override("font_size", 28)
	_notice.add_theme_color_override("font_color", Color(1, 1, 1))
	_notice.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_notice.add_theme_constant_override("outline_size", 6)
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_notice.position.y -= 90
	_notice.grow_horizontal = Control.GROW_DIRECTION_BOTH
	add_child(_notice)
	_aircraft.notice.connect(func(text: String) -> void:
		_notice.text = text
		_notice_time = 2.5)

	_terrain = Label.new()
	_terrain.text = "TERRAIN  PULL UP"
	_terrain.add_theme_font_size_override("font_size", 34)
	_terrain.add_theme_color_override("font_color", Color(1, 0.75, 0.1))
	_terrain.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_terrain.add_theme_constant_override("outline_size", 6)
	_terrain.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_terrain.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_terrain.position.y = 95
	add_child(_terrain)

	# Autopilot and destination, top right, visible in every view.
	_ap = Label.new()
	_ap.add_theme_font_size_override("font_size", 18)
	_ap.add_theme_color_override("font_color", Color(0.6, 1.0, 0.6))
	_ap.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_ap.add_theme_constant_override("outline_size", 5)
	_ap.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_ap.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_ap.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_ap.position += Vector2(-16, 16)
	add_child(_ap)

	_map = preload("res://scripts/map.gd").new()
	_map.name = "Map"
	_map.aircraft = _aircraft
	add_child(_map)

	var help := Label.new()
	_help = help
	help.text = "W/S pitch · A/D roll · Q/E rudder · Shift/Ctrl throttle · [ ] trim · F/G flaps · B brakes · C camera · J/K look · V weather · X stick feel · U auto-rudder · M sound · L day/night · O location · Y aircraft · I gear · R runway · T air start · F2 photos\nTab map · N destination · P autopilot hold · H fly to destination (again: approach) · F3 autothrottle · F4 autoland · PgUp/PgDn alt · , . hdg · Esc menu"
	help.add_theme_font_size_override("font_size", 14)
	help.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	help.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	help.position += Vector2(16, -50)
	add_child(help)


func _process(delta: float) -> void:
	_notice_time -= delta
	_notice.visible = _notice_time > 0.0
	_help.visible = not _map.visible
	# The cockpit view has real instruments, so the text readout is hidden there.
	var cam := get_viewport().get_camera_3d()
	_panel.visible = not (cam and cam.get("cockpit_view"))
	var a := _aircraft
	var kts := a.ias * 1.94384
	var alt_ft := a.global_position.y * 3.28084
	var vs_fpm := a.linear_velocity.y * 196.85
	_data.text = "\n".join([
		"IAS      %5.0f kt" % kts,
		"ALT      %5.0f ft" % alt_ft,
		"GS       %5.0f kt" % (Vector2(a.linear_velocity.x, a.linear_velocity.z).length() * 1.94384),
		"VS       %+5.0f fpm" % vs_fpm,
		"HDG        %03d°" % (int(round(a.heading_deg())) % 360),
		"AoA      %+5.1f°" % rad_to_deg(a.alpha),
		"G        %5.2f" % a.g_load,
		"THR      %5.0f %%" % (a.throttle * 100.0),
		("N1       %5.1f%%" % a.n1) if a.engine_type == "jet" else ("RPM      %5.0f" % a.engine_rpm),
		"TRIM     %+5.0f %%" % (a.trim * 200.0),
		"FLAPS    %5s" % ("UP" if a.flaps == 0 else "%d°" % roundi(a.flap_deg[a.flaps])),
		"GEAR    %6s" % ("fixed" if not a.retractable else ("DOWN" if a.gear_position >= 1.0 else ("UP" if a.gear_position <= 0.0 else "moving"))),
		"BRAKE    %5s" % ("ON" if a.brakes > 0.1 else "off"),
		"WIND  %03d°/%2.0f kt" % [int(round(a.wind_from_deg)) % 360, a.wind_speed_kt],
		"WX  %s" % a.weather_name,
		"STICK %s" % a.stick_preset,
		"RUDDER %s" % ("auto" if a.auto_rudder else "manual"),
	])
	var ap := a.autopilot
	var lines: Array[String] = []
	if ap.engaged:
		lines.append("AP  %s  ALT %d ft" % [ap.mode_text(), ap.altitude_ft()])
	if ap.autothrottle:
		lines.append("A/T  %d kt" % roundi(ap.speed_target_kt))
	var dest := ap.destination_info()
	if not dest.is_empty():
		lines.append("%s %s  %.1f nm  %03d°" % [dest.icao, dest.name, dest.distance / 1852.0, int(roundf(dest.bearing)) % 360])
		if ap.route_msa_ft > 0:
			lines.append("MSA %d ft" % ap.route_msa_ft)
	_ap.text = "\n".join(lines)
	_terrain_timer -= delta
	if _terrain_timer <= 0.0:
		_terrain_timer = 0.25
		_terrain_alert = _terrain_ahead()
	_terrain.visible = _terrain_alert and int(Time.get_ticks_msec() / 300) % 2 == 0
	var flash := int(Time.get_ticks_msec() / 250) % 2 == 0
	if a.stalled and not a.on_ground:
		_warning.text = "STALL"
		_warning.visible = flash
	elif a.gear_warning:
		_warning.text = "GEAR UP"
		_warning.visible = flash
	else:
		_warning.visible = false


## A simple terrain awareness check: does the path over the next 25 s (straight ahead,
## at the current climb or descent rate) pass within 60 m of the ground?
## Quiet on the ground, close to an airport, and with flaps down (you're landing).
func _terrain_ahead() -> bool:
	var a := _aircraft
	var world := get_tree().get_first_node_in_group("world")
	if world == null or not world.has_method("terrain_height") or a.on_ground or a.height_agl < 15.0 or a.flaps > 0:
		return false
	var p := a.global_position + a.origin_offset
	for ap in a.autopilot.airports():
		if Vector2(p.x, p.z).distance_to(ap.pos) < 3500.0:
			return false
	var v := a.linear_velocity
	for k in range(1, 11):
		var q := p + v * (k * 2.5)
		if q.y - world.terrain_height(q.x, q.z) < 60.0:
			return true
	return false
