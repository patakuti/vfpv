extends "res://scripts/town_field.gd"

# Buildings, street furniture and traffic of the City stage, streamed in
# chunks by town_field.gd. Street axes lie on multiples of BLOCK, as in
# shaders/city_ground.gdshader.

const Traffic = preload("res://scripts/traffic.gd")

const BLOCK := Vector2(92.0, 74.0)
const STREET: float = 13.0
const SIDEWALK: float = 3.5
const DETAIL_RANGE: float = 480.0   # furniture, traffic and roof clutter
const SKYLINE_SCALE: float = 0.0019

var _skyline: FastNoiseLite

func _init() -> void:
	super()
	_skyline = FastNoiseLite.new()
	_skyline.seed = 4
	_skyline.frequency = SKYLINE_SCALE

func start_city(player: Node3D, radius: float) -> void:
	Traffic.warm_up()
	start(null, player, {"block": BLOCK, "angle": 0.0, "street": STREET}, radius)

func stop_city() -> void:
	for key in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[key])
	_tasks.clear()
	_results.clear()
	_queue.clear()
	for key in _chunks:
		if _chunks[key]["node"]:
			_chunks[key]["node"].queue_free()
	_chunks.clear()
	_player = null
	_last_scan = Vector3(INF, INF, INF)

static func _hash(p: Vector2) -> float:
	# Must match hash() in city_ground.gdshader.
	var q := Vector2(fposmod(p.x * 0.1031, 1.0), fposmod(p.y * 0.1030, 1.0))
	var d := q.x * (q.y + 33.33) + q.y * (q.x + 33.33)
	q += Vector2(d, d)
	return fposmod((q.x + q.y) * q.x, 1.0)

static func is_park(block: Vector2i) -> bool:
	return _hash(Vector2(block) + Vector2(0.5, 0.5)) < 0.09

func _decorate(node: Node3D, extra: Dictionary) -> void:
	var detail := Node3D.new()
	node.add_child(detail)
	Lib.instantiate(detail, extra["detail"], _material)
	var size := _block * Vector2(CHUNK_BLOCKS)
	Traffic.instantiate(detail, extra["cars"], AABB(Vector3(-12, 0, -12), Vector3(size.x + 24, 5, size.y + 24)))
	for mi in detail.get_children():
		mi.visibility_range_end = DETAIL_RANGE
		mi.visibility_range_end_margin = 30.0

# --- Worker side ---

func _build_chunk(key: Vector2i) -> void:
	var out: Dictionary = {}
	var detail: Dictionary = {}
	var boxes: Array = []
	var parked: Array = []
	for bz in range(CHUNK_BLOCKS.y):
		for bx in range(CHUNK_BLOCKS.x):
			var id := key * CHUNK_BLOCKS + Vector2i(bx, bz)
			var rng := RandomNumberGenerator.new()
			rng.seed = hash(id)
			var corner := Vector2(bx, bz) * BLOCK
			_street_furniture(detail, parked, corner, rng)
			if not is_park(id):
				_fill_block(out, detail, boxes, id, corner, rng)
	_mutex.lock()
	_results[key] = [out, boxes, {"detail": detail, "cars": _cars(key, parked)}]
	_mutex.unlock()

# Taller toward a few centers
func _height_factor(id: Vector2i) -> float:
	var p := Vector2(id) * BLOCK
	return clampf(0.45 + _skyline.get_noise_2d(p.x, p.y) * 1.3, 0.0, 1.0)

