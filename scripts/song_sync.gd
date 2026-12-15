class_name SongSync
extends Node
## Baixa músicas do próprio jogador para user://songs. O Riff Rush não fornece músicas:
## cada pessoa aponta para a SUA fonte e escolhe o que baixar (a responsabilidade é dela).
## Fonte = qualquer endereço com um índice musicas.json no formato aberto do Riff Rush:
##   - servidor no PC (ferramentas/servidor_celular.py): "192.168.0.10:8000", Tailscale...
##   - qualquer site https estático: "https://meusite.com/riffrush" ou o .json direto
##     (gere o índice com ferramentas/gerar_indice.py).
## No índice, cada arquivo pode ter "url" (absoluta ou relativa ao musicas.json);
## sem "url", vale /musicas/<pasta>/<arquivo> do servidor.
## Só baixa o que é novo ou mudou (compara o tamanho de cada arquivo).

signal status(text: String, frac: float)
signal done(ok: bool, text: String, new_songs: int)

const DISCOVERY_PORT := 8912
const SONG_EXTS := ["chart", "ini", "mp3", "ogg", "wav", "opus", "png", "jpg", "jpeg"]

var _http: HTTPRequest
var _busy := false
var _cur_size := 0
var _done_bytes := 0
var _total_bytes := 0
var _label := ""


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.use_threads = true
	_http.timeout = 120.0
	add_child(_http)


func is_busy() -> bool:
	return _busy


func _process(_delta: float) -> void:
	if _busy and _total_bytes > 0 and _cur_size > 0:
		var got := _done_bytes + _http.get_downloaded_bytes()
		status.emit(_label, clampf(float(got) / float(_total_bytes), 0.0, 1.0))


## Procura um servidor de músicas no Wi-Fi (o servidor responde por UDP). Devolve "ip:porta" ou "".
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


# ------------------------------------------------------------------ endereços

static func is_drive(src: String) -> bool:
	return "drive.google.com" in src or "docs.google.com" in src


## Endereço do servidor como URL base: "192.168.0.5" -> "http://192.168.0.5:8000".
static func normalize(h: String) -> String:
	var s := h.strip_edges().trim_suffix("/")
	if s == "" or is_drive(s):
		return s
	if s.begins_with("http://") or s.begins_with("https://"):
		return s
	if not ":" in s:
		s += ":8000"
	return "http://" + s


static func _safe_name(n: String) -> bool:
	return n != "" and not ".." in n and not "/" in n and not "\\" in n and not ":" in n


# ------------------------------------------------------------------ índice (lista de músicas)

## Índice da fonte: {ok, text, need_drive, drive, songs:[{dir, name, artist, files:[{name, size, url}]}]}
func _get_index(src: String) -> Dictionary:
	if is_drive(src):
		return {"ok": false, "text": "Links do Google Drive não funcionam aqui. Use o endereço de um servidor ou site (https) com o índice musicas.json."}
	var base := normalize(src)
	if base == "":
		return {"ok": false, "text": "Digite o endereço do seu servidor ou site de músicas."}
	var index_url := base if base.to_lower().ends_with(".json") else base + "/musicas.json"
	var index_dir := index_url.get_base_dir()
	_http.download_file = ""
	if _http.request(index_url) != OK:
		return {"ok": false, "text": "Endereço inválido."}
	var res: Array = await _http.request_completed
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS or int(res[1]) != 200:
		return {"ok": false, "text": "Não achei o servidor em %s.\nEle está aberto e o endereço está certo?" % base}
	var data = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY or not data.has("songs"):
		return {"ok": false, "text": "Esse endereço não é um servidor de músicas do Riff Rush."}
	var songs: Array = []
	for song in data["songs"]:
		var dir_name := String(song.get("dir", ""))
		if not _safe_name(dir_name):
			continue
		var files: Array = []
		for f in song.get("files", []):
			var fname := String(f.get("name", ""))
			if _safe_name(fname) and fname.get_extension().to_lower() in SONG_EXTS:
				var url := String(f.get("url", ""))
				if url == "":
					url = "%s/musicas/%s/%s" % [index_dir, dir_name.uri_encode(), fname.uri_encode()]
				elif not (url.begins_with("https://") or url.begins_with("http://")):
					url = index_dir + "/" + url.trim_prefix("./")
				files.append({"name": fname, "size": int(f.get("size", 0)), "url": url})
		songs.append({"dir": dir_name, "name": String(song.get("name", dir_name)),
			"artist": String(song.get("artist", "")), "files": files})
	return {"ok": true, "songs": songs}


# ------------------------------------------------------------------ lista para escolher

## Lista as músicas da fonte, marcando o que o aparelho já tem.
## Devolve {ok, text, need_drive, songs:[{dir, name, artist, size, state}]}; state: "nova", "tem" ou "atualizar".
func fetch_list(src: String) -> Dictionary:
	if _busy:
		return {"ok": false, "text": "Já tem um download em andamento.", "songs": []}
	var idx: Dictionary = await _get_index(src)
	if not idx.get("ok", false):
		return {"ok": false, "text": idx.get("text", ""), "songs": []}
	var out: Array = []
	for song in idx["songs"]:
		var missing := 0
		var have_any := false
		var size := 0
		for f in song["files"]:
			size += int(f["size"])
			var local := "user://songs".path_join(String(song["dir"])).path_join(String(f["name"]))
			if FileAccess.file_exists(local):
				have_any = true
				var fh := FileAccess.open(local, FileAccess.READ)
				if fh and fh.get_length() == int(f["size"]):
					continue
			missing += 1
		var state := "tem" if missing == 0 else ("atualizar" if have_any else "nova")
		out.append({"dir": song["dir"], "name": song["name"], "artist": song["artist"], "size": size, "state": state})
	return {"ok": true, "text": "", "songs": out}


# ------------------------------------------------------------------ download

## Baixa as músicas escolhidas (pastas em `only`); vazio = todas.
func sync(src: String, only: Array = []) -> void:
	if _busy:
		return
	_busy = true
	status.emit("Conectando...", 0.0)
	var idx: Dictionary = await _get_index(src)
	if not idx.get("ok", false):
		_finish(false, String(idx.get("text", "")), 0)
		return

	var queue: Array = []
	var new_dirs := {}
	_total_bytes = 0
	for song in idx["songs"]:
		var dir_name := String(song["dir"])
		if not only.is_empty() and not only.has(dir_name):
			continue
		var local_dir := "user://songs".path_join(dir_name)
		var had_chart := FileAccess.file_exists(local_dir.path_join("notes.chart"))
		for f in song["files"]:
			var size := int(f["size"])
			var local := local_dir.path_join(String(f["name"]))
			if FileAccess.file_exists(local):
				var fh := FileAccess.open(local, FileAccess.READ)
				if fh and fh.get_length() == size:
					continue
			queue.append({"url": String(f["url"]), "dir": local_dir, "path": local, "size": size, "song": String(song["name"])})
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
		var headers := PackedStringArray()
		_http.download_file = part
		_cur_size = int(item["size"])
		if _http.request(String(item["url"]), headers) != OK:
			_finish(false, "Falhou ao pedir %s" % String(item["path"]).get_file(), 0)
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
