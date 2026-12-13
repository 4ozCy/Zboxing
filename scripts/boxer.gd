class_name Boxer
extends Node3D
## A procedurally animated boxer.
##
## Each physics tick: tick_logic() moves the root and advances punches, tick_pose() plants
## feet, integrates hit springs and solves the full-body pose (IK arms and legs on a
## twisting spine), and tick_hits() tests the punching glove against the opponent.
## Controllers (player input or AIBrain) only write move_input / block_input and call
## queue_punch() / request_slip().

signal punch_landed(attacker: Boxer, victim: Boxer, info: Dictionary)
signal punch_thrown(attacker: Boxer, punch: int)
signal knocked_out(boxer: Boxer, info: Dictionary)
signal rocked(boxer: Boxer)

enum Seg { PELVIS, ABDOMEN, CHEST, HEAD, UARM_L, FARM_L, HAND_L, UARM_R, FARM_R, HAND_R,
		THIGH_L, SHIN_L, FOOT_L, THIGH_R, SHIN_R, FOOT_R }
const SEG_COUNT := 16
enum Punch { NONE = -1, JAB, CROSS, HOOK, UPPERCUT }
enum State { ACTIVE, KO, WIN }

const THIGH := 0.44
const SHIN := 0.43
const UARM := 0.29
const FARM := 0.255
const GLOVE_OFFSET := 0.09
const ANKLE_H := 0.085
const BALL_FWD := 0.13
const STANCE_YAW := -0.5
const STAND_H := 0.95
const FIST_R := 0.065
const HEAD_R := 0.115
const TORSO_R := 0.15
const ROCK_STUN := 16.0  # head damage within a couple of seconds that staggers

## Per punch: lead hand?, duration, phase ends (windup a, strike b, hold c as fractions),
## damage, stamina cost, torso/hip twist (rad), forward lean, knee dip, weight shift,
## path (0 straight, 1 hook arc, 2 uppercut arc), elbow pole, thumb direction at impact,
## windup offset (rig axes).
const PUNCHES := {
	Punch.JAB: {name = "JAB", lead = true, dur = 0.30, a = 0.12, b = 0.42, c = 0.52, dmg = 3.2, force = 5.0,
		stam = 4.0, twist = -0.22, hip = -0.08, lean = 0.1, dip = 0.0, shift = 0.4, path = 0,
		pole = Vector3(-0.3, -1.0, 0.15), thumb = Vector3(1.0, -0.25, 0.0),
		windup = Vector3(0.0, -0.02, 0.05)},
	Punch.CROSS: {name = "CROSS", lead = false, dur = 0.42, a = 0.15, b = 0.45, c = 0.55, dmg = 6.5, force = 10.0,
		stam = 7.0, twist = 0.78, hip = 0.5, lean = 0.16, dip = 0.0, shift = 1.0, path = 0,
		pole = Vector3(0.3, -1.0, 0.15), thumb = Vector3(-1.0, -0.25, 0.0),
		windup = Vector3(0.02, -0.03, 0.07)},
	Punch.HOOK: {name = "HOOK", lead = true, dur = 0.5, a = 0.22, b = 0.5, c = 0.58, dmg = 7.5, force = 12.0,
		stam = 9.0, twist = -0.75, hip = -0.45, lean = 0.06, dip = 0.02, shift = 0.25, path = 1,
		pole = Vector3(-1.0, 0.4, 0.35), thumb = Vector3(0.0, 1.0, -0.2),
		windup = Vector3(-0.13, 0.0, 0.06)},
	Punch.UPPERCUT: {name = "UPPERCUT", lead = false, dur = 0.52, a = 0.25, b = 0.52, c = 0.6,
		dmg = 8.5, force = 13.0, stam = 10.0, twist = 0.5, hip = 0.35, lean = -0.04, dip = 0.08, shift = 0.5,
		path = 2, pole = Vector3(0.25, -1.0, -0.25), thumb = Vector3(1.0, 0.0, 0.3),
		windup = Vector3(0.03, -0.24, 0.02)},
}

# Glove targets relative to the neck base (rig axes), index 0 = left/lead, 1 = right/rear.
const GUARD := [Vector3(-0.10, 0.05, -0.31), Vector3(0.10, 0.08, -0.17)]
const BLOCK := [Vector3(-0.10, 0.14, -0.17), Vector3(0.10, 0.14, -0.16)]
const RAISED := [Vector3(-0.24, 0.53, -0.04), Vector3(0.24, 0.53, -0.04)]
const GUARD_POLE := [Vector3(-0.4, -1.0, 0.3), Vector3(0.4, -1.0, 0.3)]
const BLOCK_POLE := [Vector3(-0.1, -1.0, 0.05), Vector3(0.1, -1.0, 0.05)]
const GUARD_THUMB := [Vector3(0.4, 1.0, 0.1), Vector3(-0.4, 1.0, 0.1)]
# Ball-of-foot home positions (rig space) and toe yaw: orthodox, left foot forward.
const FOOT_HOME := [Vector3(-0.12, 0.0, -0.22), Vector3(0.17, 0.0, 0.24)]
const FOOT_YAW := [-0.18, -0.8]
const HEEL := [0.1, 0.42]

