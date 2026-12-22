extends Node3D

# Life-size 5-inch FPV racing quad, built in code. Units are meters; -Z is
# forward and Y = 0 is the top of the arms. Typical real frames of this class
# are 190-232 mm motor to motor (diagonal), with 127 mm props.
#
# Parts are collected per material and merged, so the whole airframe costs
# one draw call per material.

const MOTOR: float = 0.0795        # motor offset on X and Z (225 mm diagonal)
const PROP_RADIUS: float = 0.0635
const PROP_Y: float = 0.0245
const TOP_PLATE_Y: float = 0.026

var _parts: Dictionary = {}        # material name -> SurfaceTool
var _blades: Array[MeshInstance3D] = []
var _discs: Array[MeshInstance3D] = []
var _spinning: bool = true

func _init() -> void:
	_build_frame()
	_build_electronics()
	_build_camera()
	_build_battery()
	for i in range(4):
		_build_motor(Vector3(MOTOR * (1 if i % 2 else -1), 0.0, MOTOR * (1 if i >= 2 else -1)), i)
	_build_antennas()
	_commit()

# Flying props are drawn as blurred discs, stopped ones as real blades.
func set_spinning(on: bool) -> void:
	if on == _spinning:
		return
	_spinning = on
	for d in _discs:
		d.visible = on
	for b in _blades:
		b.visible = not on

# --- Parts ---

func _build_frame() -> void:
	# Arms: tapered 5 mm carbon with a round motor pad
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var dir := Vector2(sx, sz).normalized()
			var side := Vector2(-dir.y, dir.x)
			var tip := Vector2(sx, sz) * MOTOR
			var pts := PackedVector2Array([side * -0.0085, side * 0.0085])
			pts.append(tip - dir * 0.020 + side * 0.0055)
			for k in range(13):
				var a := lerpf(-PI * 0.72, PI * 0.72, k / 12.0)
				pts.append(tip + dir * cos(a) * 0.0150 - side * sin(a) * 0.0150)
			pts.append(tip - dir * 0.020 - side * 0.0055)
			_plate("carbon", pts, 0.0, 0.005)
			# LED strip near the arm root: tiny lit chips on a dark tape
			var at := dir * 0.052
			var yaw := atan2(dir.x, dir.y)
			_box("rubber", Vector3(0.0075, 0.0006, 0.030), Vector3(at.x, 0.0003, at.y), yaw)
			for k in range(4):
				var p := at + dir * (k - 1.5) * 0.0070
				_box("led_front" if sz < 0.0 else "led_rear", Vector3(0.0036, 0.0011, 0.0036), Vector3(p.x, 0.0010, p.y), yaw)
	# Body plates
	var body := _capsule_outline(0.0190, 0.030, 0.064)
	_plate("carbon", body, -0.005, 0.002)
	_plate("carbon", body, 0.002, 0.002)
	_plate("carbon", _capsule_outline(0.0175, 0.030, 0.066), TOP_PLATE_Y, 0.002)
	# Top plate details: grip pad, name, strap slots
	_box("rubber", Vector3(0.020, 0.0010, 0.046), Vector3(0, TOP_PLATE_Y + 0.0005, 0.018))
	for z in [-0.012, 0.048]:
		_box("rubber", Vector3(0.022, 0.0003, 0.0028), Vector3(0, TOP_PLATE_Y + 0.0002, z))
	var text := TextMesh.new()
	text.text = "vfpv"
	text.font_size = 24
	text.pixel_size = 0.00048
	text.depth = 0.0
	_add("white", text, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(0, TOP_PLATE_Y + 0.0004, -0.025)))
	# Standoffs with screws on both ends
	for sx in [-1.0, 1.0]:
		for z in [-0.056, -0.020, 0.022, 0.056]:
			var x: float = sx * (0.0145 if absf(z) < 0.05 else 0.0105)
			_cyl("anodized", 0.0025, 0.0025, TOP_PLATE_Y - 0.004, Vector3(x, (TOP_PLATE_Y) * 0.5, z), 12)
			_cyl("steel", 0.0027, 0.0030, 0.0014, Vector3(x, TOP_PLATE_Y + 0.0007, z), 14)
			_cyl("rubber", 0.0013, 0.0013, 0.0002, Vector3(x, TOP_PLATE_Y + 0.00151, z), 6)

