extends Node3D

# Live water effects for a water surface at world Y = 0: a planar reflection
# (a mirrored camera rendering the shared world into a SubViewport) and the
# rotor-wash ripple below the player. Feeds the uniforms `reflection_tex`,
# `rotor_pos_xz` and `ripple_intensity` of the given water material.

# Matches low_altitude_particles.gd's ALTITUDE_THRESHOLD so the ripple and the
# spray particles agree on what counts as "close".
const RIPPLE_ALTITUDE_THRESHOLD: float = 30.0

# Render layers (bit values) for scenery with a cheaper stand-in for the
# reflection. Everything else stays on layer 1 and shows up in both views.
const LAYER_DIRECT_ONLY: int = 2
const LAYER_MIRROR_ONLY: int = 4
const ALL_LAYERS: int = 0xFFFFF

var _material: ShaderMaterial
var _is_water: Callable            # (world_pos: Vector3) -> bool
var _viewport: SubViewport
var _camera: Camera3D
var _scale: float = 0.5
var _cull_mask: int = ALL_LAYERS
var _reflecting: bool = false
var _player: Node3D

func setup(material: ShaderMaterial, is_water: Callable) -> void:
	_material = material
	_is_water = is_water

func set_player(player: Node3D) -> void:
	_player = player

# resolution: relative to the main viewport. SCREEN_UV mapping in the water
# shaders stays correct at any value as long as the aspect ratio matches.
# cull_mask: which render layers appear in the reflection.
func configure_reflection(resolution: float, cull_mask: int = ALL_LAYERS) -> void:
	_scale = resolution
	_cull_mask = cull_mask
	if _camera:
		_camera.cull_mask = cull_mask

func set_reflecting(on: bool) -> void:
	if on == _reflecting:
		return
	_reflecting = on
	if on and not _viewport:
		_viewport = SubViewport.new()
		_viewport.own_world_3d = false
		_viewport.world_3d = get_viewport().world_3d
		_viewport.transparent_bg = false
		add_child(_viewport)
		_camera = Camera3D.new()
		_camera.current = true
		_camera.cull_mask = _cull_mask
		_viewport.add_child(_camera)
		_material.set_shader_parameter("reflection_tex", _viewport.get_texture())
	if _viewport:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	if on:
		_update_camera()

func _process(_delta: float) -> void:
	if _reflecting:
		_update_camera()
	if _player:
		_update_ripple()

# Mirrors the active game camera across the water plane so the SubViewport
# renders exactly what that camera would see in a perfectly flat mirror,
# matching FOV/near/far so SCREEN_UV sampling lines up 1:1 with the main view.
func _update_camera() -> void:
	var active_cam := get_viewport().get_camera_3d()
	if not active_cam:
		return
	_camera.fov = active_cam.fov
	_camera.near = active_cam.near
	_camera.far = active_cam.far
	_camera.transform = _mirror_transform_y(active_cam.global_transform)
	var main_size: Vector2i = get_viewport().size
	var target := Vector2i(maxi(int(main_size.x * _scale), 1), maxi(int(main_size.y * _scale), 1))
	if _viewport.size != target:
		_viewport.size = target

# Strongest at water level, fading out by RIPPLE_ALTITUDE_THRESHOLD. The
# sources are spaced wider than the real motors, see RIPPLE_SOURCE_OFFSETS in
# player.gd.
func _update_ripple() -> void:
	var pos := _player.global_position
	var intensity := 0.0
	if pos.y < RIPPLE_ALTITUDE_THRESHOLD and _is_water.call(pos):
		intensity = clampf(1.0 - pos.y / RIPPLE_ALTITUDE_THRESHOLD, 0.0, 1.0)
	var sources := PackedVector2Array()
	for p in _player.get_ripple_source_positions():
		sources.append(Vector2(p.x, p.z))
	_material.set_shader_parameter("rotor_pos_xz", sources)
	_material.set_shader_parameter("ripple_intensity", intensity)

# Reflects a transform across the world Y=0 plane: negate the Y component of
# the origin and of each basis axis. Verified on both renderers that faces are
# still culled correctly through this mirrored basis.
func _mirror_transform_y(t: Transform3D) -> Transform3D:
	var b := t.basis
	return Transform3D(Basis(
		Vector3(b.x.x, -b.x.y, b.x.z),
		Vector3(b.y.x, -b.y.y, b.y.z),
		Vector3(b.z.x, -b.z.y, b.z.z)), Vector3(t.origin.x, -t.origin.y, t.origin.z))