@export var display_name := "Boxer"
var team_color := Color(0.75, 0.05, 0.08)
var trim_color := Color(0.95, 0.8, 0.3)
var skin_color := Color(0.78, 0.55, 0.4)
var hair_color := Color(0.06, 0.04, 0.03)

var opponent: Boxer
var state := State.ACTIVE
var health := 100.0
var stamina := 100.0
var power_mult := 1.0
var speed_mult := 1.0

# Controller intents.
var move_input := Vector2.ZERO  # x = right, y = toward opponent
var block_input := false
var locked := true  # true during intro / after the fight

var punch := Punch.NONE
var punch_t := 0.0
var punch_dur := 1.0
var _pd: Dictionary = {}
var _p_body := false
var _p_target := Vector3.ZERO  # world
var _hit_done := false
var _contact := false
var _contact_local := Vector3.ZERO
var _whiffed := false
var _whoosh_done := false
var _queued := Punch.NONE
var _queued_body := false
var _queue_time := 0.0

var _vel := Vector3.ZERO
var _push := Vector3.ZERO
var _block_amt := 0.0
var _slip_t := 0.0
var _slip_dir := 0.0
var _slip_cd := 0.0
var _hurt_t := 0.0
var _stun := 0.0
var _rocked_t := 0.0
var _rocked_amt := 0.0
var _win_amt := 0.0
var _time := 0.0
var _last_dt := 1.0 / 60.0

var _spr_head := RigMath.Spring3.new(160.0, 0.3, 1.0)
var _spr_chest := RigMath.Spring3.new(90.0, 0.4, 0.5)
var _spr_pelvis := RigMath.Spring3.new(45.0, 0.55, 0.15)

var _foot_pos: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _foot_yaw: Array[float] = [0.0, 0.0]
var _step_t: Array[float] = [-1.0, -1.0]
var _step_from: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _step_from_yaw: Array[float] = [0.0, 0.0]
var _step_dur: Array[float] = [0.2, 0.2]

var rig: Node3D
var segs: Array[Node3D] = []
var ragdoll: Array[RigidBody3D] = []
var _xf: Array[Transform3D] = []
var _prev_global: Array[Transform3D] = []


func setup(name_: String, team: Color, trim: Color, skin: Color, hair: Color) -> void:
	display_name = name_
	team_color = team
	trim_color = trim
	skin_color = skin
	hair_color = hair
	rig = Node3D.new()
	rig.name = "Rig"
	add_child(rig)
	segs = BoxerBody.build(rig, BoxerBody.make_materials(team, trim, skin, hair))
	_xf.resize(SEG_COUNT)
	_prev_global.resize(SEG_COUNT)


## Full reset to a fresh, guarded stance (used by rematch tests and the harness).
func reset_state() -> void:
	if not ragdoll.is_empty():  # put the bones back on the animated rig
		for s in segs:
			s.reparent(rig, false)
		var holder := get_node_or_null("Ragdoll")
		if holder:
			remove_child(holder)
			holder.queue_free()
		ragdoll.clear()
	state = State.ACTIVE
	health = 100.0
	stamina = 100.0
	punch = Punch.NONE
	_queued = Punch.NONE
	_vel = Vector3.ZERO
	_push = Vector3.ZERO
	_block_amt = 0.0
	_slip_t = 0.0
	_hurt_t = 0.0
	_stun = 0.0
	_rocked_t = 0.0
	_rocked_amt = 0.0
	_win_amt = 0.0
	for s in [_spr_head, _spr_chest, _spr_pelvis]:
		s.x = Vector3.ZERO
		s.v = Vector3.ZERO
	move_input = Vector2.ZERO
	block_input = false
	snap_pose()


## Puts both feet at their home spots and solves one pose, so the first frame is clean.
func snap_pose() -> void:
	for side in 2:
		_foot_pos[side] = global_transform * FOOT_HOME[side]
		_foot_yaw[side] = rotation.y + FOOT_YAW[side]
		_step_t[side] = -1.0
	tick_pose(0.0)
	for i in SEG_COUNT:
		_prev_global[i] = segs[i].global_transform


# ---------------------------------------------------------------------------- queries

func is_punching() -> bool:
	return punch != Punch.NONE


## 0..1 progress of the current punch, or -1.
func punch_progress() -> float:
	return punch_t / punch_dur if punch != Punch.NONE else -1.0


## True while a punch is loading or flying (what a defender reacts to).
func is_threatening() -> bool:
	return punch != Punch.NONE and punch_progress() < _pd.b


