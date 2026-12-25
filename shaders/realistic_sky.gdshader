shader_type sky;

// Sky with sun, haze and a painted cloud layer (terrain / fuji stages).
// Deliberately free of TIME: an animated sky would make Godot re-filter the
// environment cubemap every frame.
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 top_color : source_color = vec3(0.12, 0.30, 0.66);
// Must equal the environment's fog color so distant terrain melts into it.
uniform vec3 horizon_color : source_color = vec3(0.66, 0.77, 0.88);
// What the ambient light "sees" below the horizon (cubemap pass only).
uniform vec3 ground_bounce : source_color = vec3(0.20, 0.21, 0.17);
uniform float haze_falloff = 5.0;
uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.45;
uniform float cloud_scale = 0.09;
uniform float sun_scatter = 0.12;  // same value as Environment.fog_sun_scatter

float cloud_density(vec2 p) {
	float n = texture(noise_tex, p).r * 0.55;
	n += texture(noise_tex, p * 2.7 + 0.31).r * 0.29;
	n += texture(noise_tex, p * 7.3 + 0.67).r * 0.16;
	float threshold = mix(0.72, 0.30, cloud_coverage);
	return smoothstep(threshold, threshold + 0.24, n);
}

void sky() {
	vec3 dir = EYEDIR;
	float up = max(dir.y, 0.0);
	vec3 col = mix(horizon_color, top_color, 1.0 - exp(-up * haze_falloff));

	float sun_amount = LIGHT0_ENABLED ? max(dot(dir, LIGHT0_DIRECTION), 0.0) : 0.0;
	vec3 sun_col = LIGHT0_ENABLED ? LIGHT0_COLOR : vec3(1.0);
	col += sun_col * pow(sun_amount, 8.0) * sun_scatter;

	if (AT_CUBEMAP_PASS) {
		COLOR = dir.y < 0.0 ? mix(horizon_color, ground_bounce, smoothstep(0.0, 0.25, -dir.y)) : col;
	} else {
		float cloud = 0.0;
		if (dir.y > 0.005) {
			vec2 p = dir.xz / (dir.y + 0.10) * cloud_scale;
			cloud = cloud_density(p);
			// One extra tap toward the sun approximates self-shadowing.
			vec2 to_sun = normalize(LIGHT0_DIRECTION.xz + vec2(0.0001)) * 0.018;
			float lit = clamp(cloud - cloud_density(p + to_sun) * 0.75 + 0.55, 0.0, 1.0);
			vec3 cloud_col = mix(vec3(0.50, 0.56, 0.66), vec3(1.0) * mix(vec3(1.0), sun_col, 0.6), lit);
			cloud_col += sun_col * pow(sun_amount, 24.0) * 0.5 * (1.0 - cloud);
			cloud *= smoothstep(0.02, 0.22, dir.y) * 0.92;
			// Clouds thin out in front of the sun, so it can always be found.
			cloud *= mix(1.0, 0.30, smoothstep(0.9890, 0.9985, sun_amount));
			col = mix(col, cloud_col, cloud);
		}
		// The real disc is only 0.53 degrees wide; what one remembers of the
		// sun is its glare. Disc ~1.7 degrees, then three layers of glare.
		float disc = smoothstep(0.99982, 0.99990, sun_amount);
		float glare = pow(sun_amount, 3500.0) * 2.2 + pow(sun_amount, 420.0) * 0.75 + pow(sun_amount, 48.0) * 0.20;
		float above = smoothstep(-0.01, 0.01, dir.y);
		col += mix(sun_col, vec3(1.0), 0.35) * disc * 6.0 * (1.0 - cloud * 0.5) * above;
		col += sun_col * glare * (1.0 - cloud * 0.35) * above;
		COLOR = col;
	}
}
