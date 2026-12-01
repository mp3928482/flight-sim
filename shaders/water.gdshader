shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Rivers and lakes: a dark, glossy surface with two scrolling ripple layers.
// The sky reflection comes from the environment, so it matches the time of day.

uniform sampler2D ripples : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec3 water_color : source_color = vec3(0.05, 0.13, 0.15);

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz;
	vec3 n1 = texture(ripples, p / 37.0 + TIME * vec2(0.010, 0.006)).rgb;
	vec3 n2 = texture(ripples, p / 13.0 - TIME * vec2(0.007, 0.012)).rgb;
	NORMAL_MAP = normalize(mix(n1, n2, 0.5) * 2.0 - 1.0) * 0.5 + 0.5;
	// Calm out the ripples far away, or they turn into shimmer.
	NORMAL_MAP_DEPTH = mix(0.6, 0.1, smoothstep(50.0, 1500.0, length(VERTEX)));
	ALBEDO = water_color;
	ROUGHNESS = 0.03;
	SPECULAR = 0.6;
	METALLIC = 0.0;
}
