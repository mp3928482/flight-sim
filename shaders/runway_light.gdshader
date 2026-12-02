shader_type spatial;
// Airfield lights, drawn as glowing billboards from one MultiMesh per airfield.
// Each instance's custom data holds (kind, parameter, 0, 0). An instance's local +Z
// points the way a directional light shines (towards the approach, or out past the
// runway end).
//   0 runway edge (white, omnidirectional)
//   1 taxiway edge (blue)
//   2 threshold / runway end: green seen from outside the runway, red from on it
//   3 PAPI unit: white above the parameter angle (degrees), red below
//   4 approach light (steady white, only seen from the approach)
//   5 sequenced flasher ("rabbit"): parameter = its place in the sequence, 0..1
// Lights stay at least a couple of pixels wide however far away they are, the way
// real lights still show as points from many kilometres out.
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float night : hint_range(0.0, 1.0) = 0.0;

varying vec3 tint;

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 to_cam = INV_VIEW_MATRIX[3].xyz - world;
	float dist = max(length(to_cam), 0.01);
	vec3 dir = normalize(transpose(mat3(MODEL_MATRIX)) * to_cam);  // towards the eye, in light space
	int kind = int(INSTANCE_CUSTOM.r + 0.5);
	float param = INSTANCE_CUSTOM.g;

	vec3 c = vec3(1.0, 0.93, 0.78);
	float on = 1.0;
	if (kind == 1) {
		c = vec3(0.12, 0.3, 1.0);
	} else if (kind == 2) {
		c = dir.z > 0.0 ? vec3(0.15, 1.0, 0.35) : vec3(1.0, 0.08, 0.05);
	} else if (kind == 3) {
		float angle = degrees(asin(clamp(dir.y, -1.0, 1.0)));
		c = angle > param ? vec3(1.0, 0.95, 0.85) : vec3(1.0, 0.08, 0.05);
		on = smoothstep(0.1, 0.3, dir.z);
	} else if (kind == 4) {
		on = smoothstep(0.0, 0.25, dir.z);
	} else if (kind == 5) {
		float f = fract(TIME * 0.5) - param;
		on = smoothstep(0.0, 0.25, dir.z) * step(0.0, f) * step(f, 0.03) * 2.5;
	}
	// Brighter at night; a little dimmer, and slightly larger, far away.
	float strength = mix(0.55, 2.2, night) * on * mix(1.0, 0.45, smoothstep(1500.0, 12000.0, dist));
	tint = c * strength;

	float size = max(0.9, dist * 0.0028) * (kind == 5 ? 1.6 : 1.0);
	vec3 center = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	// Pull towards the eye so coarse distant terrain can't hide the lights.
	center *= 1.0 - min(25.0, dist * 0.015) / dist;
	POSITION = PROJECTION_MATRIX * vec4(center + vec3(VERTEX.xy * size, 0.0), 1.0);
}

void fragment() {
	float r = length(UV - 0.5) * 2.0;
	float core = smoothstep(0.35, 0.0, r);
	float halo = pow(max(1.0 - r, 0.0), 3.0) * 0.5;
	ALBEDO = tint * (core * 1.6 + halo);
}
