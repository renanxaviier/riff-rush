extends Node2D
## Tela de jogo: toca o áudio, desenha a pista em perspectiva, julga os toques
## e cuida dos efeitos (faíscas, ondas, brilho aditivo, tremor, pulso na batida).

const LANE_COLORS := [Color("#3FBF4A"), Color("#E0352B"), Color("#F2C230"), Color("#2F7FE0"), Color("#F07A1A")]
const OPEN_COLOR := Color("#9B59D0")
const MULT_COLORS := [Color("#EDE3CF"), Color("#F2C230"), Color("#F2A33A"), Color("#E0352B")]
const KEY_LANES := {
	KEY_A: 0, KEY_S: 1, KEY_D: 2, KEY_F: 3, KEY_G: 4,
	KEY_1: 0, KEY_2: 1, KEY_3: 2, KEY_4: 3, KEY_5: 4,
}

const WINDOW_PERFECT := 0.05   ## segundos de tolerância para "Perfeito"
const WINDOW_GOOD := 0.11      ## tolerância máxima para acertar
const LEAD_IN := 2.5           ## contagem antes da música
const BASE_LOOKAHEAD := 1.6    ## segundos que uma nota leva para descer a pista (velocidade 1x)
const PERSPECTIVE := 2.2
const Z_BOTTOM := -0.15
# Arte da mesa (art/ui/mesa.png, 1512x2688): medidas em pixels da imagem
const MESA_HIT := 2249.0       # barra dourada = linha de acerto
const MESA_VANISH := -638.7    # ponto de fuga das bordas
const MESA_RATE := 0.2508      # meia-largura das 5 pistas por pixel abaixo do ponto de fuga
const MESA_CX := 753.5         # centro das pistas
const MESA_TOP := 300.0        # onde a mesa termina (esfumaçado) lá no fundo
const SQUASH := 0.55
const NOTE_POINTS := 50
const SUSTAIN_POINTS_PER_SEC := 50.0
const MAX_PARTICLES := 450
const SP_COLOR := Color("#FF6A1A")   ## especial = fogo
const METER_HIT := 0.018                 ## quanto o termômetro sobe por acerto
const METER_MISS := {"Easy": 0.035, "Medium": 0.045, "Hard": 0.055, "Expert": 0.065}
const SP_PER_PHRASE := 0.25              ## cada frase completa enche 1/4 da barra
const SP_FULL_BEATS := 32.0              ## barra cheia dura 32 batidas
const STAR_RATIOS := [0.3, 0.75, 1.3, 2.0, 2.8]   ## pontos / pontuação-base para 1..5 estrelas


class Particle:
	var pos: Vector2
	var vel: Vector2
	var life: float
	var max_life: float
	var color: Color
	var size: float


class Ring:
	var pos: Vector2
	var age := 0.0
	var duration := 0.4
	var color: Color
	var radius: float
	var width := 6.0


enum State { LOADING, COUNTDOWN, PLAYING, PAUSED, FAILING, FINISHED }

var state: State = State.LOADING
var paused_from: State = State.COUNTDOWN
var chart := ChartParser.new()
var notes: Array[ChartNote] = []
var beats := PackedFloat32Array()
var players: Array[AudioStreamPlayer] = []
var master: AudioStreamPlayer = null
var guitar_player: AudioStreamPlayer = null
var song_length := 0.0
var chart_end := 0.0
var lookahead := BASE_LOOKAHEAD
var calibration := 0.0
var elapsed := 0.0
var audio_started := false
var current_t := -LEAD_IN

var next_index := 0
var section_marks: Array = []   ## [{time, name}] do chart
var next_section := 0
var holding: Array[ChartNote] = []
var lane_presses: Array[int] = [0, 0, 0, 0, 0]
var touch_lanes := {}
var joy_axis_down := {}   # gatilhos L2/R2 funcionam como botões

var score := 0.0
var display_score := 0.0
var combo := 0
var max_combo := 0
var hits := 0
var perfects := 0
var misses := 0
var last_mult := 1

# --- termômetro, especial e estrelas
var meter := 0.5
var sp_energy := 0.0
var sp_active := false
var sp_flash := 0.0
var phrase_left := {}      # frase -> notas que faltam
var phrase_failed := {}    # frase -> true quando errou alguma nota dela
var base_score := 1.0
var meter_warn := 0.0

# --- partida contra amigo
var mp := false
var net_timer := 0.0
var opp := {"score": 0, "meter": 0.5, "combo": 0, "mult": 1, "sp": false, "failed": false, "prog": 0.0}
var opp_end: Dictionary = {}
var opp_left := false
var my_end: Dictionary = {}
var mp_result_label: Label = null

# --- efeitos
var fx: Node2D
var hud: Node2D
var font: Font
var big_font: Font
var rng := RandomNumberGenerator.new()
var particles: Array[Particle] = []
var rings: Array[Ring] = []
var flashes: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0]
var miss_flashes: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0]
var bg_stars: Array[Vector3] = []
var shake := 0.0
var beat_index := 0
var beat_pulse := 0.0
var bar_pulse := 0.0
var mult_pop := 0.0
var judgement := ""
var judgement_color := Color.WHITE
var judgement_age := 99.0
var banner := ""
var banner_age := 99.0
var time_alive := 0.0

var overlay: CanvasLayer = null

# --- palco, personagem e cenário
var stage: Node2D
var stage_glow: Node2D
var stage_land := false
var tex_stage: Texture2D
var tex_wood: Texture2D
var tex_mesa: Texture2D
var tex_meter: Array[Texture2D] = []    # 8 estágios do termômetro (8 = especial ativo)
var tex_raio: Array[Texture2D] = []     # 8 estágios do botão do raio
var tex_mult := {}                      # 1,2,3,4,8 -> selo; 0 -> moldura
var tex_star := {}                      # vazia, meia, cheia, especial
var tex_note := {}                      # "nota_0", "nota_brilho_0", "estrela_0", ..., "nota_ciano"
var tex_paper: Texture2D
var tex_sparks: Texture2D
var tex_smoke: Texture2D
var tex_flares: Array = []
var tex_crowd: Array[Texture2D] = []
var char_tex: Array[Texture2D] = []
var smoke_puffs: Array[Vector3] = []
var pose := 0              ## 0 parado, 1 tocando, 2 overdrive, 3 erro, 4 vitória
var pose_pop := 0.0
var err_timer := 0.0
var pyro_timer := 0.0
var did_fail := false
var last_points := 0
var fire_loop: Array[Texture2D] = []   ## chama contínua (12 quadros)
var fire_hit: Array[Texture2D] = []    ## impacto de nota (12 quadros)
var fire_jet: Array[Texture2D] = []    ## jato de pirotecnia (8 quadros)
var bursts: Array[Vector4] = []        ## x, y, idade, tamanho
var jet_age := 99.0


# ================================================================ preparação

func _ready() -> void:
	font = Global.ui_font
	big_font = Global.title_font
	calibration = Global.audio_offset_ms / 1000.0
	lookahead = BASE_LOOKAHEAD / Global.note_speed
	rng.randomize()
	for i in 70:
		bg_stars.append(Vector3(rng.randf(), rng.randf(), rng.randf_range(0.2, 1.0)))

	# Camada de brilho (mistura aditiva) e camada do placar, desenhadas por cima da pista.
	fx = Node2D.new()
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	fx.material = mat
	add_child(fx)
	fx.draw.connect(_draw_fx)
	hud = Node2D.new()
	add_child(hud)
	hud.draw.connect(_draw_hud)
	_setup_stage()

	var song: Dictionary = Global.selected_song
	if song.is_empty():
		_go_to_menu.call_deferred()
		return
	if not chart.load_file(String(song["chart"])):
		_show_error("Não consegui ler o arquivo de notas (.chart).")
		return
	notes = chart.get_notes(Global.play_difficulty, float(song.get("delay", 0.0)))
	section_marks = chart.section_marks(float(song.get("delay", 0.0)))
	if notes.is_empty():
		_show_error("Esta dificuldade não tem notas.")
		return

	for p in song["audio"]:
		var path: String = p
		var stream: AudioStream = Global.load_audio(path)
		if stream == null:
			continue
		var pl := AudioStreamPlayer.new()
		pl.stream = stream
		add_child(pl)
		players.append(pl)
		if master == null or stream.get_length() > master.stream.get_length():
			master = pl
		if path.get_file().to_lower().begins_with("guitar"):
			guitar_player = pl
	if players.is_empty():
		_show_error("Não consegui abrir o áudio. Use arquivos .ogg ou .mp3.")
		return
	if players.size() == 1:
		guitar_player = null  # só abaixa a guitarra se ela estiver num arquivo separado

	for n in notes:
		chart_end = maxf(chart_end, n.end_time)
		if n.phrase >= 0:
			phrase_left[n.phrase] = int(phrase_left.get(n.phrase, 0)) + 1
		base_score += NOTE_POINTS + (n.end_time - n.time) * SUSTAIN_POINTS_PER_SEC
	mp = Global.is_mp() and Net.is_open()
	if mp:
		Net.message.connect(_on_net_message)
		Net.disconnected.connect(_on_net_lost)
	song_length = maxf(master.stream.get_length(), chart_end + 1.0)
	beats = chart.beat_times(song_length + lookahead)
	state = State.COUNTDOWN


# ================================================================ relógio e lógica

func _process(delta: float) -> void:
	time_alive += delta
	if state == State.COUNTDOWN or state == State.PLAYING:
		elapsed += delta
		if state == State.COUNTDOWN and elapsed >= LEAD_IN:
			for pl in players:
				pl.play()
			audio_started = true
			state = State.PLAYING
		current_t = _song_time()
		_update_held_hopos()
		_update_notes(delta)
		_update_sections()
		_update_beat()
		_update_special(delta)
		if state == State.PLAYING and (current_t > chart_end + 3.0 or not _any_playing()) and current_t > 1.0:
			_finish()
	_update_fx(delta)
	_update_character(delta)
	stage.queue_redraw()
	stage_glow.queue_redraw()
	if mp:
		net_timer -= delta
		if net_timer <= 0.0 and (state == State.PLAYING or state == State.COUNTDOWN):
			net_timer = 0.1
			_send_state()
	queue_redraw()
	fx.queue_redraw()
	hud.queue_redraw()


## HOPO e tap: se o dedo já está na pista quando a nota chega, ela conta sozinha
## (como martelar/puxar a corda sem palhetar). HOPO só vale com a sequência viva.
func _update_held_hopos() -> void:
	if state != State.PLAYING:
		return
	var i := next_index
	while i < notes.size():
		var n := notes[i]
		if n.time > current_t + 0.03:
			break
		if not n.hit and not n.missed and n.kind != 0 and absf(n.time - current_t) <= 0.05:
			var held: bool = lane_presses.max() > 0 if n.lane == 5 else lane_presses[n.lane] > 0
			if held and (n.kind == 2 or combo > 0):
				_hit(n, absf(n.time - current_t))
		i += 1


