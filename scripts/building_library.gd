extends RefCounted

# Unit meshes, the shared material and a buffer writer for buildings drawn as
# MultiMeshes (City stage and the towns of the real-world stages).

const Tex = preload("res://scripts/procedural_textures.gd")

enum Style { PLASTER, BRICK, CONCRETE, GLASS, TILE_ROOF, PLAIN, PIERS }

const FLOATS: int = 20  # per instance: 3x4 transform, color, custom data

static var _cache: Dictionary = {}

# "box": 1 x 1 x 1, base at y = 0
# "gable": ridge along X; "hip": ridge along X, sloped at the ends as well
# "drum": upright cylinder, diameter 1; "cone": the same, tapering to a point
static func mesh(kind: String) -> Mesh:
	if not _cache.has(kind):
		match kind:
			"box":
				_cache[kind] = _polyhedron([
					[Vector3(-0.5, 0, 0.5), Vector3(0.5, 0, 0.5), Vector3(0.5, 1, 0.5), Vector3(-0.5, 1, 0.5)],
					[Vector3(0.5, 0, -0.5), Vector3(-0.5, 0, -0.5), Vector3(-0.5, 1, -0.5), Vector3(0.5, 1, -0.5)],
					[Vector3(0.5, 0, 0.5), Vector3(0.5, 0, -0.5), Vector3(0.5, 1, -0.5), Vector3(0.5, 1, 0.5)],
					[Vector3(-0.5, 0, -0.5), Vector3(-0.5, 0, 0.5), Vector3(-0.5, 1, 0.5), Vector3(-0.5, 1, -0.5)],
					[Vector3(-0.5, 1, 0.5), Vector3(0.5, 1, 0.5), Vector3(0.5, 1, -0.5), Vector3(-0.5, 1, -0.5)],
					# Seen from below on skybridges, gates and awnings
					[Vector3(-0.5, 0, -0.5), Vector3(0.5, 0, -0.5), Vector3(0.5, 0, 0.5), Vector3(-0.5, 0, 0.5)]])
			"gable": _cache[kind] = _roof(0.5)
			"hip": _cache[kind] = _roof(0.22)
			"drum": _cache[kind] = _drum(0.5)
			"cone": _cache[kind] = _drum(0.03)
	return _cache[kind]

# r: half length of the ridge
static func _roof(r: float) -> Mesh:
	var a := Vector3(-r, 1, 0)
	var b := Vector3(r, 1, 0)
	return _polyhedron([
		[Vector3(-0.5, 0, 0.5), Vector3(0.5, 0, 0.5), b, a],
		[Vector3(0.5, 0, -0.5), Vector3(-0.5, 0, -0.5), a, b],
		[Vector3(0.5, 0, 0.5), Vector3(0.5, 0, -0.5), b],
		[Vector3(-0.5, 0, -0.5), Vector3(-0.5, 0, 0.5), a]])

static func _drum(top: float) -> Mesh:
	const N := 12
	var faces := []
	var lid := []
	var base := []
	for i in range(N):
		var a := TAU * i / N
		var b := TAU * (i + 1) / N
		var pa := Vector3(cos(a), 0, -sin(a))
		var pb := Vector3(cos(b), 0, -sin(b))
		faces.append([pa * 0.5, pb * 0.5, pb * top + Vector3.UP, pa * top + Vector3.UP])
		lid.append(pa * top + Vector3.UP)
		base.push_front(pa * 0.5)
	faces.append(lid)
	faces.append(base)
	return _polyhedron(faces)

# Faces are given counterclockwise seen from outside.
static func _polyhedron(faces: Array) -> Mesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var idx := PackedInt32Array()
	for f in faces:
		var normal: Vector3 = (f[1] - f[0]).cross(f[2] - f[0]).normalized()
		var s := v.size()
		for p in f:
			v.append(p)
			n.append(normal)
		for i in range(1, f.size() - 1):
			idx.append_array([s, s + i + 1, s + i])  # Godot's front faces are clockwise
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_NORMAL] = n
	a[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m

static func material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/building.gdshader")
	m.set_shader_parameter("noise_tex", Tex.noise())
	return m

# out: mesh kind -> PackedFloat32Array. base = center of the bottom face.
static func push(out: Dictionary, kind: String, base: Vector3, size: Vector3, yaw: float, color: Color, style: int, rnd: float, floor_h: float = 3.0, shops: bool = false) -> void:
	if not out.has(kind):
		out[kind] = PackedFloat32Array()
	var c := cos(yaw)
	var s := sin(yaw)
	out[kind].append_array(PackedFloat32Array([
		c * size.x, 0.0, s * size.z, base.x,
		0.0, size.y, 0.0, base.y,
		-s * size.x, 0.0, c * size.z, base.z,
		color.r, color.g, color.b, 1.0,
		style, rnd, floor_h, 1.0 if shops else 0.0]))

static func instantiate(parent: Node3D, buffers: Dictionary, mat: Material) -> void:
	for kind in buffers:
		var buf: PackedFloat32Array = buffers[kind]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = mesh(kind)
		mm.instance_count = buf.size() / FLOATS
		mm.buffer = buf
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.material_override = mat
		parent.add_child(mi)
