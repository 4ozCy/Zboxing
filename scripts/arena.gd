class_name Arena
extends RefCounted
## Builds the venue: environment, light rig, an octagon cage with a chain-link fence and
## colliders, and an instanced crowd that bounces and flashes cameras via a vertex shader.

const CAGE := 3.9  # fence apothem: centre to the middle of each fence panel
const FIGHT_LIMIT := CAGE - 0.38  # fighters' roots stay this far from the centre per face
const FENCE_H := 1.8
const MAT_LAYER := 2  # render layer only the canvas is on, so blood decals hit nothing else
const FLOOR_Y := -1.4

## Black vinyl-coated chain link: diamond wires antialiased with fwidth so they stay
## clean from any distance.
const FENCE_SHADER := """
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque;
uniform vec2 size = vec2(3.2, 1.8);
void fragment() {
	vec2 p = UV * size / 0.055;
	vec2 q = vec2(p.x + p.y, p.x - p.y) * 0.7071;
	vec2 g = abs(fract(q) - 0.5);
	vec2 w = fwidth(q) * 1.2;
	float wire = max(1.0 - smoothstep(0.0, 0.06 + w.x, 0.5 - g.x), 1.0 - smoothstep(0.0, 0.06 + w.y, 0.5 - g.y));
	ALBEDO = vec3(0.035, 0.037, 0.04);
	METALLIC = 0.5;
	ROUGHNESS = 0.42;
	ALPHA = wire * 0.92;
}
"""

## Direction from the centre to the middle of fence panel k (panels face the axes and diagonals).
static func face_normal(k: int) -> Vector3:
	return Vector3(sin(k * PI / 4.0), 0, cos(k * PI / 4.0))


## Pushes a ground position back inside the octagon of apothem lim.
static func clamp_octagon(p: Vector3, lim: float) -> Vector3:
	for _pass in 2:
		for k in 8:
			var n := face_normal(k)
			var d := p.dot(n)
			if d > lim:
				p -= n * (d - lim)
	return p

