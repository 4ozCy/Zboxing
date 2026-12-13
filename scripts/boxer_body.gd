class_name BoxerBody
extends RefCounted
## Builds a boxer's segmented body (one Node3D per bone, meshes as children) and turns it
## into a Jolt ragdoll on knockout.
##
## Segment frames: limbs hang along local -Y from their proximal joint, spine segments
## grow along +Y, feet point along -Z. In the rest pose every basis is identity, which is
## what the ragdoll joint limits below are written against.

const S := Boxer.Seg

## [shape, offset, mass]; shapes are created on demand so the ragdoll owns its own copies.
const PHYS := {
	S.PELVIS: ["box", Vector3(0.32, 0.2, 0.22), Vector3(0, -0.01, 0), 11.0],
	S.ABDOMEN: ["capsule", Vector2(0.12, 0.30), Vector3(0, 0.10, 0), 8.0],
	S.CHEST: ["box", Vector3(0.34, 0.27, 0.2), Vector3(0, 0.135, 0), 15.0],
	S.HEAD: ["sphere", 0.115, Vector3(0, 0.17, -0.01), 5.5],
	S.UARM_L: ["capsule", Vector2(0.05, 0.33), Vector3(0, -0.145, 0), 2.4],
	S.FARM_L: ["capsule", Vector2(0.045, 0.29), Vector3(0, -0.125, 0), 1.5],
	S.HAND_L: ["sphere", 0.07, Vector3(0, -0.09, 0), 0.7],
	S.UARM_R: ["capsule", Vector2(0.05, 0.33), Vector3(0, -0.145, 0), 2.4],
	S.FARM_R: ["capsule", Vector2(0.045, 0.29), Vector3(0, -0.125, 0), 1.5],
	S.HAND_R: ["sphere", 0.07, Vector3(0, -0.09, 0), 0.7],
	S.THIGH_L: ["capsule", Vector2(0.08, 0.46), Vector3(0, -0.22, 0), 8.5],
	S.SHIN_L: ["capsule", Vector2(0.055, 0.45), Vector3(0, -0.215, 0), 4.0],
	S.FOOT_L: ["box", Vector3(0.1, 0.08, 0.26), Vector3(0, -0.045, -0.055), 1.2],
	S.THIGH_R: ["capsule", Vector2(0.08, 0.46), Vector3(0, -0.22, 0), 8.5],
	S.SHIN_R: ["capsule", Vector2(0.055, 0.45), Vector3(0, -0.215, 0), 4.0],
	S.FOOT_R: ["box", Vector3(0.1, 0.08, 0.26), Vector3(0, -0.045, -0.055), 1.2],
}

## child: [parent, x_lower, x_upper, y_limit, z_limit] in radians, relative to rest.
## X is flexion (asymmetric), Y twist and Z side bend are symmetric, which Jolt needs.
const JOINTS := {
	S.ABDOMEN: [S.PELVIS, -0.55, 0.3, 0.35, 0.3],
	S.CHEST: [S.ABDOMEN, -0.45, 0.25, 0.35, 0.25],
	S.HEAD: [S.CHEST, -0.75, 0.65, 0.9, 0.5],
	S.UARM_L: [S.CHEST, -0.9, 2.6, 1.4, 1.5],
	S.FARM_L: [S.UARM_L, 0.0, 2.45, 0.12, 0.12],
	S.HAND_L: [S.FARM_L, -0.7, 0.7, 1.6, 0.35],
	S.UARM_R: [S.CHEST, -0.9, 2.6, 1.4, 1.5],
	S.FARM_R: [S.UARM_R, 0.0, 2.45, 0.12, 0.12],
	S.HAND_R: [S.FARM_R, -0.7, 0.7, 1.6, 0.35],
	S.THIGH_L: [S.PELVIS, -0.6, 2.0, 0.5, 0.6],
	S.SHIN_L: [S.THIGH_L, -2.4, 0.0, 0.08, 0.08],
	S.FOOT_L: [S.SHIN_L, -0.7, 0.5, 0.2, 0.3],
	S.THIGH_R: [S.PELVIS, -0.6, 2.0, 0.5, 0.6],
	S.SHIN_R: [S.THIGH_R, -2.4, 0.0, 0.08, 0.08],
	S.FOOT_R: [S.SHIN_R, -0.7, 0.5, 0.2, 0.3],
}

const LAYER_ENV := 1
const LAYER_RAGDOLL := 4

const ARMS := [S.UARM_L, S.FARM_L, S.HAND_L, S.UARM_R, S.FARM_R, S.HAND_R]
const CORE := [S.PELVIS, S.ABDOMEN, S.CHEST, S.HEAD]


