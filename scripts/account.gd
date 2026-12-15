class_name Account
extends Node
## Conta do jogador no Supabase: login com Google (PKCE), perfil, recordes na nuvem e ranking.
## Tudo é opcional: sem conta o jogo funciona normal, offline.
## Só perfil e resultados vão para o servidor; músicas e charts nunca saem do aparelho.

const URL := "https://umssbazwpfwfrwzouzrs.supabase.co"
## Chave pública (publishable): pode ficar no jogo; quem protege os dados são as regras do banco.
const KEY := "sb_publishable_GCNt8_axv1J_viRbmGKLLQ_x1WtwzMK"
const HANDOFF := URL + "/functions/v1/oauth-handoff"
const FILE := "user://conta.cfg"

signal changed                       ## entrou, saiu ou o perfil mudou
signal login_status(text: String)    ## mensagens durante o login

var access_token := ""
var refresh_token := ""
var expires_at := 0.0
var user_id := ""
var email := ""
var nickname := ""
var logging_in := false
## Acesso ao Google Drive do próprio jogador (opcional, pedido à parte).
## O refresh token fica só neste aparelho; o Supabase só o troca por um access token novo.
var drive_refresh := ""
var drive_token := ""
var drive_expires := 0.0
const DRIVE_SCOPE := "https://www.googleapis.com/auth/drive.readonly"

var _verifier := ""
var _handoff := ""
var _poll_until := 0.0
var _pending: Array = []   ## recordes que não subiram (sem internet): tenta de novo depois


func _ready() -> void:
	_load()
	if refresh_token != "":
		_refresh_and_sync.call_deferred()


func is_logged_in() -> bool:
	return refresh_token != "" and user_id != ""


# ------------------------------------------------------------------ login com Google

func has_drive() -> bool:
	return is_logged_in() and drive_refresh != ""


## Pede ao Google acesso de leitura ao Drive (refaz o login com essa permissão).
func connect_drive() -> void:
	login_google(true)


## Access token do Google Drive válido, ou "" se não houver acesso (aí: connect_drive()).
func drive_access_token() -> String:
	if drive_refresh == "":
		return ""
	if drive_token != "" and Time.get_unix_time_from_system() < drive_expires - 60.0:
		return drive_token
	var r := await _request("/functions/v1/drive-token", HTTPClient.METHOD_POST, {"refresh_token": drive_refresh}, true)
	if r["ok"] and r["data"] is Dictionary and String(r["data"].get("access_token", "")) != "":
		drive_token = String(r["data"]["access_token"])
		drive_expires = Time.get_unix_time_from_system() + float(r["data"].get("expires_in", 3600))
		return drive_token
	if r["code"] == 401:  # acesso ao Drive revogado ou vencido
		drive_refresh = ""
		drive_token = ""
		_save()
		changed.emit()
	return ""


## Abre o login do Google no navegador. O jogo fica perguntando ao servidor até o login voltar.
func login_google(with_drive := false) -> void:
	if logging_in:
		return
	_verifier = _random_token(64)
	_handoff = _random_token(40)
	var challenge := _b64url(_verifier.sha256_buffer())
	var redirect := HANDOFF + "?h=" + _handoff
	var auth := URL + "/auth/v1/authorize?provider=google" \
		+ "&redirect_to=" + redirect.uri_encode() \
		+ "&code_challenge=" + challenge + "&code_challenge_method=s256"
	if with_drive:
		auth += "&scopes=" + DRIVE_SCOPE.uri_encode() + "&access_type=offline&prompt=consent"
	logging_in = true
	_poll_until = Time.get_unix_time_from_system() + 600.0
	login_status.emit("Conclua o login no navegador e volte ao jogo.")
	OS.shell_open(auth)
	_poll_login()


func cancel_login() -> void:
	logging_in = false
	login_status.emit("")


