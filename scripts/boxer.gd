class_name Boxer
extends Node3D
## A procedurally animated MMA fighter (the class keeps its original name).
##
## Each physics tick: tick_logic() moves the root and advances strikes, tick_pose() plants
## feet, integrates hit springs and solves the full-body pose (IK arms and legs on a
## twisting spine), and tick_hits() tests the striking glove or shin against the opponent.
## Damage leaves marks: bruises and swelling where hits land, cuts that bleed, and leg
## damage that slows the fighter down.
## Controllers (player input or AIBrain) only write move_input / block_input and call
## queue_punch() / request_slip().

signal punch_landed(attacker: Boxer, victim: Boxer, info: Dictionary)
signal punch_thrown(attacker: Boxer, punch: int)
signal knocked_out(boxer: Boxer, info: Dictionary)
signal rocked(boxer: Boxer)
## Clinch events: grab, slam, throw, choke, escape (attacker is the escaper), impact.
signal grapple_event(attacker: Boxer, victim: Boxer, event: String)

enum Seg { PELVIS, ABDOMEN, CHEST, HEAD, UARM_L, FARM_L, HAND_L, UARM_R, FARM_R, HAND_R,
		THIGH_L, SHIN_L, FOOT_L, THIGH_R, SHIN_R, FOOT_R }
const SEG_COUNT := 16
enum Punch { NONE = -1, JAB, CROSS, HOOK, UPPERCUT, LEG_KICK, HIGH_KICK }
enum State { ACTIVE, KO, WIN, DOWN }  # DOWN: slammed or thrown, ragdolled, gets back up
enum Grip { NONE, HOLDING, HELD }
enum Move { NONE, SLAM, THROW, CHOKE }

const THIGH := 0.44
const SHIN := 0.43
const UARM := 0.29
const FARM := 0.255
const GLOVE_OFFSET := 0.075  # wrist to the centre of a 4 oz MMA glove
const ANKLE_H := 0.085
const BALL_FWD := 0.13
const STANCE_YAW := -0.5
const STAND_H := 0.95
const FIST_R := 0.055
const LEG_R := 0.06
const HEAD_R := 0.115
const TORSO_R := 0.15
const GRAB_RANGE := 0.95
const CLINCH_D := 0.62
const SLAM_LIFT := 0.4  # seconds lifting before the slam
const THROW_WIND := 0.3
const DOWN_TIME := 2.4  # on the canvas before getting up
const RISE_TIME := 0.8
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
	# Rear-leg roundhouse kicks. HIGH_KICK goes to the head, or to the ribs when thrown as a
	# body shot. Twist/hip turn the hips over, lean < 0 leans away as a counterweight.
	Punch.LEG_KICK: {name = "LEG KICK", lead = false, kick = true, dur = 0.56, a = 0.3, b = 0.52, c = 0.62,
		dmg = 3.5, force = 8.0, stam = 9.0, twist = 0.3, hip = 0.85, lean = -0.08, dip = 0.03, shift = 0.6,
		path = 3},
	Punch.HIGH_KICK: {name = "HEAD KICK", lead = false, kick = true, dur = 0.72, a = 0.32, b = 0.54, c = 0.63,
		dmg = 12.0, force = 18.0, stam = 15.0, twist = 0.45, hip = 1.2, lean = -0.3, dip = 0.0, shift = 0.7,
		path = 3},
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
var _is_kick := false
var grip := Grip.NONE
var grip_move := Move.NONE
var grip_t := 0.0
var escape := 0.0  # held fighter breaking free, 0..1
var choke := 0.0  # 0..1, choked out at 1
var _role := Grip.NONE  # last grip role, so the arms ease out of it
var _clinch := 0.0
var _choke_amt := 0.0
var _lift := 0.0
var _down_t := 0.0
var _down_kind := ""
var _down_hit := false
var _down_by: Boxer
var _rise_t := 0.0
var _rise_from: Array[Transform3D] = []
var leg_damage := 0.0  # 0..100 from leg kicks: slows footwork and makes the fighter limp

# Damage marks per region, in that segment's local space: Vector4(pos, amount 0..1).
var marks := {Seg.HEAD: [], Seg.CHEST: [], Seg.THIGH_L: [], Seg.THIGH_R: []}
var cuts: Array = []  # head cuts: Vector4(pos, bleed 0..1)
var skin_mats := {}  # region seg -> ShaderMaterial; -1 = unmarked limbs
var _marks_dirty := true
var _fight_time := 0.0
var _rng := RandomNumberGenerator.new()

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
var model: FighterModel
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
	var mats := BoxerBody.make_materials(team, trim, skin, hair)
	skin_mats = mats.skin_regions
	segs = BoxerBody.build(rig, mats)
	model = FighterModel.new()
	add_child(model)
	model.setup(self, mats)
	_rng.seed = hash(name_)
	_xf.resize(SEG_COUNT)
	_prev_global.resize(SEG_COUNT)


