extends Control
## Escolha de personagem: palco ao fundo, 4 cartões com moldura creme, etiqueta de papel com a função,
## nome na faixa preta, estilo, nível em palhetas e botão SELECIONAR em etiqueta de papel.

var cards := {}       # id -> PanelContainer (moldura)
var buttons := {}     # id -> Button (SELECIONAR)


## Palhetas de nível (cheias até o nível do personagem).
class Picks extends Control:
	var level := 3

	func _init() -> void:
		custom_minimum_size = Vector2(130, 26)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		for i in 5:
			var c := Vector2(size.x / 2.0 - 52 + i * 26, size.y / 2.0)
			var pts := PackedVector2Array()
			for k in 24:  # palheta: círculo achatado que afina embaixo
				var a := TAU * k / 24.0
				var r := 10.0 * (1.0 - 0.35 * maxf(0.0, sin(a)))
				pts.append(c + Vector2(cos(a) * r * 0.9, sin(a) * r * (1.25 if sin(a) > 0 else 0.85)))
			var fill := Color("#141210") if i < level else Color(0, 0, 0, 0)
			draw_colored_polygon(pts, fill)
			pts.append(pts[0])
			draw_polyline(pts, Color("#141210"), 2.0, true)


func _ready() -> void:
	var vp := get_viewport_rect().size
	var land := vp.x > vp.y
	var bg := TextureRect.new()
	bg.texture = Global.tex("res://art/stage/palco_horizontal.jpg" if land else "res://art/stage/palco_vertical.jpg")
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.modulate = Color(0.55, 0.5, 0.47)
	add_child(bg)
	var shade := ColorRect.new()
	shade.color = Color(0.05, 0.03, 0.02, 0.35)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	margin.add_theme_constant_override("margin_top", 24)
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10 if land else 16)
	margin.add_child(col)

	var top := HBoxContainer.new()
	col.add_child(top)
	var back: Button = Global.icon_button("close", 56)
	back.pressed.connect(_back)
	top.add_child(back)
	var logo := HBoxContainer.new()
	logo.alignment = BoxContainer.ALIGNMENT_CENTER
	logo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	logo.add_theme_constant_override("separation", 12)
	top.add_child(logo)
	for part in [["RIFF", Global.C_CREAM], ["RUSH", Global.C_RED]]:
		var l: Label = Global.make_label(part[0], 52 if land else 60, part[1], false, false, true)
		l.add_theme_constant_override("shadow_offset_y", 4)
		l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
		logo.add_child(l)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(56, 0)
	top.add_child(spacer)
	var sub := CenterContainer.new()
	sub.add_child(Global.make_paper_label("ESCOLHA SEU PERSONAGEM", 28 if land else 30, -2.0))
	col.add_child(sub)

	var grid := GridContainer.new()
	grid.columns = 4 if land else 2
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 14)
	grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(grid)
	var img_h := vp.y * (0.5 if land else 0.3)
	for id in Global.CHAR_ORDER:
		grid.add_child(_make_card(String(id), img_h))
	_refresh()


func _make_card(id: String, img_h: float) -> VBoxContainer:
	var info: Dictionary = Global.CHARACTERS[id]
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)

	var frame := PanelContainer.new()
	frame.custom_minimum_size = Vector2(0, img_h)
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(frame)
	cards[id] = frame

	var pic := TextureRect.new()
	pic.texture = Global.tex("res://art/cards/card_%s.jpg" % id)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(pic)

	var over := VBoxContainer.new()
	over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(over)
	var role := CenterContainer.new()
	role.mouse_filter = Control.MOUSE_FILTER_IGNORE
	role.add_child(Global.make_paper_label(String(info["role"]), 17, -1.5))
	over.add_child(role)
	var fill := Control.new()
	fill.size_flags_vertical = Control.SIZE_EXPAND_FILL
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	over.add_child(fill)
	var strip := PanelContainer.new()
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ssb := StyleBoxFlat.new()
	ssb.bg_color = Color(0.06, 0.05, 0.04, 0.88)
	ssb.set_content_margin_all(6)
	strip.add_theme_stylebox_override("panel", ssb)
	over.add_child(strip)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 0)
	strip.add_child(sv)
	sv.add_child(Global.make_label(String(info["name"]), 40, Global.C_CREAM, true, false, true))
	sv.add_child(Global.make_label(String(info["style"]), 17, Global.C_CREAM, true, false, true))
	var picks_bg := PanelContainer.new()
	var psb := StyleBoxFlat.new()
	psb.bg_color = Color(Global.C_CREAM, 0.85)
	psb.set_corner_radius_all(4)
	picks_bg.add_theme_stylebox_override("panel", psb)
	picks_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var picks := Picks.new()
	picks.level = int(info["level"])
	picks_bg.add_child(picks)
	var pc := CenterContainer.new()
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.add_child(picks_bg)
	sv.add_child(pc)

	# toque no cartão também seleciona
	frame.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.is_pressed():
			_choose(id))

	var b: Button = Global.make_button("SELECIONAR", 24, 58, "paper")
	b.pressed.connect(_choose.bind(id))
	box.add_child(b)
	buttons[id] = b
	return box


func _frame_box(selected: bool) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color("#141210")
	s.border_color = Global.C_AMBER if selected else Color("#D8CCB2")
	s.set_border_width_all(7 if selected else 5)
	s.set_corner_radius_all(10)
	s.shadow_color = Color(Global.C_AMBER, 0.45) if selected else Color(0, 0, 0, 0.5)
	s.shadow_size = 18 if selected else 8
	return s


func _refresh() -> void:
	for id in cards:
		var sel: bool = id == Global.character
		(cards[id] as PanelContainer).add_theme_stylebox_override("panel", _frame_box(sel))
		(buttons[id] as Button).text = "SELECIONADO" if sel else "SELECIONAR"


func _choose(id: String) -> void:
	Global.character = id
	Global.save_settings()
	Global.rumble(0.4, 0.2, 0.15)
	_refresh()
	var frame: PanelContainer = cards[id]
	frame.pivot_offset = frame.size / 2.0
	var tw := create_tween()
	tw.tween_property(frame, "scale", Vector2(1.05, 1.05), 0.08)
	tw.tween_property(frame, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK)
	tw.tween_interval(0.25)
	tw.tween_callback(_back)


func _back() -> void:
	Global.go_to("res://scenes/menu.tscn")


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_back()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_back()
		get_viewport().set_input_as_handled()
