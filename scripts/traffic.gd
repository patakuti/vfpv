extends RefCounted

# Cars driving endlessly along straight lanes, animated entirely in
# shaders/car.gdshader. Visual only: no collision.

const COLORS: Array[Color] = [Color(0.55, 0.55, 0.54), Color(0.03, 0.03, 0.035), Color(0.20, 0.21, 0.22),
	Color(0.30, 0.025, 0.02), Color(0.03, 0.07, 0.20), Color(0.62, 0.61, 0.57), Color(0.12, 0.13, 0.13), Color(0.45, 0.33, 0.06)]
const FLOATS: int = 20

static var _meshes: Dictionary = {}
static var _material: ShaderMaterial

static func material() -> ShaderMaterial:
	if not _material:
		_material = ShaderMaterial.new()
		_material.shader = preload("res://shaders/car.gdshader")
	return _material

# lanes: [start: Vector3, end: Vector3, speed m/s, mean spacing m]
# endless: the next chunk continues the lane, so cars keep their size at its ends
static func buffers(lanes: Array, rng: RandomNumberGenerator, bus_share: float = 0.08, endless: bool = false) -> Dictionary:
	var out: Dictionary = {}
	for lane in lanes:
		var a: Vector3 = lane[0]
		var b: Vector3 = lane[1]
		var length := a.distance_to(b)
		var z := (b - a) / length
		var x := Vector3.UP.cross(z).normalized()
		var y := z.cross(x)
		var count := maxi(int(length / lane[3]), 1)
		for i in range(count):
			var kind := "bus" if rng.randf() < bus_share else "car"
			var c: Color = COLORS[rng.randi() % COLORS.size()] if kind == "car" else Color(0.36, 0.022, 0.02)
			if not out.has(kind):
				out[kind] = PackedFloat32Array()
			out[kind].append_array(PackedFloat32Array([
				x.x, y.x, z.x, a.x, x.y, y.y, z.y, a.y, x.z, y.z, z.z, a.z,
				c.r, c.g, c.b, 1.0,
				(i + rng.randf_range(0.0, 0.65)) / count, length, lane[2], 2.0 if endless else 0.0]))
	return out

static func instantiate(parent: Node3D, data: Dictionary, bounds: AABB, mat: Material = null) -> void:
	for kind in data:
		var buf: PackedFloat32Array = data[kind]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = _mesh(kind)
		mm.instance_count = buf.size() / FLOATS
		mm.buffer = buf
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.material_override = mat if mat else material()
		mi.custom_aabb = bounds
		parent.add_child(mi)

# A material of its own for cars on a road that rises and falls: heights[i] =
# road height at origin + dir * step * i (world xz, 64 values).
static func profiled_material(heights: PackedFloat32Array, origin: Vector2, dir: Vector2, step: float) -> ShaderMaterial:
	var m := material().duplicate() as ShaderMaterial
	m.set_shader_parameter("profile", heights)
	m.set_shader_parameter("profile_origin", origin)
	m.set_shader_parameter("profile_dir", dir)
	m.set_shader_parameter("profile_step", step)
	return m

# Call once on the main thread before using workers for buffers().
static func warm_up() -> void:
	_mesh("car")
	_mesh("bus")
	material()

static func _mesh(kind: String) -> Mesh:
	if _meshes.has(kind):
		return _meshes[kind]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if kind == "car":
		_frustum(st, 0, Vector3(0, 0.24, 0), Vector2(1.70, 4.22), Vector2(1.82, 4.40), 0.30)
		_frustum(st, 0, Vector3(0, 0.54, 0), Vector2(1.82, 4.40), Vector2(1.72, 4.10), 0.24)
		_frustum(st, 0, Vector3(0, 0.78, -0.05), Vector2(1.70, 4.00), Vector2(1.58, 3.20), 0.12)
		_frustum(st, 1, Vector3(0, 0.88, -0.28), Vector2(1.60, 2.80), Vector2(1.24, 1.55), 0.50)
		_frustum(st, 0, Vector3(0, 1.375, -0.28), Vector2(1.28, 1.62), Vector2(1.10, 1.35), 0.07)
		for x in [-1.0, 1.0]:
			_frustum(st, 3, Vector3(x * 0.62, 0.58, 2.13), Vector2(0.38, 0.06), Vector2(0.38, 0.06), 0.16)
			_frustum(st, 4, Vector3(x * 0.62, 0.62, -2.13), Vector2(0.40, 0.06), Vector2(0.40, 0.06), 0.14)
			for z in [-1.32, 1.32]:
				_frustum(st, 2, Vector3(x * 0.80, 0.0, z), Vector2(0.24, 0.66), Vector2(0.24, 0.50), 0.62)
	else:
		_frustum(st, 0, Vector3(0, 0.35, 0), Vector2(2.5, 11.0), Vector2(2.5, 11.0), 0.95)
		_frustum(st, 1, Vector3(0, 1.30, 0), Vector2(2.46, 10.9), Vector2(2.46, 10.9), 0.85)
		_frustum(st, 0, Vector3(0, 2.15, 0), Vector2(2.5, 11.0), Vector2(2.5, 11.0), 0.55)
		_frustum(st, 1, Vector3(0, 2.70, 0), Vector2(2.46, 10.9), Vector2(2.46, 10.9), 0.80)
		_frustum(st, 0, Vector3(0, 3.50, 0), Vector2(2.5, 11.0), Vector2(2.3, 10.7), 0.45)
		for x in [-1.0, 1.0]:
			for z in [-3.4, 3.6]:
				_frustum(st, 2, Vector3(x * 1.10, 0.0, z), Vector2(0.3, 1.0), Vector2(0.3, 0.8), 0.95)
	st.index()
	st.generate_normals()
	_meshes[kind] = st.commit()
	return _meshes[kind]

# base center, bottom size (x, z), top size, height; +Z is forward
static func _frustum(st: SurfaceTool, part: int, at: Vector3, lower: Vector2, upper: Vector2, h: float) -> void:
	var p := []
	for s in [lower, upper]:
		var y := at.y + (0.0 if p.is_empty() else h)
		for c in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			p.append(Vector3(at.x + c.x * s.x * 0.5, y, at.z + c.y * s.y * 0.5))
	st.set_smooth_group(-1)
	st.set_uv(Vector2(part, 0))
	# Clockwise seen from outside
	for f in [[0, 4, 5, 1], [1, 5, 6, 2], [2, 6, 7, 3], [3, 7, 4, 0], [4, 7, 6, 5]]:
		for k in [0, 2, 1, 0, 3, 2]:
			st.add_vertex(p[f[k]])