## Full reset to a fresh, guarded stance (used by rematch tests and the harness).
func reset_state() -> void:
	_drop_ragdoll()
	grip = Grip.NONE
	grip_move = Move.NONE
	_role = Grip.NONE
	_clinch = 0.0
	_choke_amt = 0.0
	_lift = 0.0
	_rise_t = 0.0
	escape = 0.0
	choke = 0.0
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
	leg_damage = 0.0
	_is_kick = false
	for k in marks:
		marks[k] = []
	cuts = []
	_marks_dirty = true
	_fight_time = 0.0
	for s in [_spr_head, _spr_chest, _spr_pelvis]:
		s.x = Vector3.ZERO
		s.v = Vector3.ZERO
	move_input = Vector2.ZERO
	block_input = false
	snap_pose()


## Puts the bones back on the animated rig.
func _drop_ragdoll() -> void:
	if ragdoll.is_empty():
		return
	for s in segs:
		s.reparent(rig, false)
	var holder := get_node_or_null("Ragdoll")
	if holder:
		remove_child(holder)
		holder.queue_free()
	ragdoll.clear()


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


func is_down() -> bool:
	return state == State.KO or state == State.DOWN


func can_punch() -> bool:
	if state != State.ACTIVE or locked or _hurt_t > 0.0 or _slip_t > 0.0 or grip != Grip.NONE:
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
	return segs[Seg.HAND_L + side * 3].global_transform * Vector3(0, -0.075, 0)


func is_kicking() -> bool:
	return punch != Punch.NONE and _is_kick


func pelvis_world() -> Vector3:
	return segs[Seg.PELVIS].global_position


# ---------------------------------------------------------------------------- commands

func queue_punch(p: int, to_body := false) -> void:
	if state != State.ACTIVE or locked or grip != Grip.NONE:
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


# ---------------------------------------------------------------------------- grappling

## Collar tie on the opponent's neck: works up close unless they are slipping or kicking.
func try_grab() -> bool:
	var foe := opponent
	if foe == null or punch != Punch.NONE or not can_punch() or stamina < 10.0:
		return false
	if foe.state != State.ACTIVE or foe.grip != Grip.NONE or foe._slip_t > 0.0 or foe.is_kicking():
		return false
	if distance_to_opponent() > GRAB_RANGE:
		return false
	stamina -= 10.0
	_queued = Punch.NONE
	grip = Grip.HOLDING
	grip_move = Move.NONE
	grip_t = 0.0
	foe.grip = Grip.HELD
	foe.punch = Punch.NONE
	foe._queued = Punch.NONE
	foe.escape = 0.0
	foe.choke = 0.0
	grapple_event.emit(self, foe, "grab")
	return true


## From the clinch: Move.SLAM, Move.THROW or Move.CHOKE.
func grapple_move(m: int) -> void:
	if grip != Grip.HOLDING or grip_move != Move.NONE or m == Move.NONE:
		return
	grip_move = m
	grip_t = 0.0
	stamina = maxf(stamina - (12.0 if m == Move.SLAM else 8.0), 0.0)
	grapple_event.emit(self, opponent, ["", "slam", "throw", "choke"][m])


## The holder runs the clinch: lift then slam, wind up then throw, or choke against the
## victim's escape. A fresh fighter fights out of a choke; a hurt one gets choked out.
func _tick_grip(dt: float) -> void:
	var foe := opponent
	if locked or foe.state != State.ACTIVE or state != State.ACTIVE:
		_release()
		return
	grip_t += dt
	var hp := foe.health / 100.0
	match grip_move:
		Move.SLAM:
			foe._lift = RigMath.ease_in_out(minf(grip_t / SLAM_LIFT, 1.0))
			if grip_t >= SLAM_LIFT:
				_release()
				foe._take_down(self, "slam")
			return
		Move.THROW:
			foe._lift = 0.3 * minf(grip_t / THROW_WIND, 1.0)
			if grip_t >= THROW_WIND:
				_release()
				foe._take_down(self, "throw")
			return
		Move.CHOKE:
			stamina = maxf(stamina - 6.0 * dt, 0.0)
			foe.stamina = maxf(foe.stamina - 20.0 * dt, 0.0)
			foe.choke += dt * (0.15 + 0.55 * (1.0 - hp))
			foe.escape += dt * 0.45 * hp
			if foe.choke >= 1.0:
				_release()
				foe.knock_out({zone = "neck", kind = "choke", dir = _to_foe() * 0.3, force = 0.0,
						point = foe.head_center()})
				return
		_:
			foe.escape += dt * (0.35 + 0.3 * hp)  # hold too long and they pummel free
	if foe.escape >= 1.0:
		var away := _to_foe()
		_release()
		foe._push += away * 0.9
		_push -= away * 0.5
		_hurt_t = 0.35  # off balance for a moment
		grapple_event.emit(foe, self, "escape")


func _release() -> void:
	if opponent:
		opponent.grip = Grip.NONE
		opponent._lift = 0.0
	grip = Grip.NONE
	grip_move = Move.NONE


