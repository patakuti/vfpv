shader_type spatial;
render_mode specular_schlick_ggx;
#include "res://shaders/albedo.gdshaderinc"
#include "res://shaders/ground_common.gdshaderinc"

// Vertex COLOR holds weights, not a color (scripts/terrain_manager.gd):
//   r = arid canyon, g = mountain, b = forest density, a = 1 away from rivers
uniform float water_level = 0.0;
uniform float snow_line = 150.0;
// Beyond the scattered trees the ground itself takes the canopy's color.
uniform float tree_distance = 900.0;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	// The reflection camera (water_effects.gd) sits below the water. Pull the
	// river bed up to the surface there so it can't block the view.
	if (CAMERA_POSITION_WORLD.y < water_level) {
		VERTEX.y = max(VERTEX.y, water_level);
	}
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = NORMAL;  // chunks are never rotated
}

void fragment() {
	vec3 p = world_pos;
	vec3 n = normalize(world_normal);
	float dist = length(VERTEX);
	float arid = COLOR.r;
	float mountain = COLOR.g;
	float forest = COLOR.b;

	float macro = gnoise(p.xz * 0.0013);
	float mid = gnoise(p.xz * 0.017);
	float fine = 0.5;
	float near = 1.0 - smoothstep(60.0, 260.0, dist);
	if (detail_level > 0 && near > 0.0) {
		fine = mix(0.5, gnoise(p.xz * 0.23), near);
	}
	float mixed = mid * 0.6 + fine * 0.4;

	// Meadow, drier where the macro noise says so
	vec3 grass = mix(vec3(0.085, 0.145, 0.035), vec3(0.235, 0.245, 0.075), smoothstep(0.3, 0.7, macro * 0.6 + mid * 0.4));
	grass *= 0.55 + mixed * 0.9;
	// Forest floor nearby, canopy color far away
	vec3 floor_col = mix(vec3(0.075, 0.065, 0.035), vec3(0.09, 0.11, 0.04), fine);
	vec3 canopy = mix(vec3(0.022, 0.048, 0.016), vec3(0.075, 0.115, 0.03), smoothstep(0.3, 0.7, gnoise(p.xz * 0.045)));
	floor_col = mix(floor_col, canopy, smoothstep(tree_distance * 0.35, tree_distance * 0.8, dist));
	vec3 col = mix(grass, floor_col, smoothstep(0.25, 0.65, forest + (mid - 0.5) * 0.3));

	// Desert floor
	vec3 sand = mix(vec3(0.42, 0.23, 0.11), vec3(0.56, 0.36, 0.19), mixed);
	float arid_w = smoothstep(0.3, 0.7, arid + (mid - 0.5) * 0.5);
	col = mix(col, sand, arid_w);

	// Bare rock on slopes
	float cliff = rock_pattern(p, n, near);
	float rocky = smoothstep(0.86, 0.70, n.y + (mid - 0.5) * 0.28);
	vec3 rock = mix(vec3(0.115, 0.108, 0.10), vec3(0.29, 0.275, 0.25), smoothstep(0.2, 0.8, cliff));
	// Layered red sandstone in the canyons
	float layer = p.y * 0.055 + macro * 1.5 + cliff * 0.25;
	float bands = gnoise(vec2(layer, 0.37)) * 0.7 + gnoise(vec2(layer * 3.7, 0.11)) * 0.3;
	vec3 strata = mix(vec3(0.27, 0.085, 0.04), vec3(0.60, 0.33, 0.17), smoothstep(0.34, 0.66, bands));
	strata *= 0.65 + cliff * 0.7;
	rock = mix(rock, strata, arid_w);
	col = mix(col, rock, rocky);

	// Alpine zone: grass thins into scree, then snow on whatever is not steep
	float alt = p.y + (mid - 0.5) * 50.0 + (macro - 0.5) * 40.0;
	float alpine = smoothstep(80.0, 135.0, alt) * (1.0 - arid_w);
	vec3 scree = mix(vec3(0.15, 0.14, 0.125), vec3(0.33, 0.315, 0.285), mixed);
	col = mix(col, scree, alpine * (1.0 - rocky));
	float snow = smoothstep(snow_line - 18.0, snow_line + 18.0, alt) * smoothstep(0.58, 0.76, n.y + (cliff - 0.5) * 0.3) * (1.0 - arid_w);
	col = mix(col, vec3(0.58, 0.63, 0.70) * (0.88 + fine * 0.2), snow);

	// Gravel shore, wet at the waterline, darkening with depth below it
	float above = p.y - water_level + (mid - 0.5) * 2.2;
	vec3 gravel = mix(vec3(0.17, 0.155, 0.13), vec3(0.38, 0.35, 0.29), fine);
	float shore = 1.0 - smoothstep(1.0, 3.2, above);
	col = mix(col, gravel, shore);
	float wet = 1.0 - smoothstep(0.0, 0.9, p.y - water_level);
	col *= mix(1.0, 0.5, wet);
	float depth = max(water_level - p.y, 0.0);
	col = mix(vec3(0.012, 0.045, 0.05), col, exp(-depth * 0.75));

	// Bumps: decimeter grain nearby, meter-scale lumps further out
	float rough = mix(0.35, 1.1, max(rocky, alpine * 0.6)) * (1.0 - snow * 0.65);
	n = detail_bump(p, n, 0.011, rough * 0.55);
	if (detail_level > 0 && near > 0.0) {
		n = detail_bump(p, n, 0.09, rough * 0.7 * near);
	}
	if (detail_level > 1 && dist < 60.0) {
		n = detail_bump(p, n, 0.55, rough * 0.5 * (1.0 - dist / 60.0));
	}

	ALBEDO = to_albedo(col);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(n), 0.0)).xyz);
	ROUGHNESS = mix(0.95, mix(0.45, 0.65, 1.0 - wet), max(wet, snow * 0.6));
	SPECULAR = mix(0.15, 0.45, max(wet, snow * 0.5));
}
