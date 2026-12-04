extends Control
## The start menu: pick an aircraft, a location, an airport there, and whether to start
## on the runway or in the air, then fly. Works with the mouse, the keyboard (arrows to
## move, Enter to fly) and a gamepad (d-pad, A to fly). Remembers the last choice.
## Esc quits from here; in flight, Esc comes back here.

const MAIN_SCENE := "res://scenes/main.tscn"
const ACCENT := Color(0.35, 0.75, 1.0)
const TEXT := Color(0.92, 0.94, 0.97)
const DIM := Color(0.62, 0.68, 0.76)

var _aircraft: ItemList
var _locations: ItemList
var _airports: ItemList
var _start: ItemList
var _aircraft_info: Label
var _airport_info: Label
var _fly: Button
var _loc_ids: Array[String] = []
var _airport_specs: Array = []
var _update_bar: PanelContainer
var _update_label: Label
var _update_button: Button
var _updater: Node


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_build()
	_fill_aircraft()
	_fill_locations()
	_aircraft.grab_focus()
	# Look for a newer version on GitHub; a bar appears if there is one.
	_updater = preload("res://scripts/updater.gd").new()
	add_child(_updater)
	_updater.update_available.connect(_on_update_available)
	_updater.finished.connect(func(_ok: bool, msg: String) -> void:
		_update_label.text = msg
		_update_button.disabled = false
		_update_button.text = "TRY AGAIN")
	_updater.check()


func _build() -> void:
	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	bg.material = _gradient_material()
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 56)
	add_child(margin)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 22)
	margin.add_child(outer)

	var title := Label.new()
	title.text = "FLIGHT SIM"
	title.add_theme_font_size_override("font_size", 54)
	title.add_theme_color_override("font_color", TEXT)
	outer.add_child(title)
	var sub := Label.new()
	sub.text = "Choose your aircraft and where to start"
	sub.add_theme_font_size_override("font_size", 20)
	sub.add_theme_color_override("font_color", DIM)
	outer.add_child(sub)

	# "A newer version is available", shown only when the updater finds one.
	_update_bar = PanelContainer.new()
	_update_bar.visible = false
	_update_bar.add_theme_stylebox_override("panel", _box(Color(0.1, 0.32, 0.18, 0.9), 10, Color(0.4, 0.9, 0.5, 0.5), 14))
	outer.add_child(_update_bar)
	var ub := HBoxContainer.new()
	ub.add_theme_constant_override("separation", 18)
	_update_bar.add_child(ub)
	_update_label = Label.new()
	_update_label.size_flags_horizontal = SIZE_EXPAND_FILL
	_update_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_update_label.add_theme_font_size_override("font_size", 18)
	_update_label.add_theme_color_override("font_color", TEXT)
	ub.add_child(_update_label)
	_update_button = Button.new()
	_update_button.text = "UPDATE (U)"
	_update_button.add_theme_font_size_override("font_size", 20)
	_update_button.custom_minimum_size = Vector2(180, 0)
	_update_button.pressed.connect(_on_update)
	ub.add_child(_update_button)

	var row := HBoxContainer.new()
	row.size_flags_vertical = SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 20)
	outer.add_child(row)

	var col := _column(row, "AIRCRAFT", 1.25)
	_aircraft = _list(col)
	_aircraft.item_selected.connect(func(_i: int) -> void:
		_update_aircraft_info()
		_update_airport_info())
	_aircraft_info = _info(col)

	col = _column(row, "LOCATION", 0.9)
	_locations = _list(col)
	_locations.item_selected.connect(func(_i: int) -> void: _fill_airports(0))

	col = _column(row, "AIRPORT", 1.2)
	_airports = _list(col)
	_airports.item_selected.connect(func(_i: int) -> void: _update_airport_info())
	_airport_info = _info(col)

	col = _column(row, "START", 0.85)
	_start = _list(col)
	_start.add_item("On the runway")
	_start.add_item("In the air, 600 m up")
	_start.select(1 if Fleet.start_in_air else 0)
	var spacer := Control.new()
	spacer.size_flags_vertical = SIZE_EXPAND_FILL
	col.add_child(spacer)
	_fly = Button.new()
	_fly.text = "FLY"
	_fly.custom_minimum_size = Vector2(0, 84)
	_fly.add_theme_font_size_override("font_size", 34)
	_fly.add_theme_stylebox_override("normal", _box(Color(0.12, 0.45, 0.75), 10))
	_fly.add_theme_stylebox_override("hover", _box(Color(0.18, 0.55, 0.88), 10))
	_fly.add_theme_stylebox_override("focus", _box(Color(0.2, 0.6, 0.95), 10, ACCENT))
	_fly.add_theme_stylebox_override("pressed", _box(Color(0.1, 0.35, 0.6), 10))
	_fly.pressed.connect(_on_fly)
	col.add_child(_fly)

	var help := Label.new()
	help.text = "Mouse, arrow keys or d-pad to choose  ·  Enter or (A) to fly  ·  Esc quits  ·  In flight: Esc returns here"
	help.add_theme_font_size_override("font_size", 16)
	help.add_theme_color_override("font_color", DIM)
	outer.add_child(help)

	# Left/right moves between the columns; Enter (or A) on any list flies.
	var chain: Array[Control] = [_aircraft, _locations, _airports, _start, _fly]
	for k in chain.size():
		var c := chain[k]
		c.focus_neighbor_left = c.get_path_to(chain[maxi(k - 1, 0)])
		c.focus_neighbor_right = c.get_path_to(chain[mini(k + 1, chain.size() - 1)])
		if c is ItemList:
			(c as ItemList).item_activated.connect(func(_i: int) -> void: _on_fly())
	_fly.focus_neighbor_top = _fly.get_path_to(_start)
	_start.focus_neighbor_bottom = _start.get_path_to(_fly)


