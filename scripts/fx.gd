class_name Fx
extends RefCounted
## Impact effects: a sweat spray that glints under the key light and a short flash.

static var _drop_mesh: SphereMesh
static var _flash_mat: StandardMaterial3D


static func impact(parent: Node, pos: Vector3, dir: Vector3, strength: float, blocked: bool) -> void:
	if _drop_mesh == null:
		_drop_mesh = SphereMesh.new()
		_drop_mesh.radius = 0.007
		_drop_mesh.height = 0.014
		_drop_mesh.radial_segments = 6
		_drop_mesh.rings = 3
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.85, 0.92, 1.0, 0.8)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.roughness = 0.05
		m.emission_enabled = true
		m.emission = Color(0.6, 0.7, 0.8)
		m.emission_energy_multiplier = 0.6
		_drop_mesh.material = m
		var tex := GradientTexture2D.new()
		tex.fill = GradientTexture2D.FILL_RADIAL
		tex.fill_from = Vector2(0.5, 0.5)
		tex.fill_to = Vector2(1.0, 0.5)
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		tex.gradient = g
		_flash_mat = StandardMaterial3D.new()
		_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_flash_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		_flash_mat.albedo_texture = tex
		_flash_mat.albedo_color = Color(1.0, 0.95, 0.85, 0.9)
		_flash_mat.no_depth_test = true
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.explosiveness = 0.92
	p.amount = int((6 if blocked else 14) + 28 * strength)
	p.lifetime = 0.6
	p.mesh = _drop_mesh
	p.direction = (dir + Vector3.UP * 0.25).normalized()
	p.spread = 38.0 if not blocked else 70.0
	p.initial_velocity_min = 0.8
	p.initial_velocity_max = 1.5 + 3.0 * strength
	p.gravity = Vector3(0, -9.8, 0)
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.4
	parent.add_child(p)
	p.global_position = pos
	p.emitting = true
	p.finished.connect(p.queue_free)
	var fl := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.4, 0.4)
	fl.mesh = q
	fl.material_override = _flash_mat
	fl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(fl)
	fl.global_position = pos
	var s := 0.4 + strength * 0.8
	fl.scale = Vector3.ONE * s * 0.3
	var tw := fl.create_tween()
	tw.tween_property(fl, "scale", Vector3.ONE * s, 0.09).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(fl, "transparency", 1.0, 0.14)
	tw.tween_callback(fl.queue_free)
