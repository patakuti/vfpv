extends Node3D

# ─── Path parameters ───────────────────────────────────────────────────────
const SEGMENT_LENGTH: float = 30.0
const TUBE_RADIUS: float = 20.0
const TUBE_SIDES: int = 16
const LOOK_AHEAD: int = 25
const LOOK_BEHIND: int = 10
const SEGS_PER_FRAME: int = 2
const MAX_YAW_PER_SEG: float = 2.5
const MAX_PITCH_PER_SEG: float = 3.0
const MAX_PITCH_Y: float = 0.08  # sin(~4.6°): limits vertical pitch for Android playability

# ─── Visual ────────────────────────────────────────────────────────────────
const COLOR_WALL: Color = Color(0.08, 0.08, 0.10)
const COLOR_RING_A: Color = Color(0.0, 0.80, 1.0)
const COLOR_RING_B: Color = Color(1.0, 0.10, 0.85)
const COLOR_SPINE: Color = Color(0.95, 0.95, 0.95)
const RING_INTERVAL: int = 4  # bright ring every N segments

# ─── Rivals ────────────────────────────────────────────────────────────────
const RivalModels = preload("res://scripts/rival_models.gd")

const RIVAL_SPAWN_AHEAD: float = 140.0
const RIVAL_SPAWN_BEHIND: float = 60.0
const RIVAL_DESPAWN_BEHIND: float = 110.0
const RIVAL_DESPAWN_AHEAD: float = 260.0
const RIVAL_START_DISTANCES: Array[float] = [22.0, 40.0, 62.0, 88.0, 118.0]
const RIVAL_MAX: int = 12
const RIVAL_OVERTAKER_SHARE: float = 0.3
const RIVAL_FORMATION_SHARE: float = 0.2
const RIVAL_LANE: float = 0.38   # share of the tube radius for the base position
const RIVAL_SWAY: float = 0.17   # and for weaving around it

# ─── State ─────────────────────────────────────────────────────────────────
var _enabled: bool = false
var _player: Node3D

# Control point arrays — index 0 maps to global index _base_idx
var _ctrl_pos: Array[Vector3] = []
var _ctrl_tan: Array[Vector3] = []
var _ctrl_norm: Array[Vector3] = []
var _base_idx: int = 0  # global index of _ctrl_pos[0]
var _gen_idx: int = 0   # global index of next point to generate

var _segments: Dictionary = {}  # global_seg_idx -> StaticBody3D
var _player_seg: int = 0
var _player_dist: float = 0.0

var _rivals: Array = []  # Array of Dictionary
var _rival_timer: float = 0.0

var _noise_yaw: FastNoiseLite
var _noise_pitch: FastNoiseLite
var _mat_wall: ShaderMaterial

# ─── Init ──────────────────────────────────────────────────────────────────
func _ready() -> void:
	_noise_yaw = FastNoiseLite.new()
	_noise_yaw.noise_type = FastNoiseLite.TYPE_PERLIN
	_noise_yaw.seed = randi()
	_noise_yaw.frequency = 0.05
	_noise_yaw.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise_yaw.fractal_octaves = 2

	_noise_pitch = FastNoiseLite.new()
	_noise_pitch.noise_type = FastNoiseLite.TYPE_PERLIN
	_noise_pitch.seed = randi()
	_noise_pitch.frequency = 0.035
	_noise_pitch.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise_pitch.fractal_octaves = 2

	_mat_wall = ShaderMaterial.new()
	_mat_wall.shader = load("res://shaders/tube_wall.gdshader")

# ─── Public API ────────────────────────────────────────────────────────────
func activate(player: Node3D) -> void:
	_player = player
	_enabled = true
	_reset()
	if player.has_method("set_spawn"):
		# Spawn player LOOK_BEHIND segments inside the tube so the tube
		# extends behind them and they cannot escape through the entrance.
		var tan := _ctrl_tan[LOOK_BEHIND]
		player.set_spawn(_ctrl_pos[LOOK_BEHIND], Vector3(0.0, atan2(-tan.x, -tan.z), 0.0))
	if "tube_manager" in player:
		player.tube_manager = self

