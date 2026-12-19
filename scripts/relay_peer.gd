# A multiplayer peer that sends the game's packets through the server (mobile data),
# so the room code works without being on the same Wi-Fi. It behaves like the Wi-Fi
# one: the room maker is peer 1 and the others talk to it; Godot passes messages
# between guests through the room maker (server relay), as it does on Wi-Fi.
extends MultiplayerPeerExtension

var _id := 0
var _status := MultiplayerPeer.CONNECTION_DISCONNECTED
var _target := 0
var _mode := MultiplayerPeer.TRANSFER_MODE_RELIABLE
var _channel := 0
var _incoming: Array = []      # [[from, bytes], ...]
var _peers := {}


## Waits for the server to say which peer we are in the room.
func _init() -> void:
	_status = MultiplayerPeer.CONNECTION_CONNECTING
	Online.packet.connect(_on_packet)
	Online.peer_joined.connect(_on_joined)
	Online.peer_left.connect(_on_left)
	Online.room_closed.connect(_on_closed)


## The server answered: we are in the room as peer `id` (1 = we made it).
func start(id: int) -> void:
	_id = id
	_status = MultiplayerPeer.CONNECTION_CONNECTED
	if id != 1:
		_peers[1] = true
		peer_connected.emit(1)


func _on_packet(from: int, data: PackedByteArray) -> void:
	if _status == MultiplayerPeer.CONNECTION_CONNECTED:
		_incoming.append([from, data])


func _on_joined(id: int) -> void:
	if _id == 1 and not _peers.has(id):
		_peers[id] = true
		peer_connected.emit(id)


func _on_left(id: int) -> void:
	if _peers.has(id):
		_peers.erase(id)
		peer_disconnected.emit(id)


func _unhook() -> void:
	for pair in [[Online.packet, _on_packet], [Online.peer_joined, _on_joined],
			[Online.peer_left, _on_left], [Online.room_closed, _on_closed]]:
		if pair[0].is_connected(pair[1]):
			pair[0].disconnect(pair[1])


func _on_closed() -> void:
	_unhook()
	for id in _peers.keys():
		peer_disconnected.emit(id)
	_peers.clear()
	_status = MultiplayerPeer.CONNECTION_DISCONNECTED


func _get_available_packet_count() -> int:
	return _incoming.size()


func _get_packet_script() -> PackedByteArray:
	if _incoming.is_empty():
		return PackedByteArray()
	return _incoming.pop_front()[1]


func _get_packet_peer() -> int:
	return _incoming[0][0] if not _incoming.is_empty() else 0


func _put_packet_script(buffer: PackedByteArray) -> Error:
	if _status != MultiplayerPeer.CONNECTION_CONNECTED:
		return ERR_UNCONFIGURED
	Online.send_packet(_target if _id == 1 else 1, buffer)
	return OK


func _get_packet_channel() -> int:
	return 0


func _get_packet_mode() -> MultiplayerPeer.TransferMode:
	return MultiplayerPeer.TRANSFER_MODE_RELIABLE


func _set_transfer_channel(channel: int) -> void:
	_channel = channel


func _get_transfer_channel() -> int:
	return _channel


func _set_transfer_mode(mode: MultiplayerPeer.TransferMode) -> void:
	_mode = mode


func _get_transfer_mode() -> MultiplayerPeer.TransferMode:
	return _mode


func _set_target_peer(peer: int) -> void:
	_target = peer


func _is_server() -> bool:
	return _id == 1


func _is_server_relay_supported() -> bool:
	return true   # guests reach each other through the room maker, like on Wi-Fi


func _poll() -> void:
	pass   # Online reads the server every frame


func _close() -> void:
	_on_closed()
	Online.leave_room()


func _disconnect_peer(peer: int, _force: bool) -> void:
	if _id == 1 and _peers.has(peer):
		Online.kick(peer)
		_on_left(peer)


func _get_unique_id() -> int:
	return _id


func _get_connection_status() -> MultiplayerPeer.ConnectionStatus:
	return _status


func _get_max_packet_size() -> int:
	return 1 << 18
