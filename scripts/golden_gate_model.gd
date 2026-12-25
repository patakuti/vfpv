extends RefCounted

# Golden Gate Bridge. Local axes: X across, Y up (0 = sea level), Z from the
# south tower (z = 0) to the north tower (z = span).
# Confirmed real dimensions (Golden Gate Bridge Highway and Transportation
# District official stats): tower height above water 227m, main span 1280m
# (the measured tower-to-tower distance is used instead), side span 343m,
# main cable diameter 0.92m, suspender spacing 15.2m, roadway width 19m,
# clearance 67m, cables 27.4m apart. Leg sections, the setbacks of the
# towers, strut and truss dimensions are estimates from photographs. The
# cable sag (143m) comes from secondary sources only.

const Builder = preload("res://scripts/structure_builder.gd")
const Traffic = preload("res://scripts/traffic.gd")

const TOWER_HEIGHT: float = 227.0
const SIDE_SPAN: float = 343.0
const DECK_HEIGHT: float = 67.0
const DECK_WIDTH: float = 19.0
const DECK_THICKNESS: float = 3.0
const CABLE_SPACING: float = 27.4
const CABLE_RADIUS: float = 0.46
const CABLE_SAG: float = 143.0
const SUSPENDER_SPACING: float = 15.2
const TRUSS_DEPTH: float = 7.6

# Leg section by height: [from y, across, along], stepping back at each strut
const LEG_STEPS: Array = [[13.0, 9.6, 15.5], [72.0, 8.4, 13.0], [112.0, 7.6, 11.4], [150.0, 6.8, 9.9], [184.0, 6.1, 8.6]]

# ground: (Vector3 local point) -> terrain height there
static func build(root: StaticBody3D, span: float, yaw: float, ground: Callable) -> void:
	var opts := {"yaw": yaw, "roughness": 0.55, "worn_color": Color(0.48, 0.22, 0.13), "wear": 0.35}
	var orange := Builder.material(Builder.Kind.STEEL, Color(0.76, 0.29, 0.17), opts.merged({"block": Vector2(1.9, 3.3)}))
	var thin := Builder.material(Builder.Kind.PAINT, Color(0.72, 0.27, 0.16), opts)
	var concrete := Builder.material(Builder.Kind.CONCRETE, Color(0.56, 0.54, 0.50), {"yaw": yaw, "roughness": 0.92, "wear": 0.6, "worn_color": Color(0.36, 0.34, 0.31), "tide": 2.2})
	var asphalt := Builder.material(Builder.Kind.ASPHALT, Color(0.25, 0.25, 0.255), {"yaw": yaw, "roughness": 0.93, "wear": 0.25, "worn_color": Color(0.33, 0.32, 0.31)})
	var paint := Builder.material(Builder.Kind.PAINT, Color(0.86, 0.85, 0.80), {"yaw": yaw, "wear": 0.5, "worn_color": Color(0.4, 0.4, 0.4)})
	var yellow := Builder.material(Builder.Kind.PAINT, Color(0.85, 0.62, 0.12), {"yaw": yaw, "wear": 0.3, "worn_color": Color(0.4, 0.4, 0.4)})
	var barrier := Builder.material(Builder.Kind.CONCRETE, Color(0.62, 0.60, 0.55), {"yaw": yaw, "roughness": 0.85, "wear": 0.5, "worn_color": Color(0.33, 0.32, 0.30)})
	var b := Builder.new()

	for z in [0.0, span]:
		_tower(b, root, z, orange, thin, concrete)
	for side in [-1.0, 1.0]:
		_cables(b, side * CABLE_SPACING * 0.5, span, orange, thin)
	var ends := [-SIDE_SPAN, span + SIDE_SPAN]
	_deck(b, root, ends[0], ends[1], orange, thin, asphalt, paint)
	var south := _approach(b, root, ends[0], -1.0, concrete, asphalt, paint, ground)
	var north := _approach(b, root, ends[1], 1.0, concrete, asphalt, paint, ground)
	_median(b, root, south, north, barrier, yellow)
	b.commit(root)

	var lanes := []
	# Right-hand traffic; +X is west, so northbound (+Z) keeps to -X. Lanes run
	# from behind one tunnel's dark end to behind the other's.
	for i in range(3):
		var x := 1.75 + i * 3.1
		lanes.append([Vector3(x, DECK_HEIGHT + 1.72, north), Vector3(x, DECK_HEIGHT + 1.72, south), 21.0 - i, 62.0])
		lanes.append([Vector3(-x, DECK_HEIGHT + 1.72, south), Vector3(-x, DECK_HEIGHT + 1.72, north), 21.0 - i, 55.0])
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	Traffic.instantiate(root, Traffic.buffers(lanes, rng, 0.0, true), AABB(Vector3(-12, 60, south), Vector3(24, 15, north - south)))

