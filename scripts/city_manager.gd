extends Node3D

# City stage: an endless downtown. This node owns the ground, the stage
# switching and what scatter_field.gd plants; city_blocks.gd builds the rest.

const Tex = preload("res://scripts/procedural_textures.gd")
const CityBlocks = preload("res://scripts/city_blocks.gd")

const PLANT_DENSITY: float = 1.8  # read by scatter_field.gd
const GROUND_SIZE: float = 4000.0
const PRESETS: Dictionary = {
	"low": {"radius": 550.0, "detail": 0},
	"mid": {"radius": 850.0, "detail": 1},
	"high": {"radius": 1600.0, "detail": 2},
}

var _preset: Dictionary = PRESETS["mid"]
var _player: Node3D
var _blocks: CityBlocks
var _ground: MeshInstance3D
var _ground_material: ShaderMaterial
var _body: StaticBody3D

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ground_material = ShaderMaterial.new()
	_ground_material.shader = preload("res://shaders/city_ground.gdshader")
	_ground_material.set_shader_parameter("noise_tex", Tex.noise())
	_ground_material.set_shader_parameter("detail_normal_tex", Tex.normal_map())
	_ground_material.set_shader_parameter("block", CityBlocks.BLOCK)
	_ground_material.set_shader_parameter("street", CityBlocks.STREET)
	_ground_material.set_shader_parameter("walk", CityBlocks.SIDEWALK)

func activate(player: Node3D, sky_top: Color, sky_horizon: Color) -> void:
	deactivate()
	_player = player
	_ground = MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * GROUND_SIZE
	plane.subdivide_width = 79
	plane.subdivide_depth = 79
	_ground.mesh = plane
	_ground.material_override = _ground_material
	_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ground)
	_body = StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = WorldBoundaryShape3D.new()
	_body.add_child(col)
	add_child(_body)
	_blocks = CityBlocks.new()
	add_child(_blocks)
	_blocks.start_city(player, _preset["radius"])
	_blocks.material().set_shader_parameter("sky_top", _linear(sky_top))
	_blocks.material().set_shader_parameter("sky_horizon", _linear(sky_horizon))
	set_quality_level()

static func _linear(c: Color) -> Vector3:
	var l := c.srgb_to_linear()
	return Vector3(l.r, l.g, l.b)

func deactivate() -> void:
	_player = null
	if _blocks:
		_blocks.stop_city()
		for n in [_blocks, _ground, _body]:
			n.queue_free()
		_blocks = null

# level: "low" / "mid" / "high" ("auto" is resolved by stage_environment.gd)
func set_quality(level: String) -> void:
	_preset = PRESETS[level]
	set_quality_level()

func set_quality_level() -> void:
	_ground_material.set_shader_parameter("detail_level", _preset["detail"])
	if _blocks:
		_blocks.set_radius(_preset["radius"])
		_blocks.material().set_shader_parameter("detail_level", _preset["detail"])

# Above the middle of a street, looking down it (-Z).
func spawn_position() -> Vector3:
	return Vector3(0.0, 22.0, CityBlocks.BLOCK.y * 0.5)

func _process(_delta: float) -> void:
	if _player:
		var p := _player.global_position
		_ground.position = Vector3(snappedf(p.x, 50.0), 0.0, snappedf(p.z, 50.0))

# --- scatter_field.gd provider: street trees and parks (thread-safe) ---

func scatter_density(x: float, z: float) -> Vector4:
	var id := Vector2i((Vector2(x, z) / CityBlocks.BLOCK).floor())
	var c := Vector2(x, z) - Vector2(id) * CityBlocks.BLOCK
	var off := Vector2(minf(c.x, CityBlocks.BLOCK.x - c.x), minf(c.y, CityBlocks.BLOCK.y - c.y))
	var into := minf(off.x, off.y) - CityBlocks.STREET * 0.5
	if into > CityBlocks.SIDEWALK + 1.0 and CityBlocks.is_park(id):
		var q := c - CityBlocks.BLOCK * 0.5
		var path := minf(absf(absf(q.x) - absf(q.y) * 1.25), absf(q.length() - 11.0))
		return Vector4(0.55 if path > 3.0 else 0.0, 0.0, 0.0, 0.9 if path > 1.6 else 0.0)
	# Not at corners, where crossings and signals are
	return Vector4(1.0 if into > 0.4 and into < 1.6 and maxf(off.x, off.y) > 18.0 else 0.0, 0.0, 0.0, 0.0)

func scatter_ground(_x: float, _z: float) -> Vector4:
	return Vector4(0.0, 1.0, 0.0, 0.0)

func scatter_tint(_x: float, _z: float) -> Color:
	return Color(0.10, 0.17, 0.045)

func scatter_plant(x: float, z: float, _h: float, _density: float, rnd: Vector3) -> Array:
	var id := Vector2i((Vector2(x, z) / CityBlocks.BLOCK).floor())
	var t := lerpf(9.0, 15.0, rnd.y) if CityBlocks.is_park(id) else lerpf(5.5, 8.5, rnd.y)
	return ["broadleaf", t, t * lerpf(0.75, 1.0, rnd.z), Color(0.12, 0.20, 0.055).lerp(Color(0.22, 0.30, 0.085), rnd.z)]

func scatter_rock_color(_x: float, _z: float) -> Color:
	return Color(0.3, 0.3, 0.3)
