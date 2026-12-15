extends Control
## Menu principal: fundo animado, busca, cartões de música com prévia de áudio,
## painel da música escolhida (dificuldade + TOCAR) e janela de ajustes.

var sync_host: LineEdit
var acct_label: Label
var acct_button: Button
var acct_nick_row: HBoxContainer
var acct_nick: LineEdit
var ranking_layer: Control
var sync_button: Button
var sync_bar: ProgressBar
var sync_label: Label
var syncer: SongSync
var song_list: VBoxContainer
var search: LineEdit
var count_label: Label
var logo: HBoxContainer
var toast: PanelContainer
var sort_mode := "az"
var waveform: Control
var sel_cover_box: Control
var sel_best_label: Label
var sel_avatar: TextureRect
var sel_char: Label
var card_group := ButtonGroup.new()
var cards: Array[Button] = []

var bottom_panel: PanelContainer
var side_hint: Control   ## aviso na coluna da direita (modo deitado) quando nada está escolhido
var sel_title: Label
var sel_artist: Label
var sel_best: Label
var diff_buttons := {}
var selected: Dictionary = {}

var settings_layer: Control
var settings_panel: PanelContainer
var offset_label: Label
var speed_label: Label
var joy_label: Label
var orient_button: Button
var fail_button: Button
var char_button: Button
var fx_button: Button
var joy_config_button: Button
var play_button: Button
var gear_button: Button
var capture_lane := -1          # >= 0 enquanto espera o botão de uma pista
var capture_used: Array[String] = []

var preview_players: Array[AudioStreamPlayer] = []
var preview_tween: Tween


func _ready() -> void:
	Global.scan_songs()
	_build()
	# o celular gira a tela depois que o menu já foi montado: remonta no formato certo
	get_viewport().size_changed.connect(_on_viewport_resized)
	if Global.reopen_settings:
		Global.reopen_settings = false
		_open_settings.call_deferred()
	get_tree().on_request_permissions_result.connect(_on_permission_result)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if settings_layer and settings_layer.visible:
			_close_settings()
		elif bottom_panel and bottom_panel.visible:
			_deselect()
		else:
			get_tree().quit()


## Controle no menu: Círculo volta, Options abre os ajustes, L1/R1 trocam a dificuldade.
func _unhandled_input(event: InputEvent) -> void:
	if capture_lane >= 0:
		return
	if event.is_action_pressed("ui_cancel"):
		if settings_layer.visible:
			_close_settings()
		elif bottom_panel.visible:
			_deselect()
		get_viewport().set_input_as_handled()
		return
	var jb := event as InputEventJoypadButton
	if jb == null or not jb.pressed:
		return
	if jb.button_index == JOY_BUTTON_START:
		if settings_layer.visible:
			_close_settings()
		else:
			_open_settings()
		get_viewport().set_input_as_handled()
	elif bottom_panel.visible and (jb.button_index == JOY_BUTTON_LEFT_SHOULDER or jb.button_index == JOY_BUTTON_RIGHT_SHOULDER):
		_cycle_difficulty(-1 if jb.button_index == JOY_BUTTON_LEFT_SHOULDER else 1)
		get_viewport().set_input_as_handled()


func _cycle_difficulty(direction: int) -> void:
	var diffs: Array = selected.get("difficulties", [])
	if diffs.is_empty():
		return
	var order: Array = Global.DIFF_ORDER.filter(func(x): return diffs.has(x))
	var i := order.find(Global.difficulty)
	if i < 0:
		i = order.size() - 1
	i = clampi(i + direction, 0, order.size() - 1)
	var d: String = order[i]
	for key in diff_buttons:
		(diff_buttons[key] as Button).set_pressed_no_signal(key == d)
	_on_difficulty(d)


## Captura do botão de cada pista (Ajustes > Configurar controle).
func _input(event: InputEvent) -> void:
	if capture_lane < 0:
		return
	var binding: String = Global.joy_binding_of(event)
	if binding == "":
		return
	get_viewport().set_input_as_handled()
	var jb := event as InputEventJoypadButton
	if jb:
		if not jb.pressed or jb.button_index == JOY_BUTTON_START:
			return  # Options fica reservado para pausar
	elif (event as InputEventJoypadMotion).axis_value < 0.6:
		return
	if capture_used.has(binding):
		return
	capture_used.append(binding)
	Global.joy_bindings[capture_lane] = binding
	Global.rumble(0.3, 0.0, 0.08)
	capture_lane += 1
	if capture_lane >= 5:
		capture_lane = -1
		Global.save_settings()
		joy_config_button.text = "Configurar botões"
	_refresh_labels()


func _start_capture() -> void:
	if not Global.has_joypad():
		joy_label.text = "Conecte o controle (Bluetooth ou cabo) e tente de novo."
		return
	capture_lane = 0
	capture_used.clear()
	joy_config_button.text = "Aperte os botões..."
	_refresh_labels()


func _reset_joy() -> void:
	capture_lane = -1
	Global.joy_bindings = Global.default_joy_bindings()
	Global.save_settings()
	joy_config_button.text = "Configurar botões"
	_refresh_labels()


func _on_permission_result(_permission: String, _granted: bool) -> void:
	Global.scan_songs()
	_fill_song_list()


# ================================================================ peças desenhadas

## Barrinhas de dificuldade do cartão (acende as dificuldades que a música tem).
class DiffBars extends Control:
	var has: Array = [false, false, false, false]

	func _init() -> void:
		custom_minimum_size = Vector2(46, 20)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var cols := [Color("#E8B030"), Color("#E8902A"), Color("#D9602A"), Color("#C8321F")]
		for i in 4:
			var h := 8.0 + i * 4.0
			var c: Color = cols[i] if has[i] else Color(1, 1, 1, 0.12)
			draw_rect(Rect2(size.x - 46 + i * 12, size.y - h, 8, h), c)


## Cinco estrelas douradas (as conquistadas acesas).
class StarRow extends Control:
	var count := 0

	func _init() -> void:
		custom_minimum_size = Vector2(84, 18)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		for i in 5:
			var c := Vector2(size.x - 84 + 8 + i * 17, size.y / 2.0)
			var pts := PackedVector2Array()
			for k in 10:
				var ang := -PI / 2.0 + k * PI / 5.0
				var r := 8.0 if k % 2 == 0 else 3.4
				pts.append(c + Vector2(cos(ang), sin(ang)) * r)
			draw_colored_polygon(pts, Color("#F2B53A") if i < count else Color(1, 1, 1, 0.15))


