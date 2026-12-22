extends Node3D

# Realistic rendering for a real-world mountain stage (currently Mt. Fuji).
# real_terrain_manager.gd owns downloading and stage flow; this node turns
# two DEM grids into scenery:
#   inner: the 768x768 px zoom-14 patch (~8 m/px, ~6 km) that is flown over
#   outer: an optional 768x768 px zoom-11 patch (~62 m/px, ~48 km) around it
# World XZ is the inner patch's local space (origin = its NW corner), as for
# every real-world stage. Each inner tile maps to a whole number of outer
# pixels, so the outer mesh gets an exact square hole for the inner one.

const Tex = preload("res://scripts/procedural_textures.gd")

const SIZE: int = 768            # samples per side of both grids
const BLOCK_CELLS: int = 64      # mesh cells per culling block
const HEIGHT_TEX_SCALE: float = 4096.0
const CLOUD_ALTITUDE: float = 1480.0

# inner/outer = DEM pixels per mesh cell; outer must divide 32 (see above)
const PRESETS: Dictionary = {
	"low": {"inner": 6, "outer": 8, "clouds": 1},
	"mid": {"inner": 3, "outer": 4, "clouds": 3},
	"high": {"inner": 2, "outer": 2, "clouds": 5},
}

# Average upper edge of closed forest; tree_line_at() varies it by aspect.
const TREE_LINE: float = 2500.0
const PLANT_DENSITY: float = 1.45  # read by scatter_field.gd; closed forest
const EDGE_RANGE: float = 800.0  # meters covered by the baked forest-edge channel

var _inner: Dictionary
var _outer: Dictionary
var _step: int = 3
var _grid: PackedFloat32Array  # inner heights as meshed
var _grid_size: int
var _cell: float
var _maps: Dictionary = {}     # "inner"/"outer" -> baked DEM ImageTexture
var _height_tex: ImageTexture
var _forest: FastNoiseLite
var _tongues: FastNoiseLite
var _summit: Vector2
var _inner_mat: ShaderMaterial
var _outer_mat: ShaderMaterial
var _cloud_mats: Array[ShaderMaterial] = []

func _init() -> void:
	_forest = FastNoiseLite.new()
	_forest.seed = 35
	_forest.frequency = 0.0035
	_forest.fractal_octaves = 3
	_tongues = FastNoiseLite.new()
	_tongues.seed = 8
	_tongues.frequency = 0.05
	_tongues.fractal_octaves = 4

# inner/outer: {heights: PackedFloat32Array, resolution_m: float}; outer also
# has offset_px: Vector2i, the inner patch's corner in outer pixels. An empty
# outer dictionary means the wide-area download failed.
# Slow (bakes shading maps); runs the bakes on worker threads.
func prepare(inner: Dictionary, outer: Dictionary) -> void:
	_inner = inner
	_outer = outer
	_find_summit()
	var results: Dictionary = {}
	var jobs := {"inner": inner}
	if not outer.is_empty():
		jobs["outer"] = outer
	var ids: Array[int] = []
	for job in jobs:
		results[job] = null  # keys exist up front; workers only assign values
	for job in jobs:
		var d: Dictionary = jobs[job]
		ids.append(WorkerThreadPool.add_task(func() -> void: results[job] = _bake_dem(d["heights"], d["resolution_m"], job == "outer")))
	for id in ids:
		while not WorkerThreadPool.is_task_completed(id):
			await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(id)
	for job in jobs:
		var img: Image = results[job]
		img.generate_mipmaps()
		_maps[job] = ImageTexture.create_from_image(img)
	if not outer.is_empty():
		_height_tex = ImageTexture.create_from_image(_height_image(outer["heights"]))

func _find_summit() -> void:
	var h: PackedFloat32Array = _inner["heights"]
	var best := 0
	for i in range(h.size()):
		if h[i] > h[best]:
			best = i
	_summit = Vector2(best % SIZE, best / SIZE) * float(_inner["resolution_m"])

