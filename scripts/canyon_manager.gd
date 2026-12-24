extends Node3D

const CHUNK_SIZE: float = 64.0

# Quality presets: [render_distance, mesh_resolution, chunks_per_frame]
const QUALITY_PRESETS: Dictionary = {
	"low": [2, 16, 1],
	"mid": [3, 24, 2],
	"high": [4, 32, 2],
}
const AUTO_RENDER_MIN: int = 2
const AUTO_RENDER_MAX: int = 4
const AUTO_FPS_LOW: float = 30.0
const AUTO_FPS_HIGH: float = 50.0
const AUTO_FPS_WINDOW: float = 3.0

const HEIGHT_AMPLITUDE: float = 135.0
# Two-threshold cliff model: below CLIFF_LOW = flat valley, above CLIFF_HIGH
# = flat plateau, between = steep cliff slope. Narrow band = sharp cliff.
const CLIFF_LOW: float = 0.54
const CLIFF_HIGH: float = 0.58
# Secondary noise adds micro-bumps to break up flat floors and plateau tops.
# Plateau tops are more weathered/rocky — stronger bumps than valley floor.
const VALLEY_DETAIL_AMP: float = 8.0
const PLATEAU_DETAIL_AMP: float = 20.0
const DETAIL_FREQUENCY: float = 0.05
# Stratum bands shade cliff faces as horizontal rock layers.
const STRATUM_WAVELENGTH: float = 18.0
const STRATUM_STRENGTH: float = 0.12

# Safe-spawn search parameters
const SPAWN_ALTITUDE: float = 12.0       # meters above terrain at spawn
const VALLEY_CLIFF_T_MAX: float = 0.1    # cliff_t threshold below which terrain is "safe"
const CORRIDOR_DEPTH: float = 300.0      # check this far ahead (-Z) for obstacles (~3.75s at 80m/s)
const CORRIDOR_STEPS: int = 15           # sample every ~20m along the corridor
const CORRIDOR_HALF_WIDTH: float = 15.0  # check 3 lanes: -width, center, +width

var render_distance: int = 4
var mesh_resolution: int = 32
var chunks_per_frame: int = 2
var quality_mode: String = "auto"

var _fps_samples: Array[float] = []
var _fps_timer: float = 0.0

var _noise: FastNoiseLite
var _detail_noise: FastNoiseLite
var _active_chunks: Dictionary = {}  # Vector2i -> Node3D
var _player: Node3D
var _pending_chunks: Array[Vector2i] = []
var _shared_material: StandardMaterial3D
var _enabled: bool = false

func _ready() -> void:
	# FBM creates blob-like mass regions; threshold + plateau cap carves
	# them into broad mesas (flat-topped hills) with steep walls.
	_noise = FastNoiseLite.new()
	_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise.seed = randi()
	_noise.frequency = 0.005
	_noise.fractal_octaves = 4

	# Secondary noise for micro-detail bumps on all surfaces
	_detail_noise = FastNoiseLite.new()
	_detail_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	_detail_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_detail_noise.seed = randi()
	_detail_noise.frequency = DETAIL_FREQUENCY
	_detail_noise.fractal_octaves = 3

	_shared_material = StandardMaterial3D.new()
	_shared_material.vertex_color_use_as_albedo = true
	# _height_color() is authored in sRGB; without this Forward+ reads it as
	# linear and washes sunlit rock out to white.
	_shared_material.vertex_color_is_srgb = true
	_shared_material.roughness = 0.80

func activate(player: Node3D) -> void:
	_player = player
	_enabled = true

func set_quality(mode: String) -> void:
	quality_mode = mode
	_fps_samples.clear()
	_fps_timer = 0.0
	if mode in QUALITY_PRESETS:
		var preset: Array = QUALITY_PRESETS[mode]
		var new_resolution: int = preset[1]
		var need_rebuild: bool = (new_resolution != mesh_resolution)
		render_distance = preset[0]
		mesh_resolution = new_resolution
		chunks_per_frame = preset[2]
		if need_rebuild and _enabled:
			_rebuild_all_chunks()
	elif mode == "auto":
		mesh_resolution = 32
		chunks_per_frame = 2

func _rebuild_all_chunks() -> void:
	var keys: Array = _active_chunks.keys().duplicate()
	for key in keys:
		_active_chunks[key].queue_free()
		_active_chunks.erase(key)