static func make_materials(team: Color, trim: Color, skin: Color, hair: Color) -> Dictionary:
	var m := {}
	var sk := StandardMaterial3D.new()
	sk.albedo_color = skin
	sk.roughness = 0.5
	sk.clearcoat_enabled = true  # sweat sheen
	sk.clearcoat = 0.3
	sk.clearcoat_roughness = 0.35
	sk.rim_enabled = true
	sk.rim = 0.25
	sk.rim_tint = 0.4
	m.skin = sk
	var tr := StandardMaterial3D.new()
	tr.albedo_color = team
	tr.roughness = 0.28  # satin trunks
	tr.rim_enabled = true
	tr.rim = 0.5
	tr.rim_tint = 0.7
	m.trunks = tr
	var tm := StandardMaterial3D.new()
	tm.albedo_color = trim
	tm.roughness = 0.3
	tm.metallic = 0.35
	m.trim = tm
	var gl := StandardMaterial3D.new()
	gl.albedo_color = team
	gl.roughness = 0.22
	gl.clearcoat_enabled = true  # lacquered leather
	gl.clearcoat = 1.0
	gl.clearcoat_roughness = 0.15
	m.glove = gl
	var wh := StandardMaterial3D.new()
	wh.albedo_color = Color(0.92, 0.92, 0.9)
	wh.roughness = 0.7
	m.white = wh
	var sh := StandardMaterial3D.new()
	sh.albedo_color = team.darkened(0.75)
	sh.roughness = 0.45
	m.shoe = sh
	var hr := StandardMaterial3D.new()
	hr.albedo_color = hair
	hr.roughness = 0.85
	m.hair = hr
	var ey := StandardMaterial3D.new()
	ey.albedo_color = Color(0.03, 0.025, 0.02)
	ey.roughness = 0.08
	m.eye = ey
	var mg := StandardMaterial3D.new()
	mg.albedo_color = trim
	mg.roughness = 0.2
	m.guard = mg
	return m


