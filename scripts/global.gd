extends Node
## Autoload "Global": configurações, lista de músicas, recordes e utilidades de interface.

const SETTINGS_PATH := "user://settings.cfg"
const AUDIO_EXTS := ["ogg", "mp3"]
const DIFF_ORDER := ["Easy", "Medium", "Hard", "Expert"]

var song_dirs: Array[String] = ["res://songs", "user://songs"]
var songs: Array = []
var selected_song: Dictionary = {}
var difficulty: String = "Expert"       ## dificuldade escolhida no menu
var play_difficulty: String = "Expert"  ## dificuldade realmente usada na partida
var audio_offset_ms: int = 0
var note_speed: float = 1.0
var landscape := false        ## tela deitada
var account: Node  ## conta na nuvem (opcional)
var reopen_settings := false  ## menu remontado ao girar: reabrir os ajustes
var character := "may"        ## personagem escolhido
var show_character := true    ## personagem no palco durante a música
var fx_light := false         ## efeitos leves (celular fraco)
var no_fail := false          ## modo sem derrota
var player_name := ""
var server_host := ""         ## endereço do servidor do PC (Tailscale Funnel), ex.: meu-pc.tail1234.ts.net
var songs_host := ""          ## PC que serve as músicas (servidor_celular), ex.: 192.168.0.10:8000
## Partida contra amigo em andamento: {active, host, opponent}
var mp: Dictionary = {}

const LANE_COLORS := [Color("#3FBF4A"), Color("#E0352B"), Color("#F2C230"), Color("#2F7FE0"), Color("#F07A1A")]

# ---- identidade "Diário de Turnê" (rock)
const C_BG := Color("#141210")
const C_CREAM := Color("#EDE3CF")
const C_INK := Color("#1C1712")
const C_MUTED := Color("#A89F8E")
const C_BRICK := Color("#B8402B")
const C_RED := Color("#D9482F")
const C_AMBER := Color("#F2A33A")
const C_GOLD := Color("#F2B53A")
const C_LEATHER := Color("#2A211C")
const C_LEATHER_LINE := Color("#4A3B30")
const C_FIRE := Color("#FF6A1A")

const CHARACTERS := {
	"may": {"name": "MAY", "role": "GUITARRA & VOZ", "style": "ALT-ROCK / PUNK", "level": 4},
	"leo": {"name": "LEO", "role": "GUITARRA SOLO", "style": "INDIE / ALT-ROCK", "level": 5},
	"lucas": {"name": "LUCAS", "role": "GUITARRA BASE", "style": "POST-HARDCORE", "level": 4},
	"bia": {"name": "BIA", "role": "CONTRABAIXO", "style": "ALTERNATIVE BASS", "level": 5},
}
const CHAR_ORDER := ["may", "leo", "lucas", "bia"]
const POSES := ["1_idle", "2_tocando", "3_overdrive", "4_erro", "5_vitoria"]
const DIFF_LABELS := {"Easy": "Fácil", "Medium": "Médio", "Hard": "Difícil", "Expert": "Expert"}

var title_font: Font   ## Anton
var ui_font: Font      ## Roboto condensada
var ui_bold: Font
var _tex_cache := {}

## Controle (DualSense/PS5 ou qualquer outro). Cada pista guarda "b:<botão>" ou "a:<eixo>" (gatilhos L2/R2).
var joy_bindings: Array[String] = []
var joy_mode := false        ## true quando a última entrada veio do controle (mostra o destaque de foco)
var joy_device := 0
var focus_box := StyleBoxFlat.new()

var _cfg := ConfigFile.new()
var _fade: ColorRect


