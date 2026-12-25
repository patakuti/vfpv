extends Node3D

# Streams trees, rocks and grass around the player as MultiMeshes.
#
# The owning stage supplies a `provider` object with these thread-safe calls:
#   scatter_density(x, z) -> Vector4
#       x = plant density 0-1, y = unused, z = rock density 0-1,
#       w = grass density 0-1 (before any height/slope rejection)
#   scatter_ground(x, z) -> Vector4
#       xyz = surface normal, w = height, or w = NAN where nothing may grow
#   scatter_tint(x, z) -> Color
#       grass color at this point
#   scatter_plant(x, z, height, density, rnd: Vector3) -> Array
#       [kind, height_m, width_m, color]; kind is a scatter_library.gd mesh.
#       rnd holds three 0-1 random numbers fixed for this plant.
#   scatter_rock_color(x, z) -> Color
# Plant and rock colors carry 1 - snow cover in alpha.
#
# plus PLANT_DENSITY, a multiplier on the candidate grid per block side, and
# optionally ROCK_SCALE, a multiplier on rock sizes.
#
# Every tree position is derived from its 64 m block's own seed, so the full
# mesh ("near" cell) and the impostor ("far" cell) of one tree coincide and
# foliage.gdshader can swap them by distance. Plants have no collision.
#
# Low plants (no impostor) and boulders live in the "low" cells instead, which
# reach further than "near" and grow in gradually at their outer edge.

const WaterEffects = preload("res://scripts/water_effects.gd")
const Lib = preload("res://scripts/scatter_library.gd")

const BLOCK: float = 64.0
const LAYER_CELL: Dictionary = {"near": 64.0, "low": 64.0, "far": 128.0, "grass": 32.0}

# near/low/far/grass = visible radius (m); trees = candidate grid per block side;
# tufts = grass candidates per 32 m cell
const PRESETS: Dictionary = {
	"low": {"near": 45.0, "low": 120.0, "far": 350.0, "grass": 0.0, "trees": 7, "tufts": 0},
	"mid": {"near": 60.0, "low": 180.0, "far": 600.0, "grass": 50.0, "trees": 9, "tufts": 600},
	"high": {"near": 75.0, "low": 250.0, "far": 900.0, "grass": 75.0, "trees": 10, "tufts": 900},
}
const MAX_FINISH_PER_FRAME: int = 4
const GROW_SHARE: float = 0.45    # part of the visible radius spent growing in
const BOULDER_SIZE: float = 0.9   # rocks from this scale up belong to "low"

var _provider: Object
var _player: Node3D
var _preset: Dictionary = PRESETS["mid"]
var _generation: int = 0
var _cells: Dictionary = {}     # [layer, ix, iz] -> Node3D
var _tasks: Dictionary = {}     # [layer, ix, iz] -> {id, generation}
var _results: Dictionary = {}
var _mutex := Mutex.new()
var _threaded: bool = OS.has_feature("threads")
var _last_scan := Vector3(INF, INF, INF)
var _queue: Array = []

var _mat_near: ShaderMaterial
var _mat_far: ShaderMaterial
var _mat_mirror: ShaderMaterial  # impostors at every distance, for reflections
var _mirrored: bool = false
var _mat_grass: ShaderMaterial
var _mat_low: ShaderMaterial
var _mat_rock: ShaderMaterial
var _mat_boulder: ShaderMaterial

# mirrored: also provide simplified trees for a water reflection.
func start(provider: Object, player: Node3D, quality: String, mirrored: bool = false) -> void:
	stop()
	if not _mat_near:
		_mat_near = Lib.foliage_material()
		_mat_far = Lib.foliage_material()
		_mat_mirror = Lib.foliage_material()
		_mat_grass = Lib.foliage_material()
		_mat_grass.set_shader_parameter("wind_strength", 0.35)
		_mat_low = Lib.foliage_material()
		_mat_rock = Lib.rock_material()
		_mat_boulder = Lib.rock_material()
		for kind in Lib.ALL_KINDS:
			Lib.mesh(kind)  # build on the main thread, not mid-flight
	_provider = provider
	_player = player
	_mirrored = mirrored
	_apply_preset(quality)

func set_quality(quality: String) -> void:
	if PRESETS[quality] == _preset or not _provider:
		return
	_clear_cells()
	_apply_preset(quality)

func _apply_preset(quality: String) -> void:
	_preset = PRESETS[quality]
	_mat_near.set_shader_parameter("fade_far", _preset["near"])
	_mat_near.set_shader_parameter("fade_width", 0.01)  # hard swap with the impostor
	_mat_far.set_shader_parameter("fade_near", _preset["near"])
	_mat_far.set_shader_parameter("fade_far", _preset["far"])
	_mat_far.set_shader_parameter("fade_width", _preset["far"] * 0.2)
	_mat_mirror.set_shader_parameter("fade_far", _preset["far"])
	_mat_mirror.set_shader_parameter("fade_width", _preset["far"] * 0.2)
	_mat_grass.set_shader_parameter("fade_far", _preset["grass"])
	_mat_grass.set_shader_parameter("fade_width", _preset["grass"] * 0.45)
	for entry in [[_mat_low, "low"], [_mat_boulder, "low"], [_mat_rock, "near"]]:
		entry[0].set_shader_parameter("fade_far", _preset[entry[1]])
		entry[0].set_shader_parameter("fade_width", _preset[entry[1]] * GROW_SHARE)
	_last_scan = Vector3(INF, INF, INF)

