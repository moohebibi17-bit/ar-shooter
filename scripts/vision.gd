# What the camera sees under the cross: people (the person finder) and vest markers.
# It looks at one picture at a time, only when asked (a shot, or while aiming), never on
# every frame. The work is done by the Android plugin on its own thread.
#
# Places are kept on the screen from 0 to 1, before the aim zoom; to_screen() adds the zoom.
extends Node

signal seen(result: Dictionary)

const PLUGIN := "ArShooterAR"
const WAIT := 1.5          # seconds: an answer that takes longer is dropped

var plugin: Object = null
var tracker: Node = null       # ARCore, when it runs: it gives the picture itself
var camera_view: Node = null   # else Godot's camera
## the last answer: {"time", "people": [Rect2], "scores": [float], "tags": [{id, pos, size}], "ms", "with_people"}
var last := {}
var _wait_id := -1
var _wait_since := 0.0
var _wait_people := false


func _ready() -> void:
	if Engine.has_singleton(PLUGIN):
		plugin = Engine.get_singleton(PLUGIN)


func available() -> bool:
	return plugin != null


func busy() -> bool:
	return _wait_id >= 0


## Look at the next picture: for people too (the model), or only markers.
func request(people: bool) -> bool:
	if plugin == null or _wait_id >= 0:
		return false
	var id := -1
	if tracker != null and tracker.running:
		id = plugin.requestVision(people, true)
	elif camera_view != null:
		var pic: Array = camera_view.picture()
		if pic.is_empty():
			return false
		id = plugin.visionImage(pic[0], pic[1], pic[2], pic[3], camera_view.turns(), people, true)
	if id < 0:
		return false
	_wait_id = id
	_wait_people = people
	_wait_since = _clock()
	return true


## How old the last answer is, in seconds.
func age() -> float:
	return _clock() - float(last.get("time", -100.0))


func _process(_delta: float) -> void:
	if _wait_id < 0:
		return
	var r: PackedFloat32Array = plugin.getVision()
	if r.size() >= 5 and int(r[0]) == _wait_id:
		_wait_id = -1
		last = _read(r)
		seen.emit(last)
	elif _clock() - _wait_since > WAIT:
		_wait_id = -1


func _read(r: PackedFloat32Array) -> Dictionary:
	var on_screen := int(r[1]) == 1
	var np := int(r[2])
	var nt := int(r[3])
	var out := {"time": _clock(), "people": [], "scores": [], "tags": [], "ms": r[4],
			"with_people": _wait_people, "failed": r[4] < 0.0}
	var i := 5
	for k in np:
		var a := _view(Vector2(r[i], r[i + 1]), on_screen)
		var b := _view(Vector2(r[i + 2], r[i + 3]), on_screen)
		out.people.append(Rect2(a, b - a).abs())
		out.scores.append(r[i + 4])
		i += 5
	for k in nt:
		var size: float = r[i + 3]
		if not on_screen and camera_view != null:
			# a part of the picture's height -> a part of the screen's height
			size = absf(camera_view.upright_to_view(Vector2(0.5, size)).y - camera_view.upright_to_view(Vector2(0.5, 0.0)).y)
		out.tags.append({"id": int(r[i]), "pos": _view(Vector2(r[i + 1], r[i + 2]), on_screen), "size": size})
		i += 5
	return out


func _view(p: Vector2, on_screen: bool) -> Vector2:
	if on_screen or camera_view == null:
		return p
	return camera_view.upright_to_view(p)


## Screen place (0..1, before zoom) -> screen place now (0..1), with the aim zoom.
func to_screen(p: Vector2) -> Vector2:
	var z: float = camera_view.zoom if camera_view != null else 1.0
	return (p - Vector2(0.5, 0.5)) * z + Vector2(0.5, 0.5)


## Screen place now (0..1) -> before zoom.
func from_screen(p: Vector2) -> Vector2:
	var z: float = camera_view.zoom if camera_view != null else 1.0
	return (p - Vector2(0.5, 0.5)) / z + Vector2(0.5, 0.5)


func error() -> String:
	return plugin.visionError() if plugin != null else ""


func _clock() -> float:
	return Time.get_ticks_msec() / 1000.0