## Slammed or thrown: ragdoll onto the canvas, take the damage on landing, then get up.
func _take_down(by: Boxer, kind: String) -> void:
	state = State.DOWN
	punch = Punch.NONE
	_is_kick = false
	_down_t = 0.0
	_down_kind = kind
	_down_hit = false
	_down_by = by
	ragdoll = BoxerBody.make_ragdoll(self, segs, _prev_global, _last_dt)
	var away := by._to_foe()
	if kind == "slam":
		# Driven back-first into the canvas: chest down and away, legs up and over.
		ragdoll[Seg.CHEST].apply_central_impulse(Vector3.DOWN * 30.0 + away * 48.0)
		ragdoll[Seg.HEAD].apply_central_impulse(Vector3.DOWN * 12.0 + away * 16.0)
		for s in [Seg.THIGH_L, Seg.THIGH_R]:
			ragdoll[s].apply_central_impulse(Vector3.UP * 26.0 - away * 10.0)
		for s in [Seg.SHIN_L, Seg.SHIN_R]:
			ragdoll[s].apply_central_impulse(Vector3.UP * 10.0 - away * 6.0)
	else:
		# Hip toss: the whole body flies away and rolls over.
		var side := away.cross(Vector3.UP)
		for rb in ragdoll:
			rb.apply_central_impulse((away * 2.6 + side * 0.8 + Vector3.UP * 2.1) * rb.mass)
		for s in [Seg.THIGH_L, Seg.THIGH_R, Seg.SHIN_L, Seg.SHIN_R]:
			ragdoll[s].apply_central_impulse((Vector3.UP * 1.5 + away * 1.0) * ragdoll[s].mass)


func _tick_down(dt: float) -> void:
	_down_t += dt
	var chest := ragdoll[Seg.CHEST].global_position
	if not _down_hit and (chest.y < 0.35 or _down_t > 0.8):
		_down_hit = true
		var dmg := 15.0 if _down_kind == "slam" else 8.0
		health = maxf(health - dmg, 0.0)
		stamina = maxf(stamina - 25.0, 0.0)
		_stun += dmg
		grapple_event.emit(_down_by, self, "impact")
		if health <= 0.0:
			knock_out({zone = "body", kind = _down_kind, dir = Vector3.DOWN, force = 14.0, point = chest})
			return
	if _down_t >= DOWN_TIME:
		_get_up()


## Back on the feet: the rig takes over again and the pose blends up from the canvas.
func _get_up() -> void:
	_rise_from.clear()
	for sg in segs:
		_rise_from.append(sg.global_transform)
	var pel := segs[Seg.PELVIS].global_position
	_drop_ragdoll()
	global_position = Arena.clamp_octagon(Vector3(pel.x, 0.0, pel.z), Arena.FIGHT_LIMIT)
	var d := _to_foe()
	rotation.y = atan2(-d.x, -d.z)
	state = State.ACTIVE
	_vel = Vector3.ZERO
	_push = Vector3.ZERO
	_lift = 0.0
	for sp in [_spr_head, _spr_chest, _spr_pelvis]:
		sp.x = Vector3.ZERO
		sp.v = Vector3.ZERO
	for side in 2:
		_foot_pos[side] = global_transform * FOOT_HOME[side]
		_foot_yaw[side] = rotation.y + FOOT_YAW[side]
		_step_t[side] = -1.0
	_rise_t = RISE_TIME
	_hurt_t = RISE_TIME + 0.2


func _grip_hand(side: int, sx: float) -> Vector3:
	var foe := opponent
	var w: Vector3
	if _role == Grip.HOLDING:
		if grip_move == Move.SLAM:  # arms round the waist
			w = foe.segs[Seg.PELVIS].global_transform * Vector3(-sx * 0.13, 0.04, 0.07)
		elif grip_move == Move.CHOKE:  # forearm under the chin
			w = foe.segs[Seg.HEAD].global_transform * Vector3(-sx * 0.035, 0.03, -0.075)
		else:  # collar tie, hands behind the neck
			w = foe.segs[Seg.HEAD].global_transform * Vector3(-sx * 0.05, 0.09, 0.075)
	else:  # held: fighting the holder's wrists
		w = foe.segs[Seg.FARM_L + (1 - side) * 3].global_transform * Vector3(0, -0.13, 0)
	return to_local(w)


# ---------------------------------------------------------------------------- tick

func tick_logic(dt: float) -> void:
	if state == State.KO:
		return
	if state == State.DOWN:
		_tick_down(dt)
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
	if grip != Grip.NONE:
		_role = grip
	var choking := grip_move == Move.CHOKE or (grip == Grip.HELD and opponent.grip_move == Move.CHOKE)
	_clinch = move_toward(_clinch, 1.0 if grip != Grip.NONE else 0.0, dt * 7.0)
	_choke_amt = move_toward(_choke_amt, 1.0 if choking and grip != Grip.NONE else 0.0, dt * 3.0)
	if grip == Grip.HOLDING:
		_tick_grip(dt)
	var want_block := block_input and punch == Punch.NONE and state == State.ACTIVE and not locked and grip == Grip.NONE
	_block_amt = move_toward(_block_amt, 1.0 if want_block else 0.0, dt / 0.09)
	_update_movement(dt)
	_update_punch(dt)


