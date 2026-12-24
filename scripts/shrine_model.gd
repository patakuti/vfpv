extends RefCounted

# Itsukushima Shrine: halls on stilts over the tidal flat, facing the
# O-torii, and the five-storied pagoda on the hill behind. The positions are
# approximate and the layout is simplified from photographs and plans; only
# the pagoda's height (27.6m) is a published figure.
# Local axes: +Z toward the torii, X across, y = 0 at sea level.

const Builder = preload("res://scripts/structure_builder.gd")

const FLOOR: float = 2.7
const PAGODA_HEIGHT: float = 27.6

static func _materials(yaw: float) -> Dictionary:
	return {
		"red": Builder.material(Builder.Kind.TIMBER, Color(0.80, 0.27, 0.14), {"yaw": yaw, "worn_color": Color(0.50, 0.32, 0.24), "wear": 0.3, "roughness": 0.6, "tide": 0.7}),
		"bark": Builder.material(Builder.Kind.ROOFING, Color(0.31, 0.25, 0.20), {"yaw": yaw, "worn_color": Color(0.30, 0.31, 0.22), "wear": 0.5, "roughness": 0.96}),
		"white": Builder.material(Builder.Kind.PAINT, Color(0.86, 0.84, 0.78), {"yaw": yaw, "wear": 0.2, "roughness": 0.9}),
		"green": Builder.material(Builder.Kind.PAINT, Color(0.20, 0.33, 0.24), {"yaw": yaw, "wear": 0.2, "roughness": 0.7}),
		"plank": Builder.material(Builder.Kind.TIMBER, Color(0.52, 0.45, 0.37), {"yaw": yaw, "worn_color": Color(0.38, 0.34, 0.30), "wear": 0.7, "roughness": 0.9}),
		"gold": Builder.material(Builder.Kind.PAINT, Color(0.80, 0.62, 0.28), {"roughness": 0.35, "metallic": 0.8, "wear": 0.2}),
		"stone": Builder.material(Builder.Kind.STONE, Color(0.52, 0.50, 0.46), {"yaw": yaw, "roughness": 0.95, "tide": 0.8}),
	}

static func build(root: StaticBody3D, yaw: float) -> void:
	var m := _materials(yaw)
	var b := Builder.new()
	# Halls from back to front: main sanctuary, offering hall, purification
	# hall, then the open dance stage reaching out toward the torii
	_hall(b, root, m, Vector3(0, 0, -34), Vector2(30, 15), 5.4, 8.2, true)
	_hall(b, root, m, Vector3(0, 0, -17), Vector2(26, 13), 5.0, 6.6, false)
	_hall(b, root, m, Vector3(0, 0, 0), Vector2(22, 15), 4.8, 6.4, false)
	_deck(b, root, m, Vector3(0, 0, 20), Vector2(30, 24))
	_deck(b, root, m, Vector3(0, 0, 40), Vector2(5, 17))
	b.box(m["red"], Vector3(0, FLOOR + 0.35, 20), Vector3(8.0, 0.5, 7.0))  # raised stage
	for side in [-1.0, 1.0]:
		_hall(b, root, m, Vector3(side * 21, 0, 18), Vector2(8, 11), 3.6, 3.4, false)
		_lantern(b, m, Vector3(side * 1.6, FLOOR, 47.0))
	# Covered corridors winding away on both sides
	_corridor(b, root, m, Vector3(-11, 0, 2), Vector3(-44, 0, 2))
	_corridor(b, root, m, Vector3(-44, 0, 2), Vector3(-44, 0, -24))
	_corridor(b, root, m, Vector3(-44, 0, -24), Vector3(-74, 0, -24))
	_corridor(b, root, m, Vector3(11, 0, 2), Vector3(40, 0, 2))
	_corridor(b, root, m, Vector3(40, 0, 2), Vector3(40, 0, -20))
	_corridor(b, root, m, Vector3(40, 0, -20), Vector3(66, 0, -20))
	b.commit(root)

