class_name FighterModel
extends Node3D
## Skinned human mesh (Quaternius, CC0) driven by the procedural rig: every frame each
## bone copies its segment's transform, so animation, KO ragdoll and replay all move it.
##
## The model's proportions differ from the rig's, so each bone group gets a fixed
## correction (move the model joint onto the rig joint, rotate the limb to hang along -Y).
## Folded into the bind, that makes the mesh stand in the rig's rest pose.

const MODEL := preload("res://assets/fighter/fighter.gltf")
const S := Boxer.Seg
const SCALE := 1.03  # model hip height 0.928 -> rig 0.955

## bone name -> segment it follows
const BONE_SEG := {
	"Body": S.PELVIS, "Hips": S.PELVIS, "Abdomen": S.ABDOMEN, "Torso": S.ABDOMEN,
	"Chest": S.CHEST, "Neck": S.HEAD, "Head": S.HEAD,
	"Shoulder.L": S.CHEST, "UpperArm.L": S.UARM_L, "LowerArm.L": S.FARM_L, "Wrist.L": S.HAND_L,
	"Shoulder.R": S.CHEST, "UpperArm.R": S.UARM_R, "LowerArm.R": S.FARM_R, "Wrist.R": S.HAND_R,
	"UpperLeg.L": S.THIGH_L, "LowerLeg.L": S.SHIN_L, "Foot.L": S.FOOT_L,
	"UpperLeg.R": S.THIGH_R, "LowerLeg.R": S.SHIN_R, "Foot.R": S.FOOT_R,
}

## Which skin material (damage region) a segment's skin uses; -1 = plain limbs.
const REGION := {
	S.HEAD: S.HEAD, S.CHEST: S.CHEST, S.ABDOMEN: S.CHEST, S.PELVIS: S.CHEST,
	S.THIGH_L: S.THIGH_L, S.SHIN_L: S.THIGH_L, S.THIGH_R: S.THIGH_R, S.SHIN_R: S.THIGH_R,
}

var boxer: Boxer
var skel: Skeleton3D
var _bones := PackedInt32Array()  # driven bones, parents first
var _bone_seg := PackedInt32Array()
var _offset: Array[Transform3D] = []  # segment space -> bone global pose


func setup(b: Boxer, mats: Dictionary) -> void:
	boxer = b
	name = "Model"
	process_priority = 100  # after the rig and ragdoll have moved this frame
	var inst: Node3D = MODEL.instantiate()
	add_child(inst)
	for ap in inst.find_children("*", "AnimationPlayer", true, false):
		ap.free()
	skel = inst.find_children("*", "Skeleton3D", true, false)[0]
	var chain := Transform3D()  # skeleton space -> this node, before the tree is live
	var n: Node = skel
	while n != self:
		chain = (n as Node3D).transform * chain
		n = n.get_parent()
	var rig_rest := BoxerBody.rest_pose()
	var model := Transform3D(Basis(Vector3.UP, PI).scaled(Vector3.ONE * SCALE), Vector3.ZERO) * chain
	var rest := {}  # bone -> rest pose in rig space, uncorrected
	for i in skel.get_bone_count():
		rest[i] = model * skel.get_bone_global_rest(i)
	var corr := _corrections(rest, rig_rest)
	for i in skel.get_bone_count():
		var bn := skel.get_bone_name(i)
		var seg: int = BONE_SEG.get(bn, -1)
		var c: Transform3D
		if seg >= 0:
			c = corr[bn]
		else:
			var side := "L" if bn.ends_with(".L") else ("R" if bn.ends_with(".R") else "")
			if side == "" or bn.begins_with("PT"):
				continue
			# Fingers fold into the glove: squeezed into a point inside the fist.
			seg = S.HAND_L if side == "L" else S.HAND_R
			c = corr["Wrist." + side]
		_bones.append(i)
		_bone_seg.append(seg)
		_offset.append(rig_rest[seg].affine_inverse() * c * rest[i])
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		_restyle(mi, mats)
	_pose()


