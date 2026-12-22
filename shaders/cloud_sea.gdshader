shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;
#include "res://shaders/albedo.gdshaderinc"

// Sea of clouds: a few stacked, noise-displaced sheets. Each higher sheet
// keeps only the denser cores, which reads as volume. The terrain height
// texture fades the cloud out before it would cut a hard line into a slope.
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform vec2 height_origin;
uniform float height_extent;
uniform float height_scale;  // meters represented by 1.0 in height_tex
uniform float layer : hint_range(0.0, 1.0) = 0.0;
uniform float thickness = 260.0;
uniform vec3 sun_color : source_color = vec3(1.0, 0.92, 0.80);
uniform vec2 sun_xz = vec2(0.7, 0.7);

varying vec3 world_pos;

float density(vec2 p) {
	p += vec2(6.0, 2.5) * TIME;
	return texture(noise_tex, p * 0.000045).r * 0.62 + texture(noise_tex, p * 0.00019 + 0.4).r * 0.26 + texture(noise_tex, p * 0.00083).r * 0.12;
}

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX.y += layer * thickness * (0.35 + density(w.xz) * 1.3);
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world_pos.xz;
	float d = density(p);
	float cover = smoothstep(0.43 + layer * 0.17, 0.60 + layer * 0.17, d);

	vec2 uv = (p - height_origin) / height_extent;
	float ground = texture(height_tex, uv).r * height_scale;
	float clearance = smoothstep(-20.0, 190.0, world_pos.y - ground);
	vec2 rim = smoothstep(vec2(0.0), vec2(0.12), uv) * smoothstep(vec2(0.0), vec2(0.12), 1.0 - uv);

	// Slopes of the density field that face the sun are brighter.
	float lit = clamp(0.55 + (d - density(p + sun_xz * 420.0)) * 4.5 + layer * 0.25, 0.0, 1.0);
	ALBEDO = to_albedo(mix(vec3(0.46, 0.55, 0.70), sun_color * 0.98, lit));
	// Soften when flying through a sheet.
	float close_fade = smoothstep(15.0, 220.0, length(VERTEX));
	ALPHA = cover * clearance * rim.x * rim.y * close_fade * mix(0.88, 0.5, layer);
}