## Nome da parte da música (Intro, Verso, Refrão, Solo...) aparece pequeno no alto.
func _update_sections() -> void:
	while next_section < section_marks.size() and float(section_marks[next_section]["time"]) <= current_t:
		var raw := String(section_marks[next_section]["name"])
		next_section += 1
		if state != State.PLAYING or current_t < 0.5:
			continue
		var word := raw.get_slice(" ", 0).to_lower()
		var names := {"intro": "INTRO", "verse": "VERSO", "chorus": "REFRÃO", "solo": "SOLO!", "outro": "FINAL",
			"bridge": "PONTE"}
		if banner_age < 1.0 and banner != "":
			continue  # não atropela aviso mais importante
		banner = String(names.get(word, raw.to_upper()))
		banner_age = 0.0


func _update_special(delta: float) -> void:
	if sp_active:
		sp_energy -= delta / (chart.seconds_per_beat_at(current_t) * SP_FULL_BEATS)
		meter = minf(1.0, meter + 0.04 * delta)  # o público adora o especial
		if sp_energy <= 0.0:
			sp_energy = 0.0
			sp_active = false
	meter_warn = maxf(0.0, meter_warn - delta)
	if sp_active and rng.randf() < (0.3 if Global.fx_light else 0.8):
		var vp := get_viewport_rect().size
		var rail := -0.56 if rng.randf() < 0.5 else 4.56
		var p := _pt(vp, rail, rng.randf_range(Z_BOTTOM, 0.5))
		_spawn(p, Vector2(rng.randf_range(-40, 40), rng.randf_range(-380, -180)), rng.randf_range(0.4, 0.8),
			Color(1.0, rng.randf_range(0.45, 0.7), 0.2), rng.randf_range(1.5, 3.5))
	sp_flash = maxf(0.0, sp_flash - delta * 2.0)


func _activate_special() -> void:
	if sp_active or sp_energy < 0.5 or (state != State.PLAYING and state != State.COUNTDOWN):
		return
	sp_active = true
	sp_flash = 1.0
	pyro_timer = 2.5
	jet_age = 0.0
	banner = "ESPECIAL!"
	banner_age = 0.0
	var vp := get_viewport_rect().size
	for l in 5:
		_add_ring(Vector2(_x(vp, l, 0.0), _hit_y(vp)), SP_COLOR, _lw(vp) * 1.6, 0.7, 12.0)
	shake = maxf(shake, 5.0)
	Global.rumble(0.8, 0.8, 0.35)
	if last_mult < _multiplier():
		mult_pop = 1.0
	last_mult = _multiplier()


func _phrase_progress(n: ChartNote) -> void:
	if n.phrase < 0 or phrase_failed.has(n.phrase):
		return
	phrase_left[n.phrase] = int(phrase_left.get(n.phrase, 1)) - 1
	if int(phrase_left[n.phrase]) <= 0:
		var was_ready := sp_energy >= 0.5
		sp_energy = minf(1.0, sp_energy + SP_PER_PHRASE)
		sp_flash = 1.0
		var vp := get_viewport_rect().size
		for l in 5:
			_add_ring(Vector2(_x(vp, l, 0.0), _hit_y(vp)), SP_COLOR, _lw(vp) * 0.9, 0.45, 6.0)
		Global.rumble(0.4, 0.0, 0.12)
		if not was_ready and sp_energy >= 0.5 and not sp_active:
			banner = "ESPECIAL PRONTO!"
			banner_age = 0.0


## Estrelas conquistadas (0..5) e quanto falta para a próxima (0..1), pela pontuação.
func _stars_now() -> Vector2:
	var ratio := score / base_score
	var stars := 0
	for r in STAR_RATIOS:
		if ratio >= float(r):
			stars += 1
	if stars >= 5:
		return Vector2(5, 1.0)
	var lo: float = 0.0 if stars == 0 else float(STAR_RATIOS[stars - 1])
	var hi: float = STAR_RATIOS[stars]
	return Vector2(stars, clampf((ratio - lo) / (hi - lo), 0.0, 1.0))


## Tempo atual da música em segundos (negativo durante a contagem).
func _song_time() -> float:
	var t := elapsed - LEAD_IN
	if audio_started and master.playing:
		t = master.get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency()
	t -= calibration
	return maxf(t, current_t)  # nunca volta no tempo


func _any_playing() -> bool:
	for pl in players:
		if pl.playing:
			return true
	return false


func _update_beat() -> void:
	while beat_index < beats.size() and beats[beat_index] <= current_t:
		beat_pulse = 1.0
		if beat_index % 4 == 0:
			bar_pulse = 1.0
		beat_index += 1


func _update_notes(delta: float) -> void:
	var i := next_index
	while i < notes.size():
		var n := notes[i]
		if n.time > current_t - WINDOW_GOOD:
			break
		if not n.hit and not n.missed:
			n.missed = true
			if n.phrase >= 0:
				phrase_failed[n.phrase] = true
			_miss(n.lane)
		i += 1
	while next_index < notes.size() and (notes[next_index].hit or notes[next_index].missed):
		next_index += 1

	var vp := get_viewport_rect().size
	for n in holding.duplicate():
		if current_t >= n.end_time:
			n.holding = false
			holding.erase(n)
			continue
		score += SUSTAIN_POINTS_PER_SEC * delta * _multiplier()
		var lane: int = 2 if n.lane == 5 else n.lane
		flashes[lane] = maxf(flashes[lane], 0.45)
		if rng.randf() < 0.7:
			var c: Color = OPEN_COLOR if n.lane == 5 else LANE_COLORS[lane]
			var p := Vector2(_x(vp, lane, 0.0), _hit_y(vp))
			_spawn(p + Vector2(rng.randf_range(-10, 10), 0),
				Vector2(rng.randf_range(-120, 120), rng.randf_range(-420, -200)),
				rng.randf_range(0.25, 0.45), c.lightened(0.4), rng.randf_range(2.0, 4.5))


func _base_mult() -> int:
	return mini(4, 1 + int(combo / 10.0))


func _multiplier() -> int:
	return _base_mult() * 2 if sp_active else _base_mult()


func _press_lane(lane: int) -> void:
	lane_presses[lane] += 1
	if state != State.PLAYING and state != State.COUNTDOWN:
		return
	var best: ChartNote = null
	var best_d := INF
	var i := next_index
	while i < notes.size():
		var n := notes[i]
		if n.time > current_t + WINDOW_GOOD:
			break
		if not n.hit and not n.missed and (n.lane == lane or n.lane == 5):
			var d := absf(n.time - current_t)
			if d <= WINDOW_GOOD and d < best_d:
				best = n
				best_d = d
		i += 1
	if best != null:
		_hit(best, best_d)


func _release_lane(lane: int) -> void:
	lane_presses[lane] = maxi(0, lane_presses[lane] - 1)
	if lane_presses[lane] > 0:
		return
	var none_pressed: bool = lane_presses.max() == 0
	for n in holding.duplicate():
		if n.lane == lane or (n.lane == 5 and none_pressed):
			n.holding = false
			holding.erase(n)


func _release_all() -> void:
	touch_lanes.clear()
	for i in 5:
		lane_presses[i] = 0
	for n in holding:
		n.holding = false
	holding.clear()


func _hit(n: ChartNote, diff: float) -> void:
	n.hit = true
	hits += 1
	combo += 1
	max_combo = maxi(max_combo, combo)
	last_points = NOTE_POINTS * _multiplier()
	score += last_points
	var perfect := diff <= WINDOW_PERFECT
	if perfect:
		perfects += 1
		_judge("PERFEITO!", Color("#ffdc00"))
	else:
		_judge("BOM", Color("#7fdbff"))
	_burst(n.lane, perfect)
	if (sp_active or perfect) and not fire_hit.is_empty() and not (Global.fx_light and not sp_active):
		var vp := get_viewport_rect().size
		var lanes: Array = [n.lane] if n.lane < 5 else [0, 1, 2, 3, 4]
		for l in lanes:
			bursts.append(Vector4(_x(vp, l, 0.0), _hit_y(vp), 0.0, _lw(vp) * (1.7 if sp_active else 1.15)))
	if guitar_player:
		guitar_player.volume_db = 0.0
	meter = minf(1.0, meter + METER_HIT * (2.0 if sp_active else 1.0))
	_phrase_progress(n)
	if n.is_sustain():
		n.holding = true
		holding.append(n)

	var mult := _multiplier()
	if mult > last_mult:
		mult_pop = 1.0
		_mult_wave(mult)
	last_mult = mult
	if combo % 50 == 0:
		banner = "%d SEGUIDAS!" % combo
		banner_age = 0.0
		pyro_timer = 1.6
		jet_age = 0.0
		Global.rumble(0.3, 0.5, 0.25)


func _miss(lane: int) -> void:
	if combo >= 5:
		err_timer = 0.6  # o personagem erra junto
	misses += 1
	if combo >= 10:
		shake = 14.0  # perder um combo grande treme mais
	else:
		shake = maxf(shake, 6.0)
	combo = 0
	last_mult = 1
	_judge("ERROU", Color("#ff4136"))
	Global.rumble(0.6, 0.25, 0.14)
	meter = maxf(0.0, meter - float(METER_MISS.get(Global.play_difficulty, 0.05)))
	if meter < 0.25:
		meter_warn = 1.0
	if meter <= 0.0 and not Global.no_fail and state == State.PLAYING:
		_fail()
	if lane == 5:
		for i in 5:
			miss_flashes[i] = 1.0
	else:
		miss_flashes[lane] = 1.0
	if guitar_player:
		guitar_player.volume_db = -30.0  # a guitarra "some" quando você erra


func _judge(text: String, color: Color) -> void:
	judgement = text
	judgement_color = color
	judgement_age = 0.0


# ================================================================ efeitos

func _spawn(pos: Vector2, vel: Vector2, life: float, color: Color, size: float) -> void:
	if particles.size() >= MAX_PARTICLES:
		particles.pop_front()
	var p := Particle.new()
	p.pos = pos
	p.vel = vel
	p.life = life
	p.max_life = life
	p.color = color
	p.size = size
	particles.append(p)


func _add_ring(pos: Vector2, color: Color, radius: float, duration := 0.4, width := 6.0) -> void:
	var r := Ring.new()
	r.pos = pos
	r.color = color
	r.radius = radius
	r.duration = duration
	r.width = width
	rings.append(r)


func _burst(lane: int, perfect: bool) -> void:
	var vp := get_viewport_rect().size
	var lw := _lw(vp)
	var lanes: Array[int] = [lane]
	if lane == 5:
		lanes = [0, 1, 2, 3, 4]
	for l in lanes:
		var c: Color = OPEN_COLOR if lane == 5 else LANE_COLORS[l]
		flashes[l] = 1.0
		var p := Vector2(_x(vp, l, 0.0), _hit_y(vp))
		var count := 18 if perfect else 11
		if lane == 5:
			count = 7
		for i in count:
			var ang := rng.randf_range(-PI * 0.92, -PI * 0.08)
			var spd := rng.randf_range(260.0, 760.0) * (1.15 if perfect else 1.0)
			_spawn(p, Vector2(cos(ang), sin(ang)) * spd, rng.randf_range(0.35, 0.75),
				c.lerp(Color("#FFC860"), 0.6).lightened(rng.randf() * 0.3), rng.randf_range(2.5, 6.0))
		_add_ring(p, c, lw * 0.85, 0.35, 7.0)
		if perfect:
			_add_ring(p, Color(1, 0.85, 0.55), lw * 0.55, 0.25, 4.0)