func _ready() -> void:
	# limitador na saída: músicas com várias trilhas somadas não estouram (sem chiado/clipping)
	var master := AudioServer.get_bus_index("Master")
	if AudioServer.get_bus_effect_count(master) == 0:
		var lim := AudioEffectHardLimiter.new()
		lim.ceiling_db = -0.5
		AudioServer.add_bus_effect(master, lim)
	DirAccess.make_dir_recursive_absolute("user://songs")
	if OS.get_name() == "Android":
		song_dirs.append("/storage/emulated/0/RiffRush/songs")
		OS.request_permissions()
	_cfg.load(SETTINGS_PATH)
	audio_offset_ms = int(_cfg.get_value("game", "audio_offset_ms", 0))
	note_speed = float(_cfg.get_value("game", "note_speed", 1.0))
	difficulty = str(_cfg.get_value("game", "difficulty", "Expert"))
	landscape = bool(_cfg.get_value("game", "landscape", false))
	no_fail = bool(_cfg.get_value("game", "no_fail", false))
	character = str(_cfg.get_value("game", "character", "may"))
	if not CHARACTERS.has(character):
		character = "may"
	show_character = bool(_cfg.get_value("game", "show_character", true))
	fx_light = bool(_cfg.get_value("game", "fx_light", false))
	player_name = str(_cfg.get_value("online", "name", ""))
	server_host = str(_cfg.get_value("online", "server", ""))
	songs_host = str(_cfg.get_value("online", "songs_host", ""))
	if player_name == "":
		player_name = "Jogador %d" % randi_range(10, 99)
	var saved: Variant = _cfg.get_value("controller", "lanes", [])
	joy_bindings = default_joy_bindings()
	if saved is Array and (saved as Array).size() == 5:
		for i in 5:
			joy_bindings[i] = str(saved[i])
	focus_box.draw_center = false
	focus_box.set_border_width_all(4)
	focus_box.set_corner_radius_all(16)
	focus_box.border_color = Color(C_AMBER, 0.0)
	focus_box.expand_margin_left = 3
	focus_box.expand_margin_right = 3
	focus_box.expand_margin_top = 3
	focus_box.expand_margin_bottom = 3
	_setup_fonts()
	_setup_fade()
	_setup_ui_actions()
	apply_orientation()
	account = preload("res://scripts/account.gd").new()
	add_child(account)


## Vertical (720x1280) ou horizontal (1280x720). No Android gira a tela de verdade.
func apply_orientation() -> void:
	var win := get_window()
	win.content_scale_size = Vector2i(1280, 720) if landscape else Vector2i(720, 1280)
	if OS.has_feature("mobile"):
		DisplayServer.screen_set_orientation(
			DisplayServer.SCREEN_SENSOR_LANDSCAPE if landscape else DisplayServer.SCREEN_PORTRAIT)
	if not OS.has_feature("mobile"):
		win.size = Vector2i(1280, 720) if landscape else Vector2i(405, 720)


## Garante que o controle navega nos menus: direcional move, X confirma, Círculo volta.
func _setup_ui_actions() -> void:
	var pairs := {
		"ui_accept": JOY_BUTTON_A, "ui_cancel": JOY_BUTTON_B,
		"ui_up": JOY_BUTTON_DPAD_UP, "ui_down": JOY_BUTTON_DPAD_DOWN,
		"ui_left": JOY_BUTTON_DPAD_LEFT, "ui_right": JOY_BUTTON_DPAD_RIGHT,
	}
	for action in pairs:
		var ev := InputEventJoypadButton.new()
		ev.button_index = pairs[action]
		ev.device = -1  # qualquer controle
		if InputMap.has_action(action) and not InputMap.action_has_event(action, ev):
			InputMap.action_add_event(action, ev)


func _setup_fonts() -> void:
	# Anton (títulos, placar, etiquetas) e Roboto condensada (interface): fontes livres embutidas no jogo.
	title_font = load("res://art/fonts/Anton-Regular.ttf")
	ui_font = _roboto(80, 500)
	ui_bold = _roboto(78, 700)
	var theme := Theme.new()
	theme.default_font = ui_font
	theme.default_font_size = 24
	get_tree().root.theme = theme


func _roboto(width: float, weight: float) -> Font:
	var ts := TextServerManager.get_primary_interface()
	var fv := FontVariation.new()
	fv.base_font = load("res://art/fonts/Roboto.ttf")
	fv.variation_opentype = {ts.name_to_tag("wdth"): width, ts.name_to_tag("wght"): weight}
	return fv


func _setup_fade() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)
	_fade = ColorRect.new()
	_fade.color = Color("#0b0814")
	_fade.modulate.a = 0.0
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_fade)


