shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
#include "res://shaders/albedo.gdshaderinc"

// Lakes and rivers of the terrain stage. The bed already darkens with depth
// (terrain_ground.gdshader), so plain alpha is enough for shallow edges and
// no depth texture is needed.
uniform sampler2D detail_normal_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 sky_top : source_color = vec3(0.10, 0.27, 0.62);
uniform vec3 sky_horizon : source_color = vec3(0.64, 0.75, 0.86);
uniform vec3 sun_color : source_color = vec3(1.0, 0.94, 0.84);
uniform vec3 sun_dir = vec3(0.4, 0.6, 0.6);

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world_pos.xz;
	float dist = length(VERTEX);
	vec2 w = texture(detail_normal_tex, p * 0.021 + vec2(0.011, 0.007) * TIME).xy
		+ texture(detail_normal_tex, p * 0.057 - vec2(0.013, 0.019) * TIME).xy
		+ texture(detail_normal_tex, p * 0.23 + vec2(0.05, -0.04) * TIME).xy - 1.5;
	// Unresolved distant waves average out instead of sparkling.
	float gust = 0.4 + texture(noise_tex, p * 0.0021 + 0.003 * TIME).r;
	w *= 0.34 * gust / (1.0 + dist * 0.004);
	vec3 n = normalize(vec3(w.x, 1.0, w.y));

	vec3 view = normalize(CAMERA_POSITION_WORLD - world_pos);
	if (view.y < 0.0) {
		n = -n;
	}
	float facing = clamp(dot(n, view), 0.0, 1.0);
	float fresnel = 0.03 + 0.97 * pow(1.0 - facing, 5.0);
	vec3 r = reflect(-view, n);
	vec3 sky = mix(sky_horizon, sky_top, 1.0 - exp(-max(r.y, 0.0) * 5.0));
	float spec = pow(max(dot(r, sun_dir), 0.0), 420.0) * 5.0 + pow(max(dot(r, sun_dir), 0.0), 60.0) * 0.25;

	vec3 body = vec3(0.012, 0.055, 0.060);
	ALBEDO = to_albedo(mix(body, sky * 0.9, fresnel) + sun_color * spec);
	ALPHA = clamp(0.62 + fresnel * 0.38 + spec, 0.0, 1.0);
}
