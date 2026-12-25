extends Node3D

# Realistic rendering for the coastal real-world stages (Miyajima, Golden
# Gate, Tower Bridge). Same role and interface as mountain_scenery.gd:
#   inner: the 768x768 px zoom-14 patch (~8 m/px, ~6 km) that is flown over,
#          resampled to twice that resolution for a smooth shoreline
#   outer: an optional 768x768 px zoom-11 patch (~48 km) around it
# The ground is a set of flat grid blocks displaced on the GPU from a height
# texture (shaders/coast_ground.gdshader); _grid holds the same heights for
# collision and plants. The sea is the plane Y = 0.
#
# DEMs say nothing about land use, so forest and town areas come from THEMES:
# zones at real coordinates, refined by height, slope and noise.

const Tex = preload("res://scripts/procedural_textures.gd")
const WaterEffects = preload("res://scripts/water_effects.gd")
const TownField = preload("res://scripts/town_field.gd")

const SIZE: int = 768
const FINE: int = 1536           # samples per side after resampling
const BLOCK: int = 64            # cells per block side
const COVER: int = 384           # samples per side of the land cover map
const PLANT_DENSITY: float = 1.35  # read by scatter_field.gd
const SEA_EXTENT: float = 50000.0

# lod: block detail halves at this distance (m) and every doubling of it
# mirror: resolution of the reflection (0 = sky color only)
const PRESETS: Dictionary = {
	"low": {"lod": 180.0, "detail": 0, "mirror": 0.0, "town": 700.0},
	"mid": {"lod": 280.0, "detail": 1, "mirror": 0.35, "town": 1100.0},
	"high": {"lod": 430.0, "detail": 2, "mirror": 0.5, "town": 1800.0},
}

# Zones: lat, lon, radius (m), strength 0-1. Sources in 02_design.md.
const THEMES: Dictionary = {
	"seto": {
		"colors": {
			"grass_a": Color(0.30, 0.31, 0.15), "grass_b": Color(0.47, 0.42, 0.25),
			"canopy_a": Color(0.150, 0.225, 0.120), "canopy_b": Color(0.330, 0.400, 0.185),
			"scrub_color": Color(0.27, 0.27, 0.14),
			"rock_a": Color(0.37, 0.35, 0.32), "rock_b": Color(0.66, 0.62, 0.55),
			"sand_color": Color(0.70, 0.63, 0.51),
			"roof_a": Color(0.27, 0.28, 0.30), "roof_b": Color(0.52, 0.47, 0.42),
		},
		"beach_height": 2.2,
		"sea": Vector3(0.010, 0.050, 0.062), "shallow": Vector3(0.045, 0.150, 0.125),
		"waves": 0.75,
		"town": {"angle": 0.62, "block": Vector2(62.0, 44.0), "street": 6.0, "max_height": 28.0},
		"towns": [
			[34.2998, 132.3222, 330.0, 0.95],  # Miyajima town, behind the shrine and the pier
			[34.3125, 132.3035, 1500.0, 0.80], # Miyajimaguchi and Ono on the mainland coast
			[34.3260, 132.3200, 1500.0, 0.80],
		],
		"forests": [], "forest_base": 1.0,
	},
	"california": {
		"colors": {
			"grass_a": Color(0.36, 0.41, 0.19), "grass_b": Color(0.56, 0.52, 0.31),
			"canopy_a": Color(0.130, 0.185, 0.115), "canopy_b": Color(0.260, 0.310, 0.170),
			"scrub_color": Color(0.235, 0.270, 0.155),
			"rock_a": Color(0.33, 0.28, 0.24), "rock_b": Color(0.60, 0.51, 0.42),
			"sand_color": Color(0.62, 0.55, 0.44),
			"roof_a": Color(0.42, 0.40, 0.38), "roof_b": Color(0.70, 0.66, 0.60),
		},
		"beach_height": 2.6,
		"sea": Vector3(0.012, 0.052, 0.060), "shallow": Vector3(0.050, 0.125, 0.105),
		"waves": 1.35,
		"town": {"angle": -0.16, "block": Vector2(74.0, 52.0), "street": 11.0, "max_height": 130.0},
		"towns": [
			[37.8010, -122.4400, 950.0, 0.97],  # Marina District, Cow Hollow
			[37.7900, -122.4400, 1000.0, 0.97],
			[37.7850, -122.4870, 850.0, 0.95],  # Sea Cliff, Richmond District
			[37.7850, -122.4640, 700.0, 0.95],
			[37.8005, -122.4580, 330.0, 0.45],  # Presidio Main Post
			[37.8570, -122.4860, 900.0, 0.70],  # Sausalito
		],
		"forests": [[37.7960, -122.4690, 1350.0, 0.95]],  # planted Presidio woods
		"forest_base": 0.0,
	},
	"london": {
		"colors": {
			"grass_a": Color(0.25, 0.36, 0.15), "grass_b": Color(0.35, 0.42, 0.20),
			"canopy_a": Color(0.170, 0.235, 0.110), "canopy_b": Color(0.310, 0.370, 0.180),
			"scrub_color": Color(0.25, 0.29, 0.14),
			"rock_a": Color(0.32, 0.31, 0.29), "rock_b": Color(0.52, 0.50, 0.46),
			"sand_color": Color(0.42, 0.37, 0.29),
			"roof_a": Color(0.30, 0.29, 0.29), "roof_b": Color(0.50, 0.42, 0.36),
		},
		"beach_height": 1.0,
		"sea": Vector3(0.050, 0.052, 0.034), "shallow": Vector3(0.110, 0.095, 0.060),
		"waves": 0.55,
		"town": {"angle": 0.35, "block": Vector2(86.0, 58.0), "street": 11.0, "max_height": 200.0},
		"towns": [], "town_base": 0.97,
		"parks": [
			[51.5081, -0.0759, 150.0], # around the Tower of London
			[51.5045, -0.0780, 90.0],  # Potters Fields
			[51.5360, -0.0390, 700.0], # Victoria Park
			[51.4860, -0.0500, 420.0], # Southwark Park side
		],
		"offices": [[51.5140, -0.0820, 850.0], [51.5050, -0.0200, 900.0], [51.5045, -0.0860, 330.0]],  # City, Canary Wharf, London Bridge
		"forests": [], "forest_base": 0.0,
		# DEM px: drop smaller islands around this point (bridge piers read as land)
		"islets": 400, "islets_at": [51.5055158, -0.0753665],
	},
}

