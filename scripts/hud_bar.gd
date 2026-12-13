class_name HudBar
extends Control
## Slanted health/stamina bar with a white damage trail that drains after a hit.

var value := 1.0
var trail := 1.0
var color := Color(0.9, 0.15, 0.15)
var reversed := false
var _hold := 0.0


func set_value(v: float) -> void:
	v = clampf(v, 0.0, 1.0)
	if v < value:
		_hold = 0.45
	value = v
	trail = maxf(trail, v)
	queue_redraw()


func _process(delta: float) -> void:
	var real := delta / maxf(Engine.time_scale, 0.01)
	if _hold > 0.0:
		_hold -= real
	elif trail > value:
		trail = maxf(value, trail - real * 0.5)
		queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	var slant := h * 0.6
	_quad(0.0, 1.0, w, h, slant, Color(0, 0, 0, 0.55))
	_quad(value, trail, w, h, slant, Color(1, 1, 1, 0.85))
	_quad(0.0, value, w, h, slant, color)
	_quad(0.0, value, w, h * 0.38, slant * 0.38, Color(1, 1, 1, 0.18))  # gloss


func _quad(a: float, b: float, w: float, h: float, slant: float, c: Color) -> void:
	if b <= a:
		return
	var x0 := a * (w - slant)
	var x1 := b * (w - slant)
	var pts := PackedVector2Array([Vector2(x0 + slant, 0), Vector2(x1 + slant, 0), Vector2(x1, h), Vector2(x0, h)])
	if reversed:
		for i in pts.size():
			pts[i].x = w - pts[i].x
	draw_colored_polygon(pts, c)
