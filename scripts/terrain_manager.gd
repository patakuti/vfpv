extends Node3D

# Endless procedural landscape: a quadtree of chunks (64 m near the player,
# up to 2 km on the horizon), all with the same vertex count. Chunk arrays
# are computed on worker threads; nodes are created on the main thread.
# A parent stays visible until all of its children are ready, so there are
# never holes, and skirts hide the seams between levels.

const WaterEffects = preload("res://scripts/water_effects.gd")
const Tex = preload("res://scripts/procedural_textures.gd")

const CHUNK_SIZE: float = 64.0  # level 0
const MAX_LEVEL: int = 5        # 64 << 5 = 2048 m
const N: int = 32               # quads per chunk side
const WATER_LEVEL: float = 0.0
const PLANT_DENSITY: float = 1.0  # read by scatter_field.gd
const RIVER_BED: float = -7.0

# split: a chunk is subdivided within split * its own size
# mirror: resolution of the water reflection (0 = sky color only)
const PRESETS: Dictionary = {
	"low": {"split": 1.0, "horizon": 3000.0, "detail": 0, "mirror": 0.0},
	"mid": {"split": 1.3, "horizon": 4200.0, "detail": 1, "mirror": 0.35},
	"high": {"split": 1.7, "horizon": 5600.0, "detail": 2, "mirror": 0.5},
}
const MIRROR_DISTANCE: float = 1500.0  # keep in step with lake_water.gdshader
const UNUSED_FRAMES: int = 90  # frames a hidden chunk is kept before freeing
const MAX_FINISH_PER_FRAME: int = 3

var _biome: FastNoiseLite
var _hills: FastNoiseLite
var _ridges: FastNoiseLite
var _rough: FastNoiseLite
var _mesa: FastNoiseLite
var _river: FastNoiseLite
var _forest: FastNoiseLite

var _player: Node3D
var _enabled: bool = false
var _preset: Dictionary = PRESETS["mid"]
var _threaded: bool = OS.has_feature("threads")

var _chunks: Dictionary = {}   # Vector3i(x, z, level) -> chunk record
var _tasks: Dictionary = {}    # Vector3i -> WorkerThreadPool task id
var _results: Dictionary = {}  # Vector3i -> arrays, guarded by _mutex
var _mutex := Mutex.new()
var _wanted: Array = []        # [priority, key], nearest last
var _last_update := Vector3(INF, INF, INF)
var _dirty: bool = true
var _indices: PackedInt32Array

var _material: ShaderMaterial
var _water_material: ShaderMaterial
var _water: MeshInstance3D
var _water_effects: WaterEffects

func _ready() -> void:
	# Keep filling in the landscape behind the pause screen.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_indices = _build_indices()

	_material = ShaderMaterial.new()
	_material.shader = preload("res://shaders/terrain_ground.gdshader")
	_material.set_shader_parameter("noise_tex", Tex.noise())
	_material.set_shader_parameter("detail_normal_tex", Tex.normal_map())
	_material.set_shader_parameter("water_level", WATER_LEVEL)

	_water_material = ShaderMaterial.new()
	_water_material.shader = preload("res://shaders/lake_water.gdshader")
	_water_material.set_shader_parameter("noise_tex", Tex.noise())
	_water_material.set_shader_parameter("detail_normal_tex", Tex.normal_map())
	_water_effects = WaterEffects.new()
	_water_effects.setup(_water_material, is_water_at_world_xz)
	add_child(_water_effects)
	_create_noises()

# canyon_manager.gd extends this together with the landscape functions below.
func _create_noises() -> void:
	_biome = _make_noise(0.0007, 2)
	_hills = _make_noise(0.0034, 4)
	_ridges = _make_noise(0.0012, 5, FastNoiseLite.FRACTAL_RIDGED)
	_ridges.fractal_gain = 0.42
	_rough = _make_noise(0.017, 4)
	_mesa = _make_noise(0.0042, 3)
	_river = _make_noise(0.00095, 2)
	_forest = _make_noise(0.0052, 3)

func _make_noise(freq: float, octaves: int, fractal: int = FastNoiseLite.FRACTAL_FBM) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = randi()
	n.frequency = freq
	n.fractal_type = fractal
	n.fractal_octaves = octaves
	return n

# --- Landscape definition (thread-safe: reads the noise objects only) ---