func deactivate() -> void:
	_enabled = false
	if _player and "tube_manager" in _player:
		_player.tube_manager = null
	_player = null
	_clear_all()

func get_tube_info_near(pos: Vector3) -> Dictionary:
	if _ctrl_pos.is_empty():
		return {"center": pos, "tangent": Vector3(0.0, 0.0, -1.0)}
	var local_cur: int = clamp(_player_seg - _base_idx, 0, _ctrl_pos.size() - 1)
	var lo: int = max(0, local_cur - 5)
	var hi: int = min(_ctrl_pos.size() - 1, local_cur + 5)
	var best_li: int = lo
	var best_dsq: float = INF
	for li in range(lo, hi + 1):
		var dsq: float = pos.distance_squared_to(_ctrl_pos[li])
		if dsq < best_dsq:
			best_dsq = dsq
			best_li = li
	return {"center": _ctrl_pos[best_li], "tangent": _ctrl_tan[best_li]}

func set_quality(_mode: String) -> void:
	pass  # Tube stage has no quality presets

# ─── Internal ──────────────────────────────────────────────────────────────
func _reset() -> void:
	_clear_all()
	_ctrl_pos.clear()
	_ctrl_tan.clear()
	_ctrl_norm.clear()
	_base_idx = 0
	_gen_idx = 0
	# Player starts LOOK_BEHIND segments inside so the tube exists behind them
	_player_seg = LOOK_BEHIND
	_player_dist = float(LOOK_BEHIND) * SEGMENT_LENGTH
	_rival_timer = 0.0

	# Tube origin at world (0, 80, 0) facing -Z
	_ctrl_pos.append(Vector3(0.0, 80.0, 0.0))
	_ctrl_tan.append(Vector3(0.0, 0.0, -1.0))
	_ctrl_norm.append(Vector3(0.0, 1.0, 0.0))
	_gen_idx = 1

	# Pre-generate enough points to cover behind and ahead of spawn
	for _i in range(LOOK_BEHIND + LOOK_AHEAD + 2):
		_generate_next_point()

	# Build all initial segments so the tube is fully enclosed on entry
	for si in range(LOOK_BEHIND + LOOK_AHEAD):
		_create_segment(si)
	for ahead in RIVAL_START_DISTANCES:
		_spawn_rival(ahead)

func _clear_all() -> void:
	for key in _segments:
		_segments[key].queue_free()
	_segments.clear()
	for r in _rivals:
		if r.has("node") and r.node:
			r.node.queue_free()
	_rivals.clear()

func _process(delta: float) -> void:
	if not _enabled or not _player:
		return

	# Speed-linked shader: scan wave and glitch track player velocity (saturates at 150 m/s)
	var speed_ratio := clampf(float(_player.speed) / 150.0, 0.0, 1.0)
	_mat_wall.set_shader_parameter("scan_speed", lerpf(0.3, 2.5, speed_ratio))
	_mat_wall.set_shader_parameter("glitch_intensity", speed_ratio * speed_ratio * 0.8)

	_player_seg = _find_player_seg()
	_player_dist = float(_player_seg) * SEGMENT_LENGTH

	# Ensure enough control points ahead of player
	var need_to := _player_seg + LOOK_AHEAD + 2
	while _gen_idx <= need_to:
		_generate_next_point()

	# Create missing segments around player
	var created := 0
	for si in range(max(0, _player_seg - LOOK_BEHIND), _player_seg + LOOK_AHEAD):
		if not _segments.has(si) and created < SEGS_PER_FRAME:
			_create_segment(si)
			created += 1

	# Remove segments that are too far away
	var to_remove_segs: Array[int] = []
	for si in _segments:
		if si < _player_seg - LOOK_BEHIND - 1 or si >= _player_seg + LOOK_AHEAD + 1:
			to_remove_segs.append(si)
	for si in to_remove_segs:
		_segments[si].queue_free()
		_segments.erase(si)

	# Trim old control points to save memory
	var trim_to := _player_seg - LOOK_BEHIND - 2
	if trim_to > _base_idx:
		var count := trim_to - _base_idx
		_ctrl_pos = _ctrl_pos.slice(count)
		_ctrl_tan = _ctrl_tan.slice(count)
		_ctrl_norm = _ctrl_norm.slice(count)
		_base_idx = trim_to

	_update_rivals(delta)

	_rival_timer -= delta
	if _rival_timer <= 0.0 and _rivals.size() < RIVAL_MAX:
		_spawn_rival()
		_rival_timer = randf_range(0.5, 1.6)

