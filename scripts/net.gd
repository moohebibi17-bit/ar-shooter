# Rooms: on the same Wi-Fi, or over mobile data through the server (online = true).
# One phone makes the room, the others join with its code.
# The phone that made the room decides (teams, loot, who won); the others follow.
extends Node

signal room_changed
signal match_started(info: Dictionary)
signal left_room(reason: String)
signal hit_received(from_id: int, damage: int)
signal state_changed(id: int)
signal loot_gone(index: int, by_id: int)
signal match_ended(winner_team: int)
signal pose_received(id: int, pos: Vector3, yaw: float)

const PORT := 7777
const DISCOVERY_PORT := 7778
const MAX_TEAM := 4

var players := {}         # id -> {"name": String, "team": 0 or 1}
var state := {}           # id -> {"hp": int, "alive": bool}, during a match
var obstacles := false
var in_match := false
var found := {}           # rooms seen on the Wi-Fi: ip -> {"name", "count", "time"}

const RelayPeer := preload("res://scripts/relay_peer.gd")

## true: this room goes through the server (mobile data), not the Wi-Fi
var online := false
var _peer: MultiplayerPeer
var _udp_out: PacketPeerUDP
var _udp_in: PacketPeerUDP
var _beacon_next := 0.0
var _loot_taken := {}


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(func():
		if not multiplayer.is_server():
			_hello.rpc_id(1, Settings.player_name))
	Online.room_ready.connect(_on_online_room)
	Online.join_failed.connect(func(text):
		if online:
			leave()
			left_room.emit(text))
	multiplayer.connection_failed.connect(func():
		leave()
		left_room.emit("ما قدرناش ندخلو. شوف الكود، ولازم تكونو في نفس الويفي"))
	multiplayer.server_disconnected.connect(func():
		leave()
		left_room.emit("صاحب الروم خرج، الروم تسكّرت"))


func is_host() -> bool:
	return _peer != null and multiplayer.is_server()


func in_room() -> bool:
	return _peer != null


func my_id() -> int:
	return multiplayer.get_unique_id()


## This phone's address on the Wi-Fi, like 192.168.1.57.
func local_ip() -> String:
	for a in IP.get_local_addresses():
		if a.begins_with("192.168.") or a.begins_with("10."):
			return a
		if a.begins_with("172."):
			var second := int(a.split(".")[1])
			if second >= 16 and second <= 31:
				return a
	return ""


## The room code is the last number of the address: the others are on the same Wi-Fi,
## so they already share the first three.
func room_code() -> String:
	if online:
		return Online.room_code if Online.room_code != "" else "…"
	var ip := local_ip()
	return ip.rsplit(".", true, 1)[1] if ip != "" else "?"


func code_to_ip(code: String) -> String:
	var ip := local_ip()
	if ip == "" or not code.is_valid_int():
		return ""
	return ip.rsplit(".", true, 1)[0] + "." + code


# ---------------- making and joining ----------------

func host_room() -> String:
	leave()
	var enet := ENetMultiplayerPeer.new()
	if enet.create_server(PORT, 7) != OK:
		return "ما قدرناش نصنعو الروم"
	_peer = enet
	multiplayer.multiplayer_peer = _peer
	players = {1: {"name": Settings.player_name, "team": 0}}
	obstacles = false
	_udp_out = PacketPeerUDP.new()
	_udp_out.set_broadcast_enabled(true)
	_udp_out.set_dest_address("255.255.255.255", DISCOVERY_PORT)
	room_changed.emit()
	return ""


## A room over mobile data: the server gives the code.
func host_online() -> String:
	leave()
	if not Online.is_online():
		return "ما راكش متصل بالسيرفر. شوف الإنترنت وعاود"
	online = true
	_peer = RelayPeer.new()
	multiplayer.multiplayer_peer = _peer
	players = {}
	obstacles = false
	Online.host_room()
	return ""


func join_online(code: String) -> String:
	leave()
	if not Online.is_online():
		return "ما راكش متصل بالسيرفر. شوف الإنترنت وعاود"
	if code.strip_edges().length() != 6 or not code.strip_edges().is_valid_int():
		return "كود الروم فيه 6 أرقام"
	online = true
	_peer = RelayPeer.new()
	multiplayer.multiplayer_peer = _peer
	Online.join_room(code)
	return ""


## The server answered with our place in the room.
func _on_online_room(_code: String, id: int) -> void:
	if not online or _peer == null:
		return
	_peer.start(id)
	if id == 1:
		players = {1: {"name": Settings.player_name, "team": 0}}
	room_changed.emit()


func join(ip: String) -> String:
	leave()
	if ip == "":
		return "اكتب كود الروم (رقم)"
	var enet := ENetMultiplayerPeer.new()
	if enet.create_client(ip, PORT) != OK:
		return "ما قدرناش ندخلو"
	_peer = enet
	multiplayer.multiplayer_peer = _peer
	return ""


func leave() -> void:
	if _peer != null:
		_peer.close()
		_peer = null
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	online = false
	_udp_out = null
	players.clear()
	state.clear()
	in_match = false


## Starts listening for rooms on the Wi-Fi (the list on the join screen).
func start_looking() -> void:
	found.clear()
	_udp_in = PacketPeerUDP.new()
	if _udp_in.bind(DISCOVERY_PORT) != OK:
		_udp_in = null


