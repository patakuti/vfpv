shader_type spatial;
render_mode unshaded, cull_back;
#include "res://shaders/albedo.gdshaderinc"

// Rival craft in the tube (scripts/rival_models.gd). The tunnel is lit only
// by its own neon rings, which scene lights don't know about, so the paint is
// shaded here: soft light from above plus reflections of passing rings.
uniform vec3 color = vec3(0.5);     // linear
uniform vec3 stripe = vec3(0.0);    // linear, second livery color
uniform float gloss : hint_range(0.0, 1.0) = 0.7;
uniform float metal : hint_range(0.0, 1.0) = 0.0;
uniform int livery = 0;             // 0 plain, 1 center band, 2 chevrons, 3 panels
uniform float glow = 0.0;           // > 0: emits its color, pulsing slightly
uniform float ring_speed = 3.0;     // rings passing per second
uniform float seed = 0.0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

varying vec3 local_pos;
varying vec3 local_normal;
varying vec3 local_view;

void vertex() {
	local_pos = VERTEX;
	local_normal = NORMAL;
	mat3 to_local = inverse(mat3(MODEL_MATRIX));
	local_view = to_local * (CAMERA_POSITION_WORLD - (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
}

void fragment() {
	if (glow > 0.0) {
		float pulse = 0.88 + 0.12 * sin(TIME * 21.0 + seed * 40.0);
		float core = pow(clamp(dot(normalize(local_normal), normalize(local_view)), 0.0, 1.0), 1.5);
		ALBEDO = to_albedo(mix(color, vec3(1.0), core * 0.65) * glow * pulse);
	} else {
		vec3 n = normalize(local_normal);
		vec3 v = normalize(local_view);
		vec3 p = local_pos;
		vec3 base = color;
		float edge = 0.02 + fwidth(p.x) + fwidth(p.z);
		if (livery == 1) {
			float band = 1.0 - smoothstep(0.13, 0.13 + edge, abs(p.x));
			float pin = (1.0 - smoothstep(0.02, 0.02 + edge, abs(abs(p.x) - 0.20)));
			base = mix(base, stripe, max(band, pin) * step(-0.2, n.y));
		} else if (livery == 2) {
			float c = fract((p.z + abs(p.x) * 0.9) * 0.85 + seed);
			base = mix(base, stripe, smoothstep(0.62, 0.62 + edge, c) * (1.0 - smoothstep(0.90, 0.90 + edge, c)));
		} else if (livery == 3) {
			vec2 cell = floor(vec2(p.x * 2.1 + 0.5, p.z * 1.3));
			float h = fract(sin(dot(cell, vec2(12.9898, 78.233)) + seed * 9.0) * 43758.5453);
			base = mix(base, stripe, step(0.74, h));
		}
		// Panel seams and grime
		vec2 g = abs(fract(vec2(p.x * 1.55, p.z * 0.95) + 0.5) - 0.5);
		float seam = 1.0 - smoothstep(0.012, 0.012 + edge, min(g.x / 1.55, g.y / 0.95));
		base *= 1.0 - 0.45 * seam;
		base *= 0.82 + 0.30 * texture(noise_tex, vec2(p.x * 0.31, p.z * 0.07) + seed).r;

		float sky = 0.5 + 0.5 * n.y;
		vec3 light = mix(vec3(0.16, 0.17, 0.24), vec3(0.95, 0.97, 1.05), sky * sky);
		vec3 lit = base * light * (1.0 - metal * 0.6);

		// Rings sweep backward along the craft, cyan and magenta in turn.
		vec3 r = reflect(-v, n);
		float along = p.z * 0.22 + r.z * 1.6 + TIME * ring_speed * 0.5;
		float ring = pow(0.5 + 0.5 * cos(along * 6.2832), 10.0);
		vec3 ring_col = mix(vec3(0.0, 0.55, 1.0), vec3(1.0, 0.04, 0.55), step(0.5, fract(along * 0.5 + 0.25)));
		vec3 env = vec3(0.020, 0.022, 0.035) + ring_col * ring * 1.5;
		env += vec3(0.9) * smoothstep(0.93, 0.99, r.y);  // the white spine line overhead
		float fresnel = mix(0.05 + 0.10 * gloss, 1.0, pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 4.0));
		vec3 spec = env * mix(vec3(1.0), base * 2.0, metal) * mix(fresnel, 0.75, metal) * gloss;
		ALBEDO = to_albedo(lit + spec);
	}
}
