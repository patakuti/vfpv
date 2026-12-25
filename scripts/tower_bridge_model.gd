extends RefCounted

# Tower Bridge, London. Local axes: X across, Y up (0 = river), Z from the
# south tower (z = 0) to the north tower (z = span).
# Confirmed real dimensions (Wikipedia, see 02_design.md "Phase D"): tower
# height 65m, side spans 82m, high-level walkways 44m above the river, road
# deck ~8.8m above high water, roadway 18.3m between parapets. The bascules
# are modeled closed. Everything else (tower footprint, archway, windows,
# truss and chain sections, abutment towers) is estimated from photographs.
# The road archway is wide enough to fly through, as in earlier versions.

const Builder = preload("res://scripts/structure_builder.gd")
const Traffic = preload("res://scripts/traffic.gd")

const TOWER_HEIGHT: float = 65.0
const SIDE_SPAN: float = 82.0
const WALKWAY_HEIGHT: float = 44.0
const DECK_HEIGHT: float = 8.8
const DECK_WIDTH: float = 18.3
const DECK_THICKNESS: float = 3.0
const WIDTH: float = 23.0
const DEPTH: float = 15.0
const WALLS_TOP: float = 51.0
const ARCH_HALF: float = 9.5
const ARCH_TOP: float = 18.0
const APPROACH: float = 760.0       # length of the road beyond each abutment
const RAMP: float = 230.0           # part of it that comes down to street level
const VIADUCT_HALF: float = 230.0   # railway viaducts closing off the view

static func build(root: StaticBody3D, span: float, yaw: float, ground: Callable) -> void:
	var m := {
		"stone": Builder.material(Builder.Kind.STONE, Color(0.66, 0.61, 0.51), {"yaw": yaw, "roughness": 0.9, "wear": 0.55, "worn_color": Color(0.35, 0.33, 0.29), "block": Vector2(1.25, 0.46)}),
		"granite": Builder.material(Builder.Kind.STONE, Color(0.47, 0.46, 0.44), {"yaw": yaw, "roughness": 0.92, "wear": 0.5, "worn_color": Color(0.27, 0.27, 0.25), "block": Vector2(1.7, 0.75), "tide": 2.6}),
		"trim": Builder.material(Builder.Kind.CONCRETE, Color(0.77, 0.73, 0.64), {"yaw": yaw, "roughness": 0.85, "wear": 0.5, "worn_color": Color(0.45, 0.43, 0.38)}),
		"slate": Builder.material(Builder.Kind.ROOFING, Color(0.29, 0.31, 0.34), {"yaw": yaw, "roughness": 0.6, "wear": 0.3, "worn_color": Color(0.35, 0.38, 0.33)}),
		"glass": Builder.material(Builder.Kind.PAINT, Color(0.13, 0.16, 0.20), {"yaw": yaw, "roughness": 0.10, "wear": 0.0, "metallic": 0.35}),
		"gold": Builder.material(Builder.Kind.PAINT, Color(0.90, 0.68, 0.24), {"roughness": 0.3, "metallic": 0.9, "wear": 0.05}),
		"blue": Builder.material(Builder.Kind.STEEL, Color(0.27, 0.50, 0.66), {"yaw": yaw, "roughness": 0.45, "wear": 0.2, "worn_color": Color(0.25, 0.30, 0.34), "block": Vector2(1.6, 1.4)}),
		"white": Builder.material(Builder.Kind.PAINT, Color(0.84, 0.85, 0.85), {"yaw": yaw, "roughness": 0.5, "wear": 0.25, "worn_color": Color(0.5, 0.5, 0.48)}),
		"brick": Builder.material(Builder.Kind.STONE, Color(0.47, 0.33, 0.24), {"yaw": yaw, "roughness": 0.93, "wear": 0.6, "worn_color": Color(0.20, 0.17, 0.15), "block": Vector2(0.23, 0.075)}),
		"iron": Builder.material(Builder.Kind.PAINT, Color(0.13, 0.15, 0.16), {"yaw": yaw, "roughness": 0.6, "wear": 0.4, "worn_color": Color(0.24, 0.19, 0.15)}),
		"ballast": Builder.material(Builder.Kind.ASPHALT, Color(0.40, 0.37, 0.33), {"yaw": yaw, "roughness": 0.97, "wear": 0.3}),
		"red": Builder.material(Builder.Kind.PAINT, Color(0.62, 0.12, 0.10), {"yaw": yaw, "roughness": 0.5, "wear": 0.1}),
		"asphalt": Builder.material(Builder.Kind.ASPHALT, Color(0.27, 0.27, 0.275), {"yaw": yaw, "roughness": 0.93, "wear": 0.2, "worn_color": Color(0.33, 0.32, 0.31)}),
	}
	var b := Builder.new()
	var roads := []
	for z in [0.0, span]:
		_tower(b, root, z, m)
	_walkways(b, root, span, m)
	_deck(b, root, span, m)
	for end in [[0.0, -1.0], [span, 1.0]]:
		_abutment(b, root, end[0] + end[1] * SIDE_SPAN, m)
		for side in [-1.0, 1.0]:
			_chain(b, side * 10.6, end[0], end[1], m)
		roads.append(_approach(b, root, end[0] + end[1] * SIDE_SPAN, end[1], m, ground))
	b.commit(root)

	# One lane each way from viaduct to viaduct. The cars read the height of
	# the road from a table of 64 values.
	var a: float = roads[0][-1].z - 24.0
	var c: float = roads[1][-1].z + 24.0
	var step := (c - a) / 63.0
	var heights := PackedFloat32Array()
	for i in range(64):
		var z := a + step * i
		var h := DECK_HEIGHT + DECK_THICKNESS * 0.5 + 0.14
		if z < roads[0][0].z:
			h = _road_height(roads[0], z)
		elif z > roads[1][0].z:
			h = _road_height(roads[1], z)
		heights.append(h + 0.05)
	var origin := root.transform * Vector3(0, 0, a)
	var dir := root.transform.basis.z
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	# Left-hand traffic; +X is west, so northbound (+Z) keeps to +X.
	Traffic.instantiate(root, Traffic.buffers([
		[Vector3(2.8, 0, a), Vector3(2.8, 0, c), 9.0, 27.0],
		[Vector3(-2.8, 0, c), Vector3(-2.8, 0, a), 9.0, 31.0]], rng, 0.20, true), AABB(Vector3(-8, 0, a), Vector3(16, 25, c - a)),
		Traffic.profiled_material(heights, Vector2(origin.x, origin.z), Vector2(dir.x, dir.z), step))

