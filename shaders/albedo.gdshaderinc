// Converts a linear color for assignment to ALBEDO or EMISSION.
//
// Measured on Godot 4.6.1: the Compatibility renderer applies sRGB-to-linear
// to whatever a spatial shader writes to ALBEDO (lit and unshaded alike),
// while Forward+ takes it as linear. Without this, dark colors come out
// several times too dark on Web/Android.
vec3 to_albedo(vec3 linear_color) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 c = max(linear_color, vec3(0.0));
	return mix(pow(c, vec3(1.0 / 2.4)) * 1.055 - 0.055, c * 12.92, lessThan(c, vec3(0.0031308)));
#else
	return linear_color;
#endif
}

// Linear color from a SubViewport texture sampled WITHOUT the source_color
// hint: measured on 4.6.1, Compatibility ignores that hint for viewport
// textures, so decoding by hand is the only way to match both renderers.
vec3 decode_viewport(vec3 srgb) {
	return mix(pow((srgb + 0.055) / 1.055, vec3(2.4)), srgb / 12.92, lessThan(srgb, vec3(0.04045)));
}