# Returns Vector4(height, arid weight, mountain weight, 1 = away from rivers)
func _sample(x: float, z: float) -> Vector4:
	var b := _biome.get_noise_2d(x, z)
	var arid := smoothstep(0.10, 0.26, -b)
	var mountain := smoothstep(0.02, 0.36, b)
	var rough := _rough.get_noise_2d(x, z)

	var h := 24.0 + _hills.get_noise_2d(x, z) * 30.0 + rough * (3.5 + mountain * 12.0)
	if arid > 0.0:
		# Flat-topped mesas with a ledge halfway up
		var m := _mesa.get_noise_2d(x, z) + rough * 0.05
		var mesa := 9.0 + smoothstep(-0.10, 0.0, m) * 34.0 + smoothstep(0.10, 0.17, m) * 36.0 + rough * 5.0
		h = lerpf(h, mesa, arid)
	if mountain > 0.0:
		var r := (_ridges.get_noise_2d(x, z) + 1.0) * 0.5
		# Smoothstep instead of a power curve: rounds off needle-like peaks
		h += smoothstep(0.12, 0.95, r) * 235.0 * mountain

	var away := smoothstep(0.022, 0.24, absf(_river.get_noise_2d(x, z)))
	# Canyons keep steep walls; elsewhere valleys open up gently.
	var valley := lerpf(away * (2.0 - away), smoothstep(0.0, 0.45, away), arid)
	return Vector4(lerpf(RIVER_BED, h, valley), arid, mountain, away)

# Surface the player can hit: the ground, or the water above it.
func get_height_at(world_x: float, world_z: float) -> float:
	return maxf(_sample(world_x, world_z).x, WATER_LEVEL)

func is_water_at_world_xz(world_pos: Vector3) -> bool:
	return _enabled and _sample(world_pos.x, world_pos.z).x < WATER_LEVEL

func _forest_density(x: float, z: float, s: Vector4) -> float:
	var f := smoothstep(-0.12, 0.28, _forest.get_noise_2d(x, z) + s.z * 0.12)
	return f * (1.0 - s.y) * smoothstep(150.0, 95.0, s.x) * smoothstep(2.0, 6.0, s.x)

# --- scatter_field.gd provider ---

func scatter_density(x: float, z: float) -> Vector4:
	var s := _sample(x, z)
	if s.x < WATER_LEVEL + 0.6:
		return Vector4.ZERO
	var forest := _forest_density(x, z, s)
	var lone := 0.012 * (1.0 - s.y) * smoothstep(130.0, 90.0, s.x) * smoothstep(1.5, 4.0, s.x)
	var rocks := 0.015 + 0.10 * s.y + 0.10 * s.z + 0.12 * smoothstep(4.0, 1.0, s.x)
	var grass := (1.0 - s.y) * smoothstep(110.0, 70.0, s.x) * smoothstep(1.5, 3.5, s.x) * lerpf(1.0, 0.35, forest)
	return Vector4(maxf(forest * 0.92, lone), 0.0, rocks, grass)

func scatter_ground(x: float, z: float) -> Vector4:
	var h := _sample(x, z).x
	if h < WATER_LEVEL + 0.3:
		return Vector4(0.0, 1.0, 0.0, NAN)
	var n := Vector3(h - _sample(x + 2.0, z).x, 2.0, h - _sample(x, z + 2.0).x).normalized()
	return Vector4(n.x, n.y, n.z, h)

func scatter_tint(x: float, z: float) -> Color:
	var dry := smoothstep(-0.3, 0.3, _hills.get_noise_2d(z * 0.7, x * 0.7))
	return Color(0.13, 0.20, 0.055).lerp(Color(0.33, 0.33, 0.11), dry)

func scatter_plant(x: float, z: float, h: float, density: float, rnd: Vector3) -> Array:
	var conifer := scatter_conifer_share(x, z, h)
	# Thin forest edges grow shorter trees.
	var vigor := lerpf(0.55, 1.0, clampf(density * 1.6, 0.0, 1.0))
	if rnd.x < conifer:
		var tall := lerpf(9.0, 19.0, rnd.y) * vigor
		return ["fir", tall, tall * lerpf(0.9, 1.3, rnd.z), Color(0.105, 0.19, 0.085).lerp(Color(0.17, 0.25, 0.10), rnd.z)]
	var tall := lerpf(7.0, 13.0, rnd.y) * vigor
	var col := Color(0.20, 0.31, 0.09).lerp(Color(0.33, 0.37, 0.11), rnd.z).lerp(scatter_tint(x, z), 0.3)
	return ["broadleaf", tall, tall * lerpf(0.85, 1.2, rnd.z), col]

