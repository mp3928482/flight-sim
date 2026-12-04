# Flight Sim Starter (Godot 4.7)

A small but real flight sim: five 6-DOF aircraft (a Cessna 172-class trainer, a
Bonanza-class fast single, the trainer on amphibious floats, a twin turboprop and a light
jet) with piston, turboprop and turbofan engine models, each with its own synthesised sound, wind and turbulence, raycast landing gear and float hydrodynamics, streamed real-world
terrain draped in aerial photos, with OpenStreetMap land cover and real buildings, in three
locations (the Swiss Alps, the Virgin Islands and western Pennsylvania), lit airports and seaplane bases,
day/dusk/night, an autopilot that flies approaches, an autothrottle, a moving map, a detailed
working cockpit, a chase camera, and a HUD.

## Installing (Arch / Omarchy)

```
git clone https://github.com/mp3928482/flight-sim.git ~/flight-sim
~/flight-sim/tools/install.sh
```

The script installs Godot and git if they're missing (with `pacman`, so it asks for your
password), warns if Godot is older than the version the game needs, and adds **Flight Sim**
to the app launcher. The terrain, imagery and buildings download the first time you fly
over them, so the first flight in each location takes a moment to fill in.

**Updates:** each time the game starts, it asks GitHub whether there's a newer version. If
there is, a green bar on the start menu lists what's new: press **U** (or click **UPDATE**)
and it downloads the new version (`git pull`) and restarts. It only sends the version it's
on, and stays quiet if you're offline or have changed the game yourself (a checkout with
commits GitHub doesn't have).

## Start menu

The game opens on a start menu: pick the **aircraft**, the **location**, the **airport**
there (with its runway, length and elevation), and whether to start **on the runway** or
**in the air** 600 m up, then **Fly**. It works with the mouse, the keyboard (arrow keys,
Enter) or a gamepad (d-pad, A), and remembers your last choice. In flight, **Esc** comes
back to the menu; Esc on the menu quits. (O and Y still switch location or aircraft
straight from the cockpit.)

## Aircraft

Press **Y** to switch aircraft (the flight restarts; your choice is remembered, and
`godot --path . -- --aircraft=fast` picks one for a single run). All five are defined in
`scripts/fleet.gd` as overrides of the flight model and the 3D model.

| | Trainer | Fast single | Amphibian (`seaplane`) |
|---|---|---|---|
| Layout | high wing with struts, fixed gear in fairings | low wing with dihedral, retractable gear, long nose | the trainer on two floats, with wheels that retract into them |
| Engine | 160 hp, fixed-pitch 2-blade prop | 300 hp, constant-speed 3-blade prop (2,700 rpm takeoff, 2,500 cruise) | 180 hp, fixed-pitch 2-blade prop |
| Weight | 1,000 kg | 1,550 kg | 1,180 kg |
| Cruise (75% power, low level) | about 110 kt | about 160 kt, 180 kt flat out | about 100 kt |
| Climb | about 700 fpm at 75 kt | about 1,200 fpm at 120 kt | about 650 fpm at 75 kt |
| Stall (clean / full flap) | 44 / 33 kt | 62 / 52 kt | 48 / 36 kt |

| | Twin turboprop (`twin`) | Light jet (`jet`) |
|---|---|---|
| Layout | low wing, T-tail, engines in wing nacelles, retractable gear, cabin with five windows a side | low swept wing, T-tail, two turbofans on the tail cone, retractable gear |
| Engines | 2 × 750 shp turbines, flat rated to about 11,000 ft, 4-blade constant-speed props (2,000 rpm takeoff, 1,800 cruise) | 2 × 1,950 lbf turbofans, N1 spools from 24% idle in about 6 s |
| Weight | 4,800 kg | 4,500 kg |
| Speed | about 250 kt flat out low down | 265 kt at 60% N1 low down (it will overspeed at full thrust); climbs about 3,000 fpm at 300 kt; cruise up high near Mach 0.7 (drag rises steeply past 0.68) |
| Stall (clean / full flap) | 85 / 71 kt | 93 / 80 kt |
| Approach (Vref) | 100 kt | 110 kt: it needs a long runway (St. Thomas, not Culebra) |
| Cockpit | classic round gauges: the six-pack, an engine column of torque, ITT, prop rpm and turbine % for each engine, fuel and oil gauges; power, prop and condition levers on a centre pedestal | glass: a primary flight display (attitude, speed tape with trend vector and bugs, altitude tape, vertical speed, heading with bug, track and bearing to the destination, autopilot modes), a multi-function display (N1, ITT, oil, N2, fuel flow and fuel, flaps, gear and trim, and a heading-up moving map with terrain, airports and the route), a standby instrument; thrust levers on the pedestal |
| Sound | each prop's four-blade buzz (the two drift in and out of step, a slow beat), turbine whine and combustion roar | fan whine that sweeps up and down with N1 as the engines spool, core whine, exhaust roar, buzz saw near full power; a stick shaker near the stall and an overspeed clacker |

**Flying the turbines:** the power lever sets the gas generator speed, which follows it with
a lag, a short one for the turboprop and several seconds for the jet, so lead your power
changes. The fan's whine tells you the jet is spooling up before the thrust arrives.

**Flying the fast single:** rotate at about 70 kt and raise the gear (**I**, or the left stick
click) once you're climbing away. It takes 6 seconds to come up and adds a lot of drag while
it's down. Bring it down again before landing: pull the power back low down, or put the flaps
past 10°, with the gear still up and the horn sounds and "GEAR UP" flashes. The gear won't
retract on the ground. Land with it up and you'll slide in on your belly. The HUD shows GEAR
UP / moving / DOWN, the annunciator panel shows a green GEAR DN light, and the gear handle on
the panel (left of the throttle) moves with it. The airspeed dial is marked for each aircraft.