## Disco de vinil no lugar da capa quando a música não tem capa.
class Vinyl extends Control:
	var hue := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size / 2.0
		var r := minf(size.x, size.y) / 2.0
		draw_rect(Rect2(Vector2.ZERO, size), Color("#2A211C"))
		draw_circle(c, r * 0.92, Color("#0E0C0B"))
		for k in 4:
			draw_arc(c, r * (0.5 + k * 0.1), 0.0, TAU, 32, Color(1, 1, 1, 0.06), 1.0, true)
		draw_circle(c, r * 0.32, Color.from_hsv(hue, 0.6, 0.75))
		draw_circle(c, r * 0.06, Color("#0E0C0B"))


## Forma de onda decorativa da prévia; a parte já tocada fica âmbar.
class Waveform extends Control:
	var seed_value := 0
	var t := 0.0

	func _init() -> void:
		custom_minimum_size = Vector2(0, 40)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _process(delta: float) -> void:
		t += delta
		queue_redraw()

	func _draw() -> void:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value
		var n := 46
		var w := size.x / n
		var played := fposmod(t * 0.06, 1.0)
		for i in n:
			var h := (0.25 + 0.75 * rng.randf() * (0.6 + 0.4 * sin(i * 0.4))) * size.y
			var col := Color("#F2A33A") if float(i) / n < played else Color(0.93, 0.89, 0.81, 0.35)
			draw_rect(Rect2(i * w + 1, (size.y - h) / 2.0, maxf(w - 3, 2), h), col)


## Bolinhas coloridas em cima do botão de dificuldade.
class DiffDots extends Control:
	var lit := 1

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var cols := [Color("#3FBF4A"), Color("#F2C230"), Color("#F07A1A"), Color("#E0352B")]
		for i in 4:
			var c := Vector2(size.x / 2.0 - 21 + i * 14, 9)
			draw_circle(c, 4.0, cols[i] if i < lit else Color(1, 1, 1, 0.18))


# ================================================================ montagem

var built_land := false
var settings_scroll: ScrollContainer
var _rebuilding := false
var _resize_timer: Timer
var built_w := 0.0


func _vp_land() -> bool:
	var v := get_viewport_rect().size
	return v.x > v.y


## Ao girar, o celular passa por tamanhos intermediários: espera a tela parar de mudar
## e só então remonta o menu (se a largura ou o formato mudou de verdade).
## Só a altura mudando (teclado da busca) não remonta.
func _on_viewport_resized() -> void:
	_fit_settings()
	size = get_viewport_rect().size
	if _rebuilding:
		return
	if _resize_timer == null:
		_resize_timer = Timer.new()
		_resize_timer.one_shot = true
		_resize_timer.wait_time = 0.35
		_resize_timer.timeout.connect(_check_rebuild)
		add_child(_resize_timer)
	_resize_timer.start()


func _check_rebuild() -> void:
	var v := get_viewport_rect().size
	if _vp_land() == built_land and absf(v.x - built_w) < 4.0:
		return
	_rebuilding = true
	Global.reopen_settings = settings_layer != null and settings_layer.visible
	get_tree().reload_current_scene.call_deferred()


func _build() -> void:
	Global.add_backdrop(self)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	margin.add_theme_constant_override("margin_top", 30)
	add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	# deitado: lista à esquerda e a música escolhida numa coluna à direita (com rolagem),
	# assim o painel e o TOCAR sempre cabem na tela
	var side: VBoxContainer = null
	built_land = _vp_land()
	built_w = get_viewport_rect().size.x
	if built_land:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 22)
		margin.add_child(row)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(col)
		var side_scroll := ScrollContainer.new()
		side_scroll.custom_minimum_size.x = 560
		side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		row.add_child(side_scroll)
		side = VBoxContainer.new()
		side.custom_minimum_size.x = 540  # sem isso a coluna nasce com largura zero
		side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		side.size_flags_vertical = Control.SIZE_EXPAND_FILL
		side_scroll.add_child(side)
		side_hint = CenterContainer.new()
		side_hint.size_flags_vertical = Control.SIZE_EXPAND_FILL
		side_hint.custom_minimum_size.y = 600
		var hint_label: Label = Global.make_label("Escolha uma música\nna lista para tocar", 26, Global.C_MUTED, true, true)
		hint_label.custom_minimum_size.x = 480
		side_hint.add_child(hint_label)
		side.add_child(side_hint)
	else:
		margin.add_child(col)

	# Cabeçalho: logo RIFF (creme) RUSH (vermelho) + botões
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	col.add_child(header)
	logo = HBoxContainer.new()
	logo.add_theme_constant_override("separation", 10)
	logo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(logo)
	for part in [["RIFF", Global.C_CREAM], ["RUSH", Global.C_RED]]:
		var l: Label = Global.make_label(part[0], 64, part[1], false, false, true)
		l.add_theme_constant_override("shadow_offset_x", 3)
		l.add_theme_constant_override("shadow_offset_y", 4)
		l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
		logo.add_child(l)
	var band: Button = Global.icon_button("users", 60)
	band.tooltip_text = "Contra amigo"
	band.pressed.connect(func(): Global.go_to("res://scenes/lobby.tscn"))
	header.add_child(band)
	var gear: Button = Global.icon_button("sliders", 60)
	gear.tooltip_text = "Ajustes"
	gear_button = gear
	gear.pressed.connect(_open_settings)
	header.add_child(gear)

	# Busca
	search = LineEdit.new()
	search.placeholder_text = "Buscar música ou artista"
	search.custom_minimum_size.y = 62
	search.clear_button_enabled = true
	search.right_icon = Global.icon("search")
	search.add_theme_font_size_override("font_size", 24)
	search.add_theme_color_override("font_color", Global.C_CREAM)
	search.add_theme_color_override("font_placeholder_color", Global.C_MUTED)
	for sb_name in ["normal", "focus"]:
		var sb := Global.make_panel_box(Color("#1E1814"), Global.C_AMBER if sb_name == "focus" else Global.C_LEATHER_LINE, 2, 12)
		sb.set_content_margin_all(14)
		sb.shadow_size = 0
		search.add_theme_stylebox_override(sb_name, sb)
	search.text_changed.connect(_on_search)
	search.focus_mode = Control.FOCUS_CLICK  # o direcional do controle pula a busca
	col.add_child(search)

	# MÚSICAS + ordenação
	var sort_row := HBoxContainer.new()
	sort_row.add_theme_constant_override("separation", 8)
	col.add_child(sort_row)
	count_label = Global.make_label("MÚSICAS", 22, Global.C_MUTED, false, false, true)
	count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	count_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sort_row.add_child(count_label)
	var sort_group := ButtonGroup.new()
	for opt in [["A-Z", "az"], ["Artista", "artist"], ["Recorde", "best"]]:
		var sb: Button = Global.make_button(opt[0], 18, 46)
		sb.toggle_mode = true
		sb.button_group = sort_group
		sb.custom_minimum_size.x = 96
		sb.button_pressed = opt[1] == sort_mode
		sb.pressed.connect(_on_sort.bind(opt[1]))
		sort_row.add_child(sb)

	# Lista
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	col.add_child(scroll)
	song_list = VBoxContainer.new()
	song_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	song_list.add_theme_constant_override("separation", 10)
	scroll.add_child(song_list)

	_build_bottom_panel(side if side else col)
	_build_toast()
	_build_settings()
	_fill_song_list()


