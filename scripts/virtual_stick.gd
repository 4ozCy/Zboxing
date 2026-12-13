class_name VirtualStick
extends Control
## Fixed thumbstick in the bottom-left corner. A touch that starts on or near the base
## grabs it; the knob follows the thumb relative to the fixed base. Presses the move_*
## actions with analogue strength, so the fighter code sees it like a gamepad stick.

const RADIUS := 95.0

var _finger := -1
var _knob := Vector2.ZERO
var _rest := Vector2.ZERO


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree() and _finger != -1:
		_finger = -1  # hidden mid-drag: let go, or the move actions stay pressed
		_knob = Vector2.ZERO
		_apply()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed and _finger == -1 and st.position.distance_to(_rest) < RADIUS * 1.6:
			_finger = st.index
			_knob = (st.position - _rest).limit_length(RADIUS)
			_apply()
		elif not st.pressed and st.index == _finger:
			_finger = -1
			_knob = Vector2.ZERO
			_apply()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if sd.index == _finger:
			_knob = (sd.position - _rest).limit_length(RADIUS)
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
	var o := _rest
	draw_circle(o, RADIUS, Color(1, 1, 1, 0.08))
	draw_arc(o, RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.35), 3.0, true)
	draw_circle(o + _knob, 42.0, Color(1, 1, 1, 0.35 if _finger != -1 else 0.2))


func set_rest(p: Vector2) -> void:
	_rest = p
	queue_redraw()
