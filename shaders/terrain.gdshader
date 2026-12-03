shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Ground shading for the terrain mesh. Everything is procedural:
//  - grass with large-scale colour variation, dry patches and fine detail
//  - farmland: a patchwork of crop fields with furrows and hedgerows
//  - rock on steep slopes and high ground (triplanar), snow on the peaks
//  - mud (or sand) at the water's edge, mown grass around the airfield
// Vertex COLOR carries masks: r = farmland, g = shore, b = airfield lawn,
// a = 1 - forest canopy (so a plain white vertex colour means "no forest").
// With use_cover, CUSTOM0 carries land cover from OpenStreetMap: r = town, g = river or
// pond water, b = rock or scree, a = glacier.

uniform sampler2D detail : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D macro : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float water_level = -1.5;
uniform vec3 shore_color = vec3(0.44, 0.40, 0.29);  // mud by lakes, sand by the sea (gamma, like the other colours here)
uniform float rock_height = 360.0;   // bare rock takes over above this
uniform float snow_height = 560.0;   // snow line
uniform bool use_cover = false;
uniform float dryness = 0.0;  // 0 = lush alpine grass, 1 = sunburnt

// Aerial photos (see Imagery): three nested wrap-around windows, finest first.
// photo_rect = window corner and size in local metres; photo_wrap = where the window's
// corner sits in the wrapped texture; photo_offset = the floating origin offset.
uniform bool photo_on = false;
uniform sampler2D photo0 : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D photo1 : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D photo2 : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 photo_rect0 = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec4 photo_rect1 = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec4 photo_rect2 = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec2 photo_wrap0;
uniform vec2 photo_wrap1;
uniform vec2 photo_wrap2;
uniform vec2 photo_offset;

varying vec3 wpos;
varying vec3 wnrm;
varying vec4 cover;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	cover = use_cover ? CUSTOM0 : vec4(0.0);
}

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

vec3 crop_color(float id) {
	if (id < 0.16) return vec3(0.74, 0.64, 0.36);  // ripe wheat
	if (id < 0.32) return vec3(0.34, 0.47, 0.18);  // young crop
	if (id < 0.48) return vec3(0.45, 0.54, 0.24);  // pasture
	if (id < 0.60) return vec3(0.42, 0.32, 0.22);  // ploughed
	if (id < 0.72) return vec3(0.63, 0.59, 0.42);  // stubble
	if (id < 0.86) return vec3(0.25, 0.38, 0.14);  // maize / dark green
	return vec3(0.56, 0.55, 0.31);                 // hay
}

// rgb = field colour, a = hedgerow coverage.
vec4 fields(vec2 p) {
	// Field orientation drifts slowly across the map.
	float ang = 0.4 + (texture(macro, p / 14000.0).r - 0.5) * 0.6;
	vec2 q = mat2(vec2(cos(ang), -sin(ang)), vec2(sin(ang), cos(ang))) * p;
	float row_w = 150.0;
	float row = floor(q.y / row_w);
	float len = 110.0 + 260.0 * hash(vec2(row, 3.0));
	float off = hash(vec2(row, 11.0)) * len;
	float u = (q.x + off) / len;
	float col = floor(u);
	float id = hash(vec2(row, col));
	vec2 f = vec2(fract(u) * len, fract(q.y / row_w) * row_w);
	float edge = min(min(f.x, len - f.x), min(f.y, row_w - f.y));

	vec3 c = crop_color(id);
	// Furrows / crop rows, faded out before they alias.
	float along = hash(vec2(col, row + 5.0)) > 0.5 ? q.x : q.y;
	float fw = fwidth(along);
	c *= 1.0 + 0.08 * sin(along * 6.2832 / 3.5) * clamp(1.0 - fw / 1.5, 0.0, 1.0);
	// Hedgerows on most field boundaries.
	float fe = max(fwidth(edge), 0.001);
	float hedge = (1.0 - smoothstep(1.4 - fe, 1.4 + fe, edge)) * step(0.3, hash(vec2(row, col + 77.0)));
	// Gaps for gates and missing stretches.
	hedge *= smoothstep(0.3, 0.45, texture(detail, p / 90.0).r);
	return vec4(c, hedge);
}

