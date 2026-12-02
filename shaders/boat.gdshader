shader_type spatial;
render_mode cull_disabled;
// Boats: plain painted surfaces that ride the swell. Each boat rolls, pitches and heaves
// on its own phase (taken from where it is), and the whole boat moves together because
// every surface of the mesh uses this shader with the same settings.

uniform vec3 color : source_color = vec3(1.0);
uniform bool use_instance_color = false;  // hulls take the per-boat colour
uniform float roughness = 0.5;
uniform float motion = 1.0;

void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	float ph = o.x * 0.37 + o.z * 0.71;
	float roll = 0.045 * motion * sin(TIME * 0.85 + ph);
	float pitch = 0.025 * motion * sin(TIME * 1.25 + ph * 1.7);
	float heave = 0.18 * motion * sin(TIME * 1.05 + ph * 0.6);
	vec3 v = VERTEX;
	v = vec3(v.x * cos(roll) - v.y * sin(roll), v.x * sin(roll) + v.y * cos(roll), v.z);
	v = vec3(v.x, v.y * cos(pitch) - v.z * sin(pitch), v.y * sin(pitch) + v.z * cos(pitch));
	VERTEX = v + vec3(0.0, heave, 0.0);
	vec3 n = NORMAL;
	n = vec3(n.x * cos(roll) - n.y * sin(roll), n.x * sin(roll) + n.y * cos(roll), n.z);
	NORMAL = vec3(n.x, n.y * cos(pitch) - n.z * sin(pitch), n.y * sin(pitch) + n.z * cos(pitch));
}

void fragment() {
	ALBEDO = use_instance_color ? color * COLOR.rgb : color;
	ROUGHNESS = roughness;
	SPECULAR = 0.4;
}
