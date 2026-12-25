extends RefCounted

# The racers met in the tube stage. Forward is -Z, up +Y, sizes in meters
# (wingspans of about 2.5-4 m). Geometry is built once per type; every craft
# then gets its own colors.

const Tex = preload("res://scripts/procedural_textures.gd")
const Builder = preload("res://scripts/structure_builder.gd")

const TYPES: Array[String] = ["fighter", "wedge", "twin", "manta", "needle", "quad", "gyro"]

# [hull, livery color, neon]
const PALETTES: Array = [
	[Color(0.78, 0.80, 0.84), Color(0.75, 0.08, 0.06), Color(1.0, 0.35, 0.08)],
	[Color(0.09, 0.10, 0.13), Color(0.95, 0.72, 0.05), Color(1.0, 0.75, 0.15)],
	[Color(0.05, 0.16, 0.42), Color(0.85, 0.87, 0.90), Color(0.15, 0.65, 1.0)],
	[Color(0.72, 0.09, 0.06), Color(0.90, 0.88, 0.82), Color(1.0, 0.25, 0.15)],
	[Color(0.04, 0.33, 0.27), Color(0.90, 0.60, 0.10), Color(0.15, 1.0, 0.60)],
	[Color(0.34, 0.09, 0.48), Color(0.10, 0.85, 0.80), Color(0.80, 0.25, 1.0)],
	[Color(0.90, 0.42, 0.05), Color(0.06, 0.07, 0.09), Color(0.20, 0.80, 1.0)],
	[Color(0.86, 0.86, 0.80), Color(0.06, 0.30, 0.55), Color(0.40, 0.95, 1.0)],
]

static var _cache: Dictionary = {}   # type -> {"parts": [[slot, Mesh]...], "exhausts": [...], "spinners": [...]}
static var _trail: Mesh

# Returns a node; its "spinners" metadata lists [Node3D, local axis, rad/s].
static func build(type: String, rng: RandomNumberGenerator) -> Node3D:
	if not _cache.has(type):
		_cache[type] = _make(type)
	var data: Dictionary = _cache[type]
	var palette: Array = PALETTES[rng.randi() % PALETTES.size()]
	var seed_value := rng.randf()
	var mats := {
		"hull": _paint(palette[0], palette[1], 0.85, 0.0, rng.randi_range(0, 3), seed_value),
		"trim": _paint(palette[1], palette[1], 0.8, 0.0, 0, seed_value),
		"dark": _paint(Color(0.10, 0.105, 0.12), Color.BLACK, 0.45, 0.0, 0, seed_value),
		"metal": _paint(Color(0.55, 0.56, 0.60), Color.BLACK, 0.9, 0.85, 0, seed_value),
		"glass": _paint(Color(0.05, 0.07, 0.11), Color.BLACK, 1.0, 0.25, 0, seed_value),
		"neon": _glow(palette[2], 2.4, seed_value),
	}
	var root := Node3D.new()
	_add_parts(root, data["parts"], mats)
	var spinners := []
	for s in data["spinners"]:
		var pivot := Node3D.new()
		pivot.position = s[1]
		pivot.basis = s[4] if s.size() > 4 else Basis.IDENTITY
		_add_parts(pivot, s[0], mats)
		root.add_child(pivot)
		spinners.append([pivot, s[2], s[3]])
	root.set_meta("spinners", spinners)
	for e in data["exhausts"]:
		var mi := MeshInstance3D.new()
		mi.mesh = _trail_mesh()
		mi.position = e[0]
		mi.scale = Vector3(e[1], e[1], e[2])
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var m := ShaderMaterial.new()
		m.shader = preload("res://shaders/rival_trail.gdshader")
		m.set_shader_parameter("color", _linear(palette[2]))
		m.set_shader_parameter("seed", seed_value)
		mi.material_override = m
		root.add_child(mi)
	return root

static func _add_parts(parent: Node3D, parts: Array, mats: Dictionary) -> void:
	for p in parts:
		var mi := MeshInstance3D.new()
		mi.mesh = p[1]
		mi.material_override = mats[p[0]]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(mi)

static func _linear(c: Color) -> Vector3:
	var l := c.srgb_to_linear()
	return Vector3(l.r, l.g, l.b)

