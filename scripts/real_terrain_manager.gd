extends Node3D

# Real-world terrain stage: downloads elevation tiles at runtime and builds a
# finite terrain patch around a curated real-world location. Each location
# picks a tile_source ("gsi" by default), which selects the tile URL/zoom and
# the decode/water-detection rules below — the rest of this file (mesh
# building, landmarks, water reflection, etc.) is tile-source-agnostic.
#
# gsi tile format spec (verified against
# https://maps.gsi.go.jp/development/demtile.html):
#   x = R*65536 + G*256 + B
#   x < 8388608        -> h = x * 0.01
#   x == 8388608        -> no data
#   x > 8388608        -> h = (x - 16777216) * 0.01
#   no-data pixel is (128, 0, 0)
#   GSI's DEM only covers land, so a no-data pixel reliably means water.
#
# aws_terrarium tile format spec (Terrarium encoding, see
# https://github.com/tilezen/joerd/blob/master/docs/formats.md):
#   h = R*256 + G + B/256 - 32768
#   Unlike GSI, this dataset carries real bathymetry under water (verified
#   live: mid-channel Golden Gate strait decodes to ~-96m, matching its known
#   depth, not a sentinel value) — so water here is detected by an elevation
#   threshold instead of a no-data pixel code.

const TILE_SIZE: int = 256
const GRID: int = 3  # NxN tiles fetched around the center point

const TILE_SOURCES: Dictionary = {
	"gsi": {
		"url_template": "https://cyberjapandata.gsi.go.jp/xyz/dem_png/%d/%d/%d.png",
		"zoom": 14,
	},
	"aws_terrarium": {
		"url_template": "https://elevation-tiles-prod.s3.amazonaws.com/terrarium/%d/%d/%d.png",
		"zoom": 14,
	},
}

# Sea-level threshold for aws_terrarium's real bathymetry data. 0m is the
# geodetic/tidal datum most terrain sources normalize to; verified live
# against real values (mid-strait ~-96m, shoreline land positive), see
# 02_design.md. May need a small tidal-offset adjustment once the coastline
# is actually rendered for a specific location.
const AWS_TERRARIUM_WATER_LEVEL: float = 0.0

const WaterEffects = preload("res://scripts/water_effects.gd")
const MountainScenery = preload("res://scripts/mountain_scenery.gd")
const CoastScenery = preload("res://scripts/coast_scenery.gd")
const ToriiModel = preload("res://scripts/torii_model.gd")
const ShrineModel = preload("res://scripts/shrine_model.gd")
const GoldenGateModel = preload("res://scripts/golden_gate_model.gd")
const TowerBridgeModel = preload("res://scripts/tower_bridge_model.gd")

const LOCATIONS: Dictionary = {
	"fuji": {
		"name": "Mt. Fuji", "lat": 35.3606, "lon": 138.7274, "tile_source": "gsi",
		# Rendered by mountain_scenery.gd ("mountain") or coast_scenery.gd
		# ("coast"), with wide_zoom tiles (same source, ~62 m/px) as the
		# surrounding landscape. Locations without this key use the plain
		# vertex-colored mesh in this file.
		"scenery": "mountain",
		"wide_zoom": 11,
		# Late-October afternoon: low enough for the ribs and gullies to cast
		# shading, and the season of the first snow and golden larches.
		"lighting": {"month": 10, "day": 25, "target_elevation_deg": 24.0, "light_color": Color(1.0, 0.90, 0.76)},
	},
	"miyajima": {
		"name": "Miyajima (Itsukushima Shrine)",
		# Center point roughly midway between the Otorii and Mt. Misen so a
		# single 3x3 tile patch (~6km) covers both.
		"lat": 34.2886, "lon": 132.3189,
		"tile_source": "gsi",
		"scenery": "coast", "theme": "seto", "wide_zoom": 11,
		"landmarks": [
			# Otorii (Great Torii) coordinates from OpenStreetMap (ODbL,
			# https://www.openstreetmap.org/way/555763409), verified live
			# against the tile server. DEM has no data here (it stands in
			# tidal water), which is exactly why it needs to be added
			# separately from the terrain mesh.
			{"lat": 34.2972999, "lon": 132.3181356, "type": "torii"},
			# Approximate positions (not surveyed), see shrine_model.gd.
			{"lat": 34.2960, "lon": 132.3198, "type": "shrine", "faces": [34.2972999, 132.3181356]},
			{"lat": 34.2965, "lon": 132.3212, "type": "pagoda"},
		],
		# Winter solstice golden hour, tuned (see main.gd _apply_sunset_lighting
		# and 03_plan.md Phase 15-17) so the sun clears Mt. Misen (~535m) from
		# a low, near-sea-level vantage.
		"lighting": {"month": 12, "day": 21, "target_elevation_deg": 25.0, "light_color": Color(1.0, 0.87, 0.70)},
		# Android: halve the altitude control rate for finer low-level flying
		# around the Otorii and the water surface.
		"altitude_control_scale": 0.5,
	},
	"goldengate": {
		"name": "Golden Gate Bridge",
		# Roughly the bridge's midpoint over the strait; a 3x3 tile patch
		# (~6km at zoom 14) comfortably covers the ~2.7km bridge plus both
		# shores. Verified live (Phase 24-1): decodes to real bathymetry
		# (~-96m at mid-channel), not GSI-style "no data".
		"lat": 37.8199, "lon": -122.4783,
		"tile_source": "aws_terrarium",
		"scenery": "coast", "theme": "california", "wide_zoom": 11,
		"landmarks": [
			{
				"type": "golden_gate_bridge",
				# South tower (San Francisco side): OpenStreetMap building
				# (way 1330586852, height=225 tag, close to the official
				# 227m), directly sourced. Verified ~4.3m from the OSM road
				# centerline (Phase 24-4).
				"south_tower": {"lat": 37.8140144, "lon": -122.4778921},
				# North tower (Marin side): no matching OSM feature found.
				# Derived from the south tower + the official main-span
				# length (1280m) + the real bridge bearing measured from OSM
				# road geometry near the south tower (~354.7deg). Cross-
				# checked: lands ~4.4m from the road centerline, matching the
				# south tower's own ~4.3m offset (Phase 24-4).
				"north_tower": {"lat": 37.8254769, "lon": -122.4792333},
			},
		],
		# Placeholder, NOT tuned: unlike Miyajima's 25 deg (tuned against a
		# known ~535m peak actually occluding the sun), there is no
		# landmark-occlusion analysis yet for this stage (the bridge model
		# doesn't exist yet), so this reuses the original pre-Miyajima-tuning
		# default (3 deg = just before sunset) as a neutral starting point.
		# Equinox is used for the date because it's the one astronomically
		# well-defined "no particular reason to pick otherwise" default
		# (sunset is due west at any latitude — already verified in
		# solar_position.gd), unlike Miyajima's winter-solstice date, which
		# was chosen for a documented cultural/photographic reason specific
		# to that shrine. Revisit once the bridge model exists and an actual
		# view can be checked.
		"lighting": {"month": 3, "day": 20, "target_elevation_deg": 24.0, "light_color": Color(1.0, 0.89, 0.74)},
	},
	"test_sydney": {
		"name": "Sydney Harbour Bridge (experimental, terrain fidelity on hold)",
		# Midpoint between the bridge and the Opera House (~700m apart); a
		# 3x3 tile patch (~5.8km at zoom 14) comfortably covers both plus the
		# surrounding harbour and shoreline. Verified live (02_design.md
		# "Phase C"): this area's tiles come from SRTM+GMTED (imagery-sources
		# metadata), not a topobathy dataset, so unlike goldengate the water
		# here has no real depth — it decodes to noisy near-zero values.
		"lat": -33.8546, "lon": 151.2130,
		"tile_source": "aws_terrarium",
		# Raised from the aws_terrarium default (0.0m): live decoding found
		# open-harbour water noise up to +2.3m here (vs. Golden Gate's clean
		# real-bathymetry signal), which would otherwise misclassify small
		# patches of open water as isolated land. Shoreline land measured
		# 21m+, so this has a wide safety margin either way.
		"water_level": 3.0,
		"landmarks": [
			{
				"type": "sydney_harbour_bridge",
				# Both ends of the deck (Cahill Expressway), OpenStreetMap way
				# 142518144, directly sourced (not derived): south end at
				# Dawes Point (https://www.openstreetmap.org/node/1559637897),
				# north end at Milsons Point
				# (https://www.openstreetmap.org/node/929122617). These sit on
				# the bridge's own roadway centerline, so they're used as the
				# arch's springing anchors the same way the Golden Gate
				# towers anchor its cables — actual distance between them
				# (~532m) is used for the arch geometry instead of the
				# official 503m arch-span figure, for the same
				# no-seam-with-real-coordinates reason as goldengate's
				# _golden_gate_geometry.
				"south_anchor": {"lat": -33.8544717, "lon": 151.2095207},
				"north_anchor": {"lat": -33.8502240, "lon": 151.2121728},
			},
			{
				"type": "opera_house",
				# OpenStreetMap relation 9596872 (amenity=arts_centre) center,
				# https://www.openstreetmap.org/relation/9596872, used for
				# ground-height sampling.
				"lat": -33.8571980, "lon": 151.2151234,
				# Two of the relation's own member nodes, offline-selected
				# (02_design.md "Phase C") as the extreme ends of the
				# footprint's long axis (~174m apart, close to the official
				# 183m overall length) — used to compute the building's real
				# heading at runtime via atan2, the same no-guessing approach
				# as the bridge's south/north anchors, instead of hardcoding
				# an offline-measured angle (which would risk a sign/axis
				# mistake between the offline analysis and this project's
				# in-game +Z=south convention).
				"axis_a": {"lat": -33.8579291, "lon": 151.2153359},
				"axis_b": {"lat": -33.8563128, "lon": 151.2150934},
			},
		],
		# Placeholder, NOT tuned (same reasoning as goldengate's lighting:
		# no landmark-occlusion analysis yet since the models don't exist).
		# Southern-hemisphere sun behavior verified live in a standalone
		# Python port of solar_position.gd's NOAA formula (02_design.md
		# "Phase C"): equinox sunset azimuth ~269 deg (due west, same as the
		# northern hemisphere), winter/summer solstices swing the opposite
		# way from Miyajima's northern-hemisphere case, as expected.
		"lighting": {"month": 3, "day": 20, "target_elevation_deg": 24.0, "light_color": Color(1.0, 0.89, 0.74)},
	},
	"towerbridge": {
		"name": "Tower Bridge",
		# OSM's own tourism=attraction node for Tower Bridge, directly
		# sourced (https://www.openstreetmap.org/node/2079674503); a 3x3
		# tile patch (~5.8km at zoom 14) comfortably covers the bridge plus
		# both banks.
		"lat": 51.5055158, "lon": -0.0753665,
		"tile_source": "aws_terrarium",
		"scenery": "coast", "theme": "london", "wide_zoom": 11,
		# No water_level override (unlike test_sydney's 3.0m): live decoding
		# + connected-component analysis of the Thames here (02_design.md
		# "Phase D") found the river's elevation values are cleanly <= 0.0
		# (max 0.0m, median -1.57m) and the adjacent banks cleanly positive
		# (min 0.004m), with only ~1.3% stray "land" pixels inside the river
		# polygon — the aws_terrarium default (0.0m) already classifies this
		# correctly, verified, not assumed.
		"landmarks": [
			{
				"type": "tower_bridge",
				# Tower positions derived from OSM way 378541210 (the bridge
				# deck outline polygon, bridge:structure=suspension,
				# start_date 1894-06-30): the polygon's own vertices step
				# outward at each tower's footprint, so the two vertex pairs
				# nearest each tower were averaged per side. Distance between
				# the two results (~83.2m) is larger than the official 61m
				# central span because these are outer tower-footprint
				# points, not the idealized span between inner tower faces —
				# same real-coordinates-over-official-figure tradeoff as
				# test_sydney's deck-endpoint anchors (02_design.md "Phase D").
				"south_tower": {"lat": 51.50517, "lon": -0.075599},
				"north_tower": {"lat": 51.50586, "lon": -0.075134},
			},
		],
		# Placeholder, NOT tuned (same reasoning as goldengate/test_sydney: no
		# landmark-occlusion analysis yet). London is northern hemisphere, so
		# no southern-hemisphere-style verification is needed (unlike
		# test_sydney).
		"lighting": {"month": 3, "day": 20, "target_elevation_deg": 24.0, "light_color": Color(1.0, 0.89, 0.74)},
	},
}