static func _collide(root: StaticBody3D, at: Vector3, size: Vector3, basis: Basis = Basis.IDENTITY) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var col := CollisionShape3D.new()
	col.shape = shape
	col.transform = Transform3D(basis, at)
	root.add_child(col)

static func _tower(b: Builder, root: StaticBody3D, z: float, steel: Material, thin: Material, concrete: Material) -> void:
	# Oval concrete pier
	var rings := []
	for y in [-14.0, 9.0, 11.5, 13.0]:
		var pts := []
		var grow: float = 0.0 if y < 10.0 else (1.0 if y < 12.0 else -0.5)
		for i in range(32):
			var a := TAU * i / 32.0
			pts.append(Vector3(cos(a) * (28.0 + grow), y, z - sin(a) * (14.0 + grow)))
		rings.append(pts)
	b.loft(concrete, rings)
	_collide(root, Vector3(0, -0.5, z), Vector3(46.0, 27.0, 25.0))

	var half := CABLE_SPACING * 0.5
	for side in [-1.0, 1.0]:
		for i in range(LEG_STEPS.size()):
			var step: Array = LEG_STEPS[i]
			var top: float = LEG_STEPS[i + 1][0] if i + 1 < LEG_STEPS.size() else TOWER_HEIGHT - 4.0
			var h: float = top - step[0]
			var c := Vector3(side * half, step[0] + h * 0.5, z)
			var w: float = step[1]
			var d: float = step[2]
			# A cruciform bundle of cells gives the fluted Art Deco outline.
			b.box(steel, c, Vector3(w * 0.72, h, d))
			b.box(steel, c, Vector3(w, h - 0.8, d * 0.70))
			b.box(steel, c, Vector3(w * 0.88, h - 0.4, d * 0.87))
			for k in [-1.0, 1.0]:
				b.box(steel, c + Vector3(0, 0, k * d * 0.5), Vector3(w * 0.26, h - 1.4, 0.7))
				b.box(steel, c + Vector3(k * w * 0.5, 0, 0), Vector3(0.6, h - 1.4, d * 0.26))
			b.box(steel, Vector3(side * half, top - 0.35, z), Vector3(w + 0.5, 0.7, d + 0.5))
			_collide(root, c, Vector3(w, h, d))
		# Saddle housing on top
		b.box(steel, Vector3(side * half, TOWER_HEIGHT - 2.6, z), Vector3(4.6, 3.4, 7.0))
		b.box(steel, Vector3(side * half, TOWER_HEIGHT - 0.6, z), Vector3(3.2, 1.6, 5.0))
		b.cylinder(thin, Vector3(side * half, TOWER_HEIGHT, z), Vector3(side * half, TOWER_HEIGHT + 5.0, z), 0.10, 0.06, 6)

	# Portal struts above the roadway: deep panels with stepped haunches
	for strut in [[112.0, 13.5, 9.0], [150.0, 12.0, 8.0], [184.0, 10.5, 7.0], [TOWER_HEIGHT - 9.0, 9.0, 6.4]]:
		var y: float = strut[0]
		var h: float = strut[1]
		var d: float = strut[2]
		b.box(steel, Vector3(0, y, z), Vector3(CABLE_SPACING - 6.0, h, d * 0.72))
		b.box(steel, Vector3(0, y + h * 0.5 - 0.6, z), Vector3(CABLE_SPACING - 6.0, 1.2, d * 0.86))
		b.box(steel, Vector3(0, y - h * 0.5 + 0.6, z), Vector3(CABLE_SPACING - 6.0, 1.2, d * 0.86))
		for face in [-1.0, 1.0]:
			for k in range(9):  # vertical fluting
				b.box(steel, Vector3((k - 4) * 2.15, y, z + face * d * 0.37), Vector3(0.75, h - 2.8, 0.5))
		for side in [-1.0, 1.0]:
			for k in range(3):
				b.box(steel, Vector3(side * (half - 4.2 - k * 1.15), y - h * 0.5 - 1.6 + k * 0.6, z), Vector3(1.4, 3.6 - k * 1.1, d * 0.66))
		_collide(root, Vector3(0, y, z), Vector3(CABLE_SPACING, h, d * 0.8))

	# X-bracing below the deck
	for panel in [[14.0, 36.0], [36.0, 58.0]]:
		for face in [-1.0, 1.0]:
			var zf: float = z + face * 5.2
			var x := half - 3.6
			b.beam(steel, Vector3(-x, panel[0], zf), Vector3(x, panel[1], zf), Vector2(1.3, 1.9), Vector3.BACK)
			b.beam(steel, Vector3(x, panel[0], zf), Vector3(-x, panel[1], zf), Vector2(1.2, 1.8), Vector3.BACK)
			b.box(steel, Vector3(0, panel[1], zf), Vector3(CABLE_SPACING - 6.0, 2.2, 1.6))

