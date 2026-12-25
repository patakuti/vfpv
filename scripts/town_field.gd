extends Node3D

# Streams invented but plausible buildings around the player on the street
# grid that shaders/coast_ground.gdshader paints. Used by the real-world
# stages; these are NOT copies of the real buildings there.
#
# The provider (coast_scenery.gd) supplies, thread-safe:
#   town_density(x, z) -> float   0-1 share of built lots
#   town_style(x, z, rnd) -> String   one of the styles in _build_lot()
#   height_on_inner(x, z) -> float
#   TOWN: {angle, block: Vector2, street}

const Lib = preload("res://scripts/building_library.gd")

const CHUNK_BLOCKS := Vector2i(2, 3)
const WALK: float = 1.8          # sidewalk width, as in the shader
const COLLISION_RADIUS: float = 420.0
const MAX_FINISH_PER_FRAME: int = 2

var _provider: Object
var _player: Node3D
var _radius: float = 1500.0
var _block: Vector2
var _angle: float
var _street: float
var _material: ShaderMaterial
var _chunks: Dictionary = {}   # Vector2i -> {node, boxes, body}
var _tasks: Dictionary = {}
var _results: Dictionary = {}
var _mutex := Mutex.new()
var _queue: Array = []
var _last_scan := Vector3(INF, INF, INF)
var _threaded: bool = OS.has_feature("threads")

func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func start(provider: Object, player: Node3D, town: Dictionary, radius: float) -> void:
	_provider = provider
	_player = player
	_radius = radius
	_block = town["block"]
	_angle = town["angle"]
	_street = town["street"]
	rotation.y = _angle  # children live in street-grid coordinates
	_material = Lib.material()
	for kind in ["box", "gable", "hip", "drum", "cone"]:
		Lib.mesh(kind)

func material() -> ShaderMaterial:
	return _material

func set_radius(radius: float) -> void:
	_radius = radius
	_last_scan = Vector3(INF, INF, INF)

func _exit_tree() -> void:
	# Workers may still be reading the provider.
	for key in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[key])
	_tasks.clear()

func _to_grid(x: float, z: float) -> Vector2:
	return Vector2(cos(_angle) * x - sin(_angle) * z, sin(_angle) * x + cos(_angle) * z)

func _to_world(t: Vector2) -> Vector2:
	return Vector2(cos(_angle) * t.x + sin(_angle) * t.y, -sin(_angle) * t.x + cos(_angle) * t.y)

func _process(_delta: float) -> void:
	if not _player:
		return
	var pos := _player.global_position
	if Vector2(pos.x - _last_scan.x, pos.z - _last_scan.z).length() > 25.0:
		_last_scan = pos
		_scan(pos)
	_collect()
	var budget := 2 if _threaded else 1
	while budget > 0 and not _queue.is_empty() and _tasks.size() < 5:
		var key: Vector2i = _queue.pop_back()[1]
		if _tasks.has(key) or _chunks.has(key):
			continue
		_tasks[key] = WorkerThreadPool.add_task(_build_chunk.bind(key), false, "town")
		budget -= 1

func _distance(key: Vector2i, t: Vector2) -> float:
	var size := _block * Vector2(CHUNK_BLOCKS)
	var lo := Vector2(key) * size
	return Vector2(maxf(maxf(lo.x - t.x, t.x - lo.x - size.x), 0.0), maxf(maxf(lo.y - t.y, t.y - lo.y - size.y), 0.0)).length()

func _scan(pos: Vector3) -> void:
	var t := _to_grid(pos.x, pos.z)
	var size := _block * Vector2(CHUNK_BLOCKS)
	var c := Vector2i((t / size).floor())
	var n := Vector2i((Vector2.ONE * _radius / size).ceil())
	_queue.clear()
	for z in range(c.y - n.y, c.y + n.y + 1):
		for x in range(c.x - n.x, c.x + n.x + 1):
			var key := Vector2i(x, z)
			var d := _distance(key, t)
			if d <= _radius and not _chunks.has(key):
				_queue.append([d, key])
	_queue.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	for key in _chunks.keys():
		var d := _distance(key, t)
		var chunk: Dictionary = _chunks[key]
		if d > _radius + 100.0:
			if chunk["node"]:
				chunk["node"].queue_free()
			_chunks.erase(key)
			continue
		_update_collision(chunk, d)