func _build_electronics() -> void:
	# ESC and flight controller, seen through the open sides
	for layer in [[0.0070, "pcb"], [0.0140, "pcb"]]:
		var y: float = layer[0]
		_box(layer[1], Vector3(0.0270, 0.0014, 0.0320), Vector3(0, y, 0))
		for sx in [-1.0, 1.0]:
			for k in range(4):
				_box("steel", Vector3(0.0032, 0.0011, 0.0046), Vector3(sx * 0.0100, y + 0.0012, -0.0115 + k * 0.0077))
			_cyl("rubber", 0.0016, 0.0016, 0.007, Vector3(sx * 0.0115, y - 0.003, 0.014), 8)
			_cyl("rubber", 0.0016, 0.0016, 0.007, Vector3(sx * 0.0115, y - 0.003, -0.014), 8)
	_box("rubber", Vector3(0.0080, 0.0014, 0.0080), Vector3(0, 0.0154, 0.001))
	# Low-ESR capacitor and video transmitter at the back
	_cyl("anodized", 0.0050, 0.0050, 0.018, Vector3(0.0, 0.0105, 0.030), 14, Vector3(0, 0, PI * 0.5))
	_box("steel", Vector3(0.0230, 0.0050, 0.0200), Vector3(0, 0.0170, 0.045))
	for k in range(6):
		_box("dark_metal", Vector3(0.0220, 0.0022, 0.0010), Vector3(0, 0.0205, 0.0375 + k * 0.0030))

func _build_camera() -> void:
	# Tilted up, as on any quad that flies fast nose-down
	var t := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(28.0)), Vector3(0, 0.0150, -0.0640))
	for sx in [-1.0, 1.0]:
		_box("tpu", Vector3(0.0022, 0.0230, 0.0240), Vector3(sx * 0.0118, 0.0145, -0.0610))
		_cyl("steel", 0.0022, 0.0022, 0.0012, Vector3(sx * 0.0134, 0.0150, -0.0640), 12, Vector3(0, 0, PI * 0.5))
	_add("dark_metal", _rounded_box(Vector3(0.0195, 0.0195, 0.0170), 0.0022), t)
	var fwd := Basis(Vector3.RIGHT, PI * 0.5)
	for ring in [["dark_metal", 0.0078, 0.0080, -0.0120], ["anodized", 0.0082, 0.0014, -0.0163], ["dark_metal", 0.0074, 0.0030, -0.0180]]:
		var m := CylinderMesh.new()
		m.top_radius = ring[1]
		m.bottom_radius = ring[1]
		m.height = ring[2]
		m.radial_segments = 24
		_add(ring[0], m, t * Transform3D(fwd, Vector3(0, 0, ring[3])))
	var lens := SphereMesh.new()
	lens.radius = 0.0064
	lens.height = 0.0050
	lens.radial_segments = 20
	lens.rings = 8
	_add("glass", lens, t * Transform3D(fwd, Vector3(0, 0, -0.0192)))

func _build_battery() -> void:
	# Slung underneath, as racers do to keep the mass near the thrust line
	var c := Vector3(0, -0.0255, 0.004)
	_add("battery", _rounded_box(Vector3(0.0360, 0.0350, 0.0760), 0.0040), Transform3D(Basis(), c))
	_box("anodized", Vector3(0.0364, 0.0130, 0.0420), c + Vector3(0, 0.002, -0.004))
	_box("white", Vector3(0.0367, 0.0030, 0.0420), c + Vector3(0, -0.0065, -0.004))
	for z in [-0.018, 0.024]:
		_add("rubber", _rounded_box(Vector3(0.0385, 0.0375, 0.0130), 0.0045), Transform3D(Basis(), c + Vector3(0, 0, z)))
	# Lead and XT60 plug
	_box("connector", Vector3(0.0160, 0.0080, 0.0160), Vector3(0, -0.004, 0.0790))
	for sx in [-1.0, 1.0]:
		var mat := "wire_red" if sx > 0.0 else "rubber"
		_wire(mat, 0.0017, [Vector3(sx * 0.0040, -0.022, 0.0410), Vector3(sx * 0.0045, -0.020, 0.0560), Vector3(sx * 0.0040, -0.008, 0.0640), Vector3(sx * 0.0035, -0.004, 0.0720)])
		_wire(mat, 0.0017, [Vector3(sx * 0.0035, -0.004, 0.0860), Vector3(sx * 0.0045, 0.004, 0.0900), Vector3(sx * 0.0050, 0.010, 0.0780), Vector3(sx * 0.0050, 0.008, 0.0180)])