func scatter_conifer_share(x: float, z: float, h: float) -> float:
	return clampf(0.25 + _sample(x, z).z * 0.9 + (h - 45.0) * 0.012, 0.05, 1.0)

func scatter_rock_color(x: float, z: float) -> Color:
	return Color(0.36, 0.345, 0.32).lerp(Color(0.52, 0.27, 0.15), _sample(x, z).y)

# --- Stage control ---

func setup(player: Node3D) -> void:
	_player = player
	_enabled = true
	_dirty = true
	if not _water:
		_water = MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2(12000, 12000)
		_water.mesh = plane
		_water.material_override = _water_material
		_water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_water.layers = WaterEffects.LAYER_DIRECT_ONLY
		add_child(_water)
	_water.visible = true
	_water_effects.set_player(player)

func set_sun_direction(dir: Vector3) -> void:
	_water_material.set_shader_parameter("sun_dir", dir)

# level: "low" / "mid" / "high" ("auto" is resolved by stage_environment.gd).
# Only the subdivision distance changes, so existing chunks stay valid.
func set_quality(level: String) -> void:
	_preset = PRESETS[level]
	_material.set_shader_parameter("detail_level", _preset["detail"])
	if _preset["mirror"] > 0.0:
		_water_effects.configure_reflection(_preset["mirror"], WaterEffects.ALL_LAYERS & ~WaterEffects.LAYER_DIRECT_ONLY)
	_dirty = true

func deactivate() -> void:
	_enabled = false
	_player = null
	_finish_all_tasks()
	for key in _chunks:
		_chunks[key]["node"].queue_free()
	_chunks.clear()
	_wanted.clear()
	_set_mirror(false)
	_water_effects.set_player(null)
	if _water:
		_water.visible = false

func _exit_tree() -> void:
	_finish_all_tasks()

func _finish_all_tasks() -> void:
	for key in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[key])
	_tasks.clear()
	_results.clear()

const SPAWN_ALTITUDE: float = 45.0
const SPAWN_CLEAR_DISTANCE: float = 1000.0

# An open spot near a river with a clear run ahead (-Z), so the first seconds
# of a flight never end in a mountainside. Falls back to the spot with the
# longest clear run if none is fully clear.
func find_spawn() -> Vector3:
	var best := Vector3(0.0, get_height_at(0.0, 0.0) + 60.0, 0.0)
	var best_run := -1.0
	for i in range(400):
		var a := i * 2.39996
		var r := 60.0 * sqrt(i)
		var x := cos(a) * r
		var z := sin(a) * r
		var s := _sample(x, z)
		if s.y > 0.05 or s.z > 0.5 or s.w > 0.7:
			continue
		var y := maxf(s.x, WATER_LEVEL) + SPAWN_ALTITUDE
		var run := 0.0
		while run < SPAWN_CLEAR_DISTANCE and get_height_at(x, z - run - 25.0) < y - 25.0:
			run += 25.0
		if run > best_run:
			best_run = run
			best = Vector3(x, y, z)
			if run >= SPAWN_CLEAR_DISTANCE:
				break
	return best

# --- Chunk streaming ---

func _process(_delta: float) -> void:
	if not _enabled or not _player:
		return
	var pos := _player.global_position
	_water.position = Vector3(snappedf(pos.x, 64.0), WATER_LEVEL, snappedf(pos.z, 64.0))

	_collect_finished()
	if _dirty or Vector2(pos.x - _last_update.x, pos.z - _last_update.z).length() > 12.0:
		_last_update = pos
		_dirty = false
		_update_visible(pos)
	_start_tasks()
	if Engine.get_process_frames() % 4 == 0:
		_set_mirror(_preset["mirror"] > 0.0 and _is_water_in_view(pos))

func _set_mirror(on: bool) -> void:
	_water_effects.set_reflecting(on)
	_water_material.set_shader_parameter("mirror_amount", 1.0 if on else 0.0)

