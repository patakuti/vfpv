shader_type spatial;
render_mode cull_back;
#include "res://shaders/albedo.gdshaderinc"

// Weathered materials for landmarks (static geometry, patterned in world
// space along the structure's own axes).
uniform sampler2D noise_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D detail_normal_tex : filter_linear_mipmap_anisotropic, repeat_enable;
// 0 lacquered timber, 1 riveted painted steel, 2 stone blocks, 3 slate / bark
// roofing, 4 asphalt, 5 plain paint, 6 bare rough concrete
uniform int kind = 5;
uniform vec3 color = vec3(0.2);       // linear, see coast_ground.gdshader
uniform vec3 worn_color = vec3(0.07);  // linear
uniform float wear : hint_range(0.0, 1.0) = 0.4;
uniform float roughness = 0.6;
uniform float metallic = 0.0;
uniform float yaw = 0.0;          // turns the pattern to the structure's axes
uniform vec2 block = vec2(1.1, 0.45);  // stone or plate size, meters
uniform float tide = -100.0;      // below this height: dark, wet, weedy

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

float hash(vec2 p) {
	p = fract(p * vec2(0.1031, 0.1030));
	p += dot(p, p.yx + 33.33);
	return fract((p.x + p.y) * p.x);
}

void fragment() {
	vec3 wn = normalize(world_normal);
	mat2 turn = mat2(vec2(cos(yaw), sin(yaw)), vec2(-sin(yaw), cos(yaw)));
	vec3 p = vec3(turn * world_pos.xz, world_pos.y).xzy;
	vec3 n = vec3(turn * wn.xz, wn.y).xzy;
	// Surface coordinates on the dominant plane
	vec2 uv = p.zy;
	if (abs(n.y) > 0.7) {
		uv = p.xz;
	} else if (abs(n.z) > abs(n.x)) {
		uv = p.xy;
	}
	float px = max(max(fwidth(uv.x), fwidth(uv.y)), 0.0005);

	float broad = texture(noise_tex, uv * 0.031).r;
	float streak = texture(noise_tex, vec2(uv.x * 0.23, uv.y * 0.021)).r;
	float fine = texture(noise_tex, uv * 0.37).r;
	vec3 col = color * (0.72 + 0.34 * broad + 0.20 * streak);
	float rough = roughness;
	vec3 bump = vec3(0.0);
	vec2 dn = texture(detail_normal_tex, uv * 0.31).xy - 0.5;
	float bump_amount = 0.25;
	float worn = smoothstep(0.52, 0.72, streak * 0.55 + fine * 0.45) * wear;

	if (kind == 0) {
		// Grain and drying cracks along the timber
		vec2 g = abs(n.y) > 0.7 ? uv.yx : uv;
		bool lying = false;
		float grain = texture(noise_tex, vec2(g.x * 1.7, g.y * 0.06)).r;
		float crack = smoothstep(0.70, 0.76, texture(noise_tex, vec2(g.x * 0.9, g.y * 0.045) + 0.37).r) * (1.0 - smoothstep(0.02, 0.08, px));
		col *= 0.80 + 0.36 * grain;
		col *= 1.0 - 0.65 * crack;
		worn *= 1.1;
	} else if (kind == 1) {
		// Plates with seams and rows of rivets
		vec2 g = uv / block;
		vec2 f = fract(g);
		vec2 w = px / block;
		vec2 seam = 1.0 - smoothstep(vec2(0.0), vec2(0.012) + w, min(f, 1.0 - f));
		float resolved = 1.0 - smoothstep(0.03, 0.14, px);
		col *= 1.0 - 0.45 * max(seam.x, seam.y) * (1.0 - smoothstep(0.10, 0.6, px));
		vec2 e = min(f, 1.0 - f) * block;
		vec2 r = vec2(e.x < e.y ? e.x - 0.11 : e.y - 0.11, fract((e.x < e.y ? uv.y : uv.x) / 0.19) * 0.19 - 0.095);
		float rivet = (1.0 - smoothstep(0.025, 0.040, length(r))) * resolved;
		col *= 1.0 + 0.30 * rivet;
		col *= 0.93 + 0.14 * hash(floor(g));
		bump_amount = 0.08;
	} else if (kind == 2) {
		// Courses of dressed stone with staggered joints
		float row = floor(uv.y / block.y);
		vec2 g = vec2(uv.x / block.x + 0.5 * mod(row, 2.0) + hash(vec2(row, 1.0)) * 0.3, uv.y / block.y);
		vec2 f = fract(g);
		vec2 e = min(f, 1.0 - f) * block;
		float joint = 1.0 - smoothstep(0.012, 0.028 + px, min(e.x, e.y));
		float resolved = 1.0 - smoothstep(0.08, 0.45, px);
		col *= mix(1.0, 0.78 + 0.42 * hash(floor(g)), resolved);
		col *= 1.0 - 0.55 * joint * resolved;
		bump_amount = 0.5;
	} else if (kind == 3) {
		float row = floor(uv.y / 0.30);
		float lap = fract(uv.y / 0.30);
		float resolved = 1.0 - smoothstep(0.04, 0.22, px);
		col *= mix(1.0, (0.70 + 0.4 * lap) * (0.80 + 0.4 * hash(vec2(floor(uv.x / 0.26 + 0.5 * mod(row, 2.0)), row))), resolved);
	} else if (kind == 4) {
		col *= 0.75 + 0.5 * fine;
		bump_amount = 0.35;
	} else if (kind == 6) {
		col *= 0.80 + 0.3 * fine;
		bump_amount = 0.5;
	}
	col = mix(col, worn_color * (0.7 + 0.6 * fine), worn);
	rough = mix(rough, 0.92, worn);
	// Rain washes dirt down from ledges and leaves the undersides dark.
	col *= mix(0.72, 1.0, smoothstep(-0.9, 0.1, n.y));

	float below = 1.0 - smoothstep(tide - 0.35, tide + 0.45, world_pos.y + (fine - 0.5) * 0.9);
	vec3 weed = mix(vec3(0.030, 0.034, 0.018), vec3(0.17, 0.16, 0.13), smoothstep(0.55, 0.7, fine));
	col = mix(col, weed, below * 0.85);
	rough = mix(rough, 0.55, below);

	// Tilt along the pattern plane, then back to world space
	vec3 t = abs(n.y) > 0.7 ? vec3(dn.x, 0.0, dn.y) : (abs(n.z) > abs(n.x) ? vec3(dn.x, dn.y, 0.0) : vec3(0.0, dn.y, dn.x));
	n = normalize(n + t * bump_amount * (1.0 - smoothstep(0.05, 0.5, px)));
	vec3 out_n = vec3(n.xz * turn, n.y).xzy;  // v * M = transpose(M) * v
	ALBEDO = to_albedo(col);
	METALLIC = metallic * (1.0 - worn);
	ROUGHNESS = rough;
	SPECULAR = 0.45;
	NORMAL = normalize((VIEW_MATRIX * vec4(out_n, 0.0)).xyz);
}
