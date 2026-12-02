# Flight Sim Starter (Godot 4.7)

A small but real flight sim: a 6-DOF light aircraft (Cessna 172 class) with an engine and
propeller model, wind and turbulence, raycast landing gear, streamed real-world terrain of the
Swiss Alps, chase and cockpit cameras, and a HUD.

## Worlds

**Swiss Alps (default, `scenes/main.tscn`)**: real elevation around Interlaken, streamed as you fly.
- **What you see:** Lakes Thun and Brienz, the Lauterbrunnen valley, and Eiger, Mönch and
  Jungfrau on the skyline.
- **Home field:** the old Interlaken military airfield (LSMI, runway 06/24, elevation 571 m /
  1,873 ft). Taking off on 06 heads up the valley towards Lake Brienz.
- **Elevation data:** the free [AWS Terrain Tiles](https://registry.opendata.aws/terrain-tiles/)
  dataset, about 13 m resolution near you and 52 m far away. Tiles are cached in
  `~/.local/share/godot/app_userdata/Flight Sim Starter/dem_cache`, so only the first visit to
  an area needs the internet. The first start takes a few seconds; the plane waits on the runway
  ("Loading Swiss Alps terrain…").
- **Level of detail:** terrain is a quadtree of chunks, from 11 m spacing under you to 170 m at
  30 km. Chunks are built on worker threads and refined when better data arrives.
- **Collision:** a heightmap patch follows the aircraft, and a solid slab sits under the airfield.
- **Scenery:** trees, farmsteads and villages are scattered within 4 km, on slopes, valley floors
  and flat ground. Further out, forests are painted into the ground.
- **Floating origin:** every 2 km the world shifts back under the aircraft, so you can fly
  anywhere in the region without 32-bit precision jitter. Altitude is never shifted, so `y` is
  always metres above sea level.
- **Somewhere else:** to fly from another place, change `origin_lat`/`origin_lon`,
  `field_elevation`, `runway_heading` and `lakes` on the Terrain node (`scripts/real_terrain.gd`).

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
  an apron, hangars, a clubhouse and a windsock. The approaches are kept clear of terrain.

The aircraft model is generated entirely in code (`scripts/airframe.gd`):
- a lofted fuselage, NACA 2412 wings with taper and dihedral, and a swept fin
- ailerons, elevator, rudder and flaps that move with your inputs
- struts, faired gear with a steerable nosewheel, a twisted propeller with a blur disc
- nav lights and a flashing beacon
- a cockpit with a working six-pack (airspeed, attitude, altimeter, turn coordinator,
  heading, vertical speed), a tachometer, and yokes that follow the stick

Run it with `godot --path .` (or open `project.godot` in the editor and press F5).
On Hyprland the window tiles. Toggle floating if you want the 1600×900 window.

## Controls

| Action | Keyboard | Gamepad |
|---|---|---|
| Pitch | W / S (or ↑ ↓), stick-style: S = nose up | Left stick Y |
| Roll | A / D (or ← →) | Left stick X |
| Rudder / nosewheel | Q / E | Right stick X |
| Throttle | Shift / Ctrl (or = / -) | RT / LT |
| Elevator trim | `[` / `]` | D-pad |
| Flaps down / up | F / G | RB / LB |
| Brakes | B or Space | A |
| Camera (chase/cockpit) | C | Y |
| Reset on runway / air start | R / T | Back / Start |
| Cycle weather | V | Left stick click |
| Stick feel: Gentle / Normal / Sharp | X | Right stick click |
| Sound on / off | M | — |

**First flight:** hold Shift to reach full throttle. Like a real single-engine prop plane, it
pulls left on the takeoff roll, so hold a little right rudder (E, or the right stick) to stay on
the centre line. At about 55 kt, ease back on S to rotate, then climb at 70–80 kt with some
right rudder still held. For an easier start, press T to begin in the air, 600 m above the field.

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
scenes/main.tscn        Swiss Alps world: sky/fog, sun, streamed terrain, aircraft, camera, HUD
scenes/main_procedural.tscn  the same, with the procedural valley
scenes/aircraft.tscn    RigidBody3D, collision boxes, cockpit camera marker
scripts/aircraft.gd     flight model + landing gear  ← the interesting part
scripts/airframe.gd     procedural 3D model, moving surfaces, cockpit (@tool: shows in editor)
scripts/instruments.gd  six-pack gauges drawn in 2D, shown on the panel via a SubViewport
shaders/fuselage.gdshader  paint stripe + window cut-outs
scripts/real_terrain.gd streamed real-world terrain: quadtree LOD, collision, scenery, floating origin
scripts/dem.gd          elevation tile download, disk cache and thread-safe sampling
scripts/terrain.gd      procedural world: heightmap, collision, water, forests, farms, villages
scripts/airfield.gd     runway, markings, taxiway, apron, hangars, windsock (shared by both worlds)
scripts/scenery.gd      tree, house and noise-texture builders (shared)
shaders/terrain.gdshader   procedural ground: grass, fields, rock, snow, shores
shaders/water.gdshader     rivers and lakes
scripts/camera_rig.gd   chase/cockpit camera (reads interpolated transform)
scripts/hud.gd          text HUD + stall warning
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

1. **Real land cover:** place forests, lakes, rivers, roads and towns from OpenStreetMap,
   and use aerial imagery as the ground texture (swisstopo SWISSIMAGE is free).
2. **More airfields:** add Bern-Belp, Saanen and the Meiringen air base as extra `Airfield` nodes.
3. **Cockpit look-around:** let the mouse or right stick (with a modifier) pan the cockpit camera.
4. **Engine management:** mixture, carb heat, magnetos, fuel burn and weight and balance.
5. **Your own aircraft model:** import a glTF in place of the `Airframe` node. Keep the
   control-surface pivots, or call your own animation from `update_visuals()`.
6. **Higher fidelity:** bind JSBSim through GDExtension and use Godot only for rendering and input.