# Rendering the reflection costs a second pass over the scenery, so it only
# runs while a chunk containing water is on screen and close enough to matter.
func _is_water_in_view(pos: Vector3) -> bool:
	var cam := get_viewport().get_camera_3d()
	if not cam:
		return false
	var planes := cam.get_frustum()
	for key in _chunks:
		var chunk: Dictionary = _chunks[key]
		if not chunk["water"] or not chunk["mesh"].visible or _distance_to_chunk(key, pos) > MIRROR_DISTANCE:
			continue
		var size: float = CHUNK_SIZE * (1 << key.z)
		var box := AABB(Vector3(key.x * size, WATER_LEVEL - 0.5, key.y * size), Vector3(size, 1.0, size))
		var inside := true
		for plane in planes:
			if plane.is_point_over(box.get_support(-plane.normal)):
				inside = false
				break
		if inside:
			return true
	return false

func _distance_to_chunk(key: Vector3i, pos: Vector3) -> float:
	var size := CHUNK_SIZE * (1 << key.z)
	var dx := maxf(maxf(key.x * size - pos.x, pos.x - (key.x + 1) * size), 0.0)
	var dz := maxf(maxf(key.y * size - pos.z, pos.z - (key.y + 1) * size), 0.0)
	return sqrt(dx * dx + dz * dz)

func _update_visible(pos: Vector3) -> void:
	var root_size := CHUNK_SIZE * (1 << MAX_LEVEL)
	var horizon: float = _preset["horizon"]
	var r := ceili(horizon / root_size)
	var cx := floori(pos.x / root_size)
	var cz := floori(pos.z / root_size)
	var show: Array[Vector3i] = []
	_wanted.clear()
	for z in range(cz - r, cz + r + 1):
		for x in range(cx - r, cx + r + 1):
			var key := Vector3i(x, z, MAX_LEVEL)
			if _distance_to_chunk(key, pos) <= horizon:
				_visit(key, pos, show)
	_wanted.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])

	var frame := Engine.get_process_frames()
	for key in _chunks:
		_chunks[key]["mesh"].visible = false
	for key in show:
		_chunks[key]["mesh"].visible = true
		_chunks[key]["used"] = frame
	for key in _chunks.keys():
		if frame - _chunks[key]["used"] > UNUSED_FRAMES:
			_chunks[key]["node"].queue_free()
			_chunks.erase(key)

# Appends the chunks to draw for this subtree and queues missing ones.
# Returns true if they cover it completely.
func _visit(key: Vector3i, pos: Vector3, show: Array[Vector3i]) -> bool:
	var size := CHUNK_SIZE * (1 << key.z)
	var dist := _distance_to_chunk(key, pos)
	var loaded: bool = _chunks.has(key)
	if loaded:
		_chunks[key]["used"] = Engine.get_process_frames()

	if key.z == 0 or dist > size * float(_preset["split"]):
		if loaded:
			show.append(key)
			return true
		_want(key, dist, size)
		# Merging: keep drawing the finer chunks until this one is ready.
		return _show_loaded_descendants(key, show)

	var start := show.size()
	var complete := true
	for i in range(4):
		var child := Vector3i(key.x * 2 + (i & 1), key.y * 2 + (i >> 1), key.z - 1)
		if not _visit(child, pos, show):
			complete = false
	if complete:
		return true
	if loaded:
		show.resize(start)
		show.append(key)
		return true
	_want(key, dist, size)
	return false

func _show_loaded_descendants(key: Vector3i, show: Array[Vector3i]) -> bool:
	if key.z == 0:
		return false
	var complete := true
	for i in range(4):
		var child := Vector3i(key.x * 2 + (i & 1), key.y * 2 + (i >> 1), key.z - 1)
		if _chunks.has(child):
			show.append(child)
		elif not _show_loaded_descendants(child, show):
			complete = false
	return complete

func _want(key: Vector3i, dist: float, size: float) -> void:
	if not _tasks.has(key):
		# Nearest (relative to size) first; coarse before fine on ties.
		_wanted.append([dist / size - key.z * 0.05, key])

func _start_tasks() -> void:
	# Without worker threads (Web) a task runs right here, so limit it to one.
	var budget := 4 if _threaded else 1
	while budget > 0 and not _wanted.is_empty() and _tasks.size() < 8:
		var key: Vector3i = _wanted.pop_back()[1]
		if _tasks.has(key) or _chunks.has(key):
			continue
		_tasks[key] = WorkerThreadPool.add_task(_compute_chunk.bind(key), true, "terrain chunk")
		budget -= 1

