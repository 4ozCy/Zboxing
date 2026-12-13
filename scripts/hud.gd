class_name Hud
extends CanvasLayer
## Fight HUD: slanted health bars with damage trails, stamina, round clock, call-outs
## ("COUNTER!", "K.O."), a hurt vignette, a knockout flash and chromatic pulse, replay
## letterbox, touch controls and the result card.

signal rematch_pressed

const VIGNETTE := """
shader_type canvas_item;
uniform float hurt = 0.0;
void fragment() {
	vec2 uv = (UV - 0.5) * vec2(1.7, 1.0);
	float v = smoothstep(0.42, 1.05, length(uv));
	COLOR = vec4(mix(vec3(0.0), vec3(0.55, 0.0, 0.02), hurt), v * (0.55 + hurt * 0.45));
}
"""

## Full-screen pass over the 3D view for the knockout: white flash, colour split, desaturation.
const POST := """
shader_type canvas_item;
uniform sampler2D screen : hint_screen_texture, filter_linear;
uniform float flash = 0.0;
uniform float split = 0.0;
uniform float desat = 0.0;
void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 d = (uv - 0.5) * split * 0.018;
	vec3 c = vec3(texture(screen, uv + d).r, texture(screen, uv).g, texture(screen, uv - d).b);
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	c = mix(c, vec3(l) * vec3(1.06, 0.98, 0.9), desat);
	c = mix(c, vec3(1.0), flash);
	COLOR = vec4(c, 1.0);
}
"""

var font: SystemFont
var root: Control
var p_health: HudBar
var p_stam: HudBar
var c_health: HudBar
var c_stam: HudBar
var p_name: Label
var c_name: Label
var clock: Label
var round_label: Label
var big: Label
var sub: Label
var pops: Array[Label] = []
var hint: Label
var vignette: ColorRect
var touch: Node2D
var stick: VirtualStick
var result_panel: PanelContainer
var result_title: Label
var result_sub: Label
var post: ColorRect
var bars: Array[ColorRect] = []
var replay_label: Label
var controls_on := true
var _post := {flash = 0.0, split = 0.0, desat = 0.0}
var _hurt := 0.0
var _buttons: Array = []
var _grapple_labels := false
var show_touch := false


