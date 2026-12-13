class_name Controls
extends RefCounted
## Registers input actions in code: keyboard, gamepad (Android supports pads) and the
## touch buttons, which press the same actions.

const KEYS := {
	move_forward = [KEY_W, KEY_UP], move_back = [KEY_S, KEY_DOWN],
	move_left = [KEY_A, KEY_LEFT], move_right = [KEY_D, KEY_RIGHT],
	jab = [KEY_J], cross = [KEY_K], hook = [KEY_L], uppercut = [KEY_I],
	block = [KEY_SPACE], slip_left = [KEY_Q], slip_right = [KEY_E], body = [KEY_F],
	leg_kick = [KEY_U], high_kick = [KEY_O], grab = [KEY_G],
}
const PAD_BUTTONS := {
	jab = JOY_BUTTON_X, cross = JOY_BUTTON_Y, hook = JOY_BUTTON_B, uppercut = JOY_BUTTON_A,
	block = JOY_BUTTON_RIGHT_SHOULDER, body = JOY_BUTTON_LEFT_SHOULDER,
	leg_kick = JOY_BUTTON_DPAD_DOWN, high_kick = JOY_BUTTON_DPAD_UP, grab = JOY_BUTTON_DPAD_LEFT,
}
const PAD_AXES := {
	move_left = [JOY_AXIS_LEFT_X, -1.0], move_right = [JOY_AXIS_LEFT_X, 1.0],
	move_forward = [JOY_AXIS_LEFT_Y, -1.0], move_back = [JOY_AXIS_LEFT_Y, 1.0],
	slip_left = [JOY_AXIS_TRIGGER_LEFT, 1.0], slip_right = [JOY_AXIS_TRIGGER_RIGHT, 1.0],
}


static func setup() -> void:
	for action in KEYS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action, 0.25)
		for k in KEYS[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(action, ev)
		if PAD_BUTTONS.has(action):
			var jb := InputEventJoypadButton.new()
			jb.button_index = PAD_BUTTONS[action]
			InputMap.action_add_event(action, jb)
		if PAD_AXES.has(action):
			var ja := InputEventJoypadMotion.new()
			ja.axis = PAD_AXES[action][0]
			ja.axis_value = PAD_AXES[action][1]
			InputMap.action_add_event(action, ja)