func _column(parent: Control, heading: String, stretch: float) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = SIZE_EXPAND_FILL
	panel.size_flags_stretch_ratio = stretch
	panel.add_theme_stylebox_override("panel", _box(Color(0.05, 0.08, 0.12, 0.78), 12, Color(1, 1, 1, 0.08), 18))
	parent.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	panel.add_child(v)
	var h := Label.new()
	h.text = heading
	h.add_theme_font_size_override("font_size", 17)
	h.add_theme_color_override("font_color", ACCENT)
	v.add_child(h)
	return v


func _list(parent: Control) -> ItemList:
	var l := ItemList.new()
	l.size_flags_vertical = SIZE_EXPAND_FILL
	l.auto_height = false
	l.custom_minimum_size = Vector2(0, 150)
	l.add_theme_font_size_override("font_size", 22)
	l.add_theme_color_override("font_color", TEXT)
	l.add_theme_color_override("font_selected_color", Color.WHITE)
	l.add_theme_constant_override("v_separation", 12)
	l.add_theme_stylebox_override("panel", _box(Color(0, 0, 0, 0.0), 6))
	l.add_theme_stylebox_override("focus", _box(Color(0, 0, 0, 0), 8, ACCENT * Color(1, 1, 1, 0.6)))
	l.add_theme_stylebox_override("selected", _box(Color(0.15, 0.35, 0.55), 6))
	l.add_theme_stylebox_override("selected_focus", _box(Color(0.18, 0.45, 0.72), 6))
	l.add_theme_stylebox_override("hovered", _box(Color(1, 1, 1, 0.06), 6))
	parent.add_child(l)
	return l


func _info(parent: Control) -> Label:
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 17)
	l.add_theme_color_override("font_color", DIM)
	l.custom_minimum_size = Vector2(0, 170)
	parent.add_child(l)
	return l


func _box(col: Color, radius: int, border := Color(0, 0, 0, 0), pad := 8) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = col
	b.set_corner_radius_all(radius)
	b.set_content_margin_all(pad)
	if border.a > 0.0:
		b.border_color = border
		b.set_border_width_all(2)
	return b