// Towns from the air: roofs, gardens and paving on a loose plot grid.
vec3 town(vec2 p, float dist) {
	float plot = 15.0;
	vec2 c = floor(p / plot);
	vec2 f = fract(p / plot);
	float r = hash(c);
	float built = step(hash(c + 3.1), 0.55) * step(0.18, f.x) * step(f.x, 0.82) * step(0.18, f.y) * step(f.y, 0.82);
	vec3 roof = r < 0.5 ? vec3(0.47, 0.22, 0.15) : (r < 0.8 ? vec3(0.33, 0.33, 0.35) : vec3(0.42, 0.33, 0.25));
	vec3 yard = mix(vec3(0.26, 0.36, 0.16), vec3(0.47, 0.46, 0.42), step(0.6, hash(c + 7.7)));
	// Close in, the 3D houses take over from painted roofs.
	vec3 col = mix(yard, roof, built * smoothstep(1200.0, 3000.0, dist));
	// Average out before the plots shimmer.
	float fw = length(fwidth(p)) / plot;
	return mix(col, vec3(0.4, 0.37, 0.31), clamp(fw * 1.5 - 0.2, 0.0, 1.0));
}

// One photo level at local position p: rgb, and a = how much of it to use.
vec4 photo_level(sampler2D tex, vec4 rect, vec2 wrap, vec2 p) {
	vec2 rel = (p - rect.xy) / rect.zw;
	vec2 edge = min(rel, 1.0 - rel);
	float fade = smoothstep(0.0, 0.1, min(edge.x, edge.y));
	vec2 uv = rel + wrap;
	// Gradients from the unwrapped coordinates, so the wrap seam doesn't pick a tiny mip.
	vec4 c = textureGrad(tex, fract(uv), dFdx(uv), dFdy(uv));
	// Missing tiles are transparent black; un-darken mipmaps that mix them in.
	c.rgb /= max(c.a, 0.004);
	return vec4(c.rgb, smoothstep(0.55, 0.95, c.a) * fade);
}