func _on_sort(mode: String) -> void:
	sort_mode = mode
	_fill_song_list()


func _build_toast() -> void:
	toast = PanelContainer.new()
	var sb := Global.make_panel_box(Color("#2A211C"), Global.C_LEATHER_LINE, 2, 22)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	toast.add_theme_stylebox_override("panel", sb)
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	toast.add_child(row)
	var ic := TextureRect.new()
	ic.texture = Global.icon("note")
	ic.custom_minimum_size = Vector2(24, 24)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(ic)
	row.add_child(Global.make_label("Toque numa música para ouvir a prévia", 20, Global.C_CREAM))
	toast.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	toast.grow_vertical = Control.GROW_DIRECTION_BEGIN
	toast.offset_bottom = -40
	add_child(toast)
	var tw := create_tween()
	tw.tween_interval(5.0)
	tw.tween_property(toast, "modulate:a", 0.0, 0.6)


func _build_bottom_panel(col: VBoxContainer) -> void:
	bottom_panel = PanelContainer.new()
	bottom_panel.add_theme_stylebox_override("panel", Global.leather_box())
	bottom_panel.visible = false
	col.add_child(bottom_panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	bottom_panel.add_child(box)
	var handle_box := CenterContainer.new()
	var handle := ColorRect.new()
	handle.color = Color(Global.C_CREAM, 0.25)
	handle.custom_minimum_size = Vector2(64, 5)
	handle_box.add_child(handle)
	box.add_child(handle_box)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	box.add_child(top)
	sel_cover_box = Control.new()
	sel_cover_box.custom_minimum_size = Vector2(78, 78)
	top.add_child(sel_cover_box)
	var names := VBoxContainer.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.alignment = BoxContainer.ALIGNMENT_CENTER
	names.add_theme_constant_override("separation", 0)
	top.add_child(names)
	sel_title = Global.make_label("", 40, Global.C_CREAM, false, false, true)
	sel_title.clip_text = true
	sel_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sel_title.custom_minimum_size.x = 10
	names.add_child(sel_title)
	sel_artist = Global.make_label("", 22, Global.C_MUTED)
	sel_artist.clip_text = true
	sel_artist.custom_minimum_size.x = 10
	names.add_child(sel_artist)
	var close: Button = Global.icon_button("close", 52)
	close.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	close.pressed.connect(_deselect)
	top.add_child(close)

	var wave_row := HBoxContainer.new()
	wave_row.add_theme_constant_override("separation", 10)
	box.add_child(wave_row)
	waveform = Waveform.new()
	waveform.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wave_row.add_child(waveform)
	wave_row.add_child(Global.make_label("prévia", 18, Global.C_MUTED))

	box.add_child(Global.make_label("DIFICULDADE", 20, Global.C_MUTED, false, false, true))
	var diff_row := HBoxContainer.new()
	diff_row.add_theme_constant_override("separation", 8)
	var group := ButtonGroup.new()
	var lit := 1
	for d in Global.DIFF_ORDER:
		var b: Button = Global.make_button(Global.DIFF_LABELS[d], 21, 70)
		b.toggle_mode = true
		b.button_group = group
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_stylebox_override("normal", _diff_box(Global.C_LEATHER))
		b.add_theme_stylebox_override("hover", _diff_box(Color("#3A2E26")))
		b.add_theme_stylebox_override("disabled", _diff_box(Color("#1E1814")))
		b.pressed.connect(_on_difficulty.bind(d))
		var dots := DiffDots.new()
		dots.lit = lit
		dots.set_anchors_preset(Control.PRESET_FULL_RECT)
		b.add_child(dots)
		lit += 1
		diff_row.add_child(b)
		diff_buttons[d] = b
	box.add_child(diff_row)

	var rec_row := HBoxContainer.new()
	rec_row.add_theme_constant_override("separation", 8)
	box.add_child(rec_row)
	sel_best_label = Global.make_label("", 21, Global.C_CREAM)
	sel_best_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rec_row.add_child(sel_best_label)
	sel_best = Global.make_label("", 26, Global.C_AMBER, false, false, true)
	rec_row.add_child(sel_best)
	var rank_btn: Button = Global.make_button("Ranking", 20, 52)
	rank_btn.custom_minimum_size.x = 120
	rank_btn.pressed.connect(_show_ranking)
	rec_row.add_child(rank_btn)

	var char_row := HBoxContainer.new()
	char_row.add_theme_constant_override("separation", 12)
	box.add_child(char_row)
	sel_avatar = TextureRect.new()
	sel_avatar.custom_minimum_size = Vector2(48, 48)
	sel_avatar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	sel_avatar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	char_row.add_child(sel_avatar)
	sel_char = Global.make_label("", 22, Global.C_CREAM)
	sel_char.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sel_char.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	char_row.add_child(sel_char)
	var swap: Button = Global.make_button("Trocar", 20, 48)
	swap.custom_minimum_size.x = 110
	swap.pressed.connect(func(): Global.go_to("res://scenes/characters.tscn"))
	char_row.add_child(swap)

	var play: Button = Global.make_button("TOCAR", 44, 92, "brick")
	play.icon = Global.icon("play")
	play.add_theme_constant_override("icon_max_width", 34)
	play.pressed.connect(_on_play)
	play_button = play
	box.add_child(play)


func _diff_box(c: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = c
	s.border_color = Global.C_LEATHER_LINE
	s.set_border_width_all(2)
	s.set_corner_radius_all(10)
	s.content_margin_top = 22
	s.content_margin_bottom = 6
	return s


func _build_settings() -> void:
	settings_layer = Control.new()
	settings_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	settings_layer.visible = false
	add_child(settings_layer)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.7)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.is_pressed():
			_close_settings())
	settings_layer.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	settings_layer.add_child(center)

	var panel := PanelContainer.new()
	settings_panel = panel
	panel.custom_minimum_size = Vector2(600, 0)
	panel.add_theme_stylebox_override("panel", Global.leather_box())
	center.add_child(panel)
	# rola quando não cabe na tela (deitado, ou com tudo aberto)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	settings_scroll = scroll
	_fit_settings()
	panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	var tbox := CenterContainer.new()
	tbox.add_child(Global.make_paper_label("AJUSTES", 40, -2.0))
	box.add_child(tbox)

	offset_label = Global.make_label("", 24, Global.C_CREAM, true)
	box.add_child(_stepper_row(offset_label, _change_offset))
	box.add_child(Global.make_label(
		"Se você sente que acerta atrasado, aumente o atraso. Fones Bluetooth precisam de bem mais.",
		18, Global.C_MUTED, true, true))
	speed_label = Global.make_label("", 24, Global.C_CREAM, true)
	box.add_child(_stepper_row(speed_label, _change_speed))

	var toggles := HBoxContainer.new()
	toggles.add_theme_constant_override("separation", 8)
	orient_button = Global.make_button("", 22, 64)
	orient_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	orient_button.pressed.connect(_toggle_orientation)
	toggles.add_child(orient_button)
	fail_button = Global.make_button("", 22, 64)
	fail_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fail_button.pressed.connect(_toggle_fail)
	toggles.add_child(fail_button)
	box.add_child(toggles)
	var toggles2 := HBoxContainer.new()
	toggles2.add_theme_constant_override("separation", 8)
	char_button = Global.make_button("", 22, 64)
	char_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	char_button.pressed.connect(_toggle_character)
	toggles2.add_child(char_button)
	fx_button = Global.make_button("", 22, 64)
	fx_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fx_button.pressed.connect(_toggle_fx)
	toggles2.add_child(fx_button)
	box.add_child(toggles2)

	box.add_child(Global.make_label("CONTROLE (PS5 OU OUTRO)", 26, Global.C_AMBER, true, false, true))
	joy_label = Global.make_label("", 21, Global.C_CREAM, true, true)
	box.add_child(joy_label)
	var joy_row := HBoxContainer.new()
	joy_row.add_theme_constant_override("separation", 8)
	joy_config_button = Global.make_button("Configurar botões", 22, 64)
	joy_config_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	joy_config_button.pressed.connect(_start_capture)
	joy_row.add_child(joy_config_button)
	var reset: Button = Global.make_button("Padrão", 22, 64)
	reset.pressed.connect(_reset_joy)
	joy_row.add_child(reset)
	box.add_child(joy_row)

	# ---- conta (Supabase + Google): opcional, sem ela o jogo funciona offline
	box.add_child(Global.make_label("CONTA", 26, Global.C_AMBER, true, false, true))
	acct_label = Global.make_label("", 20, Global.C_CREAM, true, true)
	box.add_child(acct_label)
	acct_nick_row = HBoxContainer.new()
	acct_nick_row.add_theme_constant_override("separation", 8)
	acct_nick = LineEdit.new()
	acct_nick.max_length = 20
	acct_nick.placeholder_text = "Seu apelido no ranking"
	acct_nick.custom_minimum_size = Vector2(0, 60)
	acct_nick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	acct_nick.add_theme_font_size_override("font_size", 22)
	acct_nick.add_theme_font_override("font", Global.ui_font)
	acct_nick.add_theme_color_override("font_color", Global.C_CREAM)
	acct_nick_row.add_child(acct_nick)
	var nick_save: Button = Global.make_button("Salvar", 22, 60)
	nick_save.pressed.connect(func():
		acct_label.text = "Salvando..."
		var ok: bool = await Global.account.set_nickname(acct_nick.text)
		acct_label.text = "Apelido salvo!" if ok else "Apelido precisa ter de 2 a 20 letras.")
	acct_nick_row.add_child(nick_save)
	box.add_child(acct_nick_row)
	acct_button = Global.make_button("Entrar com Google", 24, 64, "brick")
	acct_button.pressed.connect(_account_pressed)
	box.add_child(acct_button)
	box.add_child(Global.make_label("A conta guarda só seu apelido, recordes e estrelas. Músicas e charts nunca saem do aparelho.",
		16, Global.C_MUTED, true, true))
	Global.account.changed.connect(_refresh_account)
	Global.account.login_status.connect(func(t: String):
		if t != "":
			acct_label.text = t
		_refresh_account(false))
	_refresh_account()

	# ---- músicas vindas do PC (servidor_celular no PC, Wi-Fi ou Tailscale)
	box.add_child(Global.make_label("SERVIDOR DE MÚSICAS", 26, Global.C_AMBER, true, false, true))
	box.add_child(Global.make_label("O Riff Rush não fornece músicas. Use as suas: coloque o endereço do seu servidor ou site de músicas (com o índice musicas.json) e escolha o que baixar. Você é responsável pelo conteúdo que adiciona.",
		16, Global.C_MUTED, true, true))
	sync_host = LineEdit.new()
	sync_host.text = Global.songs_host
	sync_host.placeholder_text = "192.168.0.10:8000 ou https://seusite.com/musicas"
	sync_host.custom_minimum_size = Vector2(0, 60)
	sync_host.add_theme_font_size_override("font_size", 22)
	sync_host.add_theme_font_override("font", Global.ui_font)
	sync_host.add_theme_color_override("font_color", Global.C_CREAM)
	sync_host.add_theme_color_override("font_placeholder_color", Global.C_MUTED)
	var field := StyleBoxFlat.new()
	field.bg_color = Color(0.08, 0.06, 0.05)
	field.border_color = Global.C_LEATHER_LINE
	field.set_border_width_all(2)
	field.set_corner_radius_all(8)
	field.content_margin_left = 14
	field.content_margin_right = 14
	sync_host.add_theme_stylebox_override("normal", field)
	sync_host.add_theme_stylebox_override("focus", field)
	box.add_child(sync_host)
	var sync_row := HBoxContainer.new()
	sync_row.add_theme_constant_override("separation", 8)
	var find_btn: Button = Global.make_button("Procurar no Wi-Fi", 22, 64)
	find_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	find_btn.pressed.connect(_sync_discover)
	sync_row.add_child(find_btn)
	sync_button = Global.make_button("Escolher músicas", 22, 64, "brick")
	sync_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sync_button.pressed.connect(_sync_start)
	sync_row.add_child(sync_button)
	box.add_child(sync_row)
	sync_bar = ProgressBar.new()
	sync_bar.custom_minimum_size = Vector2(0, 10)
	sync_bar.show_percentage = false
	sync_bar.max_value = 1.0
	sync_bar.visible = false
	var bar_bg := StyleBoxFlat.new()
	bar_bg.bg_color = Color(0, 0, 0, 0.5)
	bar_bg.set_corner_radius_all(5)
	var bar_fg := StyleBoxFlat.new()
	bar_fg.bg_color = Global.C_AMBER
	bar_fg.set_corner_radius_all(5)
	sync_bar.add_theme_stylebox_override("background", bar_bg)
	sync_bar.add_theme_stylebox_override("fill", bar_fg)
	box.add_child(sync_bar)
	sync_label = Global.make_label("Coloque o endereço e toque em Escolher músicas.",
		17, Global.C_MUTED, true, true)
	box.add_child(sync_label)
	syncer = SongSync.new()
	add_child(syncer)
	syncer.status.connect(_sync_status)
	syncer.done.connect(_sync_done)

	var close: Button = Global.make_button("FECHAR", 28, 72, "brick")
	close.pressed.connect(_close_settings)
	box.add_child(close)
	_refresh_labels()