func _gradient_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
void fragment() {
	// Dusk sky over a dark sea.
	vec3 top = vec3(0.05, 0.09, 0.18);
	vec3 horizon = vec3(0.32, 0.36, 0.48);
	vec3 sea = vec3(0.02, 0.07, 0.11);
	float y = UV.y;
	vec3 c = y < 0.62 ? mix(top, horizon, pow(y / 0.62, 2.2)) : mix(horizon * 0.55, sea, smoothstep(0.62, 1.0, y));
	c += vec3(0.9, 0.55, 0.3) * 0.18 * exp(-pow((y - 0.62) * 9.0, 2.0)) * (1.0 - abs(UV.x - 0.7));
	COLOR = vec4(c, 1.0);
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


# ---------------------------------------------------------------- contents

func _fill_aircraft() -> void:
	for t in Fleet.ids:
		_aircraft.add_item(Fleet.TYPES[t].name.get_slice(" (", 0))
	_aircraft.select(maxi(Fleet.ids.find(Fleet.id), 0))
	_update_aircraft_info()


func _update_aircraft_info() -> void:
	var t: String = Fleet.ids[_selected(_aircraft)]
	_aircraft_info.text = {
		"trainer": "High wing, fixed gear, 160 hp.\nCruise about 110 kt, stalls at 44 kt.\nForgiving and slow: the one to learn on.",
		"fast": "Low wing, retractable gear, 300 hp,\nconstant-speed prop.\nCruise about 165 kt, 180 kt flat out.\nRaise the gear with I (or the left stick click).",
		"seaplane": "The trainer on amphibious floats, 180 hp.\nLands on water or runways: wheels up (I)\nfor water, down for a runway.\nCruise about 100 kt.",
		"twin": "Twin turboprop, 2 × 750 shp, T-tail.\nCruise about 250 kt; approach at 110 kt.\nRound gauges with the engine column,\npower, prop and condition levers.",
		"jet": "Light jet, two turbofans, glass cockpit.\nCruise about 400 kt up high; the engines\ntake a few seconds to spool up.\nNeeds a long runway: approach at 120 kt.",
	}.get(t, Fleet.TYPES[t].name)


func _fill_locations() -> void:
	_loc_ids = Locations.ids.duplicate()
	for loc in _loc_ids:
		_locations.add_item(str(Locations.read_location(loc).get("name", loc)))
	var k := maxi(_loc_ids.find(Locations.id), 0)
	_locations.select(k)
	_fill_airports(Locations.start_airport if _loc_ids[k] == Locations.id else 0)


func _fill_airports(select: int) -> void:
	_airports.clear()
	var loc := Locations.read_location(_loc_ids[_selected(_locations)])
	_airport_specs = loc.get("airports", [])
	for a in _airport_specs:
		_airports.add_item("%s  %s" % [a[1], a[0]])
	if not _airport_specs.is_empty():
		_airports.select(clampi(select, 0, _airport_specs.size() - 1))
	_update_airport_info()


func _update_airport_info() -> void:
	if _airport_specs.is_empty():
		_airport_info.text = ""
		return
	var a: Array = _airport_specs[_selected(_airports)]
	var rwy: String = a[8] if a.size() > 8 else ""
	if rwy.is_empty():
		var n := int(roundf(fposmod(float(a[5]), 360.0) / 10.0))
		n = 36 if n == 0 else n
		rwy = "%02d/%02d" % [n, n + 18 if n <= 18 else n - 18]
	var water: bool = a.size() > 9 and a[9] == "water"
	if water:
		_airport_info.text = "Seaplane base: water lane %s\n%s m long (%s ft), marked with buoys" % [
			rwy, _thousands(float(a[6])), _thousands(float(a[6]) * 3.28084)]
		if Fleet.ids[_selected(_aircraft)] != "seaplane":
			_airport_info.text += "\nNeeds floats: other aircraft start overhead."
		return
	_airport_info.text = "Runway %s\n%s m long (%s ft), %s m wide\nElevation %s ft" % [
		rwy, _thousands(float(a[6])), _thousands(float(a[6]) * 3.28084), int(a[7]),
		_thousands(float(a[4]) * 3.28084)]
	if float(a[6]) < 1000.0:
		_airport_info.text += "\nShort strip: bring it in slow."


func _on_update_available(count: int, summary: String) -> void:
	_update_label.text = "A newer version is available (%d change%s): %s" % [count, "" if count == 1 else "s", summary]
	_update_bar.visible = true


func _on_update() -> void:
	_update_button.disabled = true
	_update_button.text = "UPDATING…"
	_update_label.text = "Downloading the new version…"
	# Let the bar redraw before git runs (it blocks for a moment).
	await get_tree().process_frame
	await get_tree().process_frame
	_updater.update_and_restart()


func _unhandled_input(event: InputEvent) -> void:
	if _update_bar.visible and not _update_button.disabled and event is InputEventKey \
			and event.pressed and not event.echo and event.physical_keycode == KEY_U:
		get_viewport().set_input_as_handled()
		_on_update()


func _thousands(v: float) -> String:
	var n := int(roundf(v))
	return "%d,%03d" % [n / 1000, n % 1000] if n >= 1000 else str(n)


func _selected(l: ItemList) -> int:
	var s := l.get_selected_items()
	return s[0] if s.size() > 0 else 0


func _on_fly() -> void:
	Fleet.choose(Fleet.ids[_selected(_aircraft)], _selected(_start) == 1)
	Locations.choose(_loc_ids[_selected(_locations)], _selected(_airports))
	_fly.text = "LOADING…"
	_fly.disabled = true
	await get_tree().process_frame
	get_tree().change_scene_to_file(MAIN_SCENE)