# ─── Path generation ───────────────────────────────────────────────────────
func _find_player_seg() -> int:
	if _ctrl_pos.size() < 2:
		return _player_seg
	var best: int = _player_seg
	var best_dsq: float = INF
	var local_cur: int = clamp(_player_seg - _base_idx, 0, _ctrl_pos.size() - 1)
	var lo: int = max(0, local_cur - 3)
	var hi: int = min(_ctrl_pos.size() - 2, local_cur + 6)
	for li in range(lo, hi + 1):
		var dsq: float = _player.global_position.distance_squared_to(_ctrl_pos[li])
		if dsq < best_dsq:
			best_dsq = dsq
			best = li + _base_idx
	return best

func _generate_next_point() -> void:
	var li := _gen_idx - 1 - _base_idx
	if li < 0 or li >= _ctrl_pos.size():
		return

	var prev_pos := _ctrl_pos[li]
	var prev_tan := _ctrl_tan[li]
	var prev_norm := _ctrl_norm[li]

	var t := float(_gen_idx)
	var yaw_d := _noise_yaw.get_noise_1d(t) * MAX_YAW_PER_SEG
	var pitch_d := _noise_pitch.get_noise_1d(t) * MAX_PITCH_PER_SEG

	var right := prev_tan.cross(Vector3.UP)
	if right.length_squared() < 0.001:
		right = prev_tan.cross(Vector3.FORWARD)
	right = right.normalized()

	var new_tan := prev_tan.rotated(Vector3.UP, deg_to_rad(yaw_d))
	new_tan = new_tan.rotated(right, deg_to_rad(pitch_d)).normalized()

	# Clamp to prevent vertical loops (no upside-down flying)
	if abs(new_tan.y) > MAX_PITCH_Y:
		new_tan.y = sign(new_tan.y) * MAX_PITCH_Y
		new_tan = new_tan.normalized()

	# Rotation-minimizing frame: project prev_norm onto plane ⊥ new_tan
	var dp := prev_norm.dot(new_tan)
	var new_norm := (prev_norm - new_tan * dp).normalized()
	# Gently bias toward world up to prevent cumulative roll drift
	new_norm = new_norm.lerp(Vector3.UP, 0.05).normalized()
	dp = new_norm.dot(new_tan)
	new_norm = (new_norm - new_tan * dp).normalized()
	if new_norm.y < 0.0:
		new_norm = -new_norm

	_ctrl_pos.append(prev_pos + new_tan * SEGMENT_LENGTH)
	_ctrl_tan.append(new_tan)
	_ctrl_norm.append(new_norm)
	_gen_idx += 1

# ─── Tube segment mesh ─────────────────────────────────────────────────────
func _ring_color(global_ring_idx: int) -> Color:
	if global_ring_idx % RING_INTERVAL == 0:
		return COLOR_RING_A if (global_ring_idx / RING_INTERVAL) % 2 == 0 else COLOR_RING_B
	return COLOR_WALL