func is_blocking() -> bool:
	return _block_amt > 0.5


func is_rocked() -> bool:
	return _rocked_t > 0.0


func can_punch() -> bool:
	if state != State.ACTIVE or locked or _hurt_t > 0.0 or _slip_t > 0.0:
		return false
	if punch == Punch.NONE:
		return true
	var p := punch_progress()
	# Late recovery cancels into the next punch; a miss leaves you out of shape for longer.
	return p > _pd.c + (1.0 - _pd.c) * (0.45 if _hit_done else 0.8)


func distance_to_opponent() -> float:
	if opponent == null:
		return 99.0
	var d := opponent.global_position - global_position
	d.y = 0.0
	return d.length()


func head_center() -> Vector3:
	return segs[Seg.HEAD].global_transform * Vector3(0, 0.165, -0.01)


func chest_center() -> Vector3:
	return segs[Seg.CHEST].global_transform * Vector3(0, 0.12, -0.02)


## Where body shots aim: solar plexus and lower ribs, under a high guard's elbows.
func body_target() -> Vector3:
	return segs[Seg.CHEST].global_transform * Vector3(0, 0.03, -0.06)


func glove_center(side: int) -> Vector3:
	return segs[Seg.HAND_L + side * 3].global_transform * Vector3(0, -0.09, 0)


func pelvis_world() -> Vector3:
	return segs[Seg.PELVIS].global_position


# ---------------------------------------------------------------------------- commands

func queue_punch(p: int, to_body := false) -> void:
	if state != State.ACTIVE or locked:
		return
	_queued = p
	_queued_body = to_body
	_queue_time = 0.4  # input buffer: mash the next punch during recovery


func request_slip(dir: float) -> void:
	if state != State.ACTIVE or locked or punch != Punch.NONE or _slip_t > 0.0 or _slip_cd > 0.0:
		return
	if stamina < 4.0:
		return
	_slip_t = 0.42
	_slip_dir = signf(dir)
	stamina -= 3.0
	Sfx.play("whoosh", -14.0, 0.75)


func set_winner() -> void:
	state = State.WIN
	punch = Punch.NONE
	block_input = false


# ---------------------------------------------------------------------------- tick

func tick_logic(dt: float) -> void:
	if state == State.KO:
		return
	_time += dt
	_last_dt = maxf(dt, 1e-4)
	_hurt_t = maxf(_hurt_t - dt, 0.0)
	_slip_cd = maxf(_slip_cd - dt, 0.0)
	if _slip_t > 0.0:
		_slip_t = maxf(_slip_t - dt, 0.0)
		if _slip_t == 0.0:
			_slip_cd = 0.15
	_stun = maxf(_stun - 5.0 * dt, 0.0)
	_rocked_t = maxf(_rocked_t - dt, 0.0)
	_rocked_amt = move_toward(_rocked_amt, 1.0 if _rocked_t > 0.0 else 0.0, dt * 3.0)
	_win_amt = move_toward(_win_amt, 1.0 if state == State.WIN else 0.0, dt * 2.0)
	var regen := 3.0 if punch != Punch.NONE else (7.0 if _block_amt > 0.5 else 13.0)
	stamina = minf(stamina + regen * dt, 100.0)
	var want_block := block_input and punch == Punch.NONE and state == State.ACTIVE and not locked
	_block_amt = move_toward(_block_amt, 1.0 if want_block else 0.0, dt / 0.09)
	_update_movement(dt)
	_update_punch(dt)


func tick_pose(dt: float) -> void:
	if state == State.KO:
		return
	for i in SEG_COUNT:
		_prev_global[i] = segs[i].global_transform
	_spr_head.step(dt)
	_spr_chest.step(dt)
	_spr_pelvis.step(dt)
	_update_feet(dt)
	_solve_pose()
	for i in SEG_COUNT:
		segs[i].transform = _xf[i]


