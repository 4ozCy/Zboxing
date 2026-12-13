class_name AIBrain
extends RefCounted
## CPU fighter: manages range, circles, reacts to the opponent's strikes after a human-like
## delay (block or slip), throws punch-kick combos and punishes whiffs. Writes the same
## intents a player would.

const P := Boxer.Punch
const COMBOS := [
	[[P.JAB, false]],
	[[P.JAB, false], [P.CROSS, false]],
	[[P.JAB, false], [P.JAB, false], [P.CROSS, false]],
	[[P.JAB, false], [P.CROSS, false], [P.HOOK, false]],
	[[P.CROSS, false], [P.HOOK, false]],
	[[P.JAB, true], [P.CROSS, false]],
	[[P.JAB, false], [P.CROSS, true], [P.HOOK, false]],
	[[P.HOOK, true], [P.HOOK, false]],
	[[P.UPPERCUT, false], [P.HOOK, false]],
	[[P.JAB, false], [P.UPPERCUT, false], [P.CROSS, false]],
	[[P.LEG_KICK, false]],
	[[P.JAB, false], [P.CROSS, false], [P.LEG_KICK, false]],
	[[P.JAB, false], [P.HIGH_KICK, true]],
	[[P.CROSS, false], [P.HOOK, false], [P.HIGH_KICK, false]],
	[[P.JAB, false], [P.LEG_KICK, false]],
]
const STRAIGHT_RANGE := 1.08
const CLOSE_RANGE := 0.82
const KICK_RANGE := 1.15


## Distance at which a strike connects (kicks reach further than hands).
static func reach(p: int) -> float:
	if p == P.HOOK or p == P.UPPERCUT:
		return CLOSE_RANGE
	return KICK_RANGE if p == P.LEG_KICK or p == P.HIGH_KICK else STRAIGHT_RANGE

var me: Boxer
var skill := 0.6
var aggression := 0.55
var enabled := true
var _rng := RandomNumberGenerator.new()
var _think := 0.6
var _strafe := 1.0
var _strafe_t := 0.0
var _range_bias := 0.0
var _combo: Array = []
var _gap := 0.0
var _react_t := -1.0
var _react := ""
var _block_hold := 0.0
var _seen := false
var _counter_ready := false
var _retreat_t := 0.0


func _init(boxer: Boxer, seed_value := 11) -> void:
	me = boxer
	_rng.seed = seed_value


func update(dt: float) -> void:
	if not enabled:
		return  # something else (the harness) is driving this boxer
	var foe := me.opponent
	if me.locked or me.state != Boxer.State.ACTIVE or foe.is_down() or me.grip != Boxer.Grip.NONE:
		me.move_input = Vector2.ZERO
		me.block_input = false
		return
	var d := me.distance_to_opponent()

	# Defence: see the punch coming, react after a reaction delay.
	var threat := foe.is_threatening() and d < 1.4
	if threat and not _seen:
		_seen = true
		var r := _rng.randf()
		var p_block := 0.3 + 0.35 * skill
		var p_slip := 0.1 + 0.2 * skill
		if me.is_punching() and me.punch_progress() > 0.2:
			r = 1.0  # committed
		_react = "block" if r < p_block else ("slip" if r < p_block + p_slip else "")
		_react_t = lerpf(0.24, 0.09, skill) + _rng.randf() * 0.07
	elif not threat:
		_seen = false
	if _react_t >= 0.0:
		_react_t -= dt
		if _react_t < 0.0:
			if _react == "block":
				_block_hold = 0.3 + _rng.randf() * 0.2
				_combo.clear()
				_counter_ready = true
			elif _react == "slip":
				me.request_slip(-1.0 if _rng.randf() < 0.5 else 1.0)
				_counter_ready = true
	# Nobody reacts to a jab in time: in range, keep the guard up some of the time anyway.
	if _block_hold <= 0.0 and _combo.is_empty() and not me.is_punching() and d < 1.15 \
			and _rng.randf() < dt * (0.5 + 0.9 * skill):
		_block_hold = _rng.randf_range(0.25, 0.6)
	var was_blocking := _block_hold > 0.0
	_block_hold -= dt
	# Fire back: right after a block or slip, or when the opponent is left open.
	if was_blocking and _block_hold <= 0.0 and _counter_ready and d < STRAIGHT_RANGE + 0.05:
		_counter_ready = false
		if _rng.randf() < 0.35 + 0.5 * skill:
			_combo = [[P.CROSS, false]] if _rng.randf() < 0.5 else [[P.JAB, false], [P.CROSS, false]]
			_gap = 0.0
	if me._hurt_t > 0.0 and _rng.randf() < dt * 3.0 * aggression and _combo.is_empty():
		_combo = [[P.JAB, false], [P.HOOK, false]] if d < CLOSE_RANGE + 0.1 else [[P.JAB, false], [P.CROSS, false]]
	# Turtle up when hurt.
	if me.is_rocked() and _rng.randf() < dt * 2.0:
		_block_hold = 0.6
	me.block_input = _block_hold > 0.0

	# Footwork.
	_strafe_t -= dt
	if _strafe_t <= 0.0:
		_strafe = [-1.0, -0.5, 0.0, 0.5, 1.0][_rng.randi() % 5]
		_strafe_t = _rng.randf_range(0.7, 2.0)
		_range_bias = _rng.randf_range(-0.06, 0.12)
	_retreat_t -= dt
	if (me.health < 30.0 or me.stamina < 15.0) and _retreat_t < -2.0 and _rng.randf() < dt:
		_retreat_t = 1.2
	var ideal := 0.95 + _range_bias
	if not _combo.is_empty() and (_combo[0][0] == P.HOOK or _combo[0][0] == P.UPPERCUT):
		ideal = 0.72
	if _retreat_t > 0.0:
		ideal = 1.6
	var fwd := clampf((d - ideal) * 3.0, -1.0, 1.0)
	me.move_input = Vector2(_strafe * 0.6, fwd)

	# Offence.
	_gap -= dt
	if _combo.is_empty():
		_think -= dt
		var whiffed := foe.is_punching() and foe.punch_progress() > 0.6 and not foe._hit_done
		if whiffed and d < STRAIGHT_RANGE and _rng.randf() < skill * dt * 8.0:
			_combo = [[P.CROSS, false]]  # punish the miss
		elif _think <= 0.0:
			_think = lerpf(0.7, 0.25, aggression) * _rng.randf_range(0.7, 1.3)
			var want := aggression + (0.25 if foe.is_rocked() else 0.0) - (0.25 if me.stamina < 25.0 else 0.0)
			if d < STRAIGHT_RANGE + 0.1 and me.stamina > 15.0 and _rng.randf() < want:
				_combo = COMBOS[_rng.randi() % COMBOS.size()].duplicate(true)
	elif _gap <= 0.0 and me.can_punch() and _block_hold <= 0.0:
		var nxt: Array = _combo[0]
		var need := reach(nxt[0])
		if d < need:
			me.queue_punch(nxt[0], nxt[1])
			_combo.pop_front()
			_gap = 0.04 + _rng.randf() * 0.06
		elif d > STRAIGHT_RANGE + 0.35:
			_combo.clear()