class Patch:
	var origin: Vector2     # world xz of the corner
	var cell: float
	var n: int              # samples per side
	var material: ShaderMaterial
	# [MeshInstance3D, center: Vector2, half: float, has water, all under water,
	#  coarser MeshInstance3D seen only by the mirror camera]
	var blocks: Array = []
	var max_level: int
	var lod_scale: float = 1.0

static var _grids: Dictionary = {}  # step -> shared grid mesh

var _theme: Dictionary
var _theme_name: String
var _inner: Dictionary
var _outer: Dictionary
var _to_local: Callable          # (lat, lon) -> Vector2
var _preset: Dictionary = PRESETS["mid"]
var _grid := PackedFloat32Array()  # FINE x FINE heights, below 0 under water
var _cell: float
var _baked: Dictionary = {}
var _patches: Array[Patch] = []
var _zones: Dictionary = {}        # "towns"/"forests"/... -> [Vector2, radius, strength]
var _clearings: Array = []        # [from: Vector2, to: Vector2, half width]
var _noise: FastNoiseLite
var _peak: float = 0.0
var _sea_material: ShaderMaterial
var _sea: MeshInstance3D
var _water_effects: WaterEffects
var _town: TownField
var _player: Node3D
var _last_lod := Vector3(INF, INF, INF)

func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_noise = FastNoiseLite.new()
	_noise.seed = 21
	_noise.frequency = 0.004
	_noise.fractal_octaves = 3

# to_local converts (lat, lon) to world xz. inner/outer: {heights, water_mask,
# resolution_m}; outer also has offset_px, see mountain_scenery.gd.
func configure(theme: String, to_local: Callable) -> void:
	_theme_name = theme
	_theme = THEMES[theme]
	_to_local = to_local
	for list in ["towns", "forests", "parks", "offices"]:
		_zones[list] = []
		for z in _theme.get(list, []):
			_zones[list].append([_to_local.call(z[0], z[1]), z[2], z[3] if z.size() > 3 else 1.0])

# No buildings or plants within half_width of this line. Call before prepare().
func add_clearing(from: Vector2, to: Vector2, half_width: float) -> void:
	_clearings.append([from, to, half_width])

func _is_cleared(x: float, z: float) -> bool:
	for c in _clearings:
		var p := Vector2(x, z)
		if p.distance_to(Geometry2D.get_closest_point_to_segment(p, c[0], c[1])) < c[2]:
			return true
	return false

func prepare(inner: Dictionary, outer: Dictionary) -> void:
	_inner = inner
	_outer = outer
	_cell = float(inner["resolution_m"]) * 0.5
	_baked = {"inner": null, "outer": null}
	await _run([_bake.bind("inner")] + ([_bake.bind("outer")] if not outer.is_empty() else []))
	_grid = _baked["inner"]["heights"]
	# The cover map needs the finished heights.
	var jobs: Array = []
	const PARTS := 4
	for job in _baked:
		if _baked[job]:
			_baked[job]["cover"] = []
			_baked[job]["cover"].resize(PARTS)
			for part in range(PARTS):
				jobs.append(_bake_cover.bind(job, part, PARTS))
	await _run(jobs)

