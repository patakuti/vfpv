shader_type spatial;
render_mode specular_schlick_ggx;
#include "res://shaders/albedo.gdshaderinc"
#include "res://shaders/aerial_haze.gdshaderinc"
#include "res://shaders/ground_common.gdshaderinc"

// Mt. Fuji and its surroundings in late February, colored by real elevation. Lighting detail
// comes from a map baked from the full-resolution DEM
// (scripts/mountain_scenery.gd): RG = normal xz, B = local relief (hollow
// < 0.5 < ridge), A = forest edge or water (see mountain_scenery.gd).
uniform sampler2D dem_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec2 dem_origin;   // world xz of the map's corner
uniform float dem_extent;  // meters covered per side
// Coarser map to blend into over the last rim_width meters before this
// map's edge, so the shading has no seam. Unused while rim_width is 0.
uniform sampler2D rim_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec2 rim_origin;
uniform float rim_extent = 1.0;
uniform float rim_width = 0.0;
uniform float edge_range = 900.0;
uniform float edge_zero = 0.42;
// Real trees stand above this band and within tree_distance.
uniform float forest_bottom = 1000.0;
uniform float forest_full = 1300.0;
uniform float tree_distance = 900.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 p = world_pos;
	float dist = length(VERTEX);
	vec4 dem = texture(dem_tex, (p.xz - dem_origin) / dem_extent);
	if (rim_width > 0.0) {
		vec2 inside = min(p.xz - dem_origin, dem_origin + dem_extent - p.xz);
		dem = mix(texture(rim_tex, (p.xz - rim_origin) / rim_extent), dem, smoothstep(0.0, rim_width, min(inside.x, inside.y)));
	}
	vec3 n = vec3(dem.r * 2.0 - 1.0, 0.0, dem.g * 2.0 - 1.0);
	n.y = sqrt(max(1.0 - dot(n.xz, n.xz), 0.02));
	float relief = dem.b * 2.0 - 1.0;
	float water = smoothstep(0.90, 0.97, dem.a);
	float below = (dem.a - edge_zero) * edge_range;  // meters below the tree line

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
	vec3 fields = mix(vec3(0.17, 0.145, 0.085), vec3(0.27, 0.235, 0.165), field) * (0.7 + mixed * 0.6);
	// Late February: leafless broadleaf woods between cedar and cypress plantations
	vec3 woods = mix(vec3(0.024, 0.042, 0.022), vec3(0.105, 0.085, 0.065), smoothstep(0.42, 0.58, mid * 0.6 + macro * 0.4)) * (0.7 + mixed * 0.6);
	float flat_land = smoothstep(0.955, 0.992, n.y) * smoothstep(0.42, 0.58, mid * 0.5 + macro * 0.5) * smoothstep(1250.0, 850.0, p.y);
	vec3 col = mix(woods, fields, flat_land);
	// Subalpine fir, with a belt of bare larch just below the tree line
	float subalpine = smoothstep(1450.0, 1750.0, p.y + (mid - 0.5) * 300.0);
	col = mix(col, vec3(0.007, 0.012, 0.010) * (0.4 + mixed * 1.2), subalpine);
	float belt = 1.0 - smoothstep(30.0, 230.0, below + (mid - 0.5) * 200.0);
	col = mix(col, vec3(0.105, 0.080, 0.060) * (0.55 + mixed * 0.8), belt * 0.85);
	// Under the real trees nearby, show the forest floor instead of canopy
	float floor_seen = (1.0 - smoothstep(tree_distance * 0.35, tree_distance * 0.8, dist)) * (1.0 - flat_land) * smoothstep(forest_bottom, forest_full, p.y);
	col = mix(col, mix(vec3(0.030, 0.036, 0.017), vec3(0.072, 0.052, 0.030), smoothstep(0.35, 0.65, small * 0.5 + fine * 0.5)), floor_seen);

	// Volcanic scoria: dark grey-brown, redder in patches, streaked downhill
	float bare = 1.0 - smoothstep(-25.0, 25.0, below + (small - 0.5) * 60.0);
	vec3 scoria = mix(vec3(0.062, 0.050, 0.047), vec3(0.165, 0.130, 0.115), mixed);
	scoria = mix(scoria, vec3(0.165, 0.085, 0.062) * (0.6 + mixed * 0.8), smoothstep(0.52, 0.70, macro * 0.5 + mid * 0.5) * 0.5);
	float cliff = rock_pattern(p, n, near);
	float rocky = smoothstep(0.80, 0.66, n.y + (small - 0.5) * 0.2);
	scoria = mix(scoria, mix(vec3(0.085, 0.075, 0.070), vec3(0.27, 0.24, 0.22), cliff), rocky);
	scoria *= vec3(0.64, 0.70, 0.76);  // damp
	col = mix(col, scoria, bare);

	// Snow deepens with altitude, starts lower on north slopes, and shows
	// only in part where a forest canopy covers it.
	float floor_snow = smoothstep(1350.0, 1950.0, p.y - n.z * 350.0 + (mid - 0.5) * 500.0 + (small - 0.5) * 220.0);
	floor_snow *= mix(0.01 + 0.05 * mixed * mixed + 0.45 * mixed * smoothstep(2050.0, 2550.0, p.y), 1.0, max(floor_seen, flat_land));
	// Above the trees the west wind scours ribs down to the scoria and fills
	// the hollows; less rock shows toward the summit.
	vec2 wind = mat2(vec2(0.7071, 0.7071), vec2(-0.7071, 0.7071)) * p.xz;
	float drift = mix(gnoise(wind * vec2(0.021, 0.0042)), 0.5, smoothstep(700.0, 4000.0, dist));
	float exposed = relief * 1.25 + (mid - 0.5) * 0.9 + (small - 0.5) * 0.6 + (drift - 0.5) * 0.9
		- n.x * 0.30 + n.z * 0.15 - (p.y - 2550.0) / 1250.0 * 0.45;
	float open_snow = 1.0 - smoothstep(0.10, 0.42, exposed);
	float snow = mix(floor_snow, open_snow, bare);
	snow *= smoothstep(0.50, 0.68, n.y + (cliff - 0.5) * 0.22 + smoothstep(3200.0, 3700.0, p.y) * 0.05);
	// Wind crust: long ripples, readable at speed from a few meters up
	float ripple = near > 0.0 ? mix(0.5, gnoise(wind * vec2(0.19, 0.036)), near) : 0.5;
	vec3 snow_col = vec3(0.60, 0.645, 0.71) * (0.84 + (ripple - 0.5) * 0.60 + (drift - 0.5) * 0.34);
	col = mix(col, snow_col, snow);

	// Lakes
	col = mix(col, vec3(0.018, 0.055, 0.085), water);

	float rough = mix(0.9, 0.38 + 0.30 * near, snow) * (1.0 - water * 0.92);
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
