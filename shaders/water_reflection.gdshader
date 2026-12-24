shader_type spatial;
render_mode unshaded, cull_back;
#include "res://shaders/rotor_ripple.gdshaderinc"

// Live capture from a mirror camera (real_terrain_manager.gd), matching the
// main camera's FOV/aspect frame-by-frame so SCREEN_UV lines up with it.
uniform sampler2D reflection_tex : filter_linear;
// Base sea color blended in at grazing-away angles (matches SEA_COLOR).
uniform vec4 water_color : source_color = vec4(0.06, 0.22, 0.32, 1.0);
// Reflection strength looking straight down.
uniform float base_reflectivity : hint_range(0.0, 1.0) = 0.45;
// Cap on reflection strength even at the most grazing angles — real water
// never becomes a perfect mirror, and without a cap the sky/sun wash the
// surface out to near-white at the shallow angles typical of low FPV flight.
uniform float max_reflectivity : hint_range(0.0, 1.0) = 0.85;
uniform float fresnel_power : hint_range(0.5, 8.0) = 3.0;
// Dims the captured reflection itself so bright sky/sun highlights don't
// read as a blown-out white sheet; water absorbs and scatters much of what
// it reflects rather than mirroring it at full brightness.
uniform float reflection_darken : hint_range(0.0, 1.0) = 0.65;

uniform vec4 foam_color : source_color = vec4(0.9, 0.95, 1.0, 1.0);

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 reflection = texture(reflection_tex, SCREEN_UV).rgb * reflection_darken;
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = pow(1.0 - facing, fresnel_power);
	float reflect_amount = clamp(base_reflectivity + fresnel * (max_reflectivity - base_reflectivity), 0.0, max_reflectivity);
	vec3 col = mix(water_color.rgb, reflection, reflect_amount);

	float ripple = rotor_ripple(world_pos.xz);
	col = mix(col, foam_color.rgb, clamp(ripple, 0.0, 1.0));

	ALBEDO = col;
}