func _run(jobs: Array) -> void:
	var ids: Array[int] = []
	for job in jobs:
		ids.append(WorkerThreadPool.add_task(job))
	for id in ids:
		while not WorkerThreadPool.is_task_completed(id):
			await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(id)

# --- Baking (worker threads) ---

func _bake(job: String) -> void:
	var src: Dictionary = _inner if job == "inner" else _outer
	var res: float = src["resolution_m"]
	var img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RF, _shaped_heights(src, job == "inner").to_byte_array())
	var n := SIZE
	if job == "inner":
		img.resize(FINE, FINE, Image.INTERPOLATE_CUBIC)
		n = FINE
	var cell := res * SIZE / n
	var slope := img.duplicate() as Image
	slope.bump_map_to_normal_map(1.0 / cell)
	slope.generate_mipmaps()
	# 8-bit height around sea level: (h - 0.5) / 32 + 0.5
	var shore := img.duplicate() as Image
	shore.adjust_bcs(1.0, 1.0 / 32.0, 1.0)
	shore.convert(Image.FORMAT_R8)
	_baked[job] = {"image": img, "heights": img.get_data().to_float32_array(), "slope": slope, "shore": shore, "n": n, "cell": cell}

# DEM water is flat and one pixel is ~8 m, so build a sea bed that deepens
# away from the shore and round off the pixel steps along the coastline.
func _shaped_heights(src: Dictionary, fine: bool) -> PackedFloat32Array:
	var h: PackedFloat32Array = (src["heights"] as PackedFloat32Array).duplicate()
	var water: PackedByteArray = (src["water_mask"] as PackedByteArray).duplicate()
	if fine and _theme.has("islets"):
		var at: Vector2 = _to_local.call(_theme["islets_at"][0], _theme["islets_at"][1]) / float(src["resolution_m"])
		_remove_islets(water, _theme["islets"], Vector2i(at))
	var bytes := PackedByteArray()
	bytes.resize(SIZE * SIZE)
	for i in range(SIZE * SIZE):
		bytes[i] = 255 if water[i] else 0
	# Share of water in a wide neighborhood = rough distance from the shore
	var wide := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_L8, bytes)
	wide.resize(SIZE / 16, SIZE / 16, Image.INTERPOLATE_TRILINEAR)
	wide.resize(SIZE, SIZE, Image.INTERPOLATE_CUBIC)
	var share := wide.get_data()
	for i in range(SIZE * SIZE):
		if water[i]:
			var s := maxf(share[i] / 255.0 - 0.35, 0.0) / 0.65
			h[i] = -0.9 - 9.0 * s * s
		else:
			h[i] = maxf(h[i], 0.9)
	if not fine:
		return h
	const LIMIT := 1.4
	var out := h.duplicate()
	for z in range(2, SIZE - 2):
		for x in range(2, SIZE - 2):
			var i := z * SIZE + x
			var w := water[i]
			if water[i - 1] == w and water[i + 1] == w and water[i - SIZE] == w and water[i + SIZE] == w \
					and water[i - 2] == w and water[i + 2] == w and water[i - 2 * SIZE] == w and water[i + 2 * SIZE] == w:
				continue
			var sum := 0.0
			for dz in range(-2, 3):
				for dx in range(-2, 3):
					sum += clampf(h[i + dz * SIZE + dx], -LIMIT, LIMIT)
			out[i] = sum / 25.0 + h[i] - clampf(h[i], -LIMIT, LIMIT)
	return out

# Turns land patches of fewer than min_px pixels into water, within a window
# around `at`; larger land reaches the window's border.
static func _remove_islets(water: PackedByteArray, min_px: int, at: Vector2i) -> void:
	const REACH := 60
	var lo := at - Vector2i.ONE * REACH  # the landmark is never near the patch edge
	var hi := at + Vector2i.ONE * REACH
	var seen := PackedByteArray()
	seen.resize(water.size())
	for sz in range(lo.y, hi.y):
		for sx in range(lo.x, hi.x):
			var start := sz * SIZE + sx
			if water[start] or seen[start]:
				continue
			var island := PackedInt32Array([start])
			seen[start] = 1
			var head := 0
			var open := false
			while head < island.size():
				var i := island[head]
				head += 1
				var x := i % SIZE
				var z := i / SIZE
				if x <= lo.x or z <= lo.y or x >= hi.x - 1 or z >= hi.y - 1:
					open = true
					continue
				for j in [i - 1, i + 1, i - SIZE, i + SIZE]:
					if not water[j] and not seen[j]:
						seen[j] = 1
						island.append(j)
			if not open and island.size() < min_px:
				for i in island:
					water[i] = 1