static func _cable_y(z: float, span: float) -> float:
	var top := TOWER_HEIGHT - 0.5
	if z >= 0.0 and z <= span:
		var t := z / span
		return top - 4.0 * CABLE_SAG * t * (1.0 - t)
	# Side spans run to the anchorages, meeting the deck at their far ends.
	var s := (-z if z < 0.0 else z - span) / SIDE_SPAN
	return lerpf(top, DECK_HEIGHT + 3.0, s) - 4.0 * 10.0 * s * (1.0 - s)

static func _cables(b: Builder, x: float, span: float, steel: Material, thin: Material) -> void:
	var from := -SIDE_SPAN
	var to := span + SIDE_SPAN
	var rings := []
	var n := 150
	for i in range(n + 1):
		var z := lerpf(from, to, i / float(n))
		rings.append(Builder.ring(Vector3(x, _cable_y(z, span), z), Vector3.BACK, CABLE_RADIUS, 10))
	b.loft(steel, rings)
	# Hand ropes for the maintenance walk along the cable
	for side in [-0.55, 0.55]:
		for i in range(n):
			var z0 := lerpf(from, to, i / float(n))
			var z1 := lerpf(from, to, (i + 1) / float(n))
			b.beam(thin, Vector3(x + side, _cable_y(z0, span) + 1.5, z0), Vector3(x + side, _cable_y(z1, span) + 1.5, z1), Vector2(0.05, 0.05))
	var z := from + SUSPENDER_SPACING
	while z < to:
		if absf(z) > 9.0 and absf(z - span) > 9.0:
			var y := _cable_y(z, span)
			b.cylinder(steel, Vector3(x, y, z - 0.45), Vector3(x, y, z + 0.45), CABLE_RADIUS * 1.35, -1.0, 10)
			for dz in [-0.26, 0.26]:
				b.box(thin, Vector3(x, (y + DECK_HEIGHT) * 0.5, z + dz), Vector3(0.13, y - DECK_HEIGHT, 0.13))
		z += SUSPENDER_SPACING