func _fill_block(out: Dictionary, detail: Dictionary, boxes: Array, id: Vector2i, corner: Vector2, rng: RandomNumberGenerator) -> void:
	var inset := STREET * 0.5 + SIDEWALK
	var area := BLOCK - Vector2.ONE * inset * 2.0  # 72 x 54
	var mid := corner + BLOCK * 0.5
	var tall := _height_factor(id)
	var roll := rng.randf()
	if roll < 0.13:
		_arch_building(out, detail, boxes, mid, Vector2(area.x * 0.86, 24.0), lerpf(62.0, 120.0, rng.randf()), rng)
		return
	if roll < 0.13 + tall * 0.42:
		# One or two towers standing in a plaza
		if rng.randf() < 0.45:
			_tower(out, detail, boxes, mid, Vector2(rng.randf_range(34, 44), rng.randf_range(32, 40)), lerpf(80.0, 175.0, tall * rng.randf_range(0.6, 1.0)), rng)
			return
		var a := mid - Vector2(area.x * 0.25, 0)
		var b := mid + Vector2(area.x * 0.25, 0)
		var ha := lerpf(55.0, 150.0, tall * rng.randf())
		var hb := lerpf(55.0, 150.0, tall * rng.randf())
		_tower(out, detail, boxes, a, Vector2(27, rng.randf_range(28, 46)), ha, rng)
		_tower(out, detail, boxes, b, Vector2(27, rng.randf_range(28, 46)), hb, rng)
		if rng.randf() < 0.6:
			_skybridge(out, boxes, Vector2(a.x + 12.0, mid.y), Vector2(b.x - 12.0, mid.y), minf(ha, hb) * rng.randf_range(0.35, 0.65))
		return
	# Street walls of mid-rises on both long sides, with an alley between
	var alley := rng.randf_range(7.0, 11.0)
	var depth := (area.y - alley) * 0.5
	for row in [-1.0, 1.0]:
		var x := -area.x * 0.5
		while x < area.x * 0.5 - 8.0:
			var width := rng.randf_range(14.0, 26.0)
			if area.x * 0.5 - x - width < 12.0:
				width = area.x * 0.5 - x
			var c := mid + Vector2(x + width * 0.5, row * (alley * 0.5 + depth * 0.5))
			if rng.randf() > 0.07:
				_midrise(out, detail, boxes, c, Vector2(width, depth), row, lerpf(14.0, 58.0, pow(rng.randf(), 1.3)) * lerpf(0.8, 1.35, tall), rng)
			x += width + (rng.randf_range(6.0, 9.0) if rng.randf() < 0.25 else 0.15)

const STONES: Array[Color] = [Color(0.46, 0.42, 0.34), Color(0.36, 0.34, 0.31), Color(0.52, 0.49, 0.43), Color(0.30, 0.22, 0.16), Color(0.40, 0.31, 0.23)]
const BRICKS: Array[Color] = [Color(0.26, 0.105, 0.065), Color(0.34, 0.17, 0.10), Color(0.21, 0.12, 0.085), Color(0.42, 0.32, 0.21), Color(0.30, 0.27, 0.24)]
const TINTS: Array[Color] = [Color(0.27, 0.36, 0.42), Color(0.22, 0.32, 0.30), Color(0.35, 0.37, 0.39), Color(0.19, 0.26, 0.38), Color(0.33, 0.28, 0.21)]

