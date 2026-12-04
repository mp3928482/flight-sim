shader_type spatial;
render_mode cull_disabled, depth_draw_never, diffuse_burley, specular_schlick_ggx;
// Foam on the water behind floats (scripts/wake.gd). The vertex alpha says how much foam
// there is; a noise pattern breaks it into patches, which thin out as the alpha fades.

uniform sampler2D foam_noise : repeat_enable, filter_linear_mipmap;
varying vec2 p;

void vertex() {
	p = VERTEX.xz;  // the wake's own metres: the pattern stays put on the water
}

void fragment() {
	float n = texture(foam_noise, p / 9.0).r * 0.6 + texture(foam_noise, p / 2.3).r * 0.4;
	float a = clamp(COLOR.a * 1.4, 0.0, 1.0);
	float t = 1.0 - a;
	float foam = smoothstep(t - 0.25, t + 0.15, n);
	ALBEDO = vec3(0.93, 0.96, 0.97);
	ROUGHNESS = 0.6;
	// Patches of foam over a faint, even whitening of the churned water.
	ALPHA = max(foam * min(a * 1.2, 0.9), a * 0.22);
}
