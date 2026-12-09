extends Node
## Autoload "Net": conexão do multijogador.
## - Mesmo Wi-Fi: um celular liga um RelayServer local e os dois conectam nele; a busca usa broadcast UDP.
## - Internet: os dois conectam no RelayServer do PC, publicado pelo Tailscale Funnel (wss://...ts.net).

signal connected
signal connection_failed(reason: String)
signal disconnected
signal message(msg: Dictionary)
signal hosts_found(hosts: Dictionary)   # ip -> nome

const PORT := 8910
const DISCOVERY_PORT := 8911
const DISCOVER_ASK := "RIFFRUSH?"
const DISCOVER_REPLY := "RIFFRUSH!"

var ws: WebSocketPeer = null
var server: RelayServer = null
var _was_open := false
var _timeout := 0.0
var _udp_host: PacketPeerUDP = null
var _udp_search: PacketPeerUDP = null
var _search_timer := 0.0
var found_hosts := {}


func is_open() -> bool:
	return ws != null and ws.get_ready_state() == WebSocketPeer.STATE_OPEN


func is_hosting_lan() -> bool:
	return server != null


func connect_to(url: String) -> void:
	_close_socket()
	ws = WebSocketPeer.new()
	var err := ws.connect_to_url(url)
	if err != OK:
		ws = null
		connection_failed.emit("Endereço inválido: %s" % url)
		return
	_timeout = 10.0
	_was_open = false


## Monta o endereço do servidor do PC a partir do que o usuário digitou.
func online_url(host: String) -> String:
	var h := host.strip_edges()
	if h.begins_with("ws://") or h.begins_with("wss://"):
		return h
	if h.begins_with("https://"):
		return "wss://" + h.substr(8)
	if h.begins_with("http://"):
		return "ws://" + h.substr(7)
	if h.is_valid_ip_address():  # IP do Tailscale (100.x) ou da rede local
		return "ws://%s:%d" % [h, PORT]
	return "wss://" + h  # nome do Tailscale Funnel


## Cria uma partida no Wi-Fi: liga o servidor neste celular e conecta nele.
func host_lan() -> Error:
	close()
	server = RelayServer.new()
	var err := server.start(PORT)
	if err != OK:
		server = null
		return err
	_udp_host = PacketPeerUDP.new()
	_udp_host.bind(DISCOVERY_PORT)
	connect_to("ws://127.0.0.1:%d" % PORT)
	return OK


func start_search() -> void:
	stop_search()
	found_hosts.clear()
	_udp_search = PacketPeerUDP.new()
	_udp_search.set_broadcast_enabled(true)
	_udp_search.bind(0)
	_search_timer = 0.0


func stop_search() -> void:
	if _udp_search:
		_udp_search.close()
	_udp_search = null


func send(data: Dictionary) -> void:
	if is_open():
		ws.send_text(JSON.stringify(data))


func close() -> void:
	if is_open():
		send({"t": "leave"})
	_close_socket()
	stop_search()
	if server:
		server.stop()
		server = null
	if _udp_host:
		_udp_host.close()
		_udp_host = null
	Global.mp = {}


func _close_socket() -> void:
	if ws:
		ws.close()
	ws = null
	_was_open = false


## IPs privados deste aparelho na rede local.
func local_ips() -> Array[String]:
	var out: Array[String] = []
	for a in IP.get_local_addresses():
		var ip := String(a)
		if not ip.is_valid_ip_address() or ip.contains(":"):
			continue
		if ip.begins_with("192.168.") or ip.begins_with("10."):
			out.append(ip)
		elif ip.begins_with("172."):
			var second := ip.get_slice(".", 1).to_int()
			if second >= 16 and second <= 31:
				out.append(ip)
	return out


func _process(delta: float) -> void:
	if server:
		server.poll()
	if ws:
		ws.poll()
		var st := ws.get_ready_state()
		if st == WebSocketPeer.STATE_OPEN:
			if not _was_open:
				_was_open = true
				connected.emit()
			while ws and ws.get_available_packet_count() > 0:
				var parsed: Variant = JSON.parse_string(ws.get_packet().get_string_from_utf8())
				if parsed is Dictionary:
					message.emit(parsed)
		elif st == WebSocketPeer.STATE_CLOSED:
			var was := _was_open
			ws = null
			_was_open = false
			if was:
				disconnected.emit()
			else:
				connection_failed.emit("Não foi possível conectar.")
		elif st == WebSocketPeer.STATE_CONNECTING:
			_timeout -= delta
			if _timeout <= 0.0:
				_close_socket()
				connection_failed.emit("O servidor não respondeu.")
	_poll_discovery(delta)


func _poll_discovery(delta: float) -> void:
	# quem hospeda responde às buscas
	if _udp_host:
		while _udp_host.get_available_packet_count() > 0:
			var pkt := _udp_host.get_packet().get_string_from_utf8()
			if pkt == DISCOVER_ASK:
				_udp_host.set_dest_address(_udp_host.get_packet_ip(), _udp_host.get_packet_port())
				_udp_host.put_packet((DISCOVER_REPLY + "|" + Global.player_name).to_utf8_buffer())
	# quem procura manda um "alguém aí?" por segundo
	if _udp_search:
		_search_timer -= delta
		if _search_timer <= 0.0:
			_search_timer = 1.0
			var targets: Array[String] = ["255.255.255.255"]
			for ip in local_ips():
				var parts := ip.split(".")
				targets.append("%s.%s.%s.255" % [parts[0], parts[1], parts[2]])
			for t in targets:
				_udp_search.set_dest_address(t, DISCOVERY_PORT)
				_udp_search.put_packet(DISCOVER_ASK.to_utf8_buffer())
		var changed := false
		while _udp_search.get_available_packet_count() > 0:
			var pkt := _udp_search.get_packet().get_string_from_utf8()
			var ip := _udp_search.get_packet_ip()
			if pkt.begins_with(DISCOVER_REPLY) and not found_hosts.has(ip):
				found_hosts[ip] = pkt.get_slice("|", 1)
				changed = true
		if changed:
			hosts_found.emit(found_hosts)
