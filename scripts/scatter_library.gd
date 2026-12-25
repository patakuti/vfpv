extends RefCounted

# Procedurally built plant/rock meshes, shared by all realistic stages.
# Trees are 1 unit tall; scatter_field.gd scales each instance to meters.
# Vertex layout is documented in shaders/foliage.gdshader.

const Tex = preload("res://scripts/procedural_textures.gd")

const ALL_KINDS: Array[String] = ["fir", "larch", "krummholz", "broadleaf", "birch", "pine", "shrub", "herb",
	"fir_far", "larch_far", "broadleaf_far", "birch_far", "pine_far", "rock", "grass",
	"larch_bare", "birch_bare", "krummholz_bare", "shrub_bare", "larch_bare_far", "birch_bare_far"]
# Heading of the lee side: Mt. Fuji's prevailing wind is from the southwest.
const LEE_YAW: float = PI / 4.0

static var _cache: Dictionary = {}

class Builder:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()

	func vert(p: Vector3, nn: Vector3, col: Color, t: Vector2, t2: Vector2) -> void:
		v.append(p)
		n.append(nn)
		c.append(col)
		uv.append(t)
		uv2.append(t2)

	func quad(p: Array, nn: Array, shade: Array, cell: Vector2, wind: Array) -> void:
		var b := v.size()
		var uvs := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
		for i in range(4):
			var s: float = shade[i]
			vert(p[i], (nn[i] as Vector3).normalized(), Color(s, s, s), (cell + (uvs[i] as Vector2)) / Vector2(Tex.ATLAS_CELLS), Vector2(1.0, wind[i]))
		idx.append_array([b, b + 1, b + 2, b, b + 2, b + 3])

	# lean bends the trunk sideways; pale 0..1 blends the bark to birch white
	func trunk(top: float, radius: float, pale: float = 0.0, lean: Vector3 = Vector3.ZERO) -> void:
		var b := v.size()
		for i in range(5):
			var a := TAU * i / 5.0
			var d := Vector3(cos(a), 0, sin(a))
			vert(d * radius + Vector3(0, -0.04, 0), d, Color.WHITE, Vector2(0.8, pale), Vector2.ZERO)
			vert(d * radius * 0.3 + Vector3(0, top, 0) + lean, d, Color.WHITE, Vector2(1.0, pale), Vector2.ZERO)
		for i in range(5):
			var j := (i + 1) % 5
			idx.append_array([b + i * 2, b + i * 2 + 1, b + j * 2, b + j * 2, b + i * 2 + 1, b + j * 2 + 1])

	func commit() -> ArrayMesh:
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_NORMAL] = n
		a[Mesh.ARRAY_COLOR] = c
		a[Mesh.ARRAY_TEX_UV] = uv
		a[Mesh.ARRAY_TEX_UV2] = uv2
		a[Mesh.ARRAY_INDEX] = idx
		var m := ArrayMesh.new()
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
		return m