func _stepper_row(label: Label, on_change: Callable) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var minus: Button = Global.make_button("-", 32, 64)
	minus.custom_minimum_size.x = 90
	minus.pressed.connect(on_change.bind(-1))
	var plus: Button = Global.make_button("+", 32, 64)
	plus.custom_minimum_size.x = 90
	plus.pressed.connect(on_change.bind(1))
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(minus)
	row.add_child(label)
	row.add_child(plus)
	return row


func _flat(c: Color, radius: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = c
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(12)
	return s


# ================================================================ lista de músicas

func _sorted_songs() -> Array:
	var list := Global.songs.duplicate()
	match sort_mode:
		"artist":
			list.sort_custom(func(a, b):
				var aa := (String(a["artist"]) + " " + String(a["name"])).to_lower()
				var bb := (String(b["artist"]) + " " + String(b["name"])).to_lower()
				return aa.naturalnocasecmp_to(bb) < 0)
		"best":
			list.sort_custom(func(a, b):
				return Global.get_best(a["chart"], Global.difficulty) > Global.get_best(b["chart"], Global.difficulty))
	return list


func _fill_song_list() -> void:
	for c in song_list.get_children():
		c.queue_free()
	cards.clear()
	if Global.songs.is_empty():
		song_list.add_child(Global.make_label(
			"Nenhuma música no aparelho ainda.\nNo PC, abra o servidor_celular e aqui vá em Ajustes → Baixar músicas do PC.",
			22, Global.C_MUTED, true, true))
		return
	var i := 0
	for s in _sorted_songs():
		var card := _make_card(s, i)
		song_list.add_child(card)
		cards.append(card)
		Global.pop_in(card, minf(i * 0.03, 0.5), 0.95)
		i += 1
	_on_search(search.text)
	if Global.has_joypad() and not cards.is_empty():
		cards[0].grab_focus.call_deferred()


func _cover_node(song: Dictionary, size: float, idx: int) -> Control:
	var t := Global.cover_texture(song)
	if t:
		var tr := TextureRect.new()
		tr.texture = t
		tr.custom_minimum_size = Vector2(size, size)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return tr
	var v := Vinyl.new()
	v.hue = fposmod(idx * 0.13, 1.0)
	v.custom_minimum_size = Vector2(size, size)
	return v


func _make_card(song: Dictionary, idx: int) -> Button:
	var card := Button.new()
	card.custom_minimum_size = Vector2(0, 96)
	card.toggle_mode = true
	card.button_group = card_group
	card.mouse_filter = Control.MOUSE_FILTER_PASS   # deixa o ScrollContainer rolar com o dedo
	card.add_theme_stylebox_override("focus", Global.focus_box)
	card.add_theme_stylebox_override("normal", _card_box(Color("#221B17"), Global.C_LEATHER_LINE))
	card.add_theme_stylebox_override("hover", _card_box(Color("#2A211C"), Global.C_LEATHER_LINE))
	card.add_theme_stylebox_override("pressed", _card_box(Color("#30251E"), Global.C_AMBER))
	card.add_theme_stylebox_override("hover_pressed", _card_box(Color("#30251E"), Global.C_AMBER))
	card.add_theme_stylebox_override("disabled", _card_box(Color("#181310"), Global.C_LEATHER_LINE))
	card.set_meta("search", (String(song["name"]) + " " + String(song["artist"])).to_lower())

	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 10
	row.offset_right = -14
	row.offset_top = 9
	row.offset_bottom = -9
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 14)
	card.add_child(row)
	row.add_child(_cover_node(song, 78, idx))

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_theme_constant_override("separation", 0)
	row.add_child(info)
	var title: Label = Global.make_label(String(song["name"]), 27, Global.C_CREAM)
	title.add_theme_font_override("font", Global.ui_bold)
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.custom_minimum_size.x = 10
	info.add_child(title)
	var artist_text: String = song["artist"]
	if song["needs_convert"]:
		artist_text = "converta o áudio .opus para .ogg"
	var artist: Label = Global.make_label(artist_text if artist_text != "" else "Artista desconhecido", 20, Global.C_MUTED)
	artist.clip_text = true
	artist.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	artist.custom_minimum_size.x = 10
	info.add_child(artist)

	var right := VBoxContainer.new()
	right.alignment = BoxContainer.ALIGNMENT_CENTER
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_theme_constant_override("separation", 8)
	row.add_child(right)
	var bars := DiffBars.new()
	var diffs: Array = song["difficulties"]
	for k in 4:
		bars.has[k] = diffs.has(Global.DIFF_ORDER[k])
	right.add_child(bars)
	var stars: int = Global.get_best_stars(song["chart"], Global.difficulty)
	if stars >= 0:
		var sr := StarRow.new()
		sr.count = stars
		right.add_child(sr)
	else:
		var badge_box := HBoxContainer.new()
		badge_box.alignment = BoxContainer.ALIGNMENT_END
		badge_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var badge: Label = Global.make_label("NOVA", 16, Global.C_CREAM, false, false, true)
		var bsb := StyleBoxFlat.new()
		bsb.bg_color = Global.C_BRICK
		bsb.set_corner_radius_all(6)
		bsb.content_margin_left = 8
		bsb.content_margin_right = 8
		bsb.content_margin_top = 1
		bsb.content_margin_bottom = 1
		badge.add_theme_stylebox_override("normal", bsb)
		badge_box.add_child(badge)
		right.add_child(badge_box)

	card.disabled = bool(song["needs_convert"])
	card.pressed.connect(_select.bind(song))
	return card


