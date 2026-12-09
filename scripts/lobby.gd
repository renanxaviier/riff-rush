extends Control
## Tela "Contra um amigo": criar/procurar partida no Wi-Fi ou pela internet (servidor do PC),
## escolher música e dificuldade, e começar juntos.

enum Screen { START, WAITING, ROOM }

var screen: Screen = Screen.START
var content: VBoxContainer
var status_label: Label
var name_edit: LineEdit
var server_edit: LineEdit
var code_edit: LineEdit
var ip_edit: LineEdit
var hosts_box: VBoxContainer

# sala
var opponent := ""
var is_host := false
var room_code := ""
var chosen_song: Dictionary = {}
var my_diff := "Expert"
var opp_ready := false
var opp_diff := ""
var opp_has_song := true
var my_ready := false
var diff_buttons := {}
var start_button: Button
var ready_button: Button
var song_label: Label
var opp_label: Label
var online_mode := false


func _ready() -> void:
	Global.add_backdrop(self)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	margin.add_theme_constant_override("margin_top", 32)
	add_child(margin)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	margin.add_child(scroll)
	content = VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 14)
	scroll.add_child(content)

	Net.connected.connect(_on_connected)
	Net.connection_failed.connect(_on_failed)
	Net.disconnected.connect(_on_disconnected)
	Net.message.connect(_on_message)
	Net.hosts_found.connect(_on_hosts_found)

	# voltando de uma partida: continua na mesma sala
	if Net.is_open() and Global.is_mp():
		is_host = bool(Global.mp.get("host", false))
		opponent = str(Global.mp.get("opponent", ""))
		room_code = str(Global.mp.get("room", ""))
		online_mode = bool(Global.mp.get("online", false))
		chosen_song = Global.selected_song
		my_diff = Global.play_difficulty
		_show_room()
	else:
		Net.close()
		_show_start()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_back()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_back()
		get_viewport().set_input_as_handled()


func _back() -> void:
	if screen == Screen.START:
		Net.close()
		Global.go_to("res://scenes/menu.tscn")
	else:
		Net.close()
		_show_start()


# ================================================================ telas

func _clear() -> void:
	for c in content.get_children():
		c.queue_free()
	diff_buttons.clear()


func _title(text: String) -> void:
	var c := CenterContainer.new()
	c.add_child(Global.make_paper_label(text.to_upper(), 40, -2.0))
	content.add_child(c)


func _section(text: String) -> void:
	content.add_child(Global.make_label(text, 28, Global.C_RED, false, false, true))


func _hint(text: String) -> Label:
	var l: Label = Global.make_label(text, 20, Global.C_MUTED, false, true)
	content.add_child(l)
	return l


func _button(text: String, callback: Callable, size := 26, height := 76.0) -> Button:
	var b: Button = Global.make_button(text, size, height)
	b.pressed.connect(callback)
	content.add_child(b)
	return b


