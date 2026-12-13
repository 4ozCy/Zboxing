extends Node
## Sound effects synthesised at startup (no audio assets needed): punches, blocks,
## whooshes, footwork, the bell and a looping crowd that swells on big moments.

const RATE := 22050

var _streams := {}
var _pool: Array[AudioStreamPlayer] = []
var _next := 0
var _crowd_player: AudioStreamPlayer
var _crowd_boost := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.seed = 7
	_streams.hit_head = _wav(_hit(0.24, 72.0, 1.0, 0.8))
	_streams.hit_body = _wav(_hit(0.28, 52.0, 0.55, 1.0))
	_streams.hit_kick = _wav(_hit(0.3, 60.0, 1.4, 0.9))  # shin on skin: a sharp slap over the thud
	_streams.ko_boom = _wav(_boom())
	_streams.ring = _wav(_ring())
	_streams.block = _wav(_block())
	_streams.whoosh = _wav(_whoosh())
	_streams.step = _wav(_step())
	_streams.bell = _wav(_bell())
	_streams.roar = _wav(_crowd_noise(2.6, 0.55, true))
	var loop := _wav(_crowd_noise(3.0, 0.2, false))
	loop.loop_mode = AudioStreamWAV.LOOP_FORWARD
	loop.loop_end = loop.data.size() / 2
	_streams.crowd = loop
	for i in 12:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_pool.append(p)
	_crowd_player = AudioStreamPlayer.new()
	_crowd_player.stream = loop
	_crowd_player.volume_db = -19.0
	add_child(_crowd_player)


func start_crowd() -> void:
	if not _crowd_player.playing:
		_crowd_player.play()


func play(sound: String, db := 0.0, pitch := 1.0) -> void:
	if not _streams.has(sound):
		return
	var p := _pool[_next]
	_next = (_next + 1) % _pool.size()
	p.stream = _streams[sound]
	p.volume_db = db
	p.pitch_scale = maxf(pitch * _rng.randf_range(0.94, 1.06), 0.05)
	p.play()


## Raises the crowd loop for a moment (0..1).
func excite(amount: float) -> void:
	_crowd_boost = clampf(maxf(_crowd_boost, amount), 0.0, 1.0)


func _process(delta: float) -> void:
	_crowd_boost = maxf(_crowd_boost - delta * 0.35, 0.0)
	if _crowd_player:
		_crowd_player.volume_db = lerpf(-19.0, -7.0, _crowd_boost)


# ---------------------------------------------------------------------------- synthesis

func _wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	return w


## Punch impact: a falling sine thump, a slap of filtered noise and a soft clip.
func _hit(length: float, f0: float, slap: float, thump: float) -> PackedFloat32Array:
	var n := int(length * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		var f := f0 * (1.0 + 2.5 * exp(-t * 35.0))
		phase += TAU * f / RATE
		var body := sin(phase) * exp(-t * 16.0) * thump
		lp += (_rng.randf_range(-1.0, 1.0) - lp) * 0.35
		var noise := lp * exp(-t * 55.0) * slap
		out[i] = tanh((body + noise) * 1.6) * 0.9
	return out


## Knockout impact: a deep sub drop with a long tail, for under the finishing blow.
func _boom() -> PackedFloat32Array:
	var n := int(1.4 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		phase += TAU * (38.0 + 90.0 * exp(-t * 9.0)) / RATE
		lp += (_rng.randf_range(-1.0, 1.0) - lp) * 0.08
		out[i] = tanh((sin(phase) * exp(-t * 2.6) + lp * exp(-t * 7.0) * 1.5) * 2.0) * 0.95
	return out


## Concussed ear ring: a thin high tone that fades in and slowly out.
func _ring() -> PackedFloat32Array:
	var n := int(2.6 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / RATE
		var env := minf(t / 0.08, 1.0) * exp(-t * 1.1)
		out[i] = (sin(TAU * 3950.0 * t) + 0.3 * sin(TAU * 4110.0 * t)) * env * 0.16
	return out


func _block() -> PackedFloat32Array:
	var n := int(0.14 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var phase := 0.0
	for i in n:
		var t := float(i) / RATE
		var w := _rng.randf_range(-1.0, 1.0)
		lp += (w - lp) * 0.55
		phase += TAU * 190.0 / RATE
		out[i] = (lp * exp(-t * 70.0) * 0.8 + sin(phase) * exp(-t * 40.0) * 0.4)
	return out


func _whoosh() -> PackedFloat32Array:
	var length := 0.2
	var n := int(length * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / n
		var a := 0.04 + 0.25 * sin(t * PI)  # cutoff sweeps up and back down
		lp += (_rng.randf_range(-1.0, 1.0) - lp) * a
		out[i] = lp * pow(sin(t * PI), 2.0) * 0.9
	return out


func _step() -> PackedFloat32Array:
	var n := int(0.07 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		lp += (_rng.randf_range(-1.0, 1.0) - lp) * 0.2
		out[i] = lp * exp(-t * 60.0)
	return out


func _bell() -> PackedFloat32Array:
	var n := int(2.0 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var partials := [[1.0, 1.0, 1.6], [2.0, 0.45, 2.4], [2.76, 0.5, 2.0], [5.4, 0.25, 4.0], [8.9, 0.12, 6.0]]
	for i in n:
		var t := float(i) / RATE
		var s := 0.0
		for pr in partials:
			s += sin(TAU * 640.0 * pr[0] * t) * pr[1] * exp(-t * pr[2])
		out[i] = s * 0.32 * minf(t * 400.0, 1.0)
	return out


## Crowd: layered band-limited noise with slow swells; loops seamlessly unless one_shot.
func _crowd_noise(length: float, bright: float, one_shot: bool) -> PackedFloat32Array:
	var n := int(length * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp1 := 0.0
	var lp2 := 0.0
	var hp := 0.0
	for i in n:
		var t := float(i) / RATE
		var w := _rng.randf_range(-1.0, 1.0)
		lp1 += (w - lp1) * (0.06 + bright * 0.2)
		lp2 += (lp1 - lp2) * 0.3
		hp += (lp2 - hp) * 0.01
		var murmur := (lp2 - hp) * 2.2
		var swell := 0.75 + 0.25 * sin(TAU * t / length * 2.0) * sin(TAU * t / length * 3.0 + 1.0)
		var env := 1.0
		if one_shot:
			env = minf(t / 0.25, 1.0) * exp(-maxf(t - 0.4, 0.0) * 1.4)
		out[i] = murmur * swell * env
	if not one_shot:
		var fade := int(0.4 * RATE)  # crossfade the tail into the head for a seamless loop
		for i in fade:
			var a := float(i) / fade
			out[i] = out[i] * a + out[n - fade + i] * (1.0 - a)
		out.resize(n - fade)
	return out