func _card_box(bg: Color, border: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(2)
	s.set_corner_radius_all(12)
	s.shadow_color = Color(0, 0, 0, 0.35)
	s.shadow_size = 4
	s.shadow_offset = Vector2(0, 3)
	return s


func _on_search(text: String) -> void:
	var q := text.strip_edges().to_lower()
	var shown := 0
	for c in cards:
		var ok := q == "" or String(c.get_meta("search")).contains(q)
		c.visible = ok
		if ok:
			shown += 1
	count_label.text = "MÚSICAS (%d)" % shown


# ================================================================ seleção

func _select(song: Dictionary) -> void:
	selected = song
	sel_title.text = String(song["name"])
	sel_artist.text = String(song["artist"])
	for c in sel_cover_box.get_children():
		c.queue_free()
	var cov := _cover_node(song, 78, song_list.get_child_count())
	cov.set_anchors_preset(Control.PRESET_FULL_RECT)
	sel_cover_box.add_child(cov)
	waveform.set("seed_value", String(song["name"]).hash())
	waveform.set("t", 0.0)
	var cid: String = Global.character
	sel_avatar.texture = Global.tex("res://art/cards/card_%s.jpg" % cid)
	sel_char.text = "Tocando com %s" % String(Global.CHARACTERS[cid]["name"])
	if toast:
		toast.visible = false
	var diffs: Array = song["difficulties"]
	var chosen: String = Global.difficulty
	if not diffs.has(chosen):
		chosen = String(diffs[diffs.size() - 1])
	for d in Global.DIFF_ORDER:
		var b: Button = diff_buttons[d]
		b.disabled = not diffs.has(d)
		b.set_pressed_no_signal(d == chosen)
	_update_best(chosen)
	if side_hint:
		side_hint.visible = false
	if not bottom_panel.visible:
		bottom_panel.visible = true
		Global.pop_in(bottom_panel, 0.0, 0.9)
	_play_preview(song)
	if Global.joy_mode:
		play_button.grab_focus.call_deferred()


func _deselect() -> void:
	selected = {}
	bottom_panel.visible = false
	if side_hint:
		side_hint.visible = true
	var back_to: Button = null
	for c in cards:
		if c.button_pressed:
			back_to = c
		c.set_pressed_no_signal(false)
	_stop_preview()
	if back_to and Global.joy_mode:
		back_to.grab_focus()


func _update_best(diff: String) -> void:
	var stars: int = Global.get_best_stars(selected["chart"], diff)
	var best: int = Global.get_best(selected["chart"], diff)
	sel_best_label.text = "Seu recorde no %s:" % String(Global.DIFF_LABELS.get(diff, diff))
	if stars >= 0:
		sel_best.text = "%d de 5 estrelas" % stars
	elif best > 0:
		sel_best.text = "%d pontos" % best
	else:
		sel_best.text = "ainda não tocou"


func _on_difficulty(d: String) -> void:
	Global.difficulty = d
	Global.save_settings()
	if not selected.is_empty():
		_update_best(d)


func _on_play() -> void:
	if selected.is_empty():
		return
	var diffs: Array = selected["difficulties"]
	var diff: String = Global.difficulty
	if not diffs.has(diff):
		diff = String(diffs[diffs.size() - 1])
	Global.selected_song = selected
	Global.play_difficulty = diff
	_stop_preview()
	Global.go_to("res://scenes/game.tscn")


# ================================================================ prévia de áudio

func _play_preview(song: Dictionary) -> void:
	_stop_preview(true)
	var paths: Array = song["audio"]
	var start := -1.0
	for p in paths:
		if preview_players.size() >= 4:
			break
		var stream: AudioStream = Global.load_audio(String(p))
		if stream == null:
			continue
		if start < 0.0:
			start = stream.get_length() * 0.35
		var pl := AudioStreamPlayer.new()
		pl.stream = stream
		pl.volume_db = -40.0
		add_child(pl)
		pl.play(minf(start, maxf(0.0, stream.get_length() - 1.0)))
		preview_players.append(pl)
	preview_tween = create_tween().set_parallel(true)
	for pl in preview_players:
		preview_tween.tween_property(pl, "volume_db", -6.0, 1.2).set_trans(Tween.TRANS_SINE)


func _stop_preview(immediate := false) -> void:
	if preview_tween:
		preview_tween.kill()
	var old := preview_players.duplicate()
	preview_players.clear()
	if immediate:
		for pl in old:
			pl.queue_free()
		return
	for pl in old:
		var tw := create_tween()
		tw.tween_property(pl, "volume_db", -60.0, 0.3)
		tw.tween_callback(pl.queue_free)


# ================================================================ ajustes

# ================================================================ conta e ranking

func _account_pressed() -> void:
	var acc = Global.account
	if acc.logging_in:
		acc.cancel_login()
		acct_label.text = "Login cancelado."
	elif acc.is_logged_in():
		acc.logout()
		acct_label.text = "Você saiu da conta. O jogo continua funcionando offline."
	else:
		acc.login_google()
	_refresh_account(false)


func _refresh_account(update_label := true) -> void:
	if acct_button == null:
		return
	var acc = Global.account
	acct_nick_row.visible = acc.is_logged_in() and not acc.logging_in
	if acc.logging_in:
		acct_button.text = "Cancelar login"
	elif acc.is_logged_in():
		acct_button.text = "Sair da conta"
		if update_label:
			acct_label.text = "Conectado como %s" % acc.nickname
		if not acct_nick.has_focus():
			acct_nick.text = acc.nickname
	else:
		acct_button.text = "Entrar com Google"
		if update_label:
			acct_label.text = "Entre para salvar recordes na nuvem e aparecer no ranking."


## Ranking da música escolhida na dificuldade escolhida (top 10 da conta Supabase).
func _show_ranking() -> void:
	if ranking_layer:
		ranking_layer.queue_free()
	ranking_layer = Control.new()
	ranking_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(ranking_layer)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.7)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.is_pressed():
			ranking_layer.queue_free())
	ranking_layer.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ranking_layer.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(560, 0)
	panel.add_theme_stylebox_override("panel", Global.leather_box())
	center.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	panel.add_child(col)
	var song: Dictionary = Global.selected_song
	col.add_child(Global.make_label("RANKING", 34, Global.C_AMBER, true, false, true))
	col.add_child(Global.make_label("%s  ·  %s" % [String(song.get("name", "")),
		String(Global.DIFF_LABELS.get(Global.difficulty, Global.difficulty))], 20, Global.C_MUTED, true, true))
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 4)
	col.add_child(list)
	var close: Button = Global.make_button("FECHAR", 24, 60, "brick")
	close.pressed.connect(func(): ranking_layer.queue_free())
	col.add_child(close)
	var acc = Global.account
	if not acc.is_logged_in():
		list.add_child(Global.make_label("Entre com Google nos Ajustes para ver e entrar no ranking.", 20, Global.C_CREAM, true, true))
		return
	var wait_label: Label = Global.make_label("Carregando...", 20, Global.C_MUTED, true)
	list.add_child(wait_label)
	var rows: Array = await acc.ranking(song, Global.difficulty, 10)
	if not is_instance_valid(list):
		return
	wait_label.queue_free()
	if rows.is_empty():
		list.add_child(Global.make_label("Ninguém jogou essa ainda. Seja o primeiro!", 20, Global.C_CREAM, true, true))
		return
	var pos := 1
	for row in rows:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 10)
		var me: bool = String(row.get("user_id", "")) == acc.user_id
		var colr: Color = Global.C_AMBER if me else Global.C_CREAM
		var n: Label = Global.make_label("%d." % pos, 22, Global.C_MUTED)
		n.custom_minimum_size.x = 40
		line.add_child(n)
		var who: Label = Global.make_label(String(row.get("nickname", "?")), 22, colr)
		who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		who.clip_text = true
		line.add_child(who)
		line.add_child(Global.make_label("%d/5" % int(row.get("stars", 0)), 18, Global.C_AMBER))
		line.add_child(Global.make_label(str(int(row.get("score", 0))), 22, colr, false, false, true))
		list.add_child(line)
		pos += 1