static func _collide(root: StaticBody3D, at: Vector3, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position = at
	root.add_child(col)

static func _deck(b: Builder, root: StaticBody3D, m: Dictionary, c: Vector3, size: Vector2) -> void:
	b.box(m["plank"], Vector3(c.x, FLOOR - 0.12, c.z), Vector3(size.x, 0.24, size.y))
	b.box(m["red"], Vector3(c.x, FLOOR - 0.42, c.z), Vector3(size.x - 0.3, 0.36, size.y - 0.3))
	_posts(b, m, c, size - Vector2.ONE * 0.8, -2.5, FLOOR - 0.5, 3.0, 0.20)
	_railing(b, m, c, size)
	_collide(root, Vector3(c.x, FLOOR - 0.6, c.z), Vector3(size.x, 1.2, size.y))

static func _railing(b: Builder, m: Dictionary, c: Vector3, size: Vector2) -> void:
	for y in [0.45, 0.95]:
		for s in [-1.0, 1.0]:
			b.box(m["red"], Vector3(c.x + s * size.x * 0.5, FLOOR + y, c.z), Vector3(0.10, 0.10, size.y))
	for s in [-1.0, 1.0]:
		var n := int(size.y / 2.0)
		for i in range(n + 1):
			b.box(m["red"], Vector3(c.x + s * size.x * 0.5, FLOOR + 0.5, c.z - size.y * 0.5 + i * size.y / n), Vector3(0.14, 1.1, 0.14))

# Posts around the rim and through the middle of a rectangle
static func _posts(b: Builder, m: Dictionary, c: Vector3, size: Vector2, from: float, to: float, pitch: float, r: float, rim_only: bool = false) -> void:
	var nx := maxi(int(round(size.x / pitch)), 1)
	var nz := maxi(int(round(size.y / pitch)), 1)
	for i in range(nx + 1):
		for k in range(nz + 1):
			if rim_only and i > 0 and i < nx and k > 0 and k < nz:
				continue
			var p := Vector3(c.x - size.x * 0.5 + size.x * i / nx, 0, c.z - size.y * 0.5 + size.y * k / nz)
			b.cylinder(m["red"], p + Vector3(0, from, 0), p + Vector3(0, to, 0), r, -1.0, 8, false)

static func _hall(b: Builder, root: StaticBody3D, m: Dictionary, c: Vector3, size: Vector2, wall: float, roof: float, closed: bool) -> void:
	_deck(b, root, m, c, size + Vector2(3.0, 3.0))
	_posts(b, m, c, size, FLOOR, FLOOR + wall, 3.2, 0.24, true)
	var top := FLOOR + wall
	b.box(m["red"], Vector3(c.x, top - 0.2, c.z), Vector3(size.x + 0.5, 0.45, size.y + 0.5))
	b.box(m["white"], Vector3(c.x, top - 0.75, c.z), Vector3(size.x + 0.1, 0.7, size.y + 0.1))
	b.box(m["red"], Vector3(c.x, top - 1.2, c.z), Vector3(size.x + 0.3, 0.25, size.y + 0.3))
	if closed:
		b.box(m["white"], Vector3(c.x, FLOOR + wall * 0.5, c.z), Vector3(size.x - 0.3, wall, size.y - 0.3))
		for i in range(int(size.x / 3.2)):  # latticed doors in the front
			b.box(m["green"], Vector3(c.x - size.x * 0.5 + (i + 0.5) * 3.2, FLOOR + 1.5, c.z + size.y * 0.5), Vector3(2.4, 2.9, 0.2))
		_collide(root, Vector3(c.x, FLOOR + wall * 0.5, c.z), Vector3(size.x, wall, size.y))
	else:
		# Hanging lanterns between the posts
		for i in range(int(size.x / 3.2)):
			var x := c.x - size.x * 0.5 + (i + 0.5) * 3.2
			b.cylinder(m["gold"], Vector3(x, top - 2.1, c.z + size.y * 0.5), Vector3(x, top - 1.45, c.z + size.y * 0.5), 0.20, 0.14, 6)
	_roof(b, m, Vector3(c.x, top, c.z), size + Vector2(5.0, 5.0), roof)
	_collide(root, Vector3(c.x, top + roof * 0.25, c.z), Vector3(size.x + 4.0, roof * 0.5, size.y + 4.0))
	_collide(root, Vector3(c.x, top + roof * 0.7, c.z), Vector3(size.x * 0.75, roof * 0.4, size.y * 0.35))

# Hip-and-gable roof with concave slopes, ridge along X
static func _roof(b: Builder, m: Dictionary, c: Vector3, eave: Vector2, h: float, ridge: bool = true) -> void:
	const BREAK := 0.42  # share of the height taken by the hipped skirt
	var half := eave * 0.5
	var inset := half.y * 0.42
	var prev := []
	const N := 5
	for i in range(N + 1):
		var t := i / float(N)
		var y := h * BREAK * (t * 0.55 + t * t * 0.45)
		var x := half.x - inset * t
		var z := half.y - inset * t
		var lift := 0.55 * (1.0 - t) * (1.0 - t)  # corners turn up
		var ring := [Vector3(-x, y + lift, -z), Vector3(0, y, -z), Vector3(x, y + lift, -z), Vector3(x, y, 0), Vector3(x, y + lift, z), Vector3(0, y, z), Vector3(-x, y + lift, z), Vector3(-x, y, 0)]
		if i > 0:
			for k in range(8):
				var j := (k + 1) % 8
				var out: Vector3 = (ring[k] + ring[j]) * Vector3(1, 0, 1)
				b.quad(m["bark"], c + prev[k], c + prev[j], c + ring[j], c + ring[k], out.normalized() + Vector3.UP)
		else:
			for k in range(8):
				var j := (k + 1) % 8
				var out: Vector3 = (ring[k] + ring[j]) * Vector3(1, 0, 1)
				b.quad(m["bark"], c + ring[k], c + ring[j], c + ring[j] - Vector3(0, 0.45, 0), c + ring[k] - Vector3(0, 0.45, 0), out)
				b.quad(m["red"], c + ring[k] - Vector3(0, 0.45, 0), c + ring[j] - Vector3(0, 0.45, 0), c + ring[j] * Vector3(0.7, 0, 0.7), c + ring[k] * Vector3(0.7, 0, 0.7), Vector3.DOWN)
		prev = ring
	var gx := half.x - inset
	var gz := half.y - inset
	var last_z := gz
	var last_y := h * BREAK
	for i in range(1, N + 1):
		var t := i / float(N)
		var y := h * (BREAK + (1.0 - BREAK) * (t * 0.6 + t * t * 0.4))
		var z := gz * (1.0 - t)
		for s in [-1.0, 1.0]:
			b.quad(m["bark"], c + Vector3(-gx - 0.5, last_y, s * last_z), c + Vector3(gx + 0.5, last_y, s * last_z), c + Vector3(gx + 0.5, y, s * z), c + Vector3(-gx - 0.5, y, s * z), Vector3(0, 1, s))
			for e in [-1.0, 1.0]:
				b.quad(m["white"], c + Vector3(e * gx * 0.97, last_y, s * last_z), c + Vector3(e * gx * 0.97, last_y, 0), c + Vector3(e * gx * 0.97, y, 0), c + Vector3(e * gx * 0.97, y, s * z), Vector3(e, 0, 0))
				b.beam(m["red"], c + Vector3(e * (gx + 0.4), last_y - 0.1, s * last_z), c + Vector3(e * (gx + 0.4), y - 0.1, s * z), Vector2(0.14, 0.45))
		last_z = z
		last_y = y
	if ridge:
		b.box(m["bark"], c + Vector3(0, h + 0.25, 0), Vector3(gx * 2.0 + 1.4, 0.7, 0.7))

static func _corridor(b: Builder, root: StaticBody3D, m: Dictionary, from: Vector3, to: Vector3) -> void:
	const W := 4.4
	const WALL := 3.0
	var c := (from + to) * 0.5
	var along_x := absf(to.x - from.x) > absf(to.z - from.z)
	var length := from.distance_to(to) + W
	var size := Vector2(length, W) if along_x else Vector2(W, length)
	_deck(b, root, m, c, size)
	_posts(b, m, c, size - Vector2.ONE * 0.5, FLOOR, FLOOR + WALL, 2.7, 0.16, true)
	var top := FLOOR + WALL
	b.box(m["red"], Vector3(c.x, top, c.z), Vector3(size.x, 0.3, size.y))
	var u := Vector3(1, 0, 0) if along_x else Vector3(0, 0, 1)
	var v := Vector3(0, 0, 1) if along_x else Vector3(1, 0, 0)
	var at := Vector3(c.x, top, c.z)
	for s in [-1.0, 1.0]:
		var eave: Vector3 = v * s * (W * 0.5 + 1.0) + Vector3(0, 0.05, 0)
		var mid: Vector3 = v * s * (W * 0.28) + Vector3(0, 0.95, 0)
		var ridge := Vector3(0, 2.1, 0)
		var e := u * (length * 0.5 + 0.5)
		b.quad(m["bark"], at + eave - e, at + eave + e, at + mid + e, at + mid - e, v * s + Vector3.UP)
		b.quad(m["bark"], at + mid - e, at + mid + e, at + ridge + e, at + ridge - e, v * s + Vector3.UP)
		b.quad(m["bark"], at + eave - e, at + eave + e, at + eave + e - Vector3(0, 0.25, 0), at + eave - e - Vector3(0, 0.25, 0), v * s)
		b.quad(m["red"], at + eave - e - Vector3(0, 0.25, 0), at + eave + e - Vector3(0, 0.25, 0), at + e, at - e, Vector3.DOWN)
	b.box(m["bark"], at + Vector3(0, 2.2, 0), Vector3(length, 0.35, 0.45) if along_x else Vector3(0.45, 0.35, length))
	_collide(root, at + Vector3(0, 0.7, 0), Vector3(size.x, 1.7, size.y))

static func _lantern(b: Builder, m: Dictionary, at: Vector3) -> void:
	b.cylinder(m["gold"], at, at + Vector3(0, 1.6, 0), 0.16, -1.0, 8)
	b.cylinder(m["gold"], at + Vector3(0, 1.6, 0), at + Vector3(0, 2.3, 0), 0.42, 0.36, 6)
	b.cylinder(m["gold"], at + Vector3(0, 2.3, 0), at + Vector3(0, 2.7, 0), 0.60, 0.06, 6)

# Base center at the root's origin
static func build_pagoda(root: StaticBody3D, yaw: float) -> void:
	var m := _materials(yaw)
	var b := Builder.new()
	b.box(m["stone"], Vector3(0, -1.6, 0), Vector3(9.5, 4.6, 9.5))
	var y := 0.7
	for i in range(5):
		var w := 5.6 - i * 0.55
		var h := 2.35 - i * 0.12
		b.box(m["white"], Vector3(0, y + h * 0.5, 0), Vector3(w - 0.2, h, w - 0.2))
		_posts(b, m, Vector3.ZERO, Vector2(w, w), y, y + h, w / 3.0, 0.15, true)
		for face in range(4):
			var turn := Basis(Vector3.UP, face * PI * 0.5)
			b.box(m["green"], turn * Vector3(0, y + h * 0.45, w * 0.5), Vector3(w * 0.28, h * 0.8, 0.12), turn)
			b.box(m["red"], turn * Vector3(0, y + 0.55, w * 0.5 + 0.55), Vector3(w + 1.1, 0.10, 0.10), turn)
			b.box(m["red"], turn * Vector3(0, y + h - 0.1, w * 0.5 + 0.1), Vector3(w + 0.6, 0.35, 0.3), turn)
		b.box(m["red"], Vector3(0, y + 0.05, 0), Vector3(w + 1.2, 0.14, w + 1.2))
		_pagoda_roof(b, m, y + h, w + 5.0, 1.75 if i < 4 else 2.6)
		y += h + (1.35 if i < 4 else 2.4)
	# Finial with its nine rings
	b.cylinder(m["gold"], Vector3(0, y, 0), Vector3(0, PAGODA_HEIGHT, 0), 0.10, 0.05, 6)
	for k in range(9):
		b.cylinder(m["gold"], Vector3(0, y + 1.2 + k * 0.42, 0), Vector3(0, y + 1.28 + k * 0.42, 0), 0.52 - k * 0.025, -1.0, 12)
	b.commit(root)
	_collide(root, Vector3(0, y * 0.5, 0), Vector3(7.0, y, 7.0))

static func _pagoda_roof(b: Builder, m: Dictionary, y: float, eave: float, h: float) -> void:
	const N := 4
	var prev := []
	for i in range(N + 1):
		var t := i / float(N)
		var r := lerpf(eave * 0.5, eave * 0.16, t)
		var yy := y + h * (t * 0.45 + t * t * 0.55)
		var lift := 0.50 * pow(1.0 - t, 2.0)
		var ring := []
		for k in range(4):
			var a := PI * 0.25 + k * PI * 0.5
			ring.append(Vector3(signf(cos(a)) * r, yy + lift, signf(sin(a)) * r))
			var a2 := a + PI * 0.25
			ring.append(Vector3(roundf(cos(a2)) * r, yy, roundf(sin(a2)) * r))
		for k in range(8):
			var j := (k + 1) % 8
			var out: Vector3 = ((ring[k] + ring[j]) * Vector3(1, 0, 1)).normalized()
			if i > 0:
				b.quad(m["bark"], prev[k], prev[j], ring[j], ring[k], out + Vector3.UP)
			else:
				b.quad(m["bark"], ring[k], ring[j], ring[j] - Vector3(0, 0.28, 0), ring[k] - Vector3(0, 0.28, 0), out)
				b.quad(m["red"], ring[k] - Vector3(0, 0.28, 0), ring[j] - Vector3(0, 0.28, 0), Vector3(ring[j].x * 0.5, y, ring[j].z * 0.5), Vector3(ring[k].x * 0.5, y, ring[k].z * 0.5), Vector3.DOWN)
		prev = ring