## Creates the 16 segment nodes under rig with their meshes. Returns them indexed by Seg.
static func build(rig: Node3D, mats: Dictionary) -> Array[Node3D]:
	var segs: Array[Node3D] = []
	for i in Boxer.SEG_COUNT:
		var n := Node3D.new()
		n.name = Boxer.Seg.keys()[i]
		rig.add_child(n)
		segs.append(n)
	var sk: Material = mats.skin
	# Pelvis: trunks with waistband.
	var p := segs[S.PELVIS]
	_add(p, _cyl(0.165, 0.175, 0.22), Vector3(0, 0, 0), mats.trunks, Vector3(1, 1, 0.72))
	_add(p, _sphere(0.16, 0.2), Vector3(0, -0.08, 0), mats.trunks, Vector3(1, 1, 0.72))
	_add(p, _cyl(0.169, 0.169, 0.065), Vector3(0, 0.1, 0), mats.trim, Vector3(1, 1, 0.72))
	# Abdomen.
	_add(segs[S.ABDOMEN], _capsule(0.13, 0.34), Vector3(0, 0.1, 0), sk, Vector3(1, 1, 0.68))
	# Chest: V taper, rounded shoulder line, pecs.
	var c := segs[S.CHEST]
	_add(c, _cyl(0.178, 0.135, 0.26), Vector3(0, 0.13, 0), sk, Vector3(1, 1, 0.62))
	_add(c, _sphere(0.18, 0.16), Vector3(0, 0.245, 0), sk, Vector3(1, 1, 0.62))
	for sx in [-1.0, 1.0]:
		_add(c, _sphere(0.075, 0.1), Vector3(0.072 * sx, 0.175, -0.072), sk, Vector3(1.15, 0.85, 0.6))
		_add(c, _sphere(0.06, 0.12), Vector3(0.1 * sx, 0.285, 0.01), sk, Vector3(1.2, 0.8, 1.0))  # traps
		_add(c, _sphere(0.07, 0.1), Vector3(0.162 * sx, 0.258, 0.0), sk, Vector3(1.2, 0.85, 0.95))  # shoulder cap
	# Head: neck, skull, jaw, face, hair, mouthguard.
	var h := segs[S.HEAD]
	_add(h, _cyl(0.052, 0.064, 0.14), Vector3(0, 0.05, 0.005), sk)
	_add(h, _sphere(0.098, 0.235), Vector3(0, 0.17, 0), sk, Vector3(1, 1, 1.08))
	_add(h, _sphere(0.072, 0.11), Vector3(0, 0.115, -0.035), sk, Vector3(1, 1, 1.1))
	_add(h, _sphere(0.017, 0.05), Vector3(0, 0.163, -0.104), sk)
	var brow := _add(h, _capsule(0.016, 0.12), Vector3(0, 0.198, -0.09), sk)
	brow.rotation = Vector3(0, 0, PI / 2)
	for sx in [-1.0, 1.0]:
		_add(h, _sphere(0.0125, 0.025), Vector3(0.034 * sx, 0.182, -0.092), mats.eye)
		_add(h, _sphere(0.025, 0.055), Vector3(0.099 * sx, 0.172, 0.005), sk, Vector3(0.45, 1, 0.9))
	_add(h, _sphere(0.102, 0.225), Vector3(0, 0.19, 0.012), mats.hair, Vector3(1, 1, 1.08))
	_add(h, _box(Vector3(0.05, 0.018, 0.02)), Vector3(0, 0.127, -0.101), mats.guard)
	for side in 2:
		var sx := -1.0 if side == 0 else 1.0
		var ua := segs[S.UARM_L if side == 0 else S.UARM_R]
		_add(ua, _sphere(0.069, 0.2), Vector3(0, -0.065, 0), sk)  # deltoid, tapers into the arm
		_add(ua, _cyl(0.055, 0.043, 0.27), Vector3(0, -0.15, 0), sk)
		_add(ua, _sphere(0.047, 0.16), Vector3(0, -0.14, -0.018), sk)  # biceps
		_add(ua, _sphere(0.043, 0.086), Vector3(0, -0.29, 0), sk)
		var fa := segs[S.FARM_L if side == 0 else S.FARM_R]
		_add(fa, _cyl(0.046, 0.037, 0.25), Vector3(0, -0.125, 0), sk)
		_add(fa, _sphere(0.045, 0.14), Vector3(0, -0.07, -0.008), sk)
		var hd := segs[S.HAND_L if side == 0 else S.HAND_R]
		_add(hd, _cyl(0.053, 0.058, 0.085), Vector3(0, -0.01, 0), mats.glove)
		_add(hd, _cyl(0.0555, 0.0555, 0.024), Vector3(0, 0.012, 0), mats.white)
		_add(hd, _sphere(0.068, 0.185), Vector3(0, -0.095, 0), mats.glove, Vector3(0.92, 1, 1.12))
		var thumb := _add(hd, _capsule(0.024, 0.095), Vector3(0.03 * sx, -0.07, -0.06), mats.glove)
		thumb.rotation = Vector3(-0.45, 0, 0)
		var th := segs[S.THIGH_L if side == 0 else S.THIGH_R]
		_add(th, _cyl(0.114, 0.102, 0.25), Vector3(0, -0.09, 0), mats.trunks)
		_add(th, _cyl(0.103, 0.103, 0.022), Vector3(0, -0.21, 0), mats.trim)
		_add(th, _cyl(0.088, 0.06, 0.44), Vector3(0, -0.22, 0), sk)
		_add(th, _sphere(0.065, 0.26), Vector3(0, -0.26, -0.02), sk)
		_add(th, _sphere(0.054, 0.108), Vector3(0, -0.44, -0.005), sk)
		var sh := segs[S.SHIN_L if side == 0 else S.SHIN_R]
		_add(sh, _cyl(0.056, 0.04, 0.42), Vector3(0, -0.21, 0), sk)
		_add(sh, _sphere(0.052, 0.2), Vector3(0, -0.13, 0.018), sk)  # calf
		_add(sh, _cyl(0.048, 0.048, 0.03), Vector3(0, -0.265, 0), mats.white)
		_add(sh, _cyl(0.05, 0.053, 0.17), Vector3(0, -0.355, 0), mats.shoe)
		var ft := segs[S.FOOT_L if side == 0 else S.FOOT_R]
		_add(ft, _box(Vector3(0.1, 0.075, 0.25)), Vector3(0, -0.045, -0.055), mats.shoe)
		_add(ft, _sphere(0.05, 0.075), Vector3(0, -0.048, -0.172), mats.shoe)
		_add(ft, _box(Vector3(0.104, 0.016, 0.27)), Vector3(0, -0.08, -0.06), mats.white)
	return segs


## Rest pose in rig space: standing straight, arms hanging, every basis identity.
static func rest_pose() -> Array[Transform3D]:
	var r: Array[Transform3D] = []
	r.resize(Boxer.SEG_COUNT)
	var p := 1.015
	r[S.PELVIS] = Transform3D(Basis(), Vector3(0, p, 0))
	r[S.ABDOMEN] = Transform3D(Basis(), Vector3(0, p + 0.06, 0))
	r[S.CHEST] = Transform3D(Basis(), Vector3(0, p + 0.26, 0))
	r[S.HEAD] = Transform3D(Basis(), Vector3(0, p + 0.53, 0))
	for side in 2:
		var sx := -1.0 if side == 0 else 1.0
		var sh := Vector3(0.185 * sx, p + 0.26 + 0.235, 0)
		r[S.UARM_L + side * 3] = Transform3D(Basis(), sh)
		r[S.FARM_L + side * 3] = Transform3D(Basis(), sh + Vector3(0, -Boxer.UARM, 0))
		r[S.HAND_L + side * 3] = Transform3D(Basis(), sh + Vector3(0, -Boxer.UARM - Boxer.FARM, 0))
		var hip := Vector3(0.095 * sx, p - 0.06, 0)
		r[S.THIGH_L + side * 3] = Transform3D(Basis(), hip)
		r[S.SHIN_L + side * 3] = Transform3D(Basis(), hip + Vector3(0, -Boxer.THIGH, 0))
		r[S.FOOT_L + side * 3] = Transform3D(Basis(), hip + Vector3(0, -Boxer.THIGH - Boxer.SHIN, 0))
	return r