static func _paint(color: Color, stripe: Color, gloss: float, metal: float, livery: int, seed_value: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/rival.gdshader")
	m.set_shader_parameter("noise_tex", Tex.noise())
	m.set_shader_parameter("color", _linear(color))
	m.set_shader_parameter("stripe", _linear(stripe))
	m.set_shader_parameter("gloss", gloss)
	m.set_shader_parameter("metal", metal)
	m.set_shader_parameter("livery", livery)
	m.set_shader_parameter("seed", seed_value)
	return m

static func _glow(color: Color, energy: float, seed_value: float) -> ShaderMaterial:
	var m := _paint(color, color, 0.0, 0.0, 0, seed_value)
	m.set_shader_parameter("glow", energy)
	return m

# Unit exhaust: radius 1 at z = 0, tapering to a point at z = 1
static func _trail_mesh() -> Mesh:
	if _trail:
		return _trail
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const SIDES := 10
	const RINGS := 14
	for r in range(RINGS + 1):
		var t := pow(r / float(RINGS), 1.6)
		var radius := pow(1.0 - t, 0.7) * lerpf(1.0, 0.55, smoothstep(0.0, 0.12, t))
		for s in range(SIDES):
			var a := TAU * s / SIDES
			st.set_uv(Vector2(s / float(SIDES), t))
			st.set_normal(Vector3(cos(a), sin(a), 0))
			st.add_vertex(Vector3(cos(a) * radius, sin(a) * radius, t))
	for r in range(RINGS):
		for s in range(SIDES):
			var a := r * SIDES + s
			var b := r * SIDES + (s + 1) % SIDES
			for i in [a, b, a + SIDES, b, b + SIDES, a + SIDES]:
				st.add_index(i)
	_trail = st.commit()
	return _trail

# --- Geometry helpers. Slots are stand-in materials, swapped in build(). ---

class Kit:
	var builder := Builder.new()
	var slots: Dictionary = {}

	func slot(name: String) -> Material:
		if not slots.has(name):
			slots[name] = StandardMaterial3D.new()
		return slots[name]

	func parts() -> Array:
		var holder := Node3D.new()
		builder.commit(holder)
		var out := []
		for mi in holder.get_children():
			out.append([slots.find_key(mi.material_override), mi.mesh])
		holder.free()
		return out

	# Smooth skin through cross-sections [z, half width, top, bottom, center y,
	# roundness 2 = ellipse .. 5 = boxy]; ends are closed.
	func skin(name: String, sections: Array, x: float = 0.0) -> void:
		const SIDES := 20
		var rings := []
		for s in sections:
			var ring := []
			for i in range(SIDES):
				var a := TAU * i / SIDES
				var e: float = 2.0 / (s[5] if s.size() > 5 else 2.2)
				var cx := signf(cos(a)) * pow(absf(cos(a)), e)
				var cy := signf(sin(a)) * pow(absf(sin(a)), e)
				ring.append(Vector3(x + cx * s[1], s[4] + cy * (s[2] if cy > 0.0 else s[3]), s[0]))
			rings.append(ring)
		var normals := []
		for r in range(rings.size()):
			var row := []
			for i in range(SIDES):
				var u: Vector3 = rings[r][(i + 1) % SIDES] - rings[r][(i + SIDES - 1) % SIDES]
				var w: Vector3 = rings[mini(r + 1, rings.size() - 1)][i] - rings[maxi(r - 1, 0)][i]
				row.append(u.cross(w).normalized())
			normals.append(row)
		var mat := slot(name)
		for r in range(rings.size() - 1):
			for i in range(SIDES):
				var j := (i + 1) % SIDES
				builder._face(mat, [rings[r][i], rings[r][j], rings[r + 1][j], rings[r + 1][i]], [normals[r][i], normals[r][j], normals[r + 1][j], normals[r + 1][i]])
		var back: Array = rings[-1]
		var front: Array = rings[0].duplicate()
		front.reverse()
		builder._face(mat, back, Builder._repeat(Vector3.BACK, SIDES))
		builder._face(mat, front, Builder._repeat(Vector3.FORWARD, SIDES))

	# A flat wing panel with sharp edges: root and tip as [leading edge point,
	# trailing edge point], thickest at 40% chord. Mirrored to the left too.
	func wing(name: String, root_le: Vector3, root_te: Vector3, tip_le: Vector3, tip_te: Vector3, t_root: float, t_tip: float, both: bool = true) -> void:
		for side in ([1.0, -1.0] if both else [1.0]):
			var m := Vector3(side, 1, 1)
			var rl := root_le * m
			var rt := root_te * m
			var tl := tip_le * m
			var tt := tip_te * m
			var normal := (rt - rl).cross(tl - rl).normalized()
			if normal.y < 0.0 or (absf(normal.y) < 0.01 and normal.x < 0.0):
				normal = -normal
			var rm := rl.lerp(rt, 0.4)
			var tm := tl.lerp(tt, 0.4)
			for up in [1.0, -1.0]:
				var n: Vector3 = normal * up
				var a := rm + n * t_root * 0.5
				var b := tm + n * t_tip * 0.5
				builder.quad(slot(name), rl, tl, b, a, n)
				builder.quad(slot(name), a, b, tt, rt, n)
			builder.quad(slot(name), tl, tm + normal * t_tip * 0.5, tt, tm - normal * t_tip * 0.5, (tl - rl))

	func strip(name: String, a: Vector3, b: Vector3, width: float, both: bool = true) -> void:
		for side in ([1.0, -1.0] if both else [1.0]):
			builder.beam(slot(name), a * Vector3(side, 1, 1), b * Vector3(side, 1, 1), Vector2(width, width))

	# Nozzle: metal ring with a glowing throat, opening backward at `at`
	func nozzle(at: Vector3, r: float) -> void:
		var z := Vector3.BACK
		builder.loft(slot("metal"), [Builder.ring(at - z * r * 1.6, z, r * 0.82, 16), Builder.ring(at - z * r * 0.5, z, r * 1.06, 16), Builder.ring(at, z, r, 16)])
		builder.cylinder(slot("neon"), at - z * 0.02, at + z * 0.03, r * 0.80, r * 0.62, 16)

	func torus(name: String, at: Vector3, axis: Vector3, radius: float, tube: float) -> void:
		var rings := []
		var x := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()
		var y := axis.cross(x)
		for i in range(33):
			var a := TAU * i / 32.0
			var out := x * cos(a) + y * sin(a)
			rings.append(Builder.ring(at + out * radius, axis.cross(out), tube, 8))
		builder.loft(slot(name), rings, false)

static func _make(type: String) -> Dictionary:
	var k := Kit.new()
	var exhausts := []   # [position, radius, length]
	var spinners := []   # [parts, position, axis, rad/s, optional basis]
	match type:
		"fighter":
			# Canard delta with twin tails
			k.skin("hull", [[-2.6, 0.03, 0.03, 0.03, -0.02], [-2.2, 0.13, 0.11, 0.10, -0.01], [-1.5, 0.24, 0.20, 0.17, 0.0], [-0.7, 0.33, 0.27, 0.22, 0.0, 2.6],
				[0.2, 0.46, 0.28, 0.24, 0.0, 3.2], [1.0, 0.50, 0.26, 0.23, 0.0, 3.4], [1.6, 0.42, 0.20, 0.19, 0.0, 3.0]])
			k.skin("glass", [[-1.75, 0.05, 0.03, 0.05, 0.14], [-1.45, 0.14, 0.15, 0.05, 0.16], [-1.0, 0.17, 0.21, 0.05, 0.19], [-0.45, 0.12, 0.12, 0.05, 0.23], [-0.15, 0.04, 0.03, 0.03, 0.25]])
			k.wing("hull", Vector3(0.38, -0.02, -0.75), Vector3(0.40, -0.02, 1.45), Vector3(1.75, -0.06, 0.85), Vector3(1.75, -0.06, 1.40), 0.13, 0.04)
			k.wing("trim", Vector3(0.24, 0.06, -1.45), Vector3(0.28, 0.06, -1.00), Vector3(0.82, 0.10, -0.98), Vector3(0.82, 0.10, -0.80), 0.05, 0.02)
			k.wing("trim", Vector3(0.36, 0.20, 0.70), Vector3(0.36, 0.20, 1.55), Vector3(0.62, 0.86, 1.30), Vector3(0.62, 0.86, 1.70), 0.07, 0.03)
			for side in [-1.0, 1.0]:
				k.builder.box(k.slot("dark"), Vector3(side * 0.40, -0.05, -0.42), Vector3(0.20, 0.26, 0.10))  # intake lips
				k.builder.box(k.slot("hull"), Vector3(side * 0.42, -0.04, 0.05), Vector3(0.24, 0.30, 0.95))
				k.builder.beam(k.slot("dark"), Vector3(side * 1.75, -0.06, 0.55), Vector3(side * 1.75, -0.06, 1.55), Vector2(0.09, 0.09))
				k.nozzle(Vector3(side * 0.21, 0.0, 1.78), 0.18)
				exhausts.append([Vector3(side * 0.21, 0.0, 1.80), 0.16, 9.0])
			k.strip("neon", Vector3(1.73, -0.03, 0.88), Vector3(1.73, -0.03, 1.38), 0.05)
			k.strip("neon", Vector3(0.10, 0.27, 0.2), Vector3(0.10, 0.27, 1.2), 0.03)
		"wedge":
			# Low anti-gravity racer: forked nose, side pods, big rear wing
			k.skin("hull", [[-1.6, 0.16, 0.08, 0.08, -0.06, 3.5], [-0.9, 0.30, 0.17, 0.13, -0.02, 3.2], [0.0, 0.42, 0.27, 0.18, 0.0, 3.0], [0.9, 0.45, 0.28, 0.20, 0.0, 3.2], [1.5, 0.34, 0.20, 0.17, 0.0, 3.0]])
			for side in [-1.0, 1.0]:
				k.skin("hull", [[-2.3, 0.05, 0.04, 0.05, -0.12], [-1.6, 0.13, 0.09, 0.11, -0.10, 3.0], [-0.4, 0.20, 0.14, 0.16, -0.08, 3.4], [0.8, 0.24, 0.17, 0.18, -0.06, 3.4], [1.4, 0.18, 0.14, 0.14, -0.05, 3.0]], side * 0.92)
				k.nozzle(Vector3(side * 0.92, -0.05, 1.56), 0.15)
				exhausts.append([Vector3(side * 0.92, -0.05, 1.58), 0.13, 8.0])
				k.builder.box(k.slot("dark"), Vector3(side * 0.92, 0.05, -0.62), Vector3(0.26, 0.10, 0.5))
				k.builder.beam(k.slot("dark"), Vector3(side * 0.55, 0.20, 1.10), Vector3(side * 0.62, 0.66, 1.45), Vector2(0.06, 0.26))
			k.wing("trim", Vector3(0.0, -0.05, -0.55), Vector3(0.0, -0.05, 0.75), Vector3(0.80, -0.08, -0.30), Vector3(0.80, -0.08, 0.80), 0.10, 0.08)
			k.wing("trim", Vector3(0.0, 0.70, 1.20), Vector3(0.0, 0.70, 1.66), Vector3(1.15, 0.64, 1.30), Vector3(1.15, 0.64, 1.70), 0.06, 0.04)
			k.wing("hull", Vector3(1.16, 0.45, 1.20), Vector3(1.16, 0.45, 1.72), Vector3(1.17, 0.85, 1.28), Vector3(1.17, 0.85, 1.74), 0.04, 0.03)
			k.skin("glass", [[-0.85, 0.06, 0.03, 0.03, 0.14], [-0.50, 0.17, 0.12, 0.04, 0.19], [0.0, 0.20, 0.16, 0.04, 0.22], [0.45, 0.10, 0.06, 0.03, 0.26]])
			k.nozzle(Vector3(0, 0.02, 1.66), 0.20)
			exhausts.append([Vector3(0, 0.02, 1.68), 0.18, 11.0])
			k.strip("neon", Vector3(1.13, -0.08, -1.2), Vector3(1.17, -0.06, 0.9), 0.035)
			k.strip("neon", Vector3(0.0, 0.70, 1.67), Vector3(1.12, 0.64, 1.71), 0.035)
		"twin":
			# Two big engines pulling a small cockpit on energy cables
			for side in [-1.0, 1.0]:
				k.skin("hull", [[-2.7, 0.27, 0.27, 0.27, 0.05], [-2.5, 0.34, 0.34, 0.34, 0.05], [-1.7, 0.33, 0.33, 0.33, 0.05], [-0.9, 0.24, 0.24, 0.24, 0.05], [-0.5, 0.20, 0.20, 0.20, 0.05]], side * 0.85)
				k.torus("metal", Vector3(side * 0.85, 0.05, -2.70), Vector3.BACK, 0.28, 0.05)
				k.builder.cylinder(k.slot("dark"), Vector3(side * 0.85, 0.05, -2.72), Vector3(side * 0.85, 0.05, -2.66), 0.25, -1.0, 16)
				k.nozzle(Vector3(side * 0.85, 0.05, -0.34), 0.19)
				exhausts.append([Vector3(side * 0.85, 0.05, -0.32), 0.17, 6.5])
				for a in [0.5, 2.6, 4.7]:  # splayed air brakes
					var out := Vector3(cos(a), sin(a), 0)
					k.builder.beam(k.slot("trim"), Vector3(side * 0.85, 0.05, -1.9) + out * 0.33, Vector3(side * 0.85, 0.05, -1.25) + out * 0.62, Vector2(0.30, 0.035), out)
				k.builder.cylinder(k.slot("dark"), Vector3(side * 0.62, 0.05, -1.0), Vector3(side * 0.16, 0.0, 0.62), 0.025, -1.0, 6)
				# Fan
				var fan := Kit.new()
				for b in range(9):
					var a := TAU * b / 9.0
					var out := Vector3(cos(a), sin(a), 0)
					fan.builder.beam(fan.slot("metal"), out * 0.05, out * 0.25, Vector2(0.09, 0.012), (Vector3.BACK + out.cross(Vector3.BACK) * 0.8).normalized())
				fan.builder.cylinder(fan.slot("trim"), Vector3(0, 0, -0.10), Vector3(0, 0, 0.04), 0.01, 0.075, 10)
				spinners.append([fan.parts(), Vector3(side * 0.85, 0.05, -2.74), Vector3.BACK, 26.0 * side])
			# Lightning binder between the engines
			for i in range(8):
				var x0 := -0.52 + i * 0.13
				k.builder.beam(k.slot("neon"), Vector3(x0, 0.05 + 0.06 * (1 if i % 2 == 0 else -1), -2.1), Vector3(x0 + 0.13, 0.05 - 0.06 * (1 if i % 2 == 0 else -1), -2.1), Vector2(0.03, 0.03))
			k.skin("trim", [[0.35, 0.10, 0.07, 0.09, -0.02], [0.75, 0.26, 0.16, 0.19, 0.0, 2.8], [1.3, 0.28, 0.20, 0.20, 0.0, 2.8], [1.9, 0.12, 0.10, 0.10, 0.04]])
			k.skin("glass", [[0.62, 0.05, 0.02, 0.03, 0.13], [0.95, 0.17, 0.14, 0.04, 0.17], [1.35, 0.14, 0.12, 0.04, 0.20], [1.6, 0.05, 0.03, 0.03, 0.20]])
			k.wing("hull", Vector3(0.05, 0.12, 1.35), Vector3(0.05, 0.10, 1.95), Vector3(0.62, 0.42, 1.75), Vector3(0.62, 0.42, 2.05), 0.05, 0.02)
			k.strip("neon", Vector3(0.28, 0.0, 0.8), Vector3(0.28, 0.0, 1.5), 0.03)
		"manta":
			# Flying wing with glowing edges
			k.skin("hull", [[-1.5, 0.10, 0.05, 0.05, 0.0], [-0.9, 0.42, 0.16, 0.11, 0.0, 2.4], [-0.1, 0.62, 0.24, 0.15, 0.0, 2.4], [0.7, 0.46, 0.18, 0.13, 0.0, 2.4], [1.2, 0.22, 0.08, 0.07, 0.0]])
			k.wing("hull", Vector3(0.18, 0.0, -1.30), Vector3(0.30, 0.0, 1.15), Vector3(1.35, 0.10, -0.05), Vector3(1.35, 0.10, 0.70), 0.20, 0.09)
			k.wing("trim", Vector3(1.35, 0.10, -0.05), Vector3(1.35, 0.10, 0.70), Vector3(2.05, 0.42, 0.75), Vector3(2.05, 0.42, 1.00), 0.09, 0.03)
			k.strip("neon", Vector3(0.20, 0.0, -1.32), Vector3(1.36, 0.10, -0.07), 0.04)
			k.strip("neon", Vector3(1.36, 0.10, -0.07), Vector3(2.06, 0.42, 0.74), 0.035)
			k.skin("glass", [[-1.05, 0.05, 0.02, 0.03, 0.10], [-0.75, 0.20, 0.08, 0.04, 0.14], [-0.3, 0.22, 0.10, 0.04, 0.18], [0.15, 0.10, 0.03, 0.03, 0.22]])
			for side in [-1.0, 1.0]:
				k.builder.box(k.slot("dark"), Vector3(side * 0.42, 0.18, 0.25), Vector3(0.30, 0.06, 0.55))
				k.nozzle(Vector3(side * 0.30, 0.02, 1.30), 0.13)
				exhausts.append([Vector3(side * 0.30, 0.02, 1.32), 0.12, 8.0])
			for i in range(5):  # tail spine
				k.builder.box(k.slot("dark"), Vector3(0, 0.02, 1.35 + i * 0.22), Vector3(0.10 - i * 0.015, 0.06, 0.17))
		"needle":
			# Rocket sled with a ring wing
			k.skin("hull", [[-3.2, 0.015, 0.015, 0.015, 0.0], [-2.4, 0.11, 0.11, 0.11, 0.0], [-1.2, 0.22, 0.22, 0.22, 0.0], [0.2, 0.28, 0.28, 0.28, 0.0], [1.2, 0.27, 0.27, 0.27, 0.0], [1.7, 0.20, 0.20, 0.20, 0.0]])
			k.skin("glass", [[-1.75, 0.03, 0.02, 0.02, 0.15], [-1.45, 0.10, 0.11, 0.03, 0.17], [-1.05, 0.11, 0.12, 0.03, 0.20], [-0.6, 0.04, 0.03, 0.03, 0.24]])
			k.torus("trim", Vector3(0, 0, 1.05), Vector3.BACK, 1.05, 0.07)
			k.torus("neon", Vector3(0, 0, 1.15), Vector3.BACK, 1.05, 0.035)
			for i in range(4):
				var a := PI * 0.25 + i * PI * 0.5
				var out := Vector3(cos(a), sin(a), 0)
				k.builder.beam(k.slot("hull"), out * 0.25 + Vector3(0, 0, 0.75), out * 1.03 + Vector3(0, 0, 1.05), Vector2(0.50, 0.045), out.cross(Vector3.BACK))
				k.builder.cylinder(k.slot("dark"), out * 0.33 + Vector3(0, 0, -0.1), out * 0.33 + Vector3(0, 0, 1.45), 0.085, -1.0, 10)
				exhausts.append([out * 0.33 + Vector3(0, 0, 1.46), 0.07, 5.0])
			for z in [-0.75, -0.1, 0.5]:
				k.torus("dark", Vector3(0, 0, z), Vector3.BACK, 0.285, 0.018)
			k.nozzle(Vector3(0, 0, 1.92), 0.21)
			exhausts.append([Vector3(0, 0, 1.94), 0.20, 14.0])
		"quad":
			# Oversized racing multirotor, cousin of the player's own
			k.skin("hull", [[-1.05, 0.12, 0.08, 0.10, 0.02, 3.0], [-0.6, 0.24, 0.16, 0.14, 0.02, 3.4], [0.2, 0.26, 0.17, 0.14, 0.02, 3.6], [0.8, 0.18, 0.12, 0.11, 0.02, 3.2], [1.0, 0.10, 0.06, 0.07, 0.02]])
			k.builder.cylinder(k.slot("dark"), Vector3(0, 0.06, -1.16), Vector3(0, 0.06, -0.95), 0.11, -1.0, 14)
			k.builder.cylinder(k.slot("glass"), Vector3(0, 0.06, -1.19), Vector3(0, 0.06, -1.15), 0.085, -1.0, 14)
			for sx in [-1.0, 1.0]:
				for sz in [-1.0, 1.0]:
					var hub := Vector3(sx * 1.05, 0.02, sz * 0.95)
					k.builder.beam(k.slot("dark"), Vector3(sx * 0.15, 0, sz * 0.25), hub, Vector2(0.17, 0.06))
					k.strip("neon", Vector3(sx * 0.30, 0.045, sz * 0.36), Vector3(sx * 0.82, 0.055, sz * 0.77), 0.022, false)
					k.builder.cylinder(k.slot("metal"), hub, hub + Vector3(0, 0.17, 0), 0.12, 0.11, 14)
					k.torus("trim", hub + Vector3(0, 0.20, 0), Vector3.UP, 0.66, 0.035)
					for i in range(3):  # guard spokes
						var a := TAU * i / 3.0 + 0.4
						k.builder.beam(k.slot("dark"), hub + Vector3(0, 0.12, 0), hub + Vector3(cos(a) * 0.65, 0.18, sin(a) * 0.65), Vector2(0.03, 0.03))
					var rotor := Kit.new()
					for i in range(3):
						var a := TAU * i / 3.0
						var out := Vector3(cos(a), 0, sin(a))
						rotor.builder.beam(rotor.slot("dark"), out * 0.05, out * 0.60, Vector2(0.10, 0.014), (Vector3.UP + out.cross(Vector3.UP) * 0.3).normalized())
					rotor.builder.cylinder(rotor.slot("trim"), Vector3(0, -0.02, 0), Vector3(0, 0.05, 0), 0.055, 0.03, 10)
					spinners.append([rotor.parts(), hub + Vector3(0, 0.21, 0), Vector3.UP, 38.0 * sx * sz])
					exhausts.append([hub + Vector3(0, 0.05, 0.1), 0.06, 4.5])
			k.wing("trim", Vector3(0.0, 0.16, 0.45), Vector3(0.0, 0.16, 1.0), Vector3(0.0, 0.50, 0.85), Vector3(0.0, 0.50, 1.12), 0.05, 0.02, false)
			k.builder.box(k.slot("neon"), Vector3(0, 0.03, 1.01), Vector3(0.16, 0.08, 0.03))
		"gyro":
			# A bright core inside counter-rotating rings
			k.skin("dark", [[-0.55, 0.12, 0.12, 0.12, 0.0], [-0.35, 0.40, 0.40, 0.40, 0.0], [0.0, 0.54, 0.54, 0.54, 0.0], [0.35, 0.40, 0.40, 0.40, 0.0], [0.55, 0.12, 0.12, 0.12, 0.0]])
			k.torus("neon", Vector3.ZERO, Vector3.BACK, 0.545, 0.03)
			k.torus("neon", Vector3.ZERO, Vector3.UP, 0.545, 0.02)
			k.builder.cylinder(k.slot("glass"), Vector3(0, 0, -0.60), Vector3(0, 0, -0.42), 0.16, 0.26, 18)
			for spec in [[1.02, "hull", Vector3.RIGHT, 2.1, Basis.IDENTITY], [1.28, "trim", Vector3.RIGHT, -1.5, Basis(Vector3.BACK, 1.05)], [1.54, "hull", Vector3.RIGHT, 1.1, Basis(Vector3.BACK, 2.1)]]:
				var r := Kit.new()
				r.torus(spec[1], Vector3.ZERO, Vector3.BACK, spec[0], 0.055)
				r.torus("neon", Vector3.ZERO, Vector3.BACK, spec[0] - 0.06, 0.016)
				for i in range(6):
					var a := TAU * i / 6.0
					r.builder.box(r.slot("dark"), Vector3(cos(a), sin(a), 0) * spec[0], Vector3(0.20, 0.16, 0.20), Basis(Vector3.BACK, a))
				spinners.append([r.parts(), Vector3.ZERO, spec[2], spec[3], spec[4]])
			exhausts.append([Vector3(0, 0, 0.5), 0.30, 9.0])
	return {"parts": k.parts(), "exhausts": exhausts, "spinners": spinners}
