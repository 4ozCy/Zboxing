extends Node3D
## Fight director: builds the cage and both fighters, runs the round (intro, fight,
## knockout and its replay, or decision), routes input, and owns hit-stop, slow motion,
## blood and the camera.

enum Phase { INTRO, FIGHT, KO, REPLAY, OVER }

const ROUND_TIME := 300.0  # one five-minute MMA round
const MIN_GAP := 0.62

var phase := Phase.INTRO
var player: Boxer
var cpu: Boxer
var brain: AIBrain
var player_brain: AIBrain  # set by the harness for AI-vs-AI runs
var cam: FightCamera
var hud: Hud
var crowd_mat: ShaderMaterial
var round_time := ROUND_TIME
var time_effects := true
var manual := false  # the harness drives the player directly
var stats := {landed = [0, 0], thrown = [0, 0]}
var _hitstop := 0.0
var _slowmo := 0.0
var _excite := 0.0
var _events: Array = []  # [real seconds left, Callable]
var replay: KoReplay
var _ko_kind := ""  # "choke" ends it by submission
var _drip := [0.0, 0.0]  # seconds until each fighter's next blood drip hits the mat


func _ready() -> void:
	Controls.setup()
	crowd_mat = Arena.build(self).crowd
	player = _spawn("DANTE ROSS", Color(0.72, 0.04, 0.07), Color(0.95, 0.78, 0.3),
			Color(0.52, 0.34, 0.23), Color(0.04, 0.03, 0.03), Vector3(0, 0, 1.0), 0.0)
	cpu = _spawn("VIKTOR KANE", Color(0.06, 0.2, 0.78), Color(0.92, 0.92, 0.95),
			Color(0.86, 0.66, 0.53), Color(0.32, 0.2, 0.11), Vector3(0, 0, -1.0), PI)
	player.opponent = cpu
	cpu.opponent = player
	player.snap_pose()
	cpu.snap_pose()
	replay = KoReplay.new(player, cpu)
	brain = AIBrain.new(cpu, 11)
	cam = FightCamera.new()
	cam.player = player
	cam.cpu = cpu
	add_child(cam)
	hud = Hud.new()
	add_child(hud)
	hud.set_names(player.display_name, cpu.display_name)
	hud.rematch_pressed.connect(_rematch)
	Sfx.start_crowd()
	_start_intro()
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a == "--perf":
			add_child(load("res://scripts/perf_probe.gd").new())
		if a == "--selftest" or a.begins_with("--shots"):
			var h: Node = load("res://scripts/harness.gd").new()
			h.set("main", self)
			add_child(h)
			break


func _spawn(n: String, team: Color, trim: Color, skin: Color, hair: Color, pos: Vector3, yaw: float) -> Boxer:
	var b := Boxer.new()
	b.name = n.replace(" ", "_")
	b.setup(n, team, trim, skin, hair)
	add_child(b)
	b.position = pos
	b.rotation.y = yaw
	b.punch_landed.connect(_on_landed)
	b.knocked_out.connect(_on_ko)
	b.rocked.connect(_on_rocked)
	b.grapple_event.connect(_on_grapple)
	b.punch_thrown.connect(func(att: Boxer, _p: int) -> void: stats.thrown[0 if att == player else 1] += 1)
	return b


func _start_intro() -> void:
	phase = Phase.INTRO
	player.locked = true
	cpu.locked = true
	cam.mode = FightCamera.Mode.INTRO
	hud.set_clock(round_time)
	_later(0.5, func() -> void: hud.announce("ROUND 1", Color(1, 0.85, 0.4), 1.1))
	_later(2.3, func() -> void:
		Sfx.play("bell", -2.0)
		Sfx.excite(0.6)
		hud.announce("FIGHT!", Color(1, 0.3, 0.2), 0.6))
	_later(2.6, begin_fight)


func begin_fight() -> void:
	if phase != Phase.INTRO:
		return
	phase = Phase.FIGHT
	player.locked = false
	cpu.locked = false
	cam.mode = FightCamera.Mode.FOLLOW


## Puts both fighters back into a fresh stance at the given spots (harness and tests).
func place(p_pos: Vector3, c_pos: Vector3) -> void:
	player.position = p_pos
	cpu.position = c_pos
	var d := c_pos - p_pos
	player.rotation.y = atan2(-d.x, -d.z)
	cpu.rotation.y = atan2(d.x, d.z)
	player.reset_state()
	cpu.reset_state()
	phase = Phase.FIGHT
	player.locked = false
	cpu.locked = false
	cam.mode = FightCamera.Mode.FOLLOW
	_events.clear()
	_slowmo = 0.0
	_hitstop = 0.0
	replay.clear()
	hud.result_panel.visible = false
	hud.set_controls(true)