# points: road surface points (x = 0) in order of distance from the bridge
static func _road_height(points: Array, z: float) -> float:
	for i in range(points.size() - 1):
		var p: Vector3 = points[i]
		var q: Vector3 = points[i + 1]
		if (z - p.z) * (z - q.z) <= 0.0:
			return lerpf(p.y, q.y, (z - p.z) / (q.z - p.z))
	return points[-1].y

static func _collide(root: StaticBody3D, at: Vector3, size: Vector3, basis: Basis = Basis.IDENTITY) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var col := CollisionShape3D.new()
	col.shape = shape
	col.transform = Transform3D(basis, at)
	root.add_child(col)

# A block pierced along Z by the road archway: solid up to `top`.
static func _pierced_block(b: Builder, root: StaticBody3D, mat: Material, trim: Material, z: float, width: float, depth: float, top: float) -> void:
	var spring := ARCH_TOP - ARCH_HALF
	var side_w := width * 0.5 - ARCH_HALF
	for side in [-1.0, 1.0]:
		var c := Vector3(side * (ARCH_HALF + side_w * 0.5), ARCH_TOP * 0.5, z)
		b.box(mat, c, Vector3(side_w, ARCH_TOP, depth))
		_collide(root, c, Vector3(side_w, ARCH_TOP, depth))
	b.box(mat, Vector3(0, (ARCH_TOP + top) * 0.5, z), Vector3(width, top - ARCH_TOP, depth))
	_collide(root, Vector3(0, (ARCH_TOP + top) * 0.5, z), Vector3(width, top - ARCH_TOP, depth))
	const N := 24
	for i in range(N):
		var a0 := PI * i / N
		var a1 := PI * (i + 1) / N
		var p0 := Vector3(-cos(a0) * ARCH_HALF, spring + sin(a0) * ARCH_HALF, 0)
		var p1 := Vector3(-cos(a1) * ARCH_HALF, spring + sin(a1) * ARCH_HALF, 0)
		for face in [-1.0, 1.0]:
			var zf := Vector3(0, 0, z + face * depth * 0.5)
			b.quad(mat, p0 + zf, p1 + zf, Vector3(p1.x, ARCH_TOP, 0) + zf, Vector3(p0.x, ARCH_TOP, 0) + zf, Vector3(0, 0, face))
			# Molded arch ring standing proud of the wall
			var out0 := (p0 - Vector3(0, spring, 0)).normalized()
			var out1 := (p1 - Vector3(0, spring, 0)).normalized()
			var fz := Vector3(0, 0, z + face * (depth * 0.5 + 0.35))
			b.quad(trim, p0 + fz, p1 + fz, p1 + out1 * 0.9 + fz, p0 + out0 * 0.9 + fz, Vector3(0, 0, face))
			b.quad(trim, p0 + out0 * 0.9 + fz, p1 + out1 * 0.9 + fz, p1 + out1 * 0.9 + zf, p0 + out0 * 0.9 + zf, out0)
			b.quad(trim, p0 + fz, p1 + fz, p1 + zf, p0 + zf, -out0)
		var za := Vector3(0, 0, z - depth * 0.5)
		var zb := Vector3(0, 0, z + depth * 0.5)
		b.quad(mat, p0 + za, p1 + za, p1 + zb, p0 + zb, Vector3(0, spring, 0) - (p0 + p1) * 0.5)
		var x_mid := (p0.x + p1.x) * 0.5
		var low := minf(p0.y, p1.y)
		_collide(root, Vector3(x_mid, (low + ARCH_TOP) * 0.5 + 0.1, z), Vector3(absf(p1.x - p0.x), maxf(ARCH_TOP - low, 0.05), depth))