## Troca de cena com escurecimento suave.
func go_to(scene_path: String) -> void:
	_fade.mouse_filter = Control.MOUSE_FILTER_STOP
	var tw := create_tween()
	tw.tween_property(_fade, "modulate:a", 1.0, 0.22)
	tw.tween_callback(func(): get_tree().change_scene_to_file(scene_path))
	tw.tween_interval(0.05)
	tw.tween_property(_fade, "modulate:a", 0.0, 0.3)
	tw.tween_callback(func(): _fade.mouse_filter = Control.MOUSE_FILTER_IGNORE)


func save_settings() -> void:
	_cfg.set_value("game", "audio_offset_ms", audio_offset_ms)
	_cfg.set_value("game", "note_speed", note_speed)
	_cfg.set_value("game", "difficulty", difficulty)
	_cfg.set_value("controller", "lanes", joy_bindings)
	_cfg.set_value("game", "landscape", landscape)
	_cfg.set_value("game", "no_fail", no_fail)
	_cfg.set_value("game", "character", character)
	_cfg.set_value("game", "show_character", show_character)
	_cfg.set_value("game", "fx_light", fx_light)
	_cfg.set_value("online", "name", player_name)
	_cfg.set_value("online", "server", server_host)
	_cfg.set_value("online", "songs_host", songs_host)
	_cfg.save(SETTINGS_PATH)


# ---------------------------------------------------------------- controle

## Padrão pensado para o DualSense: dedos indicador/médio nos ombros e gatilhos, polegar no X.
## Da esquerda para a direita: L2 (verde), L1 (vermelho), X (amarelo), R1 (azul), R2 (laranja).
func default_joy_bindings() -> Array[String]:
	var out: Array[String] = [
		"a:%d" % JOY_AXIS_TRIGGER_LEFT,
		"b:%d" % JOY_BUTTON_LEFT_SHOULDER,
		"b:%d" % JOY_BUTTON_A,
		"b:%d" % JOY_BUTTON_RIGHT_SHOULDER,
		"a:%d" % JOY_AXIS_TRIGGER_RIGHT,
	]
	return out


## Identifica o botão/gatilho de um evento do controle ("" se não for um).
func joy_binding_of(event: InputEvent) -> String:
	var jb := event as InputEventJoypadButton
	if jb:
		return "b:%d" % jb.button_index
	var jm := event as InputEventJoypadMotion
	if jm and (jm.axis == JOY_AXIS_TRIGGER_LEFT or jm.axis == JOY_AXIS_TRIGGER_RIGHT):
		return "a:%d" % jm.axis
	return ""


## Nome do botão como aparece no controle de PS5.
func binding_name(binding: String) -> String:
	var names_b := {
		JOY_BUTTON_A: "X", JOY_BUTTON_B: "Círculo", JOY_BUTTON_X: "Quadrado", JOY_BUTTON_Y: "Triângulo",
		JOY_BUTTON_LEFT_SHOULDER: "L1", JOY_BUTTON_RIGHT_SHOULDER: "R1",
		JOY_BUTTON_LEFT_STICK: "L3", JOY_BUTTON_RIGHT_STICK: "R3",
		JOY_BUTTON_DPAD_UP: "Cima", JOY_BUTTON_DPAD_DOWN: "Baixo",
		JOY_BUTTON_DPAD_LEFT: "Esquerda", JOY_BUTTON_DPAD_RIGHT: "Direita",
		JOY_BUTTON_BACK: "Create", JOY_BUTTON_START: "Options", JOY_BUTTON_GUIDE: "PS",
		JOY_BUTTON_TOUCHPAD: "Touchpad", JOY_BUTTON_MISC1: "Microfone",
	}
	if binding.begins_with("a:"):
		var axis := binding.substr(2).to_int()
		if axis == JOY_AXIS_TRIGGER_LEFT:
			return "L2"
		if axis == JOY_AXIS_TRIGGER_RIGHT:
			return "R2"
		return "Eixo %d" % axis
	if binding.begins_with("b:"):
		var idx := binding.substr(2).to_int()
		return str(names_b.get(idx, "Botão %d" % idx))
	return "-"


