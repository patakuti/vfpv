extends Node3D

const SolarPosition = preload("res://scripts/solar_position.gd")
const StageEnvironment = preload("res://scripts/stage_environment.gd")
const WaterEffects = preload("res://scripts/water_effects.gd")
const ScatterField = preload("res://scripts/scatter_field.gd")

var _env: StageEnvironment
var _scatter: ScatterField

func _ready() -> void:
	_adjust_light_for_renderer()
	_env = StageEnvironment.new()
	add_child(_env)
	_env.setup($WorldEnvironment, $DirectionalLight3D, [$Player.fpv_camera, $Player.follow_camera] as Array[Camera3D])
	_env.level_changed.connect(_on_level_changed)
	for cam in [$Player.fpv_camera, $Player.follow_camera]:
		cam.cull_mask = WaterEffects.ALL_LAYERS & ~WaterEffects.LAYER_MIRROR_ONLY
	_scatter = ScatterField.new()
	_scatter.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_scatter)
	$RealTerrainManager.scenery_leaving.connect(_scatter.stop)

	var player = $Player
	var vi_input = $Player/ViInput
	var hud = $HUD
	hud.setup(player, vi_input)
	$Player/LowAltitudeParticles.water_providers = [$TerrainManager, $CanyonManager, $RealTerrainManager] as Array[Node]
	var post_process = $PostProcess
	post_process.setup(player)
	player.post_process = post_process
	player.main = self
	var auto_pilot = $Player/AutoPilot
	auto_pilot.setup(player)
	player.auto_pilot = auto_pilot
	var sfx = $SFX
	sfx.setup(player)
	player.sfx = sfx

	SettingsManager.apply_to_game(player, self)
	hud.show_startup()

func _adjust_light_for_renderer() -> void:
	# Workaround for godotengine/godot#90259:
	# Compatibility renderer makes shadowed lights overbright due to
	# sRGB multipass rendering. Disable shadows to avoid white surfaces.
	if RenderingServer.get_rendering_device() == null:
		$DirectionalLight3D.shadow_enabled = false

func set_quality(level: String) -> void:
	if level not in ["low", "mid", "high", "auto"]:
		return
	_env.set_quality(level)
	$TubeManager.set_quality(level)
	$RealTerrainManager.set_quality(level)

# Resolved quality level for the realistic stages (see stage_environment.gd).
func _on_level_changed(level: String) -> void:
	$TerrainManager.set_quality(level)
	$CanyonManager.set_quality(level)
	$CityManager.set_quality(level)
	$RealTerrainManager.set_scenery_level(level)
	_scatter.set_quality(level)

func switch_stage(stage_name: String) -> void:
	var terrain = $TerrainManager
	var city = $CityManager
	var canyon = $CanyonManager
	var tube = $TubeManager
	var real = $RealTerrainManager
	var player = $Player

	# Real-world stages stay out of this: they swap in _on_real_terrain_ready,
	# until which the current stage keeps its scenery and environment.
	if stage_name in ["terrain", "city", "canyon", "tube"]:
		_scatter.stop()
		_env.apply(stage_name)

	match stage_name:
		"terrain":
			city.deactivate()
			canyon.deactivate()
			tube.deactivate()
			real.deactivate()
			terrain.setup(player)
			terrain.set_sun_direction(_env.sun_direction())
			player.set_spawn(terrain.find_spawn(), Vector3.ZERO)
			_scatter.start(terrain, player, _env.level(), true)
		"city":
			terrain.deactivate()
			canyon.deactivate()
			tube.deactivate()
			real.deactivate()
			var sky: Dictionary = _env.sky_colors()
			city.activate(player, sky["top"], sky["horizon"])
			player.set_spawn(city.spawn_position(), Vector3.ZERO)
			_scatter.start(city, player, _env.level())
		"canyon":
			terrain.deactivate()
			city.deactivate()
			tube.deactivate()
			real.deactivate()
			canyon.setup(player)
			canyon.set_sun_direction(_env.sun_direction())
			var spawn: Array = canyon.find_canyon_spawn()
			player.set_spawn(spawn[0], spawn[1])
			_scatter.start(canyon, player, _env.level(), true)
		"tube":
			terrain.deactivate()
			city.deactivate()
			canyon.deactivate()
			real.deactivate()
			tube.activate(player)
		"fuji", "miyajima", "goldengate", "test_sydney", "towerbridge":
			# Async: tiles are downloaded over the network. The stage swap
			# completes later in _on_real_terrain_ready/_on_real_terrain_failed
			# so the previous stage stays active while loading.
			if real.is_loading():
				return
			real.request_location(stage_name, self)
			return
		_:
			return

	player.altitude_control_scale = 1.0
	player.respawn()

func _on_real_terrain_ready(location_id: String) -> void:
	var real = $RealTerrainManager
	var player = $Player
	$TerrainManager.deactivate()
	$CityManager.deactivate()
	$CanyonManager.deactivate()
	$TubeManager.deactivate()
	real.activate(player)
	_scatter.stop()
	_env.apply(location_id)

	var loc: Dictionary = real.LOCATIONS[location_id]
	if loc.has("lighting"):
		_apply_sunset_lighting(loc["lat"], loc["lon"], loc["lighting"])

	var scenery = real.scenery()
	if scenery:
		var coastal: bool = loc["scenery"] == "coast"
		if coastal:
			var sky: Dictionary = _env.sky_colors()
			scenery.set_sun(_env.sun_direction(), $DirectionalLight3D.light_color, sky["top"], sky["horizon"])
		else:
			scenery.set_sun(_env.sun_direction())
		_scatter.start(scenery, player, _env.level(), coastal)

	player.altitude_control_scale = loc.get("altitude_control_scale", 1.0)
	player.set_spawn(real.get_spawn_position(), real.get_spawn_rotation())
	player.respawn()

func _on_real_terrain_failed(_location_id: String, _reason: String) -> void:
	# Previous stage is untouched; the failure reason is surfaced via
	# RealTerrainManager.status_text, which HUD displays for a few seconds.
	pass

# Points the sun at its real astronomical position for a given date/target
# elevation at the given location (SolarPosition, verified against known
# reference facts — see scripts/solar_position.gd). `lighting` comes from
# RealTerrainManager.LOCATIONS[location_id]["lighting"] — each location picks
# its own date and target elevation (see the comments on each LOCATIONS entry
# for why); this function itself is location-agnostic. The light_color tint
# is an artistic addition on top of the real sun direction, not itself
# measured data.
func _apply_sunset_lighting(lat: float, lon: float, lighting: Dictionary) -> void:
	var utc := Time.get_datetime_dict_from_system(true)
	var sun := SolarPosition.find_evening_elevation(lat, lon, utc["year"], lighting["month"], lighting["day"], lighting["target_elevation_deg"])
	_env.point_sun(float(sun["azimuth_deg"]), float(sun["elevation_deg"]))
	$DirectionalLight3D.light_color = lighting["light_color"]