static func _deck(b: Builder, root: StaticBody3D, from: float, to: float, steel: Material, thin: Material, asphalt: Material, paint: Material) -> void:
	var mid := (from + to) * 0.5
	var length := to - from
	var top := DECK_HEIGHT + DECK_THICKNESS * 0.5
	var bottom := DECK_HEIGHT - TRUSS_DEPTH
	var half := CABLE_SPACING * 0.5
	b.box(steel, Vector3(0, DECK_HEIGHT + 0.9, mid), Vector3(CABLE_SPACING, 1.0, length))
	b.box(asphalt, Vector3(0, top + 0.08, mid), Vector3(DECK_WIDTH, 0.20, length))
	for side in [-1.0, 1.0]:
		b.box(steel, Vector3(side * (DECK_WIDTH * 0.5 + 0.2), top + 0.35, mid), Vector3(0.4, 0.8, length))
		# Sidewalk with its railing
		b.box(asphalt, Vector3(side * (DECK_WIDTH * 0.5 + 1.9), top + 0.10, mid), Vector3(3.0, 0.25, length))
		b.box(thin, Vector3(side * (half - 0.35), top + 1.45, mid), Vector3(0.16, 0.14, length))
		b.box(thin, Vector3(side * (half - 0.35), top + 0.45, mid), Vector3(0.10, 0.10, length))
		# Stiffening truss
		for y in [DECK_HEIGHT + 0.9, bottom]:
			b.box(steel, Vector3(side * half, y, mid), Vector3(0.95, 1.05, length))
	var panel := SUSPENDER_SPACING * 0.5
	var i := 0
	var z := from
	while z < to - 0.1:
		var z1 := minf(z + panel, to)
		for side in [-1.0, 1.0]:
			var x: float = side * half
			b.beam(steel, Vector3(x, bottom if i % 2 == 0 else DECK_HEIGHT + 0.6, z), Vector3(x, DECK_HEIGHT + 0.6 if i % 2 == 0 else bottom, z1), Vector2(0.55, 0.5))
			b.box(steel, Vector3(x, (DECK_HEIGHT + bottom) * 0.5, z), Vector3(0.42, TRUSS_DEPTH, 0.42))
			for k in range(4):  # railing posts
				b.box(thin, Vector3(side * (half - 0.35), top + 0.75, z + k * panel * 0.25), Vector3(0.09, 1.4, 0.09))
		# Floor beam and lateral bracing
		b.box(steel, Vector3(0, DECK_HEIGHT - 0.4, z), Vector3(CABLE_SPACING, 1.8, 0.5))
		b.box(steel, Vector3(0, bottom, z), Vector3(CABLE_SPACING, 0.6, 0.6))
		if i % 2 == 0:
			b.beam(steel, Vector3(-half, bottom, z), Vector3(half, bottom, z1), Vector2(0.45, 0.45))
		# Lane markings
		if i % 2 == 0:
			for x in [-6.4, -3.2, 3.2, 6.4]:
				b.box(paint, Vector3(x, top + 0.19, z + 1.5), Vector3(0.14, 0.02, 3.0))
		z = z1
		i += 1
	# Lamp standards, 150 ft apart
	z = from + 12.0
	while z < to:
		for side in [-1.0, 1.0]:
			var x: float = side * (DECK_WIDTH * 0.5 + 0.5)
			b.box(thin, Vector3(x, top + 4.6, z), Vector3(0.22, 9.2, 0.22))
			b.beam(thin, Vector3(x, top + 9.0, z), Vector3(x - side * 2.4, top + 9.5, z), Vector2(0.14, 0.14))
			b.box(thin, Vector3(x - side * 2.6, top + 9.45, z), Vector3(0.9, 0.24, 0.36))
		z += 45.7
	_collide(root, Vector3(0, (top + bottom) * 0.5, mid), Vector3(CABLE_SPACING, top - bottom, length))