# Pointed Gothic window on a wall: n = outward, w x h, sill center at `at`.
static func _window(b: Builder, m: Dictionary, at: Vector3, n: Vector3, w: float, h: float) -> void:
	var r := Vector3.UP.cross(n)
	var bas := Basis(r, Vector3.UP, n)
	b.box(m["glass"], at + Vector3(0, h * 0.5, 0) + n * 0.03, Vector3(w, h, 0.1), bas)
	var peak := at + Vector3(0, h + w * 0.62, 0) + n * 0.08
	b.quad(m["glass"], at + r * w * 0.5 + Vector3(0, h, 0) + n * 0.08, peak, peak, at - r * w * 0.5 + Vector3(0, h, 0) + n * 0.08, n)
	for side in [-1.0, 1.0]:
		var edge: Vector3 = at + r * side * (w * 0.5 + 0.12)
		b.box(m["trim"], edge + Vector3(0, h * 0.5, 0) + n * 0.16, Vector3(0.26, h, 0.34), bas)
		b.beam(m["trim"], edge + Vector3(0, h, 0) + n * 0.16, peak + Vector3(0, 0.12, 0) + n * 0.08, Vector2(0.34, 0.26), n)
	b.box(m["trim"], at + n * 0.22, Vector3(w + 0.8, 0.28, 0.5), bas)
	b.box(m["trim"], at + Vector3(0, h * 0.5, 0) + n * 0.10, Vector3(0.12, h, 0.14), bas)
	b.box(m["trim"], at + Vector3(0, h * 0.62, 0) + n * 0.10, Vector3(w, 0.12, 0.14), bas)

static func _turret(b: Builder, m: Dictionary, x: float, z: float, r: float, from: float, to: float, spire: float, gilded: bool = true) -> void:
	b.cylinder(m["stone"], Vector3(x, from, z), Vector3(x, to, z), r, -1.0, 8)
	var y := from + 11.0
	while y < to - 2.0:
		b.cylinder(m["trim"], Vector3(x, y, z), Vector3(x, y + 0.55, z), r + 0.28, -1.0, 8)
		y += 8.2
	b.cylinder(m["trim"], Vector3(x, to - 0.8, z), Vector3(x, to, z), r + 0.15, r + 0.6, 8)
	b.cylinder(m["stone"], Vector3(x, to, z), Vector3(x, to + 1.3, z), r + 0.45, -1.0, 8)
	b.cylinder(m["slate"], Vector3(x, to + 1.3, z), Vector3(x, to + 1.3 + spire, z), r + 0.2, 0.10, 8)
	for i in range(8):
		var a := TAU * (i + 0.5) / 8.0
		var d := Vector3(cos(a), 0, sin(a))
		b.cylinder(m["trim"], Vector3(x, to + 1.2, z) + d * (r + 0.35), Vector3(x, to + 2.7, z) + d * (r + 0.35), 0.20, 0.03, 5)
		if i % 2 == 0:
			var yy := from + 13.0
			while yy < to - 4.0:
				b.box(m["glass"], Vector3(x, yy + 1.1, z) + d.rotated(Vector3.UP, PI / 8.0) * (r * 0.93), Vector3(0.38, 2.2, 0.2), Basis(Vector3.UP, atan2(d.rotated(Vector3.UP, PI / 8.0).x, d.rotated(Vector3.UP, PI / 8.0).z)))
				yy += 8.2
	if gilded:
		b.cylinder(m["gold"], Vector3(x, to + 1.2 + spire, z), Vector3(x, to + 3.0 + spire, z), 0.09, 0.04, 5)
		b.box(m["gold"], Vector3(x, to + 2.3 + spire, z), Vector3(0.7, 0.12, 0.12))