func _create_segment(seg_idx: int) -> void:
	var ls := seg_idx - _base_idx
	var le := ls + 1
	if ls < 0 or le >= _ctrl_pos.size():
		return

	var ps := _ctrl_pos[ls]; var ts := _ctrl_tan[ls]; var ns := _ctrl_norm[ls]
	var pe := _ctrl_pos[le]; var te := _ctrl_tan[le]; var ne := _ctrl_norm[le]
	var rs := ts.cross(ns).normalized()
	var re := te.cross(ne).normalized()

	var c_s := _ring_color(seg_idx)
	var c_e := _ring_color(seg_idx + 1)

	var vs := PackedVector3Array(); vs.resize(TUBE_SIDES)
	var ve := PackedVector3Array(); ve.resize(TUBE_SIDES)
	var cs := PackedColorArray();  cs.resize(TUBE_SIDES)
	var ce := PackedColorArray();  ce.resize(TUBE_SIDES)

	for i in range(TUBE_SIDES):
		var angle := TAU * float(i) / float(TUBE_SIDES)
		var ca := cos(angle); var sa := sin(angle)
		vs[i] = ps + ns * ca * TUBE_RADIUS + rs * sa * TUBE_RADIUS
		ve[i] = pe + ne * ca * TUBE_RADIUS + re * sa * TUBE_RADIUS
		# Spine: top vertex (i == 0, the normal direction) is white for orientation
		cs[i] = COLOR_SPINE if i == 0 else c_s
		ce[i] = COLOR_SPINE if i == 0 else c_e

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	for i in range(TUBE_SIDES):
		var i1 := (i + 1) % TUBE_SIDES
		# UV: U = circumferential (0..1), V = segment index (integer = ring boundary).
		# i+1 used for U1 (not i1) to avoid wrapping at the seam face.
		var u0 := float(i)     / float(TUBE_SIDES)
		var u1 := float(i + 1) / float(TUBE_SIDES)
		var v0 := float(seg_idx)
		var v1 := float(seg_idx + 1)
		# Reversed winding so face normals point inward (toward tube center).
		# CULL_BACK culls the outer face; inner face is rendered and collision
		# normals point inward so god-mode bounce pushes player back inside.
		st.set_color(cs[i]);  st.set_uv(Vector2(u0, v0)); st.add_vertex(vs[i])
		st.set_color(cs[i1]); st.set_uv(Vector2(u1, v0)); st.add_vertex(vs[i1])
		st.set_color(ce[i]);  st.set_uv(Vector2(u0, v1)); st.add_vertex(ve[i])
		st.set_color(ce[i]);  st.set_uv(Vector2(u0, v1)); st.add_vertex(ve[i])
		st.set_color(cs[i1]); st.set_uv(Vector2(u1, v0)); st.add_vertex(vs[i1])
		st.set_color(ce[i1]); st.set_uv(Vector2(u1, v1)); st.add_vertex(ve[i1])

	var mesh := st.commit()

	var body := StaticBody3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _mat_wall
	body.add_child(mi)

	var col := CollisionShape3D.new()
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(mesh.get_faces())
	col.shape = shape
	body.add_child(col)

	add_child(body)
	_segments[seg_idx] = body

# ─── Path sampling for rivals ──────────────────────────────────────────────
func _sample_path(path_dist: float) -> Dictionary:
	var si := int(path_dist / SEGMENT_LENGTH)
	var t := fmod(path_dist, SEGMENT_LENGTH) / SEGMENT_LENGTH
	var ls := si - _base_idx
	var le := ls + 1
	if ls < 0 or le >= _ctrl_pos.size():
		return {}
	return {
		"pos": _ctrl_pos[ls].lerp(_ctrl_pos[le], t),
		"tan": _ctrl_tan[ls].lerp(_ctrl_tan[le], t).normalized(),
		"norm": _ctrl_norm[ls].lerp(_ctrl_norm[le], t).normalized(),
	}


