shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled;
#include "res://shaders/albedo.gdshaderinc"

// Engine exhaust of a rival craft: a hot flame that turns into a long light
// trail. UV.y = 0 at the nozzle .. 1 at the tail end.
uniform vec3 color = vec3(0.1, 0.5, 1.0);  // linear
uniform float seed = 0.0;
uniform float strength = 1.0;

void vertex() {
	// The tail whips about a little.
	float t = UV.y;
	VERTEX.x += sin(TIME * 9.0 + t * 7.0 + seed * 30.0) * 0.16 * t * t;
	VERTEX.y += cos(TIME * 7.3 + t * 6.0 + seed * 17.0) * 0.12 * t * t;
}

void fragment() {
	float t = UV.y;
	float facing = abs(dot(normalize(NORMAL), VIEW));
	float body = pow(facing, 1.6);
	float flame = exp(-t * 16.0);
	float shock = 0.75 + 0.25 * cos(t * 260.0 - TIME * 30.0);  // shock diamonds
	float tail = pow(1.0 - t, 2.2) * (0.80 + 0.20 * sin(t * 40.0 - TIME * 26.0 + seed * 9.0));
	vec3 col = mix(color, vec3(1.0), flame * body) * (flame * 3.0 * shock + tail * 0.75);
	ALBEDO = to_albedo(col * body * strength);
}