func _bake_cover(job: String, part: int, parts: int) -> void:
	var b: Dictionary = _baked[job]
	var h: PackedFloat32Array = b["heights"]
	var n: int = b["n"]
	var step := n / COVER
	var cell: float = b["cell"]
	var origin := Vector2.ZERO if job == "inner" else _outer_origin()
	var rows := COVER / parts
	var data := PackedByteArray()
	data.resize(COVER * rows * 4)
	const R := 3
	for row in range(rows):
		var z := (row + part * rows) * step
		for cx in range(COVER):
			var x := cx * step
			var c := h[z * n + x]
			var l := h[z * n + maxi(x - R * step, 0)]
			var r := h[z * n + mini(x + R * step, n - 1)]
			var u := h[maxi(z - R * step, 0) * n + x]
			var d := h[mini(z + R * step, n - 1) * n + x]
			var run := cell * step * R
			var slope := Vector2(r - l, d - u).length() / (2.0 * run)
			var relief := (c - (l + r + u + d) * 0.25) / (run * 0.35)
			var wx := origin.x + (x + 0.5 * step) * cell
			var wz := origin.y + (z + 0.5 * step) * cell
			var cover := _cover(wx, wz, c, slope, relief)
			var i := (row * COVER + cx) * 4
			data[i] = int(cover.x * 255.0)
			data[i + 1] = int(cover.y * 255.0)
			data[i + 2] = int(cover.z * 255.0)
			data[i + 3] = clampi(int((relief * 0.5 + 0.5) * 255.0), 0, 255)
	b["cover"][part] = data

# Land cover at a point: (forest, town, scrub), each 0-1.
func _cover(x: float, z: float, h: float, slope: float, relief: float) -> Vector3:
	if h < 0.3:
		return Vector3.ZERO
	var noise := _noise.get_noise_2d(x, z)
	var town_info: Dictionary = _theme["town"]
	var town: float = _theme.get("town_base", 0.0)
	for zone in _zones["towns"]:
		town = maxf(town, zone[2] * smoothstep(1.12, 0.88, Vector2(x, z).distance_to(zone[0]) / zone[1] + noise * 0.25))
	for zone in _zones["parks"]:
		town *= smoothstep(0.85, 1.05, Vector2(x, z).distance_to(zone[0]) / zone[1])
	town *= smoothstep(0.26, 0.15, slope) * smoothstep(1.0, 2.0, h) * smoothstep(town_info["max_height"] * 1.2, town_info["max_height"], h)
	match _theme_name:
		"seto":
			# Untouched evergreen forest; bare granite shows on sharp knolls.
			var forest := 0.98 * smoothstep(1.8, 3.6, h) * smoothstep(1.05, 0.75, slope)
			forest *= 1.0 - 0.9 * smoothstep(0.30, 0.60, relief + noise * 0.25)
			return Vector3(forest * (1.0 - smoothstep(0.2, 0.5, town)), town, 0.25)
		"california":
			var woods := 0.0
			for zone in _zones["forests"]:
				woods = maxf(woods, zone[2] * smoothstep(1.1, 0.85, Vector2(x, z).distance_to(zone[0]) / zone[1] + noise * 0.3) * smoothstep(-0.32, 0.0, noise + 0.12))
			# Elsewhere trees keep to sheltered gullies; salt wind clears the rest.
			woods = maxf(woods, 0.7 * smoothstep(-0.16, -0.38, relief + noise * 0.15) * smoothstep(6.0, 25.0, h))
			woods *= smoothstep(3.0, 9.0, h) * smoothstep(0.75, 0.5, slope)
			var scrub := clampf(0.42 + noise * 1.1 - relief * 0.55 + slope * 0.35, 0.0, 1.0)
			return Vector3(woods * (1.0 - smoothstep(0.2, 0.5, town)), town, scrub)
	# london: only parks and squares are green
	var park := smoothstep(0.34, 0.42, noise)
	town *= 1.0 - park
	return Vector3((1.0 - smoothstep(0.1, 0.4, town)) * 0.30, town, 0.1)

# --- Building the scene ---

func _outer_origin() -> Vector2:
	return -Vector2(_outer["offset_px"]) * float(_outer["resolution_m"])