# Forest climbs highest on the north and west flanks and stays low on the
# southeast, still recovering from the 1707 Hoei eruption. Azimuth-only noise
# adds tongues that follow the fall line, as ribs and gullies do.
func tree_line_at(x: float, z: float) -> float:
	var d := (Vector2(x, z) - _summit).normalized()
	var aspect := d.dot(Vector2(-0.7071, -0.7071))
	return TREE_LINE + aspect * 150.0 + _tongues.get_noise_2d(d.x * 100.0, d.y * 100.0) * 260.0 + _forest.get_noise_2d(x, z) * 70.0

func _bake_dem(h: PackedFloat32Array, res: float, find_lakes: bool) -> Image:
	var data := PackedByteArray()
	data.resize(SIZE * SIZE * 4)
	const R := 5  # relief is measured against neighbors this far away
	for z in range(SIZE):
		var zm := maxi(z - 1, 0) * SIZE
		var zp := mini(z + 1, SIZE - 1) * SIZE
		var zmr := maxi(z - R, 0) * SIZE
		var zpr := mini(z + R, SIZE - 1) * SIZE
		var row := z * SIZE
		for x in range(SIZE):
			var c := h[row + x]
			var l := h[row + maxi(x - 1, 0)]
			var r := h[row + mini(x + 1, SIZE - 1)]
			var u := h[zm + x]
			var d := h[zp + x]
			var n := Vector3(l - r, 2.0 * res, u - d).normalized()
			var avg := (h[row + maxi(x - R, 0)] + h[row + mini(x + R, SIZE - 1)] + h[zmr + x] + h[zpr + x]) * 0.25
			var i := (row + x) * 4
			data[i] = int((n.x * 0.5 + 0.5) * 255.0)
			data[i + 1] = int((n.z * 0.5 + 0.5) * 255.0)
			data[i + 2] = clampi(int(((c - avg) / (res * R * 0.35) * 0.5 + 0.5) * 255.0), 0, 255)
			# The DEM stores lakes at one exact surface height (and sea as 0);
			# real ground is never level to the centimeter over 5 samples.
			if find_lakes:
				data[i + 3] = 255 if c == l and c == r and c == u and c == d else 0
			else:
				# 0.5 = exactly at the tree line, above that = below it
				data[i + 3] = clampi(int(((tree_line_at(x * res, z * res) - c) / EDGE_RANGE + 0.5) * 255.0), 0, 255)
	return Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGBA8, data)

static func _height_image(h: PackedFloat32Array) -> Image:
	var data := PackedByteArray()
	const S := SIZE / 3
	data.resize(S * S)
	for z in range(S):
		for x in range(S):
			data[z * S + x] = clampi(int(h[z * 3 * SIZE + x * 3] / HEIGHT_TEX_SCALE * 255.0), 0, 255)
	return Image.create_from_data(S, S, false, Image.FORMAT_L8, data)

func _outer_origin() -> Vector2:
	return -Vector2(_outer["offset_px"]) * float(_outer["resolution_m"])

