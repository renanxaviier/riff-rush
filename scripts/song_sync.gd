class_name SongSync
extends Node
## Baixa músicas de um servidor de músicas (ferramentas/servidor_celular.py rodando no PC
## de quem tem as músicas) para user://songs. O jogador escolhe quais baixar.
## Só baixa o que é novo ou mudou (compara o tamanho de cada arquivo).

signal status(text: String, frac: float)
signal done(ok: bool, text: String, new_songs: int)

const DISCOVERY_PORT := 8912

var _http: HTTPRequest
var _busy := false
var _cur_size := 0
var _done_bytes := 0
var _total_bytes := 0
var _label := ""


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.use_threads = true
	_http.timeout = 60.0
	add_child(_http)


func is_busy() -> bool:
	return _busy


func _process(_delta: float) -> void:
	if _busy and _total_bytes > 0 and _cur_size > 0:
		var got := _done_bytes + _http.get_downloaded_bytes()
		status.emit(_label, clampf(float(got) / float(_total_bytes), 0.0, 1.0))


## Procura o PC no Wi-Fi (o servidor responde por UDP). Devolve "ip:porta" ou "".
func discover() -> String:
	var udp := PacketPeerUDP.new()
	udp.set_broadcast_enabled(true)
	if udp.bind(0) != OK:
		return ""
	udp.set_dest_address("255.255.255.255", DISCOVERY_PORT)
	for _attempt in 8:
		udp.put_packet("RIFFRUSH_SONGS?".to_utf8_buffer())
		for _i in 5:
			await get_tree().create_timer(0.06).timeout
			while udp.get_available_packet_count() > 0:
				var msg := udp.get_packet().get_string_from_utf8()
				var ip := udp.get_packet_ip()
				if msg.begins_with("RIFFRUSH_SONGS"):
					udp.close()
					return "%s:%s" % [ip, msg.get_slice(" ", 1).strip_edges()]
	udp.close()
	return ""


static func normalize(h: String) -> String:
	var s := h.strip_edges().trim_prefix("http://").trim_prefix("https://").trim_suffix("/")
	if s != "" and not ":" in s:
		s += ":8000"
	return s


## Lista as músicas do servidor, marcando o que o aparelho já tem.
## Devolve {ok, text, songs:[{dir, name, artist, size, state}]}; state: "nova", "tem" ou "atualizar".
func fetch_list(host_in: String) -> Dictionary:
	var host := normalize(host_in)
	if host == "":
		return {"ok": false, "text": "Digite o endereço do servidor ou toque em Procurar.", "songs": []}
	if _busy:
		return {"ok": false, "text": "Já tem um download em andamento.", "songs": []}
	var data = await _get_index(host)
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "text": String(data), "songs": []}
	var out: Array = []
	for song in data["songs"]:
		var dir_name := String(song.get("dir", ""))
		if dir_name == "" or ".." in dir_name:
			continue
		var missing := 0
		var have_any := false
		for f in song.get("files", []):
			var local := "user://songs".path_join(dir_name).path_join(String(f.get("name", "")))
			if FileAccess.file_exists(local):
				have_any = true
				var fh := FileAccess.open(local, FileAccess.READ)
				if fh and fh.get_length() == int(f.get("size", 0)):
					continue
			missing += 1
		var state := "tem" if missing == 0 else ("atualizar" if have_any else "nova")
		out.append({"dir": dir_name, "name": String(song.get("name", dir_name)),
			"artist": String(song.get("artist", "")), "size": int(song.get("size", 0)), "state": state})
	return {"ok": true, "text": "", "songs": out}


func _get_index(host: String) -> Variant:
	_http.download_file = ""
	if _http.request("http://%s/musicas.json" % host) != OK:
		return "Endereço inválido."
	var res: Array = await _http.request_completed
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS or int(res[1]) != 200:
		return "Não achei o servidor em %s.\nO servidor de músicas está aberto no PC?" % host
	var data = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY or not data.has("songs"):
		return "Resposta estranha do servidor."
	return data


## Baixa as músicas escolhidas (pastas em `only`); vazio = todas.
func sync(host_in: String, only: Array = []) -> void:
	if _busy:
		return
	var host := normalize(host_in)
	if host == "":
		done.emit(false, "Digite o endereço do servidor ou toque em Procurar.", 0)
		return
	_busy = true
	status.emit("Conectando em %s..." % host, 0.0)
	var data = await _get_index(host)
	if typeof(data) != TYPE_DICTIONARY:
		_finish(false, String(data), 0)
		return

	# o que falta no celular?
	var queue: Array = []
	var new_dirs := {}
	_total_bytes = 0
	for song in data["songs"]:
		var dir_name := String(song.get("dir", ""))
		if dir_name == "" or ".." in dir_name:
			continue
		if not only.is_empty() and not only.has(dir_name):
			continue
		var local_dir := "user://songs".path_join(dir_name)
		var had_chart := FileAccess.file_exists(local_dir.path_join("notes.chart"))
		for f in song.get("files", []):
			var fname := String(f.get("name", ""))
			if fname == "" or ".." in fname or "/" in fname:
				continue
			var size := int(f.get("size", 0))
			var local := local_dir.path_join(fname)
			if FileAccess.file_exists(local):
				var fh := FileAccess.open(local, FileAccess.READ)
				if fh and fh.get_length() == size:
					continue
			queue.append({
				"url": "http://%s/musicas/%s/%s" % [host, dir_name.uri_encode(), fname.uri_encode()],
				"dir": local_dir, "path": local, "size": size, "song": dir_name})
			_total_bytes += size
			if not had_chart:
				new_dirs[dir_name] = true

	if queue.is_empty():
		_finish(true, "Tudo em dia: você já tem essas músicas.", 0)
		return

	_done_bytes = 0
	var count := 0
	for item in queue:
		count += 1
		_label = "Baixando %d de %d — %s" % [count, queue.size(), String(item["song"])]
		DirAccess.make_dir_recursive_absolute(String(item["dir"]))
		var part := String(item["path"]) + ".part"
		_http.download_file = part
		_cur_size = int(item["size"])
		if _http.request(String(item["url"])) != OK:
			_finish(false, "Falhou ao pedir %s" % item["path"].get_file(), 0)
			return
		var r: Array = await _http.request_completed
		_cur_size = 0
		if int(r[0]) != HTTPRequest.RESULT_SUCCESS or int(r[1]) != 200:
			DirAccess.remove_absolute(part)
			_finish(false, "A conexão caiu em %s.\nToque em Baixar de novo para continuar." % item["song"], 0)
			return
		if FileAccess.file_exists(String(item["path"])):
			DirAccess.remove_absolute(String(item["path"]))
		DirAccess.rename_absolute(part, String(item["path"]))
		_done_bytes += int(item["size"])
		status.emit(_label, float(_done_bytes) / maxf(1.0, float(_total_bytes)))

	var msg := "Pronto! %d arquivos baixados" % queue.size()
	if new_dirs.size() > 0:
		msg += " (%d músicas novas)" % new_dirs.size()
	_finish(true, msg + ".", new_dirs.size())


func _finish(ok: bool, text: String, new_songs: int) -> void:
	_busy = false
	_http.download_file = ""
	_cur_size = 0
	done.emit(ok, text, new_songs)