func _physics_process(dt: float) -> void:
	if phase == Phase.REPLAY:
		return  # the replay owns the bones
	if player_brain:
		player_brain.update(dt)
	elif not manual:
		_read_player_input()
	brain.update(dt)
	player.tick_logic(dt)
	cpu.tick_logic(dt)
	_constrain()
	player.tick_pose(dt)
	cpu.tick_pose(dt)
	player.tick_hits()
	cpu.tick_hits()
	replay.record()
	if phase == Phase.FIGHT:
		round_time -= dt
		if round_time <= 0.0:
			_time_up()


func _process(delta: float) -> void:
	var real := delta / maxf(Engine.time_scale, 0.001)
	_tick_time_scale(real)
	for e in _events.duplicate():
		e[0] -= real
		if e[0] <= 0.0:
			_events.erase(e)
			e[1].call()
	_excite = maxf(_excite - real * 0.25, 0.15 if phase == Phase.FIGHT else 0.3)
	crowd_mat.set_shader_parameter("excitement", _excite)
	if phase == Phase.REPLAY:
		_tick_replay(real)
	player.update_skin(delta)
	cpu.update_skin(delta)
	_tick_drips(delta)
	cam.update(delta, real)
	hud.update_fighters(player, cpu, real)
	hud.set_grapple(player.grip == Boxer.Grip.HOLDING)
	hud.set_clock(round_time)


func _read_player_input() -> void:
	player.move_input = Input.get_vector("move_left", "move_right", "move_back", "move_forward")
	player.block_input = Input.is_action_pressed("block")
	if Input.is_action_just_pressed("grab"):
		player.try_grab()
	if player.grip == Boxer.Grip.HOLDING:  # the punch buttons become slam / throw / choke
		for pair in [["jab", Boxer.Move.SLAM], ["cross", Boxer.Move.THROW], ["hook", Boxer.Move.CHOKE]]:
			if Input.is_action_just_pressed(pair[0]):
				player.grapple_move(pair[1])
		return
	var body := Input.is_action_pressed("body")
	if Input.is_action_just_pressed("jab"):
		player.queue_punch(Boxer.Punch.JAB, body)
	if Input.is_action_just_pressed("cross"):
		player.queue_punch(Boxer.Punch.CROSS, body)
	if Input.is_action_just_pressed("hook"):
		player.queue_punch(Boxer.Punch.HOOK, body)
	if Input.is_action_just_pressed("uppercut"):
		player.queue_punch(Boxer.Punch.UPPERCUT, body)
	if Input.is_action_just_pressed("leg_kick"):
		player.queue_punch(Boxer.Punch.LEG_KICK)
	if Input.is_action_just_pressed("high_kick"):
		player.queue_punch(Boxer.Punch.HIGH_KICK, body)
	if Input.is_action_just_pressed("slip_left"):
		player.request_slip(-1.0)
	if Input.is_action_just_pressed("slip_right"):
		player.request_slip(1.0)


func _constrain() -> void:
	if not player.is_down() and not cpu.is_down():
		var d := cpu.position - player.position
		d.y = 0.0
		var dist := d.length()
		if dist < MIN_GAP and dist > 1e-4:
			var push := d / dist * (MIN_GAP - dist) * 0.5
			player.position -= push
			cpu.position += push
	for b in [player, cpu]:
		if not b.is_down():
			b.position = Arena.clamp_octagon(b.position, Arena.FIGHT_LIMIT)


# ---------------------------------------------------------------------------- events

func _on_landed(att: Boxer, vic: Boxer, info: Dictionary) -> void:
	var side := 0 if att == player else 1
	var blocked: bool = info.blocked
	var strength := clampf(float(info.force) / 13.0, 0.0, 1.5)
	Fx.impact(self, info.point, info.dir, strength if not blocked else 0.3, blocked)
	if blocked:
		Sfx.play("block", -5.0, 1.0)
		_hit_stop(0.03)
		cam.shake(0.12)
		return
	stats.landed[side] += 1
	var kick: bool = info.get("kick", false)
	var snd := "hit_kick" if kick else ("hit_head" if info.zone == "head" else "hit_body")
	Sfx.play(snd, -3.0 + strength * 4.0, 1.12 - strength * 0.18)
	# Open cuts spray on every clean head shot; a fresh face only bleeds from big ones.
	if info.zone == "head" and (vic.is_bleeding() or strength > 0.95):
		Fx.blood(self, info.point, info.dir, clampf(strength * 0.6 + (0.35 if vic.is_bleeding() else 0.0), 0.15, 1.0))
	_hit_stop(0.035 + 0.05 * strength + (0.03 if info.counter else 0.0))
	cam.shake(0.22 + 0.4 * strength)
	cam.kick(strength * 0.5)
	Sfx.excite(0.2 + 0.45 * strength)
	_excite = maxf(_excite, 0.3 + 0.6 * strength)
	if info.counter:
		hud.pop(side, "COUNTER!", Color(1.0, 0.8, 0.25))
	elif kick and info.zone != "leg" and strength > 0.6:
		hud.pop(side, String(info.get("name", "KICK")) + "!", Color(1.0, 0.55, 0.25))
	elif info.zone == "body" and strength > 0.7:
		hud.pop(side, "BODY SHOT", Color(1.0, 0.6, 0.3))
	if vic == player:
		hud.hurt_flash(0.25 + 0.45 * strength)
	if OS.has_feature("mobile"):
		Input.vibrate_handheld(int(18 + 45 * strength) if vic == player else int(10 + 20 * strength))