func _build_motor(at: Vector3, index: int) -> void:
	var out := Vector3(at.x, 0, at.z).normalized()
	_cyl("dark_metal", 0.0118, 0.0128, 0.0030, at + Vector3(0, 0.0015, 0), 28)
	# Copper windings show between the base and the bell
	for k in range(12):
		var a := TAU * k / 12.0
		_box("copper", Vector3(0.0030, 0.0048, 0.0048), at + Vector3(cos(a) * 0.0092, 0.0052, sin(a) * 0.0092), -a)
	# Bell: magnet ring, spoked cap, colored rim
	_cyl("dark_metal", 0.0138, 0.0138, 0.0090, at + Vector3(0, 0.0118, 0), 32)
	_cyl("anodized", 0.01395, 0.01395, 0.0016, at + Vector3(0, 0.0086, 0), 32)
	_cyl("dark_metal", 0.0090, 0.0136, 0.0028, at + Vector3(0, 0.0177, 0), 32)
	for k in range(6):
		var a := TAU * (k + 0.5) / 6.0
		_cyl("rubber", 0.0022, 0.0026, 0.0004, at + Vector3(cos(a) * 0.0094, 0.0186, sin(a) * 0.0094), 10)
	_cyl("steel", 0.0025, 0.0025, 0.0120, at + Vector3(0, 0.0250, 0), 12)
	_cyl("anodized", 0.0044, 0.0050, 0.0045, at + Vector3(0, 0.0292, 0), 6)
	# Three phase wires along the arm
	for k in range(3):
		var side := Vector3(-out.z, 0, out.x) * (k - 1) * 0.0022
		_wire("rubber", 0.0009, [at - out * 0.0120 + side + Vector3(0, 0.0025, 0), at - out * 0.0240 + side + Vector3(0, 0.0014, 0), out * 0.0300 + side + Vector3(0, 0.0018, 0), out * 0.0180 + side + Vector3(0, 0.0062, 0)])

	var spin := 1.0 if index in [0, 3] else -1.0
	var hub := at + Vector3(0, PROP_Y, 0)
	var disc := MeshInstance3D.new()
	var disc_mesh := CylinderMesh.new()
	disc_mesh.top_radius = 1.0
	disc_mesh.bottom_radius = 1.0
	disc_mesh.height = 0.0
	disc_mesh.radial_segments = 48
	disc_mesh.cap_bottom = false
	disc.mesh = disc_mesh
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/prop_blur.gdshader")
	mat.set_shader_parameter("direction", spin)
	disc.material_override = mat
	disc.scale = Vector3(PROP_RADIUS, 1.0, PROP_RADIUS)
	disc.position = hub
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(disc)
	_discs.append(disc)

	var blades := MeshInstance3D.new()
	blades.mesh = _propeller_mesh(spin)
	blades.material_override = _material("prop")
	blades.position = hub
	blades.rotation.y = index * 0.9
	blades.visible = false
	add_child(blades)
	_blades.append(blades)

