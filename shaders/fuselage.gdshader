// Fuselage skin. It paints the stripe and cuts out the windows in object space, so
// edges stay crisp at any mesh resolution. The window shapes must match
// Airframe._window() in airframe.gd, which places the glass panes behind these holes.
shader_type spatial;

uniform vec3 paint : source_color = vec3(0.94, 0.94, 0.92);
uniform vec3 accent : source_color = vec3(0.1, 0.2, 0.45);
uniform float roughness : hint_range(0.0, 1.0) = 0.3;
uniform bool interior = false;   // cabin lining: no stripe or clearcoat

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

bool is_window(vec3 p, vec3 n) {
	if (p.z > -1.78 && p.z < -1.02 && p.y > 0.34) return true;   // windshield
	if (abs(n.x) < 0.35) return false;                           // side windows only on the sides
	vec2 zy = vec2(p.z, p.y);
	return rounded_box(zy, vec2(-0.58, 0.5), vec2(0.35, 0.19), 0.07) < 0.0
		|| rounded_box(zy, vec2(0.24, 0.5), vec2(0.35, 0.19), 0.07) < 0.0
		|| rounded_box(zy, vec2(1.12, 0.5), vec2(0.32, 0.13), 0.08) < 0.0;
}

void fragment() {
	if (is_window(local_pos, local_normal)) {
		discard;
	}
	vec3 col = paint;
	if (!interior) {
		float s = -0.06 + max(local_pos.z - 0.4, 0.0) * 0.1;
		bool stripe = abs(local_pos.y - s) < 0.05 || abs(local_pos.y - s + 0.09) < 0.015;
		if (local_pos.z > -2.95 && stripe) col = accent;
		CLEARCOAT = 1.0;
		CLEARCOAT_ROUGHNESS = 0.1;
	}
	ALBEDO = col;
	ROUGHNESS = roughness;
}