# Quality presets: downsample factor (source pixels per mesh cell)
const QUALITY_PRESETS: Dictionary = {
	"low": 8,
	"mid": 5,
	"high": 3,
}
const DEFAULT_DOWNSAMPLE: int = 5
const ELEVATION_UNIT: float = 0.01  # meters per DEM PNG encoding step

# Emitted right before the scenery node goes away: whoever reads it from worker
# threads (scatter_field.gd) must stop first.
signal scenery_leaving

var quality_mode: String = "auto"
var status_text: String = ""

var _downsample: int = DEFAULT_DOWNSAMPLE
var _http: HTTPRequest
var _enabled: bool = false
var _loading: bool = false
var _cache: Dictionary = {}  # location_id -> {heights, size, resolution_m}
var _current_location: String = ""
var _static_body: StaticBody3D
var _mesh_instance: MeshInstance3D
var _shared_material: StandardMaterial3D
var _water_mesh_instance: MeshInstance3D
var _water_material: ShaderMaterial
var _water_effects: WaterEffects
var _player: CharacterBody3D
var _spawn_position: Vector3 = Vector3.ZERO
var _spawn_rotation: Vector3 = Vector3.ZERO
var _status_timer: float = 0.0
var _scenery: Node3D  # MountainScenery / CoastScenery, or null for a plain location
var _scenery_level: String = "mid"

func _process(delta: float) -> void:
	if _status_timer > 0.0:
		_status_timer -= delta
		if _status_timer <= 0.0:
			status_text = ""

func _ready() -> void:
	_http = HTTPRequest.new()
	_http.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_http)

	_shared_material = StandardMaterial3D.new()
	_shared_material.vertex_color_use_as_albedo = true
	_shared_material.roughness = 0.85

	_water_material = ShaderMaterial.new()
	_water_material.shader = preload("res://shaders/water_reflection.gdshader")
	_water_material.set_shader_parameter("water_color", SEA_COLOR)
	_water_effects = WaterEffects.new()
	_water_effects.setup(_water_material, is_water_at_world_xz)
	add_child(_water_effects)

func is_loading() -> bool:
	return _loading

func location_name(location_id: String) -> String:
	if LOCATIONS.has(location_id):
		return LOCATIONS[location_id]["name"]
	return location_id

# Provider for scatter_field.gd, or null if this location has no plants.
func scenery() -> Node3D:
	return _scenery

# Resolved quality for locations with scenery (see stage_environment.gd).
# Shader detail follows immediately; mesh density applies on the next load,
# because a rebuild in mid-flight would freeze the game.
func set_scenery_level(level: String) -> void:
	_scenery_level = level
	if _scenery:
		_scenery.set_detail(level)

func set_quality(mode: String) -> void:
	quality_mode = mode
	var factor: int = QUALITY_PRESETS.get(mode, DEFAULT_DOWNSAMPLE)
	if factor != _downsample:
		_downsample = factor
		if _enabled and _current_location != "" and _cache.has(_current_location) and not _scenery:
			_build_mesh(_current_location)

# Kicks off (or reuses a cached) load of the given location, then calls back
# into `main` via _on_real_terrain_ready(location_id) or
# _on_real_terrain_failed(location_id, reason). Async because tiles are
# fetched over the network.
func request_location(location_id: String, main: Node) -> void:
	if _loading or not LOCATIONS.has(location_id):
		return
	if _cache.has(location_id):
		_loading = true
		await _build_location(location_id)
		_loading = false
		main._on_real_terrain_ready(location_id)
		return
	_loading = true
	status_text = "Loading %s terrain..." % location_name(location_id)
	_download_location(location_id, main)

func _download_location(location_id: String, main: Node) -> void:
	var loc: Dictionary = LOCATIONS[location_id]
	var tile_source: String = loc.get("tile_source", "gsi")
	var source: Dictionary = TILE_SOURCES[tile_source]
	var zoom: int = source["zoom"]
	var url_template: String = source["url_template"]
	# aws_terrarium's sea-level threshold, overridable per location: verified
	# live (see 02_design.md "Phase C") that Sydney's tiles come from
	# SRTM+GMTED (no real bathymetry, unlike Golden Gate's NED topobathy) and
	# carry a few meters of water-surface noise (+2.3m observed) that the
	# global 0.0m default would misclassify as isolated land specks in open
	# water. Land there sits at 21m+, so raising the threshold per-location
	# is safe.
	var water_level: float = loc.get("water_level", AWS_TERRARIUM_WATER_LEVEL)

	var center := _latlon_to_tile_f(loc["lat"], loc["lon"], zoom)
	var tx0 := int(floor(center.x)) - GRID / 2
	var ty0 := int(floor(center.y)) - GRID / 2

	var grid_px := GRID * TILE_SIZE
	var heights := PackedFloat32Array()
	heights.resize(grid_px * grid_px)
	var water_mask := PackedByteArray()
	water_mask.resize(grid_px * grid_px)

	var ok := true
	for gy in range(GRID):
		for gx in range(GRID):
			var tx := tx0 + gx
			var ty := ty0 + gy
			var url := url_template % [zoom, tx, ty]
			var err := _http.request(url)
			if err != OK:
				ok = false
				continue
			var result: Array = await _http.request_completed
			var response_code: int = result[1]
			var body: PackedByteArray = result[3]
			if response_code != 200:
				ok = false
				continue
			var img := Image.new()
			if img.load_png_from_buffer(body) != OK:
				ok = false
				continue
			img.convert(Image.FORMAT_RGB8)
			for py in range(TILE_SIZE):
				for px in range(TILE_SIZE):
					var c := img.get_pixel(px, py)
					var ix := gx * TILE_SIZE + px
					var iy := gy * TILE_SIZE + py
					var idx := iy * grid_px + ix
					var h := _decode_height(c, tile_source)
					var is_water := _is_water(c, h, tile_source, water_level)
					# Water cells are flattened to sea level here, at the
					# source, rather than in the mesh builder: gsi's no-data
					# pixels already decode to a hardcoded 0.0 (see
					# _decode_height_gsi), so the water mesh ends up flat "for
					# free" there, but aws_terrarium carries real bathymetry
					# (verified live down to ~-114m in this stage's tile —
					# see 02_design.md "Phase B"), which without this line
					# would make the water mesh follow the seafloor instead
					# of sitting flat at the surface.
					heights[idx] = 0.0 if is_water else h
					water_mask[idx] = 1 if is_water else 0

	if not ok:
		_loading = false
		status_text = "Failed to load %s terrain (network error)" % loc["name"]
		_status_timer = 4.0
		main._on_real_terrain_failed(location_id, status_text)
		return

	_cache[location_id] = {
		"heights": heights,
		"water_mask": water_mask,
		"size": grid_px,
		"resolution_m": _meters_per_pixel(loc["lat"], zoom),
		"zoom": zoom,
		"tx0": tx0,
		"ty0": ty0,
	}
	if loc.has("scenery"):
		# Losing the surroundings is not fatal: fly the main patch without.
		_cache[location_id]["wide"] = await _download_wide_area(loc, tx0, ty0, zoom)
	await _build_location(location_id)
	_loading = false
	status_text = ""
	main._on_real_terrain_ready(location_id)

# Fetches the 3x3 low-zoom tiles around the main patch, all at once. Returns
# {heights, resolution_m, offset_px} or {} if anything is missing.
func _download_wide_area(loc: Dictionary, tx0: int, ty0: int, zoom: int) -> Dictionary:
	var wide_zoom: int = loc["wide_zoom"]
	var scale_factor: int = 1 << (zoom - wide_zoom)
	var wx0: int = (tx0 + GRID / 2) / scale_factor - GRID / 2
	var wy0: int = (ty0 + GRID / 2) / scale_factor - GRID / 2
	var url_template: String = TILE_SOURCES[loc["tile_source"]]["url_template"]
	var bodies: Array = []
	bodies.resize(GRID * GRID)
	var pending := [GRID * GRID]  # array so the lambdas share it
	var requests: Array[HTTPRequest] = []
	for i in range(GRID * GRID):
		var http := HTTPRequest.new()
		http.process_mode = Node.PROCESS_MODE_ALWAYS
		http.timeout = 15.0
		add_child(http)
		requests.append(http)
		http.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
			if result == HTTPRequest.RESULT_SUCCESS and code == 200:
				bodies[i] = body
			pending[0] -= 1)
		if http.request(url_template % [wide_zoom, wx0 + i % GRID, wy0 + i / GRID]) != OK:
			pending[0] -= 1
	while pending[0] > 0:
		await get_tree().process_frame
	for http in requests:
		http.queue_free()

	var size := GRID * TILE_SIZE
	var heights := PackedFloat32Array()
	heights.resize(size * size)
	var water_mask := PackedByteArray()
	water_mask.resize(size * size)
	var tile_source: String = loc["tile_source"]
	var water_level: float = loc.get("water_level", AWS_TERRARIUM_WATER_LEVEL)
	for i in range(bodies.size()):
		var img := Image.new()
		if bodies[i] == null or img.load_png_from_buffer(bodies[i]) != OK:
			push_warning("Wide-area tile %d unavailable; continuing without surroundings" % i)
			return {}
		for py in range(TILE_SIZE):
			for px in range(TILE_SIZE):
				var idx := ((i / GRID) * TILE_SIZE + py) * size + (i % GRID) * TILE_SIZE + px
				var c := img.get_pixel(px, py)
				var h := _decode_height(c, tile_source)
				var is_water := _is_water(c, h, tile_source, water_level)
				heights[idx] = 0.0 if is_water else h
				water_mask[idx] = 1 if is_water else 0
		await get_tree().process_frame  # keep the loading screen responsive
	return {
		"heights": heights,
		"water_mask": water_mask,
		"resolution_m": _meters_per_pixel(loc["lat"], wide_zoom),
		"offset_px": Vector2i(tx0 * TILE_SIZE / scale_factor - wx0 * TILE_SIZE, ty0 * TILE_SIZE / scale_factor - wy0 * TILE_SIZE),
	}