func tick_pose(dt: float) -> void:
	if is_down():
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
	if _rise_t > 0.0:  # getting up: blend out of the pose it landed in
		_rise_t = maxf(_rise_t - dt, 0.0)
		var e := RigMath.ease_in_out(1.0 - _rise_t / RISE_TIME)
		for i in SEG_COUNT:
			segs[i].global_transform = _rise_from[i].interpolate_with(segs[i].global_transform, e)


func tick_hits() -> void:
	if punch == Punch.NONE or _hit_done or state != State.ACTIVE or opponent == null:
		return
	if opponent.is_down():
		return
	var p := punch_progress()
	if p < _pd.a or p > _pd.c:
		return
	var foe := opponent
	var zone := ""
	var pt := Vector3.ZERO
	for sp in _strike_points():
		zone = _zone_at(sp, LEG_R if _is_kick else FIST_R, foe)
		if zone != "":
			pt = sp
			break
	if zone == "":
		return
	_hit_done = true
	_contact = true
	# Punches freeze the glove on contact, kicks freeze the ankle (the shin stays on target).
	_contact_local = to_local(segs[Seg.FOOT_R].global_position if _is_kick else pt)
	if p < _pd.b:
		punch_t = _pd.b * punch_dur
	var dir: Vector3
	if _is_kick:  # a roundhouse drives across and in, from the kicking side
		dir = (global_basis * Vector3(-0.75, 0.12 if punch == Punch.HIGH_KICK and not _p_body else 0.0, -0.65)).normalized()
	else:
		var side := 0 if _pd.lead else 1
		dir = (pt - segs[Seg.UARM_L + side * 3].global_position)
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
	var info := {attacker = self, victim = foe, punch = punch, name = strike_name(), zone = zone,
		blocked = zone == "guard", counter = counter, damage = dmg, force = force, point = pt, dir = dir,
		kick = _is_kick}
	foe.receive_hit(info)
	punch_landed.emit(self, foe, info)


func strike_name() -> String:
	if punch == Punch.HIGH_KICK and _p_body:
		return "BODY KICK"
	return _pd.get("name", "")


## World points that can land: the glove centre, or samples down the shin to the instep.
func _strike_points() -> Array[Vector3]:
	if not _is_kick:
		return [glove_center(0 if _pd.lead else 1)]
	var knee := segs[Seg.SHIN_R].global_position
	var ankle := segs[Seg.FOOT_R].global_position
	return [knee.lerp(ankle, 0.35), knee.lerp(ankle, 0.6), knee.lerp(ankle, 0.85), ankle,
		segs[Seg.FOOT_R].global_transform * Vector3(0, -0.04, -0.13)]


func _zone_at(pt: Vector3, r: float, foe: Boxer) -> String:
	if punch == Punch.LEG_KICK:  # the guard can't stop a low kick; the thighs are the target
		for s in 2:
			var hip := foe.segs[Seg.THIGH_L + s * 3].global_position
			var knee := foe.segs[Seg.SHIN_L + s * 3].global_position
			if _seg_dist(pt, hip.lerp(knee, 0.2), knee) < r + 0.085:
				return "leg"
		return ""
	# The defender's gloves and forearms only stop strikes while they are blocking.
	var guard := foe._block_amt
	if guard > 0.05:
		for s in 2:
			if pt.distance_to(foe.glove_center(s)) < r + 0.09 * guard:
				return "guard"
			# Upper forearm only: the elbows leave the side of the ribs open to hooks.
			var fa1 := foe.segs[Seg.HAND_L + s * 3].global_position
			var fa0 := foe.segs[Seg.FARM_L + s * 3].global_position.lerp(fa1, 0.4)
			if _seg_dist(pt, fa0, fa1) < r + 0.06 * guard:
				return "guard"
	# A strike scores only where it was aimed: a head shot that brushes the chest on its way
	# up slides off rather than counting as a body shot.
	if not _p_body:
		return "head" if pt.distance_to(foe.head_center()) < r + HEAD_R else ""
	var t0 := foe.segs[Seg.ABDOMEN].global_transform * Vector3(0, 0.05, 0)
	var t1 := foe.segs[Seg.CHEST].global_transform * Vector3(0, 0.12, 0)  # top = neck base
	return "body" if _seg_dist(pt, t0, t1) < r + TORSO_R else ""


# ---------------------------------------------------------------------------- hits