## Onda que atravessa a pista quando o multiplicador sobe.
func _mult_wave(_mult: int) -> void:
	var vp := get_viewport_rect().size
	var c: Color = MULT_COLORS[_base_mult() - 1]
	for l in 5:
		_add_ring(Vector2(_x(vp, l, 0.0), _hit_y(vp)), c, _lw(vp) * 0.7, 0.4, 5.0)
	Global.rumble(0.4, 0.0, 0.1)


func _update_fx(delta: float) -> void:
	for i in 5:
		flashes[i] = maxf(0.0, flashes[i] - delta * 4.0)
		miss_flashes[i] = maxf(0.0, miss_flashes[i] - delta * 3.0)
	beat_pulse = maxf(0.0, beat_pulse - delta * 4.0)
	bar_pulse = maxf(0.0, bar_pulse - delta * 2.5)
	mult_pop = maxf(0.0, mult_pop - delta * 3.0)
	judgement_age += delta
	banner_age += delta
	display_score = lerpf(display_score, score, minf(1.0, delta * 10.0))

	var alive: Array[Particle] = []
	for p in particles:
		p.life -= delta
		if p.life <= 0.0:
			continue
		p.vel.y += 1400.0 * delta
		p.vel *= 1.0 - 1.5 * delta
		p.pos += p.vel * delta
		alive.append(p)
	particles = alive

	var live_rings: Array[Ring] = []
	for r in rings:
		r.age += delta
		if r.age < r.duration:
			live_rings.append(r)
	rings = live_rings

	shake = 0.0  # tela fixa: tremida cansava a vista
	position = Vector2.ZERO
	hud.position = Vector2.ZERO


# ================================================================ entrada

func _input(event: InputEvent) -> void:
	if _handle_joy(event):
		return
	var touch := event as InputEventScreenTouch
	if touch:
		if touch.pressed:
			if _pause_area().has_point(touch.position):
				_toggle_pause()
				return
			if state == State.PAUSED or state == State.FINISHED or state == State.LOADING or state == State.FAILING:
				return
			if _special_hit_area().has_point(touch.position):
				_activate_special()
				return
			var lane := _lane_at(touch.position.x)
			touch_lanes[touch.index] = lane
			_press_lane(lane)
		elif touch_lanes.has(touch.index):
			_release_lane(int(touch_lanes[touch.index]))
			touch_lanes.erase(touch.index)
		return

	var drag := event as InputEventScreenDrag
	if drag:
		if touch_lanes.has(drag.index):
			var lane := _lane_at(drag.position.x)
			var old: int = touch_lanes[drag.index]
			if lane != old:
				_release_lane(old)
				touch_lanes[drag.index] = lane
				_press_lane(lane)
		return

	var key := event as InputEventKey
	if key and not key.echo:
		var lane: int = KEY_LANES.get(key.physical_keycode, -1)
		if lane >= 0:
			if key.pressed:
				if state != State.PAUSED and state != State.FINISHED:
					_press_lane(lane)
			elif lane_presses[lane] > 0:
				_release_lane(lane)
		elif key.pressed and (key.keycode == KEY_ESCAPE or key.keycode == KEY_P):
			_toggle_pause()
		elif key.pressed and key.keycode == KEY_SPACE:
			_activate_special()


## Controle de PS5 (ou outro): botões/gatilhos configurados em Ajustes. Options pausa.
func _handle_joy(event: InputEvent) -> bool:
	var jb := event as InputEventJoypadButton
	if jb and jb.button_index == JOY_BUTTON_START:
		if jb.pressed:
			_toggle_pause()
		return true
	# Triângulo, touchpad ou Create ativam o especial (se não estiverem usados numa pista)
	if jb and jb.pressed and not Global.joy_bindings.has(Global.joy_binding_of(event)) and \
			(jb.button_index == JOY_BUTTON_Y or jb.button_index == JOY_BUTTON_TOUCHPAD or jb.button_index == JOY_BUTTON_BACK):
		if state == State.PLAYING or state == State.COUNTDOWN:
			_activate_special()
			return true
	var binding: String = Global.joy_binding_of(event)
	if binding == "":
		return false
	var pressed := false
	if jb:
		pressed = jb.pressed
	else:
		var jm := event as InputEventJoypadMotion
		var was: bool = joy_axis_down.get(binding, false)
		pressed = jm.axis_value > (0.3 if was else 0.5)  # histerese para o gatilho não "tremer"
		if pressed == was:
			return true
		joy_axis_down[binding] = pressed
	var lane: int = Global.joy_bindings.find(binding)
	if lane < 0:
		return false
	if state == State.PAUSED or state == State.FINISHED or state == State.FAILING:
		return false  # deixa o X navegar nos menus
	if pressed:
		_press_lane(lane)
	elif lane_presses[lane] > 0:
		_release_lane(lane)
	return true


func _lane_at(x: float) -> int:
	var vp := get_viewport_rect().size
	var lw := _lw(vp)
	var left := vp.x * 0.5 - lw * 2.5
	return clampi(int(floor((x - left) / lw)), 0, 4)


## Botão redondo do especial (fora da pista).
func _special_center(vp: Vector2) -> Vector2:
	if _is_landscape(vp):
		return Vector2(vp.x - 130.0, vp.y - 170.0)
	return Vector2(vp.x - 72.0, vp.y * 0.43)


func _special_radius(vp: Vector2) -> float:
	return 66.0 if _is_landscape(vp) else 56.0


func _special_hit_area() -> Rect2:
	var vp := get_viewport_rect().size
	var c := _special_center(vp)
	var r := _special_radius(vp) + 18.0
	return Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0)


func _pause_area() -> Rect2:
	var vp := get_viewport_rect().size
	return Rect2(vp.x - 130.0, 0.0, 130.0, 130.0)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_GO_BACK_REQUEST:
			if state == State.PAUSED:
				_resume.call_deferred()
			elif state == State.FINISHED:
				_go_to_menu.call_deferred()
			elif state == State.FAILING:
				pass
			else:
				_pause.call_deferred()
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED:
			_pause.call_deferred()  # adiado: nesse momento o Godot não deixa criar a tela de pausa


# ================================================================ pausa / fim

func _toggle_pause() -> void:
	if state == State.PAUSED:
		_resume()
	else:
		_pause()


func _pause() -> void:
	if state != State.PLAYING and state != State.COUNTDOWN:
		return
	paused_from = state
	state = State.PAUSED
	for pl in players:
		pl.stream_paused = true
	_release_all()
	if mp:
		_show_overlay("Pausado", "Seu amigo continua tocando!", [["Continuar", _resume], ["Desistir", _give_up]])
	else:
		_show_overlay("Pausado", "", [["Continuar", _resume], ["Recomeçar", _restart], ["Sair", _go_to_menu]])


func _resume() -> void:
	if state != State.PAUSED:
		return
	_clear_overlay()
	state = paused_from
	for pl in players:
		pl.stream_paused = false


func _give_up() -> void:
	_clear_overlay()
	state = State.PLAYING
	for pl in players:
		pl.stream_paused = false
	_fail()


func _finish() -> void:
	state = State.FINISHED
	for pl in players:
		var tw := create_tween()
		tw.tween_property(pl, "volume_db", -60.0, 1.0)
		tw.tween_callback(pl.stop)
	_release_all()
	_show_results(false)


## Derrota: o público vaia, a música "morre" e aparece a tela de derrota.
func _fail() -> void:
	did_fail = true
	state = State.FAILING
	_release_all()
	sp_active = false
	banner = "O PÚBLICO VAIOU!"
	banner_age = 0.0
	shake = 18.0
	Global.rumble(1.0, 1.0, 0.6)
	for pl in players:
		var tw := create_tween().set_parallel(true)
		tw.tween_property(pl, "pitch_scale", 0.35, 1.6).set_ease(Tween.EASE_IN)
		tw.tween_property(pl, "volume_db", -40.0, 1.6).set_ease(Tween.EASE_IN)
	var t := create_tween()
	t.tween_interval(1.7)
	t.tween_callback(func():
		for pl in players:
			pl.stop()
		state = State.FINISHED
		_show_results(true))


func _show_results(failed: bool) -> void:
	var total := notes.size()
	var acc := 100.0 * hits / maxf(1.0, float(total))
	var stars := 0 if failed else maxi(1, int(_stars_now().x))
	var titles := ["SHOW COMPLETO", "SHOW COMPLETO", "BOM SHOW!", "MANDOU BEM!", "ARRASOU!", "LENDÁRIO!"]
	var title: String = "VAIADO!" if failed else String(titles[stars])

	var chart_path: String = Global.selected_song["chart"]
	var final_score := int(score)
	var is_record := false
	if not failed:
		var best: int = Global.get_best(chart_path, Global.play_difficulty)
		is_record = final_score > best
		if is_record:
			Global.set_best(chart_path, Global.play_difficulty, final_score)

	var buttons := [["Tocar de novo", _restart], ["Menu", _go_to_menu]]
	if mp:
		buttons = [["Voltar para a sala", _back_to_lobby], ["Sair da partida", _leave_match]]
	var col := _show_overlay(title, "", buttons)
	if not failed:
		Global.set_best_stars(chart_path, Global.play_difficulty, stars)
		# conta na nuvem (se entrou com Google): envia o resultado; o servidor guarda só se for recorde
		if Global.account and Global.account.is_logged_in():
			Global.account.submit(Global.selected_song, Global.play_difficulty, final_score, stars, acc, max_combo)
	var pose_tex := Global.char_texture(Global.character, 3 if failed else 4)
	if pose_tex:
		var pic := TextureRect.new()
		pic.texture = pose_tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.custom_minimum_size = Vector2(0, 110 if _is_landscape(get_viewport_rect().size) else 230)
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if failed:
			pic.modulate = Color(0.75, 0.6, 0.58)
		col.add_child(pic)
		col.move_child(pic, 0)
		Global.pop_in(pic, 0.15, 0.6)

	var star_row := HBoxContainer.new()
	star_row.alignment = BoxContainer.ALIGNMENT_CENTER
	star_row.add_theme_constant_override("separation", 10)
	col.add_child(star_row)
	col.move_child(star_row, 2)
	for i in 5:
		var st := StarIcon.new()
		st.filled = i < stars
		star_row.add_child(st)
		Global.pop_in(st, 0.3 + i * 0.15, 0.2)

	var score_label: Label = Global.make_label("0", 64, Global.C_CREAM, true, false, true)
	col.add_child(score_label)
	col.move_child(score_label, 3)
	var tw2 := create_tween()
	tw2.tween_interval(0.4)
	tw2.tween_method(func(v: float): score_label.text = str(int(v)), 0.0, float(final_score), 1.3) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var next_pos := 4
	if is_record:
		var rec: Label = Global.make_label("NOVO RECORDE!", 30, Global.C_AMBER, true, false, true)
		col.add_child(rec)
		col.move_child(rec, next_pos)
		next_pos += 1
		rec.modulate.a = 0.0
		tw2.tween_property(rec, "modulate:a", 1.0, 0.2)
		var blink := rec.create_tween().set_loops()
		blink.tween_interval(1.6)
		blink.tween_property(rec, "self_modulate", Color(1.6, 1.6, 1.6), 0.2)
		blink.tween_property(rec, "self_modulate", Color.WHITE, 0.3)

	var body := "Acertos: %d/%d (%.1f%%)\nPerfeitos: %d   Erros: %d\nMaior combo: %d" % [
		hits, total, acc, perfects, misses, max_combo]
	if failed:
		body = "Você chegou a %d%% da música.\n" % int(100.0 * clampf(current_t / maxf(chart_end, 0.01), 0.0, 1.0)) + body
	var stats: Label = Global.make_label(body, 24, Global.C_MUTED, true, true)
	col.add_child(stats)
	col.move_child(stats, next_pos)
	next_pos += 1

	if mp:
		my_end = {"t": "end", "score": final_score, "failed": failed, "acc": acc, "combo": max_combo}
		Net.send(my_end)
		mp_result_label = Global.make_label("", 30, Global.C_AMBER, true, true, true)
		col.add_child(mp_result_label)
		col.move_child(mp_result_label, next_pos)
		_update_mp_result()