func _build_location(location_id: String) -> void:
	var loc: Dictionary = LOCATIONS[location_id]
	if not loc.has("scenery"):
		_clear_scenery()
		_build_mesh(location_id)
		return
	# Assigned only when finished, so the stage being left stays untouched.
	var data: Dictionary = _cache[location_id]
	var scenery_node: Node3D
	if loc["scenery"] == "coast":
		scenery_node = CoastScenery.new()
		scenery_node.configure(loc["theme"], func(lat: float, lon: float) -> Vector2: return _latlon_to_local_xz(location_id, lat, lon))
		for lm in loc.get("landmarks", []):
			if lm["type"] in ["shrine", "pagoda"]:
				var at := _latlon_to_local_xz(location_id, lm["lat"], lm["lon"])
				scenery_node.add_clearing(at, at + Vector2(0.1, 0.0), 62.0 if lm["type"] == "shrine" else 13.0)
			if lm["type"] == "golden_gate_bridge":
				# No trees on the viaducts and around the tunnel mouths
				var geo := _golden_gate_geometry(location_id, lm)
				var reach: Vector3 = geo["along"] * (GoldenGateModel.SIDE_SPAN + 900.0)
				var from: Vector3 = geo["south_pos"] - reach
				var to: Vector3 = geo["north_pos"] + reach
				scenery_node.add_clearing(Vector2(from.x, from.z), Vector2(to.x, to.z), 24.0)
			if lm["type"] == "tower_bridge":
				# Keep the approach roads and the spawn corridor free of houses.
				var geo := _tower_bridge_geometry(location_id, lm)
				var reach: Vector3 = geo["along"] * (TowerBridgeModel.SIDE_SPAN + TowerBridgeModel.APPROACH)
				var from: Vector3 = geo["south_pos"] - reach
				var to: Vector3 = geo["north_pos"] + reach
				scenery_node.add_clearing(Vector2(from.x, from.z), Vector2(to.x, to.z), 26.0)
				var across: Vector3 = Vector3.UP.cross(geo["along"]) * TowerBridgeModel.VIADUCT_HALF
				for end in [from - geo["along"] * 11.0, to + geo["along"] * 11.0]:
					scenery_node.add_clearing(Vector2(end.x - across.x, end.z - across.z), Vector2(end.x + across.x, end.z + across.z), 24.0)
	else:
		scenery_node = MountainScenery.new()
	scenery_node.visible = false
	add_child(scenery_node)
	await scenery_node.prepare(data, data["wide"])
	_clear_scenery()
	if _static_body:
		_static_body.queue_free()
		_mesh_instance = null
		_water_mesh_instance = null
	_disable_water()
	_current_location = location_id
	_static_body = StaticBody3D.new()
	var max_h: float = scenery_node.build(_scenery_level, _static_body)
	add_child(_static_body)
	_build_landmarks(location_id)
	_scenery = scenery_node
	_scenery.visible = true
	_compute_spawn(location_id, int(data["size"]) + 1, data["resolution_m"], max_h)

func _clear_scenery() -> void:
	if _scenery:
		scenery_leaving.emit()
		_scenery.queue_free()
		_scenery = null

func _disable_water() -> void:
	_water_effects.set_reflecting(false)
	_water_effects.set_player(null)

# Converts a lat/lon into this location's local mesh XZ (meters from the
# NW corner of the fetched tile grid) — the same coordinate space used for
# both the raw and downsampled height grids, regardless of downsample factor.
func _latlon_to_local_xz(location_id: String, lat: float, lon: float) -> Vector2:
	var data: Dictionary = _cache[location_id]
	var tile_f := _latlon_to_tile_f(lat, lon, data["zoom"])
	var tx0: int = data["tx0"]
	var ty0: int = data["ty0"]
	var px: float = (tile_f.x - tx0) * TILE_SIZE
	var pz: float = (tile_f.y - ty0) * TILE_SIZE
	var resolution_m: float = data["resolution_m"]
	return Vector2(px * resolution_m, pz * resolution_m)

func _height_at_local_xz(location_id: String, local_xz: Vector2) -> float:
	var data: Dictionary = _cache[location_id]
	var size: int = data["size"]
	var resolution_m: float = data["resolution_m"]
	var sx: int = clampi(int(round(local_xz.x / resolution_m)), 0, size - 1)
	var sz: int = clampi(int(round(local_xz.y / resolution_m)), 0, size - 1)
	var heights: PackedFloat32Array = data["heights"]
	return heights[sz * size + sx]

# Whether the given world position sits over a water cell of the active
# location. `RealTerrainManager` itself sits at the world origin, so world
# XZ and this location's local mesh XZ are the same coordinate space.
func is_water_at_world_xz(world_pos: Vector3) -> bool:
	if not _enabled or _current_location == "" or not _cache.has(_current_location):
		return false
	if _scenery is CoastScenery:
		return _scenery.is_water_at(world_pos)
	var data: Dictionary = _cache[_current_location]
	var size: int = data["size"]
	var resolution_m: float = data["resolution_m"]
	var sx: int = clampi(int(round(world_pos.x / resolution_m)), 0, size - 1)
	var sz: int = clampi(int(round(world_pos.z / resolution_m)), 0, size - 1)
	var water_mask: PackedByteArray = data["water_mask"]
	return water_mask[sz * size + sx] != 0

func _is_no_data_gsi(c: Color) -> bool:
	var r := int(round(c.r * 255.0))
	var g := int(round(c.g * 255.0))
	var b := int(round(c.b * 255.0))
	return r == 128 and g == 0 and b == 0

func _decode_height_gsi(c: Color) -> float:
	var r := int(round(c.r * 255.0))
	var g := int(round(c.g * 255.0))
	var b := int(round(c.b * 255.0))
	if r == 128 and g == 0 and b == 0:
		return 0.0  # no-data fallback (e.g. coastline edge) — also sea, see water_mask
	var x := (r << 16) + (g << 8) + b
	if x < 8388608:
		return x * ELEVATION_UNIT
	elif x == 8388608:
		return 0.0  # NA sentinel (formula boundary case)
	else:
		return float(x - 16777216) * ELEVATION_UNIT

func _decode_height_terrarium(c: Color) -> float:
	var r := int(round(c.r * 255.0))
	var g := int(round(c.g * 255.0))
	var b := int(round(c.b * 255.0))
	return float(r * 256 + g) + float(b) / 256.0 - 32768.0

func _decode_height(c: Color, tile_source: String) -> float:
	if tile_source == "aws_terrarium":
		return _decode_height_terrarium(c)
	return _decode_height_gsi(c)

# Water detection is tile-source-specific: gsi flags water via a no-data
# pixel code (its DEM only covers land), aws_terrarium via an elevation
# threshold (it carries real bathymetry — or, for sources without it like
# Sydney's SRTM+GMTED tiles, a noisy near-zero value — see the file-level
# comment above and the per-location water_level override in LOCATIONS).
func _is_water(c: Color, h: float, tile_source: String, water_level: float) -> bool:
	if tile_source == "aws_terrarium":
		return h <= water_level
	return _is_no_data_gsi(c)

func _latlon_to_tile_f(lat: float, lon: float, zoom: int) -> Vector2:
	var n := pow(2.0, zoom)
	var lat_rad := deg_to_rad(lat)
	var fx := (lon + 180.0) / 360.0 * n
	var fy := (1.0 - log(tan(lat_rad) + 1.0 / cos(lat_rad)) / PI) / 2.0 * n
	return Vector2(fx, fy)

func _meters_per_pixel(lat: float, zoom: int) -> float:
	return 156543.03392804097 * cos(deg_to_rad(lat)) / pow(2.0, zoom)

func activate(player: CharacterBody3D) -> void:
	_enabled = true
	_player = player
	if _static_body:
		_static_body.visible = true
	_water_effects.set_player(player if _water_mesh_instance else null)
	if _scenery is CoastScenery:
		_scenery.activate(player)

func deactivate() -> void:
	_enabled = false
	_clear_scenery()
	if _static_body:
		_static_body.queue_free()
		_static_body = null
		_mesh_instance = null
		_water_mesh_instance = null
	_disable_water()

func get_spawn_position() -> Vector3:
	return _spawn_position

func get_spawn_rotation() -> Vector3:
	return _spawn_rotation

func _height_color(h: float, max_h: float, location_id: String) -> Color:
	var low := Color(0.30, 0.42, 0.20)   # forested base
	var mid := Color(0.45, 0.38, 0.30)   # bare rock
	var high := Color(0.92, 0.92, 0.95)  # snow/rim
	var t: float = clamp(h / maxf(max_h, 1.0), 0.0, 1.0)
	if t < 0.6:
		return low.lerp(mid, t / 0.6)
	return mid.lerp(high, (t - 0.6) / 0.4)

const SEA_COLOR: Color = Color(0.04, 0.15, 0.22)  # flat sea color for no-data (ocean) cells
const SLOPE_SHADE_STRENGTH: float = 0.45  # how dark steep faces get vs. flat ground
const RELIEF_CONTRAST: float = 0.06       # brightness change per meter of local relief
const RELIEF_CLAMP: float = 6.0           # cap relief before shading (avoid blown-out spikes)

# Combines the height gradient with real-geometry-derived shading so gentle
# real-world undulation reads clearly instead of looking like a smooth blob:
#  - slope shading (steep faces darker, ridges/flats brighter), from the
#    smooth vertex normal
#  - local relief contrast (small real bumps brighter, small dips darker),
#    from the height-vs-neighbor-average delta
func _vertex_color(h: float, max_h: float, normal: Vector3, relief: float, location_id: String) -> Color:
	var base := _height_color(h, max_h, location_id)

	var slope_t: float = clamp(1.0 - normal.y, 0.0, 1.0)
	var shadow := Color(0.12, 0.10, 0.09)
	base = base.lerp(shadow, slope_t * SLOPE_SHADE_STRENGTH)

	var relief_clamped: float = clamp(relief, -RELIEF_CLAMP, RELIEF_CLAMP)
	var relief_mult: float = 1.0 + relief_clamped * RELIEF_CONTRAST
	base.r = clamp(base.r * relief_mult, 0.0, 1.0)
	base.g = clamp(base.g * relief_mult, 0.0, 1.0)
	base.b = clamp(base.b * relief_mult, 0.0, 1.0)
	return base

