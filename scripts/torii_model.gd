extends RefCounted

# O-torii of Itsukushima Shrine. Confirmed real dimensions (see
# https://www.miyajima.or.jp/sightseeing/ss_ootorii.html and the 桁行/梁間
# figures reported alongside it): overall height 16.6m, main-pillar
# center-to-center span 10.939m, support-leg center-to-center depth 9.394m,
# main pillar circumference 9.9m (-> ~3.15m diameter), top beam (kasagi)
# length 24.2m. Beam thicknesses and support-leg diameter are not published;
# they are proportional estimates typical of ryobu-style torii. The main
# pillars are whole camphor trunks, hence their uneven outline.

const Builder = preload("res://scripts/structure_builder.gd")

const MAIN_SPAN: float = 10.939
const SUPPORT_DEPTH: float = 9.394
const MAIN_DIAMETER: float = 3.15
const SUPPORT_DIAMETER: float = 1.2
const PILLAR_HEIGHT: float = 13.6
const SUPPORT_HEIGHT: float = 9.6
const KASAGI_LENGTH: float = 24.2
const FOOT: float = -2.5  # carried below the water surface onto the sea bed

static func build(root: StaticBody3D) -> void:
	var lacquer := Builder.material(Builder.Kind.TIMBER, Color(0.80, 0.27, 0.13), {"worn_color": Color(0.50, 0.33, 0.24), "wear": 0.55, "roughness": 0.55, "tide": 1.7})
	var bark := Builder.material(Builder.Kind.ROOFING, Color(0.27, 0.22, 0.18), {"worn_color": Color(0.36, 0.37, 0.27), "wear": 0.6, "roughness": 0.95})
	var black := Builder.material(Builder.Kind.PAINT, Color(0.10, 0.09, 0.09), {"roughness": 0.45, "wear": 0.2})
	var gold := Builder.material(Builder.Kind.PAINT, Color(0.86, 0.66, 0.27), {"roughness": 0.32, "metallic": 0.85, "wear": 0.15})
	var plaque := Builder.material(Builder.Kind.PAINT, Color(0.10, 0.17, 0.33), {"roughness": 0.4, "wear": 0.1})
	var white := Builder.material(Builder.Kind.PAINT, Color(0.88, 0.86, 0.80), {"roughness": 0.8, "wear": 0.3})
	var b := Builder.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 12
	var half := MAIN_SPAN * 0.5

	for side in [-1.0, 1.0]:
		# Main pillar: root flare, uneven trunk, slight lean inward
		var rings := []
		var lump := [rng.randf() * TAU, rng.randf() * TAU]
		for k in range(15):
			var t := k / 14.0
			var y := lerpf(FOOT, PILLAR_HEIGHT, t)
			var radius := MAIN_DIAMETER * 0.5 * (lerpf(1.06, 0.80, t) + 0.34 * exp(-maxf(y + 0.6, 0.0) * 0.75))
			var pts := []
			for i in range(28):
				var a := TAU * i / 28.0
				var wobble := 1.0 + 0.040 * sin(a * 3.0 + lump[0] + t * 2.0) + 0.030 * sin(a * 5.0 + lump[1] - t * 3.0) \
					+ 0.10 * exp(-maxf(y + 0.6, 0.0) * 0.8) * sin(a * 6.0 + lump[1])
				pts.append(Vector3(side * (half - 0.16 * t) + cos(a) * radius * wobble, y, -sin(a) * radius * wobble))
			rings.append(pts)
		b.loft(lacquer, rings)
		b.cylinder(black, Vector3(side * (half - 0.16), PILLAR_HEIGHT - 0.35, 0), Vector3(side * (half - 0.16), PILLAR_HEIGHT + 0.05, 0), MAIN_DIAMETER * 0.43, -1.0, 28)

		# Support legs with their own small roofs, tied through the pillar
		for depth in [-1.0, 1.0]:
			var foot := Vector3(side * half, FOOT, depth * (SUPPORT_DEPTH * 0.5 + 0.12))
			var top := Vector3(side * half, SUPPORT_HEIGHT, depth * (SUPPORT_DEPTH * 0.5 - 0.10))
			b.cylinder(lacquer, foot, top, SUPPORT_DIAMETER * 0.56, SUPPORT_DIAMETER * 0.46, 18)
			b.cylinder(black, top - Vector3(0, 0.25, 0), top + Vector3(0, 0.12, 0), SUPPORT_DIAMETER * 0.52, -1.0, 18)
			_small_roof(b, bark, lacquer, top + Vector3(0, 0.12, 0))
		for y in [2.6, 7.5]:
			var reach := SUPPORT_DEPTH * 0.5 + 1.25
			b.box(lacquer, Vector3(side * half, y, 0), Vector3(0.42, 0.72, reach * 2.0))
			for depth in [-1.0, 1.0]:
				b.box(white, Vector3(side * half, y, depth * (reach + 0.02)), Vector3(0.43, 0.73, 0.05))
				# Wedges driven in beside each leg
				b.box(black, Vector3(side * half, y + 0.42, depth * (SUPPORT_DEPTH * 0.5 - 0.72)), Vector3(0.30, 0.14, 0.5))
				b.box(black, Vector3(side * half, y + 0.42, depth * (MAIN_DIAMETER * 0.5 + 0.18)), Vector3(0.30, 0.14, 0.5))

	# Tie beam through both pillars
	const NUKI_Y := 9.6
	var nuki := half + 3.1
	b.box(lacquer, Vector3(0, NUKI_Y, 0), Vector3(nuki * 2.0, 1.15, 0.72))
	for side in [-1.0, 1.0]:
		b.box(white, Vector3(side * (nuki + 0.02), NUKI_Y, 0), Vector3(0.05, 1.16, 0.73))
		for inner in [-1.0, 1.0]:
			b.box(black, Vector3(side * half + inner * (MAIN_DIAMETER * 0.5 + 0.10), NUKI_Y + 0.67, 0), Vector3(0.7, 0.20, 0.5))
	# Strut and the plaque, one on each face
	b.box(lacquer, Vector3(0, 11.9, 0), Vector3(1.0, 3.6, 0.55))
	for face in [-1.0, 1.0]:
		b.box(gold, Vector3(0, 11.75, face * 0.52), Vector3(1.75, 2.75, 0.22))
		b.box(plaque, Vector3(0, 11.75, face * 0.60), Vector3(1.32, 2.30, 0.16))
		for k in range(4):  # the four characters of the shrine's name
			var y := 12.6 - k * 0.56
			b.box(gold, Vector3(0, y, face * 0.69), Vector3(0.40, 0.07, 0.03))
			b.box(gold, Vector3(0, y - 0.12, face * 0.69), Vector3(0.08, 0.34, 0.03))
			b.box(gold, Vector3(0, y - 0.26, face * 0.69), Vector3(0.50, 0.06, 0.03))

	# Lintels rise toward their ends; the upper one is roofed with bark.
	_curved_beam(b, lacquer, 10.6, PILLAR_HEIGHT, 0.95, 0.72, 0.80, 0.0)
	_curved_beam(b, lacquer, 11.5, PILLAR_HEIGHT + 0.95, 0.85, 0.95, 1.10, 0.35)
	_curved_beam(b, bark, KASAGI_LENGTH * 0.5, PILLAR_HEIGHT + 1.80, 0.55, 1.75, 1.35, 0.45)
	_curved_beam(b, bark, KASAGI_LENGTH * 0.5 - 0.1, PILLAR_HEIGHT + 2.35, 0.32, 1.10, 0.28, 0.45)
	for side in [-1.0, 1.0]:
		# Gilded crests on the lintel ends (sun east, moon west)
		var x: float = side * 11.55
		b.cylinder(gold, Vector3(x, PILLAR_HEIGHT + 1.38 + _lift(11.5), 0), Vector3(x + side * 0.14, PILLAR_HEIGHT + 1.38 + _lift(11.5), 0), 0.30, -1.0, 20)
	b.commit(root)

	# Only shapes a drone can meaningfully hit; the opening stays free.
	for side in [-1.0, 1.0]:
		_collide(root, Vector3(side * half, (PILLAR_HEIGHT + FOOT) * 0.5, 0), Vector3(MAIN_DIAMETER * 0.86, PILLAR_HEIGHT - FOOT, MAIN_DIAMETER * 0.86))
		for depth in [-1.0, 1.0]:
			_collide(root, Vector3(side * half, (SUPPORT_HEIGHT + FOOT) * 0.5, depth * SUPPORT_DEPTH * 0.5), Vector3(SUPPORT_DIAMETER * 0.9, SUPPORT_HEIGHT - FOOT, SUPPORT_DIAMETER * 0.9))
	_collide(root, Vector3(0, NUKI_Y, 0), Vector3(nuki * 2.0, 1.15, 0.72))
	_collide(root, Vector3(0, 11.9, 0), Vector3(1.75, 3.6, 1.3))
	_collide(root, Vector3(0, PILLAR_HEIGHT + 1.35, 0), Vector3(KASAGI_LENGTH, 2.7, 2.2))