func _tower(out: Dictionary, detail: Dictionary, boxes: Array, c: Vector2, foot: Vector2, h: float, rng: RandomNumberGenerator) -> void:
	var rnd := rng.randf()
	if rng.randf() < 0.62:
		# Glass slab on a podium, with corner fins and a recessed top
		var tint: Color = TINTS[rng.randi() % TINTS.size()]
		var stone: Color = STONES[rng.randi() % STONES.size()]
		var podium := rng.randf_range(9.0, 17.0)
		_add_box(out, boxes, c, 0.0, Vector3(foot.x, podium, foot.y), stone, Lib.Style.CONCRETE, rnd, 4.2, true)
		var shaft := foot * rng.randf_range(0.74, 0.86)
		var body := h - podium
		_push(out, "box", c, podium, Vector3(shaft.x * 0.95, 2.2, shaft.y * 0.95), Color(0.05, 0.05, 0.055), Lib.Style.PLAIN, rnd)
		_add_box(out, boxes, c, podium + 2.2, Vector3(shaft.x, body - 2.2, shaft.y), tint, Lib.Style.GLASS, rnd, 3.9)
		if rng.randf() < 0.55:
			for k in range(1, int(shaft.x / 6.0)):
				for face in [-1.0, 1.0]:
					_push(out, "box", c + Vector2(-shaft.x * 0.5 + k * shaft.x / int(shaft.x / 6.0), face * shaft.y * 0.5), podium + 2.2, Vector3(0.35, body - 1.0, 0.7), tint * 1.5, Lib.Style.PLAIN, rnd)
		var crown := rng.randf_range(4.0, 9.0)
		_add_box(out, boxes, c, h, Vector3(shaft.x * 0.72, crown, shaft.y * 0.72), stone * 0.8, Lib.Style.PIERS if rng.randf() < 0.5 else Lib.Style.PLAIN, rnd, crown)
		_roof_clutter(detail, c, h + crown, shaft * 0.72, rng)
		if h > 110.0:
			_push(out, "box", c, h + crown, Vector3(0.6, h * 0.16, 0.6), Color(0.55, 0.55, 0.55), Lib.Style.PLAIN, rnd)
			_beacon(detail, c, h + crown + h * 0.16)
		else:
			_beacon(detail, c + shaft * 0.3, h + crown)
		return
	# Stone tower stepping back toward the top
	var stone: Color = STONES[rng.randi() % STONES.size()]
	var style := Lib.Style.PIERS if rng.randf() < 0.7 else Lib.Style.BRICK
	if style == Lib.Style.BRICK:
		stone = BRICKS[rng.randi() % BRICKS.size()]
	var y := 0.0
	var size := foot
	var parts := [0.30, 0.34, 0.24, 0.12]
	for i in range(parts.size()):
		var part: float = h * parts[i]
		_add_box(out, boxes, c, y, Vector3(size.x, part, size.y), stone, style, rnd, 3.7, i == 0)
		y += part
		_push(out, "box", c, y - 0.5, Vector3(size.x + 0.7, 0.9, size.y + 0.7), stone * 1.25, Lib.Style.PLAIN, rnd)
		size *= 0.79
	if rng.randf() < 0.6:
		_push(out, "hip", c, y + 0.4, Vector3(size.x * 1.2, size.x * 0.9, size.y * 1.2), Color(0.09, 0.17, 0.14), Lib.Style.TILE_ROOF, rnd)
		_push(out, "box", c, y + size.x * 0.9, Vector3(0.35, 9.0, 0.35), Color(0.5, 0.42, 0.2), Lib.Style.PLAIN, rnd)
	else:
		_roof_clutter(detail, c, y + 0.4, size, rng)
	_beacon(detail, c, y + size.x * 0.9 + 9.0)

