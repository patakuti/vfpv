shader_type spatial;
#include "res://shaders/albedo.gdshaderinc"
#include "res://shaders/ground_common.gdshaderinc"

// Streets, sidewalks and block interiors of the City stage, drawn on one
// flat plane. Streets are centered on multiples of `block`; the dimensions
// come from scripts/city_blocks.gd.
uniform vec2 block = vec2(92.0, 74.0);
uniform float street = 13.0;
uniform float walk = 3.5;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float hash(vec2 p) {
	p = fract(p * vec2(0.1031, 0.1030));
	p += dot(p, p.yx + 33.33);
	return fract((p.x + p.y) * p.x);
}

float band(float x, float lo, float hi, float w) {
	return clamp((x - lo) / w + 0.5, 0.0, 1.0) * clamp((hi - x) / w + 0.5, 0.0, 1.0);
}

void fragment() {
	vec2 p = world_pos.xz;
	float dist = length(VERTEX);
	float px = max(max(fwidth(p.x), fwidth(p.y)), 0.001);
	vec2 id = floor(p / block);
	vec2 c = p - id * block;                 // 0 .. block
	vec2 off = min(c, block - c);            // distance to the nearest street axes
	vec2 signed_off = c - block * step(block * 0.5, c);
	float half_street = street * 0.5;
	bool on_z_street = off.x < half_street;  // street running along z
	bool on_x_street = off.y < half_street;

	float broad = gnoise(p * 0.013);
	float mid = gnoise(p * 0.071 + 0.3);
	float fine = mix(0.5, gnoise(p * 0.61), 1.0 - smoothstep(30.0, 140.0, dist));

	// Asphalt: repairs, tire tracks, oil
	vec3 asphalt = vec3(0.050, 0.051, 0.054) * (0.70 + broad * 0.45 + fine * 0.35);
	vec2 patch_id = floor(p / vec2(7.3, 4.9));
	asphalt *= hash(patch_id) > 0.90 ? 0.72 : 1.0;
	float along = on_z_street ? p.y : p.x;
	float across = on_z_street ? signed_off.x : signed_off.y;
	float lane = mod(abs(across), 3.1) - 1.55;
	asphalt *= 1.0 + 0.16 * exp(-pow(abs(abs(lane) - 0.75) * 3.0, 2.0));
	asphalt *= 1.0 - 0.30 * exp(-lane * lane * 6.0) * smoothstep(0.45, 0.75, mid);
	float crack = smoothstep(0.035, 0.0, abs(gnoise(p * 0.11) - 0.5)) * smoothstep(0.55, 0.7, gnoise(p * 0.027));
	asphalt *= 1.0 - 0.5 * crack * (1.0 - smoothstep(0.05, 0.25, px));

	vec3 col = asphalt;
	float paint = 0.0;
	vec3 paint_col = vec3(0.52, 0.52, 0.50);
	bool crossing = on_z_street && on_x_street;
	float from_corner = (on_z_street ? off.y : off.x) - half_street;
	if ((on_z_street || on_x_street) && !crossing) {
		if (from_corner > 0.8 && from_corner < 4.0) {
			paint = band(fract(across / 1.1), 0.25, 0.75, px / 1.1);   // zebra crossing
		} else if (from_corner > 5.0 && from_corner < 5.45) {
			paint = 1.0;                                             // stop line
		} else if (from_corner > 6.5) {
			float center = band(abs(across), 0.09, 0.22, px);
			paint = center;
			paint_col = mix(paint_col, vec3(0.50, 0.33, 0.05), center);
			paint = max(paint, band(abs(across), 3.04, 3.16, px) * step(4.5, mod(along, 9.0)));
		}
		paint *= 0.55 + 0.45 * smoothstep(0.35, 0.6, fine * 0.5 + mid * 0.5);  // worn
	}
	col = mix(col, paint_col, paint);
	float rough = 0.88;

	float into = min(off.x, off.y) - half_street;  // > 0 off the roadway
	if (into > 0.0) {
		// Sidewalk slabs with a granite curb
		vec2 slab = p / 1.5;
		vec2 f = fract(slab);
		vec2 e = min(f, 1.0 - f) * 1.5;
		float joint = 1.0 - smoothstep(0.012, 0.03 + px, min(e.x, e.y));
		float show = 1.0 - smoothstep(0.1, 0.5, px);
		vec3 pave = vec3(0.235, 0.228, 0.215) * (0.72 + 0.20 * hash(floor(slab)) * show + 0.25 * mid + 0.18 * fine);
		pave *= 1.0 - 0.5 * joint * show;
		pave *= 1.0 - 0.35 * smoothstep(0.62, 0.75, gnoise(p * 0.33));  // stains
		vec3 curb = vec3(0.33, 0.32, 0.31) * (0.8 + 0.3 * fine);
		pave = mix(curb, pave, smoothstep(0.22, 0.22 + px, into));
		// Block interiors: courts, parking, service yards or a park lawn
		float inner = smoothstep(walk, walk + px, into);
		float kind = hash(id + 0.5);
		vec3 court = vec3(0.15, 0.145, 0.14) * (0.65 + 0.4 * broad + 0.3 * fine);
		if (kind < 0.09) {  // same test as city_blocks.gd is_park()
			vec2 q = c - block * 0.5;
			vec3 lawn = mix(vec3(0.060, 0.115, 0.030), vec3(0.115, 0.165, 0.050), mid) * (0.7 + 0.6 * fine);
			float path = min(abs(abs(q.x) - abs(q.y) * 1.25), abs(length(q) - 11.0));
			lawn = mix(vec3(0.30, 0.26, 0.20) * (0.8 + 0.3 * fine), lawn, smoothstep(1.4, 1.5 + px, path));
			court = lawn;
		} else if (kind > 0.55) {
			court = mix(court, vec3(0.45), band(fract(p.x / 2.6), 0.0, 0.05, px / 2.6) * step(0.5, fract(p.y / 11.0)) * 0.7);
		}
		col = mix(pave, court, inner);
		rough = 0.92;
	}
	vec3 n = detail_bump(world_pos, vec3(0.0, 1.0, 0.0), 0.35, 0.22 * (1.0 - smoothstep(20.0, 80.0, dist)));
	ALBEDO = to_albedo(col);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(n), 0.0)).xyz);
	ROUGHNESS = mix(rough, 0.5, smoothstep(0.62, 0.8, broad) * 0.5);
	SPECULAR = 0.3;
}