func build(level: String, body: StaticBody3D) -> float:
	_preset = PRESETS[level]
	for h in _inner["heights"]:
		_peak = maxf(_peak, h)
	_add_patch("inner", Vector2.ZERO, 4)
	if _baked["outer"]:
		var outer := _add_patch("outer", _outer_origin(), 3)
		outer.lod_scale = 5.0
		outer.material.set_shader_parameter("tree_distance", 0.0)
		outer.material.set_shader_parameter("town_distance", 0.0)
		outer.material.set_shader_parameter("skirt", 250.0)
		var rim: float = _baked["outer"]["cell"] * 1.01
		var extent := FINE * _cell
		outer.material.set_shader_parameter("hole", Vector4(rim, rim, extent - rim, extent - rim))
		_add_collision(body, _sunk_under_inner(_baked["outer"]["heights"]), SIZE, _baked["outer"]["cell"], _outer_origin())
	_add_collision(body, _grid, FINE, _cell, Vector2.ZERO)
	# The sea is solid: everything below Y = 0 collides.
	var sea := CollisionShape3D.new()
	sea.shape = WorldBoundaryShape3D.new()
	body.add_child(sea)
	_add_sea()
	_town = TownField.new()
	add_child(_town)
	set_detail(level)
	return _peak

func _sunk_under_inner(h: PackedFloat32Array) -> PackedFloat32Array:
	var out := h.duplicate()
	var cell: float = _baked["outer"]["cell"]
	var o: Vector2i = _outer["offset_px"]
	var px := int(FINE * _cell / cell)
	for z in range(o.y + 1, o.y + px - 1):
		for x in range(o.x + 1, o.x + px - 1):
			out[z * SIZE + x] -= 300.0
	return out

func _add_patch(job: String, origin: Vector2, max_level: int) -> Patch:
	var b: Dictionary = _baked[job]
	var p := Patch.new()
	p.origin = origin
	p.cell = b["cell"]
	p.n = b["n"]
	p.max_level = max_level
	var cover := PackedByteArray()
	for part in b["cover"]:
		cover.append_array(part)
	var cover_img := Image.create_from_data(COVER, COVER, false, Image.FORMAT_RGBA8, cover)
	cover_img.generate_mipmaps()
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/coast_ground.gdshader")
	m.set_shader_parameter("noise_tex", Tex.noise())
	m.set_shader_parameter("detail_normal_tex", Tex.normal_map())
	m.set_shader_parameter("height_tex", ImageTexture.create_from_image(b["image"]))
	m.set_shader_parameter("slope_tex", ImageTexture.create_from_image(b["slope"]))
	m.set_shader_parameter("cover_tex", ImageTexture.create_from_image(cover_img))
	m.set_shader_parameter("origin", origin)
	m.set_shader_parameter("cell", p.cell)
	m.set_shader_parameter("beach_height", _theme["beach_height"])
	for c in _theme["colors"]:
		m.set_shader_parameter(c, _linear(_theme["colors"][c]))
	m.set_shader_parameter("town_angle", _theme["town"]["angle"])
	m.set_shader_parameter("town_block", _theme["town"]["block"])
	m.set_shader_parameter("street_width", _theme["town"]["street"])
	p.material = m
	_patches.append(p)

	var heights: PackedFloat32Array = b["heights"]
	const PROBE := 8  # samples between height probes for the bounds
	for bz in range(0, p.n, BLOCK):
		for bx in range(0, p.n, BLOCK):
			var lo := INF
			var hi := -INF
			for z in range(bz, bz + BLOCK + 1, PROBE):
				for x in range(bx, bx + BLOCK + 1, PROBE):
					var h := heights[mini(z, p.n - 1) * p.n + mini(x, p.n - 1)]
					lo = minf(lo, h)
					hi = maxf(hi, h)
			var margin := 12.0 + (hi - lo) * 0.25
			var mi := MeshInstance3D.new()
			mi.material_override = m
			mi.transform = Transform3D(Basis.from_scale(Vector3(p.cell, 1.0, p.cell)), Vector3(origin.x + (bx + 0.5) * p.cell, 0.0, origin.y + (bz + 0.5) * p.cell))
			mi.custom_aabb = AABB(Vector3(0, lo - margin - 60.0, 0), Vector3(BLOCK, hi - lo + margin * 2.0 + 60.0, BLOCK))
			if job == "outer" or hi < -2.0:
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.mesh = _grid_mesh(1 << max_level)
			mi.layers = WaterEffects.LAYER_DIRECT_ONLY
			add_child(mi)
			var sunk := hi < -2.0
			var twin: MeshInstance3D = null
			if not sunk:
				twin = mi.duplicate()
				twin.layers = WaterEffects.LAYER_MIRROR_ONLY
				twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				add_child(twin)
			p.blocks.append([mi, Vector2(mi.position.x, mi.position.z) + Vector2.ONE * BLOCK * p.cell * 0.5, BLOCK * p.cell * 0.5, lo < 0.0, sunk, twin])
	return p