static func mesh(kind: String) -> Mesh:
	if not _cache.has(kind):
		match kind:
			# Spruce/fir: narrow, dense spire
			"fir": _cache[kind] = _conifer(Vector2(0, 0), Vector2(0, 1), 124, 0.17, 0.10, 0.45)
			# Larch: wider, open crown starting higher up the trunk
			"larch": _cache[kind] = _conifer(Vector2(2, 0), Vector2(2, 1), 84, 0.23, 0.22, 0.12)
			"larch_bare": _cache[kind] = _conifer(Vector2(0, 2), Vector2(2, 2), 46, 0.23, 0.22, 0.12)
			"larch_bare_far": _cache[kind] = _impostor(Vector2(2, 2), 0.36)
			"birch_bare": _cache[kind] = _broadleaf(30, 1.0, Vector2(1, 2))
			"birch_bare_far": _cache[kind] = _impostor(Vector2(3, 2), 0.5)
			"krummholz_bare": _cache[kind] = _krummholz(Vector2(0, 2))
			"shrub_bare": _cache[kind] = _bush(9, 0.30, 0.34, Vector2(1, 2))
			"krummholz": _cache[kind] = _krummholz(Vector2(2, 0))
			"broadleaf": _cache[kind] = _broadleaf(50, 0.0)
			"birch": _cache[kind] = _broadleaf(30, 1.0)
			"pine": _cache[kind] = _pine()
			"pine_far": _cache[kind] = _impostor(Vector2(3, 1), 0.44)
			"shrub": _cache[kind] = _bush(15, 0.30, 0.34)
			"herb": _cache[kind] = _bush(7, 0.40, 0.14)
			"fir_far": _cache[kind] = _impostor(Vector2(0, 1), 0.36)
			"larch_far": _cache[kind] = _impostor(Vector2(2, 1), 0.36)
			"broadleaf_far", "birch_far": _cache[kind] = _impostor(Vector2(1, 1), 0.5)
			"rock": _cache[kind] = _rock()
			"grass": _cache[kind] = _grass()
	return _cache[kind]

# Limbs climb the trunk in a golden-angle spiral with jittered length and
# droop. Regular whorls read as a stack of plates.
static func _conifer(branch: Vector2, whole: Vector2, limbs: int, reach: float, base: float, droop: float) -> Mesh:
	var b := Builder.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	b.trunk(0.92, 0.014)
	for i in range(limbs):
		var t := i / float(limbs - 1)
		var y := lerpf(base, 0.95, t) + rng.randf_range(-0.012, 0.012)
		var r := (pow(1.0 - t, 0.75) * reach + 0.028) * rng.randf_range(0.65, 1.12)
		var a := i * 2.39996 + rng.randf_range(-0.3, 0.3)
		var out := Vector3(cos(a), 0, sin(a))
		var side := Vector3(-out.z, 0, out.x) * r * 0.34
		# Upper limbs reach up, lower ones hang.
		var drop := r * (lerpf(droop + 0.25, droop - 0.45, t) + rng.randf_range(-0.12, 0.12))
		var root := Vector3(0, y, 0)
		var tip := out * r + Vector3(0, y - drop, 0)
		# Roll the card a little so no two limbs are coplanar.
		var roll := Vector3(0, r * rng.randf_range(-0.22, 0.22), 0)
		var up := Vector3.UP * 0.7
		b.quad([root - side - roll, tip - side - roll, tip + side + roll, root + side + roll],
			[up + out * 0.4, up + out, up + out, up + out * 0.4],
			[0.42, 1.0, 1.0, 0.42], branch, [0.1 * t, 0.3 + t, 0.3 + t, 0.1 * t])
	# Two crossed silhouettes fill the core so the trunk isn't see-through.
	for k in range(2):
		var d := Vector3(cos(k * PI * 0.5), 0, sin(k * PI * 0.5)) * reach * 1.15
		b.quad([Vector3(0, 1.0, 0) - d, Vector3(0, 1.0, 0) + d, d, -d],
			[Vector3.UP - d, Vector3.UP + d, Vector3.UP * 0.5 + d * 2.0, Vector3.UP * 0.5 - d * 2.0], [0.7, 0.7, 0.45, 0.45], whole, [0.8, 0.8, 0.0, 0.0])
	return b.commit()

# Tree-line larch: a leaning stem with limbs only on the lee side (+X), the
# flag/table shapes that constant wind produces.
static func _krummholz(cell: Vector2) -> Mesh:
	var b := Builder.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 13
	b.trunk(0.75, 0.05, 0.25, Vector3(0.35, 0, 0))
	for i in range(26):
		var t := i / 25.0
		var y := lerpf(0.12, 0.80, t)
		var a := rng.randf_range(-1.15, 1.15)
		var out := Vector3(cos(a), 0, sin(a))
		var r := rng.randf_range(0.45, 0.85) * lerpf(1.0, 0.65, t)
		var side := Vector3(-out.z, 0, out.x) * r * 0.5
		var root := Vector3(0.38 * t, y, 0)
		var tip := root + out * r + Vector3(0, rng.randf_range(-0.06, 0.14), 0)
		var roll := Vector3(0, r * rng.randf_range(-0.2, 0.2), 0)
		var nn := Vector3.UP + out * 0.4
		b.quad([root - side - roll, tip - side - roll, tip + side + roll, root + side + roll], [nn, nn, nn, nn],
			[0.5, 1.0, 1.0, 0.5], cell, [0.1, 0.35, 0.35, 0.1])
	return b.commit()