static func _collide(root: StaticBody3D, at: Vector3, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position = at
	root.add_child(col)

static func _lift(x: float) -> float:
	return 0.75 * pow(absf(x) / 12.1, 2.6)

# A beam along X; w0/w1 = half widths at its bottom and top, flare = how far
# the ends lean outward over its height.
static func _curved_beam(b: Builder, mat: Material, half: float, y: float, height: float, w0: float, w1: float, flare: float) -> void:
	const N := 16
	var prev := []
	for i in range(N + 1):
		var t := i / float(N) * 2.0 - 1.0
		var x := t * half
		var lift := _lift(x)
		var xt := x + t * flare
		var cur := [Vector3(x, y + lift, -w0), Vector3(x, y + lift, w0), Vector3(xt, y + height + lift, w1), Vector3(xt, y + height + lift, -w1)]
		if i > 0:
			b.quad(mat, prev[0], prev[1], cur[1], cur[0], Vector3.DOWN)
			b.quad(mat, prev[1], prev[2], cur[2], cur[1], Vector3.BACK)
			b.quad(mat, prev[2], prev[3], cur[3], cur[2], Vector3.UP)
			b.quad(mat, prev[3], prev[0], cur[0], cur[3], Vector3.FORWARD)
		if i == 0 or i == N:
			b.quad(mat, cur[0], cur[1], cur[2], cur[3], Vector3(signf(t), 0, 0))
		prev = cur

static func _small_roof(b: Builder, bark: Material, wood: Material, at: Vector3) -> void:
	b.box(wood, at + Vector3(0, 0.12, 0), Vector3(2.0, 0.24, 1.5))
	for s in [-1.0, 1.0]:
		var eave := Vector3(0, 0.22, s * 1.15)
		var ridge := Vector3(0, 0.92, 0)
		var x := Vector3(1.35, 0, 0)
		b.quad(bark, at + eave - x, at + eave + x, at + ridge + x, at + ridge - x, Vector3(0, 1, s))
		b.quad(bark, at + eave - x, at + eave + x, at + eave + x - Vector3(0, 0.16, 0), at + eave - x - Vector3(0, 0.16, 0), Vector3(0, 0, s))
		b.quad(wood, at + eave - x - Vector3(0, 0.16, 0), at + eave + x - Vector3(0, 0.16, 0), at + ridge + x - Vector3(0, 0.3, 0), at + ridge - x - Vector3(0, 0.3, 0), Vector3(0, -1, 0))
		var gx := Vector3(s * 1.33, 0, 0)
		b.quad(wood, at + gx + Vector3(0, 0.06, -1.13), at + gx + Vector3(0, 0.06, 1.13), at + gx + Vector3(0, 0.90, 0), at + gx + Vector3(0, 0.90, 0), Vector3(s, 0, 0))
	b.box(bark, at + Vector3(0, 0.95, 0), Vector3(2.8, 0.18, 0.34))