func _midrise(out: Dictionary, detail: Dictionary, boxes: Array, c: Vector2, foot: Vector2, front: float, h: float, rng: RandomNumberGenerator) -> void:
	var rnd := rng.randf()
	var kind := rng.randf()
	var shops := rng.randf() < 0.75
	var top := h
	if kind < 0.45:
		var brick: Color = BRICKS[rng.randi() % BRICKS.size()]
		_add_box(out, boxes, c, 0.0, Vector3(foot.x, h, foot.y), brick, Lib.Style.BRICK, rnd, 3.4, shops)
		for f in [-1.0, 1.0]:  # projecting cornice
			_push(out, "box", c + Vector2(0, f * foot.y * 0.5), h - 1.3, Vector3(foot.x, 1.3, 1.5), Color(0.40, 0.36, 0.28), Lib.Style.PLAIN, rnd)
		if h > 20.0 and rng.randf() < 0.55:
			_water_tank(detail, c + Vector2(rng.randf_range(-0.3, 0.3) * foot.x, rng.randf_range(-0.2, 0.2) * foot.y), h)
		if rng.randf() < 0.6:
			_fire_escape(detail, c + Vector2(rng.randf_range(-0.3, 0.3) * foot.x, -front * foot.y * 0.5), -front, h)
	elif kind < 0.72:
		_add_box(out, boxes, c, 0.0, Vector3(foot.x, h, foot.y), STONES[rng.randi() % STONES.size()], Lib.Style.CONCRETE if kind < 0.6 else Lib.Style.PIERS, rnd, 3.6, shops)
	elif kind < 0.88:
		_add_box(out, boxes, c, 0.0, Vector3(foot.x, h, foot.y), TINTS[rng.randi() % TINTS.size()], Lib.Style.GLASS, rnd, 3.8, shops)
	else:
		# Two volumes: a set-back upper part
		var low := h * rng.randf_range(0.45, 0.7)
		_add_box(out, boxes, c, 0.0, Vector3(foot.x, low, foot.y), STONES[rng.randi() % STONES.size()], Lib.Style.PLASTER, rnd, 3.4, shops)
		_add_box(out, boxes, c - Vector2(0, front * foot.y * 0.12), low, Vector3(foot.x * 0.82, h - low, foot.y * 0.66), TINTS[rng.randi() % TINTS.size()], Lib.Style.GLASS, rnd, 3.4)
		foot *= Vector2(0.8, 0.6)
	_roof_clutter(detail, c, top, foot, rng)
	if shops:
		# Awnings and a projecting sign over the sidewalk
		for k in range(int(foot.x / 6.0)):
			if rng.randf() < 0.6:
				var cloth: Color = [Color(0.30, 0.03, 0.03), Color(0.03, 0.13, 0.07), Color(0.04, 0.07, 0.18), Color(0.42, 0.38, 0.30), Color(0.38, 0.20, 0.03)][rng.randi() % 5]
				_push(detail, "box", c + Vector2(-foot.x * 0.5 + 3.0 + k * 6.0, front * (foot.y * 0.5 + 0.75)), 3.1, Vector3(3.8, 0.28, 1.5), cloth, Lib.Style.PLAIN, rnd)
		if rng.randf() < 0.5:
			_push(detail, "box", c + Vector2(foot.x * 0.42, front * (foot.y * 0.5 + 0.7)), 4.6, Vector3(0.25, 4.2, 1.1), [Color(0.45, 0.06, 0.04), Color(0.05, 0.20, 0.36), Color(0.48, 0.33, 0.05)][rng.randi() % 3], Lib.Style.PLAIN, rnd)