# Leaf-cluster cards around `count` points of a squashed sphere.
static func _leaf_ball(b: Builder, rng: RandomNumberGenerator, count: int, center: Vector3, radius: Vector3, card: float, cell: Vector2 = Vector2(1, 0)) -> void:
	for i in range(count):
		var fy := 1.0 - 2.0 * (i + 0.5) / count
		var a := i * 2.39996
		var dir := Vector3(cos(a) * sqrt(1.0 - fy * fy), fy, sin(a) * sqrt(1.0 - fy * fy))
		var p := center + dir * radius * rng.randf_range(0.75, 1.1)
		var sz := card * rng.randf_range(0.85, 1.2)
		var bas := Basis(Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized(), rng.randf() * TAU)
		var ux := bas.x * sz
		var uy := bas.y * sz
		var shade := lerpf(0.6, 1.0, (fy + 1.0) * 0.5)
		var nn := dir + Vector3.UP * 0.35
		b.quad([p - ux + uy, p + ux + uy, p + ux - uy, p - ux - uy], [nn - ux + uy, nn + ux + uy, nn + ux - uy, nn - ux - uy],
			[shade, shade, shade * 0.85, shade * 0.85], cell, [1.0, 0.8, 0.8, 1.0])

static func _broadleaf(cards: int, pale: float, cell: Vector2 = Vector2(1, 0)) -> Mesh:
	var b := Builder.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	b.trunk(0.75, 0.024, pale)
	# Several unequal lobes; a single ball looks like a lollipop. Birches are
	# airier and carry leaves lower and in a narrower crown.
	var spread := lerpf(1.0, 0.7, pale)
	for lobe in [[Vector3(0.0, 0.76, 0.02), 0.19], [Vector3(0.15, 0.58, 0.06), 0.16], [Vector3(-0.13, 0.54, 0.10), 0.17],
			[Vector3(-0.02, 0.48, -0.15), 0.16], [Vector3(0.05, 0.36, 0.03), 0.13]]:
		var c: Vector3 = lobe[0] * Vector3(spread, 1.0, spread)
		var r: float = lobe[1]
		_leaf_ball(b, rng, cards / 5, c, Vector3(r * spread, r, r * spread), 0.125, cell)
	return b.commit()

# Japanese red/black pine (also passes for Monterey cypress): a leaning bare
# trunk carrying flat, separate pads of needles.
static func _pine() -> Mesh:
	var b := Builder.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 17
	b.trunk(0.88, 0.026, 0.12, Vector3(0.07, 0, 0.03))
	for pad in [[Vector3(0.07, 0.94, 0.03), 0.15], [Vector3(-0.09, 0.84, 0.08), 0.17], [Vector3(0.20, 0.80, -0.04), 0.17],
			[Vector3(0.03, 0.73, -0.17), 0.18], [Vector3(-0.19, 0.66, -0.05), 0.15], [Vector3(0.16, 0.62, 0.16), 0.17]]:
		var r: float = pad[1]
		_leaf_ball(b, rng, 9, pad[0], Vector3(r, r * 0.26, r), 0.125, Vector2(3, 0))
	return b.commit()

# A trunkless mound, wider than tall.
static func _bush(cards: int, radius: float, height: float, cell: Vector2 = Vector2(1, 0)) -> Mesh:
	var b := Builder.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 21
	_leaf_ball(b, rng, cards, Vector3(0, height * 0.75, 0), Vector3(radius, height * 0.7, radius), 0.26, cell)
	return b.commit()