func tick_hits() -> void:
	if punch == Punch.NONE or _hit_done or state != State.ACTIVE or opponent == null:
		return
	if opponent.state == State.KO:
		return
	var p := punch_progress()
	if p < _pd.a or p > _pd.c:
		return
	var side := 0 if _pd.lead else 1
	var fist := glove_center(side)
	var foe := opponent
	var zone := ""
	# The defender's gloves and forearms only stop punches while they are blocking.
	var guard := foe._block_amt
	if guard > 0.05:
		for s in 2:
			var gr := 0.1 * guard
			if fist.distance_to(foe.glove_center(s)) < FIST_R + gr:
				zone = "guard"
			# Upper forearm only: the elbows leave the side of the ribs open to hooks.
			var fa1 := foe.segs[Seg.HAND_L + s * 3].global_position
			var fa0 := foe.segs[Seg.FARM_L + s * 3].global_position.lerp(fa1, 0.4)
			if _seg_dist(fist, fa0, fa1) < FIST_R + 0.06 * guard:
				zone = "guard"
	# A punch scores only where it was aimed: a head shot that brushes the chest on its way
	# up slides off rather than counting as a body shot.
	if zone == "" and not _p_body:
		if fist.distance_to(foe.head_center()) < FIST_R + HEAD_R:
			zone = "head"
	elif zone == "":
		var t0 := foe.segs[Seg.ABDOMEN].global_transform * Vector3(0, 0.05, 0)
		var t1 := foe.segs[Seg.CHEST].global_transform * Vector3(0, 0.12, 0)  # top = neck base
		if _seg_dist(fist, t0, t1) < FIST_R + TORSO_R:
			zone = "body"
	if zone == "":
		return
	_hit_done = true
	_contact = true
	_contact_local = to_local(fist)
	if p < _pd.b:
		punch_t = _pd.b * punch_dur  # the glove stops on contact
	var dir := (fist - segs[Seg.UARM_L + side * 3].global_position)
	dir.y *= 0.5
	if punch == Punch.UPPERCUT:
		dir.y = absf(dir.y) + 0.35
	dir = dir.normalized()
	var counter: bool = foe.punch != Punch.NONE and foe.punch_progress() < foe._pd.c
	var tired := 0.65 + 0.35 * clampf(stamina / 60.0, 0.0, 1.0)
	var dmg: float = _pd.dmg * power_mult * tired
	var force: float = _pd.force * tired
	if counter:
		dmg *= 1.35
		force *= 1.25
	var info := {attacker = self, victim = foe, punch = punch, name = _pd.name, zone = zone,
		blocked = zone == "guard", counter = counter, damage = dmg, force = force, point = fist, dir = dir}
	foe.receive_hit(info)
	punch_landed.emit(self, foe, info)


# ---------------------------------------------------------------------------- hits

func receive_hit(info: Dictionary) -> void:
	if state != State.ACTIVE:
		return
	var dmg: float = info.damage
	var f: float = info.get("force", dmg)  # drives the reaction; dmg drives the health bar
	var d: Vector3 = global_basis.inverse() * info.dir  # rig space
	var power := clampf(f / 13.0, 0.0, 1.6)
	if info.zone == "guard":
		dmg *= 0.12
		stamina = maxf(stamina - 2.0 - f * 0.15, 0.0)
		_spr_head.kick(Vector3(d.z * 1.2, -d.x * 0.8, 0.0) * power)
		_spr_chest.kick(Vector3(d.z * 0.8, 0.0, -d.x * 0.4) * power)
		_push += _flat(info.dir) * (0.2 + 0.35 * power)
		info.damage = dmg
		health = maxf(health - dmg, 0.0)
		return
	if _rocked_t > 0.0:
		dmg *= 1.2
	info.damage = dmg
	if info.zone == "head":
		health -= dmg
		_stun += dmg
		var k := f * 0.75
		_spr_head.kick(Vector3(d.z * k + d.y * k * 0.9, -d.x * k * 1.2, -d.x * k * 0.7))
		_spr_chest.kick(Vector3(d.z * f * 0.18, -d.x * f * 0.15, -d.x * f * 0.1))
		_spr_pelvis.kick(Vector3(d.x, 0.0, d.z) * f * 0.03)
	else:
		health -= dmg * 0.7
		stamina = maxf(stamina - f * 1.4, 0.0)
		_stun += dmg * 0.35
		_spr_chest.kick(Vector3(-f * 0.32, -d.x * f * 0.2, -d.x * f * 0.15))
		_spr_head.kick(Vector3(-f * 0.25, 0.0, 0.0))
		_spr_pelvis.kick(Vector3(d.x * 0.5, -0.4, d.z) * f * 0.035)
	_push += _flat(info.dir) * (0.1 + 0.05 * f)  # the head snaps; the feet barely move
	if punch != Punch.NONE and (f >= 9.0 or info.counter):
		punch = Punch.NONE  # big shots interrupt
	_hurt_t = maxf(_hurt_t, 0.08 + 0.012 * f)
	if health <= 0.0:
		health = 0.0
		knock_out(info)
		return
	if _stun > ROCK_STUN and _rocked_t <= 0.0:
		_rocked_t = 2.6
		rocked.emit(self)


func knock_out(info: Dictionary) -> void:
	if state == State.KO:
		return
	state = State.KO
	punch = Punch.NONE
	ragdoll = BoxerBody.make_ragdoll(self, segs, _prev_global, _last_dt)
	var dir: Vector3 = info.get("dir", -global_basis.z)
	var hit_seg := Seg.HEAD if info.get("zone", "head") == "head" else Seg.CHEST
	var hb := ragdoll[hit_seg]
	var point: Vector3 = info.get("point", hb.global_position)
	var j := 9.0 + 1.1 * float(info.get("force", 10.0))
	hb.apply_impulse(dir * j, point - hb.global_position)
	ragdoll[Seg.CHEST].apply_central_impulse(_flat(dir) * j * 0.8 + Vector3.UP * 2.0)
	ragdoll[Seg.PELVIS].apply_central_impulse(_flat(dir) * j * 0.25)
	knocked_out.emit(self, info)