# ================================================================ partida contra amigo

func _send_state() -> void:
	Net.send({"t": "state", "score": int(score), "meter": snappedf(meter, 0.01), "combo": combo,
		"mult": _multiplier(), "sp": sp_active, "failed": state == State.FAILING,
		"prog": snappedf(clampf(current_t / maxf(chart_end, 0.01), 0.0, 1.0), 0.01)})


func _on_net_message(msg: Dictionary) -> void:
	match str(msg.get("t", "")):
		"state":
			opp = msg
		"end":
			opp_end = msg
			opp["score"] = msg.get("score", 0)
			opp["failed"] = msg.get("failed", false)
			_update_mp_result()
		"opponent_left":
			opp_left = true
			banner = "SEU AMIGO SAIU"
			banner_age = 0.0
			_update_mp_result()


func _on_net_lost() -> void:
	opp_left = true
	mp = false
	banner = "CONEXÃO PERDIDA"
	banner_age = 0.0
	_update_mp_result()


func _update_mp_result() -> void:
	if mp_result_label == null or my_end.is_empty():
		return
	var opp_name := str(Global.mp.get("opponent", "Seu amigo"))
	if opp_left and opp_end.is_empty():
		mp_result_label.text = "%s saiu da partida. Vitória por W.O.!" % opp_name
		return
	if opp_end.is_empty():
		mp_result_label.text = "Aguardando %s terminar..." % opp_name
		return
	var my_failed := bool(my_end.get("failed", false))
	var op_failed := bool(opp_end.get("failed", false))
	var my_score := int(my_end.get("score", 0))
	var op_score := int(opp_end.get("score", 0))
	var won: bool
	if my_failed != op_failed:
		won = op_failed
	else:
		won = my_score >= op_score
	var line := "Você %d  x  %d %s" % [my_score, op_score, opp_name]
	if my_score == op_score and my_failed == op_failed:
		mp_result_label.text = "EMPATE!\n" + line
	elif won:
		mp_result_label.text = "VOCÊ VENCEU!\n" + line
		Global.rumble(0.5, 0.5, 0.4)
	else:
		mp_result_label.text = "%s VENCEU!\n" % opp_name.to_upper() + line


func _back_to_lobby() -> void:
	Global.go_to("res://scenes/lobby.tscn")


func _leave_match() -> void:
	Net.close()
	Global.go_to("res://scenes/menu.tscn")


func _show_error(message: String) -> void:
	state = State.FINISHED
	_show_overlay("Ops!", message, [["Voltar", _go_to_menu]])


func _restart() -> void:
	Global.go_to("res://scenes/game.tscn")


func _go_to_menu() -> void:
	Global.go_to("res://scenes/menu.tscn")


## Mostra uma janela central. Devolve a coluna (VBox) para quem quiser acrescentar coisas.
func _show_overlay(title: String, body: String, buttons: Array) -> VBoxContainer:
	_clear_overlay()
	overlay = CanvasLayer.new()
	add_child(overlay)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.0)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(dim)
	dim.create_tween().tween_property(dim, "color:a", 0.72, 0.25)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(center)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Global.leather_box())
	panel.custom_minimum_size = Vector2(560, 0)
	center.add_child(panel)
	Global.pop_in(panel)

	var land := _is_landscape(get_viewport_rect().size)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8 if land else 18)
	panel.add_child(col)
	var title_box := CenterContainer.new()
	title_box.add_child(Global.make_paper_label(title, 46, -2.5, title != "VAIADO!"))
	col.add_child(title_box)
	if body != "":
		col.add_child(Global.make_label(body, 28, Global.C_CREAM, true, true))
	var first: Button = null
	# deitado: botões lado a lado, para tudo caber na altura da tela
	var btn_box: BoxContainer = HBoxContainer.new() if land else VBoxContainer.new()
	btn_box.add_theme_constant_override("separation", 12 if land else 18)
	col.add_child(btn_box)
	for entry in buttons:
		var b: Button = Global.make_button(String(entry[0]), 28 if land else 30, 70 if land else 84, "brick" if first == null else "dark")
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(entry[1])
		btn_box.add_child(b)
		if first == null:
			first = b
	if first and Global.joy_mode:
		first.grab_focus.call_deferred()  # para navegar com o direcional e confirmar com X
	return col


func _clear_overlay() -> void:
	if overlay:
		overlay.queue_free()
		overlay = null


# ================================================================ geometria

func _is_landscape(vp: Vector2) -> bool:
	return vp.x > vp.y


func _lw(vp: Vector2) -> float:
	if _is_landscape(vp):
		return minf(vp.x * 0.6, vp.y * 0.8) / 5.0
	return minf(vp.x * 0.94, vp.y * 0.62) / 5.0


func _hit_y(vp: Vector2) -> float:
	return vp.y - (105.0 if _is_landscape(vp) else 210.0)


func _top_y(vp: Vector2) -> float:
	return vp.y * (0.05 if _is_landscape(vp) else 0.11)


func _scale(z: float) -> float:
	return 1.0 / (1.0 + PERSPECTIVE * z)


func _y(vp: Vector2, z: float) -> float:
	var s_min := _scale(1.0)
	return lerpf(_top_y(vp), _hit_y(vp), (_scale(z) - s_min) / (1.0 - s_min))


func _x(vp: Vector2, lane: float, z: float) -> float:
	return vp.x * 0.5 + (lane - 2.0) * _lw(vp) * _scale(z)


func _pt(vp: Vector2, lane: float, z: float) -> Vector2:
	return Vector2(_x(vp, lane, z), _y(vp, z))


func _z(time: float) -> float:
	return (time - current_t) / lookahead


func _rail_color() -> Color:
	if sp_active:
		return SP_COLOR.lerp(Color.WHITE, 0.3 * sin(time_alive * 10.0) + 0.3)
	var c: Color = MULT_COLORS[_base_mult() - 1]
	if _base_mult() == 4:
		c = c.lerp(Color.WHITE, 0.25 * sin(time_alive * 8.0) + 0.25)
	return c


# ================================================================ palco (camada de fundo, atrás da pista)

func _setup_stage() -> void:
	var layer := CanvasLayer.new()
	layer.layer = -1
	add_child(layer)
	stage = Node2D.new()
	layer.add_child(stage)
	stage.draw.connect(_draw_stage)
	stage_glow = Node2D.new()
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	stage_glow.material = mat
	layer.add_child(stage_glow)
	stage_glow.draw.connect(_draw_stage_glow)
	var vp := get_viewport_rect().size
	stage_land = _is_landscape(vp)
	tex_stage = Global.tex("res://art/stage/palco_horizontal.jpg" if stage_land else "res://art/stage/palco_vertical.jpg")
	tex_mesa = Global.tex("res://art/ui/mesa.png")
	for i in 8:
		tex_meter.append(Global.tex("res://art/hud/meter_%d.png" % (i + 1)))
		tex_raio.append(Global.tex("res://art/hud/raio_%d.png" % (i + 1)))
	for m: int in [1, 2, 3, 4, 8]:
		tex_mult[m] = Global.tex("res://art/hud/mult_%d.png" % m)
	tex_mult[0] = Global.tex("res://art/hud/mult_moldura.png")
	for lane in 5:
		for kind: String in ["nota_", "nota_brilho_", "estrela_", "estrela_brilho_"]:
			tex_note[kind + str(lane)] = Global.tex("res://art/notes/%s%d.png" % [kind, lane])
	tex_note["nota_ciano"] = Global.tex("res://art/notes/nota_ciano.png")
	for lane in 5:
		tex_note["hopo_%d" % lane] = Global.tex("res://art/notes/hopo_%d.png" % lane)
		tex_note["tap_%d" % lane] = Global.tex("res://art/notes/tap_%d.png" % lane)
	for k: String in ["aberta", "aberta_hopo", "aberta_tap"]:
		tex_note[k] = Global.tex("res://art/notes/%s.png" % k)
	tex_note["nota_ciano_brilho"] = Global.tex("res://art/notes/nota_ciano_brilho.png")
	for k: String in ["vazia", "meia", "cheia", "especial"]:
		tex_star[k] = Global.tex("res://art/hud/estrela_%s.png" % k)
	tex_paper = Global.tex("res://art/ui/paper.png")
	for i in 4:
		tex_crowd.append(Global.tex("res://art/crowd/crowd_%d.png" % (i + 1)))
	tex_sparks = Global.tex("res://art/fx/sparks_fountain.png")
	tex_smoke = Global.tex("res://art/fx/smoke.png")
	tex_flares = [Global.tex("res://art/fx/flare_amber.png"), Global.tex("res://art/fx/flare_red.png")]
	for p in 5:
		char_tex.append(Global.char_texture(Global.character, p))
	for i in 12:
		fire_loop.append(Global.tex("res://art/fx/fire/chama_%02d.png" % (i + 1)))
		fire_hit.append(Global.tex("res://art/fx/fire/impacto_%02d.png" % (i + 1)))
	for i in 8:
		fire_jet.append(Global.tex("res://art/fx/fire/jato_%02d.png" % (i + 1)))
	for i in 6:
		smoke_puffs.append(Vector3(rng.randf(), rng.randf_range(0.0, TAU), rng.randf_range(0.8, 1.6)))


## Retângulo da imagem do palco cobrindo a tela inteira.
func _stage_rect(vp: Vector2) -> Rect2:
	if tex_stage == null:
		return Rect2(Vector2.ZERO, vp)
	var ts := tex_stage.get_size()
	var s := maxf(vp.x / ts.x, vp.y / ts.y)
	var size := ts * s
	return Rect2((vp - size) / 2.0, size)


## Ponto da imagem do palco (0..1) na tela.
func _sp(vp: Vector2, u: float, v: float) -> Vector2:
	var r := _stage_rect(vp)
	return r.position + Vector2(u, v) * r.size


func _beat_phase() -> float:
	if beat_index <= 0 or beat_index >= beats.size():
		return fposmod(time_alive * 2.0, 1.0)
	var b0 := beats[beat_index - 1]
	var b1 := beats[beat_index]
	return clampf((current_t - b0) / maxf(b1 - b0, 0.05), 0.0, 1.0)


