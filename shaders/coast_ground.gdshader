shader_type spatial;
render_mode specular_schlick_ggx;
#include "res://shaders/albedo.gdshaderinc"
#include "res://shaders/ground_common.gdshaderinc"

// Ground of the coastal real-world stages (scripts/coast_scenery.gd). The
// meshes are flat grids shared by all blocks; the DEM raises them here, so
// the level of detail can change without rebuilding anything.
uniform sampler2D height_tex : filter_nearest, repeat_disable;       // meters
uniform sampler2D slope_tex : filter_linear_mipmap_anisotropic, repeat_disable;  // Image.bump_map_to_normal_map
// r = forest, g = town, b = scrub/dryness, a = local relief (0.5 = level)
uniform sampler2D cover_tex : filter_linear_mipmap, repeat_disable;
uniform vec2 origin;     // world xz of the map's corner
uniform float cell = 4.0;  // meters per height sample
uniform float skirt = 40.0;
// Vertices inside this rectangle (min.xy, max.xy) sink out of the way of the
// finer patch drawn there.
uniform vec4 hole = vec4(0.0);

// Linear colors: the Compatibility renderer does not convert source_color
// uniforms the way Forward+ does (measured on 4.6.1), so scripts convert.
uniform vec3 grass_a;
uniform vec3 grass_b;
uniform vec3 canopy_a;
uniform vec3 canopy_b;
uniform vec3 scrub_color;
uniform vec3 rock_a;
uniform vec3 rock_b;
uniform vec3 sand_color;
uniform vec3 roof_a;
uniform vec3 roof_b;
uniform float beach_height = 2.0;
uniform float tree_distance = 900.0;  // 0 where no trees are scattered
// Street grid, shared with scripts/town_field.gd
uniform float town_angle = 0.0;
uniform vec2 town_block = vec2(72.0, 54.0);
uniform float street_width = 9.0;
uniform float town_distance = 1500.0;  // real buildings are drawn up to here

varying vec3 world_pos;

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX.x, 0.0, VERTEX.z, 1.0)).xyz;
	ivec2 size = textureSize(height_tex, 0);
	ivec2 px = clamp(ivec2(round((w.xz - origin) / cell - 0.5)), ivec2(0), size - 1);
	float h = texelFetch(height_tex, px, 0).r;
	float drop = VERTEX.y * skirt;  // y = -1 on skirt vertices
	if (CAMERA_POSITION_WORLD.y < 0.0) {
		// The mirror camera must not be blocked by the sea bed or its skirts.
		h = max(h, 0.0);
		drop = 0.0;
	} else if (h < 0.0) {
		// Helps the depth buffer keep the far sea bed under the water.
		float d = distance(w, CAMERA_POSITION_WORLD);
		h -= d * d * 1.2e-5;
	}
	if (w.x > hole.x && w.z > hole.y && w.x < hole.z && w.z < hole.w) {
		h = CAMERA_POSITION_WORLD.y < 0.0 ? 0.0 : h - 150.0;
	}
	VERTEX.y = h + drop;
	NORMAL = vec3(0.0, 1.0, 0.0);
	world_pos = vec3(w.x, h, w.z);
}

float hash21(vec2 p) {
	p = fract(p * vec2(0.1031, 0.1030));
	p += dot(p, p.yx + 33.33);
	return fract((p.x + p.y) * p.x);
}