func _edit(placeholder: String, value: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.text = value
	e.custom_minimum_size.y = 64
	e.add_theme_font_size_override("font_size", 24)
	var sb := Global.make_panel_box(Color("#1E1814"), Global.C_LEATHER_LINE, 2, 14)
	sb.set_content_margin_all(12)
	sb.shadow_size = 0
	e.add_theme_stylebox_override("normal", sb)
	var sb2 := sb.duplicate() as StyleBoxFlat
	sb2.border_color = Global.C_AMBER
	e.add_theme_stylebox_override("focus", sb2)
	content.add_child(e)
	return e


func _show_start() -> void:
	screen = Screen.START
	_clear()
	_title("Contra um amigo")
	status_label = _hint("")
	status_label.add_theme_color_override("font_color", Global.C_AMBER)

	_section("Seu nome")
	name_edit = _edit("Seu nome", Global.player_name)
	name_edit.text_changed.connect(func(t: String):
		Global.player_name = t.strip_edges().left(20)
		Global.save_settings())

	_section("Mesmo Wi-Fi")
	_hint("Os dois celulares precisam estar na mesma rede Wi-Fi. Um cria a partida e o outro procura.")
	_button("Criar partida no Wi-Fi", _host_lan)
	_button("Procurar partidas", _search_lan)
	hosts_box = VBoxContainer.new()
	hosts_box.add_theme_constant_override("separation", 8)
	content.add_child(hosts_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	content.add_child(row)
	ip_edit = _edit("Ou digite o IP do amigo (ex.: 192.168.0.12)", "")
	content.remove_child(ip_edit)
	ip_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(ip_edit)
	var go: Button = Global.make_button("Entrar", 24, 64)
	go.pressed.connect(func(): _join_lan(ip_edit.text.strip_edges()))
	row.add_child(go)

	_section("Pela internet (servidor do seu PC)")
	_hint("O PC precisa estar ligado com o servidor rodando (iniciar_servidor.bat). Digite o endereço que ele mostra.")
	server_edit = _edit("Endereço do servidor (ex.: meu-pc.tail1234.ts.net)", Global.server_host)
	server_edit.text_changed.connect(func(t: String):
		Global.server_host = t.strip_edges()
		Global.save_settings())
	_button("Criar sala online", _host_online)
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 8)
	content.add_child(row2)
	code_edit = _edit("Código da sala (ex.: KQRT)", "")
	content.remove_child(code_edit)
	code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row2.add_child(code_edit)
	var join_b: Button = Global.make_button("Entrar", 24, 64)
	join_b.pressed.connect(_join_online)
	row2.add_child(join_b)

	_button("Voltar", _back, 24, 64)


func _show_waiting(text: String) -> void:
	screen = Screen.WAITING
	_clear()
	_title("Contra um amigo")
	status_label = Global.make_label(text, 26, Global.C_CREAM, true, true)
	content.add_child(status_label)
	_button("Cancelar", _back, 24, 64)


func _show_room() -> void:
	screen = Screen.ROOM
	Global.mp = {"active": true, "host": is_host, "opponent": opponent, "room": room_code, "online": online_mode}
	_clear()
	_title("Sala" + (" " + room_code if online_mode and room_code != "" else ""))
	opp_label = Global.make_label("", 26, Global.C_CREAM, true, true)
	content.add_child(opp_label)
	song_label = Global.make_label("", 30, Global.C_AMBER, true, true, true)
	content.add_child(song_label)

	_section("Sua dificuldade")
	var diff_row := HBoxContainer.new()
	diff_row.add_theme_constant_override("separation", 8)
	var group := ButtonGroup.new()
	for d in Global.DIFF_ORDER:
		var b: Button = Global.make_button(Global.DIFF_LABELS[d], 22, 60)
		b.toggle_mode = true
		b.button_group = group
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_on_diff.bind(d))
		diff_row.add_child(b)
		diff_buttons[d] = b
	content.add_child(diff_row)

	if is_host:
		start_button = Global.make_button("COMEÇAR", 32, 90, "brick")
		start_button.pressed.connect(_start_match)
		content.add_child(start_button)
		_section("Escolha a música")
		for s in Global.songs:
			var song: Dictionary = s
			if song["needs_convert"]:
				continue
			var label := String(song["name"])
			if String(song["artist"]) != "":
				label += " — " + String(song["artist"])
			var b: Button = Global.make_button(label, 22, 70)
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.clip_text = true
			b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			b.pressed.connect(_choose_song.bind(song))
			content.add_child(b)
	else:
		ready_button = Global.make_button("ESTOU PRONTO", 30, 84, "brick")
		ready_button.pressed.connect(_toggle_ready)
		content.add_child(ready_button)
	_button("Sair da sala", _back, 22, 64)
	_refresh_room()
	if not chosen_song.is_empty() and is_host:
		_choose_song(chosen_song)


func _refresh_room() -> void:
	if screen != Screen.ROOM:
		return
	opp_label.text = "Você  x  %s" % opponent if opponent != "" else "Aguardando adversário..."
	if chosen_song.is_empty():
		song_label.text = "Escolha uma música abaixo" if is_host else "Seu amigo está escolhendo a música..."
	else:
		song_label.text = "%s\n%s" % [chosen_song.get("name", ""), chosen_song.get("artist", "")]
	var diffs: Array = chosen_song.get("difficulties", Global.DIFF_ORDER)
	if not diffs.has(my_diff) and not diffs.is_empty():
		my_diff = String(diffs[diffs.size() - 1])
	for d in diff_buttons:
		var b: Button = diff_buttons[d]
		b.disabled = not diffs.has(d)
		b.set_pressed_no_signal(d == my_diff)
	if is_host and start_button:
		var ok := not chosen_song.is_empty() and opp_ready and opp_has_song
		start_button.disabled = not ok
		if chosen_song.is_empty():
			start_button.text = "ESCOLHA A MÚSICA"
		elif not opp_has_song:
			start_button.text = "SEU AMIGO NÃO TEM ESSA MÚSICA"
		elif not opp_ready:
			start_button.text = "AGUARDANDO O AMIGO FICAR PRONTO"
		else:
			start_button.text = "COMEÇAR (amigo no %s)" % Global.DIFF_LABELS.get(opp_diff, opp_diff)
	if not is_host and ready_button:
		ready_button.disabled = chosen_song.is_empty()
		ready_button.text = "PRONTO! (toque para cancelar)" if my_ready else "ESTOU PRONTO"


# ================================================================ ações

func _host_lan() -> void:
	online_mode = false
	is_host = true
	var err := Net.host_lan()
	if err != OK:
		status_label.text = "Não consegui criar a partida (porta em uso?)."
		return
	var ips: Array[String] = Net.local_ips()
	var ip_text := ips[0] if not ips.is_empty() else "?"
	_show_waiting("Partida criada!\nSeu IP: %s\nAguardando seu amigo entrar..." % ip_text)


