extends Node
## The places you can fly. Each is a folder in res://data/locations/<id>/ with a
## location.json and its own OpenStreetMap bake in osm/ (see tools/osm_bake.py).
##
## The choice is remembered between runs (user://settings.cfg). O switches to the next
## location and restarts the world there. `-- --location=usvi` on the command line
## picks one for a single run.
##
## location.json keys (all but name, origin and airports are optional):
##   name           shown in notices and on the map
##   origin         [lat, lon]: the middle of the world, usually the home airport
##   airports       [[name, ICAO, lat, lon, elevation m, runway true heading (of the
##                  lower-numbered end), length m, width m, "10/28" runway numbers
##                  (optional), "water" (optional: a seaplane base, the runway being a lane
##                  on the water)], ...]; the first is home unless the start menu picks another
##   lakes          [[level m, lat min, lat max, lon min, lon max], ...]: flat lake surfaces
##   sea            true for coasts and islands: an ocean at sea level
##   water_color    [r, g, b] of lakes
##   rock_height, snow_height   m: bare rock and snow above these
##   trees          "alpine" (conifers higher up) or "tropical" (broadleaf and palms)
##   houses         "alpine" (red and grey roofs), "caribbean" (pastel walls) or
##                  "american" (asphalt shingles, siding and brick)
##   wind_from      prevailing wind direction (°); the weather presets turn about it
##   shore_color    [r, g, b]: mud or sand at the water's edge
##   map_heights    [green → tan, tan → rock, rock → snow] m, for the map's elevation tint
##   squawk         the VFR transponder code shown on the radio stack
##   bare_forest    tree cover (0..1) on land OpenStreetMap says nothing about
##   dryness        0..1, how sunburnt the grass is
##   boats          true: sailboats moored in sheltered bays and sailing offshore
##   landmarks      [[kind, name, lat, lon, facing °], ...] built in full detail, e.g.
##                  ["beach_bar", "Soggy Dollar Bar", 18.44319, -64.76382, 180.0]
##   imagery        aerial photos for the ground (see Imagery): {"url": a Web Mercator tile
##                  URL with {z}, {x} and {y}, "zoom": the finest zoom (16), "credit": shown
##                  on the map}

const DIR := "res://data/locations"
const SETTINGS := "user://settings.cfg"
const DEFAULT := "alps"

var ids: Array[String] = []
var id := DEFAULT
var data := {}
## Which of the location's airports to start at (index into its airports). The start
## menu sets it; it's remembered with the location.
var start_airport := 0


func _ready() -> void:
	var d := DirAccess.open(DIR)
	if d:
		for sub in d.get_directories():
			if FileAccess.file_exists("%s/%s/location.json" % [DIR, sub]):
				ids.append(sub)
	ids.sort()
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS) == OK:
		id = cfg.get_value("world", "location", DEFAULT)
		start_airport = cfg.get_value("world", "airport", 0)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--location="):
			id = arg.trim_prefix("--location=")
	if not id in ids:
		id = DEFAULT if DEFAULT in ids else (ids[0] if not ids.is_empty() else "")
	_load()


## A location's settings without making it current (for the start menu).
func read_location(loc_id: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("%s/%s/location.json" % [DIR, loc_id]))
	return parsed if parsed is Dictionary else {}


## Make a location (and an airport there) current and remember the choice.
func choose(loc_id: String, airport: int) -> void:
	if loc_id in ids:
		id = loc_id
		start_airport = airport
		_load()
		var cfg := ConfigFile.new()
		cfg.load(SETTINGS)
		cfg.set_value("world", "location", id)
		cfg.set_value("world", "airport", start_airport)
		cfg.save(SETTINGS)


func _load() -> void:
	data = {}
	if id.is_empty():
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("%s/%s/location.json" % [DIR, id]))
	if parsed is Dictionary:
		data = parsed
	else:
		push_warning("location %s: location.json didn't parse" % id)


## A setting of the current location, or `default` if it doesn't say.
func get_value(key: String, default: Variant = null) -> Variant:
	return data.get(key, default)


func display_name() -> String:
	return str(data.get("name", id))


## Folder of the current location's OpenStreetMap bake.
func osm_dir() -> String:
	return "%s/%s/osm" % [DIR, id]


## Switch to the next location and rebuild the world there.
func next_location() -> void:
	if ids.size() < 2:
		return
	choose(ids[(ids.find(id) + 1) % ids.size()], 0)
	get_tree().reload_current_scene()


func _unhandled_input(event: InputEvent) -> void:
	# Only the real-terrain world has locations.
	if event.is_action_pressed("location") and get_tree().get_first_node_in_group("world") != null:
		next_location()