static func _tower(b: Builder, root: StaticBody3D, z: float, m: Dictionary) -> void:
	# River pier with pointed cutwaters, kept below the road deck
	var pier := []
	for level in [[-9.0, 1.0], [6.0, 0.0], [6.9, 0.7]]:
		var g: float = level[1]
		pier.append([
			Vector3(-29.0 - g, level[0], z), Vector3(-17.0, level[0], z + 10.5 + g), Vector3(17.0, level[0], z + 10.5 + g),
			Vector3(29.0 + g, level[0], z), Vector3(17.0, level[0], z - 10.5 - g), Vector3(-17.0, level[0], z - 10.5 - g)])
	for i in range(2):
		for k in range(6):
			var p0: Vector3 = pier[i][k]
			var p1: Vector3 = pier[i][(k + 1) % 6]
			var mid := (p0 + p1) * 0.5 - Vector3(0, 0, z)
			b.quad(m["granite"], p0, p1, pier[i + 1][(k + 1) % 6], pier[i + 1][k], Vector3(mid.x * 0.3, 0, mid.z))
	var top: Array = pier[2]
	b.quad(m["granite"], top[1], top[2], top[4], top[5], Vector3.UP)
	b.quad(m["granite"], top[0], top[1], top[5], top[5], Vector3.UP)
	b.quad(m["granite"], top[2], top[3], top[4], top[4], Vector3.UP)
	_collide(root, Vector3(0, -1.05, z), Vector3(46.0, 15.9, 21.0))

	_pierced_block(b, root, m["stone"], m["trim"], z, WIDTH, DEPTH, WALLS_TOP)
	var hx := WIDTH * 0.5
	var hz := DEPTH * 0.5
	# Buttress strips and string courses divide the walls into storeys.
	for y in [ARCH_TOP + 1.6, 27.8, 36.4, 45.0, WALLS_TOP - 0.4]:
		b.box(m["trim"], Vector3(0, y, z), Vector3(WIDTH + 0.9, 0.55, DEPTH + 0.9))
	for face in [-1.0, 1.0]:
		var n := Vector3(0, 0, face)
		for x in [-3.9, 3.9]:
			b.box(m["stone"], Vector3(x, 36.0, z + face * hz), Vector3(1.0, 31.0, 1.0))
		for level in [[20.8, 5.0], [29.6, 4.7], [38.2, 4.6]]:
			for x in [-6.6, -1.35, 1.35, 6.6]:
				_window(b, m, Vector3(x, level[0], z + face * hz), n, 1.7, level[1] - 1.3)
		_window(b, m, Vector3(0, 46.3, z + face * hz), n, 2.0, 2.6)
		for x in [-6.4, 6.4]:
			_window(b, m, Vector3(x, 46.3, z + face * hz), n, 1.3, 2.2)
		# Stone gable over the middle bay
		var gz: float = z + face * (hz - 0.2)
		b.box(m["stone"], Vector3(0, WALLS_TOP + 1.6, gz), Vector3(7.6, 3.2, 1.0))
		b.quad(m["stone"], Vector3(-3.8, WALLS_TOP + 3.2, gz + face * 0.5), Vector3(3.8, WALLS_TOP + 3.2, gz + face * 0.5), Vector3(0, WALLS_TOP + 8.4, gz + face * 0.5), Vector3(0, WALLS_TOP + 8.4, gz + face * 0.5), n)
		b.quad(m["stone"], Vector3(-3.8, WALLS_TOP + 3.2, gz - face * 0.5), Vector3(3.8, WALLS_TOP + 3.2, gz - face * 0.5), Vector3(0, WALLS_TOP + 8.4, gz - face * 0.5), Vector3(0, WALLS_TOP + 8.4, gz - face * 0.5), -n)
		for s in [-1.0, 1.0]:
			b.beam(m["trim"], Vector3(s * 4.0, WALLS_TOP + 3.1, gz), Vector3(0, WALLS_TOP + 8.7, gz), Vector2(1.3, 0.4), n)
			b.cylinder(m["trim"], Vector3(s * 3.9, WALLS_TOP + 2.6, gz), Vector3(s * 3.9, WALLS_TOP + 6.2, gz), 0.42, 0.05, 6)
		_window(b, m, Vector3(0, WALLS_TOP + 1.2, gz + face * 0.5), n, 2.2, 2.6)
		b.cylinder(m["gold"], Vector3(0, WALLS_TOP + 8.4, gz), Vector3(0, WALLS_TOP + 10.0, gz), 0.10, 0.04, 5)
		# Crenellated parapet
		for k in range(9):
			var x := (k - 4) * 2.2
			if absf(x) > 4.0:
				b.box(m["trim"], Vector3(x, WALLS_TOP + 0.6, z + face * hz), Vector3(1.2, 1.2, 0.5))
	for face in [-1.0, 1.0]:
		var n := Vector3(face, 0, 0)
		for level in [[12.0, 4.6], [20.8, 5.0], [29.6, 4.7], [38.2, 4.6]]:
			for dz in [-2.6, 0.0, 2.6]:
				_window(b, m, Vector3(face * hx, level[0], z + dz), n, 1.5, level[1] - 1.3)
		_window(b, m, Vector3(face * hx, 46.3, z), n, 1.8, 2.5)
		for k in range(5):
			b.box(m["trim"], Vector3(face * hx, WALLS_TOP + 0.6, z + (k - 2) * 2.2), Vector3(0.5, 1.2, 1.2))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_turret(b, m, sx * hx, z + sz * hz, 1.95, 6.9, WALLS_TOP + 2.0, 8.8)
			_collide(root, Vector3(sx * hx, (6.9 + WALLS_TOP + 4.0) * 0.5, z + sz * hz), Vector3(3.6, WALLS_TOP - 2.9, 3.6))
	# Steep hipped roof with a flat iron-crested ridge
	var e := [Vector3(-hx + 0.8, WALLS_TOP, z - hz + 0.6), Vector3(hx - 0.8, WALLS_TOP, z - hz + 0.6), Vector3(hx - 0.8, WALLS_TOP, z + hz - 0.6), Vector3(-hx + 0.8, WALLS_TOP, z + hz - 0.6)]
	var ry := TOWER_HEIGHT - 1.2
	var r := [Vector3(-4.6, ry, z - 1.1), Vector3(4.6, ry, z - 1.1), Vector3(4.6, ry, z + 1.1), Vector3(-4.6, ry, z + 1.1)]
	for k in range(4):
		var j := (k + 1) % 4
		var out: Vector3 = (e[k] + e[j]) * 0.5 - Vector3(0, WALLS_TOP, z)
		b.quad(m["slate"], e[k], e[j], r[j], r[k], out + Vector3(0, 3, 0))
	b.quad(m["slate"], r[0], r[1], r[2], r[3], Vector3.UP)
	for face in [-1.0, 1.0]:
		b.box(m["gold"], Vector3(0, ry + 0.35, z + face * 1.1), Vector3(9.4, 0.12, 0.12))
		for k in range(11):
			b.box(m["gold"], Vector3((k - 5) * 0.92, ry + 0.45, z + face * 1.1), Vector3(0.09, 0.9, 0.09))
	_collide(root, Vector3(0, WALLS_TOP + 5.0, z), Vector3(WIDTH * 0.72, 10.0, DEPTH * 0.6))