**Flying the amphibian:** it floats, taxis, takes off and lands on the sea and on lakes, and on
runways too. On the water the floats sit about 30–40 cm deep. Give it full power with a little back
stick: the floats plough through the "hump" at around 15 kt, then rise onto the step, and it
lifts off at 55–65 kt. Water rudders at the float sterns steer it when slow (Q/E). The wheels
go **up for water** and **down for runways** (I): land on the water with the wheels down and
they dig in and flip you over (the gear horn stays quiet, since wheels up is right for the
water). Start it at a seaplane base from the menu, or land at one. Its floats are modelled as
eight points along the keels, each with buoyancy, damping, planing lift and water drag
(`_apply_floats` in `aircraft.gd`); on land, with the wheels up, the keels act as skids.
On the water it leaves a **wake** (`scripts/wake.gd`, `shaders/wake.gdshader`): churned white
water straight behind the floats, and the two arms of a V-shaped wake spreading out at about 19.5°
to each side and fading over half a minute. Spray flies from the bows, most of it while
ploughing through the hump, and the floats throw up a splash as they touch down.

## Worlds

**Real-world locations (`scenes/main.tscn`)**: press **O** to switch between them. The game
remembers the last one you flew (in `user://settings.cfg`); `godot --path . -- --location=usvi`
picks one for a single run. Each location is a folder in `data/locations/` with a
`location.json` (airports, lakes, sea, prevailing wind, look) and its own OpenStreetMap bake.

**Virgin Islands (`usvi`)**: St. Thomas, St. John, the British Virgin Islands, Anegada, St. Croix,
and Culebra and Vieques (Puerto Rico).
- **Home field:** Cyril E. King, St. Thomas (TIST, runway 10/28, 2,134 m, elevation 7 m). The
  runway runs along the shore, with Charlotte Amalie on the hills to the east.
- **Other airports:** Beef Island, Tortola (TUPJ, 07/25, 45 km east), Virgin Gorda (TUPW, 03/21,
  a short 930 m strip), Anegada (TUPA, 09/27, 815 m on the flat coral island 70 km north-east),
  St. Croix (TISX, 10/28, 3,044 m, 70 km south across open water), Culebra (TJCP, 13/31, a
  787 m strip with a hill on the approach) and Vieques (TJVQ, 09/27). All are placed from
  their OpenStreetMap runways.
- **Seaplane bases:** Charlotte Amalie harbour (VI22, lane 09/27, 1,400 m) and Christiansted
  harbour (VI32, lane 09/27, 1,200 m, inside the reef). The water lanes are marked with
  buoys and kept clear of moored boats. Only the amphibian can start or land there: other
  aircraft picked at a seaplane base start overhead.
- **The sea:** an ocean surface at sea level, turquoise over the sandy shallows and dark blue
  offshore (shaded from the water depth behind it), with foam at the shore. The coastline comes
  from OpenStreetMap; the elevation tiles are flat at 0 m over most of this sea, so the sea floor
  is made up from distance to the shore. Touch the water and you've ditched: R or T to go again.