## Chave que identifica uma música nos dois celulares (nome + artista).
func song_key(song: Dictionary) -> String:
	return (String(song.get("name", "")) + "|" + String(song.get("artist", ""))).to_lower()


func find_song(key: String) -> Dictionary:
	for s in songs:
		if song_key(s) == key:
			return s
	return {}


func is_mp() -> bool:
	return bool(mp.get("active", false))


func has_joypad() -> bool:
	return not Input.get_connected_joypads().is_empty()


func rumble(weak: float, strong: float, duration: float) -> void:
	if joy_mode:
		Input.start_joy_vibration(joy_device, weak, strong, duration)


## Liga o destaque de foco só quando você usa o controle (no toque ele fica invisível).
func _input(event: InputEvent) -> void:
	var is_joy := event is InputEventJoypadButton or \
		(event is InputEventJoypadMotion and absf((event as InputEventJoypadMotion).axis_value) > 0.5)
	if is_joy:
		joy_device = event.device
		if not joy_mode:
			joy_mode = true
			focus_box.border_color.a = 1.0
	elif (event is InputEventScreenTouch or event is InputEventMouseButton or event is InputEventKey) and joy_mode:
		joy_mode = false
		focus_box.border_color.a = 0.0


# ---------------------------------------------------------------- recordes

func get_best(chart_path: String, diff: String) -> int:
	return int(_cfg.get_value("scores", _score_key(chart_path, diff), 0))


func get_best_stars(chart_path: String, diff: String) -> int:
	return int(_cfg.get_value("stars", _score_key(chart_path, diff), -1))


func set_best_stars(chart_path: String, diff: String, value: int) -> void:
	if value > get_best_stars(chart_path, diff):
		_cfg.set_value("stars", _score_key(chart_path, diff), value)
		_cfg.save(SETTINGS_PATH)


func set_best(chart_path: String, diff: String, value: int) -> void:
	_cfg.set_value("scores", _score_key(chart_path, diff), value)
	_cfg.save(SETTINGS_PATH)


func _score_key(chart_path: String, diff: String) -> String:
	return "s%d_%s" % [absi(chart_path.hash()), diff]


# ---------------------------------------------------------------- músicas

func scan_songs() -> void:
	songs.clear()
	for d in song_dirs:
		_scan_dir(d, 0)
	songs.sort_custom(func(a, b): return String(a["name"]).naturalnocasecmp_to(String(b["name"])) < 0)


func _scan_dir(path: String, depth: int) -> void:
	if depth > 6:
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	# No APK exportado, arquivos importados aparecem como "x.ogg.import": tiramos o sufixo.
	var names: Array[String] = []
	for f in dir.get_files():
		var clean: String = String(f).trim_suffix(".import").trim_suffix(".remap")
		if not names.has(clean):
			names.append(clean)

	var chart_name := ""
	for n in names:
		if n.get_extension().to_lower() == "chart":
			if chart_name == "" or n.to_lower() == "notes.chart":
				chart_name = n
	if chart_name != "":
		var song := _read_song(path, chart_name, names)
		if not song.is_empty():
			songs.append(song)

	for sub in dir.get_directories():
		_scan_dir(path.path_join(String(sub)), depth + 1)


func _read_song(path: String, chart_name: String, names: Array[String]) -> Dictionary:
	var chart_path := path.path_join(chart_name)
	var text := FileAccess.get_file_as_string(chart_path)
	if text.is_empty():
		return {}
	var diffs: Array[String] = []
	for d in DIFF_ORDER:
		if text.find("[%sSingle]" % d) != -1:
			diffs.append(String(d))
	if diffs.is_empty():
		return {}

	var lower := {}
	for n in names:
		lower[n.to_lower()] = n
	var info := {}
	if lower.has("song.ini"):
		info = _read_ini(path.path_join(String(lower["song.ini"])))

	var title: String = str(info.get("name", ""))
	var artist: String = str(info.get("artist", ""))
	if title == "":
		var re := RegEx.create_from_string("Name\\s*=\\s*\"([^\"]*)\"")
		var m := re.search(text)
		if m:
			title = m.get_string(1)
	if title == "":
		title = path.get_file()

	var audio: Array[String] = []
	var has_opus := false
	for n in names:
		var low := n.to_lower()
		if low.begins_with("preview") or low.begins_with("crowd"):
			continue
		var ext := n.get_extension().to_lower()
		if ext in AUDIO_EXTS:
			audio.append(path.path_join(n))
		elif ext == "opus":
			has_opus = true
	if audio.is_empty() and not has_opus:
		return {}

	var cover := ""
	for cname in ["album.jpg", "album.png", "cover.jpg", "cover.png", "folder.jpg"]:
		if lower.has(cname):
			cover = path.path_join(String(lower[cname]))
			break
	return {
		"cover": cover,
		"name": title,
		"artist": artist,
		"dir": path,
		"chart": chart_path,
		"audio": audio,
		"difficulties": diffs,
		"delay": str(info.get("delay", "0")).to_float() / 1000.0,
		"needs_convert": audio.is_empty(),
	}