func stop_looking() -> void:
	if _udp_in != null:
		_udp_in.close()
		_udp_in = null


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if _udp_out != null and is_host() and not in_match and now >= _beacon_next:
		_beacon_next = now + 1.0
		var msg := JSON.stringify({"game": "arshooter", "name": Settings.player_name, "count": players.size()})
		_udp_out.put_packet(msg.to_utf8_buffer())
	if _udp_in != null:
		while _udp_in.get_available_packet_count() > 0:
			var data = JSON.parse_string(_udp_in.get_packet().get_string_from_utf8())
			var ip := _udp_in.get_packet_ip()
			if typeof(data) == TYPE_DICTIONARY and data.get("game") == "arshooter":
				found[ip] = {"name": str(data.get("name", "")), "count": int(data.get("count", 1)), "time": now}
		for ip in found.keys():
			if now - found[ip].time > 3.0:
				found.erase(ip)


# ---------------- room ----------------

func _on_peer_connected(_id: int) -> void:
	pass   # the new phone says hello with its name


func _on_peer_disconnected(id: int) -> void:
	if not is_host():
		return
	players.erase(id)
	if in_match and state.has(id):
		state[id].alive = false
		_send_state.rpc(id, 0, false)
		_check_end()
	_sync()


@rpc("any_peer", "reliable")
func _hello(player_name: String) -> void:
	if not is_host():
		return
	var id := multiplayer.get_remote_sender_id()
	if in_match or players.size() >= MAX_TEAM * 2:
		_kicked.rpc_id(id, "الروم عامرة ولا الجولة بدات")
		return
	var counts := team_counts()
	players[id] = {"name": player_name.left(16), "team": 0 if counts[0] <= counts[1] else 1}
	_sync()


@rpc("authority", "reliable")
func _kicked(reason: String) -> void:
	leave()
	left_room.emit(reason)


func _sync() -> void:
	_set_room.rpc(players, obstacles)
	room_changed.emit()


@rpc("authority", "reliable")
func _set_room(p: Dictionary, obs: bool) -> void:
	players = p
	obstacles = obs
	room_changed.emit()


func team_counts() -> Array:
	var c := [0, 0]
	for id in players:
		c[players[id].team] += 1
	return c


## "سولو ضد سكواد" and so on, from how many are in each team.
func mode_name() -> String:
	var c := team_counts()
	return "%s ضد %s" % [_size_name(c[0]), _size_name(c[1])]


func _size_name(n: int) -> String:
	match n:
		0:
			return "—"
		1:
			return "سولو"
		2:
			return "ديو"
		_:
			return "سكواد (%d)" % n


func can_start() -> String:
	var c := team_counts()
	if c[0] == 0 or c[1] == 0:
		return "لازم لاعب واحد على الأقل في كل فريق"
	if c[0] > MAX_TEAM or c[1] > MAX_TEAM:
		return "أكبر فريق: 4 لاعبين"
	return ""


func switch_team(id: int) -> void:
	if is_host() and players.has(id) and not in_match:
		players[id].team = 1 - players[id].team
		_sync()


func set_obstacles(on: bool) -> void:
	if is_host():
		obstacles = on
		_sync()


# ---------------- match ----------------

func start_match() -> void:
	if not is_host() or can_start() != "":
		return
	_begin.rpc({"seed": randi(), "obstacles": obstacles, "players": players})


@rpc("authority", "call_local", "reliable")
func _begin(info: Dictionary) -> void:
	players = info.players
	state.clear()
	for id in players:
		state[id] = {"hp": 100, "alive": true}
	_loot_taken.clear()
	in_match = true
	match_started.emit(info)


## Tells the player who got hit. Their own phone counts the damage.
func send_hit(target: int, damage: int) -> void:
	if target == my_id():
		_hit(damage)
	else:
		_hit.rpc_id(target, damage)


@rpc("any_peer", "reliable")
func _hit(damage: int) -> void:
	var from := multiplayer.get_remote_sender_id()
	hit_received.emit(from, damage)


## Each phone tells everyone its own health.
func send_state(hp: int, alive: bool) -> void:
	_send_state.rpc(my_id(), hp, alive)


@rpc("any_peer", "call_local", "reliable")
func _send_state(id: int, hp: int, alive: bool) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if sender != id and sender != 1:
		return   # only the player, or the room maker, can say how a player is
	state[id] = {"hp": hp, "alive": alive}
	state_changed.emit(id)
	if is_host():
		_check_end()


func alive_count(team: int) -> int:
	var n := 0
	for id in players:
		if players[id].team == team and state.get(id, {"alive": false}).alive:
			n += 1
	return n


func _check_end() -> void:
	if not in_match:
		return
	var a := alive_count(0)
	var b := alive_count(1)
	if a == 0 or b == 0:
		_end.rpc(1 if a == 0 else 0)


@rpc("authority", "call_local", "reliable")
func _end(winner: int) -> void:
	in_match = false
	match_ended.emit(winner)


func back_to_room() -> void:
	if is_host():
		_sync()


## Loot: asks the room maker, who gives each piece to the first one only.
func want_loot(index: int) -> void:
	if is_host():
		_want_loot_from(index, 1)
	else:
		_want_loot.rpc_id(1, index)


@rpc("any_peer", "reliable")
func _want_loot(index: int) -> void:
	_want_loot_from(index, multiplayer.get_remote_sender_id())


func _want_loot_from(index: int, by: int) -> void:
	if _loot_taken.has(index):
		return
	_loot_taken[index] = by
	_loot_gone.rpc(index, by)


@rpc("authority", "call_local", "reliable")
func _loot_gone(index: int, by: int) -> void:
	loot_gone.emit(index, by)


## Where this player is and which way they face, many times a second (may get lost, that is fine).
func send_pose(pos: Vector3, yaw: float) -> void:
	if in_room():
		_pose.rpc(pos, yaw)


@rpc("any_peer", "unreliable_ordered")
func _pose(pos: Vector3, yaw: float) -> void:
	pose_received.emit(multiplayer.get_remote_sender_id(), pos, yaw)
