shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
#include "res://shaders/albedo.gdshaderinc"
#include "res://shaders/aerial_haze.gdshaderinc"

// Trees, impostors and grass. Mesh data (scripts/scatter_library.gd):
//   COLOR = baked occlusion/tint * instance color; alpha = 1 - snow cover
//   UV2.x = 1 when the atlas applies (0 = opaque trunk/blade)
//   UV on opaque parts: x > 0 marks bark (x = shade, y = 0 brown .. 1 birch)
//   UV2.y = how much the wind moves this vertex
uniform sampler2D atlas_tex : source_color, filter_linear_mipmap, repeat_disable;
// Set by scatter_field.gd. Not CAMERA_POSITION_WORLD, which is the light's
// own camera during the shadow pass.
uniform vec3 viewer_pos;
// Each plant is shown only while its distance lies in [fade_near, fade_far],
// so the full mesh and its impostor swap per tree, not per cell.
uniform float fade_near = 0.0;
uniform float fade_far = 150.0;
uniform float fade_width = 12.0;
uniform float wind_strength = 0.25;

varying vec3 lit_normal;
varying float textured;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float d = distance(origin, viewer_pos);
	float s = step(fade_near, d) * (1.0 - smoothstep(fade_far - fade_width, fade_far, d));
	VERTEX *= s;

	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float sway = sin(TIME * 1.7 + origin.x * 0.13 + origin.z * 0.11) * 0.6
		+ sin(TIME * 4.3 + world.x * 0.7 + world.z * 0.5) * 0.25;
	world += vec3(0.8, 0.0, 0.6) * sway * wind_strength * UV2.y * s;
	VERTEX = (inverse(MODEL_MATRIX) * vec4(world, 1.0)).xyz;

	textured = UV2.x;
	lit_normal = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 col = COLOR.rgb;
	if (textured > 0.5) {
		vec4 t = texture(atlas_tex, UV);
		// Averaged mip alpha drops below the cutoff and thins trees out with
		// distance; boost it by mip level to keep their coverage.
		vec2 px = UV * vec2(textureSize(atlas_tex, 0));
		float mip = max(0.0, 0.5 * log2(max(dot(dFdx(px), dFdx(px)), dot(dFdy(px), dFdy(px)))));
		if (t.a * (1.0 + mip * 0.35) < 0.5) {
			discard;
		}
		col *= t.rgb;
		// Snow rests on the outer, upper parts, which the atlas and the baked
		// occlusion both paint brightest.
		// Measured on 4.6.1: Compatibility hands over the raw sRGB value of
		// this texture in spite of source_color, so decode it here.
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
		float bright = decode_viewport(t.rgb).r;
#else
		float bright = t.r;
#endif
		float snow = (1.0 - COLOR.a) * smoothstep(0.26, 0.58, bright);
		col = mix(col, vec3(0.60, 0.64, 0.70), snow);
	} else if (UV.x > 0.0) {
		// Bark ignores the instance color, which tints the leaves.
		col = mix(vec3(0.115, 0.080, 0.058), vec3(0.50, 0.47, 0.42), UV.y) * UV.x;
	}
	vec3 air = air_transmittance(length(VERTEX));
	col *= air;
	ALBEDO = to_albedo(col);
	EMISSION = to_albedo(air_light * (1.0 - air));
	// Use the authored (rounded) normal on both faces of a card.
	NORMAL = normalize(lit_normal);
	ROUGHNESS = 0.9;
	BACKLIGHT = col * 0.35 * textured;
}
