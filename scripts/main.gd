extends Node3D
## Fight director: builds the venue and both fighters, runs the round (intro, fight,
## knockout or decision), routes input, and owns hit-stop, slow motion and the camera.

enum Phase { INTRO, FIGHT, KO, OVER }

const ROUND_TIME := 180.0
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
	hud.result_panel.visible = false


func _physics_process(dt: float) -> void:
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
	cam.update(delta, real)
	hud.update_fighters(player, cpu, real)
	hud.set_clock(round_time)


func _read_player_input() -> void:
	player.move_input = Input.get_vector("move_left", "move_right", "move_back", "move_forward")
	player.block_input = Input.is_action_pressed("block")
	var body := Input.is_action_pressed("body")
	if Input.is_action_just_pressed("jab"):
		player.queue_punch(Boxer.Punch.JAB, body)
	if Input.is_action_just_pressed("cross"):
		player.queue_punch(Boxer.Punch.CROSS, body)
	if Input.is_action_just_pressed("hook"):
		player.queue_punch(Boxer.Punch.HOOK, body)
	if Input.is_action_just_pressed("uppercut"):
		player.queue_punch(Boxer.Punch.UPPERCUT, body)
	if Input.is_action_just_pressed("slip_left"):
		player.request_slip(-1.0)
	if Input.is_action_just_pressed("slip_right"):
		player.request_slip(1.0)


func _constrain() -> void:
	if player.state != Boxer.State.KO and cpu.state != Boxer.State.KO:
		var d := cpu.position - player.position
		d.y = 0.0
		var dist := d.length()
		if dist < MIN_GAP and dist > 1e-4:
			var push := d / dist * (MIN_GAP - dist) * 0.5
			player.position -= push
			cpu.position += push
	var lim := Arena.RING_INNER - 0.3
	for b in [player, cpu]:
		if b.state != Boxer.State.KO:
			b.position.x = clampf(b.position.x, -lim, lim)
			b.position.z = clampf(b.position.z, -lim, lim)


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
	Sfx.play("hit_head" if info.zone == "head" else "hit_body", -3.0 + strength * 4.0, 1.12 - strength * 0.18)
	_hit_stop(0.035 + 0.05 * strength + (0.03 if info.counter else 0.0))
	cam.shake(0.22 + 0.4 * strength)
	cam.kick(strength * 0.5)
	Sfx.excite(0.2 + 0.45 * strength)
	_excite = maxf(_excite, 0.3 + 0.6 * strength)
	if info.counter:
		hud.pop(side, "COUNTER!", Color(1.0, 0.8, 0.25))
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


func _on_ko(b: Boxer, _info: Dictionary) -> void:
	phase = Phase.KO
	var winner := player if b == cpu else cpu
	winner.set_winner()
	_hit_stop(0.14)
	if time_effects:
		_slowmo = 2.2
	cam.start_ko(b.ragdoll[Boxer.Seg.CHEST], winner)
	cam.shake(0.8)
	Sfx.play("hit_head", 3.0, 0.75)
	Sfx.play("roar", -1.0)
	Sfx.excite(1.0)
	_excite = 1.0
	# Let the head snap and the first part of the fall read before the callout covers them.
	_later(0.9, func() -> void: hud.announce("K.O.!", Color(1.0, 0.78, 0.2), 2.0))
	var won := winner == player
	_later(3.8, func() -> void:
		_ring_bell(3)
		_show_result("K.O. VICTORY" if won else "KNOCKED OUT", Color(1, 0.8, 0.3) if won else Color(1, 0.3, 0.25)))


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
	var sub := "Round 1  %d:%02d    Punches landed %d of %d    Opponent %d of %d" % [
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