func _build_antennas() -> void:
	# Video antenna: a stalk in a printed mount, with a pill-shaped tip
	_box("tpu", Vector3(0.0180, 0.0100, 0.0080), Vector3(0, 0.0200, 0.0660))
	var lean := Basis(Vector3.RIGHT, deg_to_rad(38.0))
	var base := Vector3(0, 0.0230, 0.0690)
	_add("rubber", _cyl_mesh(0.0013, 0.0013, 0.0480, 8), Transform3D(lean, base + lean.y * 0.0240))
	_add("anodized", _cyl_mesh(0.0075, 0.0075, 0.0110, 20), Transform3D(lean, base + lean.y * 0.0520))
	_add("anodized", _cyl_mesh(0.0045, 0.0075, 0.0030, 20), Transform3D(lean, base + lean.y * 0.0590))
	# Receiver antenna: two whiskers in heat-shrink
	for sx in [-1.0, 1.0]:
		_wire("rubber", 0.0009, [Vector3(sx * 0.008, 0.020, 0.0640), Vector3(sx * 0.018, 0.026, 0.0760), Vector3(sx * 0.034, 0.048, 0.0920)])

# --- Geometry helpers ---

func _add(mat: String, mesh: Mesh, t: Transform3D) -> void:
	if not _parts.has(mat):
		_parts[mat] = SurfaceTool.new()
		_parts[mat].begin(Mesh.PRIMITIVE_TRIANGLES)
	_parts[mat].append_from(mesh, 0, t)

func _box(mat: String, size: Vector3, pos: Vector3, yaw: float = 0.0) -> void:
	var m := BoxMesh.new()
	m.size = size
	_add(mat, m, Transform3D(Basis(Vector3.UP, yaw), pos))

static func _cyl_mesh(top: float, bottom: float, height: float, segments: int) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = top
	m.bottom_radius = bottom
	m.height = height
	m.radial_segments = segments
	m.rings = 0
	return m

func _cyl(mat: String, top: float, bottom: float, height: float, pos: Vector3, segments: int, euler: Vector3 = Vector3.ZERO) -> void:
	_add(mat, _cyl_mesh(top, bottom, height, segments), Transform3D(Basis.from_euler(euler), pos))

# A smooth tube through the given points.
func _wire(mat: String, radius: float, points: Array) -> void:
	var curve := Curve3D.new()
	for i in range(points.size()):
		var prev: Vector3 = points[maxi(i - 1, 0)]
		var next: Vector3 = points[mini(i + 1, points.size() - 1)]
		var tangent := (next - prev) / 6.0
		curve.add_point(points[i], -tangent, tangent)
	const STEPS := 14
	const SIDES := 6
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var length := curve.get_baked_length()
	for i in range(STEPS + 1):
		var t := curve.sample_baked_with_rotation(length * i / STEPS, true)
		for s in range(SIDES + 1):
			var a := TAU * s / SIDES
			var n := t.basis.x * cos(a) + t.basis.y * sin(a)
			st.set_normal(n)
			st.set_uv(Vector2(s / float(SIDES), i / float(STEPS)))
			st.add_vertex(t.origin + n * radius)
	for i in range(STEPS):
		for s in range(SIDES):
			var a := i * (SIDES + 1) + s
			for k in [a, a + 1, a + SIDES + 1, a + 1, a + SIDES + 2, a + SIDES + 1]:
				st.add_index(k)
	_add(mat, st.commit(), Transform3D())

