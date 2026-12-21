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
signal round_ended(winner_team: int, seed: int)   # a round is over, the next one comes
signal pose_received(id: int, pos: Vector3, yaw: float)
signal player_away(id: int, away: bool)          # lost the line during the match / came back
signal player_renamed(old_id: int, new_id: int)  # came back: same player, new number
signal connection_lost                           # this phone lost the room during the match
signal connection_back

const PORT := 7777
const DISCOVERY_PORT := 7778
const MAX_TEAM := 4
const MAX_HP := 400          # health in rooms (4 times the old 100)
const AWAY_SECONDS := 30.0   # a player who lost the line keeps their place this long
const QUIET_SECONDS := 6.0   # online: nothing from the server this long in a match = the line is gone

var players := {}         # id -> {"name", "team" (0 or 1), "ar" (has ARCore), "tag" (vest marker number)}
var state := {}           # id -> {"hp": int, "alive": bool}, during a match
var obstacles := false
var rounds := 3           # the room plays 3 or 5 rounds: the first team to win most of them wins
var wins := [0, 0]        # rounds won by each team
var round_no := 1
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

## coming back after the line was lost (this phone is a guest)
var rejoining := false
var _rejoin_until := 0.0
var _rejoin_next := 0.0
var _last_ip := ""             # the room we are in, to get back to it
var _last_code := ""
## the room maker: who is who, and who lost the line
var _keys := {}                # id -> player key
var _away := {}                # key -> {"id", "until"}
var _tick: Timer               # once a second, only during a match


func _ready() -> void:
	_tick = Timer.new()
	_tick.wait_time = 1.0
	_tick.timeout.connect(_on_tick)
	add_child(_tick)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(func():
		if not multiplayer.is_server():
			var me := _me()
			_hello.rpc_id(1, Settings.player_name, Settings.player_key, me.ar, me.tag))
	Online.room_ready.connect(_on_online_room)
	Online.join_failed.connect(func(text):
		if online and not rejoining:
			leave()
			left_room.emit(text))
	multiplayer.connection_failed.connect(func():
		if rejoining:
			return   # try again on the next tick
		leave()
		left_room.emit("تعذّر الانضمام. تحقق من الرمز، ويجب أن تكونوا على الواي فاي نفسه"))
	multiplayer.server_disconnected.connect(func():
		if rejoining:
			return
		# online, and our own line is fine: the room maker really left
		var room_gone := online and Online.is_online()
		if in_match and not room_gone:
			_lost()
			return
		leave()
		left_room.emit("غادر المضيف، وأُغلقت الغرفة"))


func is_host() -> bool:
	return _peer != null and multiplayer.is_server()


func in_room() -> bool:
	return _peer != null


func my_id() -> int:
	return multiplayer.get_unique_id()


## This phone as a player of the room: name, team, ARCore or not, its vest marker.
func _me(team := 0) -> Dictionary:
	var Tracker := preload("res://scripts/ar_tracker.gd")
	return {"name": Settings.player_name, "team": team, "ar": Tracker.availability() >= 1, "tag": Settings.tag_id}


## The player wearing vest marker n (not you), or -1.
func player_with_tag(n: int) -> int:
	for id in players:
		if id != my_id() and int(players[id].get("tag", -1)) == n:
			return id
	return -1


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
		return "تعذّر إنشاء الغرفة"
	_peer = enet
	multiplayer.multiplayer_peer = _peer
	players = {1: _me()}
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
		return "أنت غير متصل بالخادم. تحقق من الإنترنت وحاول مجددًا"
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
		return "أنت غير متصل بالخادم. تحقق من الإنترنت وحاول مجددًا"
	if code.strip_edges().length() != 6 or not code.strip_edges().is_valid_int():
		return "رمز الغرفة مكوّن من 6 أرقام"
	online = true
	_last_code = code.strip_edges()
	_peer = RelayPeer.new()
	multiplayer.multiplayer_peer = _peer
	Online.join_room(_last_code)
	return ""


## The server answered with our place in the room.
func _on_online_room(_code: String, id: int) -> void:
	if not online or _peer == null:
		return
	_peer.start(id)
	if id == 1:
		players = {1: _me()}
	room_changed.emit()


func join(ip: String) -> String:
	leave()
	if ip == "":
		return "أدخل رمز الغرفة (أرقام)"
	var enet := ENetMultiplayerPeer.new()
	if enet.create_client(ip, PORT) != OK:
		return "تعذّر الانضمام"
	_quick_timeout(enet, 1)
	_last_ip = ip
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
	rejoining = false
	_last_ip = ""
	_last_code = ""
	_keys.clear()
	_away.clear()
	_tick.stop()