func _build_mesh(location_id: String) -> void:
	if _static_body:
		_static_body.queue_free()
		_static_body = null
		_mesh_instance = null

	_current_location = location_id
	var data: Dictionary = _cache[location_id]
	var src_size: int = data["size"]
	var src: PackedFloat32Array = data["heights"]
	var step: int = _downsample
	var dst_size: int = src_size / step + 1

	var src_water: PackedByteArray = data["water_mask"]
	var resolution_m: float = data["resolution_m"]

	# Max height is measured from the full-resolution data, not the
	# downsampled grid, so the boundary high-res subdivision below (which
	# reads real elevations that downsampling may have skipped) never sees a
	# value above what _vertex_color()'s height ratio was normalized against.
	var max_h: float = -1e9
	for h in src:
		max_h = maxf(max_h, h)

	var heights := PackedFloat32Array()
	heights.resize(dst_size * dst_size)
	var water := PackedByteArray()
	water.resize(dst_size * dst_size)
	for z in range(dst_size):
		for x in range(dst_size):
			var sx: int = mini(x * step, src_size - 1)
			var sz: int = mini(z * step, src_size - 1)
			var src_idx := sz * src_size + sx
			var dst_idx := z * dst_size + x
			heights[dst_idx] = src[src_idx]
			water[dst_idx] = src_water[src_idx]

	var cell_m: float = resolution_m * step

	# Pass 1: smooth per-vertex normals (averaged from adjacent face normals).
	# Real mountains are broad, gently-curved forms — flat per-face normals
	# (one normal per triangle) make that read as faceted/blocky. Smooth
	# normals let the true, gradual slope changes drive the shading instead.
	var normals := PackedVector3Array()
	normals.resize(dst_size * dst_size)
	for z in range(dst_size - 1):
		for x in range(dst_size - 1):
			var idx00 := z * dst_size + x
			var idx10 := idx00 + 1
			var idx01 := idx00 + dst_size
			var idx11 := idx01 + 1
			var v00 := Vector3(x * cell_m, heights[idx00], z * cell_m)
			var v10 := Vector3((x + 1) * cell_m, heights[idx10], z * cell_m)
			var v01 := Vector3(x * cell_m, heights[idx01], (z + 1) * cell_m)
			var v11 := Vector3((x + 1) * cell_m, heights[idx11], (z + 1) * cell_m)
			var n1 := (v01 - v00).cross(v10 - v00).normalized()
			var n2 := (v10 - v11).cross(v01 - v11).normalized()
			normals[idx00] += n1
			normals[idx10] += n1 + n2
			normals[idx01] += n1 + n2
			normals[idx11] += n2
	for i in range(normals.size()):
		normals[i] = normals[i].normalized()

	# Pass 2: local relief (height minus the average of the 4 neighbors).
	# Downsampling flattens a mountain's true small-scale bumps into a
	# smooth-looking blob; this measures each real bump/dip that survived
	# downsampling so it can be pushed back into visibility as shading.
	var relief := PackedFloat32Array()
	relief.resize(dst_size * dst_size)
	for z in range(dst_size):
		for x in range(dst_size):
			var idx := z * dst_size + x
			var xm := maxi(x - 1, 0)
			var xp := mini(x + 1, dst_size - 1)
			var zm := maxi(z - 1, 0)
			var zp := mini(z + 1, dst_size - 1)
			var avg_neighbor: float = (
				heights[z * dst_size + xm] + heights[z * dst_size + xp]
				+ heights[zm * dst_size + x] + heights[zp * dst_size + x]
			) * 0.25
			relief[idx] = heights[idx] - avg_neighbor

	var colors := PackedColorArray()
	colors.resize(dst_size * dst_size)
	for i in range(colors.size()):
		if water[i] != 0:
			colors[i] = SEA_COLOR
		else:
			colors[i] = _vertex_color(heights[i], max_h, normals[i], relief[i], location_id)

	# Quads where every corner is a water cell go to their own flat, unshaded
	# mesh (its own reflective material); quads that are entirely land stay on
	# the shaded land mesh, both using the downsampled grid as before (this is
	# most of the area, so it keeps the original performance). Quads whose
	# underlying full-resolution data is a mix of land and water are the
	# coastline itself — those are rebuilt from the full-resolution source
	# data instead of the downsampled grid, so the coastline's shape doesn't
	# collapse to the mesh's (much coarser) quad grid.
	var land_st := SurfaceTool.new()
	land_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var water_st := SurfaceTool.new()
	water_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var water_quad_count := 0

	for z in range(dst_size - 1):
		for x in range(dst_size - 1):
			var idx00 := z * dst_size + x
			var idx10 := idx00 + 1
			var idx01 := idx00 + dst_size
			var idx11 := idx01 + 1

			var sx0: int = mini(x * step, src_size - 1)
			var sx1: int = mini((x + 1) * step, src_size - 1)
			var sz0: int = mini(z * step, src_size - 1)
			var sz1: int = mini((z + 1) * step, src_size - 1)

			var any_water := false
			var any_land := false
			for bz in range(sz0, sz1 + 1):
				for bx in range(sx0, sx1 + 1):
					if src_water[bz * src_size + bx] != 0:
						any_water = true
					else:
						any_land = true

			if any_water and any_land and sx1 > sx0 and sz1 > sz0:
				water_quad_count += _emit_coastline_block(
					src, src_water, src_size, sx0, sx1, sz0, sz1, resolution_m,
					max_h, location_id, land_st, water_st
				)
				continue

			var v00 := Vector3(x * cell_m, heights[idx00], z * cell_m)
			var v10 := Vector3((x + 1) * cell_m, heights[idx10], z * cell_m)
			var v01 := Vector3(x * cell_m, heights[idx01], (z + 1) * cell_m)
			var v11 := Vector3((x + 1) * cell_m, heights[idx11], (z + 1) * cell_m)

			if any_water:  # all_water (the "any_water and any_land" mixed case is handled above)
				water_quad_count += 1
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v00)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v10)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v01)

				water_st.set_normal(Vector3.UP); water_st.add_vertex(v10)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v11)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v01)
			else:
				land_st.set_color(colors[idx00]); land_st.set_normal(normals[idx00]); land_st.add_vertex(v00)
				land_st.set_color(colors[idx10]); land_st.set_normal(normals[idx10]); land_st.add_vertex(v10)
				land_st.set_color(colors[idx01]); land_st.set_normal(normals[idx01]); land_st.add_vertex(v01)

				land_st.set_color(colors[idx10]); land_st.set_normal(normals[idx10]); land_st.add_vertex(v10)
				land_st.set_color(colors[idx11]); land_st.set_normal(normals[idx11]); land_st.add_vertex(v11)
				land_st.set_color(colors[idx01]); land_st.set_normal(normals[idx01]); land_st.add_vertex(v01)

	var mesh := land_st.commit()

	_static_body = StaticBody3D.new()
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.mesh = mesh
	_mesh_instance.material_override = _shared_material
	_static_body.add_child(_mesh_instance)

	if water_quad_count > 0:
		_water_mesh_instance = MeshInstance3D.new()
		_water_mesh_instance.mesh = water_st.commit()
		_water_mesh_instance.material_override = _water_material
		_static_body.add_child(_water_mesh_instance)
		_water_effects.set_reflecting(true)
	else:
		_water_mesh_instance = null
		_disable_water()

	var col_shape := CollisionShape3D.new()
	var hmap := HeightMapShape3D.new()
	hmap.map_width = dst_size
	hmap.map_depth = dst_size
	hmap.map_data = heights
	col_shape.shape = hmap
	col_shape.position = Vector3((dst_size - 1) * cell_m * 0.5, 0, (dst_size - 1) * cell_m * 0.5)
	col_shape.scale = Vector3(cell_m, 1.0, cell_m)
	_static_body.add_child(col_shape)

	add_child(_static_body)

	_build_landmarks(location_id)
	_compute_spawn(location_id, dst_size, cell_m, max_h)

# How many sub-steps the coastline boundary is supersampled into per native
# DEM pixel. The land/water mask is only known at native-pixel samples, so a
# boundary built directly from it (one sub-quad per pixel) is a staircase of
# ~8m steps. Sampling water_mask's spline-smoothed field (see
# _sample_water_smooth) at a finer step than the pixels it's built from turns
# that staircase into a curve that rounds each pixel corner into an arc,
# instead of just shrinking the steps.
const COASTLINE_SUPERSAMPLE: int = 4