# ---------------------------------------------------------------------------- movement

func _update_movement(dt: float) -> void:
	var fwd := _to_foe()
	var right := fwd.cross(Vector3.UP)
	var mv := move_input.limit_length(1.0) if not locked and state == State.ACTIVE else Vector2.ZERO
	var mul := speed_mult * (1.0 - 0.45 * _block_amt) * (1.0 - 0.5 * _rocked_amt)
	if punch != Punch.NONE:
		mul *= 0.45
	if stamina < 20.0:
		mul *= 0.8
	var target := (right * mv.x * 1.45 + fwd * mv.y * (1.65 if mv.y > 0.0 else 1.35)) * mul
	if state == State.WIN:
		target = Vector3.ZERO
	_vel = _vel.move_toward(target, 8.0 * dt)
	# Lunge into straight punches: weight transfer carries the body a few centimetres.
	var lunge := Vector3.ZERO
	if punch != Punch.NONE and punch != Punch.UPPERCUT:
		var p := punch_progress()
		if p > _pd.a and p < _pd.b:
			lunge = fwd * 0.55 * _pd.shift
	position += (_vel + _push + lunge) * dt
	_push *= exp(-5.0 * dt)
	position.y = 0.0
	if opponent != null and state == State.ACTIVE:
		var face := atan2(-fwd.x, -fwd.z)
		rotation.y = lerp_angle(rotation.y, face, RigMath.damp(12.0, dt))


func _to_foe() -> Vector3:
	if opponent == null:
		return -global_basis.z
	var d := opponent.global_position - global_position
	d.y = 0.0
	return d.normalized() if d.length_squared() > 1e-6 else -global_basis.z


func _flat(v: Vector3) -> Vector3:
	v.y = 0.0
	return v.normalized() if v.length_squared() > 1e-8 else Vector3.ZERO


# ---------------------------------------------------------------------------- punches

func _update_punch(dt: float) -> void:
	_queue_time = maxf(_queue_time - dt, 0.0)
	if _queued != Punch.NONE and _queue_time <= 0.0:
		_queued = Punch.NONE
	if _queued != Punch.NONE and can_punch():
		_start_punch(_queued, _queued_body)
		_queued = Punch.NONE
	if punch == Punch.NONE:
		return
	punch_t += dt
	var p := punch_progress()
	if p < _pd.a and opponent != null:
		_p_target = _aim_point()  # track the target until the punch commits
	if not _whoosh_done and p >= _pd.a:
		_whoosh_done = true
		Sfx.play("whoosh", -10.0 + _pd.dmg * 0.3, 1.25 - _pd.dmg * 0.025)
		punch_thrown.emit(self, punch)
	if not _whiffed and not _hit_done and p > _pd.c:
		_whiffed = true  # a miss leaves you overextended
		var rem := punch_dur - punch_t
		punch_dur += rem * 0.35
		stamina = maxf(stamina - 1.5, 0.0)
	if punch_t >= punch_dur:
		punch = Punch.NONE


func _start_punch(p: int, to_body: bool) -> void:
	punch = p
	_pd = PUNCHES[p]
	_p_body = to_body
	punch_t = 0.0
	var tired := 1.0 + 0.35 * clampf((30.0 - stamina) / 30.0, 0.0, 1.0)
	punch_dur = _pd.dur * tired * (1.0 + 0.25 * _rocked_amt) / speed_mult
	stamina = maxf(stamina - _pd.stam, 0.0)
	_hit_done = false
	_contact = false
	_whiffed = false
	_whoosh_done = false
	_p_target = _aim_point()


func _aim_point() -> Vector3:
	if opponent == null:
		return global_transform * Vector3(0, 1.5, -1.0)
	var aim := opponent.body_target() if _p_body else opponent.head_center()
	var side := 0 if _pd.lead else 1
	if punch == Punch.HOOK:  # hooks land on the side: jaw, or ribs and liver
		aim += global_basis.x * (-1.0 if _pd.lead else 1.0) * (0.13 if _p_body else 0.06)
	var shoulder := segs[Seg.UARM_L + side * 3].global_position
	return aim + (aim - shoulder).normalized() * 0.08  # punch through the target


## 0..1 envelope: rises through windup and strike, holds, falls in recovery.
func _punch_env(p: float) -> float:
	if p < _pd.b:
		return RigMath.ease_in_out(p / _pd.b)
	if p < _pd.c:
		return 1.0
	return 1.0 - RigMath.ease_in_out((p - _pd.c) / (1.0 - _pd.c))