func _excitement() -> float:
	if state == State.FAILING:
		return 0.0
	var e := 0.25 + meter * 0.75
	if sp_active:
		e = 1.6
	return e


func _update_character(delta: float) -> void:
	err_timer = maxf(0.0, err_timer - delta)
	pose_pop = maxf(0.0, pose_pop - delta * 5.0)
	pyro_timer = maxf(0.0, pyro_timer - delta)
	jet_age += delta
	if sp_active and jet_age > 1.6:
		jet_age = 0.0  # jatos repetem enquanto o especial dura
	var live: Array[Vector4] = []
	for b in bursts:
		b.z += delta
		if b.z < 0.5:
			live.append(b)
	bursts = live
	var target := 1
	match state:
		State.LOADING, State.COUNTDOWN, State.PAUSED:
			target = 0
		State.FAILING:
			target = 3
		State.FINISHED:
			target = 3 if did_fail else 4
		_:
			if sp_active:
				target = 2
			elif err_timer > 0.0:
				target = 3
			elif holding.is_empty() and (next_index >= notes.size() or notes[next_index].time - current_t > 2.0):
				target = 0
	if target != pose:
		pose = target
		pose_pop = 1.0


func _draw_stage() -> void:
	var vp := get_viewport_rect().size
	var r := _stage_rect(vp)
	var ex := _excitement()
	var lit := 0.56 + 0.04 * beat_pulse * ex + 0.03 * bar_pulse
	var tint := Color(lit, lit * 0.96, lit * 0.92)
	if state == State.FAILING or (state == State.FINISHED and did_fail):
		tint = Color(0.5, 0.3, 0.28)
	elif meter < 0.25 and state == State.PLAYING:
		tint = tint.lerp(Color(0.75, 0.3, 0.25), 0.35 + 0.1 * sin(time_alive * 3.0))
	if tex_stage:
		stage.draw_texture_rect(tex_stage, r, false, tint)

	# personagem: no canto esquerdo do palco, fora do caminho das notas
	# (desenhado antes do público, que cobre os pés como numa vista da plateia)
	if Global.show_character and not char_tex.is_empty():
		_draw_character(vp, _beat_phase(), lit)

	_draw_crowd(vp, lit, ex)

	# fumaça rasteira na frente do palco, por cima das cabeças
	if tex_smoke and not Global.fx_light:
		var floor_y := _crowd_bottom(vp) - _crowd_h(vp) * 0.9
		for sp in smoke_puffs:
			var sx := fposmod(sp.x + time_alive * 0.015 * sp.z, 1.2) - 0.1
			var size := tex_smoke.get_size() * (vp.x / 900.0) * sp.z * 1.6
			var a := 0.10 + 0.04 * sin(time_alive * 0.7 + sp.y)
			stage.draw_texture_rect(tex_smoke, Rect2(Vector2(sx * vp.x - size.x / 2, floor_y - size.y * 0.7), size), false, Color(1, 0.9, 0.8, a))


## Base da fileira da frente do público (em px da tela).
func _crowd_bottom(vp: Vector2) -> float:
	return vp.y * (0.97 if stage_land else 0.56)


## Altura da fileira da frente do público.
func _crowd_h(vp: Vector2) -> float:
	return vp.y * (0.17 if stage_land else 0.078)


## Público em três fileiras presas ao chão: cada fileira continua em sombra
## até o fim da tela, então ninguém fica "solto no ar". Balança pouco, no ritmo.
func _draw_crowd(vp: Vector2, lit: float, ex: float) -> void:
	if tex_crowd.is_empty():
		return
	var bottom := _crowd_bottom(vp)
	var ch := _crowd_h(vp)
	var phase := _beat_phase()
	# [textura, escala, subida (em alturas da frente), cor das pessoas, cor da sombra, semente]
	var rows := [
		[3, 0.62, 0.95, Color(0.42, 0.30, 0.25), Color(0.12, 0.08, 0.07), 0.0],
		[1, 0.80, 0.52, Color(0.30, 0.21, 0.17), Color(0.07, 0.05, 0.04), 1.7],
		[2, 1.00, 0.0, Color(0.05, 0.035, 0.03), Color(0.035, 0.025, 0.02), 3.1],
	]
	if Global.fx_light:
		rows = [rows[2]]
	var glow := clampf(lit + 0.15, 0.6, 1.0)
	for R in rows:
		var t: Texture2D = tex_crowd[int(R[0])] if int(R[0]) < tex_crowd.size() else null
		if t == null:
			continue
		var h := ch * float(R[1])
		var row_bottom := bottom - ch * float(R[2])
		var body: Color = R[3]
		var shade: Color = R[4]
		var w := t.get_size().x * h / t.get_size().y
		var x := -fposmod(float(R[5]) * 97.0, w)
		var i := 0
		while x < vp.x:
			var amp := 0.05 * ex
			if sp_active:
				amp = 0.12
			var bounce := (0.5 - 0.5 * cos((phase + i * 0.23 + float(R[5])) * TAU)) * h * amp
			var tint := Color(body.r * glow, body.g * glow, body.b * glow, 1.0)
			stage.draw_texture_rect(t, Rect2(x, row_bottom - h - bounce, w + 1.0, h), false, tint)
			x += w
			i += 1
		# sombra contínua dos corpos até a base da tela (sem bordas duras)
		var top_fade := row_bottom - h * 0.45
		var solid := row_bottom - h * 0.08
		var clear := Color(shade, 0.0)
		stage.draw_polygon(PackedVector2Array([Vector2(0, top_fade), Vector2(vp.x, top_fade), Vector2(vp.x, solid), Vector2(0, solid)]),
			PackedColorArray([clear, clear, shade, shade]))
		stage.draw_rect(Rect2(0, solid, vp.x, vp.y - solid + 2.0), shade)


## Pés do personagem: canto esquerdo do palco, longe das notas e do botão de especial.
func _char_feet(vp: Vector2) -> Vector2:
	if stage_land:
		return Vector2(vp.x * 0.15, vp.y * 0.93)
	return Vector2(vp.x * 0.15, vp.y * 0.53)


func _char_h(vp: Vector2) -> float:
	return vp.y * (0.58 if stage_land else 0.25)


func _draw_character(vp: Vector2, phase: float, lit: float) -> void:
	var t: Texture2D = char_tex[pose]
	if t == null:
		return
	var feet := _char_feet(vp)
	var h := _char_h(vp)
	if pose == 4:
		h *= 1.12  # braço erguido na vitória
	var s := h / t.get_size().y
	var bob := 0.0
	var rot := 0.0
	var sx := 1.0
	var sy := 1.0
	match pose:
		0:  # parado, no ritmo
			bob = -absf(sin(phase * PI)) * h * 0.012
			rot = sin(time_alive * 1.6) * 0.015
		1:  # tocando
			bob = -absf(sin(phase * PI)) * h * 0.03
			rot = sin(phase * TAU) * 0.03
			sy = 1.0 - 0.025 * beat_pulse
			sx = 1.0 + 0.015 * beat_pulse
		2:  # overdrive: pulos e tremida
			bob = -absf(sin(phase * PI)) * h * 0.09
			rot = sin(phase * TAU) * 0.04
			sy = 1.0 - 0.05 * beat_pulse
		3:  # erro: tremida que some
			bob = 0.0
			rot = -0.04 * maxf(err_timer / 0.6, 1.0 if state != State.PLAYING else 0.0)
		4:  # vitória: saltinhos
			bob = -absf(sin(time_alive * 4.0)) * h * 0.06
			rot = sin(time_alive * 2.0) * 0.03
	var pop := 1.0 + pose_pop * 0.06
	var col := Color(lit + 0.35, lit + 0.3, lit + 0.25)
	if pose == 3:
		col = Color(lit + 0.4, lit + 0.15, lit + 0.12)
	stage.draw_set_transform(feet + Vector2(0, bob), rot, Vector2(s * sx * pop, s * sy * pop))
	stage.draw_texture(t, Vector2(-t.get_size().x / 2.0, -t.get_size().y), col)
	stage.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Luzes do palco em mistura aditiva: fachos que varrem, clarões e pirotecnia.
func _draw_stage_glow() -> void:
	var vp := get_viewport_rect().size
	var ex := _excitement()
	var lights: Array
	if stage_land:
		lights = [[0.20, 0.17], [0.31, 0.17], [0.69, 0.17], [0.80, 0.17], [0.32, 0.29], [0.45, 0.29], [0.55, 0.29], [0.68, 0.29]]
	else:
		lights = [[0.10, 0.135], [0.37, 0.14], [0.62, 0.14], [0.89, 0.135], [0.22, 0.33], [0.43, 0.33], [0.57, 0.33], [0.78, 0.33]]
	if Global.fx_light:
		lights = lights.slice(0, 4)
	var fail := state == State.FAILING or (state == State.FINISHED and did_fail)
	for i in lights.size():
		var src := _sp(vp, float(lights[i][0]), float(lights[i][1]))
		var amber := i % 3 != 1
		var c := Color(1.0, 0.72, 0.35) if amber else Color(1.0, 0.3, 0.2)
		if sp_active:
			c = Color(1.0, 0.55, 0.2)
		if fail:
			c = Color(0.9, 0.15, 0.1)
		var a := (0.06 + 0.04 * beat_pulse * ex + (0.08 if sp_active else 0.0)) * (0.4 if fail else 1.0)
		var sway := sin(time_alive * (0.5 + i * 0.07) + i * 1.3) * (0.45 if sp_active else 0.25)
		var dir := Vector2(sin(sway + (src.x / vp.x - 0.5) * 0.6), cos(sway)).normalized()
		var length := vp.y * 0.5
		var end := src + dir * length
		var side := Vector2(dir.y, -dir.x) * vp.x * 0.09
		stage_glow.draw_polygon(PackedVector2Array([src, end + side, end - side]),
			PackedColorArray([Color(c, a), Color(c, 0.0), Color(c, 0.0)]))
		var fl: Texture2D = tex_flares[0 if amber else 1]
		if fl:
			var fs := fl.get_size() * (0.8 + 0.5 * beat_pulse * ex) * (vp.x / 1080.0) * 1.4
			stage_glow.draw_texture_rect(fl, Rect2(src - fs / 2.0, fs), false, Color(1, 1, 1, 0.55 if not fail else 0.2))
	# celulares acesos na plateia durante o especial
	if sp_active and not Global.fx_light:
		var crowd_y := _crowd_bottom(vp) - _crowd_h(vp) * 1.75
		for k in 40:
			var x := fposmod(k * 0.6180339 , 1.0) * vp.x
			var y := crowd_y + fposmod(k * 0.371, 1.0) * _crowd_h(vp) * 0.9
			var tw := 0.5 + 0.5 * sin(time_alive * (3.0 + k % 5) + k)
			stage_glow.draw_circle(Vector2(x, y), 2.0 + 2.0 * tw, Color(1, 0.95, 0.8, 0.35 * tw))
	# pirotecnia nas laterais do palco
	if tex_sparks and (pyro_timer > 0.0 or sp_active):
		var pts := [[0.30, 0.68], [0.83, 0.68]] if stage_land else [[0.04, 0.47], [0.96, 0.47]]
		var k := clampf(pyro_timer, 0.0, 1.0) if not sp_active else 1.0
		for pp in pts:
			var base := _sp(vp, float(pp[0]), float(pp[1]))
			var hh := vp.y * (0.3 if stage_land else 0.2) * (0.8 + 0.25 * sin(time_alive * 30.0 + base.x))
			var ww := hh * tex_sparks.get_size().x / tex_sparks.get_size().y
			stage_glow.draw_texture_rect(tex_sparks, Rect2(base.x - ww / 2, base.y - hh, ww, hh), false, Color(1, 1, 1, 0.9 * k))
	# jatos de lança-chamas nas laterais do palco
	if not fire_jet.is_empty() and jet_age < 0.8:
		var frame := clampi(int(jet_age / 0.8 * 8.0), 0, 7)
		var jets := [[0.30, 0.70], [0.88, 0.70]] if stage_land else [[0.04, 0.47], [0.96, 0.47]]
		var jsize := fire_jet[0].get_size()
		for jp in jets:
			var base := _sp(vp, float(jp[0]), float(jp[1]))
			var hh := vp.y * (0.42 if stage_land else 0.26)
			var ww := hh * jsize.x / jsize.y
			stage_glow.draw_texture_rect(fire_jet[frame], Rect2(base.x - ww / 2.0, base.y - hh, ww, hh), false, Color(1, 1, 1, 0.95))

	# luz sobre o personagem
	if Global.show_character:
		# luz suave de contra, atrás do tronco
		var chest := _char_feet(vp) - Vector2(0, _char_h(vp) * 0.62)
		var pool := _char_h(vp) * 0.45
		stage_glow.draw_set_transform(chest, 0.0, Vector2(0.8, 1.0))
		stage_glow.draw_circle(Vector2.ZERO, pool, Color(1, 0.7, 0.35, 0.05))
		stage_glow.draw_circle(Vector2.ZERO, pool * 0.6, Color(1, 0.75, 0.4, 0.05))
		stage_glow.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ================================================================ desenho: pista (camada normal)

