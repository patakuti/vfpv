extends RefCounted

# Runtime-generated textures shared by the realistic stages. Everything is
# built once, on first use, and cached for the life of the process.

const NOISE_SIZE: int = 512
const ATLAS_CELLS := Vector2i(4, 3)  # 256 px each, see foliage_atlas()

static var _noise_tex: Texture2D
static var _normal_tex: Texture2D
static var _atlas: ImageTexture

static func _seamless(as_normal: bool, freq: float, noise_seed: int) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = noise_seed
	noise.frequency = freq
	noise.fractal_octaves = 5
	noise.fractal_gain = 0.55
	var tex := NoiseTexture2D.new()
	tex.width = NOISE_SIZE
	tex.height = NOISE_SIZE
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = as_normal
	tex.bump_strength = 6.0
	tex.noise = noise
	return tex

static func noise() -> Texture2D:
	if not _noise_tex:
		_noise_tex = _seamless(false, 0.012, 11)
	return _noise_tex

static func normal_map() -> Texture2D:
	if not _normal_tex:
		_normal_tex = _seamless(true, 0.03, 23)
	return _normal_tex

# RGB = brightness variation, A = coverage. Cells (u, v):
#   (0,0) fir branch, stem along +u    (0,1) whole fir (far impostor)
#   (1,0) leaf cluster                 (1,1) whole broadleaf tree
#   (2,0) larch branch                 (2,1) whole larch
#   (3,0) pine needle tufts            (3,1) whole pine
static func foliage_atlas() -> Texture2D:
	if _atlas:
		return _atlas
	var img := Image.create(ATLAS_CELLS.x * 256, ATLAS_CELLS.y * 256, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.6, 0.6, 0.6, 0.0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	_paint_branch(img, rng, Rect2i(0, 0, 256, 256), 1.0)
	_paint_branch(img, rng, Rect2i(512, 0, 256, 256), 0.5)
	_paint_leaf_cluster(img, rng)
	_paint_conifer(img, rng, Rect2i(0, 256, 256, 256), 66.0, 1.0)
	_paint_conifer(img, rng, Rect2i(512, 256, 256, 256), 84.0, 0.55)
	_paint_broadleaf(img, rng)
	_paint_pine_tufts(img, rng)
	_paint_pine(img, rng)
	# Third row: the same trees without leaves
	_paint_bare_branch(img, rng, Rect2i(0, 512, 256, 256))
	_paint_bare_twigs(img, rng, Rect2i(256, 512, 256, 256))
	_paint_bare_conifer(img, rng, Rect2i(512, 512, 256, 256))
	_paint_bare_broadleaf(img, rng, Rect2i(768, 512, 256, 256))
	img.generate_mipmaps()
	_atlas = ImageTexture.create_from_image(img)
	return _atlas

static func _stamp(img: Image, cell: Rect2i, c: Vector2, half_len: float, half_width: float, angle: float, lum: float) -> void:
	var ax := Vector2(cos(angle), sin(angle))
	var r := int(ceil(maxf(half_len, half_width)))
	for y in range(int(c.y) - r, int(c.y) + r + 1):
		for x in range(int(c.x) - r, int(c.x) + r + 1):
			# Keep a margin so mipmaps don't bleed between atlas cells.
			if x < cell.position.x + 5 or y < cell.position.y + 5 or x >= cell.end.x - 5 or y >= cell.end.y - 5:
				continue
			var d := Vector2(x, y) - c
			var u := d.dot(ax) / half_len
			var v := d.cross(ax) / half_width
			if u * u + v * v <= 1.0:
				img.set_pixel(x, y, Color(lum, lum, lum, 1.0))

# A flat spray: stem, side twigs, and thin needles along each twig.
# fullness < 1 leaves gaps between the twigs (larch).
static func _paint_branch(img: Image, rng: RandomNumberGenerator, cell: Rect2i, fullness: float) -> void:
	var o := Vector2(cell.position)
	var twigs := int(34 * lerpf(0.7, 1.0, fullness))
	for i in range(80):
		_stamp(img, cell, o + Vector2(6.0 + i * 3.0, 128), 3.0, 2.2, 0.0, 0.42)
	for i in range(twigs):
		var t := (i + rng.randf_range(-0.3, 0.3)) / twigs
		var root := o + Vector2(10.0 + t * 232.0, 128)
		var reach := (lerpf(104.0, 16.0, t * t)) * rng.randf_range(0.6, 1.0)
		for side in [-1.0, 1.0]:
			var a: float = side * rng.randf_range(0.7, 1.05)
			var dir := Vector2(cos(a), sin(a))
			var n := int(reach / 4.0)
			for k in range(n):
				var p := root + dir * (k * 4.0)
				_stamp(img, cell, p, 2.6, 1.5, a, 0.5)
				if fullness < 1.0 and k % 3 == 2:
					continue
				var lum := rng.randf_range(0.6, 1.0) * lerpf(0.75, 1.0, k / float(n))
				for ns in [-1.0, 1.0]:
					var na: float = a + ns * rng.randf_range(0.5, 1.0)
					_stamp(img, cell, p + Vector2(cos(na), sin(na)) * 5.0, 6.0, 1.7, na, lum)

static func _paint_leaf_cluster(img: Image, rng: RandomNumberGenerator) -> void:
	var cell := Rect2i(256, 0, 256, 256)
	var center := Vector2(384, 128)
	for i in range(330):
		var a := rng.randf() * TAU
		var r := sqrt(rng.randf()) * 112.0
		var p := center + Vector2(cos(a), sin(a)) * r
		# Later stamps are painted on top and brighter: fakes depth.
		_stamp(img, cell, p, rng.randf_range(8.0, 13.0), rng.randf_range(4.0, 6.5), rng.randf() * TAU, lerpf(0.42, 0.95, i / 330.0) * rng.randf_range(0.85, 1.05))

static func _stroke(img: Image, cell: Rect2i, from: Vector2, to: Vector2, w0: float, w1: float, lum: float) -> void:
	var n := maxi(int(from.distance_to(to) / 2.0), 1)
	var a := (to - from).angle()
	for i in range(n + 1):
		var t := i / float(n)
		_stamp(img, cell, from.lerp(to, t), 2.0, maxf(lerpf(w0, w1, t), 0.8), a, lum)

# Larch limb in winter: bare side twigs with short, knobby spurs.
static func _paint_bare_branch(img: Image, rng: RandomNumberGenerator, cell: Rect2i) -> void:
	var o := Vector2(cell.position)
	_stroke(img, cell, o + Vector2(6, 128), o + Vector2(246, 128), 3.0, 1.2, 0.55)
	for i in range(20):
		var t := (i + rng.randf()) / 20.0
		var side := -1.0 if i % 2 == 0 else 1.0
		var root := o + Vector2(10.0 + t * 225.0, 128)
		var a := side * rng.randf_range(0.6, 1.05)
		var tip := root + Vector2(cos(a), sin(a)) * lerpf(108.0, 20.0, t * t) * rng.randf_range(0.6, 1.0)
		_stroke(img, cell, root, tip, 1.9, 1.0, rng.randf_range(0.65, 0.9))
		for k in range(7):
			var p := root.lerp(tip, (k + 0.6) / 7.0)
			var sa := a + (0.8 if k % 2 == 0 else -0.8)
			_stroke(img, cell, p, p + Vector2(cos(sa), sin(sa)) * rng.randf_range(7.0, 22.0), 1.1, 0.9, rng.randf_range(0.7, 1.0))

# A tangle of forking twigs for birch crowns and shrubs.
static func _paint_bare_twigs(img: Image, rng: RandomNumberGenerator, cell: Rect2i) -> void:
	var c := Vector2(cell.position) + Vector2(128, 128)
	for i in range(15):
		var a := TAU * i / 15.0 + rng.randf_range(-0.2, 0.2)
		var mid := c + Vector2(cos(a), sin(a)) * rng.randf_range(38.0, 60.0)
		_stroke(img, cell, c, mid, 2.2, 1.5, 0.6)
		for k in range(4):
			var b := a + rng.randf_range(-0.8, 0.8)
			var e := mid + Vector2(cos(b), sin(b)) * rng.randf_range(28.0, 56.0)
			_stroke(img, cell, mid, e, 1.4, 0.9, rng.randf_range(0.7, 1.0))

static func _paint_bare_conifer(img: Image, rng: RandomNumberGenerator, cell: Rect2i) -> void:
	var o := Vector2(cell.position)
	_stroke(img, cell, o + Vector2(128, 8), o + Vector2(128, 250), 1.2, 3.8, 0.5)
	for i in range(40):
		var t := i / 39.0  # 0 = lowest, 1 = tip
		var root := o + Vector2(128, lerpf(214.0, 12.0, t))
		var side := -1.0 if i % 2 == 0 else 1.0
		var reach := (pow(1.0 - t, 0.75) * 80.0 + 4.0) * rng.randf_range(0.6, 1.08)
		var tip := root + Vector2(side * reach, reach * rng.randf_range(-0.12, 0.30))
		_stroke(img, cell, root, tip, 1.5, 0.9, rng.randf_range(0.6, 0.95))
		for k in range(int(reach / 14.0)):
			var p := root.lerp(tip, (k + 0.5) * 14.0 / reach)
			_stroke(img, cell, p, p + Vector2(side * 6.0, rng.randf_range(-7.0, 9.0)), 1.0, 0.8, rng.randf_range(0.65, 1.0))

static func _paint_bare_broadleaf(img: Image, rng: RandomNumberGenerator, cell: Rect2i) -> void:
	var o := Vector2(cell.position)
	_stroke(img, cell, o + Vector2(128, 250), o + Vector2(128, 120), 5.0, 3.0, 0.6)
	for i in range(18):
		var root := o + Vector2(128, lerpf(180.0, 112.0, i / 17.0))
		var a := -PI * 0.5 + rng.randf_range(-1.15, 1.15)
		var mid := root + Vector2(cos(a), sin(a)) * rng.randf_range(38.0, 62.0)
		_stroke(img, cell, root, mid, 2.4, 1.6, 0.65)
		for k in range(6):
			var b := a + rng.randf_range(-0.75, 0.75)
			_stroke(img, cell, mid, mid + Vector2(cos(b), sin(b)) * rng.randf_range(20.0, 48.0), 1.3, 0.8, rng.randf_range(0.7, 1.0))

# half_width: widest spread in px; fullness < 1 lets the sky show through.
static func _paint_conifer(img: Image, rng: RandomNumberGenerator, cell: Rect2i, half_width: float, fullness: float) -> void:
	var cx := cell.position.x + 128.0
	for y in range(264, 507, 3):
		_stamp(img, cell, Vector2(cx, y), 3.0, lerpf(1.2, 3.6, (y - 264) / 243.0), PI * 0.5, 0.36)
	var limbs := int(110 * fullness)
	for i in range(limbs):
		var t := i / float(limbs - 1)  # 0 = lowest, 1 = tip
		var y := lerpf(488.0, 266.0, t)
		var side := -1.0 if i % 2 == 0 else 1.0
		var reach := (pow(1.0 - t, 0.8) * half_width + 3.0) * rng.randf_range(0.55, 1.08)
		var droop := rng.randf_range(0.15, 0.5)
		var n := int(reach / 5.0) + 1
		for s in range(n):
			var along := (s + 0.5) * 5.0
			var p := Vector2(cx + side * along, y + along * droop)
			var lum := lerpf(0.42, 0.92, along / half_width) * rng.randf_range(0.8, 1.1)
			_stamp(img, cell, p, 6.5, 2.6, side * droop + rng.randf_range(-0.6, 0.6), minf(lum, 1.0))

static func _paint_broadleaf(img: Image, rng: RandomNumberGenerator) -> void:
	var cell := Rect2i(256, 256, 256, 256)
	for y in range(420, 507):
		_stamp(img, cell, Vector2(384, y), 5.0, 5.0, 0.0, 0.35)
	var blobs := [Vector3(384, 335, 68), Vector3(332, 372, 50), Vector3(436, 368, 52), Vector3(384, 395, 58), Vector3(352, 318, 42), Vector3(420, 318, 42)]
	for i in range(620):
		var b: Vector3 = blobs[rng.randi() % blobs.size()]
		var a := rng.randf() * TAU
		var p := Vector2(b.x, b.y) + Vector2(cos(a), sin(a)) * sqrt(rng.randf()) * b.z
		var lit := clampf((430.0 - p.y) / 160.0, 0.0, 1.0)
		_stamp(img, cell, p, rng.randf_range(6.0, 10.0), rng.randf_range(4.0, 6.0), rng.randf() * TAU, lerpf(0.42, 0.98, lit) * rng.randf_range(0.8, 1.05))

# Radiating needle bundles, seen from above a branch pad.
static func _paint_pine_tufts(img: Image, rng: RandomNumberGenerator) -> void:
	var cell := Rect2i(768, 0, 256, 256)
	for i in range(74):
		var a := rng.randf() * TAU
		var c := Vector2(896, 128) + Vector2(cos(a), sin(a) * 0.8) * sqrt(rng.randf()) * 92.0
		var lum := lerpf(0.45, 1.0, i / 74.0)
		for k in range(15):
			var na := TAU * k / 15.0 + rng.randf_range(-0.2, 0.2)
			_stamp(img, cell, c + Vector2(cos(na), sin(na)) * 9.0, 11.0, 1.6, na, lum * rng.randf_range(0.8, 1.0))

# Red/black pine silhouette: a bent bare trunk under flat, separate pads.
static func _paint_pine(img: Image, rng: RandomNumberGenerator) -> void:
	var cell := Rect2i(768, 256, 256, 256)
	for y in range(300, 507, 2):
		var t := (y - 300) / 207.0
		_stamp(img, cell, Vector2(896.0 + sin(t * 3.0) * 12.0, y), 3.0, lerpf(2.0, 5.0, t), PI * 0.5, 0.38)
	for pad in [Vector3(896, 292, 40), Vector3(860, 318, 44), Vector3(938, 326, 46), Vector3(884, 348, 62), Vector3(832, 372, 36), Vector3(952, 378, 42)]:
		for i in range(130):
			var a := rng.randf() * TAU
			var r := sqrt(rng.randf())
			var p := Vector2(pad.x + cos(a) * r * pad.z, pad.y + sin(a) * r * pad.z * 0.36)
			var lum := lerpf(0.95, 0.45, clampf((p.y - pad.y) / (pad.z * 0.36) * 0.5 + 0.5, 0.0, 1.0))
			_stamp(img, cell, p, 7.0, 2.6, rng.randf_range(-0.9, 0.9) - PI * 0.5, lum * rng.randf_range(0.8, 1.05))
