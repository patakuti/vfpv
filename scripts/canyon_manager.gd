extends "res://scripts/terrain_manager.gd"

# Canyon stage: a maze of stepped sandstone gorges with a river, on the
# streaming, water and rendering machinery of the terrain stage. Only the
# landscape itself and what grows on it are defined here.

const ROCK_SCALE: float = 2.4  # read by scatter_field.gd: boulder country
const DENSITY: float = 1.5     # scatter_density() multiplier for low plants

# Wall profile: [height gained, distance where it starts, where it ends].
# Distance is measured in units of the gorge noise, about 1 per 420 m. Short
# intervals are cliffs, long ones ledges covered in rubble.
const STEPS: Array = [
	[13.0, 0.055, 0.135],  # rubble slope at the foot
	[44.0, 0.135, 0.165],
	[8.0, 0.165, 0.255],
	[38.0, 0.255, 0.282],
	[9.0, 0.282, 0.400],
	[30.0, 0.400, 0.424],
	[12.0, 0.424, 0.800],
]
const FLOOR: float = 4.0
const SPAWN_HEIGHT: float = 26.0

var _gorge: FastNoiseLite
var _side_gorge: FastNoiseLite
var _warp: FastNoiseLite
var _erosion: FastNoiseLite

func _create_noises() -> void:
	super()
	_gorge = _make_noise(0.00115, 1)
	_side_gorge = _make_noise(0.00170, 1)
	_warp = _make_noise(0.0042, 2)
	_erosion = _make_noise(0.021, 3, FastNoiseLite.FRACTAL_RIDGED)
	_material.set_shader_parameter("snow_line", 100000.0)
	_material.set_shader_parameter("formations", 1.0)

# Returns Vector4(height, arid weight, mountain weight, 1 = away from the river)
func _sample(x: float, z: float) -> Vector4:
	var wx := x + _warp.get_noise_2d(x, z) * 46.0
	var wz := z + _warp.get_noise_2d(z + 900.0, x - 400.0) * 46.0
	var main_d := absf(_gorge.get_noise_2d(wx, wz)) * 1.15
	# Side gorges are narrower and hang a little above the river.
	var side_d := absf(_side_gorge.get_noise_2d(wx - 3000.0, wz + 1700.0)) * 1.30 + 0.050
	var d := minf(main_d, side_d)
	var rough := _rough.get_noise_2d(x, z)
	# Rain cuts notches into the rims, more at the top than at the foot.
	var bite := (_erosion.get_noise_2d(x, z) - 0.15) * 0.034 + rough * 0.016
	var h := FLOOR + rough * 1.3 + smoothstep(0.03, 0.10, d) * 2.0
	for step in STEPS:
		h += step[0] * smoothstep(step[1], step[2], d + bite * smoothstep(0.05, 0.30, step[1]))
	# Rolling plateau with a few higher mesas
	var top := smoothstep(0.42, 0.60, d)
	if top > 0.0:
		var m := _mesa.get_noise_2d(x, z) + rough * 0.05
		h += top * (_hills.get_noise_2d(x, z) * 9.0 + smoothstep(0.24, 0.30, m) * 26.0 + rough * 3.0)
	var away := smoothstep(0.014, 0.034, main_d)
	return Vector4(lerpf(-4.5, h, away), 1.0, 0.0, away)

func _forest_density(_x: float, _z: float, _s: Vector4) -> float:
	return 0.0

# --- scatter_field.gd provider ---

func scatter_density(x: float, z: float) -> Vector4:
	var s := _sample(x, z)
	if s.x < 0.5:
		return Vector4.ZERO
	var patch := smoothstep(-0.25, 0.35, _forest.get_noise_2d(x * 1.6, z * 1.6))
	var river := smoothstep(5.0, 2.0, s.x) * smoothstep(-0.05, 0.25, _forest.get_noise_2d(x, z))
	var floor_scrub := 0.34 * smoothstep(1.0, 3.0, s.x) * smoothstep(24.0, 10.0, s.x)
	var ledges := 0.20 * smoothstep(24.0, 40.0, s.x)
	var rim := 0.42 * smoothstep(128.0, 142.0, s.x)
	var plants := maxf(river * 0.75, (floor_scrub + ledges + rim) * (0.35 + patch) * DENSITY)
	var rubble := smoothstep(4.5, 9.0, s.x) * smoothstep(26.0, 14.0, s.x)
	return Vector4(plants, 0.0, 0.09 + 0.45 * rubble + 0.10 * smoothstep(3.0, 1.0, s.x), 0.30 * patch * smoothstep(1.5, 3.0, s.x) + river * 0.6)

func scatter_tint(_x: float, _z: float) -> Color:
	return Color(0.36, 0.29, 0.12)

func scatter_plant(x: float, z: float, h: float, density: float, rnd: Vector3) -> Array:
	var spread := lerpf(0.85, 1.2, rnd.z)
	if h < 5.5 and density > 0.30 and rnd.x < 0.55:
		# Cottonwoods along the water
		var c := lerpf(6.0, 13.0, rnd.y)
		return ["broadleaf", c, c * spread, Color(0.20, 0.29, 0.07).lerp(Color(0.36, 0.38, 0.09), rnd.z)]
	if h > 125.0 and rnd.x < 0.5:
		# Juniper and pinyon on the rim
		var j := lerpf(2.6, 5.5, rnd.y)
		return ["pine", j, j * 1.35 * spread, Color(0.075, 0.115, 0.050).lerp(Color(0.125, 0.160, 0.070), rnd.z)]
	var s := lerpf(0.5, 1.5, rnd.y)  # sagebrush
	return ["shrub", s, s * 1.5 * spread, Color(0.165, 0.175, 0.105).lerp(Color(0.27, 0.24, 0.125), rnd.z)]

func scatter_rock_color(x: float, z: float) -> Color:
	return Color(0.34, 0.135, 0.070).lerp(Color(0.50, 0.275, 0.155), smoothstep(-0.4, 0.4, _rough.get_noise_2d(z, x)))

# --- Stage control ---

# A stretch of gorge floor to start from, looking down its longest open run.
# Returns [position, rotation].
func find_canyon_spawn() -> Array:
	var best := [Vector3(0.0, get_height_at(0.0, 0.0) + 60.0, 0.0), Vector3.ZERO]
	var best_run := -1.0
	for i in range(500):
		var a := i * 2.39996
		var r := 45.0 * sqrt(i)
		var x := cos(a) * r
		var z := sin(a) * r
		if _sample(x, z).x > FLOOR + 3.0:
			continue
		var y := maxf(get_height_at(x, z), FLOOR) + SPAWN_HEIGHT
		for k in range(16):
			var yaw := TAU * k / 16.0
			var dir := Vector2(-sin(yaw), -cos(yaw))
			var side := Vector2(-dir.y, dir.x) * 12.0
			var run := 0.0
			while run < 700.0:
				var p := Vector2(x, z) + dir * (run + 20.0)
				if maxf(maxf(get_height_at(p.x, p.y), get_height_at(p.x + side.x, p.y + side.y)), get_height_at(p.x - side.x, p.y - side.y)) > y - 10.0:
					break
				run += 20.0
			if run > best_run:
				best_run = run
				best = [Vector3(x, y, z), Vector3(0.0, yaw, 0.0)]
		if best_run >= 700.0:
			break
	return best