# Buildings to fly through, along the short axis of the block. Three types,
# after buildings that exist: a monumental office arch open down to the
# street, twin towers joined at the top, and a slab with a tall opening
# partway up. Openings are lined with panels, never with windows.
func _arch_building(out: Dictionary, detail: Dictionary, boxes: Array, c: Vector2, foot: Vector2, h: float, rng: RandomNumberGenerator) -> void:
	var rnd := rng.randf()
	var tint: Color = TINTS[rng.randi() % TINTS.size()]
	var stone: Color = STONES[rng.randi() % STONES.size()]
	var panel := Color(0.40, 0.40, 0.39)
	var kind := rng.randf()
	const BAY := 1.5  # pane width and storey height of glass facades: pieces
	const FLOOR := 4.0  # that are multiples of both line up with each other
	if kind < 0.42:
		# Office arch: two legs and a deep crossbeam of equal thickness
		var leg := 15.0
		var gate := 27.0
		var width := gate + leg * 2.0
		h = clampf(snappedf(h, FLOOR), 64.0, 92.0)
		var beam := 16.0
		for side in [-1.0, 1.0]:
			_add_box(out, boxes, c + Vector2(side * (gate + leg) * 0.5, 0), 0.0, Vector3(leg, h - beam, foot.y), tint, Lib.Style.GLASS, rnd, FLOOR)
		_add_box(out, boxes, c, h - beam, Vector3(width, beam, foot.y), tint, Lib.Style.GLASS, rnd, FLOOR)
		_line_opening(out, c, gate, foot.y, 0.0, h - beam, panel, rnd, false)
		# White stone frame around the outline, chamfered into the opening
		for face in [-1.0, 1.0]:
			var z: float = face * (foot.y * 0.5 + 0.35)
			_push(out, "box", c + Vector2(0, z), h - 1.6, Vector3(width + 1.6, 2.8, 1.3), panel * 1.35, Lib.Style.PLAIN, rnd)
			for side in [-1.0, 1.0]:
				_push(out, "box", c + Vector2(side * width * 0.5, z), 0.0, Vector3(1.6, h, 1.3), panel * 1.35, Lib.Style.PLAIN, rnd)
		_push(detail, "box", c, 0.0, Vector3(gate - 6.0, 0.35, foot.y + 8.0), panel, Lib.Style.PLAIN, rnd)
	elif kind < 0.72:
		# Twin towers carrying a sky lobby between them
		var tower := 21.0
		var gate := 21.0
		h = snappedf(clampf(h * 1.15, 84.0, 140.0), FLOOR)
		var lobby := 20.0
		for side in [-1.0, 1.0]:
			var at := c + Vector2(side * (gate + tower) * 0.5, 0)
			_add_box(out, boxes, at, 0.0, Vector3(tower, h, foot.y), tint, Lib.Style.GLASS, rnd, FLOOR)
			_push(out, "box", at, h, Vector3(tower - 3.0, 3.0, foot.y - 3.0), stone * 0.8, Lib.Style.PLAIN, rnd)
			_push(out, "box", at + Vector2(-side * tower * 0.5, 0), 0.0, Vector3(0.5, h - lobby, foot.y + 0.3), panel, Lib.Style.PLAIN, rnd)
			# Lift shafts running up beside the gap
			_push(out, "box", at + Vector2(-side * (tower * 0.5 + 0.8), foot.y * 0.22), 0.0, Vector3(2.0, h - lobby, 3.2), tint * 0.7, Lib.Style.GLASS, 0.3, FLOOR)
		_add_box(out, boxes, c, h - lobby, Vector3(gate, lobby - 4.0, foot.y), tint * 1.15, Lib.Style.GLASS, rnd, FLOOR)
		_push(out, "box", c, h - lobby - 1.2, Vector3(gate, 1.3, foot.y + 0.6), panel, Lib.Style.PLAIN, rnd)
		for face in [-1.0, 1.0]:  # raking struts under the lobby
			for side in [-1.0, 1.0]:
				for k in range(5):
					_push(out, "box", c + Vector2(side * (gate * 0.5 - 1.0 - k * 1.7), face * foot.y * 0.42), h - lobby - 7.8 + k * 1.4, Vector3(1.9, 1.7, 0.6), panel, Lib.Style.PLAIN, rnd)
		if rng.randf() < 0.5:  # escalator tubes crossing the gap
			_add_box(out, boxes, c + Vector2(0, -foot.y * 0.2), h - lobby - 22.0, Vector3(gate, 3.2, 3.2), tint, Lib.Style.GLASS, 0.6, 3.2)
	else:
		# Residential slab with a sky terrace cut through it
		var leg := 18.0
		var gate := 24.0
		var width := gate + leg * 2.0
		var from := 5.0 * FLOOR
		var to := from + 7.0 * FLOOR
		h = maxf(snappedf(h, FLOOR), to + 6.0 * FLOOR)
		var style := Lib.Style.CONCRETE
		_add_box(out, boxes, c, 0.0, Vector3(width, from, foot.y), stone, style, rnd, FLOOR)
		for side in [-1.0, 1.0]:
			_add_box(out, boxes, c + Vector2(side * (gate + leg) * 0.5, 0), from, Vector3(leg, to - from, foot.y), stone, style, rnd, FLOOR)
		_add_box(out, boxes, c, to, Vector3(width, h - to, foot.y), stone, style, rnd, FLOOR)
		_line_opening(out, c, gate, foot.y, from, to, stone * 1.25, rnd, true)
		# Terrace garden: hedges, planters and a glass parapet
		for face in [-1.0, 1.0]:
			_push(out, "box", c + Vector2(0, face * (foot.y * 0.5 - 0.4)), from + 0.4, Vector3(gate - 1.2, 1.2, 0.12), Color(0.30, 0.38, 0.40), Lib.Style.PLAIN, rnd)
		for side in [-1.0, 1.0]:
			_push(detail, "box", c + Vector2(side * (gate * 0.5 - 1.6), 0), from + 0.4, Vector3(1.8, 0.7, foot.y - 5.0), stone * 0.8, Lib.Style.PLAIN, rnd)
			_push(detail, "box", c + Vector2(side * (gate * 0.5 - 1.6), 0), from + 1.1, Vector3(1.5, 1.0, foot.y - 5.4), Color(0.045, 0.095, 0.030), Lib.Style.PLAIN, rnd)
		# Balcony stacks relieve the facade
		for face in [-1.0, 1.0]:
			for side in [-1.0, 1.0]:
				var y := FLOOR
				while y < h - 1.0:
					_push(detail, "box", c + Vector2(side * (gate + leg) * 0.5, face * (foot.y * 0.5 + 0.6)), y, Vector3(6.6, 1.1, 1.3), stone * 1.2, Lib.Style.PLAIN, rnd)
					y += FLOOR
	_roof_clutter(detail, c + Vector2(foot.x * 0.25, 0), h, Vector2(16.0, foot.y), rng)
	_beacon(detail, c + Vector2(foot.x * 0.3, foot.y * 0.4), h)

