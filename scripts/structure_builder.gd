extends RefCounted

# Builds landmark geometry as few merged meshes, one surface per material.
# Works in the parent's local space (y up).

const Tex = preload("res://scripts/procedural_textures.gd")

enum Kind { TIMBER, STEEL, STONE, ROOFING, ASPHALT, PAINT, CONCRETE }

var _tools: Dictionary = {}  # Material -> SurfaceTool

static func material(kind: Kind, color: Color, options: Dictionary = {}) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/structure.gdshader")
	m.set_shader_parameter("noise_tex", Tex.noise())
	m.set_shader_parameter("detail_normal_tex", Tex.normal_map())
	m.set_shader_parameter("kind", kind)
	m.set_shader_parameter("color", _linear(color))
	for key in options:
		m.set_shader_parameter(key, _linear(options[key]) if options[key] is Color else options[key])
	return m

static func _linear(c: Color) -> Vector3:
	var l := c.srgb_to_linear()
	return Vector3(l.r, l.g, l.b)

func _tool(mat: Material) -> SurfaceTool:
	if not _tools.has(mat):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_tools[mat] = st
	return _tools[mat]

# Corners in order around the face; either winding, `outward` picks the side.
func quad(mat: Material, a: Vector3, b: Vector3, c: Vector3, d: Vector3, outward: Vector3) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-12:
		n = (c - a).cross(d - a)
	if n.length_squared() < 1e-12:
		return
	n = n.normalized()
	var pts := [a, b, c, d]
	if n.dot(outward) < 0.0:
		pts = [d, c, b, a]
		n = -n
	_face(mat, pts, [n, n, n, n])

# pts counterclockwise seen from outside
func _face(mat: Material, pts: Array, normals: Array) -> void:
	var st := _tool(mat)
	for i in range(1, pts.size() - 1):
		for k in [0, i + 1, i]:
			st.set_normal(normals[k])
			st.add_vertex(pts[k])

func box(mat: Material, center: Vector3, size: Vector3, basis: Basis = Basis.IDENTITY) -> void:
	var x := basis.x * size.x * 0.5
	var y := basis.y * size.y * 0.5
	var z := basis.z * size.z * 0.5
	for f in [[x, y, z], [-x, y, z], [y, z, x], [-y, z, x], [z, x, y], [-z, x, y]]:
		quad(mat, center + f[0] - f[1] - f[2], center + f[0] + f[1] - f[2], center + f[0] + f[1] + f[2], center + f[0] - f[1] + f[2], f[0])

# A box from a to b. `up` orients its height (size.y); size.x is the width.
func beam(mat: Material, a: Vector3, b: Vector3, size: Vector2, up: Vector3 = Vector3.UP) -> void:
	var z := (b - a).normalized()
	if absf(z.dot(up)) > 0.98:
		up = Vector3.RIGHT if absf(z.x) < 0.9 else Vector3.BACK
	var x := up.cross(z).normalized()
	box(mat, (a + b) * 0.5, Vector3(size.x, size.y, a.distance_to(b)), Basis(x, z.cross(x), z))

# Rings of equal point count, joined into a tube with smooth normals.
# Points run counterclockwise when the axis points at the viewer.
func loft(mat: Material, rings: Array, caps: bool = true) -> void:
	var n: int = rings[0].size()
	var centers: Array[Vector3] = []
	for ring in rings:
		var c := Vector3.ZERO
		for p in ring:
			c += p
		centers.append(c / n)
	for r in range(rings.size() - 1):
		for i in range(n):
			var j := (i + 1) % n
			var pts := [rings[r][i], rings[r][j], rings[r + 1][j], rings[r + 1][i]]
			_face(mat, pts, [(pts[0] - centers[r]).normalized(), (pts[1] - centers[r]).normalized(), (pts[2] - centers[r + 1]).normalized(), (pts[3] - centers[r + 1]).normalized()])
	if caps:
		var last := rings.size() - 1
		var axis := (centers[last] - centers[0]).normalized()
		var top: Array = rings[last].duplicate()
		var bottom: Array = rings[0].duplicate()
		bottom.reverse()
		_face(mat, top, _repeat(axis, n))
		_face(mat, bottom, _repeat(-axis, n))

static func _repeat(v: Vector3, n: int) -> Array:
	var a := []
	a.resize(n)
	a.fill(v)
	return a

static func ring(center: Vector3, axis: Vector3, radius: float, sides: int) -> Array:
	var helper := Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT
	var x := helper.cross(axis).normalized()
	var y := axis.cross(x)
	var pts := []
	for i in range(sides):
		var a := TAU * i / sides
		pts.append(center + (x * cos(a) + y * sin(a)) * radius)
	return pts

func cylinder(mat: Material, a: Vector3, b: Vector3, r0: float, r1: float = -1.0, sides: int = 12, caps: bool = true) -> void:
	var axis := (b - a).normalized()
	loft(mat, [ring(a, axis, r0, sides), ring(b, axis, r0 if r1 < 0.0 else r1, sides)], caps)

func commit(parent: Node3D) -> void:
	for mat in _tools:
		var st: SurfaceTool = _tools[mat]
		st.index()
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = mat
		parent.add_child(mi)
	_tools.clear()