static func _lattice(b: Builder, m: Dictionary, x: float, z0: float, z1: float, y0: float, y1: float, bay: float) -> void:
	var n := maxi(int(round(absf(z1 - z0) / bay)), 1)
	for i in range(n):
		var a := lerpf(z0, z1, i / float(n))
		var c := lerpf(z0, z1, (i + 1) / float(n))
		b.beam(m["white"], Vector3(x, y0, a), Vector3(x, y1, c), Vector2(0.16, 0.28), Vector3.RIGHT)
		b.beam(m["white"], Vector3(x, y1, a), Vector3(x, y0, c), Vector2(0.16, 0.28), Vector3.RIGHT)
		b.box(m["blue"], Vector3(x, (y0 + y1) * 0.5, a), Vector3(0.34, y1 - y0, 0.34))

static func _walkways(b: Builder, root: StaticBody3D, span: float, m: Dictionary) -> void:
	var z0 := DEPTH * 0.5 - 0.5
	var z1 := span - DEPTH * 0.5 + 0.5
	var length := z1 - z0
	var mid := (z0 + z1) * 0.5
	for side in [-1.0, 1.0]:
		var x: float = side * 7.0
		b.box(m["blue"], Vector3(x, WALKWAY_HEIGHT - 2.3, mid), Vector3(4.0, 0.7, length))
		b.box(m["blue"], Vector3(x, WALKWAY_HEIGHT + 2.1, mid), Vector3(4.4, 0.6, length))
		b.box(m["slate"], Vector3(x, WALKWAY_HEIGHT + 2.55, mid), Vector3(3.4, 0.35, length))
		b.box(m["glass"], Vector3(x, WALKWAY_HEIGHT, mid), Vector3(3.2, 3.9, length))
		for edge in [-1.0, 1.0]:
			_lattice(b, m, x + edge * 1.85, z0, z1, WALKWAY_HEIGHT - 2.0, WALKWAY_HEIGHT + 1.9, 4.0)
		_collide(root, Vector3(x, WALKWAY_HEIGHT, mid), Vector3(4.2, 5.4, length))

static func _railing(b: Builder, m: Dictionary, x: float, z0: float, z1: float, y: float) -> void:
	var mid := (z0 + z1) * 0.5
	var length := absf(z1 - z0)
	b.box(m["blue"], Vector3(x, y + 1.25, mid), Vector3(0.30, 0.16, length))
	b.box(m["blue"], Vector3(x, y + 0.15, mid), Vector3(0.34, 0.30, length))
	var n := int(length / 2.0)
	for i in range(n + 1):
		var z := lerpf(z0, z1, i / float(n))
		b.box(m["blue"], Vector3(x, y + 0.7, z), Vector3(0.24, 1.3, 0.24))
		if i < n:
			var c := z + (z1 - z0) / n * 0.5
			b.box(m["white"], Vector3(x, y + 0.72, c), Vector3(0.10, 0.80, 1.45))
			b.box(m["red"], Vector3(x, y + 0.72, c), Vector3(0.14, 0.34, 0.34), Basis(Vector3.RIGHT, PI * 0.25))