- **Look:** aerial photos over the US islands (USGS, public domain) and satellite imagery over
  the British ones (Sentinel-2 cloudless by EOX, 10 m per pixel: softer, but the real
  ground; its brightest pixels are toned down so white roofs don't smear into snow), dry scrub forest on the hills, sunburnt grass, sandy
  beaches, coconut palms along the shore and in town (curved, ringed trunks, feathery fronds,
  coconuts), and about 68,000 real buildings from OpenStreetMap in pastel colours, mostly with
  flat concrete roofs.
- **Boats:** sloops and charter catamarans moored in the sheltered bays with their bows into
  the trade wind, and yachts sailing offshore on a reach, heeled to leeward. They all rock on
  the swell.
- **The Soggy Dollar Bar** on White Bay, Jost Van Dyke: the beach bar with its sign, umbrellas
  and loungers on the sand, palms, and a crowd of boats anchored off the beach (you're meant
  to swim ashore). It's labelled on the map. Landmarks like this are listed in
  `location.json` and built in full detail as soon as you're nearby.
- **Cruise ships:** two alongside the West Indian Company Dock at Havensight (Charlotte Amalie)
  and one at the cruise pier in Road Town, Tortola, berthed where OpenStreetMap has the piers.
  Each is about 290 m long: a hull with a raked bow and portholes, ten decks of balcony cabins
  stepping back at both ends, the bridge and its wings, lifeboats along both sides, a sun deck
  with pools and a coloured funnel (three paint schemes). Most cabins light up at night, and
  the ships are solid. They're `cruise_ship` (and `pier`) entries in `location.json`.
- **Weather:** the easterly trade wind (the weather presets turn about it, so "Light breeze" is
  straight down runway 10), and the transponder shows the US VFR code 1200.

**Western Pennsylvania (`pennsylvania`)**: the wooded Allegheny Plateau between Franklin and
Clarion, cut by the Allegheny and Clarion river valleys.
- **Airports:** Venango Regional at Franklin (KFKL, runway 03/21, 1,669 m, elevation 469 m /
  1,540 ft) and Clarion County (KAXQ, 06/24, 1,526 m, elevation 444 m / 1,458 ft), 39 km (21 nm) apart:
  Clarion is on a heading of about 115° from Franklin. Both are placed from their OpenStreetMap
  runways (Venango's shorter crosswind runway, 12/30, is left out).
- **Look:** USGS aerial photos (public domain), mixed hardwood forest with a few conifers,
  farmland, Franklin, Oil City and Clarion with about 24,000 OpenStreetMap buildings in an
  American style (asphalt-shingle roofs, sided and brick walls).
- **Weather:** the prevailing westerly, and the US VFR code 1200 on the transponder.
- **OpenStreetMap data:** baked from Geofabrik's Pennsylvania extract over 41.05–41.60° N,
  80.20–79.15° W (about 88 × 61 km).

**Swiss Alps (`alps`)**: real elevation around Interlaken, streamed as you fly.
- **What you see:** Lakes Thun and Brienz, the Lauterbrunnen valley, and Eiger, Mönch and
  Jungfrau on the skyline.
- **Home field:** the old Interlaken military airfield (LSMI, runway 06/24, elevation 571 m /
  1,873 ft). Taking off on 06 heads up the valley towards Lake Brienz.
- **Other airports:** Meiringen air base (LSMM, runway 10/28, 2,000 m, elevation 577 m / 1,893 ft),
  18 km away at the far end of Lake Brienz (fly up the lake to get there); Reichenbach (LSGR,
  03/21, an 898 m strip in the Kander valley south of Lake Thun); Bern-Belp (LSZB, 14/32,
  1,730 m, 40 km north-west down the Aare valley); and Saanen near Gstaad (LSGK, 08/26, 1,400 m,
  elevation 1,000 m, 50 km west over the mountains). All are placed from their OpenStreetMap
  runways. R puts you on the runway of whichever airport is nearest.
- **Elevation data:** the free [AWS Terrain Tiles](https://registry.opendata.aws/terrain-tiles/)
  dataset, about 13 m resolution near you and 52 m far away. Tiles are cached in
  `~/.local/share/godot/app_userdata/Flight Sim Starter/dem_cache`, so only the first visit to
  an area needs the internet. The first start takes a few seconds; the plane waits on the runway
  ("Loading Bernese Oberland terrain…"). The odd bad sample (a needle kilometres high) is
  filtered out as tiles load.
- **Level of detail:** terrain is a quadtree of chunks, from 11 m spacing under you to 170 m at
  30 km. Chunks are built on worker threads and refined when better data arrives.
- **Collision:** a heightmap patch follows the aircraft, and a solid slab sits under the airfield.
- **Land cover:** forests, meadows, farmland, towns, industrial areas, rivers, ponds, rock, scree
  and glaciers come from OpenStreetMap and are painted into the ground at any distance.
- **Aerial photos:** swisstopo's SWISSIMAGE is the ground texture, streamed around you (see
  below).
- **Scenery:** within 4 km, trees grow in the real forests (plus lone trees in meadows and
  gardens), and the real buildings stand where they are: about 309,000 of them from
  OpenStreetMap, from Bern's old town to the hay barns on the alpine pastures, each with its
  footprint, height and roof (gabled houses and farms, flat-roofed blocks and sheds), windows,
  and lights in some of them at dusk and night. Roads and railways are drawn as strips draped
  over the ground: motorways with edge lines, main roads with dashed centre lines, and railways
  with rails and sleepers. Bridges run straight between their ends; tunnels are left out.
- **OpenStreetMap data:** baked into `data/locations/alps/osm/` (16 MB) by `tools/osm_bake.py`,
  so the game needs no network for it. It covers 88 × 67 km, from Bern to Meiringen and from
  Saanen to the Jungfrau. Outside that, land cover falls back to a procedural guess. Map data ©
  OpenStreetMap contributors, available under the
  [Open Database License](https://www.openstreetmap.org/copyright).
- **Floating origin:** every 2 km the world shifts back under the aircraft, so you can fly
  anywhere in the region without 32-bit precision jitter. Altitude is never shifted, so `y` is
  always metres above sea level.

**Aerial photos** (`scripts/imagery.gd`): where a location has an imagery source, real photos
are the ground texture. Tiles stream from the web (Web Mercator, like a slippy map) and are
cached in `user://imagery_cache`, in three nested windows that follow you: about 3 km across at
1.6 m per pixel, 13 km at 6.6 m, and 55 km at 26 m. Each window is a wrap-around texture, so
as you fly only the new row of tiles is fetched. The terrain shader blends the finest window
that has a photo over the painted ground, with the painted detail still adding grain close up.
Where the service has no photo (outside its country), the painted ground shows instead, or a
location's `fallback` service fills in: the Virgin Islands use Sentinel-2 cloudless (EOX,
CC BY-NC-SA 4.0) for the British islands. The USGS tiles at the edge of its coverage are part
photo, part plain white (once drawn as a white band across the sea off Road Town): the white
is cut out and the fallback shows through.
**F2** turns the photos off and on (remembered). Sources: swisstopo SWISSIMAGE for the Alps
(© swisstopo, free to use), and the USGS National Map for the US Virgin Islands and Puerto
Rico (public domain). The credit shows on the map.

**Real buildings:** the bake fits each OpenStreetMap building footprint with the smallest
rectangle around it (kept to the real floor area), and takes its height from `height` or
`building:levels` (or a default for its kind) and its roof from `roof:shape` (gabled, or flat
for big and commercial buildings). Every building is an instance of one unit mesh, stretched
to its size in `shaders/building.gdshader`, so a whole town is one draw call. Each one sits on
the lowest corner of its footprint, with its walls going down into the slope.

**Adding a location:** make a folder `data/locations/<id>/` with a `location.json` (copy one of
the others; every key is described at the top of `scripts/locations.gd`), then bake the
OpenStreetMap data for the area into its `osm/` folder. Get the data from a
[Geofabrik](https://download.geofabrik.de/) extract (or, for a small area, the Overpass API):
```
curl -LO https://download.geofabrik.de/europe/switzerland-latest.osm.pbf
uv run --with osmium --with numpy --with pillow tools/osm_bake.py switzerland-latest.osm.pbf \
    --bbox 46.38,7.15,46.98,8.30 --out data/locations/alps/osm
curl -LO https://download.geofabrik.de/central-america-latest.osm.pbf
uv run --with osmium --with numpy --with pillow --with scipy tools/osm_bake.py central-america-latest.osm.pbf \
    --bbox 17.62,-65.62,18.80,-64.25 --zoom 13 --coast --no-rivers --min-peak 150 --flat-roofs \
    --out data/locations/usvi/osm
curl -LO https://download.geofabrik.de/north-america/us/pennsylvania-latest.osm.pbf
uv run --with osmium --with numpy --with pillow tools/osm_bake.py pennsylvania-latest.osm.pbf \
    --bbox 41.05,-80.20,41.60,-79.15 --min-peak 450 --out data/locations/pennsylvania/osm
```
`--coast` builds the land/sea mask from the coastline, for islands and coasts; `--flat-roofs`
gives buildings flat roofs unless OpenStreetMap says otherwise. The bake prints every runway it
finds (centre, true heading, length), which is what goes in `airports`. A seaplane base is an
airport with `"water"` as its tenth field: a lane in open water, with its "runway" heading,
length and width. For aerial photos, add an `imagery` entry with a tile URL. If you export the
game, add `data/*` to the export preset's non-resource files.

**Procedural valley (`scenes/main_procedural.tscn`)**: the offline 8 km world. Run it with
`godot --path . scenes/main_procedural.tscn`, or set it as the main scene. It is generated at
startup by `scripts/terrain.gd` + `shaders/terrain.gdshader`:
- **Landscape:** rolling hills, ridged snow-capped mountains, a meandering river in a flat valley,
  and a lake.
- **Ground surface:** per-pixel grass, dry patches, rock on steep slopes and snow on the peaks.
- **Farmland:** a patchwork of wheat, crops, pasture and ploughed fields with furrows and
  hedgerows.
- **Water:** animated water that reflects the sky.
- **Scenery:** about 30,000 conifers and broadleaf trees in forests (with some autumn colour),
  plus farmsteads and villages.
- **Airfield:** runway 18/36 with numbers, edge lines, aiming points and tyre marks, a taxiway,
  an apron, hangars, a clubhouse, a windsock and runway lights. The approaches are kept clear
  of terrain.

The aircraft model is generated entirely in code (`scripts/airframe.gd`):
- a lofted fuselage, NACA 2412 wings with taper and dihedral, and a swept fin
- ailerons, elevator, rudder and flaps that move with your inputs
- struts, faired gear with a steerable nosewheel, a twisted propeller with a blur disc
- nav lights and a flashing beacon
- a cockpit with a full-width panel and glareshield, all working:
  - six-pack: airspeed, attitude, altimeter, turn coordinator, heading, vertical speed
  - tachometer, a clock, and engine gauges (fuel left/right, oil temperature and pressure, EGT,
    suction)
  - a radio stack: audio panel; GPS with destination, distance, bearing, ground speed, ETE and
    MSA; COM/NAV; an autopilot head showing its mode, heading bug and altitude; and a mode C
    transponder
  - annunciator lights (AP, flaps, stall and others), flap position and trim indicators, and a
    wet compass on the glareshield: a drum-shaped case with a curved window, a card that lags
    a turn, overshoots and settles as a floating card does, and a deviation card under it
  - the round gauges mounted like real ones: raised bezels, glass that catches the light,
    adjustment knobs (altimeter pressure setting, heading set and bug, attitude caging, clock)
    and screws; tapered pointers with counterweights; an attitude indicator with a bank scale
    and sky pointer, an altimeter with a Kollsman window and 10,000 ft pointer, a heading
    indicator with 45° marks and an aeroplane symbol, and a turn coordinator's aeroplane
  - flying controls modelled on a Cessna's, all moving with your inputs: ram's-horn yokes on
    chrome shafts (moulded grips, push-to-talk and trim switch), rudder pedals with toe brakes
    for both seats (they tip forward when you brake), and the elevator trim wheel in the centre
    console with its position mark
  - a push-pull throttle with a friction lock, a ribbed red mixture knob, carb heat, the flap
    lever, the fuel selector on the floor (BOTH), switches, circuit breakers, and cabin trim,
    armrests and air vents in a tan cabin
  - instrument lighting and a cabin flood light at dusk and night

## Runway lights and time of day

Every airfield has lights (`scripts/airfield.gd`, `shaders/runway_light.gdshader`):
- white edge lights every 60 m and blue taxiway and apron edge lights
- threshold and end bars: green from the approach, red from on the runway
- a 4-light PAPI on the left at the touchdown zone: two white and two red on the 3° glide path,
  more white if you're high and more red if you're low
- 300 m of approach lights with a crossbar and sequenced flashers ("the rabbit") running in to
  the threshold

The lights stay visible as points from many kilometres away. They're dim in daylight; press L to
switch between **Day**, **Dusk** and **Night**. That sets the sun, sky, haze, and the cockpit
lighting.

Run it with `godot --path .` (or open `project.godot` in the editor and press F5).
On Hyprland the window tiles. Toggle floating if you want the 1600×900 window.

## Controls

| Action | Keyboard | Gamepad |
|---|---|---|
| Pitch | W / S (or ↑ ↓), stick-style: S = nose up | Left stick Y |
| Roll | A / D (or ← →) | Left stick X |
| Rudder / nosewheel | Q / E | Right stick X |
| Throttle | Shift / Ctrl (or = / -) | RT / LT |
| Elevator trim | `[` / `]` | D-pad ↑ ↓ |
| Flaps down / up (UP, 10°, 20°, 30°) | F / G | RB / LB |
| Brakes | B or Space | A |
| Camera (chase/cockpit) | C | Y (tap) |
| Look left / right | J / K, or drag with the right mouse button | Hold Y + right stick |
| Reset on nearest runway / air start | R / T | Back / Start |
| Cycle weather | V | — |
| Landing gear up / down (fast single, amphibian, twin, jet) | I | Left stick click |
| Next aircraft (trainer → fast single → amphibian → twin → jet) | Y | — |
| Aerial photos off / on | F2 | — |
| Day / dusk / night | L | — |
| Next location (Alps ↔ Virgin Islands) | O | — |
| Stick feel: Gentle / Normal / Sharp | X | Right stick click |
| Auto-rudder on / off (on at start) | U | — |
| Sound on / off | M | — |
| Back to the start menu (Esc there quits) | Esc | — |
| Map | Tab | B |
| Map zoom | Z steps out (then back to closest), mouse wheel in / out | Right stick pushed straight up / down, one step per push (map open) |
| Pick destination | N (or , . with the map open) | D-pad ← → (map open) |
| Autopilot on (hold heading and altitude) / off | P | X |
| Autopilot: fly to destination (NAV) → approach (APR) → heading hold | H (or P with the map open, for NAV) | X (map open) |
| Autothrottle on / off (then Shift / Ctrl set its speed ±5 kt) | F3 | — |
| Autoland on / off (off: the approach hands over at 100 ft); in NAV: approach and land now | F4 | — |
| Autopilot altitude ±100 ft | Page Up / Page Down | D-pad ↑ ↓ (autopilot on) |
| Autopilot heading ±5° | , / . | D-pad ← → (autopilot on) |

**First flight:** hold Shift to reach full throttle. Like a real single-engine prop plane, it
pulls left at high power and low speed (engine torque, P-factor and slipstream). **Auto-rudder**,
on by default, holds against that for you: it keeps the nose straight on the runway and the ball
centred in the air, so you only need the left stick. At about 55 kt, ease back on S to rotate,
then climb at 70–80 kt. Your own rudder (Q/E or the right stick) adds to the assist. On the
ground, the assist then holds whatever heading you steered to. Press U to fly with the rudder
fully manual. Without the assist, a full-power takeoff roll swings about 10° left with no wind
(18° in the default breeze from the left), unless you hold right rudder. For an easier start, press T to begin in the air, 600 m above the field.

**Weather:** V cycles Calm → Light breeze (default, 8 kt) → Gusty crosswind → Rough day. Watch the
windsock beside the runway. The HUD shows the wind, and IAS differs from ground speed (GS) by
the headwind.

**Stick feel:** thumbsticks have much less travel than a real yoke, so they're softened.
- **Response curve:** a curve makes small movements gentle.
- **Smoothing:** the control surfaces follow the stick smoothly.
- **Authority:** full stick gives a share of full elevator and aileron travel.

Click the right stick (or press X) to cycle the presets. The HUD shows the current one.

| Preset | Curve (expo) | Surface speed | Authority |
|---|---|---|---|
| Gentle | 0.85 | slowest | 70% |
| Normal (default) | 0.75 | medium | 85% |
| Sharp | 0.5 | fastest | 100% |

You can fine-tune `stick_expo`, `control_rate`, `pitch_authority` and `roll_authority` on the
Aircraft node. To check a controller, run
`godot --headless --path . -s res://tools/joypad_test.gd`.
All bindings are in `scripts/controls.gd`. For a HOTAS with an absolute throttle
lever, set `throttle_axis` on the Aircraft node to the lever's axis index.

## Autopilot

A basic two-axis autopilot like the ones in GPS-equipped light aircraft (`scripts/autopilot.gd`).
It flies the elevator and ailerons, and centres the ball with a little rudder. **The throttle stays
yours,** unless you turn on the autothrottle.
- **Engaging:** press P (or X) once you're above 100 ft. It holds your current heading and your
  current altitude, rounded to 100 ft, whether or not you've picked a destination.
- **Flying to a destination:** pick one with N (or the map), then press H, or press P/X while the
  map is open. Press H again to go back to holding the current heading. Picking a destination
  doesn't change the mode, except that in NAV the autopilot turns towards the new one.
- **HDG:** holds the heading bug, turning at up to 25° of bank. , and . (d-pad ← →) move the bug
  5° per press, or repeatedly while held.
- **NAV:** flies straight to the destination airport, correcting for wind. Turning the heading
  bug drops back to HDG. N (or the d-pad with the map open) cycles destinations, nearest first, skipping the airport you're already at.
  With autoland on (the default) it starts the approach by itself 12 km out, and lands. With
  autoland off, about 2.5 km out it switches to CIRCLE, a left-hand orbit 900 m around the
  field, until you take over to land (or press H or F4 for the approach).
- **APR (approach):** press H again (or F4) while in NAV, or let NAV start it on arrival. The autopilot flies a straight-in approach to
  the destination's runway end that faces the wind (or the other end, if high ground makes the
  into-wind one steep and the tailwind is under 10 kt), and to a seaplane base's water lane on
  the amphibian:
  - It plans a glidepath of 3° from up to 7 km out, shortening the final where a valley bends,
    and steepening it (up to 7°) only if the ground under it needs that.
  - Already lined up for either end (within 1 km and 30° of its extended centreline, 1.5–20 km
    out, with no more than 10 kt of tailwind), it lands on that end straight in, whatever the
    distance, as long as it can get down from there on a path of 7° or less. Too high for that,
    it says how high and goes round.
  - If you're already out on the approach side, it turns straight onto the extended centreline.
    Otherwise it flies to the field first, along the lowest way it can find (lakes and valleys
    rather than over ridges), then outbound along the approach, and turns back in towards the
    lower ground. If it's too low to set off over the terrain, it climbs first:
    - Low down (under 400 ft over the ground, as just after taking off), it doesn't circle.
      It climbs out at up to about 1,200 ft/min on the nearest heading whose ground over the
      next 3 km stays clear of a steady climb (straight ahead if that's clear, otherwise the
      smallest turn that is), and holds that heading until there's room to circle.
    - Otherwise it climbs in circles: around a fixed point, so the circle doesn't drift
      towards the valley side, and the way it's already turning (or, if it's flying
      straight, towards the lower ground).
  - It flies the outbound leg off to one side of the centreline, by the width of the turn back
    inbound, so that turn rolls out on the centreline instead of swinging a turn's width past
    it. It moves over only as far as the ground on that side allows without flying the leg any
    higher: in a narrow valley, not at all. For the turn it slows to the final approach speed,
    with flaps 20°, and banks up to 30° (25° elsewhere).
  - Before the turn back inbound it climbs high enough for the ground where that turn will go,
    from the outbound leg to 900 m past the centreline (towards the lower ground, the way it
    turns), not only the ground under the centreline.
  - Planned from far away, the terrain near the field may not have loaded yet, so it plans the
    approach again within 15 km. The HUD says so if that changes the glidepath.
  - It never goes below 500 ft over the ground of the next 2 km until it's on the glidepath,
    and holds altitude until the glidepath comes down to meet it.
  - It lowers flaps 10° lining up, 20° on the glidepath and full on short final, and the gear on
    the glidepath (or raises the amphibian's wheels for the water). It **turns the autothrottle
    on** when the approach starts (unless you fly with a throttle lever) and slows to the
    approach speeds itself: without it the plane reaches 100 ft too fast and too high to land.
  - If it turns onto the final approach above the glidepath (common in the mountains, where it
    holds a terrain margin on the way in), it comes down faster to catch it, at up to about
    1,300 ft/min, without letting the speed pass the top of the flap range.
  - **At 100 ft, autoland** (F4 turns it off and on; on by default) checks that the approach
    is stabilised: within half the runway width plus 10 m of the centreline, within 50 ft of
    the glidepath, and between 6 kt slow and 15 kt fast on the final approach speed. Then it lands:
    - **Flare:** from about 4–10 ft above the runway (higher the faster it's sinking) it eases
      the sink rate down in proportion to the height, aiming to touch down at about 70 ft/min,
      and closes the throttle. The rudder lines the nose up with the runway (out of any crab)
      and the ailerons hold the track, so a crosswind gets a wing down into it.
    - **Touchdown:** the HUD reports the speed, the sink rate and where it landed.
    - **Rollout:** it lowers the nose, steers back to the centreline with the rudder and nose
      wheel, and brakes harder while it's fast (on the water, the stick stays back and the
      floats slow it). Below 8 kt it hands over: "Your airplane".
    - If it bounces, it flares again. Push the stick past half travel to take over at any time.
  - **With autoland off, or an approach that isn't stabilised,** it hands over at 100 ft, and
    the notice says why. The autopilot and autothrottle disconnect, and you pull the power and
    flare.

  The mode shows as APR (positioning), APR OUTB, LOC (on the centreline), GS (on the
  glidepath), then LAND, FLARE and ROLLOUT, with the runway, on the HUD. The autopilot head
  shows LND, FLR and RLL. The PAPI lights agree with it. In the flare and rollout autoland
  has the throttle, so the throttle keys do nothing. With a throttle lever, it tells you to close it.
- **Autothrottle (F3):** holds a target speed with the throttle, with or without the autopilot.
  It starts at your current speed rounded to 5 kt; Shift and Ctrl then move the target 5 kt at a
  time instead of the throttle. In a climb the autopilot gives up climb rate rather than let the
  speed sag. It disconnects on the ground and at the approach handover.
- **ALT:** Page Up/Down (d-pad ↑ ↓) changes the target altitude by 100 ft. It climbs or descends
  at up to 700 ft/min. In a climb it gives up climb rate to keep at least about 65 kt, so add
  power for a faster climb.
- **In the cockpit:** the autopilot head in the radio stack shows the mode, the heading bug or
  destination, and the target altitude. The GPS above it shows where you're going.
- **Disconnecting:** press P again (with the map closed), push the stick past half travel, touch the ground, or reset.
- **Terrain:** NAV flies a straight line and doesn't steer around mountains. The HUD and map show
  the route's **MSA**: the highest ground on the line ahead plus 1,000 ft. For Interlaken to
  Meiringen that's 6,300 ft. A **TERRAIN · PULL UP** warning flashes when the path over the next 25 s
  comes within 60 m of the ground. It stays quiet near airports and with flaps down.

Test flight: from an air start (T) with 75% power, NAV to Meiringen at 6,500 ft climbed at 66–68 kt
and 400–700 fpm. It held altitude within 5 ft and began circling Meiringen 7½ minutes later.

Approach test flights (autothrottle on, light breeze), all handing over at 100 ft:
- **Trainer, Interlaken to Meiringen runway 28:** it went up Lake Brienz at 2,800 ft, outbound
  past Meiringen, turned in, and finished 2 m off the centreline at 58 kt with full flaps.
- **Fast single into St. Thomas runway 10:** gear down on the glidepath, 82 kt, 15 m off the
  centreline.
- **Amphibian into Charlotte Amalie harbour:** wheels up, within 2 m of the glidepath all the
  way down, 6 m off the lane centreline.

Autoland test flights (headless, at `--fixed-fps 120`). Touchdown is measured from the aiming
point, 20% of the way down the runway. Started 6–7 km out on the centreline:

| Flight | Touchdown | Stopped (8 kt) |
|---|---|---|
| Trainer, Meiringen 28, gusty crosswind | 49 kt, 186 ft/min, 4 m left, 34 m past | 178 m past, 1 m off |
| Fast single, Meiringen 28, rough day (25 kt) | 74 kt, 102 ft/min, 17 m left, 81 m past | 391 m past, 3 m off |
| Fast single, St. Thomas 10 | 69 kt, 125 ft/min, 3 m left, 59 m past | 362 m past, on the centreline |
| Fast single, Culebra 31 (787 m) | 70 kt, 93 ft/min, 4 m left, 97 m past | 457 m past, 173 m to spare |
| Amphibian, Charlotte Amalie harbour | 53 kt, 102 ft/min, 1 m left, 36 m past | 420 m past, 9 m off the lane centre |

And flown as a player would, from the air start: N for the destination, then H, H, without
touching the autothrottle (approach mode turns it on):

| Flight | Turn back inbound: past the centreline | Touchdown | Stopped (8 kt) |
|---|---|---|---|
| Trainer, Interlaken to Meiringen 28 | 360 m (was 510 m) | 49 kt, 118 ft/min, 6 m left, 52 m past | 215 m past |
| Fast single, Interlaken to Meiringen 28 | 810 m (was 1,240 m: no room for an offset) | 64 kt, 133 ft/min, 4 m left, 80 m past | 366 m past |
| Trainer, Interlaken to Reichenbach 03 (4.1° glidepath) | 350 m (was 500 m) | 48 kt, 141 ft/min, on the centreline, 27 m past | 192 m past |
| Fast single, Interlaken to Reichenbach 03 | 620 m (was 960 m) | 69 kt, 99 ft/min, 2 m right, 96 m past | 434 m past, 284 m to spare |
| Amphibian, St. Thomas to Charlotte Amalie harbour | none: rolled out on the centreline from a 420 m offset | 50 kt, 170 ft/min, 1 m left, 15 m past | 408 m past |
| Fast single, St. Thomas to Beef Island 07 | (turned straight in) | 68 kt, 100 ft/min, 4 m left, 64 m past | 364 m past |
| Amphibian, St. Thomas to Beef Island 07 (40 km) | (turned straight in) | 53 kt, 103 ft/min, 3 m left, 17 m past | 200 m past |
| Trainer, St. Thomas to Beef Island 07 | (turned straight in) | 49 kt, 101 ft/min, 6 m left, 17 m past | 172 m past |
| Trainer, Franklin (KFKL) to Clarion 24, 45° crosswind | overhead, then outbound and back | 48 kt, 118 ft/min, 6 m left, 1 m past | 145 m past, on the centreline |
| Fast single, Clarion (KAXQ) to Franklin 21 | overhead, then outbound and back | 68 kt, 111 ft/min, 7 m left, 79 m past | 400 m past, on the centreline |

Getting there took four fixes to the approach itself:
- **Autothrottle:** without it, every approach reached 100 ft too fast or too high to land.
- **Turn back inbound:** it turned towards the higher ground, the opposite of the side the plan
  chose. The Reichenbach approach flew into the valley side there, 9 km out.
- **Terrain far away:** planned 40 km out, before the terrain near Beef Island had loaded, the
  glidepath ran into a hill. The plan is now checked again within 15 km.
- **Catching the glidepath from above:** in the mountains it turns onto the final approach high,
  and at the old descent limit (about 750 ft/min) it was still 100 ft high at minimums. Once lined
  up, it now comes down at up to about 1,300 ft/min, with full flap.

Taking off from Culebra, which sits in a bowl of 100–170 m hills, and engaging the approach to
St. Thomas at 200 ft: it used to turn at once, at 25° of bank, and fly into the hills. It now
climbs out over the water first. Started 200 ft over the runway on its heading, then N, H, H:

| Flight | Touchdown at St. Thomas 10 |
|---|---|
| Fast single, off runway 31 (towards the hills) | 69 kt, 80 ft/min, 5 m left, 66 m past |
| Fast single, off runway 13 | 69 kt, 61 ft/min, 3 m left, 67 m past |
| Trainer, off runway 31 | 50 kt, 93 ft/min, 5 m left, 15 m past |
| Trainer, off runway 13 | 47 kt, 147 ft/min, 4 m left, 4 m short |
| Amphibian, off runway 31 | 53 kt, 126 ft/min, 2 m left, 7 m past |

Lined up 3 nm out and engaging the approach, it used to fly overhead and round the whole circuit:
inside 5.6 km it didn't count as already on the approach, and lined up for runway 28 it went
round to land into the wind on 10. It now lands straight in (light easterly, 8 kt):

| Flight, 3 nm out | Touchdown |
|---|---|
| Fast single, runway 28 at 1,800 ft (tailwind) | 73 kt, 80 ft/min, 3 m right, 129 m past |
| Fast single, runway 10 at 1,800 ft | 69 kt, 112 ft/min, 2 m right, 71 m past |
| Fast single, runway 10 at 1,000 ft | 69 kt, 91 ft/min, 2 m left, 57 m past |
| Fast single, runway 28 at 500 ft (under the glidepath) | 71 kt, 112 ft/min, 1 m left, 123 m past |
| Trainer, runway 28 at 1,800 ft | 50 kt, 120 ft/min, 2 m right, 58 m past |
| Fast single, runway 28 at 3,500 ft | 1,300 ft too high: goes round, lands on 10 |

## Map

Tab (or B on the gamepad) opens a north-up moving map centred on the aircraft (`scripts/map.gd`).
- **Background:** shaded relief coloured by elevation and OpenStreetMap land cover, rendered on a
  worker thread from the same elevation data as the terrain. It's 60 km across at 50 m per pixel,
  plus 12 m per pixel close to the aircraft for the two closest zooms.
- **On top:** roads (motorways orange, main roads yellow, minor roads white at close zoom),
  railways, town and lake names, peaks with their heights, both airports with their runways, your
  track, and a dashed line to the destination.
- **Header:** distance and bearing to the destination, the route MSA, and the autopilot mode.
- **Zoom:** 5, 10, 20 or 40 km across.

## Sound

All sound is synthesised at startup by `scripts/sound.gd`, so there are no audio files:
- **Engine:** a 4-cylinder firing pattern plus the 2-blade propeller buzz. The pitch follows the
  real RPM (about 22 Hz at idle, 80 Hz at 2,400 rpm), and the volume rises with power.
- **Wind:** a rush that grows with airspeed.
- **Stall horn:** the reedy Cessna stall horn, from about 5° before the stall.
- **Ground:** tyre rumble on the ground and a screech on touchdown.
- **Flaps and buffet:** flap-motor whine while the flaps travel, and a low rumble in the stall
  buffet.

In the cockpit view a low-pass filter muffles everything, as through the cabin walls. A limiter
on the "Aircraft" audio bus stops loud moments from clipping. Change `master_volume_db` in
`sound.gd` to make it louder or quieter overall.

## Layout

```
scenes/menu.tscn        start menu (scripts/menu.gd): aircraft, location, airport, start
scenes/main.tscn        real-world locations: sky/fog, sun, streamed terrain, aircraft, camera, HUD
scenes/main_procedural.tscn  the same, with the procedural valley
scenes/aircraft.tscn    RigidBody3D, collision boxes, cockpit camera marker
scripts/aircraft.gd     flight model + landing gear  ← the interesting part
scripts/fleet.gd        autoload: the aircraft types (trainer, fast single, amphibian), Y to switch
scripts/airframe.gd     procedural 3D model, moving surfaces, cockpit (@tool: shows in editor)
scripts/instruments.gd  panel instruments (six-pack, engine, radios, GPS, autopilot) drawn in 2D,
                        shown on the panel via SubViewports
shaders/fuselage.gdshader  paint stripe + window cut-outs
scripts/real_terrain.gd streamed real-world terrain: quadtree LOD, collision, scenery, roads,
                        airports, map rendering, floating origin
scripts/dem.gd          elevation tile download, disk cache and thread-safe sampling
scripts/land_cover.gd   loads the baked OpenStreetMap land cover, roads, buildings and labels
scripts/imagery.gd      aerial photo tiles: download, disk cache, wrap-around texture windows
scripts/buildings.gd    real buildings: the unit mesh, materials, and one MultiMesh per cell
shaders/building.gdshader  stretches each building to its footprint, height and roof; windows
scripts/locations.gd    autoload: the list of locations, the current one, O to switch
data/locations/<id>/    location.json, plus osm/: baked land cover (one byte per pixel), roads
                        and railways, buildings, map labels, and (by the sea) distance to the shore
tools/osm_bake.py       bakes a location's osm/ folder from an OpenStreetMap extract
scripts/autopilot.gd    heading / navigation / approach / altitude autopilot, autoland, autothrottle
scripts/wake.gd         the amphibian's wake, bow spray and touchdown splash on the water
scripts/map.gd          pop-up moving map
scripts/terrain.gd      procedural world: heightmap, collision, water, forests, farms, villages
scripts/airfield.gd     runway, markings, lights, taxiway, apron, hangars, windsock (both worlds)
shaders/runway_light.gdshader  runway, PAPI, approach and taxiway lights as glowing points
scripts/time_of_day.gd  day / dusk / night: sun, sky, haze and the lights
scripts/scenery.gd      tree, house and noise-texture builders (shared)
shaders/terrain.gdshader   procedural ground: grass, fields, towns, rivers, rock, glaciers, snow
shaders/road.gdshader      roads and railways, with markings
shaders/water.gdshader     rivers and lakes
shaders/ocean.gdshader     the sea: depth-tinted shallows, foam, swell
scripts/coast_scenery.gd   sailboats, catamarans, and beach landmarks (the beach bar)
shaders/boat.gdshader      boats rolling, pitching and heaving on the swell
scripts/camera_rig.gd   chase/cockpit camera with look-around (reads interpolated transform)
scripts/hud.gd          text HUD, stall and terrain warnings, autopilot status
scripts/windsock.gd     runway windsock driven by the wind and gusts
scripts/sound.gd        synthesised engine, wind, stall horn, tyre and flap sounds
scripts/controls.gd     autoload, builds the input map
```

## How the flight model works

`aircraft.gd` runs a coefficient build-up model every physics tick (120 Hz):

- **Atmosphere:** ISA air density with altitude. Aerodynamics use the velocity *through the air*:
  ground velocity minus a steady wind (weaker near the ground, following a log profile) minus
  turbulence. Turbulence is a "frozen" 3D noise field the plane flies through, plus random roll
  and pitch bumps. IAS is computed from true airspeed and density.
- **Lift:** `CL = cl_0 + cl_alpha·α` up to the stall (15°, a little less with flaps), then blends
  toward a flat plate. Flaps add CL and drag, and pitch the nose up slightly ("balloon").
- **Drag:** `CD = cd_0 + k·CL²`, plus extra drag once the wing stalls and from sideslip.
- **Ground effect:** within about a wingspan of the ground, induced drag drops and lift rises
  slightly, so the plane floats in the flare.
- **Engine and propeller:** 160 hp, with power falling with density. Thrust blends static thrust
  at low speed into power-limited `η·P/V`. A fixed-pitch prop's RPM rises with throttle and airspeed.
- **Left-turning tendencies:** engine torque rolls the plane left, and P-factor plus slipstream
  swirl yaw it left, growing with power and angle of attack. They're rigged to cancel at cruise
  (`rigged_speed`, `rigged_throttle`), so you need right rudder on takeoff and in the climb, and
  almost none in cruise. `left_turning` scales all of it (0 = off).
- **Propwash:** slipstream over the tail keeps the rudder and elevator effective at low speed with
  power on.
- **Stalls and spins:** buffet (camera shake) starts about 2° before the break. Past the stall,
  one wing drops first, depending on sideslip, yaw rate and some luck. Ailerons lose authority,
  and roll damping collapses. Holding full back stick with rudder can enter a spin. Recover with
  power idle, opposite rudder and stick forward. `wing_drop` sets how vicious this is.
- **Moments:** pitch, roll and yaw stability and damping derivatives (`cm_alpha`, `cl_p`,
  `cn_beta`…) plus control-surface derivatives. Values are roughly based on
  published Cessna 172 data. Each one is an `@export`, so you can tune them live in the Inspector.
- **Gear:** raycast wheels, each a spring and damper, with lateral grip, rolling friction,
  brakes on the mains and nosewheel steering linked to the rudder.
- **Floats** (the amphibian): points along each keel with buoyancy, heave damping, planing lift
  that grows with speed, water drag with a hump before the floats get on the step, strong
  sideways grip, and water rudders for taxiing.

Godot's built-in linear damping is disabled. It would otherwise act as a large invisible drag force.

Approximate results from scripted test flights (light breeze): liftoff at about 65 kt IAS after
about 300 m with 10–20% right rudder, climb at about 850 fpm at 80 kt, and a power-on stall with full
back stick that drops a wing and recovers in about 4 s with normal inputs. A spin stops within
about a second of opposite rudder and forward stick.

## Suggested next steps

1. **Engine management:** make the mixture, carb heat and magneto controls work, and let the
   fuel gauges' burn affect weight and balance.
2. **Night scenery:** windows light up at night already; add street lights along the roads and
   lit runways at the small fields.
3. **Your own aircraft model:** import a glTF in place of the `Airframe` node. Keep the
   control-surface pivots, or call your own animation from `update_visuals()`.
4. **Higher fidelity:** bind JSBSim through GDExtension and use Godot only for rendering and input.
5. **Sharper photos for the British Virgin Islands:** the Sentinel-2 fallback is 10 m per
   pixel; an openly licensed sub-metre source would match the US islands.