void fragment() {
	vec3 p = world_pos;
	float dist = length(VERTEX);
	vec2 uv = (p.xz - origin) / (cell * vec2(textureSize(height_tex, 0)));
	vec4 s = texture(slope_tex, uv) * 2.0 - 1.0;
	vec3 n = normalize(vec3(s.x, max(s.z, 0.05), -s.y));
	vec4 cover = texture(cover_tex, uv);
	float relief = cover.a * 2.0 - 1.0;

	float macro = gnoise(p.xz * 0.0011);
	vec2 q = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80)) * p.xz;
	float mid = gnoise(p.xz * 0.0093) * 0.5 + gnoise(q * 0.031) * 0.5;
	mid = clamp((mid - 0.5) * 1.4 + 0.5, 0.0, 1.0);
	float near = 1.0 - smoothstep(70.0, 300.0, dist);
	float fine = near > 0.0 && detail_level > 0 ? mix(0.5, gnoise(q * 0.23), near) : 0.5;
	float mixed = mid * 0.6 + fine * 0.4;

	// Meadow and scrub
	vec3 col = mix(grass_a, grass_b, smoothstep(0.3, 0.7, macro * 0.5 + mid * 0.5)) * (0.60 + mixed * 0.8);
	float scrub = smoothstep(0.35, 0.6, cover.b * 0.75 + mid * 0.5 - 0.15);
	col = mix(col, scrub_color * (0.5 + mixed), scrub);

	// Forest: leaf litter under the real trees, crowns further away
	float crowns = gnoise(q * 0.027) * 0.55 + gnoise(p.xz * 0.071) * 0.45;
	vec3 canopy = mix(canopy_a * 0.62, canopy_b, smoothstep(0.34, 0.66, crowns)) * (0.70 + macro * 0.6);
	vec3 litter = mix(vec3(0.052, 0.038, 0.022), vec3(0.075, 0.074, 0.030), fine);
	float under_trees = 1.0 - smoothstep(tree_distance * 0.35, tree_distance * 0.8 + 0.1, dist);
	float forest = smoothstep(0.25, 0.6, cover.r + (mid - 0.5) * 0.25);
	col = mix(col, mix(canopy, litter, under_trees), forest);

	// Weathered rock on steep ground and exposed knolls
	float cliff = rock_pattern(p, n, near);
	vec3 rock = mix(rock_a, rock_b, smoothstep(0.2, 0.8, cliff)) * (0.8 + macro * 0.4);
	float rocky = smoothstep(0.80, 0.64, n.y + (mid - 0.5) * 0.25) * (1.0 - forest * 0.55);
	col = mix(col, rock, rocky);

	// Towns: streets and yards nearby, a mosaic of roofs far away
	float town = smoothstep(0.3, 0.5, cover.g);
	if (town > 0.0) {
		float ca = cos(town_angle);
		float sa = sin(town_angle);
		vec2 t = vec2(ca * p.x - sa * p.z, sa * p.x + ca * p.z);
		vec2 in_block = mod(t, town_block);
		vec2 edge = min(in_block, town_block - in_block);
		float to_street = min(edge.x, edge.y) - street_width * 0.5;
		float aa = max(fwidth(to_street), 0.05);
		float street = 1.0 - smoothstep(-aa, aa, to_street);
		float walk = (1.0 - smoothstep(1.8 - aa, 1.8 + aa, to_street)) - street;
		vec3 yard = mix(vec3(0.17, 0.16, 0.14), grass_a, step(0.62, hash21(floor(t / vec2(12.0, 27.0)))));
		vec3 ground = mix(yard * (0.7 + mixed * 0.6), vec3(0.052, 0.053, 0.056) * (0.75 + mixed * 0.5), street);
		ground = mix(ground, vec3(0.27, 0.26, 0.245) * (0.8 + fine * 0.4), walk);
		// Dashed center line
		vec2 along = edge.x < edge.y ? in_block.yx : in_block;
		float line = (1.0 - smoothstep(0.07, 0.07 + aa, min(edge.x, edge.y))) * step(3.0, mod(along.x, 7.0));
		ground = mix(ground, vec3(0.62), line * near);
		vec2 lot = floor(t / vec2(12.0, 18.0));
		vec3 roofs = mix(roof_a, roof_b, hash21(lot)) * (0.65 + 0.7 * hash21(lot + 7.0));
		roofs = mix(roofs, ground, street * 0.8);
		ground = mix(ground, mix(roofs, canopy, step(0.86, hash21(lot + 3.0))), smoothstep(town_distance * 0.7, town_distance, dist));
		col = mix(col, ground, town * (1.0 - rocky));
	}

	// Beach, wet at the waterline, darkening below it
	float above = p.y + (mid - 0.5) * 1.0;
	float shore = (1.0 - smoothstep(beach_height * 0.55, beach_height, above)) * smoothstep(0.80, 0.93, n.y);
	vec3 sand = sand_color * (0.78 + mixed * 0.45);
	col = mix(col, sand, shore * (1.0 - town * smoothstep(0.6, 1.2, p.y)));
	float wet = 1.0 - smoothstep(0.1, 0.9, p.y);
	float dark_rock = (1.0 - smoothstep(0.8, 2.6, above)) * (1.0 - smoothstep(0.80, 0.93, n.y));
	col = mix(col, rock_a * 0.35, dark_rock * 0.8);  // tide-stained rock
	col *= mix(1.0, 0.55, wet);
	col *= exp(-max(-p.y, 0.0) * vec3(0.55, 0.22, 0.20));

	// Hollows see less sky
	col *= 1.0 + clamp(relief, -1.0, 0.6) * 0.30;

	float canopy_bump = forest * (1.0 - under_trees);
	float rough = mix(0.45, 1.1, max(rocky, canopy_bump)) * (1.0 - town * 0.75);
	n = detail_bump(p, n, 0.013, rough * 0.35);
	n = detail_bump(p, n, 0.031, rough * mix(0.25, 1.15, canopy_bump) * (1.0 - smoothstep(3000.0, 12000.0, dist)));
	if (detail_level > 0 && near > 0.0) {
		n = detail_bump(p, n, 0.13, rough * 0.6 * near);
	}
	if (detail_level > 1 && dist < 60.0) {
		n = detail_bump(p, n, 0.55, rough * 0.45 * (1.0 - dist / 60.0));
	}

	ALBEDO = to_albedo(col);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(n), 0.0)).xyz);
	ROUGHNESS = mix(0.95, 0.45, wet);
	SPECULAR = mix(0.12, 0.45, wet);
}