func _update_auto_quality(delta: float) -> void:
	if quality_mode != "auto" or not _enabled:
		return
	_fps_timer += delta
	_fps_samples.append(Engine.get_frames_per_second())
	if _fps_timer < AUTO_FPS_WINDOW:
		return
	var total: float = 0.0
	for s in _fps_samples:
		total += s
	var avg_fps: float = total / _fps_samples.size()
	_fps_samples.clear()
	_fps_timer = 0.0
	if avg_fps < AUTO_FPS_LOW and render_distance > AUTO_RENDER_MIN:
		render_distance -= 1
	elif avg_fps > AUTO_FPS_HIGH and render_distance < AUTO_RENDER_MAX:
		render_distance += 1

func deactivate() -> void:
	_enabled = false
	_player = null
	for key in _active_chunks:
		_active_chunks[key].queue_free()
	_active_chunks.clear()
	_pending_chunks.clear()

func _process(delta: float) -> void:
	if not _enabled or not _player:
		return

	_update_auto_quality(delta)

	var player_chunk := Vector2i(
		floori(_player.global_position.x / CHUNK_SIZE),
		floori(_player.global_position.z / CHUNK_SIZE)
	)

	_pending_chunks.clear()
	for x in range(player_chunk.x - render_distance, player_chunk.x + render_distance + 1):
		for z in range(player_chunk.y - render_distance, player_chunk.y + render_distance + 1):
			var key := Vector2i(x, z)
			if not _active_chunks.has(key):
				_pending_chunks.append(key)

	_pending_chunks.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - player_chunk).length_squared() < (b - player_chunk).length_squared()
	)

	var created := 0
	for key in _pending_chunks:
		if created >= chunks_per_frame:
			break
		_create_chunk(key)
		created += 1

	var to_remove: Array[Vector2i] = []
	for key in _active_chunks:
		if abs(key.x - player_chunk.x) > render_distance + 1 or abs(key.y - player_chunk.y) > render_distance + 1:
			to_remove.append(key)

	for key in to_remove:
		_active_chunks[key].queue_free()
		_active_chunks.erase(key)

func _sample_cliff_t(wx: float, wz: float) -> float:
	var n := _noise.get_noise_2d(wx, wz)
	var raw01: float = clamp((n + 1.0) * 0.5, 0.0, 1.0)
	return clamp((raw01 - CLIFF_LOW) / (CLIFF_HIGH - CLIFF_LOW), 0.0, 1.0)

func _sample_height(wx: float, wz: float) -> float:
	var cliff_t := _sample_cliff_t(wx, wz)
	var h: float = cliff_t * HEIGHT_AMPLITUDE
	h += _detail_noise.get_noise_2d(wx, wz) * lerp(VALLEY_DETAIL_AMP, PLATEAU_DETAIL_AMP, cliff_t)
	return h

# Returns true if spawn_x/spawn_z and the forward corridor (-Z) are all valley terrain.
func _is_safe_corridor(spawn_x: float, spawn_z: float) -> bool:
	var step: float = CORRIDOR_DEPTH / CORRIDOR_STEPS
	for i in range(CORRIDOR_STEPS + 1):
		var dz: float = i * step
		for dx in [-CORRIDOR_HALF_WIDTH, 0.0, CORRIDOR_HALF_WIDTH]:
			if _sample_cliff_t(spawn_x + dx, spawn_z - dz) > VALLEY_CLIFF_T_MAX:
				return false
	return true

# Spiral search from origin for a valley position with an open corridor ahead.
func find_safe_spawn() -> Vector3:
	var search_step: float = 20.0
	var max_rings: int = 25
	for ring in range(max_rings + 1):
		var candidates: Array[Vector2] = []
		if ring == 0:
			candidates.append(Vector2.ZERO)
		else:
			var r: float = ring * search_step
			var pts: int = maxi(8, ring * 4)
			for i in range(pts):
				var angle: float = i * TAU / pts
				candidates.append(Vector2(cos(angle) * r, sin(angle) * r))
		for c in candidates:
			if _is_safe_corridor(c.x, c.y):
				return Vector3(c.x, _sample_height(c.x, c.y) + SPAWN_ALTITUDE, c.y)
	return Vector3(0.0, SPAWN_ALTITUDE, 0.0)