func _on_rocked(b: Boxer) -> void:
	hud.pop(1 if b == player else 0, "ROCKED!", Color(1.0, 0.35, 0.25))
	Sfx.excite(0.8)
	_excite = 1.0


func _on_grapple(att: Boxer, vic: Boxer, ev: String) -> void:
	var side := 0 if att == player else 1
	match ev:
		"grab":
			Sfx.play("block", -8.0, 0.7)
			hud.pop(side, "CLINCH", Color(0.85, 0.9, 1.0))
		"slam", "throw":
			Sfx.play("whoosh", -4.0, 0.7)
			hud.pop(side, ev.to_upper() + "!", Color(1.0, 0.55, 0.25))
		"choke":
			Sfx.excite(0.7)
			hud.pop(side, "CHOKE!", Color(1.0, 0.4, 0.35))
		"escape":
			Sfx.play("whoosh", -10.0, 1.1)
			hud.pop(side, "ESCAPED", Color(0.85, 0.9, 1.0))
		"impact":
			var k := 1.2 if vic._down_kind == "slam" else 0.8
			Sfx.play("ko_boom", -9.0 + 4.0 * k)
			Sfx.play("hit_body", 0.0, 0.7)
			Fx.impact(self, vic.ragdoll[Boxer.Seg.CHEST].global_position, Vector3.DOWN, k, false)
			_hit_stop(0.05 + 0.05 * k)
			cam.shake(0.6 * k)
			cam.kick(0.7 * k)
			Sfx.excite(1.0)
			_excite = 1.0
			if vic == player:
				hud.hurt_flash(0.6)
			if OS.has_feature("mobile"):
				Input.vibrate_handheld(int(60 * k) if vic == player else int(30 * k))


func _on_ko(b: Boxer, info: Dictionary) -> void:
	phase = Phase.KO
	_ko_kind = String(info.get("kind", ""))
	var winner := player if b == cpu else cpu
	winner.set_winner()
	replay.mark_ko()
	hud.set_controls(false)
	# The finishing blow lands hard: a long freeze, a white flash and colour split, a sub
	# drop under the hit, the camera punching in, then slow motion through the fall.
	_hit_stop(0.32)
	if time_effects:
		_slowmo = 2.4
		hud.ko_pulse()
	cam.start_ko(b.ragdoll[Boxer.Seg.CHEST], winner)
	cam.shake(1.0)
	cam.kick(1.7)
	Sfx.play("ko_boom", 2.0)
	Sfx.play("hit_kick" if info.get("kick", false) else "hit_head", 3.0, 0.72)
	Sfx.play("ring", -5.0 if b == player else -15.0)
	Sfx.play("roar", -1.0)
	Sfx.excite(1.0)
	_excite = 1.0
	if info.get("zone", "head") == "head":
		Fx.blood(self, info.get("point", b.head_center()), info.get("dir", Vector3.FORWARD), 1.0)
	if OS.has_feature("mobile"):
		Input.vibrate_handheld(220 if b == player else 120)
	# Let the head snap and the first part of the fall read before the callout covers them.
	var call := "SUBMISSION!" if _ko_kind == "choke" else "K.O.!"
	_later(0.9, func() -> void: hud.announce(call, Color(1.0, 0.78, 0.2), 2.0))
	if time_effects:
		_later(3.6, start_replay)
	else:
		_later(3.8, _finish_ko)


func _finish_ko() -> void:
	phase = Phase.OVER
	var won := cpu.state == Boxer.State.KO
	_ring_bell(3)
	var titles := ["SUBMISSION WIN", "CHOKED OUT"] if _ko_kind == "choke" else ["K.O. VICTORY", "KNOCKED OUT"]
	_show_result(titles[0] if won else titles[1], Color(1, 0.8, 0.3) if won else Color(1, 0.3, 0.25))


# ---------------------------------------------------------------------------- replay