static func _impostor(cell: Vector2, half: float) -> Mesh:
	var b := Builder.new()
	for k in range(2):
		var d := Vector3(cos(k * PI * 0.5), 0, sin(k * PI * 0.5)) * half
		var top := Vector3(0, 1.0, 0)
		var bot := Vector3(0, -0.03, 0)
		b.quad([top - d, top + d, bot + d, bot - d], [Vector3.UP - d, Vector3.UP + d, Vector3.UP * 0.7 + d * 2.0, Vector3.UP * 0.7 - d * 2.0],
			[1.0, 1.0, 0.7, 0.7], cell, [0.3, 0.3, 0.0, 0.0])
	return b.commit()

static func _grass() -> Mesh:
	var b := Builder.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	for i in range(8):
		var a := rng.randf() * TAU
		var o := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.0, 0.45)
		var f := rng.randf() * TAU
		var w := Vector3(cos(f), 0, sin(f)) * 0.045
		var tip := o + Vector3(rng.randf_range(-0.28, 0.28), rng.randf_range(0.55, 1.0), rng.randf_range(-0.28, 0.28))
		var s := b.v.size()
		b.vert(o - w - Vector3(0, 0.1, 0), Vector3.UP, Color(0.5, 0.5, 0.5), Vector2.ZERO, Vector2.ZERO)
		b.vert(o + w - Vector3(0, 0.1, 0), Vector3.UP, Color(0.5, 0.5, 0.5), Vector2.ZERO, Vector2.ZERO)
		b.vert(tip, Vector3.UP, Color(1.15, 1.15, 1.0), Vector2.ZERO, Vector2(0, 0.8))
		b.idx.append_array([s, s + 1, s + 2])
	return b.commit()

# A lumpy boulder: a coarse sphere pushed around by noise, smooth shaded
# (the triplanar normal map supplies the roughness).
static func _rock() -> Mesh:
	var noise := FastNoiseLite.new()
	noise.seed = 4
	noise.frequency = 0.9
	const RINGS := 7
	const SEGS := 11
	var pts: Array[Vector3] = []
	for r in range(RINGS + 1):
		for s in range(SEGS):
			var th := PI * r / RINGS
			var ph := TAU * s / SEGS
			var d := Vector3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph))
			pts.append(d * (0.8 + noise.get_noise_3dv(d) * 0.75) * Vector3(1.0, 0.7, 0.85))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r in range(RINGS):
		for s in range(SEGS):
			var s2 := (s + 1) % SEGS
			var a := pts[r * SEGS + s]
			var bb := pts[r * SEGS + s2]
			var cc := pts[(r + 1) * SEGS + s]
			var dd := pts[(r + 1) * SEGS + s2]
			for tri in [[a, bb, cc], [bb, dd, cc]]:
				var nn: Vector3 = (tri[2] - tri[0]).cross(tri[1] - tri[0]).normalized()
				if nn == Vector3.ZERO:
					continue
				# Wind the triangle so its front face matches the outward normal.
				var outward := nn.dot(tri[0] + tri[1] + tri[2]) > 0.0
				var order: Array = tri if outward else [tri[0], tri[2], tri[1]]
				for p in order:
					st.add_vertex(p)
	st.index()
	st.generate_normals()
	return st.commit()

static func foliage_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/foliage.gdshader")
	m.set_shader_parameter("atlas_tex", Tex.foliage_atlas())
	return m

static func rock_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/rock.gdshader")
	m.set_shader_parameter("noise_tex", Tex.noise())
	m.set_shader_parameter("normal_tex", Tex.normal_map())
	return m

# Plants without a distant version are small and cheap enough to draw as is.
static func has_far_version(kind: String) -> bool:
	return kind + "_far" in ALL_KINDS
