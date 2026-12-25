shader_type spatial;
render_mode cull_back, diffuse_burley;
#include "res://shaders/albedo.gdshaderinc"

// All buildings: boxes and roofs drawn as MultiMesh instances of unit meshes
// (scripts/building_library.gd). The facade is computed here in meters from
// the instance's own scale, so one box serves every size.
//   COLOR           = wall / roof color (linear)
//   INSTANCE_CUSTOM = style, random 0-1, floor height in m, ground floor (1 = shops)
// Styles: 0 plastered wall with separate windows, 1 brick with sash windows,
//   2 concrete with window bands, 3 glass curtain wall, 4 pitched tiled roof,
//   5 plain (roof equipment, parapets, plinths), 6 narrow stone piers
uniform sampler2D noise_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 sky_top = vec3(0.10, 0.27, 0.62);
uniform vec3 sky_horizon = vec3(0.64, 0.75, 0.86);
uniform float glass_light = 1.0;  // brightness of what windows reflect
uniform int detail_level = 2;

varying vec3 local_pos;    // meters, y up from the base
varying vec3 face_normal;  // world space
varying flat vec3 size;
varying flat vec3 local_normal;
varying flat vec4 info;
varying vec3 world_pos;

void vertex() {
	size = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	local_pos = VERTEX * size;
	local_normal = NORMAL;
	info = INSTANCE_CUSTOM;
	face_normal = normalize(mat3(MODEL_MATRIX) * (NORMAL / (size * size)));
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float hash(vec2 p) {
	p = fract(p * vec2(0.1031, 0.1030));
	p += dot(p, p.yx + 33.33);
	return fract((p.x + p.y) * p.x);
}

// 1 inside [lo, hi], antialiased over the pixel footprint w
float band(float x, float lo, float hi, float w) {
	return clamp((x - lo) / w + 0.5, 0.0, 1.0) * clamp((hi - x) / w + 0.5, 0.0, 1.0);
}

// What a pane mirrors: sky above, a jagged skyline of other buildings below.
vec3 mirrored_city(vec3 r, float seed) {
	float az = atan(r.x, r.z) * 7.0 + seed * 5.0;
	float skyline = 0.05 + 0.30 * hash(vec2(floor(az), 3.0)) * (0.5 + 0.5 * hash(vec2(floor(az * 2.7), 9.0)));
	vec3 sky = mix(sky_horizon, sky_top, 1.0 - exp(-max(r.y, 0.0) * 3.5));
	vec3 other = mix(vec3(0.10, 0.11, 0.13), vec3(0.24, 0.23, 0.22), hash(vec2(floor(az), 5.0)));
	return mix(other, sky, smoothstep(skyline - 0.02, skyline + 0.02, r.y));
}

void fragment() {
	int style = int(info.x + 0.5);
	float seed = info.y;
	vec3 n = normalize(face_normal);
	vec3 wall = COLOR.rgb;
	vec3 col = wall;
	float rough = 0.88;
	float glass = 0.0;
	vec3 room = vec3(0.0);
	float dist = length(VERTEX);
	vec3 bump = vec3(0.0);

	if (style == 4) {
		// Courses of tiles following the slope
		float along = abs(local_normal.z) > abs(local_normal.x) ? local_pos.x : local_pos.z;
		float up = local_pos.y / max(sqrt(1.0 - n.y * n.y), 0.2);
		float w = max(fwidth(up), 0.001);
		float course = fract(up / 0.32);
		float grid = 1.0 - smoothstep(0.02, 0.2, w);
		col *= mix(1.0, 0.62 + 0.45 * course, grid);
		col *= mix(1.0, 0.86 + 0.28 * hash(vec2(floor(along / 0.30), floor(up / 0.32))), grid);
		col *= 0.75 + 0.5 * texture(noise_tex, local_pos.xz * 0.05 + seed).r;
		if (abs(n.y) < 0.05) {
			col = vec3(0.42, 0.39, 0.34) * (0.8 + 0.3 * seed);  // gable wall
		}
	} else if (local_normal.y < -0.5) {
		// Underside: plain panels with open joints
		vec2 g = abs(fract(local_pos.xz / 2.4) - 0.5) * 2.4;
		float w = max(fwidth(local_pos.x) + fwidth(local_pos.z), 0.005);
		float joint = smoothstep(1.17 - w, 1.17 + w, max(g.x, g.y)) * (1.0 - smoothstep(0.1, 0.8, w));
		col = mix(vec3(0.30, 0.30, 0.29), wall, style == 5 ? 1.0 : 0.25) * (1.0 - 0.4 * joint);
	} else if (abs(local_normal.y) > 0.5) {
		// Flat roof: gravel, patched, with a parapet around the edge
		vec2 e = size.xz * 0.5 - abs(local_pos.xz);
		float edge = min(e.x, e.y);
		float patches = texture(noise_tex, local_pos.xz * 0.045 + seed * 3.0).r;
		col = mix(vec3(0.17, 0.165, 0.155), vec3(0.34, 0.33, 0.31), patches * 0.7 + seed * 0.3);
		if (style != 5) {
			float w = max(fwidth(edge), 0.01);
			float parapet = 1.0 - smoothstep(0.45 - w, 0.45 + w, edge);
			col = mix(col * mix(0.55, 1.0, smoothstep(0.45, 1.5, edge)), wall * 0.9, parapet);
		} else {
			col = wall * 0.9;
		}
	} else {
		bool on_x = abs(local_normal.x) > 0.5;
		float width = on_x ? size.z : size.x;
		float u = (on_x ? local_pos.z : local_pos.x) + width * 0.5;
		float v = local_pos.y;
		float side = on_x ? 0.0 : 1.0;
		float grime = texture(noise_tex, vec2(u * 0.11 + seed * 7.0, v * 0.016)).r;
		float cloudy = texture(noise_tex, vec2(u, v) * 0.027 + seed).r;
		col *= 0.72 + grime * 0.32 + cloudy * 0.24;
		col *= mix(0.72, 1.0, smoothstep(0.0, 2.5, v));  // splash zone

		if (style == 1 && detail_level > 0) {
			float w = max(fwidth(v), 0.0005);
			float show = 1.0 - smoothstep(0.012, 0.05, w);
			if (show > 0.0) {
				float row = floor(v / 0.075);
				vec2 b = vec2(fract(u / 0.225 + 0.5 * mod(row, 2.0)), fract(v / 0.075));
				float joint = 1.0 - band(b.x, 0.03, 0.97, w * 4.0) * band(b.y, 0.09, 0.91, w * 13.0);
				vec3 brick = col * (0.78 + 0.45 * hash(vec2(floor(u / 0.225 + 0.5 * mod(row, 2.0)), row)));
				col = mix(col, mix(brick, vec3(0.36, 0.34, 0.31), joint * 0.8), show);
			}
		}

		if (style != 5) {
			float floor_h = max(info.z, 2.4);
			float bay = style == 3 ? 1.5 : (style == 2 ? 3.6 : (style == 6 ? 1.9 : 2.7));
			bay = width / max(round(width / bay), 1.0);
			float ground_h = info.w > 0.5 ? 4.2 : 0.0;
			bool shop = info.w > 0.5 && v < ground_h;
			float floors = max(round((size.y - ground_h) / floor_h), 1.0);
			floor_h = (size.y - ground_h) / floors;
			vec2 g = shop ? vec2(u / (width / max(round(width / 5.0), 1.0)), v / ground_h) : vec2(u / bay, (v - ground_h) / floor_h);
			vec2 id = floor(g);
			vec2 f = fract(g);
			vec2 w = max(fwidth(g), vec2(0.0005));
			// Window opening within one bay, as fractions
			vec4 o = vec4(0.27, 0.73, 0.26, 0.80);
			if (style == 1) { o = vec4(0.29, 0.71, 0.22, 0.80); }
			if (style == 2) { o = vec4(0.03, 0.97, 0.32, 0.86); }
			if (style == 3) { o = vec4(0.025, 0.975, 0.02, 0.98); }
			if (style == 6) { o = vec4(0.22, 0.78, 0.12, 0.90); }
			if (shop) { o = vec4(0.05, 0.95, 0.06, 0.76); }
			float in_range = shop || id.y < floors ? 1.0 : 0.0;
			float win = band(f.x, o.x, o.y, w.x) * band(f.y, o.z, o.w, w.y) * in_range;
			// Too small to resolve: the average coverage instead of moire
			float average = (o.y - o.x) * (o.w - o.z) * in_range;
			float blur = smoothstep(0.35, 0.9, max(w.x, w.y));
			win = mix(win, average, blur);

			float r1 = hash(id + vec2(seed * 91.0, side * 17.0));
			float r2 = hash(id * 1.7 + vec2(seed * 37.0, side * 5.0));
			// Frame, mullion and sill
			vec2 in_win = (f - o.xz) / (o.yw - o.xz);
			float frame = 1.0 - band(in_win.x, 0.05, 0.95, w.x * 2.0) * band(in_win.y, 0.04, 0.96, w.y * 2.0);
			if (style <= 1) {
				frame = max(frame, band(in_win.y, 0.48, 0.53, w.y * 2.0));
				frame = max(frame, band(in_win.x, 0.48, 0.52, w.x * 2.0));
			}
			frame *= 1.0 - blur;
			float sill = band(f.y, o.z - 0.05, o.z, w.y) * band(f.x, o.x - 0.03, o.y + 0.03, w.x) * (style <= 1 && !shop ? 1.0 : 0.0);
			// The reveal throws a shadow at the top of the pane.
			float reveal = style == 3 ? 1.0 : mix(0.45, 1.0, smoothstep(1.0, 0.80, in_win.y));

			room = mix(vec3(0.018, 0.020, 0.024), vec3(0.10, 0.085, 0.065), r1 * r1);
			if (r2 > 0.62 && style != 3) {
				// Blind or curtain drawn part of the way
				float drawn = step(1.0 - (r2 - 0.62) * 2.2, in_win.y);
				room = mix(room, vec3(0.40, 0.38, 0.34) * (0.6 + 0.4 * r1), drawn * (1.0 - blur));
			}
			if (style == 3) {
				// Spandrel panels hide the floor slabs
				float slab = 1.0 - band(f.y, 0.0, 0.76, w.y);
				room = mix(room, wall * 0.25, slab * (1.0 - blur) * 0.8);
				col = wall * 0.7;
			}
			room *= reveal;
			col = mix(col, vec3(0.50, 0.49, 0.46), sill * 0.6 * (1.0 - blur));
			glass = win * (1.0 - frame * 0.85);
			vec3 frame_col = style <= 1 && seed > 0.35 ? vec3(0.55, 0.54, 0.51) : vec3(0.06, 0.062, 0.068);
			col = mix(col, frame_col, win * frame);
			// Panes are never perfectly aligned with each other.
			bump = (vec3(r1, r2, fract(r1 * 7.0)) - 0.5) * 0.030 * (1.0 - blur);
			if (style == 2) {
				col *= 1.0 - 0.35 * band(f.y, 0.86, 0.92, w.y) * (1.0 - blur);
			}
		}
	}

	vec3 view = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	vec3 gn = normalize(n + bump);
	vec3 refl = reflect(-view, gn);
	float fresnel = mix(style == 3 ? 0.34 : 0.10, 1.0, pow(1.0 - clamp(dot(view, gn), 0.0, 1.0), 5.0));
	vec3 mirror = mirrored_city(refl, seed) * glass_light;
	if (style == 3) {
		mirror *= mix(vec3(1.0), wall * 2.2, 0.55);
	}
	ALBEDO = to_albedo(mix(col, room * (1.0 - fresnel), glass));
	// Reflections carry their own light.
	EMISSION = to_albedo(mirror * fresnel * glass);
	ROUGHNESS = mix(rough, 0.08, glass);
	SPECULAR = mix(0.2, 0.6, glass);
	NORMAL = normalize((VIEW_MATRIX * vec4(mix(n, gn, glass), 0.0)).xyz);
}
