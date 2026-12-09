class_name RelayServer
extends RefCounted
## Servidor "relé" bem simples: junta 2 jogadores numa sala e repassa as mensagens entre eles.
## Roda dentro do celular (partida no mesmo Wi-Fi) ou no PC (partida pela internet, via Tailscale Funnel).
## Protocolo: mensagens JSON em WebSocket.
##   {"t":"create","name":..}            -> {"t":"created","room":"ABCD"}
##   {"t":"join","room":"ABCD"|"","name"} -> {"t":"joined","room","opponent"} e, para o outro, {"t":"opponent_joined","opponent"}
##   qualquer outra mensagem é repassada para o outro jogador da sala.

signal log_message(text: String)

const CODE_CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ"

var _tcp := TCPServer.new()
var _peers := {}   # id -> WebSocketPeer
var _info := {}    # id -> {name, room}
var _rooms := {}   # código -> Array de ids
var _next_id := 1


func start(port: int, bind_address := "*") -> Error:
	var err := _tcp.listen(port, bind_address)
	if err == OK:
		log_message.emit("Servidor ouvindo na porta %d" % port)
	return err


func stop() -> void:
	for id in _peers:
		(_peers[id] as WebSocketPeer).close()
	_peers.clear()
	_info.clear()
	_rooms.clear()
	_tcp.stop()


func is_listening() -> bool:
	return _tcp.is_listening()


func player_count() -> int:
	return _peers.size()


func room_count() -> int:
	return _rooms.size()


func poll() -> void:
	while _tcp.is_connection_available():
		var conn := _tcp.take_connection()
		var ws := WebSocketPeer.new()
		if ws.accept_stream(conn) == OK:
			_peers[_next_id] = ws
			_info[_next_id] = {"name": "", "room": ""}
			_next_id += 1
	for id in _peers.keys():
		var ws: WebSocketPeer = _peers[id]
		ws.poll()
		if ws.get_ready_state() == WebSocketPeer.STATE_CLOSED:
			_drop(id)
			continue
		while ws.get_available_packet_count() > 0:
			var parsed: Variant = JSON.parse_string(ws.get_packet().get_string_from_utf8())
			if parsed is Dictionary:
				_handle(id, parsed)


func _send(id: int, data: Dictionary) -> void:
	if _peers.has(id):
		var ws: WebSocketPeer = _peers[id]
		if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			ws.send_text(JSON.stringify(data))


func _new_code() -> String:
	while true:
		var code := ""
		for i in 4:
			code += CODE_CHARS[randi() % CODE_CHARS.length()]
		if not _rooms.has(code):
			return code
	return ""


func _handle(id: int, msg: Dictionary) -> void:
	var kind := str(msg.get("t", ""))
	match kind:
		"create":
			_leave_room(id)
			var code := _new_code()
			_rooms[code] = [id]
			_info[id] = {"name": str(msg.get("name", "")), "room": code}
			_send(id, {"t": "created", "room": code})
			log_message.emit("Sala %s criada por %s" % [code, _info[id]["name"]])
		"join":
			_leave_room(id)
			var code := str(msg.get("room", "")).strip_edges().to_upper()
			if code == "":  # no Wi-Fi não precisa de código: entra na primeira sala aberta
				for c in _rooms:
					if (_rooms[c] as Array).size() == 1:
						code = c
						break
			if not _rooms.has(code) or (_rooms[code] as Array).size() >= 2:
				_send(id, {"t": "error", "msg": "Sala não encontrada ou já cheia."})
				return
			var other: int = _rooms[code][0]
			(_rooms[code] as Array).append(id)
			_info[id] = {"name": str(msg.get("name", "")), "room": code}
			_send(id, {"t": "joined", "room": code, "opponent": _info[other]["name"]})
			_send(other, {"t": "opponent_joined", "opponent": _info[id]["name"]})
			log_message.emit("%s entrou na sala %s" % [_info[id]["name"], code])
		"leave":
			_leave_room(id)
		"ping":
			_send(id, {"t": "pong", "c": msg.get("c", 0)})
		_:
			var code: String = _info.get(id, {}).get("room", "")
			for o in _rooms.get(code, []):
				if o != id:
					_send(o, msg)


func _leave_room(id: int) -> void:
	var code: String = _info.get(id, {}).get("room", "")
	if code == "" or not _rooms.has(code):
		return
	(_rooms[code] as Array).erase(id)
	for o in _rooms[code]:
		_send(o, {"t": "opponent_left"})
	if (_rooms[code] as Array).is_empty():
		_rooms.erase(code)
	_info[id]["room"] = ""


func _drop(id: int) -> void:
	_leave_room(id)
	_peers.erase(id)
	_info.erase(id)