# Smooth cladding on the sides, ceiling and (optionally) floor of an opening,
# with lit strips in the ceiling
func _line_opening(out: Dictionary, c: Vector2, gate: float, depth: float, from: float, to: float, color: Color, rnd: float, with_floor: bool) -> void:
	const T := 0.4
	for side in [-1.0, 1.0]:
		_push(out, "box", c + Vector2(side * (gate * 0.5 - T * 0.5), 0), from, Vector3(T, to - from, depth + 0.7), color, Lib.Style.PLAIN, rnd)
	_push(out, "box", c, to - T, Vector3(gate, T, depth + 0.7), color, Lib.Style.PLAIN, rnd)
	if with_floor:
		_push(out, "box", c, from, Vector3(gate, T, depth + 0.7), color * 0.8, Lib.Style.PLAIN, rnd)
	for k in range(3):
		_push(out, "box", c + Vector2((k - 1) * gate * 0.28, 0), to - T - 0.08, Vector3(0.5, 0.1, depth * 0.8), Color(1.0, 0.95, 0.82), Lib.Style.PLAIN, rnd)

func _skybridge(out: Dictionary, boxes: Array, a: Vector2, b: Vector2, y: float) -> void:
	var length := b.x - a.x
	var c := (a + b) * 0.5
	_add_box(out, boxes, c, y, Vector3(length, 3.6, 4.4), Color(0.30, 0.36, 0.40), Lib.Style.GLASS, 0.4, 3.6)
	for dy in [-0.5, 3.6]:
		_push(out, "box", c, y + dy, Vector3(length, 0.5, 5.0), Color(0.42, 0.42, 0.42), Lib.Style.PLAIN, 0.5)

func _roof_clutter(detail: Dictionary, c: Vector2, y: float, foot: Vector2, rng: RandomNumberGenerator) -> void:
	_push(detail, "box", c + Vector2(rng.randf_range(-0.2, 0.2), rng.randf_range(-0.2, 0.2)) * foot, y, Vector3(foot.x * 0.24, 3.2, foot.y * 0.26), Color(0.30, 0.29, 0.28), Lib.Style.PLAIN, rng.randf())
	for k in range(rng.randi_range(2, 5)):
		var at := c + Vector2(rng.randf_range(-0.38, 0.38), rng.randf_range(-0.38, 0.38)) * foot
		var s := rng.randf_range(1.2, 2.6)
		_push(detail, "box", at, y, Vector3(s, s * 0.7, s * 1.3), Color(0.42, 0.43, 0.43), Lib.Style.PLAIN, rng.randf())
		_push(detail, "drum", at, y + s * 0.7, Vector3(s * 0.7, 0.25, s * 0.7), Color(0.12, 0.12, 0.12), Lib.Style.PLAIN, 0.5)
	if rng.randf() < 0.4:
		_push(detail, "box", c + foot * 0.35, y, Vector3(0.12, 6.0, 0.12), Color(0.5, 0.5, 0.5), Lib.Style.PLAIN, 0.5)