# Rebuilds a downsampled-grid quad whose full-resolution source data (unlike
# its 4 coarse corners) contains both land and water — i.e. an actual stretch
# of coastline that downsampling would otherwise flatten into one of the
# mesh's large axis-aligned quads. Re-triangulates it at native pixel
# resolution first (cheap: one quad per native pixel, same as a normal land
# or water quad) and only spline-supersamples (_emit_coastline_submesh, the
# expensive part) the individual native pixels that themselves straddle land
# and water. Most native pixels inside a "mixed" coarse quad are actually
# uniform — the true coastline is a thin curve, not most of the quad's area —
# so this keeps the expensive step's cost proportional to the coastline's
# real length, instead of to the coarse grid's (quality-dependent) cell size.
# Appends the result straight into the shared land/water SurfaceTools.
# Returns the number of all-water quads/sub-quads emitted (added to the
# caller's water_quad_count).
func _emit_coastline_block(
	src: PackedFloat32Array, src_water: PackedByteArray, src_size: int,
	sx0: int, sx1: int, sz0: int, sz1: int, resolution_m: float, max_h: float,
	location_id: String, land_st: SurfaceTool, water_st: SurfaceTool
) -> int:
	var water_quad_count := 0
	for sz in range(sz0, sz1):
		for sx in range(sx0, sx1):
			var i00 := sz * src_size + sx
			var i10 := sz * src_size + (sx + 1)
			var i01 := (sz + 1) * src_size + sx
			var i11 := (sz + 1) * src_size + (sx + 1)

			var w00: bool = src_water[i00] != 0
			var w10: bool = src_water[i10] != 0
			var w01: bool = src_water[i01] != 0
			var w11: bool = src_water[i11] != 0

			if w00 != w10 or w00 != w01 or w00 != w11:
				# This one native pixel straddles the coastline: refine it
				# with the spline-smoothed supersampled tessellation.
				water_quad_count += _emit_coastline_submesh(
					src, src_water, src_size, sx, sx + 1, sz, sz + 1,
					resolution_m, max_h, location_id, land_st, water_st
				)
				continue

			# Uniform native pixel (the large majority, even inside a "mixed"
			# coarse quad): emit it directly at native resolution, same as
			# the coarse loop's own all-water/all-land fast paths.
			var v00 := Vector3(sx * resolution_m, src[i00], sz * resolution_m)
			var v10 := Vector3((sx + 1) * resolution_m, src[i10], sz * resolution_m)
			var v01 := Vector3(sx * resolution_m, src[i01], (sz + 1) * resolution_m)
			var v11 := Vector3((sx + 1) * resolution_m, src[i11], (sz + 1) * resolution_m)

			if w00:
				water_quad_count += 1
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v00)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v10)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v01)

				water_st.set_normal(Vector3.UP); water_st.add_vertex(v10)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v11)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v01)
			else:
				var n00 := _native_normal(src, src_size, sx, sz, resolution_m)
				var n10 := _native_normal(src, src_size, sx + 1, sz, resolution_m)
				var n01 := _native_normal(src, src_size, sx, sz + 1, resolution_m)
				var n11 := _native_normal(src, src_size, sx + 1, sz + 1, resolution_m)

				var c00 := _vertex_color(src[i00], max_h, n00, _native_relief(src, src_size, sx, sz), location_id)
				var c10 := _vertex_color(src[i10], max_h, n10, _native_relief(src, src_size, sx + 1, sz), location_id)
				var c01 := _vertex_color(src[i01], max_h, n01, _native_relief(src, src_size, sx, sz + 1), location_id)
				var c11 := _vertex_color(src[i11], max_h, n11, _native_relief(src, src_size, sx + 1, sz + 1), location_id)

				land_st.set_color(c00); land_st.set_normal(n00); land_st.add_vertex(v00)
				land_st.set_color(c10); land_st.set_normal(n10); land_st.add_vertex(v10)
				land_st.set_color(c01); land_st.set_normal(n01); land_st.add_vertex(v01)

				land_st.set_color(c10); land_st.set_normal(n10); land_st.add_vertex(v10)
				land_st.set_color(c11); land_st.set_normal(n11); land_st.add_vertex(v11)
				land_st.set_color(c01); land_st.set_normal(n01); land_st.add_vertex(v01)
	return water_quad_count

# Spline-supersamples a single native-pixel cell that straddles land and
# water (called only from _emit_coastline_block, only for such cells).
# Re-triangulates it at COASTLINE_SUPERSAMPLE sub-steps per axis, classifying
# each sub-quad corner from a spline-smoothed reconstruction of the land/
# water mask (see _sample_water_smooth) rather than the raw pixel mask, so
# the boundary follows a smooth curve through the real coastline instead of
# jumping straight from land to water at this pixel's edges. Appends the
# result straight into the shared land/water SurfaceTools. Returns the
# number of all-water sub-quads emitted.
func _emit_coastline_submesh(
	src: PackedFloat32Array, src_water: PackedByteArray, src_size: int,
	sx0: int, sx1: int, sz0: int, sz1: int, resolution_m: float, max_h: float,
	location_id: String, land_st: SurfaceTool, water_st: SurfaceTool
) -> int:
	var sub := COASTLINE_SUPERSAMPLE
	var nx := (sx1 - sx0) * sub
	var nz := (sz1 - sz0) * sub

	# Precompute the spline-smoothed water field and bilinear heights once per
	# grid corner instead of once per sub-quad corner: each interior corner
	# is shared by up to 4 adjacent sub-quads, and _sample_water_smooth in
	# particular (a 16-tap bicubic) is too expensive to redo that many times.
	var gw := nx + 1
	var gh := nz + 1
	var w_grid := PackedFloat32Array()
	w_grid.resize(gw * gh)
	var h_grid := PackedFloat32Array()
	h_grid.resize(gw * gh)
	for jz in range(gh):
		var fz: float = sz0 + float(jz) / sub
		for jx in range(gw):
			var fx: float = sx0 + float(jx) / sub
			var gi := jz * gw + jx
			w_grid[gi] = _sample_water_smooth(src_water, src_size, fx, fz)
			h_grid[gi] = _sample_height_bilinear(src, src_size, fx, fz)

	# Shading (normal/relief) stays pinned to native-pixel resolution rather
	# than following the supersampled geometry: the DEM has no real elevation
	# detail below native-pixel resolution, so shading any finer than that
	# would be inventing detail the source data doesn't have, not revealing
	# it (see _vertex_color's "measured DEM variation, not fabricated" design
	# intent). Precomputed once per native pixel in this block, since many
	# supersampled corners round to the same pixel.
	var nw := sx1 - sx0 + 1
	var nh := sz1 - sz0 + 1
	var normal_grid := PackedVector3Array()
	normal_grid.resize(nw * nh)
	var relief_grid := PackedFloat32Array()
	relief_grid.resize(nw * nh)
	for lz in range(nh):
		for lx in range(nw):
			var ni := lz * nw + lx
			normal_grid[ni] = _native_normal(src, src_size, sx0 + lx, sz0 + lz, resolution_m)
			relief_grid[ni] = _native_relief(src, src_size, sx0 + lx, sz0 + lz)

	var water_subquad_count := 0
	for jz in range(nz):
		for jx in range(nx):
			var gi00 := jz * gw + jx
			var gi10 := gi00 + 1
			var gi01 := gi00 + gw
			var gi11 := gi01 + 1

			var fx0: float = sx0 + float(jx) / sub
			var fz0: float = sz0 + float(jz) / sub
			var fx1: float = fx0 + 1.0 / sub
			var fz1: float = fz0 + 1.0 / sub

			var w00 := w_grid[gi00]; var w10 := w_grid[gi10]; var w01 := w_grid[gi01]; var w11 := w_grid[gi11]
			var h00 := h_grid[gi00]; var h10 := h_grid[gi10]; var h01 := h_grid[gi01]; var h11 := h_grid[gi11]

			var v00 := Vector3(fx0 * resolution_m, h00, fz0 * resolution_m)
			var v10 := Vector3(fx1 * resolution_m, h10, fz0 * resolution_m)
			var v01 := Vector3(fx0 * resolution_m, h01, fz1 * resolution_m)
			var v11 := Vector3(fx1 * resolution_m, h11, fz1 * resolution_m)

			var all_water: bool = w00 >= 0.5 and w10 >= 0.5 and w01 >= 0.5 and w11 >= 0.5
			if all_water:
				water_subquad_count += 1
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v00)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v10)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v01)

				water_st.set_normal(Vector3.UP); water_st.add_vertex(v10)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v11)
				water_st.set_normal(Vector3.UP); water_st.add_vertex(v01)
			else:
				var lx0 := clampi(int(round(fx0)) - sx0, 0, nw - 1)
				var lz0 := clampi(int(round(fz0)) - sz0, 0, nh - 1)
				var lx1 := clampi(int(round(fx1)) - sx0, 0, nw - 1)
				var lz1 := clampi(int(round(fz1)) - sz0, 0, nh - 1)

				var n00 := normal_grid[lz0 * nw + lx0]
				var n10 := normal_grid[lz0 * nw + lx1]
				var n01 := normal_grid[lz1 * nw + lx0]
				var n11 := normal_grid[lz1 * nw + lx1]

				var c00 := SEA_COLOR if w00 >= 0.5 else _vertex_color(h00, max_h, n00, relief_grid[lz0 * nw + lx0], location_id)
				var c10 := SEA_COLOR if w10 >= 0.5 else _vertex_color(h10, max_h, n10, relief_grid[lz0 * nw + lx1], location_id)
				var c01 := SEA_COLOR if w01 >= 0.5 else _vertex_color(h01, max_h, n01, relief_grid[lz1 * nw + lx0], location_id)
				var c11 := SEA_COLOR if w11 >= 0.5 else _vertex_color(h11, max_h, n11, relief_grid[lz1 * nw + lx1], location_id)

				land_st.set_color(c00); land_st.set_normal(n00); land_st.add_vertex(v00)
				land_st.set_color(c10); land_st.set_normal(n10); land_st.add_vertex(v10)
				land_st.set_color(c01); land_st.set_normal(n01); land_st.add_vertex(v01)

				land_st.set_color(c10); land_st.set_normal(n10); land_st.add_vertex(v10)
				land_st.set_color(c11); land_st.set_normal(n11); land_st.add_vertex(v11)
				land_st.set_color(c01); land_st.set_normal(n01); land_st.add_vertex(v01)
	return water_subquad_count

# 1D Catmull-Rom spline segment through 4 control points (p1..p2 is the
# interpolated span, p0/p3 are the neighbors that shape its tangents), t in
# [0, 1].
func _catmull_rom_1d(p0: float, p1: float, p2: float, p3: float, t: float) -> float:
	return 0.5 * (
		2.0 * p1 + (-p0 + p2) * t
		+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t
		+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t * t * t
	)

# Reconstructs the land/water mask as a continuous field via bicubic
# Catmull-Rom interpolation (separable: 1D spline along x, then along z) of
# the native 0/1 pixel mask, and samples it at fractional pixel coordinates
# (fx, fz). A Catmull-Rom spline passes exactly through the original 0/1
# samples, so thresholding this field at 0.5 reproduces the original
# coastline at the sample points while smoothly (and consistently — the
# spline has a single well-defined value at every point) curving between
# them, rounding what would otherwise be square pixel corners into arcs.
# Clamped to [0, 1] because Catmull-Rom can overshoot slightly past a sharp
# 0->1 step (Gibbs-like ringing) right next to the transition.
func _sample_water_smooth(src_water: PackedByteArray, src_size: int, fx: float, fz: float) -> float:
	var ix := int(floor(fx))
	var iz := int(floor(fz))
	var tx := fx - ix
	var tz := fz - iz
	var col := PackedFloat32Array()
	col.resize(4)
	for j in range(4):
		var zz := clampi(iz - 1 + j, 0, src_size - 1)
		var p := PackedFloat32Array()
		p.resize(4)
		for i in range(4):
			var xx := clampi(ix - 1 + i, 0, src_size - 1)
			p[i] = float(src_water[zz * src_size + xx])
		col[j] = _catmull_rom_1d(p[0], p[1], p[2], p[3], tx)
	return clampf(_catmull_rom_1d(col[0], col[1], col[2], col[3], tz), 0.0, 1.0)