## Slow-motion replay of the finishing blow from a fresh side-on angle; tap to skip.
func start_replay() -> void:
	if phase != Phase.KO or not replay.can_play():
		_finish_ko()
		return
	phase = Phase.REPLAY
	_slowmo = 0.0
	_hitstop = 0.0
	Engine.time_scale = 1.0
	replay.start()
	hud.show_replay(true)
	Sfx.play("whoosh", -2.0, 0.6)
	cam.cut_to(FightCamera.Mode.REPLAY)
	_tick_replay(0.0)


func _tick_replay(real: float) -> void:
	var v := 0 if player.state == Boxer.State.KO else 1
	if real > 0.0 and not replay.step(real):
		end_replay()
		return
	# Side-on to the attacker/victim line at the moment of impact, on the side nearer the
	# cage centre, drifting with the fall and tracking the victim's head.
	var vc := replay.seg_pos(v, Boxer.Seg.CHEST)
	var ac := replay.seg_pos(1 - v, Boxer.Seg.CHEST)
	var line := Vector3(vc.x - ac.x, 0, vc.z - ac.z).normalized()
	var perp := line.cross(Vector3.UP)
	var mid := ac.lerp(vc, 0.55)
	mid.y = 0.0
	if (mid + perp).length() > (mid - perp).length():
		perp = -perp
	var t := replay.progress()
	var head := replay.seg_pos(v, Boxer.Seg.HEAD, t)
	cam.replay_pos = mid + perp * 2.5 + line * clampf(t / 80.0, -0.3, 1.0) * 0.7 + Vector3.UP * 1.25
	cam.replay_look = (mid + Vector3.UP * 1.25).lerp(head, 0.45)


func end_replay() -> void:
	if phase != Phase.REPLAY:
		return
	replay.stop()
	hud.show_replay(false)
	cam.cut_to(FightCamera.Mode.KO)
	phase = Phase.KO
	_later(0.5, _finish_ko)


func _input(event: InputEvent) -> void:
	if phase != Phase.REPLAY:
		return
	if (event is InputEventScreenTouch or event is InputEventMouseButton or event is InputEventKey \
			or event is InputEventJoypadButton) and event.is_pressed():
		end_replay()
		get_viewport().set_input_as_handled()


## Open cuts drip onto the canvas under the fighter's head.
func _tick_drips(dt: float) -> void:
	for i in 2:
		var b: Boxer = [player, cpu][i]
		if not b.is_bleeding() or b.state == Boxer.State.KO or phase == Phase.REPLAY:
			continue
		_drip[i] -= dt
		if _drip[i] <= 0.0:
			_drip[i] = randf_range(0.6, 1.6)
			var at := b.head_center() + Vector3(randf_range(-0.06, 0.06), 0, randf_range(-0.06, 0.06))
			Fx.splat(self, at, randf_range(0.03, 0.06))


func _time_up() -> void:
	phase = Phase.OVER
	player.locked = true
	cpu.locked = true
	_ring_bell(3)
	hud.announce("TIME!", Color.WHITE, 1.2)
	var won := player.health >= cpu.health
	if won:
		player.set_winner()
	else:
		cpu.set_winner()
	_later(2.0, func() -> void:
		_show_result("DECISION WIN" if won else "DECISION LOSS", Color(1, 0.8, 0.3) if won else Color(0.7, 0.75, 0.85)))


func _show_result(title: String, color: Color) -> void:
	var elapsed := ROUND_TIME - round_time
	var sub := "Round 1  %d:%02d    Strikes landed %d of %d    Opponent %d of %d" % [
		int(elapsed) / 60, int(elapsed) % 60, stats.landed[0], stats.thrown[0], stats.landed[1], stats.thrown[1]]
	hud.show_result(title, sub, color)


func _ring_bell(times: int) -> void:
	for i in times:
		_later(0.35 * i, func() -> void: Sfx.play("bell", -3.0))


func _rematch() -> void:
	Engine.time_scale = 1.0
	get_tree().reload_current_scene()


# ---------------------------------------------------------------------------- time

func _hit_stop(seconds: float) -> void:
	if time_effects:
		_hitstop = maxf(_hitstop, seconds)


func _tick_time_scale(real: float) -> void:
	if not time_effects:
		Engine.time_scale = 1.0
		return
	if _hitstop > 0.0:
		_hitstop -= real
		Engine.time_scale = 0.03
	elif _slowmo > 0.0:
		_slowmo -= real
		Engine.time_scale = lerpf(1.0, 0.25, clampf(_slowmo / 0.9, 0.0, 1.0))
	else:
		Engine.time_scale = 1.0


func _later(seconds: float, fn: Callable) -> void:
	_events.append([seconds, fn])