func _search_lan() -> void:
	Net.start_search()
	for c in hosts_box.get_children():
		c.queue_free()
	hosts_box.add_child(Global.make_label("Procurando partidas na rede...", 20, Global.C_MUTED))


func _on_hosts_found(hosts: Dictionary) -> void:
	if screen != Screen.START or hosts_box == null:
		return
	for c in hosts_box.get_children():
		c.queue_free()
	for ip in hosts:
		var b: Button = Global.make_button("Entrar na partida de %s" % hosts[ip], 24, 72)
		b.pressed.connect(_join_lan.bind(String(ip)))
		hosts_box.add_child(b)


func _join_lan(ip: String) -> void:
	if not ip.is_valid_ip_address():
		status_label.text = "IP inválido."
		return
	Net.stop_search()
	online_mode = false
	is_host = false
	room_code = ""
	Net.connect_to("ws://%s:%d" % [ip, Net.PORT])
	_show_waiting("Conectando em %s..." % ip)


func _host_online() -> void:
	if Global.server_host == "":
		status_label.text = "Digite o endereço do servidor primeiro."
		return
	online_mode = true
	is_host = true
	Net.connect_to(Net.online_url(Global.server_host))
	_show_waiting("Conectando no servidor...")


func _join_online() -> void:
	if Global.server_host == "":
		status_label.text = "Digite o endereço do servidor primeiro."
		return
	if code_edit.text.strip_edges().length() < 4:
		status_label.text = "Digite o código da sala que seu amigo recebeu."
		return
	online_mode = true
	is_host = false
	room_code = code_edit.text.strip_edges().to_upper()
	Net.connect_to(Net.online_url(Global.server_host))
	_show_waiting("Conectando no servidor...")


func _on_connected() -> void:
	if is_host:
		Net.send({"t": "create", "name": Global.player_name})
	else:
		Net.send({"t": "join", "room": room_code, "name": Global.player_name})


func _on_failed(reason: String) -> void:
	_show_start()
	status_label.text = reason + " Confira o endereço e se o servidor está ligado."


func _on_disconnected() -> void:
	_show_start()
	status_label.text = "A conexão caiu."


func _on_message(msg: Dictionary) -> void:
	match str(msg.get("t", "")):
		"created":
			room_code = str(msg.get("room", ""))
			if online_mode:
				_show_waiting("Sala criada!\n\nCódigo: %s\n\nPasse o código para o seu amigo.\nAguardando ele entrar..." % room_code)
		"joined":
			opponent = str(msg.get("opponent", ""))
			room_code = str(msg.get("room", ""))
			_show_room()
		"opponent_joined":
			opponent = str(msg.get("opponent", ""))
			opp_ready = false
			_show_room()
			Global.rumble(0.3, 0.3, 0.2)
		"opponent_left":
			opponent = ""
			opp_ready = false
			if is_host:
				_show_waiting("Seu amigo saiu.\nAguardando alguém entrar...")
			else:
				_back()
				status_label.text = "Quem criou a partida saiu."
		"error":
			_show_start()
			status_label.text = str(msg.get("msg", "Erro."))
		"song":
			var song: Dictionary = Global.find_song(str(msg.get("key", "")))
			opp_has_song = not song.is_empty()
			chosen_song = song
			my_ready = false
			if song.is_empty():
				song_label.text = "Você não tem a música \"%s\"" % msg.get("name", "")
				Net.send({"t": "ready", "ready": false, "has_song": false})
			else:
				_refresh_room()
				Net.send({"t": "ready", "ready": false, "has_song": true})
		"ready":
			opp_ready = bool(msg.get("ready", false))
			opp_has_song = bool(msg.get("has_song", true))
			opp_diff = str(msg.get("diff", ""))
			_refresh_room()
		"start":
			_launch()


func _choose_song(song: Dictionary) -> void:
	chosen_song = song
	opp_ready = false
	Net.send({"t": "song", "key": Global.song_key(song), "name": song["name"]})
	_refresh_room()


func _on_diff(d: String) -> void:
	my_diff = d
	if not is_host and my_ready:
		Net.send({"t": "ready", "ready": true, "has_song": true, "diff": my_diff})
	_refresh_room()


func _toggle_ready() -> void:
	my_ready = not my_ready
	Net.send({"t": "ready", "ready": my_ready, "has_song": true, "diff": my_diff})
	_refresh_room()


func _start_match() -> void:
	Net.send({"t": "start"})
	_launch()


func _launch() -> void:
	if chosen_song.is_empty():
		return
	Global.selected_song = chosen_song
	Global.play_difficulty = my_diff
	Global.mp = {"active": true, "host": is_host, "opponent": opponent, "room": room_code, "online": online_mode}
	Global.go_to("res://scenes/game.tscn")