# Long rounded body outline: half width, corner cut, half length.
static func _capsule_outline(half_w: float, cut: float, half_l: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for q in [[1, -1], [1, 1], [-1, 1], [-1, -1]]:
		var corner := [Vector2(q[0] * half_w, q[1] * (half_l - cut)), Vector2(q[0] * half_w * 0.74, q[1] * half_l)]
		if q[0] * q[1] < 0:
			corner.reverse()
		pts.append_array(corner)
	return pts

# Extrudes an outline (x, z) downward from `top`, with a light chamfer so
# the cut edge catches the light like milled carbon.
func _plate(mat: String, outline: PackedVector2Array, top: float, thickness: float) -> void:
	var pts := outline.duplicate()
	if Geometry2D.is_polygon_clockwise(pts):
		pts.reverse()
	const BEVEL := 0.0005
	var inset := Geometry2D.offset_polygon(pts, -BEVEL)
	var face: PackedVector2Array = inset[0] if not inset.is_empty() else pts
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tris := Geometry2D.triangulate_polygon(face)
	for side in [1.0, -1.0]:
		var y := top if side > 0.0 else top - thickness
		for t in range(0, tris.size(), 3):
			_tri(st, Vector3(0, side, 0), [_v3(face[tris[t]], y), _v3(face[tris[t + 1]], y), _v3(face[tris[t + 2]], y)])
	for i in range(pts.size()):
		var a := pts[i]
		var b := pts[(i + 1) % pts.size()]
		var n2 := (b - a).orthogonal().normalized()
		if Geometry2D.is_point_in_polygon((a + b) * 0.5 + n2 * 0.0002, pts):
			n2 = -n2
		var n := Vector3(n2.x, 0, n2.y)
		var ai := a - n2 * BEVEL
		var bi := b - n2 * BEVEL
		var y1 := top - BEVEL
		var y0 := top - thickness + BEVEL
		_quad(st, n, _v3(a, y1), _v3(b, y1), _v3(b, y0), _v3(a, y0))
		_quad(st, (n + Vector3.UP).normalized(), _v3(ai, top), _v3(bi, top), _v3(b, y1), _v3(a, y1))
		_quad(st, (n - Vector3.UP).normalized(), _v3(a, y0), _v3(b, y0), _v3(bi, top - thickness), _v3(ai, top - thickness))
	_add(mat, st.commit(), Transform3D())

static func _v3(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)

static func _quad(st: SurfaceTool, n: Vector3, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	_tri(st, n, [a, b, c])
	_tri(st, n, [a, c, d])

# Adds a triangle with its front face toward n (Godot fronts are clockwise).
static func _tri(st: SurfaceTool, n: Vector3, p: Array) -> void:
	if (p[1] - p[0]).cross(p[2] - p[0]).dot(n) > 0.0:
		p = [p[0], p[2], p[1]]
	for v in p:
		st.set_normal(n)
		# Planar mapping, 1 UV unit = 1 cm; sides reuse the nearest axis.
		st.set_uv((Vector2(v.x, v.z) if absf(n.y) > 0.5 else Vector2(v.x + v.z, v.y)) * 100.0)
		st.add_vertex(v)

# Box with rounded edges: a sphere whose octants are pushed apart.
static func _rounded_box(size: Vector3, radius: float) -> ArrayMesh:
	const Q := 4
	var core := size * 0.5 - Vector3.ONE * radius
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array = []
	for half in [1.0, -1.0]:
		for i in range(Q + 1):
			rings.append([PI * 0.5 * i / Q + (0.0 if half > 0.0 else PI * 0.5), half])
	var cols: Array = []
	for q in range(4):
		for i in range(Q + 1):
			cols.append([PI * 0.5 * (q + i / float(Q)), 1.0 if q in [0, 3] else -1.0, 1.0 if q < 2 else -1.0])
	cols.append(cols[0])
	for r in rings:
		for c in cols:
			var n := Vector3(sin(r[0]) * cos(c[0]), cos(r[0]), sin(r[0]) * sin(c[0]))
			st.set_normal(n)
			st.set_uv(Vector2.ZERO)
			st.add_vertex(n * radius + core * Vector3(c[1], r[1], c[2]))
	var w := cols.size()
	for r in range(rings.size() - 1):
		for c in range(w - 1):
			var a := r * w + c
			for k in [a, a + w, a + 1, a + 1, a + w, a + w + 1]:
				st.add_index(k)
	return st.commit()

# Three twisted, tapered blades around a hub.
static func _propeller_mesh(spin: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const STEPS := 9
	for b in range(3):
		var bas := Basis(Vector3.UP, TAU * b / 3.0)
		var rows: Array = []
		for i in range(STEPS + 1):
			var t := i / float(STEPS)
			var r := lerpf(0.004, PROP_RADIUS, t)
			var chord := 0.0145 * sin(PI * clampf(0.16 + t * 0.78, 0.0, 1.0)) + 0.002
			var pitch := lerpf(0.75, 0.24, t) * spin
			var sweep := sin(t * PI) * 0.003 * spin
			var along := Vector3(cos(pitch), sin(pitch), 0) * chord * 0.5
			var mid := Vector3(sweep, 0, r)
			rows.append([bas * (mid - along), bas * (mid + along)])
		for i in range(STEPS):
			var p: Array = [rows[i][0], rows[i][1], rows[i + 1][1], rows[i + 1][0]]
			var n: Vector3 = (p[1] - p[0]).cross(p[3] - p[0]).normalized()
			_quad(st, n if n.y > 0.0 else -n, p[0], p[1], p[2], p[3])
	st.index()  # append_from() below adds indices, which would orphan plain vertices
	st.append_from(_cyl_mesh(0.0060, 0.0060, 0.0050, 16), 0, Transform3D())
	return st.commit()

# --- Materials ---

func _commit() -> void:
	for mat in _parts:
		var mi := MeshInstance3D.new()
		mi.name = mat.to_pascal_case()
		mi.mesh = _parts[mat].commit()
		mi.material_override = _material(mat)
		add_child(mi)
	_parts.clear()

static func _material(kind: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	match kind:
		"carbon":
			m.albedo_texture = _twill(false)
			m.roughness_texture = _twill(true)
			m.roughness = 1.0
			m.metallic_specular = 0.6
			m.uv1_scale = Vector3(1.6, 1.6, 1.0)
		"dark_metal": _metal(m, Color(0.075, 0.078, 0.085), 0.38)
		"steel": _metal(m, Color(0.56, 0.57, 0.60), 0.30)
		"copper": _metal(m, Color(0.72, 0.33, 0.14), 0.35)
		"anodized": _metal(m, Color(0.02, 0.36, 0.62), 0.32)
		"rubber": _plain(m, Color(0.022, 0.022, 0.025), 0.75)
		"tpu": _plain(m, Color(0.02, 0.24, 0.40), 0.65)
		"pcb": _plain(m, Color(0.015, 0.05, 0.035), 0.45)
		"battery": _plain(m, Color(0.045, 0.047, 0.055), 0.42)
		"connector": _plain(m, Color(0.75, 0.50, 0.03), 0.45)
		"wire_red": _plain(m, Color(0.45, 0.02, 0.02), 0.5)
		"white": _plain(m, Color(0.75, 0.78, 0.80), 0.6)
		"glass":
			_plain(m, Color(0.01, 0.012, 0.03), 0.04)
			m.metallic_specular = 0.9
		"prop":
			_plain(m, Color(0.10, 0.42, 0.55, 0.88), 0.25)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"led_front", "led_rear":
			var c := Color(0.05, 0.65, 1.0) if kind == "led_front" else Color(1.0, 0.06, 0.04)
			m.albedo_color = c
			m.emission_enabled = true
			m.emission = c
			m.emission_energy_multiplier = 3.0
	return m

static func _plain(m: StandardMaterial3D, color: Color, roughness: float) -> void:
	# The palette above is written in linear light.
	m.albedo_color = color.linear_to_srgb()
	m.roughness = roughness

static func _metal(m: StandardMaterial3D, color: Color, roughness: float) -> void:
	_plain(m, color, roughness)
	m.metallic = 0.85

# 2x2 twill weave: threads alternate over and under on a diagonal. The
# roughness version gives warp and weft different sheen.
static func _twill(as_roughness: bool) -> ImageTexture:
	const S := 64
	const THREAD := 16
	var img := Image.create(S, S, false, Image.FORMAT_RGB8)
	for y in range(S):
		for x in range(S):
			var warp := posmod(x / THREAD + y / THREAD, 4) < 2
			var across := (x if warp else y) % THREAD / float(THREAD - 1)
			var round_off := 1.0 - pow(absf(across * 2.0 - 1.0), 3.0)
			var v := (0.34 if warp else 0.50) if as_roughness else (0.17 if warp else 0.12) * lerpf(0.55, 1.0, round_off)
			img.set_pixel(x, y, Color(v, v, v if as_roughness else v * 1.06))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