func _poll_login() -> void:
	while logging_in and Time.get_unix_time_from_system() < _poll_until:
		await get_tree().create_timer(2.0).timeout
		if not logging_in:
			return
		var r := await _request("/rest/v1/rpc/claim_login", HTTPClient.METHOD_POST, {"p_h": _handoff}, false)
		if r["ok"] and r["data"] is String and String(r["data"]) != "":
			await _exchange_code(String(r["data"]))
			return
	if logging_in:
		logging_in = false
		login_status.emit("O login demorou demais. Tente de novo.")


func _exchange_code(code: String) -> void:
	login_status.emit("Entrando...")
	var r := await _request("/auth/v1/token?grant_type=pkce", HTTPClient.METHOD_POST,
		{"auth_code": code, "code_verifier": _verifier}, false)
	logging_in = false
	if not r["ok"] or not (r["data"] is Dictionary):
		login_status.emit("Não consegui entrar. Tente de novo.")
		return
	_take_session(r["data"])
	var pr := String(r["data"].get("provider_refresh_token", ""))
	if pr != "":
		drive_refresh = pr
		drive_token = String(r["data"].get("provider_token", ""))
		drive_expires = Time.get_unix_time_from_system() + 3000.0
		_save()
	await fetch_profile()
	login_status.emit("Conectado como %s" % nickname)
	await _flush_pending()


func logout() -> void:
	access_token = ""
	refresh_token = ""
	user_id = ""
	email = ""
	nickname = ""
	expires_at = 0.0
	drive_refresh = ""
	drive_token = ""
	_save()
	changed.emit()


# ------------------------------------------------------------------ perfil

func fetch_profile() -> void:
	if not is_logged_in():
		return
	var r := await _request("/rest/v1/profiles?select=nickname&id=eq." + user_id, HTTPClient.METHOD_GET, null, true)
	if r["ok"] and r["data"] is Array and (r["data"] as Array).size() > 0:
		nickname = String(r["data"][0].get("nickname", nickname))
		_save()
	changed.emit()


func set_nickname(nick: String) -> bool:
	nick = nick.strip_edges().left(20)
	if nick.length() < 2 or not is_logged_in():
		return false
	var r := await _request("/rest/v1/profiles?id=eq." + user_id, HTTPClient.METHOD_PATCH,
		{"nickname": nick, "updated_at": Time.get_datetime_string_from_system(true) + "Z"}, true)
	if r["ok"]:
		nickname = nick
		_save()
		changed.emit()
	return r["ok"]


# ------------------------------------------------------------------ recordes e ranking

## Identificador da música igual em qualquer aparelho (artista + nome), sem enviar arquivo nenhum.
static func song_key(song: Dictionary) -> String:
	var base := "%s|%s" % [String(song.get("artist", "")).strip_edges().to_lower(),
		String(song.get("name", "")).strip_edges().to_lower()]
	return base.sha256_text().left(32)


## Envia o resultado. Sem internet, guarda e tenta de novo na próxima vez.
func submit(song: Dictionary, difficulty: String, score: int, stars: int, accuracy: float, max_combo: int) -> void:
	if not is_logged_in():
		return
	var rec := {
		"p_song_key": song_key(song),
		"p_song_name": String(song.get("name", "")).left(120),
		"p_artist": String(song.get("artist", "")).left(120),
		"p_difficulty": difficulty,
		"p_score": score,
		"p_stars": clampi(stars, 0, 5),
		"p_accuracy": clampf(accuracy, 0.0, 100.0),
		"p_max_combo": maxi(max_combo, 0),
	}
	var r := await _request("/rest/v1/rpc/submit_record", HTTPClient.METHOD_POST, rec, true)
	if not r["ok"]:
		_pending.append(rec)
		_save()


func _flush_pending() -> void:
	if _pending.is_empty() or not is_logged_in():
		return
	var left: Array = []
	for rec in _pending:
		var r := await _request("/rest/v1/rpc/submit_record", HTTPClient.METHOD_POST, rec, true)
		if not r["ok"] and r["code"] != 400:  # 400 = dado inválido: descarta
			left.append(rec)
	_pending = left
	_save()