func receive_hit(info: Dictionary) -> void:
	if state != State.ACTIVE:
		return
	var dmg: float = info.damage
	var f: float = info.get("force", dmg)  # drives the reaction; dmg drives the health bar
	var d: Vector3 = global_basis.inverse() * info.dir  # rig space
	var power := clampf(f / 13.0, 0.0, 1.6)
	if info.zone == "guard":
		dmg *= 0.25 if info.get("kick", false) else 0.12  # a blocked kick still hurts the arms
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
	var pt: Vector3 = info.point
	if info.zone == "head":
		health -= dmg
		_stun += dmg
		var k := f * 0.75
		_spr_head.kick(Vector3(d.z * k + d.y * k * 0.9, -d.x * k * 1.2, -d.x * k * 0.7))
		_spr_chest.kick(Vector3(d.z * f * 0.18, -d.x * f * 0.15, -d.x * f * 0.1))
		_spr_pelvis.kick(Vector3(d.x, 0.0, d.z) * f * 0.03)
		_mark(Seg.HEAD, pt, dmg * 0.055)
		_maybe_cut(pt, dmg, bool(info.counter))
	elif info.zone == "leg":
		health -= dmg
		leg_damage = minf(leg_damage + dmg * 3.2, 100.0)
		stamina = maxf(stamina - f * 0.5, 0.0)
		# The leg buckles and the lead foot gets swept off its spot.
		_spr_pelvis.kick(Vector3(d.x * 0.25, -0.55, d.z * 0.2) * power)
		_spr_chest.kick(Vector3(0.0, -d.x * f * 0.05, d.x * f * 0.07))
		if _step_t[0] < 0.0:
			_foot_pos[0] += _flat(info.dir) * 0.06 * power
		var hit_thigh := Seg.THIGH_L
		var best := 99.0
		for s in [Seg.THIGH_L, Seg.THIGH_R]:
			var dd := pt.distance_to(segs[s].global_position.lerp(segs[s + 1].global_position, 0.6))
			if dd < best:
				best = dd
				hit_thigh = s
		_mark(hit_thigh, pt, dmg * 0.09)
	else:
		health -= dmg * 0.7
		stamina = maxf(stamina - f * 1.4, 0.0)
		_stun += dmg * 0.35
		_spr_chest.kick(Vector3(-f * 0.32, -d.x * f * 0.2, -d.x * f * 0.15))
		_spr_head.kick(Vector3(-f * 0.25, 0.0, 0.0))
		_spr_pelvis.kick(Vector3(d.x * 0.5, -0.4, d.z) * f * 0.035)
		_mark(Seg.CHEST, pt, dmg * 0.06)
	_push += _flat(info.dir) * (0.1 + 0.05 * f)  # the head snaps; the feet barely move
	if punch != Punch.NONE and (f >= 9.0 or info.counter):
		punch = Punch.NONE  # big shots interrupt
		_is_kick = false
	_hurt_t = maxf(_hurt_t, 0.08 + 0.012 * f)
	if health <= 0.0:
		health = 0.0
		knock_out(info)
		return
	if _stun > ROCK_STUN and _rocked_t <= 0.0:
		_rocked_t = 2.6
		rocked.emit(self)


# ---------------------------------------------------------------------------- damage marks

## Surface ellipsoids (centre, radii) in each region's segment space, for placing marks.
const REGION_SURF := {
	Seg.HEAD: [Vector3(0, 0.17, -0.01), Vector3(0.098, 0.117, 0.106)],
	Seg.CHEST: [Vector3(0, 0.08, 0.0), Vector3(0.17, 0.24, 0.11)],
	Seg.THIGH_L: [Vector3(0, -0.36, 0), Vector3(0.085, 0.09, 0.085)],
	Seg.THIGH_R: [Vector3(0, -0.36, 0), Vector3(0.085, 0.09, 0.085)],
}


## Bruises where hits land: nearby hits deepen one mark, new spots start their own.
func _mark(region: int, world_pt: Vector3, amount: float) -> Vector3:
	var surf: Array = REGION_SURF[region]
	var local := segs[region].global_transform.affine_inverse() * world_pt
	var dirv := (local - (surf[0] as Vector3)) / (surf[1] as Vector3)
	if dirv.length_squared() < 1e-6:
		dirv = Vector3.FORWARD
	var pos: Vector3 = (surf[0] as Vector3) + dirv.normalized() * (surf[1] as Vector3)
	if region == Seg.THIGH_L or region == Seg.THIGH_R:
		pos.y = minf(pos.y, -0.33)  # outer thigh, just below the shorts
	var list: Array = marks[region]
	for i in list.size():
		var m: Vector4 = list[i]
		if Vector3(m.x, m.y, m.z).distance_to(pos) < 0.045:
			m.w = minf(m.w + amount, 1.0)
			list[i] = m
			_marks_dirty = true
			return Vector3(m.x, m.y, m.z)
	if list.size() >= 8:
		list.pop_front()
	list.append(Vector4(pos.x, pos.y, pos.z, minf(amount, 1.0)))
	_marks_dirty = true
	return pos