func _ready() -> void:
	layer = 5
	font = SystemFont.new()
	font.font_names = PackedStringArray(["Impact", "Anton", "Bebas Neue", "Arial Black", "Roboto Condensed", "Roboto", "sans-serif"])
	font.font_weight = 800
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	post = ColorRect.new()
	post.set_anchors_preset(Control.PRESET_FULL_RECT)
	post.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pm := ShaderMaterial.new()
	var ps := Shader.new()
	ps.code = POST
	pm.shader = ps
	post.material = pm
	post.visible = false  # the screen copy costs a pass on phones; only on while pulsing
	root.add_child(post)

	vignette = ColorRect.new()
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vm := ShaderMaterial.new()
	var vs := Shader.new()
	vs.code = VIGNETTE
	vm.shader = vs
	vignette.material = vm
	root.add_child(vignette)

	p_health = _bar(Color(0.95, 0.22, 0.12), false)
	c_health = _bar(Color(0.2, 0.5, 1.0), true)
	p_stam = _bar(Color(1.0, 0.78, 0.2), false)
	c_stam = _bar(Color(1.0, 0.78, 0.2), true)
	p_name = _label(26, HORIZONTAL_ALIGNMENT_LEFT)
	c_name = _label(26, HORIZONTAL_ALIGNMENT_RIGHT)
	clock = _label(40, HORIZONTAL_ALIGNMENT_CENTER)
	round_label = _label(18, HORIZONTAL_ALIGNMENT_CENTER)
	round_label.text = "ROUND 1"
	big = _label(120, HORIZONTAL_ALIGNMENT_CENTER)
	big.modulate.a = 0.0
	sub = _label(34, HORIZONTAL_ALIGNMENT_CENTER)
	sub.modulate.a = 0.0
	for i in 2:
		var pl := _label(40, HORIZONTAL_ALIGNMENT_CENTER)
		pl.modulate.a = 0.0
		pops.append(pl)
	hint = _label(16, HORIZONTAL_ALIGNMENT_CENTER)
	hint.text = "WASD move   J jab   K cross   L hook   I uppercut   U leg kick   O kick   G grab+J/K/L slam/throw/choke   SPACE block   Q/E slip   F body"
	hint.modulate = Color(1, 1, 1, 0.55)

	stick = VirtualStick.new()
	stick.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(stick)
	touch = Node2D.new()
	add_child(touch)
	for b in [["jab", "JAB", 58.0], ["cross", "CROSS", 58.0], ["hook", "HOOK", 58.0],
			["uppercut", "UPPER", 58.0], ["block", "BLOCK", 68.0], ["body", "BODY", 44.0],
			["slip_left", "◀ SLIP", 44.0], ["slip_right", "SLIP ▶", 44.0],
			["high_kick", "KICK", 50.0], ["leg_kick", "LOW KICK", 50.0], ["grab", "GRAB", 50.0]]:
		_buttons.append(_touch_button(b[0], b[1], b[2]))
	for i in 2:
		var bar := ColorRect.new()
		bar.color = Color.BLACK
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.visible = false
		root.add_child(bar)
		bars.append(bar)
	replay_label = _label(30, HORIZONTAL_ALIGNMENT_LEFT)
	replay_label.text = "●  REPLAY"
	replay_label.modulate = Color(1.0, 0.25, 0.2)
	replay_label.visible = false

	result_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.035, 0.06, 0.88)
	sb.border_color = Color(0.9, 0.7, 0.25)
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 40
	sb.content_margin_right = 40
	sb.content_margin_top = 26
	sb.content_margin_bottom = 26
	result_panel.add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	result_panel.add_child(vb)
	result_title = _label(64, HORIZONTAL_ALIGNMENT_CENTER, vb)
	result_sub = _label(22, HORIZONTAL_ALIGNMENT_CENTER, vb)
	var btn := Button.new()
	btn.text = "REMATCH"
	btn.add_theme_font_override("font", font)
	btn.add_theme_font_size_override("font_size", 34)
	btn.custom_minimum_size = Vector2(300, 74)
	var bs := StyleBoxFlat.new()
	bs.bg_color = Color(0.8, 0.1, 0.12)
	bs.set_corner_radius_all(10)
	btn.add_theme_stylebox_override("normal", bs)
	var bh := bs.duplicate() as StyleBoxFlat
	bh.bg_color = Color(0.95, 0.2, 0.2)
	btn.add_theme_stylebox_override("hover", bh)
	btn.add_theme_stylebox_override("pressed", bh)
	btn.pressed.connect(func() -> void: rematch_pressed.emit())
	btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vb.add_child(btn)
	result_panel.visible = false
	root.add_child(result_panel)

	show_touch = DisplayServer.is_touchscreen_available() or OS.has_feature("mobile")
	get_viewport().size_changed.connect(_layout)
	_layout()


func set_names(a: String, b: String) -> void:
	p_name.text = a
	c_name.text = b


func set_touch_visible(on: bool) -> void:
	show_touch = on
	_layout()


func update_fighters(player: Boxer, cpu: Boxer, real_dt: float) -> void:
	p_health.set_value(player.health / 100.0)
	c_health.set_value(cpu.health / 100.0)
	p_stam.set_value(player.stamina / 100.0)
	c_stam.set_value(cpu.stamina / 100.0)
	_hurt = maxf(_hurt - real_dt * 1.8, 0.0)
	var low := clampf((30.0 - player.health) / 30.0, 0.0, 1.0)
	var pulse := low * (0.25 + 0.15 * sin(Time.get_ticks_msec() * 0.008))
	(vignette.material as ShaderMaterial).set_shader_parameter("hurt", maxf(_hurt, pulse))


func set_clock(seconds: float) -> void:
	var s := int(ceil(maxf(seconds, 0.0)))
	clock.text = "%d:%02d" % [s / 60, s % 60]
	clock.modulate = Color(1, 0.35, 0.3) if s <= 10 else Color.WHITE


func hurt_flash(amount: float) -> void:
	_hurt = clampf(_hurt + amount, 0.0, 1.0)