# Bodies exist only near the player; thousands of static boxes add up.
func _update_collision(chunk: Dictionary, d: float) -> void:
	if not chunk["node"]:
		return
	if d < COLLISION_RADIUS and not chunk["body"]:
		var body := StaticBody3D.new()
		for b in chunk["boxes"]:
			var shape := BoxShape3D.new()
			shape.size = b[1]
			var col := CollisionShape3D.new()
			col.shape = shape
			col.position = b[0]
			body.add_child(col)
		chunk["node"].add_child(body)
		chunk["body"] = body
	elif d > COLLISION_RADIUS + 80.0 and chunk["body"]:
		chunk["body"].queue_free()
		chunk["body"] = null

func _collect() -> void:
	var done := 0
	for key in _tasks.keys():
		if done >= MAX_FINISH_PER_FRAME:
			return
		if not WorkerThreadPool.is_task_completed(_tasks[key]):
			continue
		WorkerThreadPool.wait_for_task_completion(_tasks[key])
		_tasks.erase(key)
		_mutex.lock()
		var result: Array = _results[key]
		_results.erase(key)
		_mutex.unlock()
		var chunk := {"node": null, "boxes": result[1], "body": null}
		if not result[0].is_empty() or result.size() > 2:
			var node := Node3D.new()
			var origin := Vector2(key) * _block * Vector2(CHUNK_BLOCKS)
			node.position = Vector3(origin.x, 0.0, origin.y)
			Lib.instantiate(node, result[0], _material)
			if result.size() > 2:
				_decorate(node, result[2])
			add_child(node)
			chunk["node"] = node
			var t := _to_grid(_player.global_position.x, _player.global_position.z)
			_update_collision(chunk, _distance(key, t))
		_chunks[key] = chunk
		done += 1

# Hook for city_blocks.gd, whose _build_chunk() returns a third element.
func _decorate(_node: Node3D, _extra: Dictionary) -> void:
	pass

# --- Worker side ---

func _build_chunk(key: Vector2i) -> void:
	var out: Dictionary = {}
	var boxes: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var inset := _street * 0.5 + WALK
	for bz in range(CHUNK_BLOCKS.y):
		for bx in range(CHUNK_BLOCKS.x):
			var corner := Vector2(bx, bz) * _block
			var origin := Vector2(key) * _block * Vector2(CHUNK_BLOCKS) + corner
			var mid := _to_world(origin + _block * 0.5)
			var density: float = _provider.town_density(mid.x, mid.y)
			if density < 0.05:
				continue
			var style: String = _provider.town_style(mid.x, mid.y, rng.randf())
			var pitch: float = {"office": 27.0, "tower": 38.0, "block": 19.0}.get(style, 11.5)
			var length := _block.x - inset * 2.0
			var lots := maxi(int(length / pitch), 1)
			var width := length / lots
			var depth := (_block.y - inset * 2.0) * 0.5
			for row in range(2):
				for i in range(lots):
					var rnd := [rng.randf(), rng.randf(), rng.randf(), rng.randf(), rng.randf()]
					if rng.randf() > density:
						continue
					var center := corner + Vector2(inset + (i + 0.5) * width, inset + (row + 0.5) * depth)
					_build_lot(out, boxes, style, center, Vector2(key) * _block * Vector2(CHUNK_BLOCKS), Vector2(width, depth), -1.0 if row == 0 else 1.0, rnd)
	_mutex.lock()
	_results[key] = [out, boxes]
	_mutex.unlock()