## Heavy shots on swollen skin split it: eyebrows and cheekbones cut and bleed.
func _maybe_cut(world_pt: Vector3, dmg: float, counter: bool) -> void:
	var local := segs[Seg.HEAD].global_transform.affine_inverse() * world_pt
	for i in cuts.size():
		var c: Vector4 = cuts[i]
		if Vector3(c.x, c.y, c.z).distance_to(local) < 0.07:
			c.w = minf(c.w + 0.25, 1.0)  # an open cut reopens and bleeds harder
			cuts[i] = c
			_marks_dirty = true
			return
	if cuts.size() >= 3 or dmg < 5.5:
		return
	var swelling := 0.0
	for m in marks[Seg.HEAD]:
		if Vector3(m.x, m.y, m.z).distance_to(local) < 0.08:
			swelling = maxf(swelling, m.w)
	if swelling > 0.4 and _rng.randf() < 0.35 + swelling * 0.4 + (0.2 if counter else 0.0):
		var pos := _mark(Seg.HEAD, world_pt, 0.0)
		cuts.append(Vector4(pos.x, pos.y, pos.z, 0.25))
		_marks_dirty = true


func is_bleeding() -> bool:
	return not cuts.is_empty()


## Pushes marks and segment frames to the skin shaders; cuts keep bleeding over time.
## Called every rendered frame (also while ragdolled, the head keeps moving).
func update_skin(dt: float) -> void:
	if state == State.ACTIVE and not locked:
		_fight_time += dt
	for i in cuts.size():
		var c: Vector4 = cuts[i]
		if c.w < 1.0:
			c.w = minf(c.w + dt * 0.06, 1.0)
			cuts[i] = c
			_marks_dirty = true
	var sweat := 0.25 + 0.5 * clampf(_fight_time / 70.0, 0.0, 1.0)
	for region in skin_mats:
		var mat: ShaderMaterial = skin_mats[region]
		if region >= 0:
			mat.set_shader_parameter("seg_inv", Projection(segs[region].global_transform.affine_inverse()))
		mat.set_shader_parameter("sweat", sweat)
	if not _marks_dirty:
		return
	_marks_dirty = false
	for region in marks:
		var arr := PackedVector4Array()
		arr.resize(8)
		var list: Array = marks[region]
		for i in list.size():
			arr[i] = list[i]
		(skin_mats[region] as ShaderMaterial).set_shader_parameter("marks", arr)
	var carr := PackedVector4Array()
	carr.resize(4)
	for i in cuts.size():
		carr[i] = cuts[i]
	(skin_mats[Seg.HEAD] as ShaderMaterial).set_shader_parameter("cuts", carr)


func knock_out(info: Dictionary) -> void:
	if state == State.KO:
		return
	state = State.KO
	punch = Punch.NONE
	_is_kick = false
	if not ragdoll.is_empty():  # already on the canvas from a slam
		knocked_out.emit(self, info)
		return
	ragdoll = BoxerBody.make_ragdoll(self, segs, _prev_global, _last_dt)
	var dir: Vector3 = info.get("dir", -global_basis.z)
	var zone: String = info.get("zone", "head")
	var hit_seg := Seg.HEAD if zone == "head" else (Seg.THIGH_L if zone == "leg" else Seg.CHEST)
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
	if grip == Grip.HELD and opponent:  # pinned at arm's length in front of the holder
		_vel = Vector3.ZERO
		var from := opponent.global_position
		global_position = from + _flat(global_position - from) * CLINCH_D
		var f := _to_foe()
		rotation.y = lerp_angle(rotation.y, atan2(-f.x, -f.z), RigMath.damp(12.0, dt))
		return
	var free := not locked and state == State.ACTIVE and grip == Grip.NONE
	var mv := move_input.limit_length(1.0) if free else Vector2.ZERO
	var mul := speed_mult * (1.0 - 0.45 * _block_amt) * (1.0 - 0.5 * _rocked_amt) \
			* (1.0 - 0.4 * clampf(leg_damage / 100.0, 0.0, 1.0))
	if punch != Punch.NONE:
		mul *= 0.2 if _is_kick else 0.45  # standing on one leg, no footwork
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
		if _is_kick:  # the kicking foot lands back on its stance spot
			_is_kick = false
			_foot_pos[1] = global_transform * FOOT_HOME[1]
			_foot_pos[1].y = 0.0
			_foot_yaw[1] = rotation.y + FOOT_YAW[1]
			_step_t[1] = -1.0


func _start_punch(p: int, to_body: bool) -> void:
	punch = p
	_pd = PUNCHES[p]
	_is_kick = bool(_pd.get("kick", false))
	if _is_kick and _step_t[1] >= 0.0:  # finish a step in progress: kick from the ground
		_step_t[1] = -1.0
		_foot_pos[1].y = 0.0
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
	var right := global_basis.x
	if punch == Punch.LEG_KICK:  # outside of the lead thigh, above the knee
		var th := opponent.segs[Seg.THIGH_L]
		return th.global_transform * Vector3(0, -0.28, 0) + right * 0.05
	if _is_kick:  # roundhouse lands on the side: ribs, or the side of the head
		var tgt := opponent.body_target() if _p_body else opponent.head_center()
		return tgt + right * (0.1 if _p_body else 0.05)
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
	var kicking := is_kicking()
	if punch != Punch.NONE:
		var w := maxf(_body_curve(p), 0.0)
		if kicking:
			pivot[0] = 1.1 * w  # support foot turns out on its ball, heel toward the target
		elif not _pd.lead:
			pivot[1] = 0.45 * w  # rear foot turns on the ball
			heel_extra[1] = 0.35 * w
		elif punch == Punch.HOOK:
			pivot[0] = -0.5 * w
			heel_extra[0] = 0.35 * w
	var vel_local := global_basis.inverse() * _vel
	for side in 2:
		if kicking and side == 1:
			continue  # the kicking leg is posed by the kick path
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
	if kicking:
		return  # no stepping while standing on one leg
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
	var limp := clampf(leg_damage / 100.0, 0.0, 1.0)
	var kicking := is_kicking()
	var hk := 0.0  # kick height: 0 leg kick .. 1 head kick
	var kw := 0.0  # how far the hips have turned over into the kick
	if kicking:
		hk = clampf((to_local(_p_target).y - 0.55) / 1.05, 0.0, 1.0)
		kw = maxf(pc, 0.0)

	var twist: float = (_pd.twist * pc) if punch != Punch.NONE else 0.0
	var hip_twist: float = (_pd.hip * pc_hip) if punch != Punch.NONE else 0.0
	var lean: float = (_pd.lean * maxf(pc, 0.0)) if punch != Punch.NONE else 0.0
	var dip := 0.0
	var shift := 0.0
	if punch != Punch.NONE:
		dip = _pd.dip * sin(clampf(p / _pd.b, 0.0, 1.0) * PI * 0.9) * (1.6 if punch == Punch.UPPERCUT else 1.0)
		shift = _pd.shift * maxf(pc, 0.0)
	# Clinch: the holder leans in, the held fighter's posture is broken forward; a choke
	# folds both over, a slam lifts the victim while the holder sits and leans back.
	var cl := _clinch
	var chk := _choke_amt
	var holder := _role == Grip.HOLDING
	var slam_w := 0.0
	var throw_w := 0.0
	if grip == Grip.HOLDING and grip_move == Move.SLAM:
		slam_w = clampf(grip_t / SLAM_LIFT, 0.0, 1.0)
	elif grip == Grip.HOLDING and grip_move == Move.THROW:
		throw_w = clampf(grip_t / THROW_WIND, 0.0, 1.0)
	lean += (0.1 if holder else 0.3) * cl + (0.35 if holder else 0.8) * chk - 0.4 * slam_w
	dip += 0.14 * slam_w + (0.04 if holder else 0.2) * chk
	twist += 0.9 * throw_w
	hip_twist += 0.6 * throw_w
	var stance := STANCE_YAW * (1.0 - 0.6 * win)
	var bounce := sin(t * TAU * 1.7) * 0.011 * (1.0 - 0.7 * absf(pc)) * (1.0 - 0.6 * rk) * (1.0 - blk * 0.5)
	if win > 0.0:
		bounce += absf(sin(t * TAU * 1.2)) * 0.05 * win
	var breath := sin(t * TAU * (0.3 + 0.5 * tired)) * (0.012 + 0.03 * tired)
	var wobble := Vector3(sin(t * 2.3) * 0.06, 0.0, sin(t * 1.7 + 1.0) * 0.04) * rk
	# Kicks lift the kicking hip and lean the torso away over the support leg.
	var roll := -_slip_dir * 0.4 * slip + sin(t * 2.9) * 0.08 * rk + (0.2 + 0.3 * hk) * kw
	var stepping := 0.0
	for side in 2:
		if _step_t[side] >= 0.0:
			stepping = maxf(stepping, sin(_step_t[side] * PI))

	# Pelvis.
	var ppos := Vector3(_slip_dir * 0.1 * slip, 0.0, 0.0) + wobble + _spr_pelvis.x
	if kicking:
		ppos += Vector3(-0.09, 0.0, -0.04) * kw  # weight over the support foot
	else:
		ppos += Vector3(-0.03, 0.0, -0.07) * shift
	var rear_step := sin(_step_t[1] * PI) if _step_t[1] >= 0.0 else 0.0
	ppos.y = STAND_H + 0.03 * win + bounce - dip - 0.07 * slip - 0.025 * blk - 0.05 * rk - 0.012 * stepping \
			+ 0.04 * hk * kw - 0.045 * limp * rear_step  # up on the toes to kick; sags onto a hurt leg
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
			elif side == 0 and (punch == Punch.HOOK or kicking):
				heel += (0.5 if kicking else 0.3) * w
		if _step_t[side] >= 0.0:
			heel += 0.25 * sin(_step_t[side] * PI)
		var fb := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -heel)
		var ankle := ball + fb * Vector3(0, ANKLE_H, BALL_FWD)
		ankles.append(ankle)
		foot_b.append(fb)
		if kicking and side == 1:
			continue  # the kicking leg doesn't hold the pelvis up
		var hip_off := pelvis_b * Vector3(0.095 * (-1.0 if side == 0 else 1.0), -0.06, 0.0)
		var hip_xz := Vector2(ppos.x + hip_off.x - ankle.x, ppos.z + hip_off.z - ankle.z)
		var reach_len := (THIGH + SHIN) * 0.985
		var hy := ankle.y + sqrt(maxf(reach_len * reach_len - hip_xz.length_squared(), 0.01))
		max_y = minf(max_y, hy - hip_off.y)
	if _lift > 0.0:  # off the ground: legs hang instead of holding the pelvis up
		ppos.y += 0.42 * _lift
	else:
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
			* Basis(Vector3.RIGHT, -0.1 + 0.25 * win - 0.08 * blk + sin(t * 2.1) * 0.1 * rk - (0.1 if holder else 0.45) * chk) \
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
		if kicking:
			if side == 1:  # rear arm swings down and back as a counterweight
				g = g.lerp(Vector3(0.3, -0.5, 0.2), kw * (0.45 + 0.5 * hk))
			else:  # lead glove covers the chin
				g = g.lerp(Vector3(-0.03, 0.07, -0.15), kw)
		var pole: Vector3 = (GUARD_POLE[side] as Vector3).lerp(BLOCK_POLE[side], blk)
		var thumb: Vector3 = GUARD_THUMB[side]
		var target := neck + guard_b * g
		if cl > 0.0:
			target = target.lerp(_grip_hand(side, sx), cl)
		if win > 0.0:
			target.y += sin(t * TAU * 1.2 + side) * 0.03 * win
		var punching_hand := punch != Punch.NONE and not _is_kick and (side == 0) == bool(_pd.lead)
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
		var fb: Basis = foot_b[side]
		var kenv := 0.0
		if kicking and side == 1:
			kenv = _punch_env(p)
			var home_b := Basis(Vector3.UP, FOOT_YAW[1]) * Basis(Vector3.RIGHT, -HEEL[1])
			var home: Vector3 = (FOOT_HOME[1] as Vector3) + home_b * Vector3(0, ANKLE_H, BALL_FWD)
			ankle = _kick_ankle(hip, ankle, home, hk)
			# Over the turned hip the knee points across and up, toward the target.
			var kpole := (pelvis_b * Vector3(-0.5, 0.3 + 0.5 * hk, -1.0)).normalized()
			pole = pole.normalized().lerp(kpole, kenv)
			if p >= _pd.c:
				fb = home_b  # recovery heads back to the stance foot
		var ank := RigMath.reach(hip, ankle, THIGH + SHIN)
		var knee := RigMath.two_bone_ik(hip, ank, THIGH, SHIN, pole)
		if kenv > 0.0:  # toes pointed down the shin, instep facing the target
			var pointed := Basis.looking_at((ank - knee).normalized(), pole)
			fb = fb.orthonormalized().slerp(pointed, kenv)
		_xf[Seg.THIGH_L + side * 3] = Transform3D(RigMath.basis_from_y(hip - knee, -pole), hip)
		_xf[Seg.SHIN_L + side * 3] = Transform3D(RigMath.basis_from_y(knee - ank, -pole), knee)
		_xf[Seg.FOOT_L + side * 3] = Transform3D(fb, ank)


## Roundhouse path for the kicking ankle (rig space): chamber the knee, whip the shin
## round from the outside through the target, then fold back down to the stance spot.
func _kick_ankle(hip: Vector3, start: Vector3, home: Vector3, hk: float) -> Vector3:
	var p := punch_progress()
	var tgt := to_local(_p_target)
	var through := hip + (tgt - hip).normalized() * (THIGH + SHIN)
	var chamber := hip + Vector3(0.28, -0.44 + 0.34 * hk, 0.04)
	var swing := (chamber + through) * 0.5 + Vector3(0.4, 0.05 + 0.1 * hk, 0.1)
	var miss_end := through + Vector3(-0.32, -0.05, 0.16)  # a missed kick keeps turning
	if p < _pd.a:
		var e := RigMath.ease_in_out(p / _pd.a)
		return RigMath.bezier2(start, start.lerp(chamber, 0.5) + Vector3(0.05, 0.12, 0.08), chamber, e)
	if p < _pd.b:
		return RigMath.bezier2(chamber, swing, through, RigMath.ease_strike((p - _pd.a) / (_pd.b - _pd.a)))
	var end := _contact_local if _contact else through
	if p < _pd.c:
		return end if _contact else through.lerp(miss_end, RigMath.ease_out((p - _pd.b) / (_pd.c - _pd.b)))
	var from := end if _contact else miss_end
	var back := hip + Vector3(0.24, -0.5 + 0.2 * hk, 0.16)
	return RigMath.bezier2(from, back, home, RigMath.ease_in_out((p - _pd.c) / (1.0 - _pd.c)))


static func _seg_dist(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-8), 0.0, 1.0)
	return p.distance_to(a + ab * t)