func _water_tank(detail: Dictionary, at: Vector2, y: float) -> void:
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_push(detail, "box", at + Vector2(sx, sz) * 1.2, y, Vector3(0.22, 3.4, 0.22), Color(0.10, 0.09, 0.085), Lib.Style.PLAIN, 0.3)
	_push(detail, "drum", at, y + 3.3, Vector3(3.9, 3.9, 3.9), Color(0.20, 0.125, 0.075), Lib.Style.PLAIN, 0.6)
	_push(detail, "cone", at, y + 7.2, Vector3(4.3, 1.5, 4.3), Color(0.12, 0.10, 0.09), Lib.Style.PLAIN, 0.6)

func _fire_escape(detail: Dictionary, at: Vector2, face: float, h: float) -> void:
	var y := 5.0
	var k := 0
	var iron := Color(0.045, 0.042, 0.042)
	while y < h - 3.0:
		_push(detail, "box", at + Vector2(0, face * 0.65), y, Vector3(4.6, 0.10, 1.2), iron, Lib.Style.PLAIN, 0.5)
		_push(detail, "box", at + Vector2(0, face * 1.22), y + 0.95, Vector3(4.6, 0.06, 0.06), iron, Lib.Style.PLAIN, 0.5)
		for x in [-2.3, 0.0, 2.3]:
			_push(detail, "box", at + Vector2(x, face * 1.22), y, Vector3(0.06, 1.0, 0.06), iron, Lib.Style.PLAIN, 0.5)
		for i in range(6):  # stair flight as treads
			var t := i / 6.0
			_push(detail, "box", at + Vector2(lerpf(-1.6, 1.6, t if k % 2 == 0 else 1.0 - t), face * 0.75), y + t * 3.4, Vector3(0.45, 0.07, 0.7), iron, Lib.Style.PLAIN, 0.5)
		y += 3.4
		k += 1

func _beacon(detail: Dictionary, at: Vector2, y: float) -> void:
	_push(detail, "box", at, y, Vector3(0.5, 0.6, 0.5), Color(0.75, 0.03, 0.02), Lib.Style.PLAIN, 0.5)