func _read_ini(path: String) -> Dictionary:
	var out := {}
	var text := FileAccess.get_file_as_string(path)
	for raw in text.split("\n"):
		var line: String = String(raw).strip_edges()
		if line.is_empty() or line.begins_with("[") or line.begins_with(";"):
			continue
		var i := line.find("=")
		if i <= 0:
			continue
		out[line.substr(0, i).strip_edges().to_lower()] = line.substr(i + 1).strip_edges()
	return out


func load_audio(path: String) -> AudioStream:
	if path.begins_with("res://"):
		return load(path) as AudioStream
	match path.get_extension().to_lower():
		"ogg":
			return AudioStreamOggVorbis.load_from_file(path)
		"mp3":
			var mp3 := AudioStreamMP3.new()
			mp3.data = FileAccess.get_file_as_bytes(path)
			return mp3
	return null


# ---------------------------------------------------------------- interface

# ---------------------------------------------------------------- texturas e imagens

func tex(path: String) -> Texture2D:
	if _tex_cache.has(path):
		return _tex_cache[path]
	var t: Texture2D = null
	if path.begins_with("res://"):
		if ResourceLoader.exists(path):
			t = load(path) as Texture2D
	else:
		var img := Image.load_from_file(path)
		if img:
			t = ImageTexture.create_from_image(img)
	_tex_cache[path] = t
	return t


func cover_texture(song: Dictionary) -> Texture2D:
	var p := str(song.get("cover", ""))
	return tex(p) if p != "" else null


func char_texture(id: String, pose: int) -> Texture2D:
	return tex("res://art/chars/%s_%s.png" % [id, POSES[clampi(pose, 0, 4)]])


func icon(name: String) -> Texture2D:
	return tex("res://art/icons/%s.svg" % name)


## Fundo carvão com textura (repete).
func add_backdrop(parent: Control) -> TextureRect:
	var bg := TextureRect.new()
	bg.texture = tex("res://art/ui/charcoal.png")
	bg.stretch_mode = TextureRect.STRETCH_TILE
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(bg)
	return bg


## Caixa com textura de papel/tijolo/couro (9 fatias, a borda rasgada não estica).
func texture_box(file: String, margin := 14, content := Vector4(18, 10, 18, 10)) -> StyleBoxTexture:
	var sb := StyleBoxTexture.new()
	sb.texture = tex("res://art/ui/" + file)
	sb.texture_margin_left = margin
	sb.texture_margin_right = margin
	sb.texture_margin_top = margin
	sb.texture_margin_bottom = margin
	sb.content_margin_left = content.x
	sb.content_margin_top = content.y
	sb.content_margin_right = content.z
	sb.content_margin_bottom = content.w
	return sb


func leather_box() -> StyleBoxTexture:
	return texture_box("leather.png", 22, Vector4(28, 24, 28, 24))


## Etiqueta de papel creme com letra Anton escura, levemente torta, com fita crepe.
func make_paper_label(text: String, font_size := 30, angle_deg := -2.0, ink := true) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.add_theme_stylebox_override("panel", texture_box("paper.png" if ink else "brick.png", 12, Vector4(22, 6, 22, 8)))
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", title_font)
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", C_INK if ink else C_CREAM)
	pc.add_child(l)
	pc.rotation_degrees = angle_deg
	var fix := func(): pc.pivot_offset = pc.size / 2.0
	fix.call_deferred()
	pc.resized.connect(fix)
	return pc