# c = lot center in the chunk; front = -1/+1, the side of the lot facing the
# street along local z.
func _build_lot(out: Dictionary, boxes: Array, style: String, c: Vector2, chunk_origin: Vector2, lot: Vector2, front: float, r: Array) -> void:
	var lo := INF
	var hi := -INF
	for k in [Vector2(-0.4, -0.4), Vector2(0.4, -0.4), Vector2(-0.4, 0.4), Vector2(0.4, 0.4)]:
		var w := _to_world(chunk_origin + c + lot * k)
		if _provider.town_density(w.x, w.y) < 0.1:
			return
		var h: float = _provider.height_on_inner(w.x, w.y)
		lo = minf(lo, h)
		hi = maxf(hi, h)
	if lo < 0.8 or hi - lo > 6.0:
		return
	var base := lo - 0.5
	var extra := hi - lo + 0.5  # keeps the full height above the uphill side
	var size: Vector3
	var at := c
	match style:
		"japan_house":
			size = Vector3(lerpf(7.5, 9.8, r[0]), 5.6 if r[1] > 0.25 else 3.2, lerpf(7.0, 10.0, r[2]))
			at.y += front * (lot.y * 0.5 - size.z * 0.5 - lerpf(1.5, 4.0, r[3]))
			var walls: Color = [Color(0.56, 0.52, 0.44), Color(0.62, 0.60, 0.56), Color(0.30, 0.23, 0.17), Color(0.46, 0.41, 0.33), Color(0.20, 0.16, 0.13)][int(r[4] * 4.99)]
			var tiles: Color = [Color(0.075, 0.080, 0.090), Color(0.11, 0.11, 0.115), Color(0.17, 0.095, 0.065), Color(0.09, 0.085, 0.08)][int(r[3] * 3.99)]
			_add_box(out, boxes, at, base, Vector3(size.x, size.y + extra, size.z), walls, Lib.Style.PLASTER, r[0], 2.8)
			_add_roof(out, boxes, at, base + size.y + extra, size, 0.27, "hip" if r[2] > 0.5 else "gable", tiles, r[1])
			if r[1] > 0.6:  # single-story wing
				var wing := Vector3(size.x * 0.55, 2.9 + extra, 3.6)
				var wing_at := at - Vector2(size.x * 0.2, front * (size.z * 0.5 + 1.7))
				_add_box(out, boxes, wing_at, base, wing, walls, Lib.Style.PLASTER, r[2], 2.8)
				_add_roof(out, boxes, wing_at, base + wing.y, wing, 0.25, "gable", tiles, r[2])
		"sf_row":
			# Attached two to four story houses in washed pastels
			size = Vector3(lot.x * 0.985, [6.6, 9.4, 9.4, 12.4][int(r[1] * 3.99)], lerpf(13.0, 17.0, r[2]))
			at.y += front * (lot.y * 0.5 - size.z * 0.5 - 1.2)
			var pastel: Color = [Color(0.66, 0.62, 0.52), Color(0.56, 0.60, 0.62), Color(0.64, 0.52, 0.42), Color(0.68, 0.67, 0.64), Color(0.45, 0.52, 0.46), Color(0.62, 0.55, 0.36)][int(r[4] * 5.99)]
			_add_box(out, boxes, at, base, Vector3(size.x, size.y + extra, size.z), pastel, Lib.Style.PLASTER, r[0], 3.1)
			# Bay window column
			_push(out, "box", at + Vector2((r[3] - 0.5) * size.x * 0.4, front * (size.z * 0.5 + 0.4)), base + 3.0 + extra, Vector3(size.x * 0.38, size.y - 3.3, 1.0), pastel * 1.05, Lib.Style.PLASTER, r[3], 3.1)
			if r[2] > 0.55:
				_add_roof(out, boxes, at, base + size.y + extra, size, 0.3, "gable", Color(0.12, 0.10, 0.09), r[1], PI * 0.5)
		"london_terrace":
			size = Vector3(lot.x, lerpf(10.0, 15.5, floorf(r[1] * 3.0) / 2.0), lerpf(11.0, 14.0, r[2]))
			at.y += front * (lot.y * 0.5 - size.z * 0.5 - 0.8)
			var brick: Color = [Color(0.36, 0.25, 0.15), Color(0.27, 0.13, 0.085), Color(0.40, 0.32, 0.20), Color(0.52, 0.48, 0.41), Color(0.24, 0.17, 0.12)][int(r[4] * 4.99)]
			_add_box(out, boxes, at, base, Vector3(size.x, size.y + extra, size.z), brick, Lib.Style.BRICK, r[0], 3.2, r[3] > 0.6)
			_push(out, "box", at + Vector2(0, front * (size.z * 0.5 + 0.12)), base + size.y + extra - 0.55, Vector3(size.x, 0.55, 0.5), Color(0.50, 0.47, 0.41), Lib.Style.PLAIN, r[0])
			if r[2] > 0.3:
				_add_roof(out, boxes, at, base + size.y + extra, size, 0.24, "gable", Color(0.085, 0.09, 0.105), r[1])
			# Chimney stack with pots
			var stack := at + Vector2(size.x * 0.44, 0.0)
			_push(out, "box", stack, base + size.y + extra, Vector3(0.9, 3.6, 2.4), brick * 0.85, Lib.Style.PLAIN, r[3])
			for k in range(3):
				_push(out, "box", stack + Vector2(0, (k - 1) * 0.7), base + size.y + extra + 3.6, Vector3(0.28, 0.6, 0.28), Color(0.38, 0.19, 0.11), Lib.Style.PLAIN, r[3])
		"block":
			size = Vector3(lot.x * 0.90, lerpf(12.0, 27.0, r[1] * r[1]), lerpf(13.0, 18.0, r[2]))
			var paint: Color = [Color(0.52, 0.50, 0.46), Color(0.60, 0.58, 0.54), Color(0.38, 0.28, 0.21), Color(0.44, 0.45, 0.46)][int(r[4] * 3.99)]
			_add_box(out, boxes, at, base, Vector3(size.x, size.y + extra, size.z), paint, Lib.Style.CONCRETE if r[3] > 0.4 else Lib.Style.PLASTER, r[0], 3.1, r[2] > 0.5)
			_add_roof_units(out, at, base + size.y + extra, size, r)
		"office", "tower":
			var tall := lerpf(45.0, 150.0, r[1] * r[1]) if style == "tower" else lerpf(20.0, 42.0, r[1])
			size = Vector3(lot.x * 0.90, tall, lot.y * lerpf(0.80, 0.95, r[2]))
			var glassy: bool = r[3] > (0.25 if style == "tower" else 0.55)
			var tint: Color = [Color(0.30, 0.38, 0.42), Color(0.26, 0.33, 0.30), Color(0.38, 0.40, 0.42), Color(0.24, 0.30, 0.40)][int(r[4] * 3.99)]
			var stone: Color = [Color(0.54, 0.50, 0.42), Color(0.46, 0.45, 0.43), Color(0.36, 0.24, 0.17), Color(0.60, 0.57, 0.51)][int(r[4] * 3.99)]
			_add_box(out, boxes, at, base, Vector3(size.x, size.y + extra, size.z), tint if glassy else stone, Lib.Style.GLASS if glassy else (Lib.Style.PIERS if r[0] > 0.5 else Lib.Style.CONCRETE), r[0], 3.8, true)
			_add_roof_units(out, at, base + size.y + extra, size, r)