# Lamps, signals, bins and parked cars along the two streets that start at
# this block's corner.
func _street_furniture(detail: Dictionary, parked: Array, corner: Vector2, rng: RandomNumberGenerator) -> void:
	var steel := Color(0.11, 0.115, 0.12)
	var edge := STREET * 0.5 + 0.7
	for axis in range(2):
		var length: float = BLOCK.x if axis == 0 else BLOCK.y
		var place := func(along: float, across: float) -> Vector2:
			return corner + (Vector2(along, across) if axis == 0 else Vector2(across, along))
		for side in [-1.0, 1.0]:
			var x := 14.0 + (11.0 if side > 0.0 else 0.0)
			while x < length - 10.0:
				var base: Vector2 = place.call(x, side * edge)
				var head: Vector2 = place.call(x, side * (edge - 1.9))
				var arm: Vector2 = place.call(x, side * (edge - 0.95))
				_push(detail, "box", base, 0.0, Vector3(0.18, 8.2, 0.18), steel, Lib.Style.PLAIN, 0.5)
				_push(detail, "box", arm, 8.1, Vector3(0.12, 0.12, 2.0) if axis == 0 else Vector3(2.0, 0.12, 0.12), steel, Lib.Style.PLAIN, 0.5)
				_push(detail, "box", head, 7.95, Vector3(0.34, 0.16, 0.8) if axis == 0 else Vector3(0.8, 0.16, 0.34), Color(0.55, 0.55, 0.52), Lib.Style.PLAIN, 0.5)
				x += 23.0
			if rng.randf() < 0.7:
				_push(detail, "drum", place.call(rng.randf_range(12.0, length - 12.0), side * (edge + 0.2)), 0.0, Vector3(0.6, 1.0, 0.6), Color(0.06, 0.10, 0.07), Lib.Style.PLAIN, 0.4)
			# Parked cars leave gaps now and then.
			x = 15.0
			while x < length - 15.0:
				if rng.randf() < 0.62:
					var at: Vector2 = place.call(x, side * (STREET * 0.5 - 1.15))
					parked.append([at, axis, side, rng.randi()])
				x += 6.1
	# Signal mast on the corner
	for s in [-1.0, 1.0]:
		var foot := corner + Vector2(s, s) * edge
		_push(detail, "box", foot, 0.0, Vector3(0.2, 6.4, 0.2), steel, Lib.Style.PLAIN, 0.5)
		_push(detail, "box", foot - Vector2(s * 2.6, 0), 6.2, Vector3(5.2, 0.14, 0.14), steel, Lib.Style.PLAIN, 0.5)
		var lamp := foot - Vector2(s * 4.6, 0)
		_push(detail, "box", lamp, 5.3, Vector3(0.36, 1.15, 0.34), Color(0.035, 0.035, 0.035), Lib.Style.PLAIN, 0.5)
		for k in range(3):
			_push(detail, "box", lamp + Vector2(0, s * 0.18), 5.42 + k * 0.35, Vector3(0.22, 0.22, 0.05), [Color(0.02, 0.10, 0.05), Color(0.12, 0.08, 0.01), Color(0.80, 0.03, 0.02)][k], Lib.Style.PLAIN, 0.5)

# Moving cars: the pattern depends only on the street, so neighboring chunks
# continue it and cars cross the border seamlessly.
func _cars(key: Vector2i, parked: Array) -> Dictionary:
	var size := BLOCK * Vector2(CHUNK_BLOCKS)
	var out: Dictionary = {}
	for axis in range(2):
		var streets: int = CHUNK_BLOCKS.y if axis == 0 else CHUNK_BLOCKS.x
		for i in range(streets):
			var line := (key.y if axis == 0 else key.x) * streets + i
			var rng := RandomNumberGenerator.new()
			rng.seed = hash(Vector2i(line, axis))
			var at := i * (BLOCK.y if axis == 0 else BLOCK.x)
			for dir in [-1.0, 1.0]:
				var x: float = -dir * 1.7
				var a := Vector3(0, 0.02, at - x) if axis == 0 else Vector3(at + x, 0.02, 0)
				var b := a + (Vector3(size.x, 0, 0) if axis == 0 else Vector3(0, 0, size.y))
				var lane := [a, b, 10.0 + rng.randf() * 3.0, rng.randf_range(32.0, 60.0)] if dir > 0.0 else [b, a, 10.0 + rng.randf() * 3.0, rng.randf_range(32.0, 60.0)]
				_merge(out, Traffic.buffers([lane], rng, 0.10, true))
	var colors := RandomNumberGenerator.new()
	for p in parked:
		colors.seed = p[3]
		var forward := (Vector3(p[2], 0, 0) if p[1] == 0 else Vector3(0, 0, -p[2])) * 20.0
		var c := Vector3(p[0].x, 0.02, p[0].y)
		var one := Traffic.buffers([[c - forward, c + forward, 0.0, 40.0]], colors, 0.0, true)
		one["car"][16] = 0.5  # halfway along its 40 m path = at c
		_merge(out, one)
	return out

static func _merge(into: Dictionary, from: Dictionary) -> void:
	for kind in from:
		if into.has(kind):
			into[kind].append_array(from[kind])
		else:
			into[kind] = from[kind]