# A flat BLOCK x BLOCK grid in cell units with a skirt (y = -1).
static func _grid_mesh(step: int) -> Mesh:
	if _grids.has(step):
		return _grids[step]
	var n := BLOCK / step
	var w := n + 1
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	for z in range(w):
		for x in range(w):
			v.append(Vector3(x * step, 0, z * step))
	for z in range(n):
		for x in range(n):
			var a := z * w + x
			idx.append_array([a, a + 1, a + w, a + 1, a + w + 1, a + w])
	for e in [[0, 1], [n * w, 1], [0, w], [n, w]]:
		for i in range(w):
			var top: int = e[0] + i * e[1]
			v.append(v[top] - Vector3(0, 1, 0))
			if i > 0:
				var q := v.size() - 1
				var prev: int = top - e[1]
				idx.append_array([prev, top, q, prev, q, q - 1, prev, q, top, prev, q - 1, q])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_grids[step] = mesh
	return mesh

func _add_collision(body: StaticBody3D, heights: PackedFloat32Array, n: int, cell: float, origin: Vector2) -> void:
	var hmap := HeightMapShape3D.new()
	hmap.map_width = n
	hmap.map_depth = n
	hmap.map_data = heights
	var col := CollisionShape3D.new()
	col.shape = hmap
	var center := n * 0.5 * cell  # samples sit at (i + 0.5) * cell
	col.position = Vector3(origin.x + center, 0.0, origin.y + center)
	col.scale = Vector3(cell, 1.0, cell)
	body.add_child(col)

func _add_sea() -> void:
	_sea_material = ShaderMaterial.new()
	var m := _sea_material
	m.shader = preload("res://shaders/lake_water.gdshader")
	m.set_shader_parameter("noise_tex", Tex.noise())
	m.set_shader_parameter("detail_normal_tex", Tex.normal_map())
	m.set_shader_parameter("body_color", _theme["sea"])
	m.set_shader_parameter("shallow_color", _theme["shallow"])
	m.set_shader_parameter("wave_strength", _theme["waves"])
	m.set_shader_parameter("mirror_range", Vector2(5000.0, 9000.0))
	m.set_shader_parameter("calm_distance", 420.0)
	m.set_shader_parameter("has_shore", true)
	m.set_shader_parameter("shore_tex", ImageTexture.create_from_image(_baked["inner"]["shore"]))
	m.set_shader_parameter("shore_area", Vector3(0.0, 0.0, FINE * _cell))
	if _baked["outer"]:
		var o := _outer_origin()
		m.set_shader_parameter("shore_far_tex", ImageTexture.create_from_image(_baked["outer"]["shore"]))
		m.set_shader_parameter("shore_far_area", Vector3(o.x, o.y, SIZE * float(_baked["outer"]["cell"])))
	_sea = MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * SEA_EXTENT
	_sea.mesh = plane
	_sea.material_override = m
	_sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sea.layers = WaterEffects.LAYER_DIRECT_ONLY
	var mid := FINE * _cell * 0.5
	_sea.position = Vector3(mid, 0.0, mid)
	add_child(_sea)
	_water_effects = WaterEffects.new()
	_water_effects.setup(m, is_water_at)
	add_child(_water_effects)

# --- Stage control ---

func activate(player: Node3D) -> void:
	_player = player
	_water_effects.set_player(player)
	_town.start(self, player, _theme["town"], _preset["town"])

func set_detail(level: String) -> void:
	_preset = PRESETS[level]
	_last_lod = Vector3(INF, INF, INF)
	for p in _patches:
		p.material.set_shader_parameter("detail_level", _preset["detail"])
	if _patches:
		_patches[0].material.set_shader_parameter("town_distance", _preset["town"])
	if _town and _player:
		_town.set_radius(_preset["town"])
		_town.material().set_shader_parameter("detail_level", _preset["detail"])
	if _preset["mirror"] > 0.0 and _water_effects:
		_water_effects.configure_reflection(_preset["mirror"], WaterEffects.ALL_LAYERS & ~WaterEffects.LAYER_DIRECT_ONLY)

func set_sun(dir: Vector3, sun_color: Color, sky_top: Color, sky_horizon: Color) -> void:
	_sea_material.set_shader_parameter("sun_dir", dir)
	_sea_material.set_shader_parameter("sun_color", sun_color)
	for m in [_sea_material, _town.material()]:
		if m:
			m.set_shader_parameter("sky_top", sky_top if m == _sea_material else _linear(sky_top))
			m.set_shader_parameter("sky_horizon", sky_horizon if m == _sea_material else _linear(sky_horizon))

static func _linear(c: Color) -> Vector3:
	var l := c.srgb_to_linear()
	return Vector3(l.r, l.g, l.b)

