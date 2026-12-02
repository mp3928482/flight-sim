shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, depth_draw_always, cull_disabled;
// The sea. Colour comes from how much water lies between the surface and the sea
// floor behind it (read from the depth buffer): clear turquoise over the sandy shelf,
// deep blue offshore, and a band of foam where the water is just a few centimetres deep.
// Ripples are two scrolling normal maps plus a slow swell; they calm with distance.

uniform sampler2D ripples : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear;
uniform vec3 shallow_color : source_color = vec3(0.16, 0.72, 0.68);
uniform vec3 deep_color : source_color = vec3(0.01, 0.12, 0.24);

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz;
	float dist = length(VERTEX);
	vec3 n1 = texture(ripples, p / 41.0 + TIME * vec2(0.012, 0.007)).rgb;
	vec3 n2 = texture(ripples, p / 15.0 - TIME * vec2(0.008, 0.014)).rgb;
	vec3 n3 = texture(ripples, p / 260.0 + TIME * vec2(0.004, 0.0)).rgb;
	NORMAL_MAP = normalize(mix(mix(n1, n2, 0.5), n3, 0.35) * 2.0 - 1.0) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = mix(0.7, 0.12, smoothstep(60.0, 2500.0, dist));

	// Water thickness along the view ray, then roughly converted to depth.
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 floor_view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	floor_view.xyz /= floor_view.w;
	float thickness = max(length(floor_view.xyz) - dist, 0.0);
	// Nothing behind the water (past the terrain's reach) reads as the far plane, which
	// reconstructs to infinity: call it deep.
	if (d <= 1e-6 || abs(floor_view.w) < 1e-9 || isnan(thickness) || isinf(thickness)) {
		thickness = 1e4;
	}
	float depth = min(thickness * clamp(-normalize(VERTEX).y, 0.05, 1.0) * 1.6, 1e4);
	// Far away the depth buffer is too coarse to trust: settle on deep water.
	depth = mix(depth, 60.0, smoothstep(6000.0, 14000.0, dist));

	float shallow = exp(-depth / 6.0);
	vec3 col = mix(deep_color, shallow_color, shallow);
	float foam = smoothstep(0.6, 0.15, depth) * (0.6 + 0.4 * texture(ripples, p / 7.0 + TIME * 0.05).r);
	col = mix(col, vec3(0.9, 0.95, 0.95), foam * 0.6);

	ALBEDO = col;
	ROUGHNESS = mix(0.04, 0.3, foam);
	SPECULAR = 0.5;
	// See-through over the shallows so the sand shows; opaque in deep water.
	ALPHA = mix(0.97, 0.55, shallow * (1.0 - foam));
}
