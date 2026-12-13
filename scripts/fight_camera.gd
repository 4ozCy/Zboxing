class_name FightCamera
extends Camera3D
## Broadcast-style fight camera: behind and to the right of the player, framing both
## fighters; a crane sweep for the intro; a slow orbit over a knockout. Trauma-based shake.

enum Mode { INTRO, FOLLOW, KO }

var mode := Mode.INTRO
var player: Boxer
var cpu: Boxer
var ko_body: Node3D
var _trauma := 0.0
var _fov_kick := 0.0
var _noise := FastNoiseLite.new()
var _t := 0.0
var _intro_t := 0.0
var _orbit := 0.0
var _pos := Vector3(0, 3, 6)
var _look := Vector3(0, 1.2, 0)


func _ready() -> void:
	fov = 50.0
	near = 0.05
	far = 90.0
	_noise.frequency = 1.0
	_noise.seed = 3
	current = true


func shake(amount: float) -> void:
	_trauma = minf(_trauma + amount, 1.0)


func kick(amount: float) -> void:
	_fov_kick = maxf(_fov_kick, amount)


func start_ko(body: Node3D, winner: Node3D) -> void:
	mode = Mode.KO
	ko_body = body
	# Start on the far side of the downed fighter: KO'd boxer in the foreground, winner behind.
	var away := body.global_position - winner.global_position
	_orbit = atan2(away.z, away.x)


## game_dt freezes with hit-stop; real_dt keeps the shake alive through it.
func update(game_dt: float, real_dt: float) -> void:
	_t += real_dt
	var desired := _pos
	var look := _look
	var follow_rate := 4.5
	match mode:
		Mode.INTRO:
			_intro_t += real_dt
			var k := RigMath.ease_in_out(_intro_t / 3.2)
			var ang := lerpf(-1.9, 0.0, k)
			var rad := lerpf(7.5, 0.0, k)
			var f := _follow_target()
			var crane := Vector3(sin(ang) * rad, 4.2 * (1.0 - k), cos(ang) * rad * 0.6)
			desired = f[0] + crane
			look = f[1].lerp(Vector3(0, 1.0, 0), 1.0 - k)
			follow_rate = 30.0
		Mode.FOLLOW:
			var f := _follow_target()
			desired = f[0]
			look = f[1]
		Mode.KO:
			_orbit += game_dt * 0.18  # slow, so the winner doesn't swing in front
			var c := ko_body.global_position if is_instance_valid(ko_body) else Vector3.ZERO
			c.y = 0.0
			desired = c + Vector3(cos(_orbit) * 2.6, 1.35, sin(_orbit) * 2.6)
			look = c + Vector3(0, 0.35, 0)
			follow_rate = 2.0
	_pos = _pos.lerp(desired, RigMath.damp(follow_rate, game_dt if mode != Mode.INTRO else real_dt))
	_look = _look.lerp(look, RigMath.damp(follow_rate * 1.4, game_dt if mode != Mode.INTRO else real_dt))
	_trauma = maxf(_trauma - real_dt * 1.6, 0.0)
	_fov_kick = maxf(_fov_kick - real_dt * 2.5, 0.0)
	var s := _trauma * _trauma
	var off := Vector3(_noise.get_noise_2d(_t * 25.0, 0.0), _noise.get_noise_2d(0.0, _t * 25.0),
			_noise.get_noise_2d(_t * 25.0, 50.0)) * 0.09 * s
	global_position = _pos + off
	look_at(_look + off * 0.5, Vector3.UP)
	rotate_object_local(Vector3.BACK, _noise.get_noise_2d(_t * 20.0, 99.0) * 0.06 * s)
	fov = 50.0 - _fov_kick * 6.0


func _follow_target() -> Array:
	var pp := player.global_position
	var cp := cpu.global_position
	var fwd := cp - pp
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 1e-4 else Vector3.FORWARD
	var right := fwd.cross(Vector3.UP)
	var gap := clampf(pp.distance_to(cp), 0.7, 3.0)
	# Wide enough off-axis that the player's back never hides the opponent (~12° apart).
	var back := 1.9 + gap * 0.3
	var pos := pp - fwd * back + right * 1.75 + Vector3.UP * 2.2
	var look := pp.lerp(cp, 0.68) + Vector3.UP * 1.15
	return [pos, look]