func make_label(text: String, font_size: int, color: Color, center := false, wrap_text := false, bold := false) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	if bold:
		l.add_theme_font_override("font", title_font)
	else:
		l.add_theme_font_override("font", ui_font)
	if center:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if wrap_text:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func make_panel_box(bg := Color("#221B17"), border := C_LEATHER_LINE, border_width := 2, radius := 14) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(border_width)
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(28)
	s.shadow_color = Color(0, 0, 0, 0.45)
	s.shadow_size = 16
	return s


## Faz um nó surgir crescendo e aparecendo (usado em painéis e cartões).
func pop_in(node: Control, delay := 0.0, from_scale := 0.85) -> void:
	node.modulate.a = 0.0
	node.scale = Vector2(from_scale, from_scale)
	var setup := func():
		node.pivot_offset = node.size / 2.0
	setup.call_deferred()
	var tw := node.create_tween().set_parallel(true)
	tw.tween_property(node, "modulate:a", 1.0, 0.25).set_delay(delay)
	tw.tween_property(node, "scale", Vector2.ONE, 0.35).set_delay(delay) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Estilos: "dark" (couro, padrão), "paper" (etiqueta creme), "brick" (ação principal vermelha).
## Botões de alternar ficam creme quando marcados, como os chips da referência.
func make_button(text: String, font_size := 28, min_height := 72.0, style := "dark") -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, min_height)
	b.add_theme_font_size_override("font_size", font_size)
	b.add_theme_font_override("font", ui_bold)
	b.add_theme_stylebox_override("focus", focus_box)
	match style:
		"paper", "brick":
			var file := "paper.png" if style == "paper" else "brick.png"
			var ink := C_INK if style == "paper" else C_CREAM
			b.add_theme_font_override("font", title_font)
			var n := texture_box(file)
			var hv := texture_box(file)
			hv.modulate_color = Color(1.08, 1.05, 1.0)
			var pr := texture_box(file)
			pr.modulate_color = Color(0.82, 0.78, 0.72)
			b.add_theme_stylebox_override("normal", n)
			b.add_theme_stylebox_override("hover", hv)
			b.add_theme_stylebox_override("pressed", pr)
			b.add_theme_stylebox_override("hover_pressed", pr)
			b.add_theme_stylebox_override("disabled", pr)
			for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
				b.add_theme_color_override(c, ink)
			b.add_theme_color_override("font_disabled_color", Color(ink, 0.5))
		_:
			b.add_theme_stylebox_override("normal", _box(C_LEATHER))
			b.add_theme_stylebox_override("hover", _box(Color("#3A2E26")))
			var sel := texture_box("paper.png", 12, Vector4(16, 8, 16, 8))
			b.add_theme_stylebox_override("pressed", sel)
			b.add_theme_stylebox_override("hover_pressed", sel)
			b.add_theme_stylebox_override("disabled", _box(Color("#1E1814")))
			b.add_theme_color_override("font_color", C_CREAM)
			b.add_theme_color_override("font_hover_color", C_CREAM)
			b.add_theme_color_override("font_focus_color", C_CREAM)
			b.add_theme_color_override("font_pressed_color", C_INK)
			b.add_theme_color_override("font_hover_pressed_color", C_INK)
			b.add_theme_color_override("font_disabled_color", Color(C_MUTED, 0.45))
	return b


func icon_button(icon_name: String, size := 60.0) -> Button:
	var b := make_button("", 20, size)
	b.custom_minimum_size = Vector2(size, size)
	b.icon = icon(icon_name)
	b.expand_icon = true
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.add_theme_constant_override("icon_max_width", int(size * 0.5))
	return b


func _box(c: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = c
	s.border_color = C_LEATHER_LINE
	s.set_border_width_all(2)
	s.set_corner_radius_all(10)
	s.content_margin_left = 20
	s.content_margin_right = 20
	s.content_margin_top = 10
	s.content_margin_bottom = 10
	return s