const CROWD_SHADER := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform float excitement = 0.0;
varying vec3 tint;
varying float flash;
float hash(float n) { return fract(sin(n) * 43758.5453); }
void vertex() {
	float id = float(INSTANCE_ID);
	float r = hash(id * 1.37 + 0.5);
	float jump = 0.025 + 0.13 * excitement * step(0.4, r);
	float bob = abs(sin(TIME * (2.2 + r * 2.5) + r * 40.0)) * jump;
	VERTEX.y += bob * smoothstep(-0.6, 0.4, VERTEX.y);
	VERTEX.x += sin(TIME * 1.3 + r * 20.0) * 0.03 * smoothstep(0.0, 0.8, VERTEX.y);
	tint = INSTANCE_CUSTOM.rgb;
	flash = step(0.9985 - excitement * 0.004, hash(id * 3.1 + floor(TIME * 7.0) * 17.0))
			* smoothstep(0.55, 0.62, VERTEX.y);  // head only: a camera pop, not a glowing body
}
void fragment() {
	ALBEDO = tint;
	ROUGHNESS = 0.9;
	EMISSION = vec3(6.0) * flash;
}
"""


static func build(parent: Node3D) -> Dictionary:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.012, 0.014, 0.022)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.36, 0.4, 0.55)
	env.ambient_light_energy = 0.45
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.05
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.03
	env.glow_hdr_threshold = 1.2
	env.fog_enabled = true
	env.fog_light_color = Color(0.045, 0.05, 0.08)
	env.fog_density = 0.028
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.08
	env.adjustment_saturation = 1.1
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	parent.add_child(we)

	_lights(parent)
	_ring(parent)
	var crowd_mat := _crowd(parent)
	return {env = env, crowd = crowd_mat}


static func _lights(parent: Node3D) -> void:
	var key := SpotLight3D.new()
	key.name = "KeyLight"
	key.position = Vector3(0, 7.5, 0)
	key.rotation_degrees = Vector3(-90, 0, 0)
	key.spot_angle = 36.0
	key.spot_range = 14.0
	key.spot_attenuation = 0.4
	key.light_energy = 14.0
	key.light_color = Color(1.0, 0.95, 0.88)
	key.shadow_enabled = true
	key.shadow_blur = 1.5
	parent.add_child(key)
	# Two angled fills from the broadcast sides so faces are not lit only from the top.
	for s in [-1.0, 1.0]:
		var fill := SpotLight3D.new()
		fill.position = Vector3(4.5 * s, 5.5, 4.5)
		parent.add_child(fill)
		fill.look_at(Vector3(0, 1.2, 0), Vector3.UP)
		fill.spot_angle = 28.0
		fill.spot_range = 12.0
		fill.light_energy = 4.5
		fill.light_color = Color(0.95, 0.97, 1.0)
	# Coloured rims from the red and blue corners.
	for c in [[Vector3(-3.8, 2.4, 3.8), Color(1.0, 0.25, 0.2)], [Vector3(3.8, 2.4, -3.8), Color(0.25, 0.45, 1.0)]]:
		var rim := OmniLight3D.new()
		rim.position = c[0]
		rim.light_color = c[1]
		rim.light_energy = 2.2
		rim.omni_range = 6.5
		parent.add_child(rim)


static func _ring(parent: Node3D) -> void:
	var canvas_mat := StandardMaterial3D.new()
	canvas_mat.albedo_color = Color(0.36, 0.42, 0.52)  # darker so the key spot doesn't blow out the floor
	canvas_mat.roughness = 0.88
	var noise := FastNoiseLite.new()
	noise.frequency = 0.03
	var grad := Gradient.new()
	grad.set_color(0, Color(0.86, 0.86, 0.86))
	grad.set_color(1, Color(1, 1, 1))
	var tex := NoiseTexture2D.new()
	tex.noise = noise
	tex.color_ramp = grad
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	canvas_mat.albedo_texture = tex
	canvas_mat.uv1_triplanar = true
	canvas_mat.uv1_scale = Vector3(0.55, 0.55, 0.55)
	var rv := 1.0 / cos(PI / 8.0)  # octagon vertex radius per unit apothem
	var mat_mi := _octagon(parent, (CAGE + 0.45) * rv, 0.25, -0.125, canvas_mat)
	mat_mi.layers = MAT_LAYER
	var skirt := StandardMaterial3D.new()
	skirt.albedo_color = Color(0.05, 0.05, 0.06)
	skirt.roughness = 0.6
	_octagon(parent, (CAGE + 0.5) * rv, 1.2, -0.85, skirt)
	var band := StandardMaterial3D.new()
	band.albedo_color = Color(0.85, 0.65, 0.2)
	band.metallic = 0.6
	band.roughness = 0.3
	_octagon(parent, (CAGE + 0.51) * rv, 0.06, -0.29, band)
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.035, 0.035, 0.045)
	floor_mat.roughness = 0.4
	var pm := PlaneMesh.new()
	pm.size = Vector2(80, 80)
	var fl := MeshInstance3D.new()
	fl.mesh = pm
	fl.position.y = FLOOR_Y
	fl.material_override = floor_mat
	parent.add_child(fl)

	var logo := Label3D.new()
	logo.text = "ZBOXING"
	logo.font_size = 200
	logo.outline_size = 0
	logo.pixel_size = 0.0034
	logo.modulate = Color(0.1, 0.14, 0.3, 0.55)
	logo.shaded = true
	logo.double_sided = false
	logo.rotation = Vector3(-PI / 2, 0, 0)
	logo.position = Vector3(0, 0.004, 0)
	parent.add_child(logo)

	# Fence: chain-link panels between padded posts, foam top rail, vinyl bottom pad.
	var side_len := 2.0 * CAGE * tan(PI / 8.0)
	var fence_mat := ShaderMaterial.new()
	var fsh := Shader.new()
	fsh.code = FENCE_SHADER
	fence_mat.shader = fsh
	fence_mat.set_shader_parameter("size", Vector2(side_len, FENCE_H))
	var pad_mat := StandardMaterial3D.new()
	pad_mat.albedo_color = Color(0.03, 0.03, 0.035)
	pad_mat.roughness = 0.45
	pad_mat.clearcoat_enabled = true
	pad_mat.clearcoat = 0.5
	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.55, 0.56, 0.6)
	post_mat.metallic = 0.85
	post_mat.roughness = 0.3
	var accent := {0: Color(0.75, 0.05, 0.07), 4: Color(0.06, 0.18, 0.75)}  # red and blue corners
	var walls := StaticBody3D.new()
	walls.name = "Fence"
	parent.add_child(walls)
	for k in 8:
		var n := face_normal(k)
		var yaw := k * PI / 4.0
		var mid := n * CAGE
		var qm := QuadMesh.new()
		qm.size = Vector2(side_len, FENCE_H)
		var panel := MeshInstance3D.new()
		panel.mesh = qm
		panel.material_override = fence_mat
		panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		panel.position = mid + Vector3(0, FENCE_H * 0.5, 0)
		panel.rotation.y = yaw
		parent.add_child(panel)
		var rail := _box(parent, Vector3(side_len, 0.12, 0.16), mid + n * 0.03 + Vector3(0, FENCE_H + 0.02, 0), pad_mat)
		rail.rotation.y = yaw
		var bottom := _box(parent, Vector3(side_len, 0.22, 0.1), mid + n * 0.02 + Vector3(0, 0.11, 0), pad_mat)
		bottom.rotation.y = yaw
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = Vector3(side_len + 0.2, FENCE_H + 0.1, 0.12)
		cs.shape = bs
		cs.position = mid + n * 0.06 + Vector3(0, FENCE_H * 0.5, 0)
		cs.rotation.y = yaw
		walls.add_child(cs)
		# Post at the vertex between panel k and k+1.
		var vdir := Vector3(sin(yaw + PI / 8.0), 0, cos(yaw + PI / 8.0))
		var vpos := vdir * CAGE * rv
		var post := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.045
		cm.bottom_radius = 0.045
		cm.height = FENCE_H + 0.1
		post.mesh = cm
		post.material_override = post_mat
		post.position = vpos + Vector3(0, (FENCE_H + 0.1) * 0.5, 0)
		parent.add_child(post)
		var pmat: Material = pad_mat
		if accent.has(k):
			var am := StandardMaterial3D.new()
			am.albedo_color = accent[k]
			am.roughness = 0.4
			pmat = am
		var pad := MeshInstance3D.new()
		var padm := CylinderMesh.new()
		padm.top_radius = 0.11
		padm.bottom_radius = 0.11
		padm.height = 1.5
		pad.mesh = padm
		pad.material_override = pmat
		pad.position = vpos - vdir * 0.05 + Vector3(0, 0.95, 0)
		parent.add_child(pad)
	var floor_body := StaticBody3D.new()
	floor_body.name = "CageFloor"
	var fcs := CollisionShape3D.new()
	var fbs := BoxShape3D.new()
	fbs.size = Vector3(9.4, 0.25, 9.4)
	fcs.shape = fbs
	fcs.position = Vector3(0, -0.125, 0)
	floor_body.add_child(fcs)
	parent.add_child(floor_body)

	# Light truss with glowing panels.
	var truss := StandardMaterial3D.new()
	truss.albedo_color = Color(0.08, 0.08, 0.09)
	truss.metallic = 0.8
	truss.roughness = 0.4
	var panel := StandardMaterial3D.new()
	panel.albedo_color = Color(1, 1, 1)
	panel.emission_enabled = true
	panel.emission = Color(1.0, 0.95, 0.85)
	panel.emission_energy_multiplier = 5.0
	for s in [-1.0, 1.0]:
		_box(parent, Vector3(5.0, 0.2, 0.2), Vector3(0, 6.2, 2.5 * s), truss)
		_box(parent, Vector3(0.2, 0.2, 5.0), Vector3(2.5 * s, 6.2, 0), truss)
		for k in [-1.5, 0.0, 1.5]:
			_box(parent, Vector3(0.5, 0.06, 0.3), Vector3(k, 6.08, 2.5 * s), panel)
			_box(parent, Vector3(0.3, 0.06, 0.5), Vector3(2.5 * s, 6.08, k), panel)
	var banner := Label3D.new()
	banner.text = "ZBOXING  FIGHTING  CHAMPIONSHIP"
	banner.font_size = 160
	banner.pixel_size = 0.0065
	banner.modulate = Color(1.6, 1.2, 0.55)
	banner.shaded = false
	banner.position = Vector3(0, 5.6, -12.5)
	parent.add_child(banner)
	var banner2 := banner.duplicate() as Label3D
	banner2.position = Vector3(0, 5.6, 12.5)
	banner2.rotation.y = PI
	parent.add_child(banner2)


static func _crowd(parent: Node3D) -> ShaderMaterial:
	var st := SurfaceTool.new()
	var body := CylinderMesh.new()  # seated torso: ~30 triangles, the crowd is 1000+ people
	body.top_radius = 0.16
	body.bottom_radius = 0.22
	body.height = 0.95
	body.radial_segments = 6
	body.rings = 1
	body.cap_bottom = false
	var head := SphereMesh.new()
	head.radius = 0.11
	head.height = 0.22
	head.radial_segments = 6
	head.rings = 3
	st.append_from(body, 0, Transform3D())
	st.append_from(head, 0, Transform3D(Basis(), Vector3(0, 0.62, 0)))
	var mesh := st.commit()
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = CROWD_SHADER
	mat.shader = sh
	var palette := [Color(0.35, 0.08, 0.08), Color(0.1, 0.12, 0.3), Color(0.22, 0.22, 0.24),
		Color(0.45, 0.4, 0.35), Color(0.08, 0.08, 0.09), Color(0.4, 0.3, 0.1), Color(0.15, 0.3, 0.2)]
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234
	var xforms: Array[Transform3D] = []
	var tints: Array[Color] = []
	for row in 9:
		var half := 5.6 + row * 0.85
		var y := FLOOR_Y + 0.5 + row * 0.42
		var count := int(half * 8.0 / 0.66)
		for i in count:
			var u := float(i) / count * 4.0
			var edge := int(u)
			var f := (u - edge) * 2.0 - 1.0
			if absf(f) > 0.86:  # aisles at the corners
				continue
			var pos: Vector3
			match edge:
				0: pos = Vector3(f * half, y, half)
				1: pos = Vector3(half, y, -f * half)
				2: pos = Vector3(-f * half, y, -half)
				_: pos = Vector3(-half, y, f * half)
			pos += Vector3(rng.randf_range(-0.08, 0.08), rng.randf_range(-0.05, 0.08), rng.randf_range(-0.08, 0.08))
			var face := atan2(-pos.x, -pos.z)
			var s := rng.randf_range(0.9, 1.08)
			xforms.append(Transform3D(Basis(Vector3.UP, face + rng.randf_range(-0.3, 0.3)).scaled(Vector3(s, s, s)), pos))
			var c: Color = palette[rng.randi() % palette.size()]
			tints.append(c.lightened(rng.randf_range(0.0, 0.2)))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_custom_data(i, tints[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Crowd"
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mmi)
	return mat


## Eight-sided prism with flat faces toward the axes and diagonals, like the fence.
static func _octagon(parent: Node3D, vertex_r: float, height: float, y: float, mat: Material) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.top_radius = vertex_r
	cm.bottom_radius = vertex_r
	cm.height = height
	cm.radial_segments = 8
	cm.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.position.y = y
	mi.rotation.y = PI / 8.0
	mi.material_override = mat
	parent.add_child(mi)
	return mi


static func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi
