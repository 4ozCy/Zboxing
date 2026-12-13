extends Node
## Runtime harness inside the real game process (the godot-interactive fallback when no
## godot_runtime_* tools exist). Started from user args:
##   --selftest      headless assertions over animation, strikes, kicks, damage marks,
##                   grappling, defence, footwork, AI, the knockout ragdoll and its replay; exits 0 on
##                   pass, 1 on any failure.
##   --shots=<dir>   scripted fight that saves deterministic screenshots into <dir>.
## Run with --fixed-fps 60 so every frame is exactly one physics tick.

const S := Boxer.Seg

var main: Node3D
var _fails: Array[String] = []
var _passes := 0
var _landed: Array[Dictionary] = []
var _shot_dir := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="):
			_shot_dir = a.trim_prefix("--shots=")
	main.player.punch_landed.connect(_record)
	main.cpu.punch_landed.connect(_record)
	if _shot_dir != "":
		_run_shots.call_deferred()
	else:
		_run_selftest.call_deferred()


func _record(_a: Boxer, _v: Boxer, info: Dictionary) -> void:
	_landed.append(info)


## A script error kills the test coroutine silently; never leave the process hanging.
var _watchdog := 0
func _physics_process(_dt: float) -> void:
	_watchdog += 1
	if _watchdog > 20000:
		print("HARNESS TIMEOUT (a test coroutine stopped; see the script error above)")
		get_tree().quit(2)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _check(name: String, ok: bool, detail := "") -> void:
	if ok:
		_passes += 1
		print("PASS  ", name, ("  (" + detail + ")") if detail != "" else "")
	else:
		_fails.append(name + ": " + detail)
		print("FAIL  ", name, "  ", detail)


func _fight_setup(gap: float) -> void:
	main.brain.enabled = false
	main.manual = true
	main.begin_fight()
	main.time_effects = false
	main.place(Vector3(0, 0, gap * 0.5), Vector3(0, 0, -gap * 0.5))
	_landed.clear()


# ---------------------------------------------------------------------------- selftest

func _run_selftest() -> void:
	await _frames(2)
	var p: Boxer = main.player
	var c: Boxer = main.cpu
	_check("arena has a current camera", get_viewport().get_camera_3d() == main.cam)

	# Idle stance and rig integrity.
	_fight_setup(1.0)
	await _frames(90)
	var integrity := _rig_errors(p)
	_check("rig: limb lengths preserved (IK)", integrity.limb < 0.004, "max err %.4f m" % integrity.limb)
	_check("rig: knees bend forward, never backward", integrity.knee_ok, integrity.knee_detail)
	_check("rig: elbows never hyperextend backward", integrity.elbow_ok, integrity.elbow_detail)
	var ph := p.pelvis_world().y
	_check("stance: pelvis height in a crouched stance", ph > 0.84 and ph < 0.97, "%.3f m" % ph)
	var gl := p.to_local(p.glove_center(0))
	var gr := p.to_local(p.glove_center(1))
	_check("stance: gloves up at the chin and in front", gl.y > 1.35 and gr.y > 1.35 and gl.z < -0.2 and gr.z < -0.1,
			"L %s R %s" % [gl, gr])
	var head_fwd := -p.segs[S.HEAD].global_basis.z
	var to_c := (c.head_center() - p.head_center()).normalized()
	_check("stance: head looks at the opponent", head_fwd.dot(to_c) > 0.85, "dot %.2f" % head_fwd.dot(to_c))
	_check("stance: bladed orthodox torso", p.segs[S.CHEST].rotation.y < -0.3, "chest yaw %.2f" % p.segs[S.CHEST].rotation.y)

	# Footwork: planted feet never slide and steps happen.
	_fight_setup(1.6)
	var steps := 0
	var max_slide := 0.0
	var was_planted := [true, true]
	var plan := [Vector2(0, 1), Vector2(1, 0), Vector2(0, -1), Vector2(-1, 0.3)]
	for leg in plan:
		p.move_input = leg
		for f in 40:
			await _frames(1)
			for side in 2:
				var planted: bool = p._step_t[side] < 0.0
				if planted:
					var ball := p.segs[S.FOOT_L + side * 3].global_transform * Vector3(0, -Boxer.ANKLE_H, -Boxer.BALL_FWD)
					max_slide = maxf(max_slide, Vector2(ball.x, ball.z).distance_to(Vector2(p._foot_pos[side].x, p._foot_pos[side].z)))
				elif was_planted[side]:
					steps += 1
				was_planted[side] = planted
	p.move_input = Vector2.ZERO
	_check("footwork: feet step while moving", steps >= 6, "%d steps" % steps)
	_check("footwork: planted feet do not slide", max_slide < 0.012, "max %.4f m" % max_slide)
	var integ2 := _rig_errors(p)
	_check("footwork: legs stay valid while moving", integ2.knee_ok and integ2.limb < 0.004, integ2.knee_detail)

	# Each punch connects at its range.
	for t in [[Boxer.Punch.JAB, 0.95, false, "head"], [Boxer.Punch.CROSS, 0.95, false, "head"],
			[Boxer.Punch.HOOK, 0.74, false, "head"], [Boxer.Punch.UPPERCUT, 0.72, false, "head"],
			[Boxer.Punch.JAB, 0.9, true, "body"], [Boxer.Punch.HOOK, 0.72, true, "body"]]:
		_fight_setup(t[1])
		await _frames(20)
		p.queue_punch(t[0], t[2])
		await _frames(45)
		var nm: String = Boxer.PUNCHES[t[0]].name + (" to body" if t[2] else "")
		var hit := _landed.filter(func(i: Dictionary) -> bool: return i.attacker == p)
		var ok: bool = hit.size() == 1 and hit[0].zone == t[3]
		_check("punch lands: " + nm, ok, ("zone %s dmg %.1f cpu hp %.1f" % [hit[0].zone, hit[0].damage, c.health]) if hit.size() > 0 else "no contact")

	# Kicks connect at kicking range, on the zone they aim for.
	for t in [[Boxer.Punch.LEG_KICK, 1.0, false, "leg"], [Boxer.Punch.HIGH_KICK, 1.0, false, "head"],
			[Boxer.Punch.HIGH_KICK, 1.0, true, "body"]]:
		_fight_setup(t[1])
		await _frames(20)
		p.queue_punch(t[0], t[2])
		var kick_ok := true
		for f in 60:
			await _frames(1)
			kick_ok = kick_ok and _rig_errors(p).limb < 0.004
		var hit := _landed.filter(func(i: Dictionary) -> bool: return i.attacker == p)
		var ok: bool = hit.size() == 1 and hit[0].zone == t[3] and hit[0].kick
		_check("kick lands: %s%s" % [Boxer.PUNCHES[t[0]].name, " to body" if t[2] else ""], ok,
				("zone %s dmg %.1f" % [hit[0].zone, hit[0].damage]) if hit.size() > 0 else "no contact")
		_check("kick: leg IK stays valid through the kick (%s)" % Boxer.PUNCHES[t[0]].name, kick_ok)
		_check("kick: fighter is back on both feet after it", not p.is_kicking() and p._foot_pos[1].y < 0.02,
				"foot y %.3f" % p._foot_pos[1].y)
	# Leg kicks add up: a damaged lead leg slows the fighter down.
	var travel := []
	for dmg in [0.0, 100.0]:
		_fight_setup(1.2)
		await _frames(10)
		c.leg_damage = dmg
		var start := c.position
		c.move_input = Vector2(0, -1)
		await _frames(50)
		c.move_input = Vector2.ZERO
		travel.append(c.position.distance_to(start))
	_check("kick: leg damage makes the fighter limp (slower)", travel[1] < travel[0] * 0.75,
			"%.2f m fresh vs %.2f m hurt" % [travel[0], travel[1]])

	# Damage shows: bruises swell where shots land, swollen brows cut and bleed.
	_fight_setup(0.95)
	await _frames(20)
	p.queue_punch(Boxer.Punch.CROSS)
	await _frames(45)
	var hm: Array = c.marks[S.HEAD]
	var uploaded: PackedVector4Array = c.skin_mats[S.HEAD].get_shader_parameter("marks")
	_check("bruise: a head shot leaves a mark on the face", hm.size() >= 1 and uploaded.size() == 8 and uploaded[0].w > 0.0,
			"%d marks" % hm.size())
	var brow := c.head_center() + (p.head_center() - c.head_center()).normalized() * 0.1 + Vector3.UP * 0.04
	c._mark(S.HEAD, brow, 0.8)
	for i in 12:
		if c.is_bleeding():
			break
		c._maybe_cut(brow, 9.0, true)
	var bleed0: float = c.cuts[0].w if c.is_bleeding() else 0.0
	await _frames(90)
	_check("cut: a swollen brow splits under heavy shots", c.is_bleeding())
	_check("cut: an open cut keeps bleeding", c.is_bleeding() and c.cuts[0].w > bleed0, "bleed %.2f -> %.2f" % [bleed0, c.cuts[0].w if c.is_bleeding() else 0.0])
	var decals0 := main.find_children("*", "Decal", false, false).size()
	p.queue_punch(Boxer.Punch.CROSS)
	await _frames(45)
	_check("blood: a shot on a cut spatters the canvas", main.find_children("*", "Decal", false, false).size() > decals0)

	# Range: a jab from too far whiffs and costs recovery time.
	_fight_setup(1.75)
	await _frames(20)
	p.queue_punch(Boxer.Punch.JAB)
	await _frames(8)
	var dur_before := p.punch_dur
	await _frames(30)
	_check("range: jab from 1.75 m misses", _landed.is_empty() and c.health == 100.0)
	_check("range: a whiff overextends (longer recovery)", p._whiffed or p.punch_dur > dur_before)

	# Defence.
	_fight_setup(0.95)
	c.block_input = true
	await _frames(20)
	p.queue_punch(Boxer.Punch.CROSS)
	await _frames(45)
	var blk := _landed.filter(func(i: Dictionary) -> bool: return i.attacker == p)
	_check("block: cross into a high guard is blocked", blk.size() == 1 and blk[0].zone == "guard" and c.health > 98.0,
			("zone %s hp %.1f" % [blk[0].zone, c.health]) if blk.size() > 0 else "no contact")
	_fight_setup(0.95)
	c.block_input = true
	await _frames(20)
	p.queue_punch(Boxer.Punch.HOOK, true)
	var trace := ""
	for f in 45:
		await _frames(1)
		if p.is_punching() and _landed.is_empty():
			var fist := c.to_local(p.glove_center(0))
			trace += " f%d fist%s rFA%s rGl%s" % [f, _v(fist), _v(c.to_local(c.segs[Boxer.Seg.FARM_R].global_position)), _v(c.to_local(c.glove_center(1)))]
	if OS.get_environment("ZB_TRACE") != "":
		print(trace)
	var bh := _landed.filter(func(i: Dictionary) -> bool: return i.attacker == p)
	_check("block: body hook gets under a high guard", bh.size() == 1 and bh[0].zone == "body",
			("zone %s" % bh[0].zone) if bh.size() > 0 else "no contact")
	for dir in [-1.0, 1.0]:
		_fight_setup(0.95)
		await _frames(20)
		p.queue_punch(Boxer.Punch.JAB)
		await _frames(1)
		c.request_slip(dir)
		await _frames(40)
		var heads := _landed.filter(func(i: Dictionary) -> bool: return i.zone == "head")
		_check("slip %s: jab misses the head" % ("left" if dir < 0 else "right"), heads.is_empty())

	# Combos, counters, stamina, rocked.
	_fight_setup(0.95)
	await _frames(20)
	var combo_t := 0
	p.move_input = Vector2(0, 0.5)  # step in behind the combo, as a player would
	for pn in [Boxer.Punch.JAB, Boxer.Punch.CROSS, Boxer.Punch.JAB]:
		p.queue_punch(pn)
		var waited := 0
		while p._queued != Boxer.Punch.NONE and waited < 60:
			await _frames(1)
			waited += 1
		combo_t += waited
	p.move_input = Vector2.ZERO
	await _frames(40)
	var combo_hits := _landed.filter(func(i: Dictionary) -> bool: return i.attacker == p).size()
	_check("combo: jab-cross-jab chains", combo_hits == 3, "%d hits" % combo_hits)
	_fight_setup(0.95)
	await _frames(20)
	c.queue_punch(Boxer.Punch.HOOK)
	await _frames(2)
	p.queue_punch(Boxer.Punch.JAB)
	await _frames(40)
	var ctr := _landed.filter(func(i: Dictionary) -> bool: return i.attacker == p and i.counter)
	_check("counter: jab into a loading hook counts double", ctr.size() == 1)
	_fight_setup(0.95)
	await _frames(10)
	for i in 10:
		p.queue_punch(Boxer.Punch.CROSS)
		await _frames(26)
	var tired := p.stamina
	_check("stamina: punching drains it", tired < 55.0, "%.1f" % tired)
	await _frames(240)
	_check("stamina: rest recovers it", p.stamina > tired + 20.0, "%.1f" % p.stamina)
	_fight_setup(0.74)
	await _frames(10)
	var got_rocked := false
	for pn in [Boxer.Punch.HOOK, Boxer.Punch.UPPERCUT, Boxer.Punch.HOOK]:
		c.position = p.position + (c.position - p.position).normalized() * 0.74  # follow up
		p.queue_punch(pn)
		await _frames(34)
		got_rocked = got_rocked or c.is_rocked()
	_check("rocked: heavy combo staggers the opponent", got_rocked, "stun hp %.1f" % c.health)

	# Grappling: grab in range, slam (down, hurt, back up), throw, choke.
	_fight_setup(1.6)
	await _frames(10)
	_check("grab: out of range grabs nothing", not p.try_grab() and c.grip == Boxer.Grip.NONE)
	_fight_setup(0.8)
	await _frames(10)
	_check("grab: in range clinches the opponent", p.try_grab() and c.grip == Boxer.Grip.HELD)
	await _frames(20)
	_check("grab: held fighter is pinned close", absf(p.distance_to_opponent() - Boxer.CLINCH_D) < 0.03,
			"%.2f m" % p.distance_to_opponent())
	var tie := p.glove_center(0).distance_to(c.head_center())
	_check("grab: hands lock behind the opponent's neck", tie < 0.2, "%.2f m" % tie)
	_check("grab: held fighter cannot punch", not c.can_punch())
	var hp0 := c.health
	var lifted := 0.0
	p.grapple_move(Boxer.Move.SLAM)
	for f in 22:
		await _frames(1)
		lifted = maxf(lifted, c.pelvis_world().y)
	_check("slam: lifts the opponent off the canvas", lifted > 1.15, "pelvis %.2f m" % lifted)
	await _frames(10)
	_check("slam: opponent goes down as a ragdoll", c.state == Boxer.State.DOWN and c.ragdoll.size() == 16)
	await _frames(60)
	_check("slam: landing hurts", c.health < hp0 - 10.0, "hp %.1f -> %.1f" % [hp0, c.health])
	var up_f := 0
	while c.state != Boxer.State.ACTIVE and up_f < 400:
		await _frames(1)
		up_f += 1
	await _frames(70)
	_check("slam: opponent gets back up", c.state == Boxer.State.ACTIVE and c.ragdoll.is_empty()
			and c.segs[S.PELVIS].get_parent() == c.rig and c.get_node_or_null("Ragdoll") == null, "%d frames" % up_f)
	var ue := _rig_errors(c)
	_check("slam: standing rig is clean after getting up", ue.limb < 0.004 and ue.knee_ok and c.head_center().y > 1.4,
			"limb %.4f head %.2f" % [ue.limb, c.head_center().y])
	_fight_setup(0.8)
	await _frames(10)
	p.try_grab()
	await _frames(10)
	var from := c.pelvis_world()
	p.grapple_move(Boxer.Move.THROW)
	await _frames(100)
	var flew := Vector2(c.pelvis_world().x - from.x, c.pelvis_world().z - from.z).length()
	_check("throw: opponent is thrown away", c.state == Boxer.State.DOWN and flew > 0.8, "%.2f m" % flew)
	_fight_setup(0.8)
	await _frames(10)
	p.try_grab()
	p.grapple_move(Boxer.Move.CHOKE)
	var cf := 0
	while c.grip != Boxer.Grip.NONE and c.state == Boxer.State.ACTIVE and cf < 600:
		await _frames(1)
		cf += 1
	_check("choke: a fresh opponent fights out of it", c.state == Boxer.State.ACTIVE and c.grip == Boxer.Grip.NONE,
			"choke %.2f after %d frames" % [c.choke, cf])
	_fight_setup(0.8)
	await _frames(10)
	c.health = 35.0
	p.try_grab()
	p.grapple_move(Boxer.Move.CHOKE)
	for f in 400:
		await _frames(1)
		if c.state == Boxer.State.KO:
			break
	_check("choke: a hurt opponent is choked out", c.state == Boxer.State.KO and p.state == Boxer.State.WIN
			and main._ko_kind == "choke")

	# Cage: the octagon fence holds on every face, including the diagonals.
	_fight_setup(1.0)
	p.move_input = Vector2(1, -1)
	await _frames(300)
	var reach := -99.0
	for k in 8:
		reach = maxf(reach, p.position.dot(Arena.face_normal(k)))
	_check("cage: fighters stay inside the octagon", reach <= Arena.FIGHT_LIMIT + 0.01 and reach > Arena.FIGHT_LIMIT - 0.05,
			"%s, %.2f from centre per face" % [p.position, reach])
	p.move_input = Vector2.ZERO

	# AI vs AI for 40 s of game time.
	_fight_setup(1.4)
	main.brain.enabled = true
	main.player_brain = AIBrain.new(p, 99)
	var nan := false
	var worst_knee := true
	var thrown0: Array = main.stats.thrown.duplicate()
	var frames_run := 0
	for f in 2400:
		await _frames(1)
		frames_run = f
		if f % 30 == 0:
			for bx in [p, c]:
				var e := _rig_errors(bx)
				worst_knee = worst_knee and e.knee_ok
				nan = nan or not bx.position.is_finite()
		if p.state == Boxer.State.KO or c.state == Boxer.State.KO:
			break
	var by_p := _landed.filter(func(i: Dictionary) -> bool: return i.attacker == p and not i.blocked).size()
	var by_c := _landed.filter(func(i: Dictionary) -> bool: return i.attacker == c and not i.blocked).size()
	var blocks := _landed.filter(func(i: Dictionary) -> bool: return i.blocked).size()
	_check("ai: both fighters land punches", by_p >= 3 and by_c >= 3,
			"landed p %d c %d, thrown p %d c %d, blocked %d, hp %.0f/%.0f after %.1f s" % [by_p, by_c,
			main.stats.thrown[0] - thrown0[0], main.stats.thrown[1] - thrown0[1], blocks, p.health, c.health, frames_run / 60.0])
	_check("ai: defends sometimes", blocks >= 1, "%d blocked" % blocks)
	var kicks := _landed.filter(func(i: Dictionary) -> bool: return i.get("kick", false)).size()
	_check("ai: mixes kicks into its combos", kicks >= 1, "%d kicks connected" % kicks)
	_check("ai: no NaN and legs stay valid over a long fight", not nan and worst_knee)
	main.player_brain = null
	main.brain.enabled = false

	# Knockout ragdoll.
	_fight_setup(0.95)
	await _frames(20)
	c.health = 3.0
	p.queue_punch(Boxer.Punch.CROSS)
	for i in 60:
		await _frames(1)
		if c.state == Boxer.State.KO:
			break
	_check("ko: fatal punch knocks out", c.state == Boxer.State.KO)
	_check("ko: ragdoll has 16 bodies", c.ragdoll.size() == 16)
	_check("ko: winner celebrates", p.state == Boxer.State.WIN)
	if c.ragdoll.size() == 16:
		var peak_err := 0.0
		var knee_bad := 0.0
		var cam_clear := 99.0
		var blocked := 0
		for f in 300:
			await _frames(1)
			# KO camera: keeps its distance, and once it has swung round the winner never blocks the view.
			var cam_p: Vector3 = main.cam.global_position
			var down := c.ragdoll[S.CHEST].global_position
			cam_clear = minf(cam_clear, minf(cam_p.distance_to(p.head_center()), cam_p.distance_to(down)))
			if f >= 90:
				var seg := down - cam_p
				var tt := clampf((p.chest_center() - cam_p).dot(seg) / seg.length_squared(), 0.0, 1.0)
				if tt > 0.05 and tt < 0.95 and (cam_p + seg * tt).distance_to(p.chest_center()) < 0.25:
					blocked += 1
			var je := _joint_error(c)
			if OS.get_environment("ZB_TRACE") != "" and (f < 12 or je > 0.04):
				print("ragdoll f%d gap %.3f %s" % [f, je, _worst_joint])
			peak_err = maxf(peak_err, je)
			knee_bad = maxf(knee_bad, _ragdoll_knee_forward(c))
		var head_y := c.ragdoll[S.HEAD].global_position.y
		var speed := 0.0
		var finite := true
		var lowest := 99.0
		for rb in c.ragdoll:
			speed = maxf(speed, rb.linear_velocity.length())
			finite = finite and rb.global_position.is_finite()
			lowest = minf(lowest, rb.global_position.y)
		_check("ko: body falls to the canvas", head_y < 0.55, "head y %.2f" % head_y)
		_check("ko: ragdoll settles", speed < 0.35, "max speed %.2f" % speed)
		_check("ko: no NaN, nothing sinks through the floor", finite and lowest > -0.2, "lowest %.2f" % lowest)
		_check("ko: joints hold together", peak_err < 0.045, "peak gap %.3f m" % peak_err)
		_check("ko: knees never bend forward", knee_bad < 0.35, "worst %.2f rad" % knee_bad)
		_check("ko: camera keeps clear of both fighters", cam_clear > 1.2, "closest %.2f m" % cam_clear)
		_check("ko: winner never blocks the knockdown shot", blocked == 0, "%d blocked frames" % blocked)

		# Replay: plays the recorded blow back in slow motion, then puts the bones back.
		var settled := c.segs[S.HEAD].global_position
		main.phase = main.Phase.KO
		main.start_replay()
		await _frames(1)
		_check("replay: starts after the knockout", main.phase == main.Phase.REPLAY)
		var standing := c.segs[S.HEAD].global_position.y
		var rclear := 99.0
		var rframes := 0
		while main.phase == main.Phase.REPLAY and rframes < 900:
			await _frames(1)
			rframes += 1
			var cp: Vector3 = main.cam.global_position
			rclear = minf(rclear, minf(cp.distance_to(c.segs[S.HEAD].global_position), cp.distance_to(p.segs[S.HEAD].global_position)))
		_check("replay: shows the fighter on their feet before the blow", standing > 1.3, "head y %.2f" % standing)
		_check("replay: ends by itself", main.phase != main.Phase.REPLAY, "%d frames" % rframes)
		_check("replay: bones go back to the live ragdoll", c.segs[S.HEAD].global_position.distance_to(settled) < 0.02,
				"off by %.3f m" % c.segs[S.HEAD].global_position.distance_to(settled))
		_check("replay: camera keeps clear of both fighters", rclear > 1.2, "closest %.2f m" % rclear)

	print("\nSELFTEST  %d passed, %d failed" % [_passes, _fails.size()])
	for f in _fails:
		print("  - ", f)
	get_tree().quit(1 if _fails.size() > 0 else 0)


func _v(v: Vector3) -> String:
	return "(%.2f %.2f %.2f)" % [v.x, v.y, v.z]


## Limb length error and anatomical checks on the animated rig.
func _rig_errors(b: Boxer) -> Dictionary:
	var worst := 0.0
	var knee_ok := true
	var elbow_ok := true
	var kd := ""
	var ed := ""
	for side in 2:
		var o := side * 3
		var sh := b.segs[S.UARM_L + o].global_position
		var el := b.segs[S.FARM_L + o].global_position
		var wr := b.segs[S.HAND_L + o].global_position
		worst = maxf(worst, absf(sh.distance_to(el) - Boxer.UARM))
		worst = maxf(worst, absf(el.distance_to(wr) - Boxer.FARM))
		var hip := b.segs[S.THIGH_L + o].global_position
		var kn := b.segs[S.SHIN_L + o].global_position
		var an := b.segs[S.FOOT_L + o].global_position
		worst = maxf(worst, absf(hip.distance_to(kn) - Boxer.THIGH))
		worst = maxf(worst, absf(kn.distance_to(an) - Boxer.SHIN))
		# Knee must sit in front of the hip-ankle line, toward the toes (a kicking leg turns
		# over on purpose, so it is exempt while the kick runs).
		var toe := -b.segs[S.FOOT_L + o].global_basis.z
		toe.y = 0.0
		var mid := (hip + an) * 0.5
		var bend := (kn - mid)
		bend.y = 0.0
		if not (side == 1 and b.is_kicking()) and bend.length() > 0.01 and bend.normalized().dot(toe.normalized()) < -0.2:
			knee_ok = false
			kd = "side %d knee points backward" % side
		# Elbow: forearm folds toward the front of the upper arm (its -Z).
		var ua_b := b.segs[S.UARM_L + o].global_basis
		var fold := ua_b.inverse() * (wr - el)
		if fold.z > 0.06:
			elbow_ok = false
			ed = "side %d fold z %.3f" % [side, fold.z]
	return {limb = worst, knee_ok = knee_ok, knee_detail = kd, elbow_ok = elbow_ok, elbow_detail = ed}


var _worst_joint := ""
func _joint_error(b: Boxer) -> float:
	var rest := BoxerBody.rest_pose()
	var worst := 0.0
	for child in BoxerBody.JOINTS:
		var parent: int = BoxerBody.JOINTS[child][0]
		var attach: Vector3 = rest[parent].affine_inverse() * rest[child].origin
		var expect := b.ragdoll[parent].global_transform * attach
		var e := expect.distance_to(b.ragdoll[child].global_position)
		if e > worst:
			worst = e
			_worst_joint = Boxer.Seg.keys()[child]
	return worst


## How far a ragdoll knee bends the wrong way (rad), 0 when anatomical.
func _ragdoll_knee_forward(b: Boxer) -> float:
	var worst := 0.0
	for side in 2:
		var th := b.ragdoll[S.THIGH_L + side * 3].global_basis
		var sh := b.ragdoll[S.SHIN_L + side * 3].global_basis
		var d := th.inverse() * (sh * Vector3.DOWN)  # shin direction in thigh space
		var ang := atan2(-d.z, -d.y)  # >0 means the foot swings forward of the thigh
		worst = maxf(worst, ang)
	return worst


# ---------------------------------------------------------------------------- shots

func _shot(file: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := _shot_dir.path_join(file + ".png")
	img.save_png(path)
	print("shot ", path)


func _run_shots() -> void:
	DirAccess.make_dir_recursive_absolute(_shot_dir)
	var p: Boxer = main.player
	var c: Boxer = main.cpu
	main.hud.set_touch_visible(true)
	await _frames(70)
	await _shot("01_intro")
	while main.phase == 0:
		await _frames(1)
	main.brain.enabled = false
	main.place(Vector3(0.2, 0, 0.5), Vector3(-0.1, 0, -0.45))
	await _frames(40)
	await _shot("02_stance")
	p.queue_punch(Boxer.Punch.JAB)
	await _frames(7)
	await _shot("03_jab")
	await _frames(30)
	p.queue_punch(Boxer.Punch.CROSS)
	while _landed.is_empty():
		await _frames(1)
	await _frames(1)
	await _shot("04_cross_impact")
	await _frames(40)
	main.place(Vector3(0.1, 0, 0.5), Vector3(0, 0, -0.5))
	await _frames(20)
	_landed.clear()
	p.queue_punch(Boxer.Punch.LEG_KICK)
	while _landed.is_empty():
		await _frames(1)
	await _shot("05_leg_kick")
	await _frames(40)
	main.place(Vector3(0.1, 0, 0.5), Vector3(0, 0, -0.5))
	await _frames(20)
	_landed.clear()
	c.queue_punch(Boxer.Punch.HIGH_KICK)
	while _landed.is_empty():
		await _frames(1)
	await _shot("06_head_kick")
	await _frames(40)
	# Clinch, lift, slam.
	main.place(Vector3(0.1, 0, 0.42), Vector3(0, 0, -0.42))
	await _frames(15)
	p.try_grab()
	await _frames(25)
	await _shot("06a_clinch")
	p.grapple_move(Boxer.Move.SLAM)
	await _frames(20)
	await _shot("06b_slam_lift")
	await _frames(26)
	await _shot("06c_slam_down")
	main.place(Vector3(0.1, 0, 0.42), Vector3(0, 0, -0.42))
	await _frames(15)
	p.try_grab()
	p.grapple_move(Boxer.Move.CHOKE)
	await _frames(45)
	await _shot("06d_choke")
	await _frames(10)
	# Face damage close-up: bruised brow and cheek, a cut over the eye bleeding down.
	main.hud.set_touch_visible(false)
	main.place(Vector3(0.1, 0, 0.6), Vector3(0, 0, -0.6))
	await _frames(20)
	var hx := c.segs[S.HEAD].global_transform
	for m in [[Vector3(0.045, 0.205, -0.1), 0.9], [Vector3(-0.055, 0.15, -0.09), 0.75], [Vector3(0.0, 0.16, -0.115), 0.5]]:
		c._mark(S.HEAD, hx * m[0], m[1])
	for i in 12:
		if c.is_bleeding():
			break
		c._maybe_cut(hx * Vector3(0.045, 0.205, -0.1), 9.0, true)
	if c.is_bleeding():
		c.cuts[0].w = 0.95
		c._marks_dirty = true
	var face := c.head_center()
	main.cam.replay_pos = face + c.global_basis * Vector3(0.35, 0.05, -0.75)
	main.cam.replay_look = face
	main.cam.cut_to(FightCamera.Mode.REPLAY)
	await _frames(3)
	await _shot("07_face_damage")
	main.cam.mode = FightCamera.Mode.FOLLOW
	await _frames(30)
	main.place(Vector3(0.1, 0, 0.47), Vector3(0, 0, -0.47))
	await _frames(20)
	c.health = 4.0
	p.queue_punch(Boxer.Punch.HOOK)
	while c.state != Boxer.State.KO:
		await _frames(1)
	await _frames(10)
	await _shot("08_ko_impact")
	await _frames(40)
	await _shot("09_ko_falling")
	while main.phase != main.Phase.REPLAY:
		await _frames(1)
	await _frames(70)
	await _shot("10_replay")
	while main.phase != main.Phase.OVER:
		await _frames(1)
	await _frames(40)
	await _shot("11_result")
	get_tree().quit(0)
