shader_type spatial;
render_mode specular_schlick_ggx;
#include "res://shaders/albedo.gdshaderinc"
#include "res://shaders/aerial_haze.gdshaderinc"
#include "res://shaders/ground_common.gdshaderinc"

// Mt. Fuji and its surroundings, colored by real elevation. Lighting detail
// comes from a map baked from the full-resolution DEM
// (scripts/mountain_scenery.gd): RG = normal xz, B = local relief (hollow
// < 0.5 < ridge), A = lake/sea, or the forest edge (see edge_range).
uniform sampler2D dem_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec2 dem_origin;   // world xz of the map's corner
uniform float dem_extent;  // meters covered per side
uniform float snow_line = 2950.0;
uniform float tree_line = 2500.0;
// > 0: dem_tex.a holds the forest edge (0.5 = tree line, over this many
// meters) instead of water. Shared with the planted trees.
uniform float edge_range = 0.0;
uniform float tree_distance = 900.0;  // 0 where no trees are scattered

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 p = world_pos;
	float dist = length(VERTEX);
	vec4 dem = texture(dem_tex, (p.xz - dem_origin) / dem_extent);
	vec3 n = vec3(dem.r * 2.0 - 1.0, 0.0, dem.g * 2.0 - 1.0);
	n.y = sqrt(max(1.0 - dot(n.xz, n.xz), 0.02));
	float relief = dem.b * 2.0 - 1.0;
	float water = edge_range > 0.0 ? 0.0 : smoothstep(0.5, 0.8, dem.a);
	float below = edge_range > 0.0 ? (dem.a - 0.5) * edge_range : tree_line - p.y;

	float macro = gnoise(p.xz * 0.00031);
	// Two rotated samples at unrelated scales hide the texture's repeat,
	// which would otherwise show as a carpet pattern from altitude.
	vec2 q = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80)) * p.xz;
	float mid = gnoise(p.xz * 0.0061) * 0.5 + gnoise(q * 0.00143) * 0.5;
	mid = clamp((mid - 0.5) * 1.35 + 0.5, 0.0, 1.0);
	float small = mix(gnoise(q * 0.037), 0.5, smoothstep(600.0, 3500.0, dist));
	float near = 1.0 - smoothstep(80.0, 380.0, dist);
	float fine = near > 0.0 && detail_level > 0 ? mix(0.5, gnoise(p.xz * 0.21), near) : 0.5;
	float mixed = mid * 0.4 + small * 0.35 + fine * 0.25;

	// Lowlands: a patchwork of fields and settlements between woods
	vec2 field_id = floor(p.xz / vec2(210.0, 150.0) + macro * 3.0);
	float field = fract(sin(dot(field_id, vec2(12.9898, 78.233))) * 43758.5453);
	vec3 fields = mix(vec3(0.15, 0.18, 0.065), vec3(0.29, 0.27, 0.17), field) * (0.7 + mixed * 0.6);
	vec3 woods = mix(vec3(0.026, 0.050, 0.020), vec3(0.085, 0.105, 0.035), smoothstep(0.3, 0.7, mixed));
	float flat_land = smoothstep(0.955, 0.992, n.y) * smoothstep(0.42, 0.58, mid * 0.5 + macro * 0.5) * smoothstep(1250.0, 850.0, p.y);
	vec3 col = mix(woods, fields, flat_land);
	// Golden larch belt just below the tree line, dark fir further down
	float belt = 1.0 - smoothstep(30.0, 230.0, below + (mid - 0.5) * 200.0);
	col = mix(col, vec3(0.215, 0.140, 0.038) * (0.55 + mixed * 0.8), belt * 0.85);
	// Under the real trees nearby, show soil instead of canopy
	col = mix(col, mix(vec3(0.030, 0.036, 0.017), vec3(0.072, 0.052, 0.030), smoothstep(0.35, 0.65, small * 0.5 + fine * 0.5)), (1.0 - smoothstep(tree_distance * 0.35, tree_distance * 0.8 + 0.1, dist)) * (1.0 - flat_land));

	// Volcanic scoria: dark grey-brown, redder in patches, streaked downhill
	float bare = 1.0 - smoothstep(-25.0, 25.0, below + (small - 0.5) * 60.0);
	vec3 scoria = mix(vec3(0.062, 0.050, 0.047), vec3(0.165, 0.130, 0.115), mixed);
	scoria = mix(scoria, vec3(0.165, 0.085, 0.062) * (0.6 + mixed * 0.8), smoothstep(0.52, 0.70, macro * 0.5 + mid * 0.5) * 0.5);
	float cliff = rock_pattern(p, n, near);
	float rocky = smoothstep(0.80, 0.66, n.y + (small - 0.5) * 0.2);
	scoria = mix(scoria, mix(vec3(0.085, 0.075, 0.070), vec3(0.27, 0.24, 0.22), cliff), rocky);
	// Low scrub and dry grass thin out over the first ~150 m of open slope
	float scrub = smoothstep(-190.0, -10.0, below) * smoothstep(0.42, 0.60, small * 0.6 + mid * 0.4);
	scoria = mix(scoria, vec3(0.125, 0.105, 0.042) * (0.6 + fine * 0.8), scrub * 0.7);
	col = mix(col, scoria, bare);

	// Snow lingers in gullies well below the solid cap, and slips off ribs
	float snow_alt = p.y - relief * 520.0 + (mid - 0.5) * 330.0 + (small - 0.5) * 150.0;
	float snow = smoothstep(snow_line - 90.0, snow_line + 170.0, snow_alt);
	snow *= smoothstep(0.52, 0.70, n.y + (cliff - 0.5) * 0.22 + smoothstep(3200.0, 3700.0, p.y) * 0.05);
	vec3 snow_col = vec3(0.56, 0.61, 0.69) * (0.93 + (fine - 0.5) * 0.16);
	col = mix(col, snow_col, snow);

	// Lakes
	col = mix(col, vec3(0.018, 0.055, 0.085), water);

	float rough = mix(0.9, 0.38, snow) * (1.0 - water * 0.92);
	float canopy = (1.0 - bare) * (1.0 - flat_land);
	n = detail_bump(p, n, 0.0042, rough * 0.28);
	n = detail_bump(p, n, 0.021, rough * mix(0.30, 0.65, canopy) * (1.0 - smoothstep(1500.0, 7000.0, dist)));
	if (detail_level > 0 && near > 0.0) {
		n = detail_bump(p, n, 0.11, rough * 0.65 * near);
	}
	if (detail_level > 1 && dist < 60.0) {
		n = detail_bump(p, n, 0.60, rough * 0.5 * (1.0 - dist / 60.0));
	}

	vec3 air = air_transmittance(dist);
	ALBEDO = to_albedo(col * air);
	EMISSION = to_albedo(air_light * (1.0 - air));
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(n), 0.0)).xyz);
	ROUGHNESS = mix(mix(0.95, 0.60, snow), 0.12, water);
	SPECULAR = mix(mix(0.12, 0.35, snow), 0.5, water);
}