## Top da música nessa dificuldade: [{nickname, score, stars, accuracy, user_id}, ...]
func ranking(song: Dictionary, difficulty: String, limit := 10) -> Array:
	if not is_logged_in():
		return []
	var q := "/rest/v1/ranking?select=nickname,score,stars,accuracy,user_id&song_key=eq.%s&difficulty=eq.%s&order=score.desc&limit=%d" \
		% [song_key(song), difficulty, limit]
	var r := await _request(q, HTTPClient.METHOD_GET, null, true)
	if r["ok"] and r["data"] is Array:
		return r["data"]
	return []


# ------------------------------------------------------------------ sessão

func _take_session(s: Dictionary) -> void:
	access_token = String(s.get("access_token", ""))
	refresh_token = String(s.get("refresh_token", refresh_token))
	expires_at = Time.get_unix_time_from_system() + float(s.get("expires_in", 3600))
	var u: Dictionary = s.get("user", {})
	if not u.is_empty():
		user_id = String(u.get("id", user_id))
		email = String(u.get("email", email))
		if nickname == "":
			var meta: Dictionary = u.get("user_metadata", {})
			nickname = String(meta.get("name", email.get_slice("@", 0))).left(20)
	_save()
	changed.emit()


func _refresh_and_sync() -> void:
	if await _ensure_token():
		await fetch_profile()
		await _flush_pending()


## Renova o token quando está para vencer. Falso se a sessão acabou de vez.
func _ensure_token() -> bool:
	if refresh_token == "":
		return false
	if access_token != "" and Time.get_unix_time_from_system() < expires_at - 60.0:
		return true
	var r := await _request("/auth/v1/token?grant_type=refresh_token", HTTPClient.METHOD_POST,
		{"refresh_token": refresh_token}, false)
	if r["ok"] and r["data"] is Dictionary:
		_take_session(r["data"])
		return true
	if r["code"] == 400 or r["code"] == 401:  # sessão revogada: sai da conta
		logout()
	return false


# ------------------------------------------------------------------ HTTP

## Faz uma chamada ao Supabase. Devolve {ok, code, data}.
func _request(path: String, method: int, body: Variant, auth: bool) -> Dictionary:
	if auth and not await _ensure_token():
		return {"ok": false, "code": 0, "data": null}
	var http := HTTPRequest.new()
	http.timeout = 15.0
	add_child(http)
	var headers := PackedStringArray([
		"apikey: " + KEY,
		"Content-Type: application/json",
		"Authorization: Bearer " + (access_token if auth else KEY),
	])
	var payload := "" if body == null else JSON.stringify(body)
	var err := http.request(URL + path, headers, method, payload)
	if err != OK:
		http.queue_free()
		return {"ok": false, "code": 0, "data": null}
	var res: Array = await http.request_completed
	http.queue_free()
	var code: int = res[1]
	var text := (res[3] as PackedByteArray).get_string_from_utf8()
	var data: Variant = JSON.parse_string(text) if text != "" else null
	return {"ok": res[0] == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300, "code": code, "data": data}


# ------------------------------------------------------------------ util

static func _random_token(n: int) -> String:
	var chars := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
	var bytes := Crypto.new().generate_random_bytes(n)
	var out := ""
	for b in bytes:
		out += chars[b % 64]
	return out


static func _b64url(raw: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(raw).replace("+", "-").replace("/", "_").replace("=", "")


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("conta", "refresh_token", refresh_token)
	cfg.set_value("conta", "user_id", user_id)
	cfg.set_value("conta", "email", email)
	cfg.set_value("conta", "nickname", nickname)
	cfg.set_value("conta", "pending", _pending)
	cfg.set_value("conta", "drive_refresh", drive_refresh)
	cfg.save(FILE)


func _load() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(FILE) != OK:
		return
	refresh_token = String(cfg.get_value("conta", "refresh_token", ""))
	user_id = String(cfg.get_value("conta", "user_id", ""))
	email = String(cfg.get_value("conta", "email", ""))
	nickname = String(cfg.get_value("conta", "nickname", ""))
	_pending = cfg.get_value("conta", "pending", [])
	drive_refresh = String(cfg.get_value("conta", "drive_refresh", ""))
