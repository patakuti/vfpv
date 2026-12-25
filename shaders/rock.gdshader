shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/albedo.gdshaderinc"

// Boulders placed by scripts/scatter_field.gd. Instance color = rock color.
// Triplanar in mesh space, so the texture stays fixed to each rock.
uniform sampler2D noise_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float uv_scale = 0.35;
// Same meaning as in foliage.gdshader: rocks grow in over the last
// fade_width meters before fade_far instead of popping up.
uniform vec3 viewer_pos;
uniform float fade_far = 150.0;
uniform float fade_width = 60.0;

varying vec3 tri_pos;
varying vec3 tri_weight;
varying float up;

void vertex() {
	vec3 a = abs(NORMAL);
	tri_pos = VERTEX * uv_scale * vec3(1.0, -1.0, 1.0);
	tri_weight = a / dot(a, vec3(1.0));
	TANGENT = normalize(vec3(a.y + a.z, 0.0, -a.x));
	BINORMAL = normalize(vec3(0.0, a.x + a.z, -a.y));
	up = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz).y;
	float d = distance(MODEL_MATRIX[3].xyz, viewer_pos);
	VERTEX *= 1.0 - smoothstep(fade_far - fade_width, fade_far, d);
}

vec3 triplanar(sampler2D tex) {
	return texture(tex, tri_pos.xy).rgb * tri_weight.z
		+ texture(tex, tri_pos.xz).rgb * tri_weight.y
		+ texture(tex, tri_pos.zy * vec2(-1.0, 1.0)).rgb * tri_weight.x;
}

void fragment() {
	vec3 grain = triplanar(noise_tex);
	// Alpha = 1 - snow cover, which settles on the upper side.
	float snow = (1.0 - COLOR.a) * smoothstep(0.35, 0.65, up + (grain.r - 0.5) * 0.6);
	ALBEDO = to_albedo(mix(COLOR.rgb * grain, vec3(0.60, 0.64, 0.70), snow));
	NORMAL_MAP = triplanar(normal_tex);
	NORMAL_MAP_DEPTH = 1.2;
	ROUGHNESS = 0.95;
	SPECULAR = 0.2;
}