func _collect_finished() -> void:
	var done := 0
	for key in _tasks.keys():
		if done >= MAX_FINISH_PER_FRAME:
			break
		if not WorkerThreadPool.is_task_completed(_tasks[key]):
			continue
		WorkerThreadPool.wait_for_task_completion(_tasks[key])
		_tasks.erase(key)
		_mutex.lock()
		var result: Dictionary = _results[key]
		_results.erase(key)
		_mutex.unlock()
		_create_chunk(key, result)
		_dirty = true
		done += 1

func _create_chunk(key: Vector3i, data: Dictionary) -> void:
	var size := CHUNK_SIZE * (1 << key.z)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data["arrays"])
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _material
	mi.visible = false
	var node: Node3D
	if key.z == 0:
		# Only the finest chunks collide; they always surround the player.
		node = StaticBody3D.new()
		var step := size / N
		var hmap := HeightMapShape3D.new()
		hmap.map_width = N + 1
		hmap.map_depth = N + 1
		hmap.map_data = data["collision"]
		var col := CollisionShape3D.new()
		col.shape = hmap
		# HeightMapShape3D is centered, so offset to match the mesh
		col.position = Vector3(size * 0.5, 0.0, size * 0.5)
		col.scale = Vector3(step, 1.0, step)
		node.add_child(col)
	else:
		node = Node3D.new()
	node.position = Vector3(key.x * size, 0.0, key.y * size)
	node.add_child(mi)
	add_child(node)
	_chunks[key] = {"node": node, "mesh": mi, "water": data["water"], "used": Engine.get_process_frames()}

# --- Worker side ---

func _build_indices() -> PackedInt32Array:
	var idx := PackedInt32Array()
	var w := N + 1
	for z in range(N):
		for x in range(N):
			var a := z * w + x
			idx.append_array([a, a + 1, a + w, a + 1, a + w + 1, a + w])
	# Skirts: 4 edges, each a strip from the border down to dropped copies.
	# Emitted double-sided so the winding never matters.
	var base := w * w
	for e in range(4):
		for i in range(N):
			var a := _edge_index(e, i)
			var b := _edge_index(e, i + 1)
			var c := base + e * w + i
			idx.append_array([a, b, c, b, c + 1, c, a, c, b, b, c, c + 1])
	return idx

static func _edge_index(edge: int, i: int) -> int:
	var w := N + 1
	match edge:
		0: return i
		1: return N * w + i
		2: return i * w
	return i * w + N

func _compute_chunk(key: Vector3i) -> void:
	var size := CHUNK_SIZE * (1 << key.z)
	var step := size / N
	var ox := key.x * size
	var oz := key.y * size
	var w := N + 1
	var gw := N + 3  # one extra sample on every side, for the normals
	var grid := PackedFloat32Array()
	grid.resize(gw * gw)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var total := w * w + 4 * w
	verts.resize(total)
	normals.resize(total)
	colors.resize(total)
	var water := false
	var collision := PackedFloat32Array()
	collision.resize(w * w)

	for z in range(-1, N + 2):
		for x in range(-1, N + 2):
			var wx := ox + x * step
			var wz := oz + z * step
			var s := _sample(wx, wz)
			grid[(z + 1) * gw + x + 1] = s.x
			if x >= 0 and z >= 0 and x <= N and z <= N:
				var i := z * w + x
				verts[i] = Vector3(x * step, s.x, z * step)
				colors[i] = Color(s.y, s.z, _forest_density(wx, wz, s), s.w)
				collision[i] = maxf(s.x, WATER_LEVEL)
				water = water or s.x < WATER_LEVEL
	for z in range(w):
		for x in range(w):
			var g := (z + 1) * gw + x + 1
			normals[z * w + x] = Vector3(grid[g - 1] - grid[g + 1], 2.0 * step, grid[g - gw] - grid[g + gw]).normalized()
	for e in range(4):
		for i in range(w):
			var src := _edge_index(e, i)
			var dst := w * w + e * w + i
			verts[dst] = verts[src] - Vector3(0.0, step * 2.0, 0.0)
			normals[dst] = normals[src]
			colors[dst] = colors[src]

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = _indices
	_mutex.lock()
	_results[key] = {"arrays": arrays, "collision": collision, "water": water}
	_mutex.unlock()