func _height_color(h: float) -> Color:
	# Valley floor (red-brown) → mid slope (orange) → ridge top (sandy)
	var low := Color(0.70, 0.32, 0.18)
	var mid := Color(0.95, 0.55, 0.25)
	var high := Color(1.00, 0.85, 0.62)
	var base: Color
	if h < 40.0:
		var t: float = clamp(h / 40.0, 0.0, 1.0)
		base = low.lerp(mid, t)
	else:
		var t: float = clamp((h - 40.0) / 80.0, 0.0, 1.0)
		base = mid.lerp(high, t)
	# Horizontal stratum bands — visible on cliff faces (varying h), uniform on
	# valley/plateau (constant h) so no distracting banding there.
	var stratum: float = sin(h * TAU / STRATUM_WAVELENGTH) * STRATUM_STRENGTH
	base.r = clamp(base.r * (1.0 + stratum), 0.0, 1.0)
	base.g = clamp(base.g * (1.0 + stratum), 0.0, 1.0)
	base.b = clamp(base.b * (1.0 + stratum), 0.0, 1.0)
	return base

func _create_chunk(coord: Vector2i) -> void:
	var chunk := StaticBody3D.new()
	chunk.position = Vector3(coord.x * CHUNK_SIZE, 0, coord.y * CHUNK_SIZE)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var step := CHUNK_SIZE / mesh_resolution
	var heights := PackedFloat32Array()
	heights.resize((mesh_resolution + 1) * (mesh_resolution + 1))

	var vert_count := (mesh_resolution + 1) * (mesh_resolution + 1)
	var colors := PackedColorArray()
	colors.resize(vert_count)
	var normals := PackedVector3Array()
	normals.resize(vert_count)

	for z in range(mesh_resolution + 1):
		for x in range(mesh_resolution + 1):
			var world_x := coord.x * CHUNK_SIZE + x * step
			var world_z := coord.y * CHUNK_SIZE + z * step

			var h: float = _sample_height(world_x, world_z)

			var idx := z * (mesh_resolution + 1) + x
			heights[idx] = h
			colors[idx] = _height_color(h)

	# Smooth normals from central differences. Samples just outside the chunk
	# come from the height function, so lighting has no seams between chunks.
	var row := mesh_resolution + 1
	for z in range(row):
		for x in range(row):
			var wx := coord.x * CHUNK_SIZE + x * step
			var wz := coord.y * CHUNK_SIZE + z * step
			var i := z * row + x
			var west: float = heights[i - 1] if x > 0 else _sample_height(wx - step, wz)
			var east: float = heights[i + 1] if x < mesh_resolution else _sample_height(wx + step, wz)
			var north: float = heights[i - row] if z > 0 else _sample_height(wx, wz - step)
			var south: float = heights[i + row] if z < mesh_resolution else _sample_height(wx, wz + step)
			normals[i] = Vector3(west - east, 2.0 * step, north - south).normalized()

	for z in range(mesh_resolution):
		for x in range(mesh_resolution):
			var idx00 := z * (mesh_resolution + 1) + x
			var idx10 := idx00 + 1
			var idx01 := idx00 + (mesh_resolution + 1)
			var idx11 := idx01 + 1

			var x0 := x * step
			var z0 := z * step
			var x1 := x0 + step
			var z1 := z0 + step

			var h00 := heights[idx00]
			var h10 := heights[idx10]
			var h01 := heights[idx01]
			var h11 := heights[idx11]

			var v00 := Vector3(x0, h00, z0)
			var v10 := Vector3(x1, h10, z0)
			var v01 := Vector3(x0, h01, z1)
			var v11 := Vector3(x1, h11, z1)

			var c00 := colors[idx00]
			var c10 := colors[idx10]
			var c01 := colors[idx01]
			var c11 := colors[idx11]

			st.set_color(c00); st.set_normal(normals[idx00]); st.add_vertex(v00)
			st.set_color(c10); st.set_normal(normals[idx10]); st.add_vertex(v10)
			st.set_color(c01); st.set_normal(normals[idx01]); st.add_vertex(v01)

			st.set_color(c10); st.set_normal(normals[idx10]); st.add_vertex(v10)
			st.set_color(c11); st.set_normal(normals[idx11]); st.add_vertex(v11)
			st.set_color(c01); st.set_normal(normals[idx01]); st.add_vertex(v01)

	var mesh := st.commit()

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = mesh
	mesh_instance.material_override = _shared_material
	chunk.add_child(mesh_instance)

	var col_shape := CollisionShape3D.new()
	var hmap := HeightMapShape3D.new()
	var map_size := mesh_resolution + 1
	hmap.map_width = map_size
	hmap.map_depth = map_size
	hmap.map_data = heights
	col_shape.shape = hmap
	col_shape.position = Vector3(CHUNK_SIZE * 0.5, 0, CHUNK_SIZE * 0.5)
	col_shape.scale = Vector3(step, 1.0, step)
	chunk.add_child(col_shape)

	add_child(chunk)
	_active_chunks[coord] = chunk