func _push(out: Dictionary, kind: String, at: Vector2, y: float, size: Vector3, color: Color, style: int, rnd: float, floor_h: float = 3.0, shops: bool = false, yaw: float = 0.0) -> void:
	Lib.push(out, kind, Vector3(at.x, y, at.y), size, yaw, color, style, rnd, floor_h, shops)

func _add_box(out: Dictionary, boxes: Array, at: Vector2, y: float, size: Vector3, color: Color, style: int, rnd: float, floor_h: float, shops: bool = false) -> void:
	_push(out, "box", at, y, size, color, style, rnd, floor_h, shops)
	boxes.append([Vector3(at.x, y + size.y * 0.5, at.y), size])

func _add_roof(out: Dictionary, boxes: Array, at: Vector2, y: float, size: Vector3, pitch: float, kind: String, color: Color, rnd: float, yaw: float = 0.0) -> void:
	var across := size.x if yaw != 0.0 else size.z
	var along := size.z if yaw != 0.0 else size.x
	var rise := across * pitch
	_push(out, kind, at, y, Vector3(along + 1.0, rise, across + 1.2), color, Lib.Style.TILE_ROOF, rnd, 3.0, false, yaw)
	boxes.append([Vector3(at.x, y + rise * 0.3, at.y), Vector3(size.x * 0.8, rise * 0.6, size.z * 0.8)])

func _add_roof_units(out: Dictionary, at: Vector2, y: float, size: Vector3, r: Array) -> void:
	_push(out, "box", at + Vector2((r[0] - 0.5) * size.x * 0.4, (r[2] - 0.5) * size.z * 0.4), y, Vector3(size.x * 0.28, 3.4, size.z * 0.3), Color(0.40, 0.40, 0.39), Lib.Style.PLAIN, r[1])
	for k in range(4):
		var a: float = fmod(r[k] * 7.3, 1.0) - 0.5
		var b: float = fmod(r[k] * 13.7, 1.0) - 0.5
		_push(out, "box", at + Vector2(a * size.x * 0.75, b * size.z * 0.75), y, Vector3(1.8, 1.3, 1.4), Color(0.50, 0.50, 0.49), Lib.Style.PLAIN, r[k])