## Altura da rolagem dos ajustes: o painel inteiro (título + bordas) tem que caber na tela.
func _fit_settings() -> void:
	if settings_scroll:
		var vy := get_viewport_rect().size.y
		settings_scroll.custom_minimum_size = Vector2(560, clampf(vy - 300.0, 240.0, 1000.0))


func _open_settings() -> void:
	_fit_settings()
	settings_layer.visible = true
	_refresh_labels()
	Global.pop_in(settings_panel)
	if Global.joy_mode:
		joy_config_button.grab_focus.call_deferred()


func _close_settings() -> void:
	capture_lane = -1
	joy_config_button.text = "Configurar botões"
	settings_layer.visible = false
	if Global.joy_mode:
		gear_button.grab_focus()


func _toggle_orientation() -> void:
	Global.landscape = not Global.landscape
	Global.save_settings()
	Global.apply_orientation()
	_refresh_labels()


func _toggle_character() -> void:
	Global.show_character = not Global.show_character
	Global.save_settings()
	_refresh_labels()


func _toggle_fx() -> void:
	Global.fx_light = not Global.fx_light
	Global.save_settings()
	_refresh_labels()


func _toggle_fail() -> void:
	Global.no_fail = not Global.no_fail
	Global.save_settings()
	_refresh_labels()


