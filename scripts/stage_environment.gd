extends Node

# Applies per-stage sky, fog, sunlight and view distance. Stages without a
# profile get back exactly what main.tscn defines (captured in setup()).

const Tex = preload("res://scripts/procedural_textures.gd")

const PROFILES: Dictionary = {
	"terrain": {
		"top": Color(0.10, 0.27, 0.62), "horizon": Color(0.64, 0.75, 0.86),
		"bounce": Color(0.20, 0.22, 0.15), "coverage": 0.45,
		"fog_density": 0.00042, "far": 6000.0,
		"sun_elevation": 38.0, "sun_azimuth": 215.0,
		"sun_color": Color(1.0, 0.94, 0.84), "sun_energy": 1.35, "ambient": 0.85,
	},
	"fuji": {
		"top": Color(0.07, 0.20, 0.52), "horizon": Color(0.66, 0.75, 0.86),
		"bounce": Color(0.52, 0.56, 0.62), "coverage": 0.30,
		"fog_density": 0.000035, "far": 40000.0,
		"sun_color": Color(1.0, 0.94, 0.86), "sun_energy": 1.4, "ambient": 0.8,
		# About 2.5 times real clean air: photos of the whole mountain are
		# taken from 20-50 km away, the stage is flown within ~10 km.
		"air_scatter": Vector3(1.45e-5, 3.4e-5, 8.3e-5),
	},
	"canyon": {
		"top": Color(0.08, 0.25, 0.61), "horizon": Color(0.76, 0.76, 0.76),
		"bounce": Color(0.38, 0.22, 0.13), "coverage": 0.28,
		"fog_density": 0.00022, "far": 6000.0,
		"sun_elevation": 40.0, "sun_azimuth": 238.0,
		"sun_color": Color(1.0, 0.92, 0.79), "sun_energy": 1.5, "ambient": 0.85,
	},
	"city": {
		"top": Color(0.13, 0.29, 0.60), "horizon": Color(0.73, 0.76, 0.80),
		"bounce": Color(0.20, 0.20, 0.20), "coverage": 0.46,
		"fog_density": 0.00085, "far": 5000.0,
		"sun_elevation": 41.0, "sun_azimuth": 214.0,
		"sun_color": Color(1.0, 0.93, 0.82), "sun_energy": 1.5, "ambient": 0.95,
	},
	# Coastal stages: the sun's direction and color come from
	# RealTerrainManager.LOCATIONS[...]["lighting"].
	"miyajima": {
		"top": Color(0.10, 0.25, 0.56), "horizon": Color(0.74, 0.77, 0.80),
		"bounce": Color(0.18, 0.21, 0.20), "coverage": 0.42,
		"fog_density": 0.00007, "far": 30000.0,
		"sun_color": Color(1.0, 0.82, 0.62), "sun_energy": 1.55, "ambient": 0.85,
	},
	"goldengate": {
		"top": Color(0.09, 0.24, 0.58), "horizon": Color(0.74, 0.78, 0.83),
		"bounce": Color(0.18, 0.21, 0.20), "coverage": 0.36,
		"fog_density": 0.00009, "far": 30000.0,
		"sun_color": Color(1.0, 0.84, 0.66), "sun_energy": 1.55, "ambient": 0.85,
	},
	"towerbridge": {
		"top": Color(0.17, 0.30, 0.55), "horizon": Color(0.75, 0.77, 0.79),
		"bounce": Color(0.22, 0.21, 0.19), "coverage": 0.62,
		"fog_density": 0.00016, "far": 20000.0,
		"sun_color": Color(1.0, 0.86, 0.70), "sun_energy": 1.4, "ambient": 0.9,
	},
}
const SUN_SCATTER: float = 0.10

# "auto" quality for the realistic stages: start at mid and follow the frame
# rate. Once it had to step down it never steps up again until the next stage
# switch, so it can't oscillate.
signal level_changed(level: String)
const LEVELS: Array[String] = ["low", "mid", "high"]
const AUTO_FPS_LOW: float = 38.0
const AUTO_FPS_HIGH: float = 57.0
const AUTO_WINDOW: float = 3.0  # seconds to average

var _world_env: WorldEnvironment
var _light: DirectionalLight3D
var _cameras: Array[Camera3D] = []
var _default_env: Environment
var _default_light: Dictionary = {}
var _default_far: float
var _active: String = ""
var _mode: String = "auto"
var _quality: String = "mid"  # resolved level, never "auto"
var _fps_time: float = 0.0
var _fps_frames: int = 0
var _stepped_down: bool = false