## Body drive: a slight counter-load in the windup, full rotation at impact.
func _body_curve(p: float) -> float:
	if p < _pd.a:
		return -0.25 * RigMath.ease_in_out(p / _pd.a)
	if p < _pd.b:
		return lerpf(-0.25, 1.0, RigMath.ease_in_out((p - _pd.a) / (_pd.b - _pd.a)))
	if p < _pd.c:
		return 1.0
	return 1.0 - RigMath.ease_in_out((p - _pd.c) / (1.0 - _pd.c))


func _fist_path(guard_pos: Vector3, frame: Basis) -> Vector3:
	var p := punch_progress()
	var wind: Vector3 = guard_pos + frame * (_pd.windup as Vector3)
	var tgt := to_local(_p_target)
	if p < _pd.a:
		return guard_pos.lerp(wind, RigMath.ease_in_out(p / _pd.a))
	if p < _pd.b:
		var s := RigMath.ease_strike((p - _pd.a) / (_pd.b - _pd.a))
		var mid := (wind + tgt) * 0.5
		match int(_pd.path):
			1:
				var sx := -1.0 if _pd.lead else 1.0
				return RigMath.bezier2(wind, mid + Vector3(0.34 * sx, 0.04, 0.12), tgt, s)
			2:  # rises close to your own body, then drives up under the chin
				return RigMath.bezier2(wind, wind.lerp(tgt, 0.45) + Vector3(0.0, -0.12, 0.0), tgt, s)
		return wind.lerp(tgt, s)
	var end := _contact_local if _contact else tgt
	if p < _pd.c:
		return end
	return end.lerp(guard_pos, RigMath.ease_in_out((p - _pd.c) / (1.0 - _pd.c)))


# ---------------------------------------------------------------------------- feet

func _update_feet(dt: float) -> void:
	var p := punch_progress()
	var pivot := [0.0, 0.0]
	var heel_extra := [0.0, 0.0]
	if punch != Punch.NONE:
		var w := maxf(_body_curve(p), 0.0)
		if not _pd.lead:
			pivot[1] = 0.45 * w  # rear foot turns on the ball
			heel_extra[1] = 0.35 * w
		elif punch == Punch.HOOK:
			pivot[0] = -0.5 * w
			heel_extra[0] = 0.35 * w
	var vel_local := global_basis.inverse() * _vel
	for side in 2:
		var home_local: Vector3 = FOOT_HOME[side] + vel_local * 0.14
		var home: Vector3 = global_transform * home_local
		home.y = 0.0
		var home_yaw: float = rotation.y + FOOT_YAW[side] + pivot[side]
		if _step_t[side] >= 0.0:
			_step_t[side] += dt / _step_dur[side]
			var t := minf(_step_t[side], 1.0)
			var e := RigMath.ease_in_out(t)
			var pos := _step_from[side].lerp(home, e)
			pos.y = sin(t * PI) * (0.03 + 0.25 * _step_from[side].distance_to(home))
			_foot_pos[side] = pos
			_foot_yaw[side] = lerp_angle(_step_from_yaw[side], home_yaw, e)
			if t >= 1.0:
				_step_t[side] = -1.0
				_foot_pos[side].y = 0.0
				if _step_from[side].distance_to(home) > 0.12:
					Sfx.play("step", -26.0, randf_range(0.9, 1.15))
		else:
			# Planted feet pivot on the ball instead of stepping for small turns.
			_foot_yaw[side] = lerp_angle(_foot_yaw[side], home_yaw, RigMath.damp(10.0, dt))
	var err := [0.0, 0.0]
	for side in 2:
		var home: Vector3 = global_transform * (FOOT_HOME[side] + vel_local * 0.14)
		home.y = 0.0
		var f := _foot_pos[side]
		f.y = 0.0
		err[side] = f.distance_to(home) + 0.12 * absf(angle_difference(_foot_yaw[side],
				rotation.y + FOOT_YAW[side] + pivot[side]))
	var threshold := 0.085 if state == State.ACTIVE else 0.05
	for i in 2:
		var side: int = 0 if err[0] >= err[1] else 1
		if i == 1:
			side = 1 - side
		var other := 1 - side
		if _step_t[side] < 0.0 and err[side] > threshold and (_step_t[other] < 0.0 or _step_t[other] > 0.65):
			_step_t[side] = 0.0
			_step_from[side] = _foot_pos[side]
			_step_from_yaw[side] = _foot_yaw[side]
			_step_dur[side] = clampf(0.2 - _vel.length() * 0.03, 0.13, 0.2)
			break


# ---------------------------------------------------------------------------- pose