# ─── Rivals ────────────────────────────────────────────────────────────────
func _update_rivals(delta: float) -> void:
	for i in range(_rivals.size() - 1, -1, -1):
		var r: Dictionary = _rivals[i]
		r.path_dist += r.speed * delta
		r.age += delta
		var ahead: float = r.path_dist - _player_dist
		var sample: Dictionary = _sample_path(r.path_dist)
		if ahead < -RIVAL_DESPAWN_BEHIND or ahead > RIVAL_DESPAWN_AHEAD or sample.is_empty():
			r.node.queue_free()
			_rivals.remove_at(i)
			continue
		var tan: Vector3 = sample["tan"]
		var norm: Vector3 = sample["norm"]
		var right: Vector3 = tan.cross(norm).normalized()
		# Weave around the base position; bank into the sideways movement.
		var t: float = r.age * r.rate + r.phase
		var sway := Vector2(sin(t), sin(t * 1.37 + 1.0) * 0.7) * TUBE_RADIUS * RIVAL_SWAY
		var drift: float = cos(t) * r.rate * TUBE_RADIUS * RIVAL_SWAY
		var off: Vector2 = r.offset + sway
		var pos: Vector3 = sample["pos"] + norm * off.y + right * off.x
		var basis := Basis(right, norm, -tan) * Basis(Vector3.UP, -drift * 0.02) * Basis(Vector3.BACK, clampf(-drift * 0.09, -0.9, 0.9))
		# Grow in over the first moments instead of popping up.
		r.node.global_transform = Transform3D(basis.scaled_local(Vector3.ONE * r.size * smoothstep(0.0, 0.6, r.age)), pos)
		for s in r.spinners:
			s[0].rotate_object_local(s[1], s[2] * delta)

# ahead: distance from the player, or 0 to pick a place out of sight.
func _spawn_rival(ahead: float = 0.0) -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var player_speed: float = _player.speed if _player else 80.0
	var overtaking := ahead == 0.0 and rng.randf() < RIVAL_OVERTAKER_SHARE
	var start := _player_dist + (ahead if ahead > 0.0 else (-RIVAL_SPAWN_BEHIND if overtaking else RIVAL_SPAWN_AHEAD))
	var speed := clampf(player_speed + (rng.randf_range(8.0, 20.0) if overtaking else rng.randf_range(-20.0, -6.0)), 10.0, 400.0)
	var angle := rng.randf() * TAU
	var base := Vector2(cos(angle), sin(angle)) * sqrt(rng.randf_range(0.15, 1.0)) * TUBE_RADIUS * RIVAL_LANE
	var type: String = RivalModels.TYPES[rng.randi() % RivalModels.TYPES.size()]
	var phase := rng.randf() * TAU
	var rate := rng.randf_range(0.5, 1.1)
	if rng.randf() < RIVAL_FORMATION_SHARE and _rivals.size() <= RIVAL_MAX - 3:
		# Three of a kind in a V, moving as one
		var livery := rng.randi()
		for slot in [Vector3(0, 0, 0), Vector3(-3.6, -0.6, 7.0), Vector3(3.6, -0.6, 7.0)]:
			var twin := RandomNumberGenerator.new()
			twin.seed = livery
			_add_rival(type, twin, start - slot.z, speed, base * 0.5 + Vector2(slot.x, slot.y), phase, rate, 1.15)
		return
	_add_rival(type, rng, start, speed, base, phase, rate, rng.randf_range(1.05, 1.5))

func _add_rival(type: String, rng: RandomNumberGenerator, dist: float, speed: float, offset: Vector2, phase: float, rate: float, size: float) -> void:
	var node := RivalModels.build(type, rng)
	add_child(node)
	_rivals.append({
		"path_dist": dist, "speed": speed, "offset": offset, "phase": phase, "rate": rate,
		"size": size, "age": 0.0, "node": node, "spinners": node.get_meta("spinners"),
	})