## A Wi-Fi line counts as lost after a few seconds, not after half a minute.
func _quick_timeout(enet: ENetMultiplayerPeer, id: int) -> void:
	var p := enet.get_peer(id)
	if p != null:
		p.set_timeout(32, 3000, 8000)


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

func _on_peer_connected(id: int) -> void:
	if is_host() and _peer is ENetMultiplayerPeer:
		_quick_timeout(_peer, id)
	# the new phone says hello with its name


func _on_peer_disconnected(id: int) -> void:
	if not is_host():
		return
	if in_match and _keys.has(id) and state.get(id, {}).get("alive", false):
		# keep their place: they may come back
		_away[_keys[id]] = {"id": id, "until": _clock() + AWAY_SECONDS}
		_set_away.rpc(id, true)
		_tick.start()
		return
	_keys.erase(id)
	players.erase(id)
	if in_match and state.has(id):
		state[id].alive = false
		_send_state.rpc(id, 0, false)
		_check_end()
	_sync()


@rpc("any_peer", "reliable")
func _hello(player_name: String, key: String, ar: bool, tag: int) -> void:
	if not is_host():
		return
	var id := multiplayer.get_remote_sender_id()
	if in_match and _away.has(key):
		_take_back(key, id)
		return
	if in_match or players.size() >= MAX_TEAM * 2:
		_kicked.rpc_id(id, "الغرفة ممتلئة أو أن الجولة بدأت")
		return
	var counts := team_counts()
	players[id] = {"name": player_name.left(16), "team": 0 if counts[0] <= counts[1] else 1, "ar": ar, "tag": tag}
	_keys[id] = key
	_sync()


@rpc("authority", "reliable")
func _kicked(reason: String) -> void:
	leave()
	left_room.emit(reason)


func _sync() -> void:
	_set_room.rpc(players, obstacles, rounds)
	room_changed.emit()


@rpc("authority", "reliable")
func _set_room(p: Dictionary, obs: bool, n: int) -> void:
	players = p
	obstacles = obs
	rounds = n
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
			return "فردي"
		2:
			return "ثنائي"
		_:
			return "فرقة (%d)" % n


func can_start() -> String:
	var c := team_counts()
	if c[0] == 0 or c[1] == 0:
		return "يلزم لاعب واحد على الأقل في كل فريق"
	if c[0] > MAX_TEAM or c[1] > MAX_TEAM:
		return "الحد الأقصى للفريق: 4 لاعبين"
	return ""


func switch_team(id: int) -> void:
	if is_host() and players.has(id) and not in_match:
		players[id].team = 1 - players[id].team
		_sync()


func set_obstacles(on: bool) -> void:
	if is_host():
		obstacles = on
		_sync()


func set_rounds(n: int) -> void:
	if is_host() and not in_match:
		rounds = n
		_sync()


# ---------------- match ----------------

func start_match() -> void:
	if not is_host() or can_start() != "":
		return
	_begin.rpc({"seed": randi(), "obstacles": obstacles, "players": players, "rounds": rounds})


@rpc("authority", "call_local", "reliable")
func _begin(info: Dictionary) -> void:
	players = info.players
	rounds = int(info.get("rounds", 3))
	wins = [0, 0]
	round_no = 1
	state.clear()
	for id in players:
		state[id] = {"hp": MAX_HP, "alive": true}
	_loot_taken.clear()
	_away.clear()
	_tick.start()
	_bucket.clear()
	_blast.clear()
	last_pose.clear()
	gps.clear()
	in_match = true
	match_started.emit(info)


# ---------------- hits: the room maker checks each one ----------------

const HIT_GUN := 0             # the stick man around the phone (ARCore places)
const HIT_NADE := 1
const HIT_TAG := 2              # the vest marker was seen under the cross
const HIT_GPS := 3              # a person under the cross, and only this player that way (GPS)
const HIT_AI := 4               # a person under the cross, and only one other player is left
const HIT_GPS_NADE := 5         # a grenade, placed by GPS and compass (phones without ARCore)
const MAX_SHOT := 60.0          # meters
const MAX_GPS_SHOT := 150.0     # meters, GPS is rough
const FACING := deg_to_rad(60)  # the target must be about in front of the shooter
const NADE_REACH := 4.0         # target to blast point (blast radius 2.5, poses arrive late)
const NADE_THROW := 40.0        # shooter to blast point