func _refresh_labels() -> void:
	offset_label.text = "Atraso do áudio: %d ms" % Global.audio_offset_ms
	speed_label.text = "Velocidade das notas: %.1fx" % Global.note_speed
	if orient_button:
		orient_button.text = "Tela: Horizontal" if Global.landscape else "Tela: Vertical"
		fail_button.text = "Derrota: Desligada" if Global.no_fail else "Derrota: Ligada"
		char_button.text = "Personagem: %s" % ("Sim" if Global.show_character else "Não")
		fx_button.text = "Efeitos: %s" % ("Leves" if Global.fx_light else "Completos")
	if joy_label == null:
		return
	var names := ["Verde", "Vermelho", "Amarelo", "Azul", "Laranja"]
	if capture_lane >= 0:
		joy_label.text = "Aperte o botão para a pista %s (%d de 5)" % [names[capture_lane].to_upper(), capture_lane + 1]
		joy_label.add_theme_color_override("font_color", Global.LANE_COLORS[capture_lane])
		return
	joy_label.add_theme_color_override("font_color", Global.C_CREAM)
	var parts: Array[String] = []
	for i in 5:
		parts.append("%s: %s" % [names[i], Global.binding_name(Global.joy_bindings[i])])
	var status := "Controle conectado" if Global.has_joypad() else "Nenhum controle conectado"
	joy_label.text = "%s\n%s\nOptions pausa o jogo" % [status, "   ".join(PackedStringArray(parts))]


