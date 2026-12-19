# One gun: magazine, spare bullets, fire rate and reload.
class_name Weapon
extends RefCounted

var name: String
var mag_size: int
var mag: int
var reserve: int
var shots_per_second: float
var automatic: bool
var recoil: float          # degrees the view kicks up per shot
var spread: float          # degrees of random spread, hip fire
var reload_seconds: float
var sound: AudioStream
var reloading := false
var _reload_done := 0.0
var _next_shot := 0.0


static func rifle() -> Weapon:
	return Weapon.new("بندقية", 30, 90, 10.0, true, 0.9, 1.6, 2.0, Sfx.rifle)


static func pistol() -> Weapon:
	return Weapon.new("مسدس", 12, 36, 5.0, false, 1.6, 1.0, 1.4, Sfx.pistol)


func _init(n: String, size: int, spare: int, rate: float, auto: bool, kick: float,
		spr: float, reload_time: float, snd: AudioStream) -> void:
	name = n
	mag_size = size
	mag = size
	reserve = spare
	shots_per_second = rate
	automatic = auto
	recoil = kick
	spread = spr
	reload_seconds = reload_time
	sound = snd


func can_fire(now: float) -> bool:
	return not reloading and mag > 0 and now >= _next_shot


func fired(now: float) -> void:
	mag -= 1
	_next_shot = now + 1.0 / shots_per_second


func start_reload(now: float) -> bool:
	if reloading or mag == mag_size or reserve == 0:
		return false
	reloading = true
	_reload_done = now + reload_seconds
	return true


func cancel_reload() -> void:
	reloading = false


func tick(now: float) -> void:
	if reloading and now >= _reload_done:
		var n := mini(mag_size - mag, reserve)
		mag += n
		reserve -= n
		reloading = false