func _process(_delta: float) -> void:
	if not _player:
		return
	var pos := _player.global_position
	if pos.distance_to(_last_lod) > 15.0:
		_last_lod = pos
		_update_lod(pos)
	if Engine.get_process_frames() % 4 == 0:
		var on: bool = _preset["mirror"] > 0.0 and _is_sea_in_view()
		_water_effects.set_reflecting(on)
		_sea_material.set_shader_parameter("mirror_amount", 1.0 if on else 0.0)

func _update_lod(pos: Vector3) -> void:
	var here := Vector2(pos.x, pos.z)
	for p in _patches:
		var unit: float = _preset["lod"] * p.lod_scale
		for b in p.blocks:
			var away: Vector2 = ((here - b[1]) as Vector2).abs() - Vector2.ONE * b[2]
			var d := Vector3(maxf(away.x, 0.0), maxf(pos.y - _peak, 0.0), maxf(away.y, 0.0)).length()
			var level := 0
			while level < p.max_level and d > unit * (1 << level):
				level += 1
			if b[4]:
				level = p.max_level
			var mesh := _grid_mesh(1 << level)
			if b[0].mesh != mesh:
				b[0].mesh = mesh
				if b[5]:
					b[5].mesh = _grid_mesh(1 << mini(level + 2, p.max_level))

func _is_sea_in_view() -> bool:
	var cam := get_viewport().get_camera_3d()
	if not cam:
		return false
	var planes := cam.get_frustum()
	for b in _patches[0].blocks:
		if not b[3]:
			continue
		var box := AABB(Vector3(b[1].x - b[2], -0.5, b[1].y - b[2]), Vector3(b[2] * 2.0, 1.0, b[2] * 2.0))
		var inside := true
		for plane in planes:
			if plane.is_point_over(box.get_support(-plane.normal)):
				inside = false
				break
		if inside:
			return true
	return false

func is_water_at(pos: Vector3) -> bool:
	return height_on_inner(pos.x, pos.z) < 0.0

# --- Queries (thread-safe after build()) ---

# Height on the finest rendered triangle; deep water outside the patch.
func height_on_inner(x: float, z: float) -> float:
	var gx := x / _cell - 0.5
	var gz := z / _cell - 0.5
	if gx < 0.0 or gz < 0.0 or gx >= FINE - 1 or gz >= FINE - 1:
		return -10.0
	var ix := int(gx)
	var iz := int(gz)
	var fx := gx - ix
	var fz := gz - iz
	var a := iz * FINE + ix
	if fx + fz <= 1.0:
		return _grid[a] + (_grid[a + 1] - _grid[a]) * fx + (_grid[a + FINE] - _grid[a]) * fz
	return _grid[a + FINE + 1] + (_grid[a + FINE] - _grid[a + FINE + 1]) * (1.0 - fx) + (_grid[a + 1] - _grid[a + FINE + 1]) * (1.0 - fz)

func _cover_at(x: float, z: float, h: float) -> Vector3:
	var run := _cell * 12.0  # same baseline as _bake_cover
	var l := height_on_inner(x - run, z)
	var r := height_on_inner(x + run, z)
	var u := height_on_inner(x, z - run)
	var d := height_on_inner(x, z + run)
	return _cover(x, z, h, Vector2(r - l, d - u).length() / (2.0 * run), (h - (l + r + u + d) * 0.25) / (run * 0.35))

func town_density(x: float, z: float) -> float:
	var h := height_on_inner(x, z)
	return _cover_at(x, z, h).y if h > 0.8 and not _is_cleared(x, z) else 0.0

func town_style(x: float, z: float, rnd: float) -> String:
	var center := 0.0
	for zone in _zones["offices"]:
		center = maxf(center, 1.0 - Vector2(x, z).distance_to(zone[0]) / zone[1])
	match _theme_name:
		"seto":
			# Apartment and office blocks only on the mainland
			var island := Vector2(x, z).distance_to(_zones["towns"][0][0]) < 1200.0
			return "block" if not island and rnd < 0.16 else "japan_house"
		"california":
			return "block" if rnd < 0.10 else "sf_row"
	if center > 0.0:
		return "tower" if rnd < center * 0.9 else "office"
	return "office" if rnd < 0.10 else ("block" if rnd < 0.24 else "london_terrace")

# 1 on the sidewalk's outer edge, where street trees stand
func _is_curb(x: float, z: float) -> bool:
	var t: Dictionary = _theme["town"]
	var a: float = t["angle"]
	var g := Vector2(cos(a) * x - sin(a) * z, sin(a) * x + cos(a) * z)
	var b: Vector2 = t["block"]
	var in_block := Vector2(fposmod(g.x, b.x), fposmod(g.y, b.y))
	var edge := minf(minf(in_block.x, b.x - in_block.x), minf(in_block.y, b.y - in_block.y)) - float(t["street"]) * 0.5
	return edge > 0.2 and edge < 1.4