func stop() -> void:
	_clear_cells()
	# Workers may still be reading the provider; wait before it goes away.
	for key in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[key]["id"])
	_tasks.clear()
	_results.clear()
	_provider = null
	_player = null

func _exit_tree() -> void:
	stop()

func _clear_cells() -> void:
	_generation += 1
	for key in _cells:
		if _cells[key]:
			_cells[key].queue_free()
	_cells.clear()
	_queue.clear()

func _process(_delta: float) -> void:
	if not _provider or not _player:
		return
	var pos := _player.global_position
	for m in [_mat_near, _mat_low, _mat_far, _mat_mirror, _mat_grass, _mat_rock, _mat_boulder]:
		m.set_shader_parameter("viewer_pos", pos)
	if Vector2(pos.x - _last_scan.x, pos.z - _last_scan.z).length() > 12.0:
		_last_scan = pos
		_scan(pos)
	_collect()
	_dispatch()

func _scan(pos: Vector3) -> void:
	var wanted: Dictionary = {}
	_queue.clear()
	for layer in LAYER_CELL:
		var cell: float = LAYER_CELL[layer]
		var radius: float = _preset[layer]
		if radius <= 0.0:
			continue
		radius += 40.0  # load ahead of the visible radius
		var cx := floori(pos.x / cell)
		var cz := floori(pos.z / cell)
		var n := ceili(radius / cell)
		for z in range(cz - n, cz + n + 1):
			for x in range(cx - n, cx + n + 1):
				var dx := maxf(maxf(x * cell - pos.x, pos.x - (x + 1) * cell), 0.0)
				var dz := maxf(maxf(z * cell - pos.z, pos.z - (z + 1) * cell), 0.0)
				var d := sqrt(dx * dx + dz * dz)
				if d > radius:
					continue
				var key := [layer, x, z]
				wanted[key] = true
				if not _cells.has(key):
					_queue.append([d, key])
	_queue.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	for key in _cells.keys():
		if not wanted.has(key):
			if _cells[key]:
				_cells[key].queue_free()
			_cells.erase(key)

func _dispatch() -> void:
	# Without worker threads (Web) a task runs right here, so limit it to one.
	var budget := 3 if _threaded else 1
	while budget > 0 and not _queue.is_empty() and _tasks.size() < 6:
		var key: Array = _queue.pop_back()[1]
		if _tasks.has(key) or _cells.has(key):
			continue
		var id := WorkerThreadPool.add_task(_build_cell.bind(key, _provider, _preset), false, "scatter")
		_tasks[key] = {"id": id, "generation": _generation}
		budget -= 1

func _collect() -> void:
	var done := 0
	for key in _tasks.keys():
		if done >= MAX_FINISH_PER_FRAME:
			return
		var task: Dictionary = _tasks[key]
		if not WorkerThreadPool.is_task_completed(task["id"]):
			continue
		WorkerThreadPool.wait_for_task_completion(task["id"])
		_tasks.erase(key)
		_mutex.lock()
		var result: Dictionary = _results[key]
		_results.erase(key)
		_mutex.unlock()
		if task["generation"] == _generation:
			_instantiate(key, result)
			done += 1

func _instantiate(key: Array, result: Dictionary) -> void:
	_cells[key] = null  # remembers empty cells too, so they aren't rebuilt
	if result.is_empty():
		return
	var root := Node3D.new()
	var cell: float = LAYER_CELL[key[0]]
	root.position = Vector3(key[1] * cell, 0.0, key[2] * cell)
	for kind in result:
		var buf: PackedFloat32Array = result[kind]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = Lib.mesh(kind)
		mm.instance_count = buf.size() / 16
		mm.buffer = buf
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		match key[0]:
			"near": mi.material_override = _mat_rock if kind == "rock" else _mat_near
			"low": mi.material_override = _mat_boulder if kind == "rock" else _mat_low
			"far": mi.material_override = _mat_far
			"grass": mi.material_override = _mat_grass
		if key[0] not in ["near", "low"]:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.layers = WaterEffects.LAYER_DIRECT_ONLY
		root.add_child(mi)
		if _mirrored and key[0] == "far":
			var mirror := MultiMeshInstance3D.new()
			mirror.multimesh = mm
			mirror.material_override = _mat_mirror
			mirror.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mirror.layers = WaterEffects.LAYER_MIRROR_ONLY
			root.add_child(mirror)
	add_child(root)
	_cells[key] = root

# --- Worker side: only reads its arguments and the provider ---