# Bilinear height sample at fractional native-pixel coordinates, used only to
# position coastline sub-mesh vertices smoothly between native DEM pixels
# (shading itself still snaps to the nearest native pixel — see
# _emit_coastline_submesh).
func _sample_height_bilinear(src: PackedFloat32Array, src_size: int, fx: float, fz: float) -> float:
	var ix := clampi(int(floor(fx)), 0, src_size - 1)
	var iz := clampi(int(floor(fz)), 0, src_size - 1)
	var ix1 := mini(ix + 1, src_size - 1)
	var iz1 := mini(iz + 1, src_size - 1)
	var tx := clampf(fx - ix, 0.0, 1.0)
	var tz := clampf(fz - iz, 0.0, 1.0)
	var h00: float = src[iz * src_size + ix]
	var h10: float = src[iz * src_size + ix1]
	var h01: float = src[iz1 * src_size + ix]
	var h11: float = src[iz1 * src_size + ix1]
	return lerp(lerp(h00, h10, tx), lerp(h01, h11, tx), tz)

# Per-vertex normal at native pixel resolution, from a central difference of
# the full-resolution source heights (not the smoothed-normal averaging pass
# used for the downsampled grid, which only covers the coarse grid's
# vertices). Used only for the coastline high-res rebuild above, where the
# affected area is a thin strip, so the shading seam against the coarse
# grid's averaged normals is not noticeable in practice.
func _native_normal(src: PackedFloat32Array, src_size: int, sx: int, sz: int, resolution_m: float) -> Vector3:
	var xm := maxi(sx - 1, 0)
	var xp := mini(sx + 1, src_size - 1)
	var zm := maxi(sz - 1, 0)
	var zp := mini(sz + 1, src_size - 1)
	var dx: float = (src[sz * src_size + xp] - src[sz * src_size + xm]) / ((xp - xm) * resolution_m)
	var dz: float = (src[zp * src_size + sx] - src[zm * src_size + sx]) / ((zp - zm) * resolution_m)
	return Vector3(-dx, 1.0, -dz).normalized()

# Native-resolution counterpart of the downsampled grid's relief pass (see
# _build_mesh): height minus the average of the 4 immediate neighbor pixels.
func _native_relief(src: PackedFloat32Array, src_size: int, sx: int, sz: int) -> float:
	var xm := maxi(sx - 1, 0)
	var xp := mini(sx + 1, src_size - 1)
	var zm := maxi(sz - 1, 0)
	var zp := mini(sz + 1, src_size - 1)
	var avg_neighbor: float = (
		src[sz * src_size + xm] + src[sz * src_size + xp]
		+ src[zm * src_size + sx] + src[zp * src_size + sx]
	) * 0.25
	return src[sz * src_size + sx] - avg_neighbor

func _compute_spawn(location_id: String, dst_size: int, cell_m: float, max_h: float) -> void:
	var loc: Dictionary = LOCATIONS[location_id]
	var landmarks: Array = loc.get("landmarks", [])
	for lm in landmarks:
		if lm["type"] == "torii":
			# Approach from the seaward (north) side, elevated, facing south
			# (+Z) toward the torii with the shrine/Mt. Misen behind it —
			# the classic view.
			var xz := _latlon_to_local_xz(location_id, lm["lat"], lm["lon"])
			var base_h := _height_at_local_xz(location_id, xz)
			_spawn_position = Vector3(xz.x, base_h + 60.0, xz.y - 400.0)
			_spawn_rotation = Vector3(0.0, PI, 0.0)
			return
		if lm["type"] == "golden_gate_bridge":
			# Approach from south of the south tower (Pacific/ocean side of
			# the side span), at deck height, facing along the bridge (north)
			# so the flight path runs straight down the span and through
			# both towers' openings — the low-altitude, near-structure flying
			# this project is built around.
			var geo := _golden_gate_geometry(location_id, lm)
			var approach: Vector3 = geo["south_pos"] - geo["along"] * (GoldenGateModel.SIDE_SPAN + 200.0)
			_spawn_position = Vector3(approach.x, GoldenGateModel.DECK_HEIGHT + 22.0, approach.z)
			_spawn_rotation = Vector3(0.0, atan2(geo["along"].x, geo["along"].z) + PI, 0.0)
			return
		if lm["type"] == "sydney_harbour_bridge":
			# Approach from south of the south anchor (Dawes Point side), at
			# deck height, facing along the bridge (north) so the flight path
			# runs through the arch opening — same near-structure-flying idea
			# as the Golden Gate spawn, adapted to a single-span arch instead
			# of two towers with side spans.
			var geo := _sydney_harbour_bridge_geometry(location_id, lm)
			var approach: Vector3 = geo["south_pos"] - geo["along"] * 200.0
			_spawn_position = approach + Vector3(0.0, SHB_DECK_HEIGHT + 40.0, 0.0)
			_spawn_rotation = Vector3(0.0, atan2(geo["along"].x, geo["along"].z) + PI, 0.0)
			return
		if lm["type"] == "tower_bridge":
			# Approach from south of the south tower, at a height inside the
			# open gap between the low-level deck (floor, TowerBridgeModel.DECK_HEIGHT)
			# and the tower's own road archway ceiling (TowerBridgeModel.ARCH_TOP)
			# — the flight path runs straight through both towers' archways
			# (see tower_bridge_model.gd), so the corridor is bounded by that real,
			# human/vehicle-scaled archway, not by the high-level walkway
			# (44m) the way earlier versions assumed.
			var geo := _tower_bridge_geometry(location_id, lm)
			var approach: Vector3 = geo["south_pos"] - geo["along"] * (TowerBridgeModel.SIDE_SPAN + 200.0)
			_spawn_position = Vector3(approach.x, TowerBridgeModel.DECK_HEIGHT + 6.0, approach.z)
			_spawn_rotation = Vector3(0.0, atan2(geo["along"].x, geo["along"].z) + PI, 0.0)
			return

	# Default: spawn above and south of the highest point, facing -Z (north,
	# toward the peak) — GSI tile rows increase southward, so +Z is south.
	var center_x: float = (dst_size - 1) * cell_m * 0.5
	var center_z: float = (dst_size - 1) * cell_m * 0.5
	var offset_z: float = (dst_size - 1) * cell_m * 0.3
	_spawn_position = Vector3(center_x, max_h + 150.0, center_z + offset_z)
	_spawn_rotation = Vector3.ZERO

# Places decorative/gameplay landmarks (currently the Otorii, the Golden
# Gate Bridge, the Sydney Harbour Bridge, the Sydney Opera House, and Tower
# Bridge) that the DEM cannot capture (structures standing in or right at the
# edge of water read as "no data"/near-zero elevation).
func _build_landmarks(location_id: String) -> void:
	var loc: Dictionary = LOCATIONS[location_id]
	for lm in loc.get("landmarks", []):
		match lm["type"]:
			"torii":
				var xz := _latlon_to_local_xz(location_id, lm["lat"], lm["lon"])
				var base_h := _height_at_local_xz(location_id, xz)
				var torii := StaticBody3D.new()
				torii.position = Vector3(xz.x, base_h, xz.y)
				ToriiModel.build(torii)
				_static_body.add_child(torii)
			"shrine":
				var at := _latlon_to_local_xz(location_id, lm["lat"], lm["lon"])
				var toward := (_latlon_to_local_xz(location_id, lm["faces"][0], lm["faces"][1]) - at).normalized()
				var shrine := StaticBody3D.new()
				shrine.position = Vector3(at.x, 0.0, at.y)
				shrine.rotation.y = atan2(toward.x, toward.y)
				ShrineModel.build(shrine, shrine.rotation.y)
				_static_body.add_child(shrine)
			"pagoda":
				var at := _latlon_to_local_xz(location_id, lm["lat"], lm["lon"])
				var pagoda := StaticBody3D.new()
				pagoda.position = Vector3(at.x, _height_at_local_xz(location_id, at), at.y)
				ShrineModel.build_pagoda(pagoda, 0.0)
				_static_body.add_child(pagoda)
			"golden_gate_bridge":
				_add_bridge(GoldenGateModel, _golden_gate_geometry(location_id, lm))
			"sydney_harbour_bridge":
				_build_sydney_harbour_bridge(location_id, lm)
			"opera_house":
				_build_opera_house(location_id, lm)
			"tower_bridge":
				_add_bridge(TowerBridgeModel, _tower_bridge_geometry(location_id, lm))

# Shared geometry for both landmark building (_build_golden_gate_bridge) and
# spawn placement (_compute_spawn): tower positions (base height sampled from
# the DEM, same convention as the Otorii — see the note on _is_water in
# 02_design.md about why these come out near sea level for this stage) and
# the bridge's actual bearing, derived from the two tower positions rather
# than assumed, so geometry stays self-consistent even though the north
# tower's coordinates were themselves derived (see 02_design.md/03_plan.md
# Phase 24-4) — the real computed span_len is used for the cable parabola,
# not GG_MAIN_SPAN_OFFICIAL, so there's no seam between "official" and
# "measured" numbers.
func _golden_gate_geometry(location_id: String, lm: Dictionary) -> Dictionary:
	var s_ll: Dictionary = lm["south_tower"]
	var n_ll: Dictionary = lm["north_tower"]
	var s_xz := _latlon_to_local_xz(location_id, s_ll["lat"], s_ll["lon"])
	var n_xz := _latlon_to_local_xz(location_id, n_ll["lat"], n_ll["lon"])
	var south_pos := Vector3(s_xz.x, _height_at_local_xz(location_id, s_xz), s_xz.y)
	var north_pos := Vector3(n_xz.x, _height_at_local_xz(location_id, n_xz), n_xz.y)
	var delta := north_pos - south_pos
	var span_len: float = Vector2(delta.x, delta.z).length()
	var along := Vector3(delta.x, 0.0, delta.z).normalized()
	var across := Vector3(-along.z, 0.0, along.x)
	return {
		"south_pos": south_pos, "north_pos": north_pos,
		"along": along, "across": across, "span_len": span_len,
	}

# Bridge models use local axes X across, Y up, Z from south to north tower.
func _add_bridge(model: Script, geo: Dictionary) -> void:
	var along: Vector3 = geo["along"]
	var root := StaticBody3D.new()
	var south: Vector3 = geo["south_pos"]
	root.transform = Transform3D(Basis(Vector3.UP.cross(along), Vector3.UP, along), Vector3(south.x, 0.0, south.z))
	var ground := func(p: Vector3) -> float:
		var w: Vector3 = root.transform * p
		return _height_at_local_xz(_current_location, Vector2(w.x, w.z))
	model.build(root, geo["span_len"], atan2(along.x, along.z), ground)
	_static_body.add_child(root)

