// Blue haze of clear air: short wavelengths scatter most, so distant dark
// surfaces turn blue while bright ones (snow) keep their color. Environment
// fog blends toward a single color and can't do this; it is applied on top
// and stands for the whitish haze near the horizon.
// Set per stage by scripts/stage_environment.gd; zero turns the effect off.
global uniform vec3 air_scatter;  // per meter, for red, green and blue
global uniform vec3 air_light;    // linear color of infinitely deep air

vec3 air_transmittance(float dist) {
	return exp(-air_scatter * dist);
}