func _draw() -> void:
	var vp := get_viewport_rect().size
	_draw_highway(vp)
	_draw_beats(vp)
	_draw_mult_paint(vp)
	_draw_targets(vp)
	_draw_notes(vp)


## Transparência da pista: perto ela é sólida, longe deixa ver o palco e o personagem.
func _wood_alpha(z: float) -> float:
	return lerpf(0.97, 0.0, smoothstep(0.72, 1.0, z))


## Retângulo onde a arte da mesa é desenhada. A largura casa as 5 pistas com _lw;
## a altura casa o ponto de fuga da arte com o da projeção das notas (_top_y/_hit_y),
## então as notas correm exatamente sobre as divisórias desenhadas.
func _mesa_rect(vp: Vector2) -> Rect2:
	var hit := _hit_y(vp)
	var top := _top_y(vp)
	var s_min := _scale(1.0)
	var vanish := top - (hit - top) * s_min / (1.0 - s_min)  # onde a meia-largura vira zero
	var sx := 2.5 * _lw(vp) / (MESA_RATE * (MESA_HIT - MESA_VANISH))
	var sy := (hit - vanish) / (MESA_HIT - MESA_VANISH)
	var size := Vector2(tex_mesa.get_width() * sx, tex_mesa.get_height() * sy)
	return Rect2(Vector2(vp.x * 0.5 - MESA_CX * sx, hit - MESA_HIT * sy), size)


func _draw_highway(vp: Vector2) -> void:
	# A mesa é a arte pronta (art/ui/mesa.png), parada: sem tremer, sem emendas.
	if tex_mesa == null:
		return
	var tint := Color(1.12, 0.95, 0.82) if sp_active else Color(1, 1, 1)
	draw_texture_rect(tex_mesa, _mesa_rect(vp), false, tint)


func _draw_beats(vp: Vector2) -> void:
	# Só o início de cada compasso, bem discreto: a arte já tem os trastes fixos.
	var first := maxi(0, beat_index - 2)
	for i in range(first, beats.size()):
		if i % 4 != 0:
			continue
		var z := _z(beats[i])
		if z < 0.0:
			continue
		if z > 1.0:
			break
		var a := (1.0 - z) * 0.16 * _wood_alpha(z)
		draw_line(_pt(vp, -0.5, z), _pt(vp, 4.5, z), Color(1.0, 0.9, 0.7, a), 2.0)


## Multiplicador pintado na madeira, logo atrás dos alvos.
func _draw_mult_paint(_vp: Vector2) -> void:
	pass  # o multiplicador agora fica só no placar (canto superior esquerdo)


## Largura do corpo do botão na arte (art/notes/*.png, quadro de 240x150).
const NOTE_ART_W := 196.0


## Desenha um botão da arte com o centro do corpo em p e largura w na tela.
func _note_sprite(key: String, p: Vector2, w: float, tint := Color(1, 1, 1)) -> bool:
	var tex: Texture2D = tex_note.get(key)
	if tex == null:
		return false
	var ts := tex.get_size() * (w / NOTE_ART_W)
	draw_texture_rect(tex, Rect2(p - ts / 2.0, ts), false, tint)
	return true


func _draw_targets(vp: Vector2) -> void:
	var hy := _hit_y(vp)
	var w := _lw(vp) * 0.86
	for lane in 5:
		var center := Vector2(_x(vp, lane, 0.0), hy)
		var pressed := lane_presses[lane] > 0
		if pressed:  # apertado: o botão acende
			_note_sprite("nota_brilho_%d" % lane, center, w * 0.97)
		else:        # parado: o mesmo botão, apagado, para não confundir com as notas
			var tint := Color(0.5, 0.47, 0.44, 0.92)
			if sp_active:
				tint = Color(0.75, 0.55, 0.4, 0.95).lerp(Color(1, 0.8, 0.6), 0.3 * beat_pulse)
			if not _note_sprite("nota_%d" % lane, center, w, tint):
				_ellipse(self, center, w * 0.46, Color(LANE_COLORS[lane], 0.5))


func _draw_notes(vp: Vector2) -> void:
	var lw := _lw(vp)
	var start := maxi(0, next_index - 40)
	var last := start - 1
	for i in range(start, notes.size()):
		if notes[i].time - current_t > lookahead:
			break
		last = i
	# 1º todas as linhas de sustain, 2º as teclas: nenhuma linha passa por cima de tecla.
	for i in range(last, start - 1, -1):
		var n := notes[i]
		if not n.hit and not n.holding:
			_draw_note(vp, n, lw, true, false)
	for n in holding:
		_draw_note(vp, n, lw, true, false)
	# teclas de trás para a frente: as mais próximas ficam por cima
	for i in range(last, start - 1, -1):
		var n := notes[i]
		if not n.hit:
			_draw_note(vp, n, lw, false, true)


func _draw_note(vp: Vector2, n: ChartNote, lw: float, tail := true, head := true) -> void:
	var c: Color = OPEN_COLOR if n.lane == 5 else LANE_COLORS[n.lane]
	if n.missed:
		c = c.darkened(0.65)
		c.a = 0.45
	var z_head := _z(n.time)
	if tail and n.is_sustain():
		var z0 := 0.0 if n.holding else z_head
		z0 = maxf(z0, Z_BOTTOM)
		var z1 := minf(_z(n.end_time), 1.0)
		if z1 > z0:
			_draw_tail(vp, n.lane, z0, z1, c, lw, n.holding)
	if head and not n.hit and z_head >= Z_BOTTOM and z_head <= 1.0:
		_draw_head(vp, n, z_head, c, lw)


func _draw_tail(vp: Vector2, lane: int, z0: float, z1: float, c: Color, lw: float, active: bool) -> void:
	var center_lane := 2.0 if lane == 5 else float(lane)
	var half := lw * (2.2 if lane == 5 else 0.11)
	var col := c.lightened(0.3) if active else c.darkened(0.15)
	if active and sp_active:
		col = Color(1.0, 0.6, 0.2)
	var segments := 16 if active else 1
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	for k in segments + 1:
		var z := lerpf(z0, z1, float(k) / segments)
		var s := _scale(z)
		var wobble := 0.0
		if active:  # a corda "vibra" enquanto você segura
			wobble = sin(z * 40.0 - time_alive * 30.0) * lw * 0.02 * s
		var p := _pt(vp, center_lane, z)
		left.append(Vector2(p.x - half * s + wobble, p.y))
		right.append(Vector2(p.x + half * s + wobble, p.y))
	right.reverse()

	draw_colored_polygon(left + right, Color(0.1, 0.08, 0.07, 0.7 * c.a))
	# miolo colorido mais fino
	var l2 := PackedVector2Array()
	var r2 := PackedVector2Array()
	for k in segments + 1:
		var z := lerpf(z0, z1, float(k) / segments)
		var s := _scale(z)
		var wobble := 0.0
		if active:
			wobble = sin(z * 40.0 - time_alive * 30.0) * lw * 0.02 * s
		var p := _pt(vp, center_lane, z)
		l2.append(Vector2(p.x - half * 0.6 * s + wobble, p.y))
		r2.append(Vector2(p.x + half * 0.6 * s + wobble, p.y))
	r2.reverse()
	draw_colored_polygon(l2 + r2, Color(col, 0.95 * c.a))



func _draw_head(vp: Vector2, n: ChartNote, z: float, c: Color, lw: float) -> void:
	var s := _scale(z)
	var fade := clampf((1.0 - z) / 0.15, 0.0, 1.0)
	if n.lane == 5:  # nota aberta: barra roxa atravessando as 5 pistas
		var okey: String = ["aberta", "aberta_hopo", "aberta_tap"][clampi(n.kind, 0, 2)]
		var otex: Texture2D = tex_note.get(okey)
		var pc := _pt(vp, 2.0, z)
		if otex:
			var bw := _lw(vp) * s * 4.9          # largura do tubo (640 px na arte)
			var k := bw / 640.0
			var ts := Vector2(otex.get_width() * k, otex.get_height() * k * 0.55)  # achatada pela perspectiva
			var ot := Color(1, 1, 1, fade * c.a)
			if n.missed:
				ot = Color(0.35, 0.33, 0.32, 0.45 * fade)
			elif sp_active:
				ot = Color(0.6, 1.0, 1.0, fade)
			draw_texture_rect(otex, Rect2(pc - ts / 2.0, ts), false, ot)
			return
		var y := _y(vp, z)
		var x0 := _x(vp, -0.4, z)
		var x1 := _x(vp, 4.4, z)
		draw_line(Vector2(x0, y), Vector2(x1, y), Color(c, c.a * fade), 16.0 * s, true)
		return
	var p := _pt(vp, float(n.lane), z)
	var star := n.phrase >= 0 and not phrase_failed.has(n.phrase) and not n.missed
	# arte: normal, estrela (frase de especial) ou ciano (especial ligado).
	# HOPO usa a versão acesa (tampa brilhando); tap usa a acesa, menor e escurecida na borda.
	# tap: anel com raio (sempre a arte de tap); HOPO: tampa brilhante; ciano no especial; estrela na frase.
	var key := ""
	if n.kind == 2:
		key = "tap_%d" % n.lane
	elif sp_active and not n.missed:
		key = "nota_ciano_brilho" if n.kind == 1 else "nota_ciano"
	elif star:
		key = ("estrela_brilho_%d" if n.kind == 1 else "estrela_%d") % n.lane
	else:
		key = ("hopo_%d" if n.kind == 1 else "nota_%d") % n.lane
	var w := lw * 0.86 * s
	var tint := Color(1, 1, 1, fade)
	if n.kind == 2 and sp_active and not n.missed:
		tint = Color(0.6, 1.0, 1.0, fade)
	if n.missed:
		tint = Color(0.35, 0.33, 0.32, 0.45 * fade)
	if _note_sprite(key, p, w, tint):
		return
	_ellipse(self, p, lw * 0.37 * s, Color(c, fade))  # sem arte: círculo simples


