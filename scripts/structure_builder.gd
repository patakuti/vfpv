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

# A tunnel mouth across a road that runs along Z: portal at z, going on in
# direction dir under a concrete roof `cover` meters long. The inside ends in
# a black wall after a few meters. Returns the z behind that wall.
static func tunnel(b: RefCounted, root: StaticBody3D, z: float, dir: float, road: float, half: float, height: float, cover: float, concrete: Material) -> float:
	const WALL := 1.4
	const DEPTH := 16.0
	const FOOT := 14.0
	var dark := StandardMaterial3D.new()
	dark.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dark.albedo_color = Color(0.006, 0.006, 0.007)
	dark.disable_fog = true
	var mid := z + dir * cover * 0.5
	var top := road + height
	for side in [-1.0, 1.0]:
		b.box(concrete, Vector3(side * (half + WALL * 0.5), (top + road - FOOT) * 0.5, mid), Vector3(WALL, top - road + FOOT, cover))
		# Wing walls holding back the slope
		for k in range(4):
			var h: float = (height + 1.6) * (1.0 - k * 0.22)
			b.box(concrete, Vector3(side * (half + WALL + 1.6 + k * 3.2), road + h * 0.5 - FOOT * 0.5, z + dir * 0.8), Vector3(3.2, h + FOOT, 1.6))
		# Lamps along the walls
		for k in range(3):
			b.box(dark, Vector3(side * (half - 0.05), top - 1.6, z + dir * (3.0 + k * 4.5)), Vector3(0.2, 0.3, 1.8))
	b.box(concrete, Vector3(0, top + 0.6, mid), Vector3(half * 2.0 + WALL * 2.0, 1.2, cover))
	b.box(concrete, Vector3(0, top + 0.9, z + dir * 0.6), Vector3(half * 2.0 + WALL * 2.0 + 0.8, 2.4, 1.6))
	b.box(dark, Vector3(0, road + height * 0.5, z + dir * DEPTH), Vector3(half * 2.0, height, 0.3))
	# The rest of the lining darkens toward the back in steps.
	for k in range(4):
		var shade := StandardMaterial3D.new()
		shade.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		shade.albedo_color = Color(0.0, 0.0, 0.0, 0.30 + k * 0.12)
		shade.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		var at: float = z + dir * (3.0 + k * 3.2)
		b.quad(shade, Vector3(-half, road, at), Vector3(half, road, at), Vector3(half, top, at), Vector3(-half, top, at), Vector3(0, 0, -dir))
	for shape in [
			[Vector3(-half - WALL * 0.5, (top + road - FOOT) * 0.5, mid), Vector3(WALL, top - road + FOOT, cover)],
			[Vector3(half + WALL * 0.5, (top + road - FOOT) * 0.5, mid), Vector3(WALL, top - road + FOOT, cover)],
			[Vector3(0, top + 1.0, mid), Vector3(half * 2.0 + WALL * 2.0, 2.0, cover)],
			[Vector3(0, road + height * 0.5, z + dir * (DEPTH + 1.0)), Vector3(half * 2.0, height, 2.0)]]:
		var box := BoxShape3D.new()
		box.size = shape[1]
		var col := CollisionShape3D.new()
		col.shape = box
		col.position = shape[0]
		root.add_child(col)
	return z + dir * (DEPTH + 8.0)

func commit(parent: Node3D) -> void:
	for mat in _tools:
		var st: SurfaceTool = _tools[mat]
		st.index()
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = mat
		parent.add_child(mi)
	_tools.clear()