static func _deck(b: Builder, root: StaticBody3D, span: float, m: Dictionary) -> void:
	var z0 := -SIDE_SPAN
	var z1 := span + SIDE_SPAN
	var mid := (z0 + z1) * 0.5
	var length := z1 - z0
	var top := DECK_HEIGHT + DECK_THICKNESS * 0.5
	b.box(m["blue"], Vector3(0, DECK_HEIGHT + 0.7, mid), Vector3(DECK_WIDTH + 0.6, 1.3, length))
	b.box(m["asphalt"], Vector3(0, top + 0.04, mid), Vector3(11.4, 0.20, length))
	for side in [-1.0, 1.0]:
		b.box(m["trim"], Vector3(side * 7.35, top + 0.12, mid), Vector3(3.3, 0.34, length))
		for part in [[z0, -DEPTH * 0.5 - 0.4], [DEPTH * 0.5 + 0.4, span - DEPTH * 0.5 - 0.4], [span + DEPTH * 0.5 + 0.4, z1]]:
			_railing(b, m, side * (DECK_WIDTH * 0.5 + 0.1), part[0], part[1], top + 0.1)
	var z := z0
	while z < z1:  # center line dashes
		b.box(m["white"], Vector3(0, top + 0.15, z + 1.5), Vector3(0.14, 0.02, 2.6))
		z += 7.0
	# Bascule girders: deep at the towers, thin where the leaves meet
	var a := DEPTH * 0.5
	var c := span - DEPTH * 0.5
	const N := 14
	for x in [-8.3, -2.8, 2.8, 8.3]:
		for i in range(N):
			var za := lerpf(a, c, i / float(N))
			var zb := lerpf(a, c, (i + 1) / float(N))
			var ya := DECK_HEIGHT - 0.4 - 4.4 * pow(absf(i / float(N) * 2.0 - 1.0), 2.0)
			var yb := DECK_HEIGHT - 0.4 - 4.4 * pow(absf((i + 1) / float(N) * 2.0 - 1.0), 2.0)
			b.beam(m["blue"], Vector3(x, ya, za), Vector3(x, yb, zb), Vector2(0.6, 0.5))
			b.box(m["blue"], Vector3(x, (ya + DECK_HEIGHT) * 0.5, za), Vector3(0.35, DECK_HEIGHT - ya + 0.2, 0.35))
			b.beam(m["blue"], Vector3(x, ya, za), Vector3(x, DECK_HEIGHT, zb), Vector2(0.3, 0.3))
	for part in [[z0, -DEPTH * 0.5], [span + DEPTH * 0.5, z1]]:
		for x in [-8.6, 8.6]:
			b.box(m["blue"], Vector3(x, DECK_HEIGHT - 0.7, (part[0] + part[1]) * 0.5), Vector3(0.7, 1.8, part[1] - part[0]))
	_collide(root, Vector3(0, DECK_HEIGHT, mid), Vector3(DECK_WIDTH + 0.6, DECK_THICKNESS, length))
	for side in [-1.0, 1.0]:
		_collide(root, Vector3(side * (DECK_WIDTH * 0.5 + 0.1), top + 0.7, mid), Vector3(0.4, 1.4, length))

# Height of the suspension chain, s = 0 at the tower .. 1 at the abutment:
# down to a low point near the bank, then up to the abutment tower.
static func _chain_y(s: float) -> float:
	const LOW := 0.70
	const LOW_Y := 13.6
	if s < LOW:
		return LOW_Y + (WALKWAY_HEIGHT - 2.5 - LOW_Y) * pow(1.0 - s / LOW, 1.75)
	return LOW_Y + 7.4 * pow((s - LOW) / (1.0 - LOW), 1.6)

static func _chain(b: Builder, x: float, z_tower: float, dir: float, m: Dictionary) -> void:
	const N := 26
	for i in range(N):
		var s0 := i / float(N)
		var s1 := (i + 1) / float(N)
		var za := z_tower + dir * (DEPTH * 0.5 + s0 * (SIDE_SPAN - DEPTH * 0.5 - 3.0))
		var zb := z_tower + dir * (DEPTH * 0.5 + s1 * (SIDE_SPAN - DEPTH * 0.5 - 3.0))
		var ya := _chain_y(s0)
		var yb := _chain_y(s1)
		# Two chords, deepest in the middle of the long link
		var da := 0.7 + 3.4 * sin(clampf(s0 / 0.70, 0.0, 1.0) * PI)
		var db := 0.7 + 3.4 * sin(clampf(s1 / 0.70, 0.0, 1.0) * PI)
		b.beam(m["blue"], Vector3(x, ya, za), Vector3(x, yb, zb), Vector2(0.75, 0.55))
		b.beam(m["blue"], Vector3(x, ya + da, za), Vector3(x, yb + db, zb), Vector2(0.75, 0.55))
		b.beam(m["white"], Vector3(x, ya, za), Vector3(x, yb + db, zb), Vector2(0.22, 0.30))
		b.beam(m["white"], Vector3(x, ya + da, za), Vector3(x, yb, zb), Vector2(0.22, 0.30))
		if ya > DECK_HEIGHT + 2.6:
			b.box(m["blue"], Vector3(x, (ya + DECK_HEIGHT) * 0.5, za), Vector3(0.17, ya - DECK_HEIGHT, 0.17))
		b.box(m["blue"], Vector3(x * 0.93, DECK_HEIGHT + 0.6, za), Vector3(absf(x) * 0.18, 0.5, 0.5))

