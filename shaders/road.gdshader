shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Road and railway strips from OpenStreetMap, draped over the terrain.
// COLOR.r = kind (see LandCover), COLOR.g = half width / 16 m, COLOR.b = 1 on bridges.
// UV.x runs across the strip (0..1), UV.y along it in metres.

uniform sampler2D grain : filter_linear_mipmap_anisotropic, repeat_enable;

varying flat float kind;
varying float half_width;

void vertex() {
	kind = floor(COLOR.r * 8.0);
	half_width = COLOR.g * 16.0;
	// Pull the strip slightly towards the camera so it wins the depth test against the
	// terrain, which is a little coarser than the road's own height samples.
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vp.xyz *= 0.996;
	POSITION = PROJECTION_MATRIX * vp;
}

// A painted line of `w` metres at `u` (0..1 across), faded out before it aliases.
float paint(float across_m, float centre_m, float w) {
	float d = abs(across_m - centre_m);
	float fw = fwidth(across_m);
	return (1.0 - smoothstep(w * 0.5 - fw, w * 0.5 + fw, d)) * clamp(1.0 - fw / w * 0.5, 0.0, 1.0);
}

void fragment() {
	float across = (UV.x - 0.5) * 2.0 * half_width;  // metres from the centre line
	float g = texture(grain, UV * vec2(0.4, 0.15)).r;
	vec3 col;
	if (kind > 5.5 && kind < 6.5) {
		// Railway: ballast with two dark rails.
		col = vec3(0.45, 0.42, 0.37) * (0.85 + 0.3 * g);
		float rails = max(paint(across, -0.72, 0.12), paint(across, 0.72, 0.12));
		col = mix(col, vec3(0.12, 0.11, 0.1), rails);
		float sleepers = step(0.5, fract(UV.y / 0.6)) * (1.0 - step(1.3, abs(across)));
		col = mix(col, vec3(0.25, 0.21, 0.17), sleepers * 0.6 * clamp(1.0 - fwidth(UV.y) * 2.0, 0.0, 1.0));
	} else {
		bool minor = kind > 4.5 && kind < 5.5;
		col = (minor ? vec3(0.44, 0.43, 0.41) : vec3(0.37, 0.37, 0.38)) * (0.9 + 0.2 * g);
		// Soft verges, so the edge doesn't look cut out.
		col = mix(col, vec3(0.42, 0.42, 0.36), smoothstep(half_width - 0.7, half_width, abs(across)) * 0.6);
		if (!minor) {
			// Dashed centre line; solid edge lines on the bigger roads.
			float dash = step(0.55, fract(UV.y / 12.0));
			float mark = paint(across, 0.0, 0.15) * (kind < 1.5 ? 0.0 : dash);
			if (kind < 1.5) {
				mark = max(mark, paint(abs(across), half_width - 0.8, 0.2));
				mark = max(mark, paint(abs(across), 0.0, 0.25) * dash);
			}
			col = mix(col, vec3(0.85, 0.85, 0.82), mark);
		}
	}
	ALBEDO = pow(col, vec3(2.2));
	ROUGHNESS = 0.9;
	SPECULAR = 0.3;
}
