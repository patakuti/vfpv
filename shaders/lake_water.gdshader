shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
#include "res://shaders/albedo.gdshaderinc"
#include "res://shaders/rotor_ripple.gdshaderinc"

// Lakes and rivers of the terrain stage, and the sea of the coastal
// real-world stages. The bed already darkens with depth (terrain_ground /
// coast_ground), so plain alpha is enough and no depth texture is needed.
uniform sampler2D detail_normal_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
// Mirror-camera image (water_effects.gd), aligned with SCREEN_UV. Decoded
// with decode_viewport().
uniform sampler2D reflection_tex : filter_linear, repeat_disable;
uniform float mirror_amount : hint_range(0.0, 1.0) = 0.0;
uniform vec3 sky_top : source_color = vec3(0.10, 0.27, 0.62);
uniform vec3 sky_horizon : source_color = vec3(0.64, 0.75, 0.86);
uniform vec3 sun_color : source_color = vec3(1.0, 0.94, 0.84);
uniform vec3 sun_dir = vec3(0.4, 0.6, 0.6);
uniform float water_level = 0.0;
uniform vec3 body_color = vec3(0.012, 0.055, 0.060);
uniform vec2 mirror_range = vec2(1000.0, 1500.0);  // fades to plain sky between these
uniform float wave_strength = 1.0;
uniform float calm_distance = 250.0;  // waves flatten to half by this distance

// Coastal stages: height of the ground around sea level (coast_scenery.gd,
// 0.5 = sea level, 32 m over the full range), for the fine patch and its
// surroundings. xy = world corner, z = meters per side.
uniform bool has_shore = false;
uniform sampler2D shore_tex : filter_linear, repeat_disable;
uniform sampler2D shore_far_tex : filter_linear, repeat_disable;
uniform vec3 shore_area = vec3(0.0, 0.0, 1.0);
uniform vec3 shore_far_area = vec3(0.0, 0.0, 0.0);
uniform vec3 shallow_color = vec3(0.035, 0.150, 0.135);

// Ground height at p, meters; -16 at most
float ground_at(vec2 p) {
	vec2 uv = (p - shore_area.xy) / shore_area.z;
	if (all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
		return (textureLod(shore_tex, uv, 0.0).r - 0.5) * 32.0;
	}
	uv = (p - shore_far_area.xy) / max(shore_far_area.z, 1.0);
	if (shore_far_area.z > 0.0 && all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
		return (textureLod(shore_far_tex, uv, 0.0).r - 0.5) * 32.0;
	}
	return -16.0;
}

void vertex() {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// Its depth buffer can't separate 2 m at 1.5 km (measured on 4.6.1), so
	// the far sea lost against its bed. Shrinking the plane toward the camera
	// keeps the picture but moves the depth forward. Land is cut out by the
	// shore map, so nothing else gets covered.
	if (has_shore) {
		POSITION = PROJECTION_MATRIX * vec4((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz * 0.975, 1.0);
	}
#endif
}

void fragment() {
	// Intersect the view ray with the water plane. An interpolated position is
	// far too coarse up close on a single quad this size (12 km).
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, 0.5, 1.0);
	vec3 ray = normalize((INV_VIEW_MATRIX * vec4(v.xyz / v.w, 0.0)).xyz);
	vec3 world_pos = CAMERA_POSITION_WORLD + ray * ((water_level - CAMERA_POSITION_WORLD.y) / ray.y);
	vec2 p = world_pos.xz;
	float dist = length(world_pos - CAMERA_POSITION_WORLD);
	float ground = -16.0;
	if (has_shore) {
		ground = ground_at(p);
		// Distant low land and water are too close for the depth buffer.
		if (ground > 0.0) {
			discard;
		}
	}
	vec2 w = texture(detail_normal_tex, p * 0.021 + vec2(0.011, 0.007) * TIME).xy
		+ texture(detail_normal_tex, p * 0.057 - vec2(0.013, 0.019) * TIME).xy
		+ texture(detail_normal_tex, p * 0.23 + vec2(0.05, -0.04) * TIME).xy - 1.5;
	// Unresolved distant waves average out instead of sparkling.
	float gust = 0.4 + texture(noise_tex, p * 0.0021 + 0.003 * TIME).r;
	w *= 0.34 * wave_strength * gust / (1.0 + dist / calm_distance);
	vec3 n = normalize(vec3(w.x, 1.0, w.y));

	vec3 view = -ray;
	if (view.y < 0.0) {
		n = -n;
	}
	float facing = clamp(dot(n, view), 0.0, 1.0);
	float fresnel = 0.03 + 0.97 * pow(1.0 - facing, 5.0);
	vec3 r = reflect(-view, n);
	vec3 sky = mix(sky_horizon, sky_top, 1.0 - exp(-max(r.y, 0.0) * 5.0));
	float mirror = mirror_amount * (1.0 - smoothstep(mirror_range.x, mirror_range.y, dist));
	if (mirror > 0.0 && view.y > 0.0) {
		vec2 uv = clamp(SCREEN_UV + w * vec2(0.22, 0.38), vec2(0.002), vec2(0.998));
		sky = mix(sky, decode_viewport(texture(reflection_tex, uv).rgb), mirror);
		// More reflective than real water when looking down, so the aircraft's
		// own reflection stays readable as a height cue.
		fresnel = max(fresnel, 0.30 * mirror);
	}
	float spec = pow(max(dot(r, sun_dir), 0.0), 420.0) * 5.0 + pow(max(dot(r, sun_dir), 0.0), 60.0) * 0.25;

	vec3 body = body_color;
	float foam = 0.0;
	float clear = 0.0;
	if (has_shore) {
		float depth = -ground;
		body = mix(body, shallow_color, exp(-depth * 0.45));
		clear = exp(-depth * 1.1);
		// Small breakers washing in, broken up by noise
		float broken = texture(noise_tex, p * 0.09 + vec2(0.02, -0.013) * TIME).r;
		float swash = 0.55 + 0.35 * sin(TIME * 0.7 + texture(noise_tex, p * 0.006).r * 25.0);
		foam = (1.0 - smoothstep(swash * 0.35, swash, depth)) * smoothstep(0.38, 0.62, broken);
		foam *= 1.0 - smoothstep(600.0, 2500.0, dist);
	}
	float ripple = ripple_intensity > 0.0 ? rotor_ripple(p) : 0.0;
	vec3 col = mix(body, sky * 0.9, fresnel) + sun_color * spec;
	ALBEDO = to_albedo(mix(col, vec3(0.80, 0.88, 0.95), max(ripple * 0.65, foam * 0.75)));
	ALPHA = clamp(mix(0.62, 0.30, clear) + fresnel * 0.38 + spec + ripple * 0.4 + foam * 0.6, 0.0, 1.0);
}