## Per bone name: the transform that moves the model's bone onto the rig.
func _corrections(rest: Dictionary, rig_rest: Array[Transform3D]) -> Dictionary:
	var at := func(bn: String) -> Vector3: return (rest[skel.find_bone(bn)] as Transform3D).origin
	var c := {}
	var pelvis := _shift((at.call("UpperLeg.L") + at.call("UpperLeg.R")) * 0.5,
			(rig_rest[S.THIGH_L].origin + rig_rest[S.THIGH_R].origin) * 0.5)
	var chest := _shift((at.call("UpperArm.L") + at.call("UpperArm.R")) * 0.5,
			(rig_rest[S.UARM_L].origin + rig_rest[S.UARM_R].origin) * 0.5)
	var belly := Transform3D(Basis(), (pelvis.origin + chest.origin) * 0.5)  # torso stretches here
	for bn in ["Body", "Hips"]:
		c[bn] = pelvis
	for bn in ["Abdomen", "Torso"]:
		c[bn] = belly
	for bn in ["Chest", "Neck", "Head"]:
		c[bn] = chest
	for side in ["L", "R"]:
		var k := 0 if side == "L" else 1
		var sh: Vector3 = at.call("UpperArm." + side)
		var el: Vector3 = at.call("LowerArm." + side)
		var wr: Vector3 = at.call("Wrist." + side)
		var hip: Vector3 = at.call("UpperLeg." + side)
		var knee: Vector3 = at.call("LowerLeg." + side)
		var shin_dir := (rest[skel.find_bone("LowerLeg." + side)] as Transform3D).basis.y.normalized()
		var ankle := knee + shin_dir * ((knee.y - 0.085) / -shin_dir.y)
		c["Shoulder." + side] = _shift(sh, rig_rest[S.UARM_L + k * 3].origin)
		c["UpperArm." + side] = _limb(sh, el, rig_rest[S.UARM_L + k * 3].origin)
		c["LowerArm." + side] = _limb(el, wr, rig_rest[S.FARM_L + k * 3].origin)
		c["Wrist." + side] = _squash(wr, rig_rest[S.HAND_L + k * 3].origin + Vector3(0, -0.05, 0))
		c["UpperLeg." + side] = _limb(hip, knee, rig_rest[S.THIGH_L + k * 3].origin)
		c["LowerLeg." + side] = _limb(knee, ankle, rig_rest[S.SHIN_L + k * 3].origin)
		c["Foot." + side] = _shift(ankle, rig_rest[S.FOOT_L + k * 3].origin)
	return c


static func _shift(from: Vector3, to: Vector3) -> Transform3D:
	return Transform3D(Basis(), to - from)


## Moves joint a onto rig joint `to` and turns the a->b limb to hang straight down.
static func _limb(a: Vector3, b: Vector3, to: Vector3) -> Transform3D:
	var d := (b - a).normalized()
	var axis := d.cross(Vector3.DOWN)
	var rot := Basis() if axis.length() < 1e-5 else Basis(axis.normalized(), d.angle_to(Vector3.DOWN))
	return Transform3D(Basis(), to) * Transform3D(rot, Vector3.ZERO) * Transform3D(Basis(), -a)


## The hand shrinks to a point inside the glove; the glove meshes draw the fist.
static func _squash(a: Vector3, to: Vector3) -> Transform3D:
	return Transform3D(Basis().scaled(Vector3.ONE * 0.15), to) * Transform3D(Basis(), -a)


## Kit swap: tank top becomes bare torso, shorts take team colours, no sandals or
## earrings. Skin is split by the dominant bone into the damage-shader regions.
func _restyle(mi: MeshInstance3D, mats: Dictionary) -> void:
	var src := mi.mesh as ArrayMesh
	var skin := mi.skin
	var bind_seg := PackedInt32Array()
	for i in skin.get_bind_count():
		bind_seg.append(BONE_SEG.get(skin.get_bind_name(i), -1))
	var out := ArrayMesh.new()
	for s in src.get_surface_count():
		var mat_name := src.surface_get_material(s).resource_name
		var arrays := src.surface_get_arrays(s)
		match mat_name:
			"Skin", "LightBrown":
				_split_skin(out, arrays, bind_seg, mats.skin_regions)
			"Red_Dark":
				if mi.name.ends_with("Feet"):
					continue  # flip-flops
				_add(out, arrays, mats.trunks)
			"White":
				_add(out, arrays, mats.trim)
			"Hair", "Eyebrows":
				_add(out, arrays, mats.hair)
			"Earrings":
				continue
			_:
				_add(out, arrays, src.surface_get_material(s))
	mi.mesh = out


static func _add(out: ArrayMesh, arrays: Array, mat: Material) -> void:
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	out.surface_set_material(out.get_surface_count() - 1, mat)


static func _split_skin(out: ArrayMesh, arrays: Array, bind_seg: PackedInt32Array, regions: Dictionary) -> void:
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var per := bones.size() / (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var vreg := PackedInt32Array()
	vreg.resize(bones.size() / per)
	for v in vreg.size():
		var best := 0
		for k in per:
			if weights[v * per + k] > weights[v * per + best]:
				best = k
		vreg[v] = REGION.get(bind_seg[bones[v * per + best]], -1)
	var by_region := {}
	for t in range(0, idx.size(), 3):
		var r := vreg[idx[t]]
		if not by_region.has(r):
			by_region[r] = []
		(by_region[r] as Array).append_array([idx[t], idx[t + 1], idx[t + 2]])
	for r in by_region:
		var a := arrays.duplicate()
		a[Mesh.ARRAY_INDEX] = PackedInt32Array(by_region[r])
		_add(out, a, regions[r])


func _process(_dt: float) -> void:
	_pose()


func _pose() -> void:
	if not skel.is_inside_tree():
		return
	var inv := skel.global_transform.affine_inverse()
	for k in _bones.size():
		skel.set_bone_global_pose(_bones[k], inv * boxer.segs[_bone_seg[k]].global_transform * _offset[k])
