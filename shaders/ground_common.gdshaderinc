// Shared by terrain_ground.gdshader and mountain_ground.gdshader.
uniform sampler2D noise_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D detail_normal_tex : filter_linear_mipmap_anisotropic, repeat_enable;
// 0 = cheapest (low quality), 1 = mid, 2 = high
uniform int detail_level = 2;

float gnoise(vec2 p) {
	return texture(noise_tex, p).r;
}

// Noise projected along the dominant axis, so cliffs aren't smeared by a
// top-down projection.
float cliff_noise(vec3 p, vec3 n, float scale) {
	vec3 w = pow(abs(n), vec3(4.0));
	w /= w.x + w.y + w.z;
	return gnoise(p.zy * scale) * w.x + gnoise(p.xz * scale) * w.y + gnoise(p.xy * scale) * w.z;
}

// Tilts world-space normal n by the detail normal map at the given scale.
vec3 detail_bump(vec3 p, vec3 n, float scale, float strength) {
	if (abs(n.y) > 0.6) {
		vec2 t = texture(detail_normal_tex, p.xz * scale).xy * 2.0 - 1.0;
		return n + vec3(t.x, 0.0, t.y) * strength;
	}
	if (abs(n.x) > abs(n.z)) {
		vec2 t = texture(detail_normal_tex, p.zy * scale).xy * 2.0 - 1.0;
		return n + vec3(0.0, t.y, t.x) * strength;
	}
	vec2 t = texture(detail_normal_tex, p.xy * scale).xy * 2.0 - 1.0;
	return n + vec3(t.x, t.y, 0.0) * strength;
}

// Rock face brightness 0-1: broad patches, vertical erosion streaks and
// close-up grain. A single frequency reads as an obvious repeating pattern.
float rock_pattern(vec3 p, vec3 n, float near) {
	float broad = cliff_noise(p, n, 0.0047);
	if (detail_level == 0) {
		return broad;
	}
	float streaks = cliff_noise(p * vec3(1.0, 0.22, 1.0), n, 0.041);
	float grain = near > 0.0 ? mix(0.5, cliff_noise(p, n, 0.19), near) : 0.5;
	return clamp((broad * 0.45 + streaks * 0.35 + grain * 0.20 - 0.5) * 1.5 + 0.5, 0.0, 1.0);
}