# Builds a straight box "beam" between two points with the given square
# cross-section thickness, oriented so its long axis (local Z, matching
# BoxMesh.size.z) points from a to b. Used for the tower's legs and
# horizontal bracing.
func _add_beam_segment(root: Node3D, a: Vector3, b: Vector3, thickness: float, material: Material) -> void:
	var diff := b - a
	var length := diff.length()
	if length < 0.001:
		return
	var mesh_inst := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(thickness, thickness, length)
	mesh_inst.mesh = mesh
	mesh_inst.material_override = material
	var z_axis := diff / length
	var helper := Vector3.RIGHT if absf(z_axis.dot(Vector3.UP)) > 0.99 else Vector3.UP
	var x_axis := helper.cross(z_axis).normalized()
	var y_axis := z_axis.cross(x_axis).normalized()
	mesh_inst.transform = Transform3D(Basis(x_axis, y_axis, z_axis), (a + b) * 0.5)
	root.add_child(mesh_inst)

# Builds a cylinder "cable" segment between two points, oriented so its
# height axis (local Y, CylinderMesh's default) points from a to b. Used for
# the main cables, side-span cables, and suspenders.
func _add_cylinder_segment(root: Node3D, a: Vector3, b: Vector3, radius: float, material: Material) -> void:
	var diff := b - a
	var length := diff.length()
	if length < 0.001:
		return
	var mesh_inst := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = length
	mesh_inst.mesh = mesh
	mesh_inst.material_override = material
	var y_axis := diff / length
	var helper := Vector3.RIGHT if absf(y_axis.dot(Vector3.UP)) > 0.99 else Vector3.UP
	var x_axis := helper.cross(y_axis).normalized()
	var z_axis := x_axis.cross(y_axis).normalized()
	mesh_inst.transform = Transform3D(Basis(x_axis, y_axis, z_axis), (a + b) * 0.5)
	root.add_child(mesh_inst)

# Sydney Harbour Bridge, built from primitives (same technique as the Otorii
# and the Golden Gate Bridge) — but this is a single-span steel arch, not a
# suspension bridge, so the shape (an arch rising from deck level, not a
# cable sagging from towers) and the four decorative pylons are new relative
# to _build_golden_gate_bridge. Confirmed real dimensions (Wikipedia,
# BridgeClimb, Britannica — cross-checked, see 02_design.md "Phase C"): arch
# span 503m, arch summit 134m above sea level, navigation clearance 49m at
# mid-span, full width 48.8m, four granite pylons 89m tall each (decorative,
# not load-bearing per Wikipedia). Pylon footprint, hanger spacing, and the
# arch's cross-section are NOT published anywhere this project found; they
# are proportional estimates (see SHB_* constants below), same status as the
# Golden Gate tower's unpublished leg spacing.
const SHB_ARCH_SUMMIT_HEIGHT: float = 134.0  # official, above sea level (this stage's Y=0)
const SHB_DECK_HEIGHT: float = 49.0          # official navigation clearance at mid-span; the deck is simplified as flat at this height along its full length (same simplification as GG_DECK_HEIGHT)
const SHB_ARCH_RISE: float = SHB_ARCH_SUMMIT_HEIGHT - SHB_DECK_HEIGHT  # derived: how far the arch crown rises above deck level in this simplified model
const SHB_DECK_WIDTH: float = 48.8           # official, full width (8 road lanes + 2 rail tracks + footway + cycleway)
const SHB_DECK_THICKNESS: float = 4.0        # not an official figure; a reasonable visual thickness for the deck box
const SHB_ARCH_SEGMENTS: int = 32            # curve smoothness vs. mesh count tradeoff, same as GG_MAIN_CABLE_SEGMENTS
const SHB_ARCH_TUBE_RADIUS: float = 2.0      # estimate: the real arch chords are large box-truss members; approximated here as a round tube for a recognizable silhouette
const SHB_PYLON_HEIGHT: float = 89.0         # official
const SHB_PYLON_SIZE: float = 14.0           # estimate: footprint of each granite pylon (square, untapered simplification — the real pylons taper and are ornamented)
const SHB_HANGER_SPACING: float = 20.0       # estimate: not published
const SHB_HANGER_RADIUS: float = 0.3         # estimate
const SHB_HANGER_SPAN_FRACTION: float = 0.6  # estimate: hangers only in the central portion of the span — near the anchors the deck sits close to the arch's own springing height already, same simplification level as goldengate's omitted side-span suspenders

# Shared geometry for both landmark building (_build_sydney_harbour_bridge)
# and spawn placement (_compute_spawn): anchor positions (base height
# sampled from the DEM) and the bridge's actual bearing/span, derived from
# the two anchor positions rather than assumed — same approach as
# _golden_gate_geometry, and for the same reason (no seam between "official"
# and "measured" numbers). The anchors here are the bridge deck's own
# surveyed OSM endpoints (not derived from an official span figure like
# goldengate's north tower was), so span_len (~532m) comes out a bit longer
# than the official 503m arch span — the deck way's endpoints sit slightly
# outside the pure arch section, into the approach viaducts (02_design.md
# "Phase C").
func _sydney_harbour_bridge_geometry(location_id: String, lm: Dictionary) -> Dictionary:
	var s_ll: Dictionary = lm["south_anchor"]
	var n_ll: Dictionary = lm["north_anchor"]
	var s_xz := _latlon_to_local_xz(location_id, s_ll["lat"], s_ll["lon"])
	var n_xz := _latlon_to_local_xz(location_id, n_ll["lat"], n_ll["lon"])
	var south_pos := Vector3(s_xz.x, _height_at_local_xz(location_id, s_xz), s_xz.y)
	var north_pos := Vector3(n_xz.x, _height_at_local_xz(location_id, n_xz), n_xz.y)
	var delta := north_pos - south_pos
	var span_len: float = Vector2(delta.x, delta.z).length()
	var along := Vector3(delta.x, 0.0, delta.z).normalized()
	var across := Vector3(-along.z, 0.0, along.x)
	return {
		"south_pos": south_pos, "north_pos": north_pos,
		"along": along, "across": across, "span_len": span_len,
	}

func _build_sydney_harbour_bridge(location_id: String, lm: Dictionary) -> void:
	var geo := _sydney_harbour_bridge_geometry(location_id, lm)
	var south_pos: Vector3 = geo["south_pos"]
	var north_pos: Vector3 = geo["north_pos"]
	var along: Vector3 = geo["along"]
	var across: Vector3 = geo["across"]
	var span_len: float = geo["span_len"]

	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.30, 0.33, 0.34)  # "Harbour Bridge Grey"
	steel.roughness = 0.65
	steel.metallic = 0.25

	var granite := StandardMaterial3D.new()
	granite.albedo_color = Color(0.55, 0.50, 0.43)
	granite.roughness = 0.9

	var root := StaticBody3D.new()

	var deck_start := Vector3(south_pos.x, SHB_DECK_HEIGHT, south_pos.z)
	var deck_end := Vector3(north_pos.x, SHB_DECK_HEIGHT, north_pos.z)

	# Two arch ribs, one on each side of the deck (same "two main cables"
	# idea as the Golden Gate), each with its own set of hangers down to the
	# deck.
	for side: float in [-1.0, 1.0]:
		var offset: Vector3 = across * (SHB_DECK_WIDTH * 0.5 * side)
		var s_pt: Vector3 = deck_start + offset
		_build_shb_arch_rib(root, s_pt, span_len, along, steel)
		_build_shb_hangers(root, s_pt, span_len, along, steel)

	_build_shb_deck(root, deck_start, deck_end, along, across, steel)

	var pylon_offset := across * (SHB_DECK_WIDTH * 0.5 + SHB_PYLON_SIZE * 0.5)
	for anchor_pos: Vector3 in [south_pos, north_pos]:
		for side: float in [-1.0, 1.0]:
			var pylon_xz := Vector2(anchor_pos.x, anchor_pos.z) + Vector2(pylon_offset.x, pylon_offset.z) * side
			var base_y := _height_at_local_xz(location_id, pylon_xz)
			_build_shb_pylon(root, Vector3(pylon_xz.x, base_y, pylon_xz.y), granite)

	_static_body.add_child(root)

# One arch rib: a parabola from deck height at the anchor up to the real
# summit height (134m) at mid-span (y = deck_height + 4*rise*t*(1-t)),
# walked as SHB_ARCH_SEGMENTS straight cylinder segments — the same "curve
# as straight segments" technique as _build_gg_main_cable, just rising
# instead of sagging. The real structure is a box-truss arch, not a round
# tube; this is a deliberate silhouette-level simplification (see
# 02_design.md "Phase C"), same status as goldengate's tower lattice.
func _build_shb_arch_rib(root: Node3D, s_pt: Vector3, span_len: float, along: Vector3, material: Material) -> void:
	var prev := s_pt
	for i in range(1, SHB_ARCH_SEGMENTS + 1):
		var t := float(i) / float(SHB_ARCH_SEGMENTS)
		var p := s_pt + along * (span_len * t)
		p.y = SHB_DECK_HEIGHT + 4.0 * SHB_ARCH_RISE * t * (1.0 - t)
		_add_cylinder_segment(root, prev, p, SHB_ARCH_TUBE_RADIUS, material)
		prev = p

# Vertical hangers connecting the arch to the deck, in the central portion
# of the span only (SHB_HANGER_SPAN_FRACTION) — near the anchors the arch is
# already close to deck height, so hangers there would be a near-zero-length
# seam. Spacing/radius are unpublished estimates.
func _build_shb_hangers(root: Node3D, s_pt: Vector3, span_len: float, along: Vector3, material: Material) -> void:
	var margin: float = span_len * (1.0 - SHB_HANGER_SPAN_FRACTION) * 0.5
	var count := int((span_len - 2.0 * margin) / SHB_HANGER_SPACING)
	for i in range(1, count):
		var x: float = margin + i * SHB_HANGER_SPACING
		var t := x / span_len
		var arch_y: float = SHB_DECK_HEIGHT + 4.0 * SHB_ARCH_RISE * t * (1.0 - t)
		var p := s_pt + along * x
		_add_cylinder_segment(
			root, Vector3(p.x, arch_y, p.z), Vector3(p.x, SHB_DECK_HEIGHT, p.z),
			SHB_HANGER_RADIUS, material
		)

# Deck: a single flat box across the full anchor-to-anchor span (real width,
# simplified constant thickness/height — see SHB_DECK_* above). Unlike the
# Golden Gate, there's no separate side-span concept here: the anchors
# already cover the full harbour crossing.
func _build_shb_deck(root: Node3D, start: Vector3, end: Vector3, along: Vector3, across: Vector3, material: Material) -> void:
	var total_len: float = Vector2(end.x - start.x, end.z - start.z).length()
	var center := (start + end) * 0.5

	var mesh_inst := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(SHB_DECK_WIDTH, SHB_DECK_THICKNESS, total_len)
	mesh_inst.mesh = mesh
	mesh_inst.material_override = material
	var deck_transform := Transform3D(Basis(across, Vector3.UP, along), center)
	mesh_inst.transform = deck_transform
	root.add_child(mesh_inst)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = mesh.size
	col.shape = box
	col.transform = deck_transform
	root.add_child(col)

