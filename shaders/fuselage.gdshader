// Fuselage skin. It paints the stripe and cuts out the windows in object space, so
// edges stay crisp at any mesh resolution. The window shapes must match
// Airframe._window() in airframe.gd, which places the glass panes behind these holes.
shader_type spatial;

uniform vec3 paint : source_color = vec3(0.94, 0.94, 0.92);
uniform vec3 accent : source_color = vec3(0.1, 0.2, 0.45);
uniform float roughness : hint_range(0.0, 1.0) = 0.3;
uniform bool interior = false;   // cabin lining: no stripe or clearcoat
uniform float stripe_from = -2.95;
uniform float stripe_rise = 0.1;   // per metre aft, so the stripe sweeps up the tail

varying vec3 local_pos;
varying vec3 local_normal;

void vertex() {
	local_pos = VERTEX;
	local_normal = NORMAL;
}

float rounded_box(vec2 p, vec2 center, vec2 half_size, float r) {
	vec2 q = abs(p - center) - half_size + r;
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// Windows, set by Airframe for each type: the windshield (between two stations, above
// a height) and rounded side windows, each (centre z, centre y, half length, half
// height) with a corner radius.
uniform vec3 shield = vec3(-1.78, -1.02, 0.34);
uniform int window_count = 3;
uniform vec4 windows[12];
uniform float window_r[12];

bool is_window(vec3 p, vec3 n) {
	if (p.z > shield.x && p.z < shield.y && p.y > shield.z) return true;   // windshield
	if (abs(n.x) < 0.35) return false;                                    // side windows only on the sides
	vec2 zy = vec2(p.z, p.y);
	for (int i = 0; i < window_count; i++) {
		if (rounded_box(zy, windows[i].xy, windows[i].zw, window_r[i]) < 0.0) return true;
	}
	return false;
}

void fragment() {
	if (is_window(local_pos, local_normal)) {
		discard;
	}
	vec3 col = paint;
	if (!interior) {
		float s = -0.06 + max(local_pos.z - 0.4, 0.0) * stripe_rise;
		bool stripe = abs(local_pos.y - s) < 0.05 || abs(local_pos.y - s + 0.09) < 0.015;
		if (local_pos.z > stripe_from && stripe) col = accent;
		CLEARCOAT = 1.0;
		CLEARCOAT_ROUGHNESS = 0.1;
	}
	ALBEDO = col;
	ROUGHNESS = roughness;
}