func _change_offset(direction: int) -> void:
	Global.audio_offset_ms = clampi(Global.audio_offset_ms + direction * 10, -500, 500)
	Global.save_settings()
	_refresh_labels()


func _change_speed(direction: int) -> void:
	Global.note_speed = clampf(snappedf(Global.note_speed + direction * 0.1, 0.1), 0.5, 3.0)
	Global.save_settings()
	_refresh_labels()


# ------------------------------------------------------------ músicas do PC

func _sync_discover() -> void:
	if syncer.is_busy():
		return
	sync_label.text = "Procurando o PC no Wi-Fi..."
	var found: String = await syncer.discover()
	if found == "":
		sync_label.text = "Não achei pelo Wi-Fi. Digite o endereço que aparece na janela do servidor no PC."
	else:
		sync_host.text = found
		sync_label.text = "PC encontrado em %s. Toque em Baixar músicas." % found


## Busca a lista do servidor e abre a escolha das músicas.
func _sync_start() -> void:
	if syncer.is_busy():
		return
	Global.songs_host = SongSync.normalize(sync_host.text)
	Global.save_settings()
	sync_label.remove_theme_color_override("font_color")
	sync_label.text = "Buscando a lista de músicas..."
	sync_button.disabled = true
	var res: Dictionary = await syncer.fetch_list(sync_host.text)
	sync_button.disabled = false
	if not res["ok"]:
		sync_label.text = res["text"]
		sync_label.add_theme_color_override("font_color", Global.C_RED)
		return
	if (res["songs"] as Array).is_empty():
		sync_label.text = "O servidor não tem nenhuma música com chart."
		return
	sync_label.text = ""
	_open_song_picker(res["songs"])


func _download_selected(dirs: Array) -> void:
	sync_bar.value = 0.0
	sync_bar.visible = true
	sync_button.disabled = true
	syncer.sync(sync_host.text, dirs)


var picker_layer: Control

## Lista do servidor com caixas de marcar: o jogador escolhe o que baixar.
func _open_song_picker(songs: Array) -> void:
	if picker_layer:
		picker_layer.queue_free()
	picker_layer = Control.new()
	picker_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(picker_layer)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.75)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	picker_layer.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	picker_layer.add_child(center)
	var vp := get_viewport_rect().size
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(minf(vp.x - 40.0, 640.0), 0)
	panel.add_theme_stylebox_override("panel", Global.leather_box())
	center.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	panel.add_child(col)
	col.add_child(Global.make_label("ESCOLHA AS MÚSICAS", 30, Global.C_AMBER, true, false, true))
	var info: Label = Global.make_label("", 18, Global.C_MUTED, true, true)
	col.add_child(info)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, clampf(vp.y - 380.0, 200.0, 900.0))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 2)
	scroll.add_child(list)
	var boxes: Array = []  # [CheckBox, dir, size]
	var dl_btn: Button = Global.make_button("Baixar", 24, 64, "brick")
	var update_info := func():
		var n := 0
		var total := 0
		for b in boxes:
			if (b[0] as CheckBox).button_pressed:
				n += 1
				total += int(b[2])
		info.text = "%d de %d marcadas  ·  %.0f MB" % [n, boxes.size(), total / 1048576.0]
		dl_btn.text = "Baixar %d" % n if n > 0 else "Baixar"
		dl_btn.disabled = n == 0
	var have := 0
	for song in songs:
		var cb := CheckBox.new()
		var label := String(song["name"])
		if String(song["artist"]) != "":
			label += "  —  " + String(song["artist"])
		var mb := int(song["size"]) / 1048576.0
		match String(song["state"]):
			"tem":
				label += "   (já baixada)"
				cb.disabled = true
				have += 1
			"atualizar":
				label += "   (%.0f MB, atualizar)" % mb
			_:
				label += "   (%.0f MB)" % mb
		cb.text = label
		cb.add_theme_font_override("font", Global.ui_font)
		cb.add_theme_font_size_override("font_size", 20)
		cb.add_theme_color_override("font_color", Global.C_CREAM)
		cb.add_theme_color_override("font_disabled_color", Global.C_MUTED)
		cb.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		cb.clip_text = true
		cb.custom_minimum_size = Vector2(0, 44)
		cb.toggled.connect(func(_on: bool): update_info.call())
		list.add_child(cb)
		if not cb.disabled:
			boxes.append([cb, String(song["dir"]), int(song["size"])])
	var sel_row := HBoxContainer.new()
	sel_row.add_theme_constant_override("separation", 8)
	var all_btn: Button = Global.make_button("Marcar todas", 20, 52)
	all_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	all_btn.pressed.connect(func():
		for b in boxes:
			(b[0] as CheckBox).set_pressed_no_signal(true)
		update_info.call())
	sel_row.add_child(all_btn)
	var none_btn: Button = Global.make_button("Desmarcar", 20, 52)
	none_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	none_btn.pressed.connect(func():
		for b in boxes:
			(b[0] as CheckBox).set_pressed_no_signal(false)
		update_info.call())
	sel_row.add_child(none_btn)
	col.add_child(sel_row)
	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 8)
	var cancel: Button = Global.make_button("Cancelar", 22, 64)
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.pressed.connect(func(): picker_layer.queue_free())
	act_row.add_child(cancel)
	dl_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dl_btn.pressed.connect(func():
		var dirs: Array = []
		for b in boxes:
			if (b[0] as CheckBox).button_pressed:
				dirs.append(b[1])
		picker_layer.queue_free()
		_download_selected(dirs))
	act_row.add_child(dl_btn)
	col.add_child(act_row)
	if boxes.is_empty():
		info.text = "Você já tem todas as %d músicas desse servidor." % have
		dl_btn.disabled = true
	else:
		update_info.call()


func _sync_status(text: String, frac: float) -> void:
	sync_label.text = text
	sync_bar.value = frac


func _sync_done(ok: bool, text: String, new_songs: int) -> void:
	sync_button.disabled = false
	sync_bar.visible = false
	sync_label.text = text
	sync_label.add_theme_color_override("font_color", Global.C_CREAM if ok else Global.C_RED)
	if ok:
		Global.scan_songs()
		if new_songs > 0:
			await get_tree().create_timer(1.5).timeout
			get_tree().reload_current_scene()
