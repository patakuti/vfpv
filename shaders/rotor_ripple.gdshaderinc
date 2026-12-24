// Rotor-downwash ripple, shared by every water shader: one wave source per
// rotor (water_effects.gd updates these every frame from player.gd's
// get_ripple_source_positions()), summed into a single interference
// wavefront rather than 4 separate rings. A clearer "how close am I" cue
// than particles alone, since it appears at the exact point on the water
// below the aircraft.
uniform vec2 rotor_pos_xz[4];
uniform float ripple_intensity : hint_range(0.0, 1.0) = 0.0;
uniform float ripple_radius : hint_range(1.0, 30.0) = 10.0;

// 0 = calm, 1 = full foam crest
float rotor_ripple(vec2 p) {
	// Sum the 4 rotors' waves first (so they constructively/destructively
	// interfere like real overlapping downwash), then shape the result once.
	// Wavenumber 6.3 -> wavelength 2*PI/6.3 =~ 1.0m.
	float wave_sum = 0.0;
	float falloff_max = 0.0;
	for (int i = 0; i < 4; i++) {
		float dist = distance(p, rotor_pos_xz[i]);
		float falloff = 1.0 - smoothstep(0.0, ripple_radius, dist);
		wave_sum += sin(dist * 6.3 - TIME * 7.0) * falloff;
		falloff_max = max(falloff_max, falloff);
	}
	float rings = pow(clamp(wave_sum * 0.25 * 0.5 + 0.5, 0.0, 1.0), 2.0);
	return rings * falloff_max * ripple_intensity;
}
