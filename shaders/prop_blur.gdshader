shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;
#include "res://shaders/albedo.gdshaderinc"

// A propeller spinning too fast to see: a faint disc, denser where the
// blades cover more of the circle, with soft streaks that drift slowly like
// the strobing a camera records.
uniform vec3 tint : source_color = vec3(0.50, 0.68, 0.76);
uniform float direction = 1.0;

varying vec2 local;

void vertex() {
	local = VERTEX.xz;  // unit disc
}

void fragment() {
	float r = length(local);
	float ang = atan(local.y, local.x);
	float streak = 0.5 + 0.5 * cos(3.0 * (ang + r * 0.5 * direction) + TIME * 9.0 * direction);
	streak = pow(streak, 5.0);
	float coverage = mix(0.28, 0.10, smoothstep(0.15, 1.0, r));
	float rim = smoothstep(0.93, 0.975, r) * 0.17;
	float edge = (1.0 - smoothstep(0.985, 1.0, r)) * smoothstep(0.10, 0.16, r);
	ALBEDO = to_albedo(mix(tint * 0.35, tint, 0.25 + streak * 0.5 + rim));
	ALPHA = (coverage + streak * 0.12 + rim) * edge;
}