## Big centre call-out ("ROUND 1", "FIGHT!", "K.O.").
func announce(text: String, color := Color.WHITE, hold := 1.0, subtext := "") -> void:
	big.text = text
	big.modulate = color
	big.pivot_offset = big.size * 0.5
	big.scale = Vector2.ONE * 1.6
	var tw := create_tween().set_ignore_time_scale(true)
	tw.tween_property(big, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(big, "modulate:a", 1.0, 0.12)
	tw.tween_interval(hold)
	tw.tween_property(big, "modulate:a", 0.0, 0.3)
	sub.text = subtext
	if subtext != "":
		var t2 := create_tween().set_ignore_time_scale(true)
		t2.tween_property(sub, "modulate:a", 1.0, 0.2)
		t2.tween_interval(hold)
		t2.tween_property(sub, "modulate:a", 0.0, 0.3)


## Small call-out over one fighter's side (0 = player, 1 = cpu).
func pop(side: int, text: String, color: Color) -> void:
	var l := pops[side]
	l.text = text
	l.modulate = color
	l.pivot_offset = l.size * 0.5
	l.scale = Vector2.ONE * 1.4
	var tw := create_tween().set_ignore_time_scale(true)
	tw.tween_property(l, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_interval(0.6)
	tw.tween_property(l, "modulate:a", 0.0, 0.35)


func show_result(title: String, subtitle: String, color: Color) -> void:
	result_title.text = title
	result_title.modulate = color
	result_sub.text = subtitle
	result_panel.visible = true
	result_panel.modulate.a = 0.0
	_layout()
	create_tween().set_ignore_time_scale(true).tween_property(result_panel, "modulate:a", 1.0, 0.4)
	touch.visible = false
	stick.visible = false


## While the player holds a clinch, JAB / CROSS / HOOK read SLAM / THROW / CHOKE.
func set_grapple(on: bool) -> void:
	if on == _grapple_labels:
		return
	_grapple_labels = on
	var names := ["SLAM", "THROW", "CHOKE"] if on else ["JAB", "CROSS", "HOOK"]
	for i in 3:
		(_buttons[i].get_child(0) as Label).text = names[i]


func set_controls(on: bool) -> void:
	controls_on = on
	_layout()


func _post_param(v: float, name: String) -> void:
	_post[name] = v
	(post.material as ShaderMaterial).set_shader_parameter(name, v)
	post.visible = _post.values().max() > 0.001


## Knockout hit: white flash, a colour split that lingers, and the colour draining out.
func ko_pulse() -> void:
	var tw := create_tween().set_ignore_time_scale(true).set_parallel(true)
	tw.tween_method(_post_param.bind("flash"), 0.85, 0.0, 0.45).set_ease(Tween.EASE_OUT)
	tw.tween_method(_post_param.bind("split"), 1.0, 0.2, 1.6).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tw.tween_method(_post_param.bind("desat"), 0.75, 0.25, 2.4).set_ease(Tween.EASE_OUT)


func clear_post() -> void:
	var tw := create_tween().set_ignore_time_scale(true).set_parallel(true)
	for k in _post:
		tw.tween_method(_post_param.bind(k), _post[k], 0.0, 0.5)


## Cinema bars and a REPLAY tag (with a film look) while the knockout replays.
func show_replay(on: bool) -> void:
	replay_label.visible = on
	for n in [p_health, c_health, p_stam, c_stam, p_name, c_name, clock, round_label, pops[0], pops[1]]:
		n.visible = not on
	var h := get_viewport().get_visible_rect().size.y * 0.1
	for i in 2:
		bars[i].visible = true
		var tw := create_tween().set_ignore_time_scale(true)
		tw.tween_property(bars[i], "size:y", h if on else 0.0, 0.3).set_trans(Tween.TRANS_CUBIC)
		if i == 1:
			tw.parallel().tween_property(bars[i], "position:y", get_viewport().get_visible_rect().size.y - (h if on else 0.0), 0.3).set_trans(Tween.TRANS_CUBIC)
	if on:
		var tw := create_tween().set_ignore_time_scale(true).set_parallel(true)
		tw.tween_method(_post_param.bind("desat"), 0.0, 0.45, 0.3)
		tw.tween_method(_post_param.bind("split"), 0.0, 0.25, 0.3)
	else:
		clear_post()


func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var w := vp.x
	var h := vp.y
	var bar_w := minf(w * 0.34, 470.0)
	p_health.position = Vector2(28, 54)
	p_health.size = Vector2(bar_w, 26)
	c_health.position = Vector2(w - 28 - bar_w, 54)
	c_health.size = Vector2(bar_w, 26)
	p_stam.position = Vector2(28, 86)
	p_stam.size = Vector2(bar_w * 0.7, 9)
	c_stam.position = Vector2(w - 28 - bar_w * 0.7, 86)
	c_stam.size = Vector2(bar_w * 0.7, 9)
	p_name.position = Vector2(32, 16)
	p_name.size = Vector2(bar_w, 34)
	c_name.position = Vector2(w - 32 - bar_w, 16)
	c_name.size = Vector2(bar_w, 34)
	clock.position = Vector2(w * 0.5 - 100, 26)
	clock.size = Vector2(200, 48)
	round_label.position = Vector2(w * 0.5 - 100, 8)
	round_label.size = Vector2(200, 22)
	big.position = Vector2(0, h * 0.28)
	big.size = Vector2(w, 140)
	sub.position = Vector2(0, h * 0.28 + 135)
	sub.size = Vector2(w, 44)
	pops[0].position = Vector2(w * 0.12, h * 0.2)
	pops[0].size = Vector2(w * 0.3, 50)
	pops[1].position = Vector2(w * 0.58, h * 0.2)
	pops[1].size = Vector2(w * 0.3, 50)
	hint.position = Vector2(0, h - 30)
	hint.size = Vector2(w, 24)
	hint.visible = not show_touch
	touch.visible = show_touch and controls_on and not result_panel.visible
	stick.visible = show_touch and controls_on and not result_panel.visible
	stick.set_rest(Vector2(190, h - 175))
	var spots := [Vector2(w - 390, h - 250), Vector2(w - 250, h - 300), Vector2(w - 405, h - 110),
		Vector2(w - 265, h - 155), Vector2(w - 110, h - 185), Vector2(w - 115, h - 345),
		Vector2(110, h - 380), Vector2(225, h - 380), Vector2(w - 535, h - 225), Vector2(w - 545, h - 90),
		Vector2(w - 410, h - 385)]
	for i in 2:
		bars[i].size.x = w
		if not bars[i].visible:
			bars[i].size.y = 0.0
	bars[0].position = Vector2.ZERO
	bars[1].position = Vector2(0, h - bars[1].size.y)
	replay_label.position = Vector2(48, h * 0.1 + 14)
	replay_label.size = Vector2(400, 40)
	for i in _buttons.size():
		var r: float = (_buttons[i].shape as CircleShape2D).radius
		_buttons[i].position = spots[i] - Vector2(r, r)
	if result_panel.visible:
		result_panel.reset_size()
		result_panel.position = (vp - result_panel.size) * 0.5 + Vector2(0, 40)


func _bar(color: Color, reversed: bool) -> HudBar:
	var b := HudBar.new()
	b.color = color
	b.reversed = reversed
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(b)
	return b


func _label(size: int, align: HorizontalAlignment, parent: Node = null) -> Label:
	var l := Label.new()
	var ls := LabelSettings.new()
	ls.font = font
	ls.font_size = size
	ls.outline_size = maxi(size / 9, 3)
	ls.outline_color = Color(0, 0, 0, 0.85)
	ls.shadow_size = maxi(size / 14, 2)
	ls.shadow_color = Color(0, 0, 0, 0.5)
	ls.shadow_offset = Vector2(2, 3)
	l.label_settings = ls
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	(parent if parent else root).add_child(l)
	return l


func _touch_button(action: String, text: String, radius: float) -> TouchScreenButton:
	var b := TouchScreenButton.new()
	b.action = action
	b.texture_normal = _circle(radius, Color(1, 1, 1, 0.16))
	b.texture_pressed = _circle(radius, Color(1, 0.4, 0.3, 0.5))
	var shape := CircleShape2D.new()
	shape.radius = radius
	b.shape = shape
	b.shape_centered = true
	b.passby_press = action == "block" or action == "body"
	touch.add_child(b)
	var l := Label.new()
	var ls := LabelSettings.new()
	ls.font = font
	ls.font_size = 22 if radius > 50.0 else 17
	ls.outline_size = 4
	ls.outline_color = Color(0, 0, 0, 0.7)
	l.label_settings = ls
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.size = Vector2(radius * 2.0, radius * 2.0)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(l)
	return b


## TouchScreenButton draws its texture from the top-left, so the node position is the
## button's top-left corner; _layout places centres, hence the offset here.
func _circle(radius: float, fill: Color) -> Texture2D:
	var t := GradientTexture2D.new()
	t.width = int(radius * 2.0)
	t.height = int(radius * 2.0)
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.88, 0.92, 0.98, 1.0])
	g.colors = PackedColorArray([fill, fill, Color(1, 1, 1, 0.55), Color(1, 1, 1, 0.4), Color(1, 1, 1, 0.0)])
	t.gradient = g
	return t
