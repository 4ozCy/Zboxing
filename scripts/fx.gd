class_name Fx
extends RefCounted
## Impact effects: a sweat spray that glints under the key light, a short flash, blood
## spray, and blood spatter decals on the canvas.

const MAX_SPLATS := 60

static var _drop_mesh: SphereMesh
static var _blood_mesh: SphereMesh
static var _flash_mat: StandardMaterial3D
static var _splat_tex: Array[ImageTexture] = []
static var _splats: Array = []


## Dark arterial-red droplets that fly, fall and land as spatter on the mat.
static func blood(parent: Node3D, pos: Vector3, dir: Vector3, amount: float) -> void:
	if _blood_mesh == null:
		_blood_mesh = SphereMesh.new()
		_blood_mesh.radius = 0.006
		_blood_mesh.height = 0.016  # stretched drop
		_blood_mesh.radial_segments = 6
		_blood_mesh.rings = 3
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.32, 0.01, 0.015)
		m.roughness = 0.12
		m.metallic_specular = 0.7
		_blood_mesh.material = m
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.explosiveness = 0.88
	p.amount = int(8 + 34 * amount)
	p.lifetime = 0.9
	p.mesh = _blood_mesh
	p.direction = (dir + Vector3.UP * 0.15).normalized()
	p.spread = 26.0
	p.initial_velocity_min = 0.6
	p.initial_velocity_max = 1.8 + 3.2 * amount
	p.gravity = Vector3(0, -9.8, 0)
	p.particle_flag_align_y = true
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.6
	parent.add_child(p)
	p.global_position = pos
	p.emitting = true
	p.finished.connect(p.queue_free)
	# Where the spray lands: roughly a ballistic throw from head height along dir.
	var flat := Vector3(dir.x, 0, dir.z)
	var reach := clampf(0.35 + 0.9 * amount, 0.2, 1.4) * flat.length()
	var n := 1 + int(amount * 3.0)
	for i in n:
		var t := (i + 1.0) / (n + 1.0)
		var at := pos + flat.normalized() * reach * t * 1.6 + Vector3(randf_range(-0.12, 0.12), 0, randf_range(-0.12, 0.12))
		splat(parent, at, 0.07 + 0.16 * amount * (1.0 - t * 0.5), flat)


## One spatter decal on the canvas (only the mat's render layer receives it).
static func splat(parent: Node3D, at: Vector3, size: float, stretch_dir := Vector3.ZERO) -> void:
	if _splat_tex.is_empty():
		for k in 4:
			_splat_tex.append(_make_splat(k))
	var d := Decal.new()
	d.texture_albedo = _splat_tex[randi() % _splat_tex.size()]
	d.cull_mask = Arena.MAT_LAYER
	d.size = Vector3(size, 0.3, size * (1.0 + 0.7 * minf(stretch_dir.length(), 1.0)))
	d.albedo_mix = 1.0
	d.normal_fade = 0.5
	d.upper_fade = 0.05
	d.lower_fade = 0.05
	parent.add_child(d)
	d.global_position = Vector3(at.x, 0.0, at.z)
	d.rotation.y = atan2(stretch_dir.x, stretch_dir.z) if stretch_dir.length() > 0.01 else randf() * TAU
	d.modulate = Color(1, 1, 1, 0.0)
	d.create_tween().tween_property(d, "modulate:a", 1.0, 0.35).set_delay(0.25)
	_splats.append(d)
	while _splats.size() > MAX_SPLATS:
		var old = _splats.pop_front()
		if is_instance_valid(old):
			old.queue_free()


## Procedural spatter: a main blob with satellite drops and a wet darker rim.
static func _make_splat(seed_: int) -> ImageTexture:
	const N := 96
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 991 + seed_ * 31
	var blobs: Array = [[Vector2(0.5, 0.5), rng.randf_range(0.17, 0.24)]]
	for i in 14:
		var a := rng.randf() * TAU
		var r := rng.randf_range(0.18, 0.45)
		blobs.append([Vector2(0.5, 0.5) + Vector2(cos(a), sin(a)) * r, rng.randf_range(0.012, 0.05) * (1.2 - r)])
	for y in N:
		for x in N:
			var uv := Vector2(x + 0.5, y + 0.5) / N
			var f := 0.0
			for b in blobs:
				var dd: float = uv.distance_to(b[0]) / b[1]
				f = maxf(f, 1.0 - dd)
			var wob := sin(atan2(uv.y - 0.5, uv.x - 0.5) * 9.0 + seed_) * 0.06
			var cov := clampf((f + wob) * 6.0, 0.0, 1.0)
			var rim := clampf(1.0 - absf(f - 0.08) * 12.0, 0.0, 1.0)
			var c := Color(0.3, 0.01, 0.015).lerp(Color(0.16, 0.0, 0.005), rim * 0.7)
			img.set_pixel(x, y, Color(c.r, c.g, c.b, cov * 0.95))
	return ImageTexture.create_from_image(img)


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