# The movable barrier that has separated the two directions since 2015: a
# chain of 0.3 m wide steel-clad concrete blocks, 0.8 m high.
static func _median(b: Builder, root: StaticBody3D, from: float, to: float, barrier: Material, yellow: Material) -> void:
	const PITCH := 1.5
	var y := DECK_HEIGHT + 1.68
	var z := from
	while z < to:
		# The T-shaped top is what the transfer machine grabs.
		b.box(barrier, Vector3(0, y + 0.30, z + PITCH * 0.5), Vector3(0.30, 0.60, PITCH - 0.05))
		b.box(barrier, Vector3(0, y + 0.72, z + PITCH * 0.5), Vector3(0.36, 0.20, PITCH - 0.05))
		z += PITCH
	for x in [-0.42, 0.42]:
		b.box(yellow, Vector3(x, y + 0.02, (from + to) * 0.5), Vector3(0.11, 0.02, to - from))
	_collide(root, Vector3(0, y + 0.41, (from + to) * 0.5), Vector3(0.36, 0.82, to - from))

# Concrete pylon and viaduct from the end of the suspended deck to the hill,
# where the road disappears into a tunnel. The real road curves away on the
# surface; the tunnels stand in for the ones it reaches further on. Returns
# the z where traffic starts or ends, out of sight inside the tunnel.
static func _approach(b: Builder, root: StaticBody3D, z0: float, dir: float, concrete: Material, asphalt: Material, paint: Material, ground: Callable) -> float:
	for side in [-1.0, 1.0]:
		var x: float = side * (CABLE_SPACING * 0.5)
		var base: float = maxf(ground.call(Vector3(x, 0, z0)), -8.0) - 3.0
		var top := DECK_HEIGHT + 14.0
		b.box(concrete, Vector3(x, (base + top) * 0.5, z0), Vector3(5.2, top - base, 11.0))
		b.box(concrete, Vector3(x, (base + top) * 0.5 - 1.5, z0), Vector3(6.4, top - base - 3.0, 8.0))
		_collide(root, Vector3(x, (base + top) * 0.5, z0), Vector3(6.4, top - base, 11.0))
	const BAY := 26.0
	var deck_y := DECK_HEIGHT + 0.9
	var mouth := z0
	for i in range(34):
		var za := z0 + dir * i * BAY
		var zb := za + dir * BAY
		var g: float = ground.call(Vector3(0, 0, zb))
		b.box(concrete, Vector3(0, deck_y - 0.6, (za + zb) * 0.5), Vector3(DECK_WIDTH + 6.0, 2.2, BAY + 0.05))
		b.box(asphalt, Vector3(0, deck_y + 0.68, (za + zb) * 0.5), Vector3(DECK_WIDTH, 0.20, BAY + 0.05))
		for x in [-6.4, -3.2, 3.2, 6.4]:
			for k in [0.25, 0.75]:
				b.box(paint, Vector3(x, deck_y + 0.79, lerpf(za, zb, k)), Vector3(0.14, 0.02, 3.4))
		for side in [-1.0, 1.0]:
			b.box(concrete, Vector3(side * (DECK_WIDTH * 0.5 + 2.8), deck_y + 1.0, (za + zb) * 0.5), Vector3(0.35, 1.1, BAY + 0.05))
		_collide(root, Vector3(0, deck_y - 0.3, (za + zb) * 0.5), Vector3(DECK_WIDTH + 6.0, 2.8, BAY))
		mouth = zb
		if ground.call(Vector3(0, 0, zb + dir * BAY)) > deck_y - 0.5:
			break  # the road has reached the hillside
		if g > deck_y - 3.0:
			continue
		for x in [-8.0, 8.0]:
			b.box(concrete, Vector3(x, (deck_y + g) * 0.5 - 2.5, zb), Vector3(2.4, deck_y - g + 3.0, 2.0))
			_collide(root, Vector3(x, (deck_y + g) * 0.5 - 2.5, zb), Vector3(2.4, deck_y - g + 3.0, 2.0))
		b.box(concrete, Vector3(0, deck_y - 2.6, zb), Vector3(22.0, 2.0, 2.4))
	return Builder.tunnel(b, root, mouth, dir, deck_y + 0.7, DECK_WIDTH * 0.5 + 0.8, 7.5, 70.0, concrete)