func _solve_pose() -> void:
	var t := _time
	var p := punch_progress()
	var pc := 0.0
	var pc_hip := 0.0
	var env := 0.0
	if punch != Punch.NONE:
		pc = _body_curve(p)
		pc_hip = _body_curve(minf(p + 0.07, 1.0))  # hips lead the shoulders
		env = _punch_env(p)
	var slip := 0.0
	if _slip_t > 0.0:
		slip = pow(sin((1.0 - _slip_t / 0.42) * PI), 0.7)
	var blk := _block_amt
	var rk := _rocked_amt
	var win := _win_amt
	var tired := clampf(1.0 - stamina / 100.0, 0.0, 1.0)
	var hurt := clampf(_hurt_t / 0.25, 0.0, 1.0)

	var twist: float = (_pd.twist * pc) if punch != Punch.NONE else 0.0
	var hip_twist: float = (_pd.hip * pc_hip) if punch != Punch.NONE else 0.0
	var lean: float = (_pd.lean * maxf(pc, 0.0)) if punch != Punch.NONE else 0.0
	var dip := 0.0
	var shift := 0.0
	if punch != Punch.NONE:
		dip = _pd.dip * sin(clampf(p / _pd.b, 0.0, 1.0) * PI * 0.9) * (1.6 if punch == Punch.UPPERCUT else 1.0)
		shift = _pd.shift * maxf(pc, 0.0)
	var stance := STANCE_YAW * (1.0 - 0.6 * win)
	var bounce := sin(t * TAU * 1.7) * 0.011 * (1.0 - 0.7 * absf(pc)) * (1.0 - 0.6 * rk) * (1.0 - blk * 0.5)
	if win > 0.0:
		bounce += absf(sin(t * TAU * 1.2)) * 0.05 * win
	var breath := sin(t * TAU * (0.3 + 0.5 * tired)) * (0.012 + 0.03 * tired)
	var wobble := Vector3(sin(t * 2.3) * 0.06, 0.0, sin(t * 1.7 + 1.0) * 0.04) * rk
	var roll := -_slip_dir * 0.4 * slip + sin(t * 2.9) * 0.08 * rk
	var stepping := 0.0
	for side in 2:
		if _step_t[side] >= 0.0:
			stepping = maxf(stepping, sin(_step_t[side] * PI))

	# Pelvis.
	var ppos := Vector3(_slip_dir * 0.1 * slip, 0.0, 0.0) + wobble + _spr_pelvis.x
	ppos += Vector3(-0.03, 0.0, -0.07) * shift
	ppos.y = STAND_H + 0.03 * win + bounce - dip - 0.07 * slip - 0.025 * blk - 0.05 * rk - 0.012 * stepping
	var pelvis_b := Basis(Vector3.BACK, roll * 0.45) * Basis(Vector3.UP, stance * 0.85 + hip_twist) \
			* Basis(Vector3.RIGHT, -0.04 * (1.0 - win))
	# Keep both legs reachable: lower the pelvis rather than over-straighten a knee.
	var ankles: Array[Vector3] = []
	var foot_b: Array[Basis] = []
	var max_y := ppos.y
	for side in 2:
		var ball := to_local(_foot_pos[side])
		var yaw := _foot_yaw[side] - rotation.y
		var heel: float = HEEL[side] * (1.0 - 0.5 * win) + 0.08 * maxf(bounce * 60.0, 0.0)
		if punch != Punch.NONE:
			var w := maxf(pc, 0.0)
			if side == 1 and not _pd.lead:
				heel += 0.35 * w
			elif side == 0 and punch == Punch.HOOK:
				heel += 0.3 * w
		if _step_t[side] >= 0.0:
			heel += 0.25 * sin(_step_t[side] * PI)
		var fb := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -heel)
		var ankle := ball + fb * Vector3(0, ANKLE_H, BALL_FWD)
		ankles.append(ankle)
		foot_b.append(fb)
		var hip_off := pelvis_b * Vector3(0.095 * (-1.0 if side == 0 else 1.0), -0.06, 0.0)
		var hip_xz := Vector2(ppos.x + hip_off.x - ankle.x, ppos.z + hip_off.z - ankle.z)
		var reach_len := (THIGH + SHIN) * 0.985
		var hy := ankle.y + sqrt(maxf(reach_len * reach_len - hip_xz.length_squared(), 0.01))
		max_y = minf(max_y, hy - hip_off.y)
	ppos.y = minf(ppos.y, max_y)
	_xf[Seg.PELVIS] = Transform3D(pelvis_b, ppos)

	# Spine: twist spreads up the chain, chest carries the full rotation.
	var crunch := _spr_chest.x
	var abd_o := ppos + pelvis_b * Vector3(0, 0.06, 0)
	var abd_b := Basis(Vector3.BACK, roll * 0.75) \
			* Basis(Vector3.UP, stance * 0.92 + lerpf(hip_twist, twist, 0.5)) \
			* Basis(Vector3.RIGHT, -(0.05 + lean * 0.5 + 0.06 * blk + 0.08 * rk) * (1.0 - win) + breath * 0.3) \
			* Basis.from_euler(crunch * 0.5)
	var chest_o := abd_o + abd_b * Vector3(0, 0.2, 0)
	var chest_b := Basis(Vector3.BACK, roll) * Basis(Vector3.UP, stance + twist) \
			* Basis(Vector3.RIGHT, -(0.11 + lean + 0.08 * blk + 0.05 * rk) * (1.0 - 0.8 * win) + breath) \
			* Basis.from_euler(crunch)
	_xf[Seg.ABDOMEN] = Transform3D(abd_b, abd_o)
	_xf[Seg.CHEST] = Transform3D(chest_b, chest_o)
	var neck := chest_o + chest_b * Vector3(0, 0.27, 0)
	# Head stays on the opponent while the torso turns, then the springs add the snap.
	var head_b := Basis(Vector3.BACK, roll * 0.7 + sin(t * 3.7) * 0.12 * rk) \
			* Basis(Vector3.UP, (stance + twist) * 0.2) \
			* Basis(Vector3.RIGHT, -0.1 + 0.25 * win - 0.08 * blk + sin(t * 2.1) * 0.1 * rk) \
			* Basis.from_euler(_spr_head.x)
	_xf[Seg.HEAD] = Transform3D(head_b, neck)

	# Arms.
	var guard_b := Basis(Vector3.BACK, roll * 0.8) * Basis(Vector3.UP, twist * 0.3)
	for side in 2:
		var sx := -1.0 if side == 0 else 1.0
		var g: Vector3 = (GUARD[side] as Vector3).lerp(BLOCK[side], blk)
		g += Vector3(0.07 * sx, -0.2, 0.08) * rk
		g += Vector3(0.05 * sx, -0.08, 0.06) * hurt
		g.y -= 0.06 * tired * tired - breath * 0.4
		g = g.lerp(RAISED[side], win)
		var pole: Vector3 = (GUARD_POLE[side] as Vector3).lerp(BLOCK_POLE[side], blk)
		var thumb: Vector3 = GUARD_THUMB[side]
		var target := neck + guard_b * g
		if win > 0.0:
			target.y += sin(t * TAU * 1.2 + side) * 0.03 * win
		var punching_hand := punch != Punch.NONE and (side == 0) == bool(_pd.lead)
		if punching_hand:
			target = _fist_path(target, guard_b)
			pole = pole.lerp(_pd.pole, env)
			thumb = thumb.lerp(_pd.thumb, env)
		var shoulder := chest_o + chest_b * Vector3(0.185 * sx, 0.235, 0.0)
		# Shoulder rolls forward into a straight punch for extra reach.
		if punching_hand and int(_pd.path) == 0:
			shoulder += (target - shoulder).normalized() * 0.04 * env
		# The glove sits along the forearm, so refine the wrist until the glove centre is on target.
		var fdir := (target - shoulder).normalized()
		var wrist_t := RigMath.reach(shoulder, target - fdir * GLOVE_OFFSET, UARM + FARM)
		var elbow := RigMath.two_bone_ik(shoulder, wrist_t, UARM, FARM, pole)
		for it in 2:
			fdir = (wrist_t - elbow).normalized()
			wrist_t = RigMath.reach(shoulder, target - fdir * GLOVE_OFFSET, UARM + FARM)
			elbow = RigMath.two_bone_ik(shoulder, wrist_t, UARM, FARM, pole)
		var ua := RigMath.basis_from_y(shoulder - elbow, pole)
		var fa := RigMath.basis_from_y(elbow - wrist_t, pole)
		# Glove -Z is the thumb, so a guard keeps the wrist near zero twist (ragdoll limits).
		var hb := RigMath.basis_from_y(elbow - wrist_t, -thumb)
		_xf[Seg.UARM_L + side * 3] = Transform3D(ua, shoulder)
		_xf[Seg.FARM_L + side * 3] = Transform3D(fa, elbow)
		_xf[Seg.HAND_L + side * 3] = Transform3D(hb, wrist_t)

	# Legs.
	for side in 2:
		var sx := -1.0 if side == 0 else 1.0
		var hip := ppos + pelvis_b * Vector3(0.095 * sx, -0.06, 0.0)
		var ankle := ankles[side]
		var toe_dir := foot_b[side] * Vector3.FORWARD
		toe_dir.y = 0.0
		var pole := toe_dir.normalized() + Vector3(0.18 * sx, 0.0, 0.0)
		var ank := RigMath.reach(hip, ankle, THIGH + SHIN)
		var knee := RigMath.two_bone_ik(hip, ank, THIGH, SHIN, pole)
		_xf[Seg.THIGH_L + side * 3] = Transform3D(RigMath.basis_from_y(hip - knee, -pole), hip)
		_xf[Seg.SHIN_L + side * 3] = Transform3D(RigMath.basis_from_y(knee - ank, -pole), knee)
		_xf[Seg.FOOT_L + side * 3] = Transform3D(foot_b[side], ank)


static func _seg_dist(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-8), 0.0, 1.0)
	return p.distance_to(a + ab * t)
