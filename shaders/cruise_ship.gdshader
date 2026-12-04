shader_type spatial;
// A cruise ship's painted surfaces, drawn from where each point is on the ship (object
// space), so the boxes it's built from need no textures:
//   part 0, the hull: white topsides with rows of portholes, a dark boot top below the
//     waterline stripe
//   part 1, the superstructure: deck after deck of balcony cabins (white deck edges, glass
//     rails, dark sliding doors), white tops, and at night most of the cabins lit
// Deck heights and cabin widths match CoastScenery.cruise_ship.

uniform int part = 0;
uniform vec3 boot : source_color = vec3(0.07, 0.1, 0.22);
uniform vec3 trim : source_color = vec3(0.07, 0.2, 0.45);
uniform float night = 0.0;
uniform float deck_base = 15.0;   // m: the main deck, where the cabin decks start
uniform float deck_h = 2.9;       // m per deck
uniform float cabin_w = 3.6;      // m per cabin along the ship

varying vec3 opos;
varying vec3 onrm;

void vertex() {
	opos = VERTEX;
	onrm = NORMAL;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec3 col = vec3(0.95, 0.95, 0.94);
	vec3 glow = vec3(0.0);
	float rough = 0.45;
	if (part == 0) {
		if (opos.y < 1.2) {
			col = boot;
		} else if (opos.y < 2.0) {
			col = trim;  // the stripe along the waterline
		} else if (abs(onrm.x) > 0.5 && opos.y > 5.0 && opos.y < 13.5) {
			// Portholes: three rows, about 2.4 m apart.
			float fy = fract((opos.y - 5.0) / 2.8);
			float fz = fract(opos.z / 2.4);
			vec2 d = vec2((fz - 0.5) * 2.4, (fy - 0.5) * 2.8);
			if (length(d) < 0.32) {
				col = vec3(0.06, 0.08, 0.1);
				if (hash(floor(vec2(opos.z / 2.4, (opos.y - 5.0) / 2.8)) + sign(onrm.x) * 17.0) > 0.4) {
					glow = vec3(1.0, 0.78, 0.45) * 2.5 * night;
				}
			}
		}
	} else {
		if (onrm.y > 0.5) {
			col = vec3(0.86, 0.86, 0.84);  // deck tops
		} else {
			float d = (opos.y - deck_base) / deck_h;
			float fy = fract(d);
			bool sides = abs(onrm.x) > 0.5;
			float along = sides ? opos.z : opos.x;
			float fz = fract(along / cabin_w);
			if (fy < 0.2) {
				col = vec3(0.96, 0.96, 0.95);            // deck edge
			} else if (fy < 0.52 && sides) {
				col = vec3(0.55, 0.66, 0.72);            // glass balcony rail
				rough = 0.15;
			} else if (fz < 0.05) {
				col = vec3(0.92, 0.92, 0.9);             // divider between cabins
			} else {
				col = vec3(0.07, 0.1, 0.13);             // doors and windows
				rough = 0.1;
				vec2 cell = floor(vec2(along / cabin_w, d)) + (sides ? sign(onrm.x) * 31.0 : 77.0 * sign(onrm.z));
				float h = hash(cell);
				if (h > 0.3) {
					glow = mix(vec3(1.0, 0.75, 0.45), vec3(0.85, 0.9, 1.0), step(0.85, h)) * (1.2 + 1.5 * h) * night;
				}
			}
		}
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.5;
	EMISSION = glow;
}