func _build_cell(key: Array, provider: Object, preset: Dictionary) -> void:
	var out: Dictionary = {}
	match key[0]:
		"near", "low":
			_plant_block(provider, preset, key[1], key[2], Vector2.ZERO, key[0], out)
		"far":
			for bz in range(2):
				for bx in range(2):
					_plant_block(provider, preset, key[1] * 2 + bx, key[2] * 2 + bz, Vector2(bx, bz) * BLOCK, "far", out)
		"grass":
			_plant_grass(provider, preset, key[1], key[2], out)
	_mutex.lock()
	_results[key] = out
	_mutex.unlock()

static func _push(out: Dictionary, kind: String, b: Basis, o: Vector3, c: Color, snow: float = 0.0) -> void:
	if not out.has(kind):
		out[kind] = PackedFloat32Array()
	# Row-major 3x4 transform followed by the instance color.
	out[kind].append_array(PackedFloat32Array([
		b.x.x, b.y.x, b.z.x, o.x, b.x.y, b.y.y, b.z.y, o.y, b.x.z, b.y.z, b.z.z, o.z, c.r, c.g, c.b, 1.0 - snow]))

func _plant_block(provider: Object, preset: Dictionary, bx: int, bz: int, offset: Vector2, layer: String, out: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(bx, bz))
	var n := roundi(preset["trees"] * float(provider.PLANT_DENSITY))
	var pitch := BLOCK / n
	var rock_scale: float = provider.ROCK_SCALE if "ROCK_SCALE" in provider else 1.0
	for j in range(n):
		for i in range(n):
			# Draw all random numbers up front so all layers stay in step.
			var lx := (i + rng.randf()) * pitch
			var lz := (j + rng.randf()) * pitch
			var r_tree := rng.randf()
			var r_kind := rng.randf()
			var r_size := rng.randf()
			var r_yaw := rng.randf() * TAU
			var r_tone := rng.randf()
			var r_rock := rng.randf()
			var wx := bx * BLOCK + lx
			var wz := bz * BLOCK + lz
			var d: Vector4 = provider.scatter_density(wx, wz)
			var is_tree := r_tree < d.x
			var rock_size := lerpf(0.3, 1.9, r_size * r_size * r_size) * rock_scale
			var is_rock := not is_tree and r_rock < d.z and layer == ("low" if rock_size >= BOULDER_SIZE else "near")
			if not is_tree and not is_rock:
				continue
			var g: Vector4 = provider.scatter_ground(wx, wz)
			if is_nan(g.w) or g.y < (0.70 if is_tree else 0.55):
				continue
			var o := Vector3(offset.x + lx, g.w, offset.y + lz)
			if is_rock:
				var up := Vector3(g.x, g.y, g.z)
				var rb := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, r_yaw)
				var tone := lerpf(0.75, 1.3, r_tone)
				var rock: Color = provider.scatter_rock_color(wx, wz)
				_push(out, "rock", rb.scaled_local(Vector3.ONE * rock_size), o, rock * tone, 1.0 - rock.a)
				continue
			var plant: Array = provider.scatter_plant(wx, wz, g.w, d.x, Vector3(r_kind, r_size, r_tone))
			var kind: String = plant[0]
			if Lib.has_far_version(kind) == (layer == "low"):
				continue
			if layer == "far":
				kind += "_far"
			o.y -= 0.02 * plant[1]
			# Wind-shaped plants all point the same way.
			var yaw := (r_yaw - PI) * 0.12 + Lib.LEE_YAW if plant[0].begins_with("krummholz") else r_yaw
			_push(out, kind, Basis(Vector3.UP, yaw).scaled(Vector3(plant[2], plant[1], plant[2])), o, plant[3], 1.0 - plant[3].a)

func _plant_grass(provider: Object, preset: Dictionary, cx: int, cz: int, out: Dictionary) -> void:
	const SIZE := 32.0
	const GRID := 16  # 2 m, same spacing as the finest terrain mesh
	var ox := cx * SIZE
	var oz := cz * SIZE
	var mid: Vector4 = provider.scatter_density(ox + SIZE * 0.5, oz + SIZE * 0.5)
	if mid.w < 0.02:
		return
	var heights := PackedFloat32Array()
	for j in range(GRID + 1):
		for i in range(GRID + 1):
			var g: Vector4 = provider.scatter_ground(ox + i * 2.0, oz + j * 2.0)
			heights.append(g.w if g.y > 0.72 else NAN)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(cx, cz, 77))
	var tint: Color = provider.scatter_tint(ox + SIZE * 0.5, oz + SIZE * 0.5)
	for k in range(int(preset["tufts"] * mid.w)):
		var lx := rng.randf() * SIZE
		var lz := rng.randf() * SIZE
		var gi := mini(int(lx * 0.5), GRID - 1)
		var gj := mini(int(lz * 0.5), GRID - 1)
		var fx := lx * 0.5 - gi
		var fz := lz * 0.5 - gj
		var a := gj * (GRID + 1) + gi
		var h := lerpf(lerpf(heights[a], heights[a + 1], fx), lerpf(heights[a + GRID + 1], heights[a + GRID + 2], fx), fz)
		if is_nan(h):
			continue
		var s := rng.randf_range(0.35, 0.95)
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s * 1.2, s, s * 1.2))
		var c := tint * rng.randf_range(0.75, 1.2)
		_push(out, "grass", b, Vector3(lx, h, lz), c)
