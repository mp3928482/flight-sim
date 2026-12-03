shader_type spatial;
render_mode diffuse_burley;
// Real buildings from OpenStreetMap footprints (see Buildings). Every building is the same
// unit mesh, stretched here per instance: INSTANCE_CUSTOM = (width, length, wall height,
// roof rise). The mesh's y says what each vertex is: 0..1 up the walls (0 sinks below the
// ground, for slopes), 1..2 from the eaves to the ridge. A rise of 0 gives a flat roof.
// Instance COLOR: rgb = wall colour, a = roof colour index + 8 if the walls have windows.

uniform bool is_roof = false;
uniform vec3 roof_colors[4];
uniform vec3 flat_roof_color = vec3(0.55, 0.54, 0.52);
uniform float overhang = 0.6;  // roof overhang, metres
uniform float sink = 4.0;      // walls reach this far below the lowest corner
uniform float night = 0.0;     // 0 day … 1 night: some windows light up

varying vec3 mpos;       // model space, metres
varying vec3 mnrm;
varying flat float code;
varying flat float seed;
varying flat vec4 dims;  // INSTANCE_CUSTOM, for the fragment shader

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	float w = INSTANCE_CUSTOM.x;
	float l = INSTANCE_CUSTOM.y;
	float hgt = INSTANCE_CUSTOM.z;
	float rise = INSTANCE_CUSTOM.w;
	vec3 v = VERTEX;
	if (!is_roof) {
		float y = v.y <= 1.0 ? mix(-sink, hgt, v.y) : hgt + (v.y - 1.0) * rise;
		VERTEX = vec3(v.x * w, y, v.z * l);
	} else {
		float slope = rise / (0.5 * w);
		float ww = w + 2.0 * overhang * step(0.01, rise);
		float ll = l + 2.0 * overhang * step(0.01, rise);
		float y = hgt + (v.y - 1.0) * rise;
		// The eaves reach out past the walls, and down with the slope.
		y -= (1.0 - (v.y - 1.0)) * overhang * slope;
		VERTEX = vec3(v.x * ww, y + 0.05, v.z * ll);
		NORMAL = normalize(vec3(sign(NORMAL.x) * rise, 0.5 * w, 0.0));
	}
	mpos = VERTEX;
	mnrm = NORMAL;
	code = floor(COLOR.a * 255.0 + 0.5);
	seed = hash(MODEL_MATRIX[3].xz * 0.013);
	dims = INSTANCE_CUSTOM;
}

void fragment() {
	float dist = length(VERTEX);
	if (is_roof) {
		int idx = int(mod(code, 8.0));
		bool pitched = dims.w > 0.1;
		vec3 c = pitched ? roof_colors[idx % 4] : flat_roof_color * (0.85 + 0.3 * seed);
		// Rows of tiles on pitched roofs, faded with distance.
		float rows = pitched ? 0.92 + 0.08 * step(0.5, fract(mpos.y * 3.0 / max(mnrm.y, 0.3))) : 1.0;
		c *= mix(rows, 1.0, smoothstep(60.0, 250.0, dist));
		ALBEDO = c * (0.9 + 0.2 * seed);
		ROUGHNESS = 0.85;
	} else {
		vec3 wall = COLOR.rgb;
		bool windows = code >= 8.0;
		// Which way the wall faces decides the horizontal coordinate along it.
		float u = abs(mnrm.x) > 0.5 ? mpos.z : mpos.x;
		float hgt = dims.z;
		float floor_h = 3.0;
		vec2 g = vec2(u / 2.9 + seed * 7.0, mpos.y / floor_h);
		vec2 f = fract(g);
		float in_wall = step(0.9, mpos.y) * step(mpos.y, hgt - 0.6) * step(0.5, abs(mnrm.x) + abs(mnrm.z));
		float win = step(0.28, f.x) * step(f.x, 0.72) * step(0.3, f.y) * step(f.y, 0.78) * in_wall;
		// Fade the pattern to an average before it shimmers.
		float fw = length(fwidth(g));
		win = mix(win, 0.2 * in_wall, clamp(fw * 2.0 - 0.3, 0.0, 1.0));
		win *= windows ? 1.0 : 0.0;
		vec3 glass = vec3(0.10, 0.13, 0.16) + vec3(0.12, 0.14, 0.16) * smoothstep(0.2, 0.9, f.y);
		ALBEDO = mix(wall * (0.92 + 0.12 * seed), glass, win);
		ROUGHNESS = mix(0.9, 0.2, win);
		// Lit windows at night: a few per building, warm.
		float lit = step(0.62, hash(floor(g) + seed * 31.0)) * win * night;
		EMISSION = vec3(1.0, 0.72, 0.4) * 2.2 * lit;
	}
}
