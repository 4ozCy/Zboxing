class_name VirtualStick
extends Control
## Floating thumbstick for the left half of the screen. Presses the move_* actions with
## analogue strength, so the boxer code sees it like a gamepad stick.

const RADIUS := 95.0

var _finger := -1
var _origin := Vector2.ZERO
var _knob := Vector2.ZERO
var _rest := Vector2.ZERO


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed and _finger == -1 and st.position.x < get_viewport_rect().size.x * 0.42 \
				and st.position.y > get_viewport_rect().size.y * 0.3:
			_finger = st.index
			_origin = st.position
			_knob = Vector2.ZERO
			_apply()
		elif not st.pressed and st.index == _finger:
			_finger = -1
			_knob = Vector2.ZERO
			_apply()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if sd.index == _finger:
			_knob = (sd.position - _origin).limit_length(RADIUS)
			_apply()


func _apply() -> void:
	var v := _knob / RADIUS
	_axis("move_right", v.x)
	_axis("move_left", -v.x)
	_axis("move_back", v.y)
	_axis("move_forward", -v.y)
	queue_redraw()


func _axis(action: String, amount: float) -> void:
	const DZ := 0.12
	if amount > DZ:
		Input.action_press(action, (amount - DZ) / (1.0 - DZ))
	else:
		Input.action_release(action)


func _draw() -> void:
	var o := _origin if _finger != -1 else _rest
	draw_circle(o, RADIUS, Color(1, 1, 1, 0.08))
	draw_arc(o, RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.35), 3.0, true)
	draw_circle(o + _knob, 42.0, Color(1, 1, 1, 0.35 if _finger != -1 else 0.2))


func set_rest(p: Vector2) -> void:
	_rest = p
	queue_redraw()