func _ground_material(job: String, origin: Vector2, extent: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/mountain_ground.gdshader")
	m.set_shader_parameter("noise_tex", Tex.noise())
	m.set_shader_parameter("detail_normal_tex", Tex.normal_map())
	m.set_shader_parameter("dem_tex", _maps[job])
	m.set_shader_parameter("dem_origin", origin)
	m.set_shader_parameter("dem_extent", extent)
	m.set_shader_parameter("tree_line", TREE_LINE)
	m.set_shader_parameter("edge_range", EDGE_RANGE if job == "inner" else 0.0)
	return m

func set_detail(level: String) -> void:
	for m in [_inner_mat, _outer_mat]:
		if m:
			m.set_shader_parameter("detail_level", ["low", "mid", "high"].find(level))

func set_sun(dir: Vector3) -> void:
	for m in _cloud_mats:
		m.set_shader_parameter("sun_xz", Vector2(dir.x, dir.z).normalized())

# Builds meshes and collision under `body`. Returns the peak height.
func build(level: String, body: StaticBody3D) -> float:
	var preset: Dictionary = PRESETS[level]
	_step = preset["inner"]
	var res: float = _inner["resolution_m"]
	_cell = res * _step
	_grid_size = SIZE / _step + 1
	var src: PackedFloat32Array = _inner["heights"]
	_grid = PackedFloat32Array()
	_grid.resize(_grid_size * _grid_size)
	var peak := 0.0
	for z in range(_grid_size):
		for x in range(_grid_size):
			var h := src[mini(z * _step, SIZE - 1) * SIZE + mini(x * _step, SIZE - 1)]
			_grid[z * _grid_size + x] = h
			peak = maxf(peak, h)
	var extent := SIZE * res
	_inner_mat = _ground_material("inner", Vector2.ZERO, extent)
	_add_blocks(_grid, _grid_size, _cell, Vector2.ZERO, Rect2i(), true, _inner_mat)
	_add_collision(body, _grid, _grid_size, _cell, Vector2.ZERO)

	_cloud_mats.clear()
	_outer_mat = null
	if not _outer.is_empty():
		_build_outer(preset, body)
		_build_clouds(preset["clouds"])
	set_detail(level)
	return peak

func _build_outer(preset: Dictionary, body: StaticBody3D) -> void:
	var step: int = preset["outer"]
	var res: float = _outer["resolution_m"]
	var cell := res * step
	var n := SIZE / step + 1
	var src: PackedFloat32Array = _outer["heights"]
	var offset: Vector2i = _outer["offset_px"]
	var hole := Rect2i(offset / step, Vector2i.ONE * (SIZE / 8 / step))
	var grid := PackedFloat32Array()
	grid.resize(n * n)
	var solid := PackedFloat32Array()
	solid.resize(n * n)
	for z in range(n):
		for x in range(n):
			var h := src[mini(z * step, SIZE - 1) * SIZE + mini(x * step, SIZE - 1)]
			var i := z * n + x
			solid[i] = h
			if x >= hole.position.x and x <= hole.end.x and z >= hole.position.y and z <= hole.end.y:
				# On the rim, take the inner patch's own heights to meet it.
				h = height_on_inner((x - hole.position.x) * cell, (z - hole.position.y) * cell)
				solid[i] = h
				if x > hole.position.x and x < hole.end.x and z > hole.position.y and z < hole.end.y:
					solid[i] = h - 400.0  # keep clear of the inner collision
			grid[i] = h
	_outer_mat = _ground_material("outer", _outer_origin(), SIZE * res)
	_outer_mat.set_shader_parameter("tree_distance", 0.0)
	_add_blocks(grid, n, cell, _outer_origin(), hole, false, _outer_mat)
	_add_collision(body, solid, n, cell, _outer_origin())

func _add_collision(body: StaticBody3D, heights: PackedFloat32Array, n: int, cell: float, origin: Vector2) -> void:
	var hmap := HeightMapShape3D.new()
	hmap.map_width = n
	hmap.map_depth = n
	hmap.map_data = heights
	var col := CollisionShape3D.new()
	col.shape = hmap
	var half := (n - 1) * cell * 0.5
	col.position = Vector3(origin.x + half, 0.0, origin.y + half)
	col.scale = Vector3(cell, 1.0, cell)
	body.add_child(col)

func _add_blocks(grid: PackedFloat32Array, n: int, cell: float, origin: Vector2, hole: Rect2i, skirt: bool, mat: Material) -> void:
	var cells := n - 1
	for bz in range(0, cells, BLOCK_CELLS):
		for bx in range(0, cells, BLOCK_CELLS):
			var w := mini(BLOCK_CELLS, cells - bx)
			var d := mini(BLOCK_CELLS, cells - bz)
			var verts := PackedVector3Array()
			var normals := PackedVector3Array()
			var idx := PackedInt32Array()
			for z in range(bz, bz + d + 1):
				for x in range(bx, bx + w + 1):
					var i := z * n + x
					verts.append(Vector3((x - bx) * cell, grid[i], (z - bz) * cell))
					# The shader lights from the baked map; these only steer
					# shadow bias.
					normals.append(Vector3(grid[z * n + maxi(x - 1, 0)] - grid[z * n + mini(x + 1, n - 1)], 2.0 * cell,
						grid[maxi(z - 1, 0) * n + x] - grid[mini(z + 1, n - 1) * n + x]).normalized())
			for z in range(d):
				for x in range(w):
					if hole.has_point(Vector2i(bx + x, bz + z)):
						continue
					var a := z * (w + 1) + x
					idx.append_array([a, a + 1, a + w + 1, a + 1, a + w + 2, a + w + 1])
			if skirt:
				var edges: Array = []
				if bz == 0: edges.append([0, 1, w])
				if bz + d == cells: edges.append([d * (w + 1), 1, w])
				if bx == 0: edges.append([0, w + 1, d])
				if bx + w == cells: edges.append([w, w + 1, d])
				for e in edges:
					for i in range(e[2] + 1):
						var v: int = e[0] + i * e[1]
						verts.append(verts[v] - Vector3(0, 80, 0))
						normals.append(normals[v])
						if i > 0:
							var q := verts.size() - 1
							var p: int = v - e[1]
							idx.append_array([p, v, q, p, q, q - 1, p, q, v, p, q - 1, q])
			if hole.has_area():
				_append_hole_skirt(verts, normals, idx, hole, bx, bz, w, d)
			if idx.is_empty():
				continue
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = verts
			arrays[Mesh.ARRAY_NORMAL] = normals
			arrays[Mesh.ARRAY_INDEX] = idx
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.material_override = mat
			mi.position = Vector3(origin.x + bx * cell, 0.0, origin.y + bz * cell)
			add_child(mi)

# The outer mesh needs a skirt around the hole too: where it stands higher
# than the inner patch's finer edge, one would see underneath it.
static func _append_hole_skirt(verts: PackedVector3Array, normals: PackedVector3Array, idx: PackedInt32Array, hole: Rect2i, bx: int, bz: int, w: int, d: int) -> void:
	var block := Rect2i(bx, bz, w, d)
	for i in range(hole.size.x):
		for seg in [
			[hole.position + Vector2i(i, 0), Vector2i(1, 0), Vector2i(0, -1)],
			[Vector2i(hole.position.x + i, hole.end.y), Vector2i(1, 0), Vector2i(0, 0)],
			[hole.position + Vector2i(0, i), Vector2i(0, 1), Vector2i(-1, 0)],
			[Vector2i(hole.end.x, hole.position.y + i), Vector2i(0, 1), Vector2i(0, 0)],
		]:
			# seg[2] leads to the outer cell bordering this edge
			if not block.has_point(seg[0] + seg[2]):
				continue
			var a: Vector2i = seg[0] - block.position
			var b: Vector2i = a + seg[1]
			var ia := a.y * (w + 1) + a.x
			var ib := b.y * (w + 1) + b.x
			var q := verts.size()
			verts.append(verts[ia] - Vector3(0, 80, 0))
			verts.append(verts[ib] - Vector3(0, 80, 0))
			normals.append(normals[ia])
			normals.append(normals[ib])
			idx.append_array([ia, ib, q, ib, q + 1, q, ia, q, ib, ib, q, q + 1])

func _build_clouds(layers: int) -> void:
	var extent: float = SIZE * float(_outer["resolution_m"])
	var plane := PlaneMesh.new()
	plane.size = Vector2(extent, extent)
	plane.subdivide_width = 160
	plane.subdivide_depth = 160
	for i in range(layers):
		var m := ShaderMaterial.new()
		m.shader = preload("res://shaders/cloud_sea.gdshader")
		m.set_shader_parameter("noise_tex", Tex.noise())
		m.set_shader_parameter("height_tex", _height_tex)
		m.set_shader_parameter("height_origin", _outer_origin())
		m.set_shader_parameter("height_extent", extent)
		m.set_shader_parameter("height_scale", HEIGHT_TEX_SCALE)
		m.set_shader_parameter("layer", i / float(maxi(layers - 1, 1)))
		m.render_priority = i  # the player is normally above: bottom first
		_cloud_mats.append(m)
		var mi := MeshInstance3D.new()
		mi.mesh = plane
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 500.0
		mi.position = Vector3(_outer_origin().x + extent * 0.5, CLOUD_ALTITUDE, _outer_origin().y + extent * 0.5)
		add_child(mi)

# --- Height queries (thread-safe after build()) ---

func height_on_inner(x: float, z: float) -> float:
	return _grid_height(_grid, _grid_size, x / _cell, z / _cell)

# Height on the rendered triangle, so plants sit on the visible surface.
static func _grid_height(grid: PackedFloat32Array, n: int, gx: float, gz: float) -> float:
	var ix := clampi(int(gx), 0, n - 2)
	var iz := clampi(int(gz), 0, n - 2)
	var fx := clampf(gx - ix, 0.0, 1.0)
	var fz := clampf(gz - iz, 0.0, 1.0)
	var a := iz * n + ix
	if fx + fz <= 1.0:
		return grid[a] + (grid[a + 1] - grid[a]) * fx + (grid[a + n] - grid[a]) * fz
	return grid[a + n + 1] + (grid[a + n] - grid[a + n + 1]) * (1.0 - fx) + (grid[a + 1] - grid[a + n + 1]) * (1.0 - fz)

# --- scatter_field.gd provider (inner patch only) ---

func scatter_density(x: float, z: float) -> Vector4:
	var extent := _cell * (_grid_size - 1)
	if x < 0.0 or z < 0.0 or x >= extent or z >= extent:
		return Vector4.ZERO
	var h := height_on_inner(x, z)
	var below := tree_line_at(x, z) - h  # meters below the tree line
	var f := _forest.get_noise_2d(x * 2.3, z * 2.3)
	var plants := 0.95 * smoothstep(-15.0, 45.0, below)                       # closed forest
	plants = maxf(plants, 0.50 * smoothstep(-170.0, -10.0, below + f * 90.0))  # dwarf larch, alder
	# Pioneer herbs: clumps on open scoria, gone by ~3000 m
	plants = maxf(plants, 0.55 * smoothstep(0.08, 0.35, f) * smoothstep(3050.0, 2800.0, h))
	var rocks := 0.03 + 0.14 * smoothstep(0.0, 0.5, f) * smoothstep(20.0, -150.0, below)
	return Vector4(plants, 0.0, rocks, 0.30 * smoothstep(-160.0, -20.0, below) * smoothstep(60.0, 0.0, below))

# Zones from the subalpine forest up to bare scoria; sources in 02_design.md.
func scatter_plant(x: float, z: float, h: float, _density: float, rnd: Vector3) -> Array:
	var below := tree_line_at(x, z) - h
	var spread := lerpf(0.85, 1.15, rnd.z)
	if below < -60.0 - rnd.x * 110.0:
		var clump := lerpf(0.5, 1.5, rnd.y)
		return ["herb", clump * 0.9, clump * spread, Color(0.26, 0.16, 0.06).lerp(Color(0.30, 0.095, 0.05), rnd.z)]
	if below < 10.0:
		if rnd.x < 0.45:
			var bush := lerpf(0.9, 2.4, rnd.y)
			return ["shrub", bush, bush * 1.3 * spread, Color(0.16, 0.15, 0.055).lerp(Color(0.27, 0.19, 0.06), rnd.z)]
		var low := lerpf(1.0, 3.0, rnd.y)
		return ["krummholz", low, low * 1.1 * spread, _larch_color(rnd.z)]
	# Trees shorten toward the line; larch gives way to fir below it.
	var tall := lerpf(4.0, 17.0, smoothstep(0.0, 260.0, below)) * lerpf(0.65, 1.15, rnd.y)
	var larch := lerpf(0.88, 0.07, smoothstep(30.0, 210.0, below + _forest.get_noise_2d(z, x) * 160.0))
	if rnd.x < larch:
		return ["larch", tall, tall * spread, _larch_color(rnd.z)]
	if rnd.x > 0.965:
		return ["birch", tall * 0.75, tall * 0.8 * spread, Color(0.36, 0.29, 0.09).lerp(Color(0.42, 0.27, 0.07), rnd.z)]
	return ["fir", tall, tall * spread * 1.2, Color(0.058, 0.100, 0.045).lerp(Color(0.115, 0.160, 0.070), rnd.z)]

func _larch_color(tone: float) -> Color:
	return Color(0.36, 0.25, 0.07).lerp(Color(0.47, 0.29, 0.055), tone)

func scatter_ground(x: float, z: float) -> Vector4:
	var h := height_on_inner(x, z)
	var n := Vector3(h - height_on_inner(x + 6.0, z), 6.0, h - height_on_inner(x, z + 6.0)).normalized()
	return Vector4(n.x, n.y, n.z, h)

func scatter_tint(_x: float, _z: float) -> Color:
	return Color(0.27, 0.215, 0.10)

func scatter_rock_color(_x: float, _z: float) -> Color:
	return Color(0.20, 0.165, 0.15)
