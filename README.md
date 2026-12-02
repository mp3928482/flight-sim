# Flight Sim Starter (Godot 4.7)

A small but real flight sim: two 6-DOF light aircraft (a Cessna 172-class trainer and a
Bonanza-class fast single) with engine and propeller models, wind and turbulence, raycast landing gear, streamed real-world terrain with
OpenStreetMap land cover in two locations (the Swiss Alps and the Virgin Islands), lit airports,
day/dusk/night, an autopilot, a moving map, a detailed working cockpit, a chase camera, and a HUD.

## Start menu

The game opens on a start menu: pick the **aircraft**, the **location**, the **airport**
there (with its runway, length and elevation), and whether to start **on the runway** or
**in the air** 600 m up, then **Fly**. It works with the mouse, the keyboard (arrow keys,
Enter) or a gamepad (d-pad, A), and remembers your last choice. In flight, **Esc** comes
back to the menu; Esc on the menu quits. (O and Y still switch location or aircraft
straight from the cockpit.)

## Aircraft

Press **Y** to switch aircraft (the flight restarts; your choice is remembered, and
`godot --path . -- --aircraft=fast` picks one for a single run). Both are defined in
`scripts/fleet.gd` as overrides of the flight model and the 3D model.

| | Trainer | Fast single |
|---|---|---|
| Layout | high wing with struts, fixed gear in fairings | low wing with dihedral, retractable gear, long nose |
| Engine | 160 hp, fixed-pitch 2-blade prop | 300 hp, constant-speed 3-blade prop (2,700 rpm takeoff, 2,500 cruise) |
| Weight | 1,000 kg | 1,550 kg |
| Cruise (75% power, low level) | about 110 kt | about 160 kt, 180 kt flat out |
| Climb | about 700 fpm at 75 kt | about 1,200 fpm at 120 kt |
| Stall (clean / full flap) | 44 / 33 kt | 62 / 52 kt |

**Flying the fast single:** rotate at about 70 kt and raise the gear (**I**, or the left stick
click) once you're climbing away. It takes 6 seconds to come up and adds a lot of drag while
it's down. Bring it down again before landing: pull the power back low down, or put the flaps
past 10°, with the gear still up and the horn sounds and "GEAR UP" flashes. The gear won't
retract on the ground. Land with it up and you'll slide in on your belly. The HUD shows GEAR
UP / moving / DOWN, the annunciator panel shows a green GEAR DN light, and the gear handle on
the panel (left of the throttle) moves with it. The airspeed dial is marked for each aircraft.

## Worlds

**Real-world locations (`scenes/main.tscn`)**: press **O** to switch between them. The game
remembers the last one you flew (in `user://settings.cfg`); `godot --path . -- --location=usvi`
picks one for a single run. Each location is a folder in `data/locations/` with a
`location.json` (airports, lakes, sea, prevailing wind, look) and its own OpenStreetMap bake.

**Virgin Islands (`usvi`)**: St. Thomas, St. John, the British Virgin Islands and St. Croix.
- **Home field:** Cyril E. King, St. Thomas (TIST, runway 10/28, 2,134 m, elevation 7 m). The
  runway runs along the shore, with Charlotte Amalie on the hills to the east.
- **Other airports:** Beef Island, Tortola (TUPJ, 07/25, 45 km east), Virgin Gorda (TUPW, 03/21,
  a short 930 m strip), and St. Croix (TISX, 10/28, 3,044 m, 70 km south across open water).
  All four are placed from their OpenStreetMap runways.
- **The sea:** an ocean surface at sea level, turquoise over the sandy shallows and dark blue
  offshore (shaded from the water depth behind it), with foam at the shore. The coastline comes
  from OpenStreetMap; the elevation tiles are flat at 0 m over most of this sea, so the sea floor
  is made up from distance to the shore. Touch the water and you've ditched: R or T to go again.