signal hit_refused(from_id: int, why: String)
signal my_hit_refused(target: int, why: String)   # the room maker said no to one of your hits
signal ping_measured(ms: int)
signal nade_thrown(from_id: int, world: PackedVector3Array, north: PackedVector3Array)

var refused := 0                # hits the room maker said no to (for tests)
var last_pose := {}             # id -> [pos, yaw]: where each player was last
var gps := {}                   # id -> [lat, lon, accuracy m, time s]: outdoors, every phone
var _bucket := {}               # "id:kind" -> [tokens, time]: how fast each one may hit
var _blast := {}                # id -> [point, time]: the last grenade of each player


## You hit someone: the room maker checks it, then tells them.
func claim_hit(target: int, damage: int, head: bool, kind: int, at := Vector3.ZERO) -> void:
	if is_host():
		_judge(1, target, damage, head, kind, at)
	elif in_room() and not rejoining:
		_claim_hit.rpc_id(1, target, damage, head, kind, at)


@rpc("any_peer", "reliable")
func _claim_hit(target: int, damage: int, head: bool, kind: int, at: Vector3) -> void:
	if is_host():
		_judge(multiplayer.get_remote_sender_id(), target, damage, head, kind, at)


func _judge(from: int, target: int, damage: int, head: bool, kind: int, at: Vector3) -> void:
	var why := check_hit(from, target, damage, head, kind, at)
	if why != "":
		refused += 1
		hit_refused.emit(from, why)
		if from == my_id():
			my_hit_refused.emit(target, why)
		else:
			_refused.rpc_id(from, target, why)
		return
	if target == my_id():
		hit_received.emit(from, damage)
	else:
		_hit.rpc_id(target, from, damage)


## "" if the hit can be true, or why not.
func check_hit(from: int, target: int, damage: int, head: bool, kind: int, at: Vector3) -> String:
	if not in_match:
		return "no match"
	if from == target or not players.has(from) or not players.has(target):
		return "who"
	if not state.get(from, {}).get("alive", false) or not state.get(target, {}).get("alive", false):
		return "dead"
	if state[target].get("away", false):
		return "away"
	if kind == HIT_GPS_NADE:
		# placed by GPS, or by where the thrower's camera saw them: check GPS only if both have it
		if damage < 10 or damage > MAX_HP:
			return "damage"
		if gps.has(from) and gps.has(target) and gps_distance(from, target) > NADE_THROW + 20.0:
			return "blast place"
		var t := Time.get_ticks_msec() / 1000.0
		var last: Array = _blast.get(from, [Vector3.INF, -100.0])
		if last[0].distance_to(at) > 0.5 or t - last[1] > 0.5:
			if not _token("%d:nade" % from, 0.5, 2.0):
				return "too many grenades"
			_blast[from] = [at, t]
		return ""
	if kind == HIT_TAG or kind == HIT_GPS or kind == HIT_AI:
		# the shooter's camera saw them: check only what can be checked
		if kind == HIT_AI:
			var left := []
			for id in players:
				if id != from and state.get(id, {}).get("alive", false) and not state[id].get("away", false):
					left.append(id)
			if left.size() != 1 or left[0] != target:
				return "not alone"
		if kind == HIT_GPS:
			if not gps.has(from) or not gps.has(target):
				return "no place"
			if gps_distance(from, target) > MAX_GPS_SHOT:
				return "too far"
		if not _gun_damage_ok(damage, head):
			return "damage"
		if not _token("%d:gun" % from, (10.0 if damage == (30 if head else 20) else 5.0) * 1.3, 4.0):
			return "too fast"
		return ""
	if not last_pose.has(from) or not last_pose.has(target):
		return "no place"
	var a: Vector3 = last_pose[from][0]
	var b: Vector3 = last_pose[target][0]
	if a.distance_to(b) > MAX_SHOT:
		return "too far"
	if kind == HIT_GUN:
		# rifle: 20, 30 on the head, 10 shots a second; pistol: 30, 45 on the head, 5 a second
		var rate := 0.0
		if damage == (30 if head else 20):
			rate = 10.0
		elif damage == (45 if head else 30):
			rate = 5.0
		if rate == 0.0:
			return "damage"
		var flat := Vector3(b.x - a.x, 0, b.z - a.z)
		if flat.length() > 1.5:
			var yaw: float = last_pose[from][1]
			var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
			if fwd.angle_to(flat) > FACING:
				return "not facing"
		if not _token("%d:gun" % from, rate * 1.3, 4.0):
			return "too fast"
	elif kind == HIT_NADE:
		if damage < 10 or damage > MAX_HP:
			return "damage"
		if at.distance_to(b) > NADE_REACH or at.distance_to(a) > NADE_THROW:
			return "blast place"
		# one grenade hurts many: count it once
		var t := Time.get_ticks_msec() / 1000.0
		var last: Array = _blast.get(from, [Vector3.INF, -100.0])
		if last[0].distance_to(at) > 0.5 or t - last[1] > 0.5:
			if not _token("%d:nade" % from, 0.5, 2.0):
				return "too many grenades"
			_blast[from] = [at, t]
	else:
		return "kind"
	return ""