func setup(world_env: WorldEnvironment, light: DirectionalLight3D, cameras: Array[Camera3D]) -> void:
	_world_env = world_env
	_light = light
	_cameras = cameras
	_default_env = world_env.environment
	_default_far = cameras[0].far
	for prop in ["transform", "light_color", "light_energy", "shadow_enabled", "directional_shadow_max_distance", "directional_shadow_mode", "shadow_normal_bias"]:
		_default_light[prop] = light.get(prop)

func apply(stage: String) -> void:
	for prop in _default_light:
		_light.set(prop, _default_light[prop])
	_active = stage if PROFILES.has(stage) else ""
	_set_air(PROFILES.get(_active, {}))
	if _active == "":
		_world_env.environment = _default_env
		for cam in _cameras:
			cam.far = _default_far
		return

	var p: Dictionary = PROFILES[_active]
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = preload("res://shaders/realistic_sky.gdshader")
	sky_mat.set_shader_parameter("noise_tex", Tex.noise())
	sky_mat.set_shader_parameter("top_color", p["top"])
	sky_mat.set_shader_parameter("horizon_color", p["horizon"])
	sky_mat.set_shader_parameter("ground_bounce", p["bounce"])
	sky_mat.set_shader_parameter("cloud_coverage", p["coverage"])
	sky_mat.set_shader_parameter("sun_scatter", SUN_SCATTER)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_128

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.tonemap_mode = _default_env.tonemap_mode
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = p["ambient"]
	env.fog_enabled = true
	env.fog_light_color = p["horizon"]
	env.fog_density = p["fog_density"]
	env.fog_sun_scatter = SUN_SCATTER
	env.fog_sky_affect = 0.0  # the sky shader paints the same haze itself
	_world_env.environment = env

	for cam in _cameras:
		cam.far = p["far"]
	_light.light_color = p["sun_color"]
	_light.light_energy = p["sun_energy"]
	if p.has("sun_elevation"):
		point_sun(p["sun_azimuth"], p["sun_elevation"])
	set_quality(_mode)

# Blue haze of clear air, see shaders/aerial_haze.gdshaderinc.
func _set_air(p: Dictionary) -> void:
	var light: Color = p.get("horizon", Color.BLACK).srgb_to_linear()
	RenderingServer.global_shader_parameter_set("air_scatter", p.get("air_scatter", Vector3.ZERO))
	RenderingServer.global_shader_parameter_set("air_light", Vector3(light.r, light.g, light.b))

# Compass azimuth (0=north=-Z, 90=east=+X, clockwise) and elevation, degrees.
func point_sun(azimuth_deg: float, elevation_deg: float) -> void:
	var az := deg_to_rad(azimuth_deg)
	var el := deg_to_rad(elevation_deg)
	var sun_dir := Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el))
	_light.look_at(_light.global_position - sun_dir, Vector3.UP)

func level() -> String:
	return _quality

# {top, horizon} of the active profile
func sky_colors() -> Dictionary:
	return PROFILES[_active]

func sun_direction() -> Vector3:
	return _light.global_transform.basis.z

# mode: "low" / "mid" / "high" / "auto"
func set_quality(mode: String) -> void:
	_mode = mode
	_stepped_down = false
	_fps_time = 0.0
	_fps_frames = 0
	_set_level("mid" if mode == "auto" else mode)

func _set_level(level: String) -> void:
	_quality = level
	_apply_quality()
	level_changed.emit(level)

func _process(delta: float) -> void:
	if _active == "" or _mode != "auto":
		return
	_fps_time += delta
	_fps_frames += 1
	if _fps_time < AUTO_WINDOW:
		return
	var fps := _fps_frames / _fps_time
	_fps_time = 0.0
	_fps_frames = 0
	var i := LEVELS.find(_quality)
	# Phones and browsers (Compatibility renderer) stay at mid or below.
	var top := 2 if RenderingServer.get_rendering_device() else 1
	if fps < AUTO_FPS_LOW and i > 0:
		_stepped_down = true
		_set_level(LEVELS[i - 1])
	elif fps > AUTO_FPS_HIGH and i < top and not _stepped_down:
		_set_level(LEVELS[i + 1])

func _apply_quality() -> void:
	if _active == "":
		return
	# shadow_enabled stays false on the Compatibility renderer, see main.gd.
	_light.shadow_enabled = _default_light["shadow_enabled"] and _quality != "low"
	_light.directional_shadow_max_distance = 420.0 if _quality == "high" else 220.0
	_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if _quality == "high" else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_light.shadow_normal_bias = 2.5