- **Look:** dry scrub forest on the hills, sunburnt grass, sandy beaches, coconut palms along
  the shore and in town (curved, ringed trunks, feathery fronds, coconuts), and pastel houses
  with red and white roofs.
- **Boats:** sloops and charter catamarans moored in the sheltered bays with their bows into
  the trade wind, and yachts sailing offshore on a reach, heeled to leeward. They all rock on
  the swell.
- **The Soggy Dollar Bar** on White Bay, Jost Van Dyke: the beach bar with its sign, umbrellas
  and loungers on the sand, palms, and a crowd of boats anchored off the beach (you're meant
  to swim ashore). It's labelled on the map. Landmarks like this are listed in
  `location.json` and built in full detail as soon as you're nearby.
- **Weather:** the easterly trade wind (the weather presets turn about it, so "Light breeze" is
  straight down runway 10), and the transponder shows the US VFR code 1200.

**Swiss Alps (`alps`)**: real elevation around Interlaken, streamed as you fly.
- **What you see:** Lakes Thun and Brienz, the Lauterbrunnen valley, and Eiger, Mönch and
  Jungfrau on the skyline.
- **Home field:** the old Interlaken military airfield (LSMI, runway 06/24, elevation 571 m /
  1,873 ft). Taking off on 06 heads up the valley towards Lake Brienz.
- **Second airport:** Meiringen air base (LSMM, runway 10/28, 2,000 m, elevation 577 m / 1,893 ft),
  18 km away at the far end of Lake Brienz, placed from its OpenStreetMap runway. Fly up the lake
  to get there. R puts you on the runway of whichever airport is nearer.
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
- **Scenery:** within 4 km, trees grow in the real forests (plus lone trees in meadows and
  gardens), houses line the real streets of each town, sheds sit on industrial land, and each
  farmyard gets a farmhouse and barn. Roads and railways are drawn as strips draped over the
  ground: motorways with edge lines, main roads with dashed centre lines, and railways with
  rails and sleepers. Bridges run straight between their ends; tunnels are left out.
