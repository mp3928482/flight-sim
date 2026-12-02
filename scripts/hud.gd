extends CanvasLayer
## A minimal text HUD: flight data plus a stall warning.

@export var aircraft_path: NodePath

@onready var _aircraft: Aircraft = get_node(aircraft_path)
var _data: Label
var _panel: PanelContainer
var _warning: Label
var _notice: Label
var _notice_time := 0.0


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

	var help := Label.new()
	help.text = "W/S pitch · A/D roll · Q/E rudder · Shift/Ctrl throttle · [ ] trim · F/G flaps · B brakes · C camera · V weather · X stick feel · M sound · R runway · T air start"
	help.add_theme_font_size_override("font_size", 14)
	help.add_theme_color_override("font_color", Color(1, 1, 1, 0.7))
	help.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	help.position += Vector2(16, -30)
	add_child(help)


func _process(delta: float) -> void:
	_notice_time -= delta
	_notice.visible = _notice_time > 0.0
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
		"RPM      %5.0f" % a.engine_rpm,
		"TRIM     %+5.0f %%" % (a.trim * 200.0),
		"FLAPS    %5s" % ["UP", "10°", "30°"][a.flaps],
		"BRAKE    %5s" % ("ON" if a.brakes > 0.1 else "off"),
		"WIND  %03d°/%2.0f kt" % [int(round(a.wind_from_deg)) % 360, a.wind_speed_kt],
		"WX  %s" % a.weather_name,
		"STICK %s" % a.stick_preset,
	])
	_warning.visible = a.stalled and not a.on_ground and int(Time.get_ticks_msec() / 250) % 2 == 0
