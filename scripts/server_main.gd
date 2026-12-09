extends Control
## Servidor do Riff Rush para jogar pela internet. Roda no PC (iniciar_servidor.bat)
## e é publicado pelo Tailscale Funnel. Só repassa mensagens entre os dois celulares de cada sala.

var server := RelayServer.new()
var status: Label
var log_label: Label
var lines: Array[String] = []
var refresh := 0.0


func _ready() -> void:
	get_window().title = "Riff Rush - Servidor"
	Global.add_backdrop(self)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	margin.add_child(col)
	col.add_child(Global.make_label("Servidor do Riff Rush", 44, Global.C_AMBER, true, false, true))
	status = Global.make_label("", 26, Global.C_CREAM, true, true)
	col.add_child(status)
	col.add_child(Global.make_label("Deixe esta janela aberta enquanto jogam pela internet.", 20, Global.C_MUTED, true, true))
	log_label = Global.make_label("", 18, Global.C_MUTED, false, true)
	col.add_child(log_label)
	server.log_message.connect(_log)
	if server.start(Net.PORT) != OK:
		_log("ERRO: a porta %d já está em uso (o servidor já está aberto?)" % Net.PORT)
	_update_status()


func _process(delta: float) -> void:
	server.poll()
	refresh -= delta
	if refresh <= 0.0:
		refresh = 0.5
		_update_status()


func _update_status() -> void:
	if server.is_listening():
		status.text = "Ligado na porta %d\n%d jogador(es) conectados, %d sala(s)" % [
			Net.PORT, server.player_count(), server.room_count()]
	else:
		status.text = "Desligado"


func _log(text: String) -> void:
	lines.append("[%s] %s" % [Time.get_time_string_from_system(), text])
	while lines.size() > 14:
		lines.pop_front()
	log_label.text = "\n".join(PackedStringArray(lines))