- **OpenStreetMap data:** baked into `data/locations/alps/osm/` (3.5 MB) by `tools/osm_bake.py`, so the game
  needs no network for it. It covers 56 × 38 km from Thun to Meiringen and the Jungfrau.
  Outside that, land cover falls back to a procedural guess. Map data © OpenStreetMap
  contributors, available under the [Open Database License](https://www.openstreetmap.org/copyright).
- **Floating origin:** every 2 km the world shifts back under the aircraft, so you can fly
  anywhere in the region without 32-bit precision jitter. Altitude is never shifted, so `y` is
  always metres above sea level.

**Adding a location:** make a folder `data/locations/<id>/` with a `location.json` (copy one of
the others; every key is described at the top of `scripts/locations.gd`), then bake the
OpenStreetMap data for the area into its `osm/` folder. Get the data from a
[Geofabrik](https://download.geofabrik.de/) extract, or for a small area straight from the
Overpass API (that's how the Virgin Islands were fetched):
```
curl -LO https://download.geofabrik.de/europe/switzerland-latest.osm.pbf
uv run --with osmium --with numpy --with pillow tools/osm_bake.py switzerland-latest.osm.pbf \
    --bbox 46.50,7.55,46.84,8.28 --out data/locations/alps/osm
uv run --with osmium --with numpy --with pillow --with scipy tools/osm_bake.py usvi.osm \
    --bbox 17.62,-65.15,18.52,-64.25 --zoom 13 --coast --no-rivers --min-peak 150 \
    --out data/locations/usvi/osm
```
`--coast` builds the land/sea mask from the coastline, for islands and coasts. The bake prints
every runway it finds (centre, true heading, length), which is what goes in `airports`. If you
export the game, add `data/*` to the export preset's non-resource files.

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
    wet compass on the glareshield
  - a throttle knob and flap lever that move with your inputs, switches, circuit breakers, yokes
    that follow the stick, and cabin trim, armrests and air vents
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
| Landing gear up / down (fast single) | I | Left stick click |
| Next aircraft (trainer ↔ fast single) | Y | — |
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
| Autopilot: fly to destination / back to heading hold | H, or P with the map open | X (map open) |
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
yours.**
- **Engaging:** press P (or X) once you're above 100 ft. It holds your current heading and your
  current altitude, rounded to 100 ft, whether or not you've picked a destination.
- **Flying to a destination:** pick one with N (or the map), then press H, or press P/X while the
  map is open. Press H again to go back to holding the current heading. Picking a destination
  doesn't change the mode, except that in NAV the autopilot turns towards the new one.
- **HDG:** holds the heading bug, turning at up to 25° of bank. , and . (d-pad ← →) move the bug
  5° per press, or repeatedly while held.
- **NAV:** flies straight to the destination airport, correcting for wind. Turning the heading
  bug drops back to HDG. N (or the d-pad with the map open) cycles destinations, nearest first, skipping the airport you're already at.
  About 2.5 km out it switches to CIRCLE, a left-hand orbit 900 m around the field, until you take
  over to land.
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
scripts/fleet.gd        autoload: the aircraft types (trainer, fast single), Y to switch
scripts/airframe.gd     procedural 3D model, moving surfaces, cockpit (@tool: shows in editor)
scripts/instruments.gd  panel instruments (six-pack, engine, radios, GPS, autopilot) drawn in 2D,
                        shown on the panel via SubViewports
shaders/fuselage.gdshader  paint stripe + window cut-outs
scripts/real_terrain.gd streamed real-world terrain: quadtree LOD, collision, scenery, roads,
                        airports, map rendering, floating origin
scripts/dem.gd          elevation tile download, disk cache and thread-safe sampling
scripts/land_cover.gd   loads the baked OpenStreetMap land cover, roads and labels
scripts/locations.gd    autoload: the list of locations, the current one, O to switch
data/locations/<id>/    location.json, plus osm/: baked land cover (one byte per pixel), roads
                        and railways, map labels, and (by the sea) distance to the shore
tools/osm_bake.py       bakes a location's osm/ folder from an OpenStreetMap extract
scripts/autopilot.gd    heading / navigation / altitude hold autopilot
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
- **Gear:** three raycast wheels, each a spring and damper, with lateral grip, rolling friction,
  brakes on the mains and nosewheel steering linked to the rudder.

Godot's built-in linear damping is disabled. It would otherwise act as a large invisible drag force.

Approximate results from scripted test flights (light breeze): liftoff at about 65 kt IAS after
about 300 m with 10–20% right rudder, climb at about 850 fpm at 80 kt, and a power-on stall with full
back stick that drops a wing and recovers in about 4 s with normal inputs. A spin stops within
about a second of opposite rudder and forward stick.

## Suggested next steps

1. **Aerial imagery:** use swisstopo SWISSIMAGE (free) as the ground texture near the aircraft.
2. **Real buildings:** place OpenStreetMap building footprints, with their heights, instead of
   scattered houses.
3. **Approach mode:** let the autopilot fly a final approach to the runway into wind, and add an
   autothrottle.
4. **More airfields:** Bern-Belp, Saanen and Reichenbach are one line each in the Alps'
   `location.json` (widen the OSM bake area for the first two); Anegada, Culebra and Vieques
   would extend the Virgin Islands the same way.
5. **Seaplanes:** floats, and water landings at the Charlotte Amalie and Christiansted
   seaplane bases.
6. **Engine management:** make the mixture, carb heat and magneto controls work, and let the
   fuel gauges' burn affect weight and balance.
7. **Night scenery:** lit windows in towns and street lights along roads.
8. **Your own aircraft model:** import a glTF in place of the `Airframe` node. Keep the
   control-surface pivots, or call your own animation from `update_visuals()`.
9. **Higher fidelity:** bind JSBSim through GDExtension and use Godot only for rendering and input.
