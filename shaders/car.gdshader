shader_type spatial;
#include "res://shaders/albedo.gdshaderinc"

// Traffic (scripts/traffic.gd). Each instance drives along its own local +Z
// on the GPU: INSTANCE_CUSTOM = start fraction, path length, speed, 2 = endless lane.
// UV.x = part: 0 body, 1 glass, 2 tire, 3 headlight, 4 tail light
varying float part;

void vertex() {
	float len = INSTANCE_CUSTOM.y;
	float along = fract(INSTANCE_CUSTOM.x + TIME * INSTANCE_CUSTOM.z / len) * len;
	VERTEX.z += along;
	// Shrink at both ends of the path instead of blinking out.
	float s = INSTANCE_CUSTOM.w > 1.0 ? 1.0 : smoothstep(0.0, 6.0, along) * (1.0 - smoothstep(len - 6.0, len, along));
	VERTEX = vec3(VERTEX.x * s, VERTEX.y * s, VERTEX.z);
	part = UV.x;
}

void fragment() {
	vec3 col = COLOR.rgb;
	float rough = 0.28;
	vec3 glow = vec3(0.0);
	if (part > 3.5) {
		col = vec3(0.25, 0.01, 0.01);
		glow = vec3(0.35, 0.01, 0.005);
	} else if (part > 2.5) {
		col = vec3(0.6);
		glow = vec3(0.45, 0.43, 0.38);
	} else if (part > 1.5) {
		col = vec3(0.018);
		rough = 0.9;
	} else if (part > 0.5) {
		col = vec3(0.02, 0.025, 0.03);
		rough = 0.06;
	}
	ALBEDO = to_albedo(col);
	EMISSION = to_albedo(glow);
	ROUGHNESS = rough;
	SPECULAR = 0.6;
}
