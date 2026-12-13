class_name KoReplay
extends RefCounted
## Records both fighters' bone transforms every physics tick and plays the knockout back
## in slow motion: the moments before the finishing blow and the start of the fall, with
## a speed ramp that crawls through the impact.

const KEEP := 150  # ticks of history kept while fighting
const BEFORE := 40  # ticks shown before the knockout
const AFTER := 80  # and after it

var fighters: Array[Boxer] = []
var playing := false
var _buf: Array = []  # per tick: Array of Transform3D, SEG_COUNT per fighter
var _ko := -1  # buffer index of the first knocked-out tick
var _t := 0.0
var _end := 0
var _saved: Array[Transform3D] = []


func _init(a: Boxer, b: Boxer) -> void:
	fighters = [a, b]


func clear() -> void:
	_buf.clear()
	_ko = -1
	playing = false


## Call once per physics tick, after the poses are solved.
func record() -> void:
	if playing or (_ko >= 0 and _buf.size() - _ko > AFTER):
		return
	var f: Array[Transform3D] = []
	for b in fighters:
		for s in b.segs:
			f.append(s.global_transform)
	_buf.append(f)
	if _ko < 0 and _buf.size() > KEEP:
		_buf.pop_front()


## Call from the knockout signal (before that tick is recorded).
func mark_ko() -> void:
	_ko = _buf.size()


func can_play() -> bool:
	return _ko > 0 and _buf.size() > _ko + 20


func start() -> void:
	playing = true
	_saved.clear()
	for b in fighters:
		for s in b.segs:
			_saved.append(s.transform)
		for rb in b.ragdoll:
			rb.freeze = true
	_t = maxf(_ko - BEFORE, 0)
	_end = mini(_ko + AFTER, _buf.size() - 1)
	_apply(_t)


## Advances playback by real seconds; returns false once it has reached the end.
func step(real_dt: float) -> bool:
	var ramp := lerpf(0.2, 0.75, clampf(absf(_t - _ko) / 24.0, 0.0, 1.0))
	_t = minf(_t + real_dt * 60.0 * ramp, _end)
	_apply(_t)
	return _t < _end


## Back to the live state: bones where they were, ragdoll awake again.
func stop() -> void:
	var k := 0
	for b in fighters:
		for s in b.segs:
			s.transform = _saved[k]
			k += 1
		for rb in b.ragdoll:
			rb.freeze = false
	playing = false


## Recorded world position of one fighter's bone at the knockout tick (offset in ticks).
func seg_pos(fighter: int, seg: int, offset := 0.0) -> Vector3:
	var i := clampi(int(_ko + offset), 0, _buf.size() - 1)
	return (_buf[i][fighter * Boxer.SEG_COUNT + seg] as Transform3D).origin


func progress() -> float:
	return _t - _ko


func _apply(t: float) -> void:
	var i := int(t)
	var j := mini(i + 1, _buf.size() - 1)
	var w := t - i
	var a: Array = _buf[i]
	var b: Array = _buf[j]
	var k := 0
	for f in fighters:
		for s in f.segs:
			s.global_transform = (a[k] as Transform3D).interpolate_with(b[k], w)
			k += 1