func _gun_damage_ok(damage: int, head: bool) -> bool:
	return damage == (30 if head else 20) or damage == (45 if head else 30)


## Meters between two players, from their GPS.
func gps_distance(a: int, b: int) -> float:
	return gps_offset(gps[a], gps[b]).length()


## Where GPS fix b is from fix a, in meters: x east, y north.
static func gps_offset(a: Array, b: Array) -> Vector2:
	var north := (float(b[0]) - float(a[0])) * 110540.0
	var east := (float(b[1]) - float(a[1])) * 111320.0 * cos(deg_to_rad(float(a[0])))
	return Vector2(east, north)


## This phone's GPS fix, sent to everyone (once a second, outdoors).
func send_gps(lat: float, lon: float, accuracy: float) -> void:
	if in_room() and not rejoining:
		gps[my_id()] = [lat, lon, accuracy, _clock()]
		_gps.rpc(lat, lon, accuracy)


@rpc("any_peer", "unreliable_ordered")
func _gps(lat: float, lon: float, accuracy: float) -> void:
	gps[multiplayer.get_remote_sender_id()] = [lat, lon, accuracy, _clock()]


## A grenade was thrown: everyone draws it. world: the path in the shared ARCore world
## (empty without it); north: the path from the thrower's feet, x east, -z north (empty without a compass).
func send_nade(world: PackedVector3Array, north: PackedVector3Array) -> void:
	if in_room() and not rejoining:
		_nade.rpc(world, north)


@rpc("any_peer", "reliable")
func _nade(world: PackedVector3Array, north: PackedVector3Array) -> void:
	if world.size() > 400 or north.size() > 400:
		return
	nade_thrown.emit(multiplayer.get_remote_sender_id(), world, north)


## A bucket that fills at `rate` a second, up to `size`: each hit takes one.
func _token(key: String, rate: float, size: float) -> bool:
	var t := Time.get_ticks_msec() / 1000.0
	var b: Array = _bucket.get(key, [size, t])
	var have := minf(size, b[0] + (t - b[1]) * rate)
	if have < 1.0:
		_bucket[key] = [have, t]
		return false
	_bucket[key] = [have - 1.0, t]
	return true


## Only the room maker tells you that you got hit.
@rpc("authority", "reliable")
func _hit(from: int, damage: int) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	hit_received.emit(from, damage)


## The room maker said no to your hit, and why (for the diagnosis panel).
@rpc("authority", "reliable")
func _refused(target: int, why: String) -> void:
	if multiplayer.get_remote_sender_id() == 1:
		my_hit_refused.emit(target, why)


## How long a message takes to the room maker and back (diagnosis panel only).
func ping_host() -> void:
	if is_host():
		ping_measured.emit(0)
	elif in_room() and not rejoining:
		_ping.rpc_id(1, Time.get_ticks_msec())


@rpc("any_peer", "unreliable")
func _ping(t: int) -> void:
	if is_host():
		_pong.rpc_id(multiplayer.get_remote_sender_id(), t)


@rpc("authority", "unreliable")
func _pong(t: int) -> void:
	ping_measured.emit(Time.get_ticks_msec() - t)


## Each phone tells everyone its own health.
func send_state(hp: int, alive: bool) -> void:
	if not rejoining:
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
		var w := 1 if a == 0 else 0
		var won := wins.duplicate()
		won[w] += 1
		if won[w] >= rounds / 2 + 1:
			_end.rpc(w, won)
		else:
			_round_end.rpc(w, won, randi())


## A round is over (not the match): everyone comes back with full health, new loot.
@rpc("authority", "call_local", "reliable")
func _round_end(winner: int, won: Array, seed: int) -> void:
	wins = won
	round_no += 1
	for id in state:
		state[id].hp = MAX_HP
		state[id].alive = true
	_loot_taken.clear()
	_bucket.clear()
	_blast.clear()
	round_ended.emit(winner, seed)


@rpc("authority", "call_local", "reliable")
func _end(winner: int, won: Array) -> void:
	wins = won
	in_match = false
	match_ended.emit(winner)