# ================================================================ desenho: brilho (camada aditiva)

func _draw_fx() -> void:
	var vp := get_viewport_rect().size
	var lw := _lw(vp)
	var hy := _hit_y(vp)

	# brilho âmbar suave na linha de acerto, no tempo da música
	var x0 := _x(vp, -0.5, 0.0)
	var x1 := _x(vp, 4.5, 0.0)
	fx.draw_line(Vector2(x0, hy), Vector2(x1, hy), Color(1, 0.65, 0.3, 0.06 + 0.12 * beat_pulse), 22.0)

	# feixe de luz nas pistas tocadas e vermelho nas que erraram
	for lane in 5:
		var c: Color = LANE_COLORS[lane]
		if lane_presses[lane] > 0 or flashes[lane] > 0.0:
			var a := 0.16 if lane_presses[lane] > 0 else 0.0
			a = maxf(a, flashes[lane] * 0.4)
			_lane_beam(vp, lane, Color(c, a), 0.4)
		if miss_flashes[lane] > 0.0:
			_lane_beam(vp, lane, Color(1, 0.15, 0.1, miss_flashes[lane] * 0.3), 0.3)

	# fogo nos trilhos durante o especial (chama animada da arte do jogo)
	if (sp_active or sp_flash > 0.0) and not fire_loop.is_empty():
		var k_fire := 1.0 if sp_active else sp_flash
		var count := 7 if Global.fx_light else 14
		var fsize := fire_loop[0].get_size()
		for rail: float in [-0.58, 4.58]:
			for k in count:
				var f := fposmod(float(k) / count + time_alive * 0.55, 1.0)
				var z := lerpf(1.0, Z_BOTTOM, f)
				var p := _pt(vp, rail, z)
				var s := _scale(z)
				var frame := (int(time_alive * 20.0) + k * 5 + (7 if rail > 0 else 0)) % 12
				var h := lw * 1.25 * s * (0.85 + 0.25 * sin(time_alive * 7.0 + k)) * k_fire
				var w := h * fsize.x / fsize.y
				fx.draw_texture_rect(fire_loop[frame], Rect2(p.x - w / 2.0, p.y - h * 0.92, w, h), false,
					Color(1, 1, 1, 0.85 * minf(1.0, (1.0 - z) * 2.0 + 0.3)))

	# explosões de fogo nos acertos
	for b in bursts:
		var frame := clampi(int(b.z / 0.5 * 12.0), 0, 11)
		var bs := b.w * (1.0 + b.z)
		fx.draw_texture_rect(fire_hit[frame], Rect2(b.x - bs / 2.0, b.y - bs * 0.55, bs, bs), false, Color(1, 1, 1, 0.95))

	# brilho do alvo ao acertar
	for lane in 5:
		if flashes[lane] > 0.0:
			var c: Color = LANE_COLORS[lane]
			var center := Vector2(_x(vp, lane, 0.0), hy)
			_ellipse(fx, center, lw * 0.42 * (1.0 + (1.0 - flashes[lane]) * 0.6), Color(c, flashes[lane] * 0.5))
			_ellipse(fx, center, lw * 0.2, Color(1, 0.9, 0.6, flashes[lane] * 0.6))

	# ondas
	for r in rings:
		var k := r.age / r.duration
		var ease_k := 1.0 - pow(1.0 - k, 3.0)
		_ellipse_ring(fx, r.pos, r.radius * (0.4 + 0.8 * ease_k), Color(r.color, (1.0 - k) * 0.8),
			r.width * (1.0 - k) + 1.0)

	# faíscas
	for p in particles:
		var k := p.life / p.max_life
		fx.draw_circle(p.pos, p.size * (0.5 + 0.5 * k), Color(p.color, k))
		fx.draw_line(p.pos - p.vel * 0.025, p.pos, Color(p.color, k * 0.6), p.size * 0.8, true)


func _lane_beam(vp: Vector2, lane: int, c: Color, z_top: float) -> void:
	var l0 := float(lane) - 0.45
	var l1 := float(lane) + 0.45
	fx.draw_polygon(PackedVector2Array([_pt(vp, l0, 0.0), _pt(vp, l1, 0.0), _pt(vp, l1, z_top), _pt(vp, l0, z_top)]),
		PackedColorArray([c, c, Color(c, 0.0), Color(c, 0.0)]))


# ================================================================ desenho: placar

func _draw_hud() -> void:
	var vp := get_viewport_rect().size
	var cream := Global.C_CREAM
	var prog := clampf(current_t / maxf(chart_end, 0.01), 0.0, 1.0)
	hud.draw_rect(Rect2(0, 0, vp.x, 5), Color(0, 0, 0, 0.5))
	hud.draw_rect(Rect2(0, 0, vp.x * prog, 5), Global.C_FIRE if sp_active else Global.C_AMBER)

	# pontos e estrelas
	_shadow_text(Vector2(22, 72), str(int(round(display_score))), 58, cream)
	var sn := _stars_now()
	for i in 5:
		var key := "vazia"
		if i < int(sn.x):
			key = "especial" if int(sn.x) >= 5 else "cheia"
		elif i == int(sn.x) and sn.y >= 0.5:
			key = "meia"
		_hud_tex(tex_star[key], Vector2(34 + i * 28, 100), 27.0 / 110.0)
	# sequência para o próximo multiplicador (10 marquinhas)
	var base := _base_mult()
	if base < 4:
		var filled := combo % 10
		for i in 10:
			hud.draw_rect(Rect2(24 + i * 14, 120, 10, 6), Color(Global.C_AMBER, 0.95 if i < filled else 0.18))
	# selo do multiplicador (arte): pequeno, ao lado da barrinha, com um leve pulo ao subir
	var mult := _multiplier()
	var ms := 1.0 + mult_pop * 0.35
	var mpos := Vector2(206, 122) if base < 4 else Vector2(54, 150)
	if sp_active and mult == 8 and tex_mult.get(8):
		_hud_tex(tex_mult[8], mpos + Vector2(4, 8), 0.34 * ms)
	elif sp_active:
		# x2/x4/x6 no especial: moldura com o número em fogo
		_hud_tex(tex_mult[0], mpos + Vector2(0, 6), 0.3 * ms)
		hud.draw_string(big_font, mpos + Vector2(-33, 17), "x%d" % mult, HORIZONTAL_ALIGNMENT_CENTER, 66, 28, Global.C_FIRE)
	elif tex_mult.get(mult):
		_hud_tex(tex_mult[mult], mpos, 0.3 * ms)
	if sp_active and mult != 8:  # o selo x8 já traz a faixa "pontos em dobro"
		hud.draw_string(font, mpos + Vector2(44, 14), "pontos em dobro", HORIZONTAL_ALIGNMENT_LEFT, -1, 18,
			Color(Global.C_FIRE, 0.7 + 0.3 * sin(time_alive * 6.0)))
	if combo >= 10:
		_shadow_text(Vector2(vp.x * 0.5, 70), "%d" % combo, 40, cream, true)
		hud.draw_string(font, Vector2(0, 96), "SEGUIDAS", HORIZONTAL_ALIGNMENT_CENTER, vp.x, 18, Global.C_MUTED)

	# controle: nome do botão embaixo de cada alvo
	if Global.has_joypad():
		for lane in 5:
			var label: String = Global.binding_name(Global.joy_bindings[lane])
			var c: Color = LANE_COLORS[lane]
			hud.draw_string(big_font, Vector2(_x(vp, lane, 0.0) - 60, _hit_y(vp) + 82), label,
				HORIZONTAL_ALIGNMENT_CENTER, 120, 26, Color(c, 0.85))

	# botão de pausa (quadrado de couro)
	var pr := Rect2(vp.x - 86, 26, 62, 62)
	hud.draw_rect(pr, Color(0.16, 0.12, 0.1, 0.9))
	hud.draw_rect(pr, Color(Global.C_LEATHER_LINE, 1.0), false, 2.0)
	hud.draw_rect(Rect2(pr.position.x + 20, pr.position.y + 17, 8, 28), cream)
	hud.draw_rect(Rect2(pr.position.x + 34, pr.position.y + 17, 8, 28), cream)

	_draw_meter(vp)
	_draw_special_button(vp)
	if mp:
		_draw_opponent(vp)

	# julgamento: aparece grande, encolhe e sobe, com os pontos embaixo
	if judgement_age < 0.6:
		# ao lado da mesa (esquerda), fora do caminho das notas
		var pop := 1.0 + 0.25 * exp(-judgement_age * 14.0)
		var a := clampf((0.6 - judgement_age) * 4.0, 0.0, 1.0)
		var jp := _side_anchor(vp, true)
		_text_scaled(jp, judgement, 32, Color(judgement_color, a), pop)
		if last_points > 0 and judgement != "ERROU":
			_text_scaled(jp + Vector2(0, 28), "+%d" % last_points, 20, Color(Global.C_AMBER, a), 1.0)

	if banner_age < 1.6:
		_draw_banner(vp)

	if current_t < 0.0 and state != State.FINISHED and state != State.LOADING:
		var song: Dictionary = Global.selected_song
		var intro_a := clampf(-current_t - 0.3, 0.0, 1.0)
		_shadow_text(Vector2(vp.x * 0.5, vp.y * 0.30), String(song.get("name", "")).to_upper(), 48, Color(cream, intro_a), true)
		var sub := "%s  ·  %s" % [String(song.get("artist", "")), String(Global.DIFF_LABELS.get(Global.play_difficulty, ""))]
		hud.draw_string(font, Vector2(0, vp.y * 0.30 + 44), sub, HORIZONTAL_ALIGNMENT_CENTER, vp.x, 26,
			Color(Global.C_MUTED, intro_a))
		var count := int(ceil(-current_t))
		if count <= 3:
			var frac := fposmod(-current_t, 1.0)
			_text_scaled(Vector2(vp.x * 0.5, vp.y * 0.46), str(count), 130,
				Color(Global.C_AMBER, clampf(frac * 2.0, 0.0, 1.0)), 1.0 + frac * 0.5)
		var hint := "Toque nas pistas no ritmo. Raio = especial"
		if Global.has_joypad():
			hint = "Controle conectado: Options pausa, Triângulo = especial"
		hud.draw_string(font, Vector2(0, vp.y - 40), hint, HORIZONTAL_ALIGNMENT_CENTER, vp.x, 22,
			Color(Global.C_MUTED, intro_a))