# --- scatter_field.gd provider (inner patch only) ---

func scatter_density(x: float, z: float) -> Vector4:
	var h := height_on_inner(x, z)
	if h < 0.4 or _is_cleared(x, z):
		return Vector4.ZERO
	var c := _cover_at(x, z, h)
	if c.y > 0.25:
		return Vector4(0.75 if _is_curb(x, z) else 0.0, 0.0, 0.0, 0.0)
	var shore := smoothstep(3.5, 1.0, h)
	match _theme_name:
		"seto":
			return Vector4(c.x, 0.0, 0.05 + 0.16 * shore + 0.25 * (1.0 - c.x) * smoothstep(8.0, 30.0, h), 0.35 * smoothstep(1.6, 3.0, h) * (1.0 - c.x * 0.7))
		"california":
			var scrub := 0.45 * smoothstep(0.35, 0.8, c.z) * smoothstep(2.0, 5.0, h)
			return Vector4(maxf(c.x, scrub), 0.0, 0.03 + 0.18 * shore, smoothstep(2.0, 4.0, h) * (1.0 - c.x * 0.6))
	return Vector4(c.x * 0.5, 0.0, 0.0, 0.7 * smoothstep(1.0, 2.0, h))

func scatter_ground(x: float, z: float) -> Vector4:
	var h := height_on_inner(x, z)
	if h < 0.3:
		return Vector4(0.0, 1.0, 0.0, NAN)
	var n := Vector3(h - height_on_inner(x + 4.0, z), 4.0, h - height_on_inner(x, z + 4.0)).normalized()
	return Vector4(n.x, n.y, n.z, h)

func scatter_tint(x: float, z: float) -> Color:
	var colors: Dictionary = _theme["colors"]
	return (colors["grass_a"] as Color).lerp(colors["grass_b"], smoothstep(-0.3, 0.3, _noise.get_noise_2d(z, x))).srgb_to_linear() * 1.25

func scatter_plant(x: float, z: float, h: float, _density: float, rnd: Vector3) -> Array:
	var spread := lerpf(0.85, 1.2, rnd.z)
	var noise := _noise.get_noise_2d(x * 1.7, z * 1.7)
	match _theme_name:
		"seto":
			# Primeval forest: evergreen oaks and laurels, red pine along the
			# shore and on dry ridges, momi fir mixed in at low altitude.
			var pine := clampf(0.12 + smoothstep(14.0, 3.0, h) * 0.75 + smoothstep(0.05, 0.4, noise) * 0.45, 0.0, 0.85)
			if rnd.x < pine:
				var p := lerpf(8.0, 16.0, rnd.y)
				return ["pine", p, p * spread, Color(0.115, 0.160, 0.055).lerp(Color(0.185, 0.225, 0.080), rnd.z)]
			if rnd.x > 0.93 and h < 260.0:
				var f := lerpf(14.0, 24.0, rnd.y)
				return ["fir", f, f * spread * 1.15, Color(0.070, 0.115, 0.050).lerp(Color(0.110, 0.155, 0.065), rnd.z)]
			var b := lerpf(8.0, 14.5, rnd.y) * lerpf(1.0, 0.65, smoothstep(300.0, 520.0, h))
			return ["broadleaf", b, b * spread * 1.25, Color(0.075, 0.140, 0.040).lerp(Color(0.190, 0.265, 0.080), rnd.z * rnd.z)]
		"california":
			if _density < 0.5 and rnd.x < 0.93:
				var s := lerpf(0.7, 2.0, rnd.y)
				return ["shrub", s, s * 1.4 * spread, Color(0.105, 0.130, 0.060).lerp(Color(0.21, 0.21, 0.10), rnd.z)]
			if rnd.x < 0.55:  # Monterey cypress and pine
				var c := lerpf(11.0, 21.0, rnd.y)
				return ["pine", c, c * spread, Color(0.080, 0.120, 0.055).lerp(Color(0.130, 0.170, 0.075), rnd.z)]
			var e := lerpf(14.0, 27.0, rnd.y)  # eucalyptus
			return ["birch", e, e * spread * 0.9, Color(0.145, 0.175, 0.095).lerp(Color(0.215, 0.235, 0.135), rnd.z)]
	var t := lerpf(8.0, 16.0, rnd.y)  # London plane
	return ["broadleaf", t, t * spread, Color(0.125, 0.190, 0.055).lerp(Color(0.225, 0.290, 0.085), rnd.z)]

func scatter_rock_color(_x: float, _z: float) -> Color:
	var colors: Dictionary = _theme["colors"]
	return (colors["rock_a"] as Color).lerp(colors["rock_b"], 0.55).srgb_to_linear()