func back_to_room() -> void:
	if is_host():
		_sync()


## Loot: asks the room maker, who gives each piece to the first one only.
func want_loot(index: int) -> void:
	if is_host():
		_want_loot_from(index, 1)
	elif not rejoining:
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
	if in_room() and not rejoining:
		last_pose[my_id()] = [pos, yaw]
		_pose.rpc(pos, yaw)


@rpc("any_peer", "unreliable_ordered")
func _pose(pos: Vector3, yaw: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	last_pose[id] = [pos, yaw]
	pose_received.emit(id, pos, yaw)


# ---------------- losing the line and coming back ----------------

func _clock() -> float:
	return Time.get_ticks_msec() / 1000.0


## Once a second during a match: retry getting back in, and drop who did not come back.
func _on_tick() -> void:
	var t := _clock()
	if rejoining:
		if t >= _rejoin_until:
			leave()
			left_room.emit("انقطع الاتصال ولم تتمكن من العودة إلى الغرفة في الوقت المحدد")
			return
		if t >= _rejoin_next:
			_rejoin_next = t + 3.0
			_reconnect()
	elif in_match and online and not is_host() and Online.last_heard > 0.0 \
			and t - Online.last_heard > QUIET_SECONDS:
		Online.reconnect()   # the line is dead even if the phone does not know yet
	if is_host():
		for key in _away.keys():
			if t >= _away[key].until:
				_away_over(key)
	if not in_match and not rejoining and _away.is_empty():
		_tick.stop()


## This phone lost the room in the middle of a match: keep everything, try to get back.
func _lost() -> void:
	rejoining = true
	_rejoin_until = _clock() + AWAY_SECONDS
	_rejoin_next = _clock() + 1.0
	_tick.start()
	connection_lost.emit()


## The "عاود ادخل" button.
func reconnect_now() -> void:
	if rejoining:
		_rejoin_next = 0.0
		_on_tick()


func _reconnect() -> void:
	if _peer != null:
		_peer.close()
		_peer = null
	if online:
		if not Online.is_online():
			return   # wait for the internet to come back
		_peer = RelayPeer.new()
		multiplayer.multiplayer_peer = _peer
		Online.join_room(_last_code)
	else:
		var enet := ENetMultiplayerPeer.new()
		if enet.create_client(_last_ip, PORT) != OK:
			return
		_quick_timeout(enet, 1)
		_peer = enet
		multiplayer.multiplayer_peer = _peer


## The room maker: a player is away / back.
@rpc("authority", "call_local", "reliable")
func _set_away(id: int, on: bool) -> void:
	if state.has(id):
		state[id].away = on
	player_away.emit(id, on)
	state_changed.emit(id)


## The room maker: they did not come back in time. Out, like before.
func _away_over(key: String) -> void:
	var id: int = _away[key].id
	_away.erase(key)
	_keys.erase(id)
	_send_state.rpc(id, 0, false)
	players.erase(id)
	_check_end()


## The room maker: the same player is back with a new number.
func _take_back(key: String, new_id: int) -> void:
	var old_id: int = _away[key].id
	_away.erase(key)
	_keys.erase(old_id)
	_keys[new_id] = key
	_rename(old_id, new_id)
	state[new_id].away = false
	for i in _loot_taken:
		if _loot_taken[i] == old_id:
			_loot_taken[i] = new_id
	_rejoined.rpc(old_id, new_id)
	_resume.rpc_id(new_id, players, state, _loot_taken.keys(), wins, round_no)
	_set_away.rpc(new_id, false)


func _rename(old_id: int, new_id: int) -> void:
	if players.has(old_id):
		players[new_id] = players[old_id]
		players.erase(old_id)
	if state.has(old_id):
		state[new_id] = state[old_id]
		state.erase(old_id)
	if last_pose.has(old_id):
		last_pose[new_id] = last_pose[old_id]
		last_pose.erase(old_id)
	if gps.has(old_id):
		gps[new_id] = gps[old_id]
		gps.erase(old_id)
	player_renamed.emit(old_id, new_id)


@rpc("authority", "reliable")
func _rejoined(old_id: int, new_id: int) -> void:
	_rename(old_id, new_id)


## To the one who came back: the room as it is now.
@rpc("authority", "reliable")
func _resume(p: Dictionary, st: Dictionary, taken: Array, won: Array, n: int) -> void:
	players = p
	state = st
	wins = won
	round_no = n
	in_match = true
	rejoining = false
	for index in taken:
		loot_gone.emit(index, -1)
	connection_back.emit()