# One granite pylon: a simple untapered box at the real height (89m). The
# real pylons are decorative (Wikipedia: they don't carry the arch's main
# load) and strongly tapered/ornamented; this simplifies that to a plain
# box, same simplification level as the Otorii's plain cylindrical pillars.
func _build_shb_pylon(root: Node3D, base_pos: Vector3, material: Material) -> void:
	var top := Vector3(base_pos.x, base_pos.y + SHB_PYLON_HEIGHT, base_pos.z)
	_add_beam_segment(root, base_pos, top, SHB_PYLON_SIZE, material)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(SHB_PYLON_SIZE, SHB_PYLON_HEIGHT, SHB_PYLON_SIZE)
	col.shape = box
	col.position = (base_pos + top) * 0.5
	root.add_child(col)

# Sydney Opera House, built from primitives. Confirmed real dimensions
# (Wikipedia/dimensionsguide, cross-checked, see 02_design.md "Phase C"):
# overall length 183m, width 120m, tallest shell 65m. The shells' defining
# real engineering fact — Utzon and Arup's "Spherical Solution" — is that
# every shell is cut from the surface of a single shared sphere; the radius
# (75.2m, kept here as documented real-world context, corroborated only by
# secondary/structural-engineering sources, not the official site itself —
# same "secondary source only" status as GG_MAIN_CABLE_SAG) is NOT
# mechanically used to shape the simplified shell mesh below — see
# _build_opera_shell for why an earlier attempt to derive shell width from
# it was wrong. The exact position/angle/count of the real ~10 shells is NOT
# available in a form this project could script from, so OPERA_SHELL_LAYOUT
# below is a visual approximation only (same simplification level as
# goldengate's tower lattice), built from the real overall footprint/height
# rather than the individual shells' real geometry.
const OPERA_SPHERE_RADIUS: float = 75.2          # secondary-source figure only; real-world context, not used in the mesh formula (see above)
const OPERA_LENGTH: float = 183.0                # official
const OPERA_WIDTH: float = 120.0                 # official
const OPERA_TALLEST_SHELL_HEIGHT: float = 65.0   # official
const OPERA_PODIUM_HEIGHT: float = 10.0          # estimate: not published precisely

# Rough visual layout of the shell groups (roughly: Concert Hall / Joan
# Sutherland Theatre / Bennelong Restaurant), as fractions of
# OPERA_LENGTH/OPERA_WIDTH/OPERA_TALLEST_SHELL_HEIGHT — NOT sourced from an
# architectural drawing (see the const comment above). "aspect" is each
# shell's base half-width as a fraction of its base half-length (an
# estimate, ~2:1 length:width, matching real shell photos by eye — not
# derived from OPERA_SPHERE_RADIUS, see _build_opera_shell).
const OPERA_SHELL_LAYOUT: Array[Dictionary] = [
	{"x": -0.24, "z": -0.16, "len": 0.24, "peak": 0.88, "aspect": 0.45},
	{"x": -0.20, "z":  0.00, "len": 0.27, "peak": 1.00, "aspect": 0.45},
	{"x": -0.24, "z":  0.16, "len": 0.24, "peak": 0.86, "aspect": 0.45},
	{"x":  0.06, "z": -0.14, "len": 0.21, "peak": 0.78, "aspect": 0.45},
	{"x":  0.10, "z":  0.00, "len": 0.23, "peak": 0.86, "aspect": 0.45},
	{"x":  0.06, "z":  0.14, "len": 0.21, "peak": 0.75, "aspect": 0.45},
	{"x":  0.34, "z": -0.07, "len": 0.11, "peak": 0.32, "aspect": 0.5},
	{"x":  0.34, "z":  0.07, "len": 0.11, "peak": 0.30, "aspect": 0.5},
]

func _build_opera_house(location_id: String, lm: Dictionary) -> void:
	var xz := _latlon_to_local_xz(location_id, lm["lat"], lm["lon"])
	var base_h := _height_at_local_xz(location_id, xz)
	var center := Vector3(xz.x, base_h, xz.y)

	# Real heading from two of the OSM footprint's own extreme-end nodes
	# (see the "axis_a"/"axis_b" comment in LOCATIONS), computed via atan2
	# the same no-guessing way as the bridge's bearing — not an
	# offline-hardcoded angle (which would risk a sign/axis mismatch between
	# an offline analysis and this project's in-game +Z=south convention).
	var a_xz := _latlon_to_local_xz(location_id, lm["axis_a"]["lat"], lm["axis_a"]["lon"])
	var b_xz := _latlon_to_local_xz(location_id, lm["axis_b"]["lat"], lm["axis_b"]["lon"])
	var delta := b_xz - a_xz
	var forward := Vector3(delta.x, 0.0, delta.y).normalized()
	var right := Vector3(-forward.z, 0.0, forward.x)

	var concrete := StandardMaterial3D.new()
	concrete.albedo_color = Color(0.80, 0.79, 0.76)
	concrete.roughness = 0.85

	var shell_material := StandardMaterial3D.new()
	shell_material.albedo_color = Color(0.96, 0.95, 0.92)  # off-white/cream tiles
	shell_material.roughness = 0.35

	var root := StaticBody3D.new()

	var podium_mesh_inst := MeshInstance3D.new()
	var podium_mesh := BoxMesh.new()
	podium_mesh.size = Vector3(OPERA_WIDTH, OPERA_PODIUM_HEIGHT, OPERA_LENGTH)
	podium_mesh_inst.mesh = podium_mesh
	podium_mesh_inst.material_override = concrete
	var podium_center := center + Vector3.UP * (OPERA_PODIUM_HEIGHT * 0.5)
	var podium_transform := Transform3D(Basis(right, Vector3.UP, forward), podium_center)
	podium_mesh_inst.transform = podium_transform
	root.add_child(podium_mesh_inst)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = podium_mesh.size
	col.shape = box
	col.transform = podium_transform
	root.add_child(col)

	for spec: Dictionary in OPERA_SHELL_LAYOUT:
		var shell_origin: Vector3 = center + forward * (spec["x"] * OPERA_LENGTH) + right * (spec["z"] * OPERA_WIDTH) + Vector3.UP * OPERA_PODIUM_HEIGHT
		var half_len: float = spec["len"] * OPERA_LENGTH * 0.5
		var half_width: float = half_len * spec["aspect"]
		var peak: float = spec["peak"] * OPERA_TALLEST_SHELL_HEIGHT
		_build_opera_shell(root, shell_origin, forward, right, half_len, half_width, peak, shell_material)

	_static_body.add_child(root)

# One shell "sail": a spindle of stacked elliptical rings that taper
# linearly from the base (half_base_len x half_base_width) to a point at
# peak_height. NOTE: an earlier version of this function tried to derive
# half_width from half_base_len via a spherical-cap sagitta formula (width =
# R - sqrt(R^2 - half_len^2), R = OPERA_SPHERE_RADIUS) to "genuinely" use
# the real Spherical Solution geometry — but that formula relates a
# spherical cap's HEIGHT to its base chord within a single cross-section; it
# does not relate a shell's length to its width (two independent tangential
# directions on the sphere), and at these length scales (base half-lengths
# of 10-25m against a 75.2m sphere) it produced needle-thin, clearly-wrong
# shells (caught by an actual in-game screenshot, not just headless mesh
# counts). half_base_width is now an independent, explicit visual estimate
# (see OPERA_SHELL_LAYOUT's "aspect") — a silhouette-level simplification,
# same status as goldengate's side-span cable, not a claim of sphere-derived
# geometry. `forward` is the tip-to-tip axis and `right` the width axis,
# both in world space.
func _build_opera_shell(root: Node3D, origin: Vector3, forward: Vector3, right: Vector3, half_base_len: float, half_base_width: float, peak_height: float, material: Material) -> void:
	const HEIGHT_SEGMENTS: int = 10
	const RING_SEGMENTS: int = 20

	var rings: Array[PackedVector3Array] = []
	for i in range(HEIGHT_SEGMENTS + 1):
		var t := float(i) / float(HEIGHT_SEGMENTS)
		var y := peak_height * t
		# Quarter-circle falloff (not a linear taper, which renders as a
		# straight-sided traffic cone) so the ring shrinks slowly near the
		# base and curves in toward a point at the peak, reading as a
		# rounded "sail" silhouette instead of a cone.
		var taper := sqrt(max(0.0, 1.0 - t * t))
		var half_len: float = half_base_len * taper
		var half_width: float = half_base_width * taper
		# Forward lean, growing with height: the real shells curve forward
		# like a sail rather than rising straight up (estimate, visual only).
		var lean: float = half_base_len * 0.35 * t * t
		var ring_center: Vector3 = origin + forward * lean + Vector3.UP * y
		var ring := PackedVector3Array()
		for j in range(RING_SEGMENTS):
			var theta := 2.0 * PI * float(j) / float(RING_SEGMENTS)
			var local: Vector3 = forward * (half_len * cos(theta)) + right * (half_width * sin(theta))
			ring.append(ring_center + local)
		rings.append(ring)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(HEIGHT_SEGMENTS):
		var ring_a: PackedVector3Array = rings[i]
		var ring_b: PackedVector3Array = rings[i + 1]
		for j in range(RING_SEGMENTS):
			var j2 := (j + 1) % RING_SEGMENTS
			st.add_vertex(ring_a[j])
			st.add_vertex(ring_b[j])
			st.add_vertex(ring_a[j2])
			st.add_vertex(ring_a[j2])
			st.add_vertex(ring_b[j])
			st.add_vertex(ring_b[j2])
	st.generate_normals()

	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = st.commit()
	mesh_inst.material_override = material
	root.add_child(mesh_inst)

func _tower_bridge_geometry(location_id: String, lm: Dictionary) -> Dictionary:
	var s_ll: Dictionary = lm["south_tower"]
	var n_ll: Dictionary = lm["north_tower"]
	var s_xz := _latlon_to_local_xz(location_id, s_ll["lat"], s_ll["lon"])
	var n_xz := _latlon_to_local_xz(location_id, n_ll["lat"], n_ll["lon"])
	var south_pos := Vector3(s_xz.x, _height_at_local_xz(location_id, s_xz), s_xz.y)
	var north_pos := Vector3(n_xz.x, _height_at_local_xz(location_id, n_xz), n_xz.y)
	var delta := north_pos - south_pos
	var span_len: float = Vector2(delta.x, delta.z).length()
	var along := Vector3(delta.x, 0.0, delta.z).normalized()
	var across := Vector3(-along.z, 0.0, along.x)
	return {
		"south_pos": south_pos, "north_pos": north_pos,
		"along": along, "across": across, "span_len": span_len,
	}
