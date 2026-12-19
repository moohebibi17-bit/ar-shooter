# The connection to the game's server on the internet: your profile (ID), friends,
# invites, and rooms over mobile data (the game packets go through the server).
extends Node

signal status_changed          # connecting / online / offline
signal profile_changed
signal friends_changed
signal notice(text: String)
signal invite_received(from_id: String, from_name: String, code: String)
signal room_ready(code: String, my_peer: int)
signal join_failed(text: String)
signal room_closed
signal peer_joined(id: int)
signal peer_left(id: int)
signal packet(from: int, data: PackedByteArray)
signal signed_in                 # Google said yes and the server knows us
signal sign_in_failed(text: String)
signal sign_in_needed            # the server wants a Google sign-in first

## The server's address. Empty: not set up yet.
const SERVER_URL := ""
const RETRY_SECONDS := 5.0
## Sign in with Google: the Web client ID. Empty: it comes from latest.json ("google").
const GOOGLE_CLIENT_ID := ""
const AR_PLUGIN := "ArShooterAR"

## SERVER_URL, or another one for testing (ARSHOOTER_SERVER)
var server_url := SERVER_URL
var my_id := ""
var stats := {"matches": 0, "wins": 0, "kills": 0}
var friends: Array = []        # [{id, name, online, in_room}]
var requests: Array = []       # [{id, name}] people who want to be your friend
var room_code := ""

var _ws: WebSocketPeer = null
var _state := WebSocketPeer.STATE_CLOSED
var _retry_at := 0.0
var _welcomed := false
var _google_token := ""        # a fresh Google ID token, sent once in hello
var last_heard := 0.0           # when the server last sent us anything


func _ready() -> void:
	my_id = Settings.online_id
	if server_url == "":
		server_url = Settings.server_url
	if OS.get_environment("ARSHOOTER_SERVER") != "":
		server_url = OS.get_environment("ARSHOOTER_SERVER")
	if Engine.has_singleton(AR_PLUGIN):
		var p := Engine.get_singleton(AR_PLUGIN)
		p.connect("google_signed_in", _on_google_token)
		p.connect("google_failed", func(why: String):
			sign_in_failed.emit("" if why == "cancel" else "تعذّر تسجيل الدخول بحساب Google. تحقق من الإنترنت وحاول مجددًا"))
	if may_connect():
		connect_now()


## The address from latest.json: remember it, and (re)connect if it changed.
func use_server(url: String) -> void:
	if url == server_url or OS.get_environment("ARSHOOTER_SERVER") != "":
		return
	server_url = url
	Settings.server_url = url
	Settings.save()
	if _ws != null:
		_ws.close()
		_ws = null
	connect_now()


func available() -> bool:
	return server_url != ""


# ---------------- account (Sign in with Google) ----------------

func google_client_id() -> String:
	if OS.get_environment("ARSHOOTER_GOOGLE_CLIENT") != "":
		return OS.get_environment("ARSHOOTER_GOOGLE_CLIENT")
	return GOOGLE_CLIENT_ID if GOOGLE_CLIENT_ID != "" else Settings.google_client


## Accounts are on: playing online needs a Google sign-in.
func accounts_on() -> bool:
	return google_client_id() != ""


func signed_in_now() -> bool:
	return Settings.account == "google"


## We talk to the server only with an account (or while accounts are not set up yet).
func may_connect() -> bool:
	return available() and (not accounts_on() or signed_in_now() or _google_token != "")


## The Web client ID from latest.json.
func use_google_client(id: String) -> void:
	if id == Settings.google_client:
		return
	Settings.google_client = id
	Settings.save()
	if not may_connect() and _ws != null:
		_ws.close()
		_ws = null
	status_changed.emit()


## Opens Google's account picker. Ends with signed_in or sign_in_failed.
func sign_in_with_google() -> void:
	if not Engine.has_singleton(AR_PLUGIN):
		sign_in_failed.emit("تسجيل الدخول بحساب Google متاح على الهاتف فقط")
		return
	if not available() or not accounts_on():
		sign_in_failed.emit("الخادم غير جاهز بعد. حاول لاحقًا")
		return
	Engine.get_singleton(AR_PLUGIN).googleSignIn(google_client_id())


## Google gave a token: send it to the server (with the old ID, so nothing is lost).
func _on_google_token(token: String, _name: String) -> void:
	_google_token = token
	_restart()


## For tests: sign in with a token made elsewhere.
func sign_in_with_token(token: String) -> void:
	_google_token = token
	_restart()


func sign_out() -> void:
	if Engine.has_singleton(AR_PLUGIN):
		Engine.get_singleton(AR_PLUGIN).googleSignOut()
	Settings.account = ""
	Settings.online_id = ""
	Settings.online_token = ""
	Settings.save()
	my_id = ""
	friends = []
	requests = []
	stats = {"matches": 0, "wins": 0, "kills": 0}
	_google_token = ""
	_restart()
	profile_changed.emit()


func _restart() -> void:
	if _ws != null:
		_ws.close()
		_ws = null
	_welcomed = false
	_state = WebSocketPeer.STATE_CLOSED
	_retry_at = 0.0
	if may_connect():
		connect_now()
	status_changed.emit()


func is_online() -> bool:
	return _welcomed and _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN


## What to show the player about the connection.
func status_text() -> String:
	if not available():
		return "الخادم غير مُعدّ بعد"
	if accounts_on() and not signed_in_now() and _google_token == "":
		return "سجّل الدخول بحساب Google للعب عبر الإنترنت"
	if is_online():
		return "متصل"
	return "جارٍ الاتصال بالخادم… (قد يستغرق دقيقة في المرة الأولى)"


func connect_now() -> void:
	if not may_connect():
		return
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 1 << 20
	_ws.outbound_buffer_size = 1 << 20
	_welcomed = false
	if _ws.connect_to_url(server_url) != OK:
		_ws = null
		_retry_at = _now() + RETRY_SECONDS
	status_changed.emit()


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _process(_delta: float) -> void:
	if not available():
		return
	if _ws == null:
		if _now() >= _retry_at and may_connect():
			connect_now()
		return
	_ws.poll()
	var st := _ws.get_ready_state()
	if st != _state:
		_state = st
		if st == WebSocketPeer.STATE_OPEN:
			var hello := {"t": "hello", "id": Settings.online_id, "token": Settings.online_token, "name": Settings.player_name}
			if _google_token != "":
				hello.google = _google_token
			_send(hello)
		elif st == WebSocketPeer.STATE_CLOSED:
			_ws = null
			_welcomed = false
			_retry_at = _now() + RETRY_SECONDS
			if room_code != "":
				room_code = ""
				room_closed.emit()
		status_changed.emit()
	if _ws == null:
		return
	while _ws != null and _ws.get_available_packet_count() > 0:
		last_heard = _now()
		var data := _ws.get_packet()
		if _ws.was_string_packet():
			var msg = JSON.parse_string(data.get_string_from_utf8())
			if typeof(msg) == TYPE_DICTIONARY:
				_on_message(msg)
		elif data.size() >= 4:
			packet.emit(data.decode_s32(0), data.slice(4))


func _send(msg: Dictionary) -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(msg))


func _on_message(m: Dictionary) -> void:
	match str(m.get("t", "")):
		"me":
			my_id = str(m.id)
			stats = m.get("stats", stats)
			Settings.online_id = my_id
			if m.has("token"):
				Settings.online_token = str(m.token)
			if str(m.get("name", "")) != "":
				Settings.player_name = str(m.name)
			Settings.save()
			var first := not _welcomed
			_welcomed = true
			if _google_token != "":
				_google_token = ""   # used once; from now on the game ID and token
				Settings.account = "google"
				Settings.save()
				signed_in.emit()
			profile_changed.emit()
			if first:
				status_changed.emit()
		"friends":
			friends = m.get("list", [])
			requests = m.get("requests", [])
			friends_changed.emit()
		"notice":
			notice.emit(str(m.get("msg", "")))
		"auth_failed":
			_google_token = ""
			_stop()
			sign_in_failed.emit(str(m.get("msg", "")))
		"sign_in_needed":
			Settings.account = ""
			Settings.save()
			_stop()
			sign_in_needed.emit()
		"invite":
			invite_received.emit(str(m.from), str(m.name), str(m.code))
		"room":
			room_code = str(m.code)
			room_ready.emit(room_code, int(m.me))
		"join_failed":
			join_failed.emit(str(m.get("msg", "")))
		"room_closed":
			room_code = ""
			room_closed.emit()
		"peer_join":
			peer_joined.emit(int(m.id))
		"peer_leave":
			peer_left.emit(int(m.id))


# ---------------- profile and friends ----------------

func change_name(n: String) -> void:
	_send({"t": "name", "name": n})


func add_friend(id: String) -> void:
	_send({"t": "add", "id": id.strip_edges()})


func accept(id: String) -> void:
	_send({"t": "accept", "id": id})


func refuse(id: String) -> void:
	_send({"t": "refuse", "id": id})


func remove_friend(id: String) -> void:
	_send({"t": "remove", "id": id})


func invite(id: String) -> void:
	_send({"t": "invite", "id": id})


func report_match(win: bool, kills: int) -> void:
	_send({"t": "stats", "win": win, "kills": kills})


# ---------------- rooms ----------------

func host_room() -> void:
	_send({"t": "host"})


func join_room(code: String) -> void:
	_send({"t": "join", "code": code.strip_edges()})


func leave_room() -> void:
	if room_code != "":
		room_code = ""
		_send({"t": "leave_room"})


func kick(peer: int) -> void:
	_send({"t": "kick", "id": peer})


## Stop talking to the server until the player signs in.
func _stop() -> void:
	if _ws != null:
		_ws.close()
		_ws = null
	_welcomed = false
	status_changed.emit()


## The line went quiet: close it and connect again (the room then tries to get back in).
func reconnect() -> void:
	if _ws != null:
		_ws.close()
		_ws = null
	_welcomed = false
	if room_code != "":
		room_code = ""
		room_closed.emit()
	_retry_at = _now()
	status_changed.emit()


## A game packet: 4 bytes saying who it is for, then the packet.
func send_packet(target: int, data: PackedByteArray) -> void:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	var buf := PackedByteArray()
	buf.resize(4)
	buf.encode_s32(0, target)
	buf.append_array(data)
	_ws.send(buf, WebSocketPeer.WRITE_MODE_BINARY)