void fragment() {
	vec2 p = wpos.xz;
	float d_fine = texture(detail, p / 31.0).r;
	float d_mid = texture(detail, p / 230.0).r;
	float m = texture(macro, p / 3100.0).r;
	// Extra fine grain that only shows up close to the ground.
	float near = 1.0 - smoothstep(30.0, 250.0, length(VERTEX));
	float d_near = mix(1.0, 0.8 + 0.4 * texture(detail, p / 3.7).r, near);

	// Natural grass.
	vec3 grass = mix(vec3(0.21, 0.33, 0.12), vec3(0.37, 0.45, 0.19), smoothstep(0.3, 0.7, m));
	grass = mix(grass, vec3(0.45, 0.43, 0.26), smoothstep(0.62, 0.8, d_mid) * 0.6);
	grass *= 0.82 + 0.36 * d_fine;
	grass = mix(grass, mix(vec3(0.36, 0.38, 0.2), vec3(0.5, 0.46, 0.3), smoothstep(0.35, 0.75, m)) * (0.85 + 0.3 * d_fine), dryness);

	// Mown airfield grass, striped along the runway.
	float stripe = mod(floor(wpos.x / 9.0), 2.0);
	vec3 lawn = vec3(0.29, 0.45, 0.15) * (0.94 + 0.1 * stripe) * (0.9 + 0.2 * d_fine);
	vec3 col = mix(grass, lawn, COLOR.b);

	// Farmland.
	vec4 fld = fields(p);
	vec3 farm = fld.rgb * (0.86 + 0.28 * d_fine) * (0.92 + 0.16 * d_mid);
	farm = mix(farm, vec3(0.17, 0.27, 0.11) * (0.8 + 0.4 * d_fine), fld.a * 0.85);
	col = mix(col, farm, COLOR.r);

	// Mud and silt at the water's edge, darker below the waterline.
	vec3 mud = mix(shore_color, shore_color * 0.55, smoothstep(0.0, -1.5, wpos.y - water_level));
	col = mix(col, mud * (0.85 + 0.3 * d_fine), COLOR.g);

	// Forest canopy: seen from a distance, forests read as dark, mottled green.
	float canopy = 1.0 - COLOR.a;
	vec3 forest = mix(vec3(0.09, 0.17, 0.08), vec3(0.16, 0.25, 0.11), d_mid) * (0.75 + 0.5 * d_fine);
	col = mix(col, forest, canopy * 0.9);

	// Towns.
	col = mix(col, town(p, length(VERTEX)) * (0.9 + 0.2 * d_fine), cover.r);

	// Rock: triplanar so cliffs are not smeared.
	vec3 bw = pow(abs(wnrm), vec3(4.0));
	bw /= (bw.x + bw.y + bw.z);
	float r_tex = texture(detail, wpos.zy / 17.0).r * bw.x
		+ texture(detail, wpos.xz / 17.0).r * bw.y
		+ texture(detail, wpos.xy / 17.0).r * bw.z;
	vec3 rock = mix(vec3(0.33, 0.31, 0.29), vec3(0.56, 0.53, 0.48), r_tex) * (0.9 + 0.2 * d_mid);
	float rock_amt = smoothstep(0.84, 0.70, wnrm.y + (d_mid - 0.5) * 0.15);
	rock_amt = max(rock_amt, smoothstep(rock_height, rock_height + 120.0, wpos.y + (d_mid - 0.5) * 120.0) * 0.85);
	rock_amt = max(rock_amt, cover.b * (0.75 + 0.25 * d_fine));
	col = mix(col, rock, rock_amt);

	// Glaciers: blue-white ice, crevassed, dirtier at the edges.
	float crevasse = smoothstep(0.62, 0.7, texture(detail, vec2(wpos.x / 9.0, wpos.z / 45.0)).r);
	vec3 ice = mix(vec3(0.82, 0.88, 0.94), vec3(0.6, 0.68, 0.76), crevasse) * (0.92 + 0.12 * d_mid);
	ice = mix(vec3(0.55, 0.53, 0.5), ice, smoothstep(0.3, 0.8, cover.a));
	col = mix(col, ice, cover.a);

	// Snow on the peaks, only where it can settle.
	float snow = smoothstep(snow_height, snow_height + 80.0, wpos.y + (d_mid - 0.5) * 160.0)
		* smoothstep(0.5, 0.7, wnrm.y + (d_fine - 0.5) * 0.2);
	col = mix(col, vec3(0.92, 0.93, 0.96), snow);

	// Rivers and ponds (the big lakes have their own water surface).
	vec3 river = vec3(0.07, 0.19, 0.2) * (0.9 + 0.2 * d_fine);
	col = mix(col, river, cover.g);

	// Aerial photos over the top, finest level wherever it has data.
	float photo = 0.0;
	if (photo_on) {
		vec2 lp = p + photo_offset;
		vec4 c2 = photo_level(photo2, photo_rect2, photo_wrap2, lp);
		vec4 c1 = photo_level(photo1, photo_rect1, photo_wrap1, lp);
		vec4 c0 = photo_level(photo0, photo_rect0, photo_wrap0, lp);
		vec3 pc = mix(mix(c2.rgb, c1.rgb, c1.a), c0.rgb, c0.a);
		photo = max(max(c0.a, c1.a), c2.a);
		// A touch more contrast: the photos are a little hazy next to lit 3D shading.
		pc = clamp((pc - 0.5) * 1.08 + 0.47, 0.0, 1.0);
		col = mix(col, pc, photo);
	}

	ALBEDO = pow(col * d_near, vec3(2.2));
	ROUGHNESS = mix(mix(0.95, 0.5, max(snow, cover.a * 0.6)), 0.12, cover.g);
	SPECULAR = 0.3;
	NORMAL_MAP = texture(detail_normal, p / 23.0).rgb;
	ROUGHNESS = mix(ROUGHNESS, 0.92, photo);
	NORMAL_MAP_DEPTH = mix(0.9, 0.0, smoothstep(80.0, 700.0, length(VERTEX))) * (1.0 - 0.5 * COLOR.r) * (1.0 - cover.g) * (1.0 - 0.6 * photo);
}