## Swaps the animated segments for jointed rigid bodies that start with the pose's own
## motion. prev_global holds each segment's global transform one physics tick earlier.
static func make_ragdoll(boxer: Boxer, segs: Array[Node3D], prev_global: Array[Transform3D],
		dt: float) -> Array[RigidBody3D]:
	var holder := Node3D.new()
	holder.name = "Ragdoll"
	boxer.add_child(holder)
	var rest := rest_pose()
	var bodies: Array[RigidBody3D] = []
	for i in Boxer.SEG_COUNT:
		var b := RigidBody3D.new()
		b.name = "RB_" + Boxer.Seg.keys()[i]
		var def: Array = PHYS[i]
		b.mass = def[3]
		b.collision_layer = LAYER_RAGDOLL
		b.collision_mask = LAYER_ENV | LAYER_RAGDOLL
		b.linear_damp = 0.1
		b.angular_damp = 2.5  # limp, heavy limbs rather than flailing ones
		b.continuous_cd = i == S.HEAD or i == S.HAND_L or i == S.HAND_R
		var cs := CollisionShape3D.new()
		cs.shape = _shape(def)
		cs.position = def[2]
		b.add_child(cs)
		b.transform = rest[i]  # holder sits at the boxer's origin, so this is rig space
		holder.add_child(b)
		bodies.append(b)
	# Joints read the bodies' transforms when they attach, so attach them in the rest pose.
	for child in JOINTS:
		var jd: Array = JOINTS[child]
		var j := Generic6DOFJoint3D.new()
		j.name = "J_" + Boxer.Seg.keys()[child]
		j.transform = Transform3D(Basis(), rest[child].origin)
		j.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
		j.set_flag_y(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
		j.set_flag_z(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
		# Jolt measures the X angle the other way round from the rig's convention (verified
		# by the selftest's knee check), so the asymmetric range is mirrored here.
		j.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, -jd[2])
		j.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, -jd[1])
		j.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, -jd[3])
		j.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, jd[3])
		j.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, -jd[4])
		j.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, jd[4])
		holder.add_child(j)
		j.node_a = j.get_path_to(bodies[jd[0]])
		j.node_b = j.get_path_to(bodies[child])
	# Limbs pass through the torso (keeps tangled poses from exploding); legs and arms
	# still collide with each other and with the ring.
	for a in ARMS:
		for c in CORE:
			bodies[a].add_collision_exception_with(bodies[c])
	for side in 2:
		bodies[S.THIGH_L + side * 3].add_collision_exception_with(bodies[S.ABDOMEN])
	for i in Boxer.SEG_COUNT:
		var cur := segs[i].global_transform
		var b := bodies[i]
		b.global_transform = cur
		if dt > 0.0:
			var pv := prev_global[i]
			b.linear_velocity = ((cur.origin - pv.origin) / dt).limit_length(7.0)
			var dq := (cur.basis.orthonormalized() * pv.basis.orthonormalized().inverse()).get_rotation_quaternion()
			var ang := dq.get_angle()
			if ang > 1e-4 and ang < PI:
				b.angular_velocity = (dq.get_axis() * ang / dt).limit_length(18.0)
		segs[i].reparent(b, true)
	return bodies


static func _shape(def: Array) -> Shape3D:
	match def[0]:
		"box":
			var bs := BoxShape3D.new()
			bs.size = def[1]
			return bs
		"capsule":
			var cs := CapsuleShape3D.new()
			cs.radius = def[1].x
			cs.height = def[1].y
			return cs
	var ss := SphereShape3D.new()
	ss.radius = def[1]
	return ss


static func _add(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material, scl := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.scale = scl
	mi.material_override = mat
	parent.add_child(mi)
	return mi


static func _cyl(top: float, bottom: float, height: float) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = top
	m.bottom_radius = bottom
	m.height = height
	m.radial_segments = 20
	m.rings = 1
	return m


static func _sphere(r: float, height: float) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = r
	m.height = height
	m.radial_segments = 20
	m.rings = 10
	return m


static func _capsule(r: float, height: float) -> CapsuleMesh:
	var m := CapsuleMesh.new()
	m.radius = r
	m.height = height
	m.radial_segments = 16
	m.rings = 4
	return m


static func _box(size: Vector3) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = size
	return m