## Ponto ao lado da mesa (esquerda: julgamento; direita: avisos), na altura do fundo da pista,
## onde ela ainda é estreita: o texto fica no palco, nunca em cima das notas.
func _side_anchor(vp: Vector2, left: bool) -> Vector2:
	var y := vp.y * (0.17 if _is_landscape(vp) else 0.19)
	var half := _half_width_at(vp, y)
	var zone := vp.x * 0.5 - half  # largura livre de cada lado
	var x := zone * 0.5 if left else vp.x - zone * 0.5
	return Vector2(x, y)


func _side_width(vp: Vector2) -> float:
	var y := vp.y * (0.17 if _is_landscape(vp) else 0.19)
	return clampf(vp.x * 0.5 - _half_width_at(vp, y) - 16.0, 150.0, 320.0)


## Meia-largura da mesa (bordas) na altura y da tela.
func _half_width_at(vp: Vector2, y: float) -> float:
	var top := _top_y(vp)
	var hit := _hit_y(vp)
	var s_min := _scale(1.0)
	var s := s_min + clampf((y - top) / (hit - top), 0.0, 1.0) * (1.0 - s_min)
	return 2.6 * _lw(vp) * s


## Faixa de papel: "ESPECIAL!" em papel escuro rasgado; os outros avisos em etiqueta creme.
func _draw_banner(vp: Vector2) -> void:
	var a := clampf((1.6 - banner_age) * 3.0, 0.0, 1.0)
	var special := banner.begins_with("ESPECIAL")
	var pop := 1.0 + (0.5 if special else 0.15) * exp(-banner_age * 12.0)
	var bad := banner.begins_with("O PÚBLICO") or banner.begins_with("CONEX") or banner.begins_with("SEU AMIGO")
	# avisos ficam ao lado da mesa (direita), fora do caminho das notas
	var center := _side_anchor(vp, false)
	var w := _side_width(vp)
	var h := 88.0 if special else 50.0
	hud.draw_set_transform(center, deg_to_rad(-4.0 if special else -2.0), Vector2(pop, pop))
	var paper_col := Color(0.2, 0.15, 0.12, a) if special else Color(1, 1, 1, a)
	if bad:
		paper_col = Color(0.72, 0.25, 0.17, a)
	if tex_paper:
		hud.draw_texture_rect(tex_paper, Rect2(-w / 2, -h / 2, w, h), false, paper_col)
	var ink := Global.C_INK if not (special or bad) else Global.C_CREAM
	var fs := 44 if special else 26
	var tw := big_font.get_string_size(banner, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	while tw > w - 20.0 and fs > 14:  # encolhe a fonte até caber na etiqueta
		fs -= 2
		tw = big_font.get_string_size(banner, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var ty := 4.0 if special else 9.0
	if special:
		hud.draw_string(big_font, Vector2(-tw / 2, ty), banner, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(Global.C_AMBER, a))
		hud.draw_string(font, Vector2(-w / 2, ty + 26), "plateia em êxtase", HORIZONTAL_ALIGNMENT_CENTER, w, 18, Color(Global.C_CREAM, a))
	else:
		hud.draw_string(big_font, Vector2(-tw / 2, ty), banner, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(ink, a))
	hud.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _shadow_text(pos: Vector2, text: String, size: int, color: Color, centered := false) -> void:
	var x := pos.x
	if centered:
		x -= big_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x / 2.0
	hud.draw_string(big_font, Vector2(x + 3, pos.y + 3), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(0, 0, 0, color.a * 0.6))
	hud.draw_string(big_font, Vector2(x, pos.y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


func _star_points(c: Vector2, r_out: float, r_in: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 10:
		var ang := -PI / 2.0 + i * PI / 5.0
		var r := r_out if i % 2 == 0 else r_in
		pts.append(c + Vector2(cos(ang), sin(ang)) * r)
	return pts


## Termômetro do show (arte em 8 estágios): 1 crítico ... 7 excelente; 8 = especial ativo.
func _draw_meter(vp: Vector2) -> void:
	var land := _is_landscape(vp)
	# retrato: no vão à esquerda entre o guitarrista e a pista (abaixo dele a pista ocupa a largura toda)
	var top := vp.y * (0.25 if land else 0.425)
	var bottom := vp.y * (0.80 if land else 0.555)
	var h := minf(bottom - top, 230.0)
	var stage := clampi(int(meter * 7.0), 0, 6)
	if sp_active:
		stage = 7
	var tex: Texture2D = tex_meter[stage] if stage < tex_meter.size() else null
	var pulse := 0.5 + 0.5 * sin(time_alive * 12.0)
	if tex:
		var k := h / 293.0
		var ts := tex.get_size() * k
		# a base do mostrador (onde fica o ponteiro) encosta na borda esquerda
		var pos := Vector2(6.0 if not land else 18.0, (top + bottom) * 0.5 - h * 0.5)
		if stage == 7:
			pos.x -= (ts.x - 173.0 * k) * 0.45  # o brilho elétrico é mais largo
			pos.y -= (ts.y - h) * 0.5
		var tint := Color(1, 1, 1)
		if meter < 0.25 and not sp_active:
			tint = Color(1, 0.75 + 0.25 * pulse, 0.75 + 0.25 * pulse)
		hud.draw_texture_rect(tex, Rect2(pos, ts), false, tint)
	if meter < 0.25 and (state == State.PLAYING or state == State.COUNTDOWN):
		var a := 0.12 + 0.18 * pulse
		hud.draw_rect(Rect2(0, 0, 18, vp.y), Color(1, 0, 0, a))
		hud.draw_rect(Rect2(vp.x - 18, 0, 18, vp.y), Color(1, 0, 0, a))
		var vpos := _side_anchor(vp, true) + Vector2(0, 70)
		var vw := _side_width(vp)
		hud.draw_string(big_font, Vector2(vpos.x - vw / 2, vpos.y), "O PÚBLICO",
			HORIZONTAL_ALIGNMENT_CENTER, vw, 24, Color(1, 0.4, 0.3, 0.6 + 0.4 * pulse))
		hud.draw_string(big_font, Vector2(vpos.x - vw / 2, vpos.y + 26), "ESTÁ VAIANDO!",
			HORIZONTAL_ALIGNMENT_CENTER, vw, 24, Color(1, 0.4, 0.3, 0.6 + 0.4 * pulse))


## Desenha uma textura do placar centrada em c, na escala k.
func _hud_tex(tex: Texture2D, c: Vector2, k: float, tint := Color(1, 1, 1)) -> void:
	if tex == null:
		return
	var ts := tex.get_size() * k
	hud.draw_texture_rect(tex, Rect2(c - ts / 2.0, ts), false, tint)


## Botão do raio (arte em 8 estágios): 1..6 carregando, 7 pronto, 8 ativado.
func _draw_special_button(vp: Vector2) -> void:
	var c := _special_center(vp)
	var r := _special_radius(vp)
	var is_ready := sp_energy >= 0.5 and not sp_active
	var pulse := 0.5 + 0.5 * sin(time_alive * 8.0)
	var stage := 0
	if sp_active:
		stage = 7
	elif is_ready:
		stage = 6
	else:
		var e := sp_energy / 0.5  # o especial fica pronto com meia barra
		for t: float in [0.15, 0.30, 0.50, 0.65, 0.80]:
			if e >= t:
				stage += 1
	var tex: Texture2D = tex_raio[stage] if stage < tex_raio.size() else null
	if tex == null:
		return
	var k := (r * 2.3) / 238.0  # 238 px = diâmetro do aro na arte
	if is_ready:
		k *= 1.0 + 0.05 * pulse
	elif sp_active:
		k *= 1.0 + 0.04 * sin(time_alive * 14.0)
	_hud_tex(tex, c, k)
	if is_ready:
		hud.draw_string(big_font, Vector2(c.x - 70, c.y + r + 34), "TOQUE!", HORIZONTAL_ALIGNMENT_CENTER, 140, 22,
			Color(Global.C_AMBER, 0.6 + 0.4 * pulse))


## Cartão do amigo na partida contra amigo.
func _draw_opponent(vp: Vector2) -> void:
	var w := 280.0 if _is_landscape(vp) else 232.0
	var rect := Rect2(vp.x - w - 16, 104, w, 118)
	hud.draw_rect(rect, Color(0.13, 0.1, 0.08, 0.88))
	hud.draw_rect(rect, Global.C_LEATHER_LINE, false, 2.0)
	var name_text := str(Global.mp.get("opponent", "Amigo")).to_upper()
	var x := rect.position.x + 12
	hud.draw_string(big_font, Vector2(x, rect.position.y + 28), name_text, HORIZONTAL_ALIGNMENT_LEFT, w - 24, 22, Global.C_MUTED)
	var opp_score := int(opp.get("score", 0))
	var col := Global.C_CREAM
	if opp_score > int(score):
		col = Global.C_RED
	hud.draw_string(big_font, Vector2(x, rect.position.y + 66), str(opp_score), HORIZONTAL_ALIGNMENT_LEFT, -1, 34, col)
	var opp_sp := bool(opp.get("sp", false))
	var tag := "x%d" % int(opp.get("mult", 1))
	if opp_sp:
		tag += "  ESPECIAL"
	if bool(opp.get("failed", false)):
		tag = "VAIADO!"
	if opp_left:
		tag = "SAIU"
	hud.draw_string(font, Vector2(x, rect.position.y + 90), tag, HORIZONTAL_ALIGNMENT_LEFT, w - 24, 20,
		Global.C_FIRE if opp_sp else Global.C_AMBER)
	var om_v := clampf(float(opp.get("meter", 0.5)), 0.0, 1.0)
	var bar := Rect2(x, rect.end.y - 20, w - 24, 7)
	hud.draw_rect(bar, Color(1, 1, 1, 0.1))
	var mcol := Color("#C8321F")
	if om_v > 0.66:
		mcol = Color("#4FA84A")
	elif om_v > 0.33:
		mcol = Color("#E8B030")
	hud.draw_rect(Rect2(bar.position, Vector2(bar.size.x * om_v, bar.size.y)), mcol)
	var prog := clampf(float(opp.get("prog", 0.0)), 0.0, 1.0)
	hud.draw_rect(Rect2(x, rect.end.y - 9, (w - 24) * prog, 3), Color(1, 1, 1, 0.4))


## Desenha texto com sombra e escala a partir de um ponto (centralizado ou alinhado à esquerda).
func _text_scaled(pos: Vector2, text: String, font_size: int, color: Color, scale_factor: float, centered := true) -> void:
	var w := big_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var x := -w / 2.0 if centered else 0.0
	var baseline := font_size * 0.35
	hud.draw_set_transform(pos, 0.0, Vector2(scale_factor, scale_factor))
	hud.draw_string(big_font, Vector2(x + 3, baseline + 3), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size,
		Color(0, 0, 0, color.a * 0.6))
	hud.draw_string(big_font, Vector2(x, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
	hud.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ================================================================ formas

func _ellipse(ci: CanvasItem, center: Vector2, r: float, c: Color) -> void:
	ci.draw_set_transform(center, 0.0, Vector2(1.0, SQUASH))
	ci.draw_circle(Vector2.ZERO, r, c)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _ellipse_ring(ci: CanvasItem, center: Vector2, r: float, c: Color, width: float) -> void:
	ci.draw_set_transform(center, 0.0, Vector2(1.0, SQUASH))
	ci.draw_arc(Vector2.ZERO, r, 0.0, TAU, 48, c, width, true)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