static func _abutment(b: Builder, root: StaticBody3D, z: float, m: Dictionary) -> void:
	const H := 23.0
	const D := 8.0
	const W := 24.0
	_pierced_block(b, root, m["stone"], m["trim"], z, W, D, H)
	b.box(m["granite"], Vector3(0, -1.0, z), Vector3(W + 5.0, 16.0, D + 5.0))
	_collide(root, Vector3(0, -1.0, z), Vector3(W + 5.0, 16.0, D + 5.0))
	for y in [ARCH_TOP + 1.4, H - 0.3]:
		b.box(m["trim"], Vector3(0, y, z), Vector3(W + 0.8, 0.5, D + 0.8))
	for face in [-1.0, 1.0]:
		for x in [-7.5, -2.5, 2.5, 7.5]:
			_window(b, m, Vector3(x, 20.0, z + face * D * 0.5), Vector3(0, 0, face), 1.2, 1.2)
		for k in range(11):
			b.box(m["trim"], Vector3((k - 5) * 2.0, H + 0.5, z + face * D * 0.5), Vector3(1.1, 1.0, 0.5))
	var e := [Vector3(-W * 0.44, H, z - D * 0.40), Vector3(W * 0.44, H, z - D * 0.40), Vector3(W * 0.44, H, z + D * 0.40), Vector3(-W * 0.44, H, z + D * 0.40)]
	var r := [Vector3(-W * 0.30, H + 4.6, z), Vector3(W * 0.30, H + 4.6, z)]
	b.quad(m["slate"], e[0], e[1], r[1], r[0], Vector3(0, 1, -1))
	b.quad(m["slate"], e[2], e[3], r[0], r[1], Vector3(0, 1, 1))
	b.quad(m["slate"], e[1], e[2], r[1], r[1], Vector3(1, 0.5, 0))
	b.quad(m["slate"], e[3], e[0], r[0], r[0], Vector3(-1, 0.5, 0))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_turret(b, m, sx * W * 0.5, z + sz * D * 0.5, 1.25, 6.9, H + 1.0, 4.6)

# Approach road: ramps down to street level, runs on through the town and
# passes under a railway viaduct. Returns the road surface points.
static func _approach(b: Builder, root: StaticBody3D, z0: float, dir: float, m: Dictionary, ground: Callable) -> Array:
	const STEP := 20.0
	var n := int(APPROACH / STEP)
	# Elevation data is bumpy; the road follows a smoothed version of it.
	var level := PackedFloat32Array()
	for i in range(n + 1):
		var highest := 0.6
		for k in range(-2, 3):
			for x in [-8.0, 0.0, 8.0]:
				highest = maxf(highest, ground.call(Vector3(x, 0, z0 + dir * (i + k * 0.5) * STEP)))
		level.append(highest)
	for pass_no in range(4):
		var next := level.duplicate()
		for i in range(1, n):
			next[i] = maxf((level[i - 1] + level[i] * 2.0 + level[i + 1]) * 0.25, level[i] - 0.25)
		level = next
	var top0 := DECK_HEIGHT + DECK_THICKNESS * 0.5 + 0.14
	var points := [Vector3(0, top0, z0)]
	for i in range(1, n + 1):
		var t := smoothstep(0.0, 1.0, i * STEP / RAMP)
		points.append(Vector3(0, maxf(lerpf(top0, level[i] + 0.35, t), level[i] + 0.35), z0 + dir * i * STEP))
	for i in range(n):
		var a: Vector3 = points[i]
		var c: Vector3 = points[i + 1]
		var ga: float = ground.call(a)
		var gc: float = ground.call(c)
		var low := minf(ga, gc) - 3.0
		b.beam(m["asphalt"], a - Vector3(0, 0.1, 0), c - Vector3(0, 0.1, 0), Vector2(11.4, 0.2))
		var raised := maxf(a.y - ga, c.y - gc) > 1.6
		var up := Vector3(0, 0.1, 0)
		for side in [-1.0, 1.0]:
			var x0 := Vector3(side * 5.7, 0, 0)
			var x1 := Vector3(side * 9.6, 0, 0)
			b.quad(m["trim"], a + x0 + up, a + x1 + up, c + x1 + up, c + x0 + up, Vector3.UP)
			b.quad(m["trim"], a + x0 + up, c + x0 + up, c + x0 - up * 2.0, a + x0 - up * 2.0, Vector3(-side, 0, 0))
			var wall := Vector3(0, 1.2 if raised else 0.1, 0)
			b.quad(m["stone"], a + x1 + wall, c + x1 + wall, Vector3(c.x + x1.x, low, c.z), Vector3(a.x + x1.x, low, a.z), Vector3(side, 0, 0))
			if raised:
				var inner := Vector3(side * 9.2, 0, 0)
				b.quad(m["stone"], a + inner + wall, c + inner + wall, c + inner, a + inner, Vector3(-side, 0, 0))
				b.quad(m["trim"], a + x1 + wall, c + x1 + wall, c + inner + wall, a + inner + wall, Vector3.UP)
			if i % 2 == 0:  # street lamps
				var foot := a + Vector3(side * 8.8, 0.1, dir * 6.0)
				b.cylinder(m["iron"], foot, foot + Vector3(0, 5.2, 0), 0.10, 0.06, 6)
				b.cylinder(m["white"], foot + Vector3(0, 5.2, 0), foot + Vector3(0, 5.8, 0), 0.22, 0.28, 6)
				b.cylinder(m["iron"], foot + Vector3(0, 5.8, 0), foot + Vector3(0, 6.1, 0), 0.32, 0.04, 6)
		for k in range(3):
			var p := a.lerp(c, (k + 0.3) / 3.0)
			var q := a.lerp(c, (k + 0.7) / 3.0)
			b.beam(m["white"], p + Vector3(0, 0.02, 0), q + Vector3(0, 0.02, 0), Vector2(0.14, 0.03))
		var h := maxf(maxf(a.y, c.y) - low, 0.5)
		_collide(root, Vector3(0, minf(a.y, c.y) - h * 0.5 + 0.1, (a.z + c.z) * 0.5), Vector3(19.2, h, STEP))
	_viaduct(b, root, points[-1], dir, m, ground)
	return points

