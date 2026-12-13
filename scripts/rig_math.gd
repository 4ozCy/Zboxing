class_name RigMath
extends RefCounted
## Small math kit for the procedural rig: two-bone IK, limb bases, springs and easing.


## Middle joint (elbow/knee) of a two-bone chain reaching from root toward target.
## pole is a direction from root that the middle joint bends toward.
static func two_bone_ik(root: Vector3, target: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var to_t := target - root
	var dist := to_t.length()
	var dir := to_t / dist if dist > 1e-5 else Vector3.DOWN
	var d := clampf(dist, absf(l1 - l2) + 0.002, l1 + l2 - 0.002)
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var bend := pole - dir * pole.dot(dir)
	if bend.length_squared() < 1e-8:
		bend = perpendicular(dir)
	bend = bend.normalized()
	return root + dir * (l1 * cos_a) + bend * (l1 * sqrt(1.0 - cos_a * cos_a))


## End of the chain after IK: the target, pulled in to what the arm can reach.
static func reach(root: Vector3, target: Vector3, max_len: float) -> Vector3:
	var to_t := target - root
	return root + to_t.limit_length(max_len - 0.002)


## Basis whose +Y is y_axis, with +Z as close to z_hint as possible.
static func basis_from_y(y_axis: Vector3, z_hint: Vector3) -> Basis:
	var y := y_axis.normalized()
	var z := z_hint - y * z_hint.dot(y)
	if z.length_squared() < 1e-8:
		z = perpendicular(y)
	z = z.normalized()
	return Basis(y.cross(z), y, z)


static func perpendicular(v: Vector3) -> Vector3:
	var a := Vector3.BACK if absf(v.z) < 0.9 else Vector3.RIGHT
	return (a - v * a.dot(v)).normalized()


static func rot(axis: Vector3, angle: float) -> Basis:
	return Basis(axis, angle)


static func bezier2(a: Vector3, c: Vector3, b: Vector3, t: float) -> Vector3:
	return a.lerp(c, t).lerp(c.lerp(b, t), t)


static func ease_in_out(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func ease_out(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	return 1.0 - (1.0 - t) * (1.0 - t) * (1.0 - t)


## Accelerates through the whole stroke, as a thrown punch does, then settles.
static func ease_strike(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	return t * t * (2.2 - 1.2 * t)


## Frame-rate independent exponential smoothing factor.
static func damp(rate: float, dt: float) -> float:
	return 1.0 - exp(-rate * dt)


## Damped spring on a Vector3 (used for hit reactions and stagger).
class Spring3 extends RefCounted:
	var x := Vector3.ZERO
	var v := Vector3.ZERO
	var k := 100.0
	var c := 10.0
	var limit := 1.2

	func _init(stiffness: float, damping_ratio: float, max_value := 1.2) -> void:
		k = stiffness
		c = 2.0 * sqrt(stiffness) * damping_ratio
		limit = max_value

	func step(dt: float) -> void:
		v += (-k * x - c * v) * dt
		x += v * dt
		x = x.limit_length(limit)

	func kick(impulse: Vector3) -> void:
		v += impulse