# A long brick railway viaduct across the road, which vanishes into its arch.
static func _viaduct(b: Builder, root: StaticBody3D, at: Vector3, dir: float, m: Dictionary, ground: Callable) -> void:
	const H := 10.5
	const D := 22.0
	const PIER := 11.0
	var road := at.y
	var top := road + H
	var zf := at.z
	var zm := zf + dir * D * 0.5
	Builder.tunnel(b, root, zf - dir * 0.2, dir, road, 10.6, 7.0, D, m["brick"])
	for side in [-1.0, 1.0]:
		var x: float = side * 12.0
		while absf(x) < VIADUCT_HALF:
			var c: float = x + side * PIER * 0.5
			var base: float = ground.call(Vector3(c, 0, zm)) - 4.0
			b.box(m["brick"], Vector3(c, (top + base) * 0.5, zm), Vector3(PIER, top - base, D))
			_collide(root, Vector3(c, (top + base) * 0.5, zm), Vector3(PIER, top - base, D))
			# Bricked-up and shuttered arches, as under every London viaduct
			for face in [-1.0, 1.0]:
				var z: float = zm + face * (D * 0.5 + 0.04)
				var floor_y: float = maxf(ground.call(Vector3(c, 0, z + face * 2.0)), 0.5)
				b.box(m["iron"], Vector3(c, floor_y + 2.2, z), Vector3(7.0, 4.4, 0.12))
				for k in range(8):
					var a0 := PI * k / 8.0
					var a1 := PI * (k + 1) / 8.0
					var p0 := Vector3(c - cos(a0) * 3.5, floor_y + 4.4 + sin(a0) * 2.4, z + face * 0.06)
					var p1 := Vector3(c - cos(a1) * 3.5, floor_y + 4.4 + sin(a1) * 2.4, z + face * 0.06)
					b.quad(m["iron"], p0, p1, Vector3(c, floor_y + 4.4, z + face * 0.06), Vector3(c, floor_y + 4.4, z + face * 0.06), Vector3(0, 0, face))
					b.beam(m["stone"], p0, p1, Vector2(0.35, 0.5), Vector3(0, 0, face))
				b.box(m["brick"], Vector3(c + side * PIER * 0.5, (top + base) * 0.5, z + face * 0.25), Vector3(1.3, top - base, 0.7))
			x += side * PIER
	for face in [-1.0, 1.0]:
		b.box(m["stone"], Vector3(0, top + 0.1, zm + face * D * 0.5), Vector3(VIADUCT_HALF * 2.0, 0.5, 0.9))
		b.box(m["brick"], Vector3(0, top + 0.9, zm + face * D * 0.5), Vector3(VIADUCT_HALF * 2.0, 1.3, 0.5))
	b.box(m["brick"], Vector3(0, road + 8.6, zm), Vector3(26.0, 3.6, D))
	b.box(m["ballast"], Vector3(0, top - 0.1, zm), Vector3(VIADUCT_HALF * 2.0, 0.5, D - 0.6))
	for track in [-5.2, 5.2]:
		for rail in [-0.72, 0.72]:
			b.box(m["iron"], Vector3(0, top + 0.28, zm + track + rail), Vector3(VIADUCT_HALF * 2.0, 0.16, 0.08))
	_collide(root, Vector3(0, top, zm), Vector3(VIADUCT_HALF * 2.0, 1.6, D))
