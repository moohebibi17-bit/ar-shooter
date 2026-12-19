# Sounds made in code at start-up: no audio files, so the app stays small.
extends Node

const RATE := 22050

var rifle: AudioStreamWAV
var pistol: AudioStreamWAV
var boom: AudioStreamWAV
var empty: AudioStreamWAV
var click: AudioStreamWAV
var hit: AudioStreamWAV
var head: AudioStreamWAV
var reload: AudioStreamWAV

var _players: Array[AudioStreamPlayer] = []
var _next := 0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 7
	rifle = _shot(0.22, 34.0, 0.35)
	pistol = _shot(0.16, 46.0, 0.25)
	boom = _shot(1.1, 5.0, 0.85)
	empty = _tone(0.04, 900.0, 60.0)
	click = _tone(0.03, 1400.0, 90.0)
	hit = _tone(0.07, 1300.0, 40.0)
	head = _tone(0.12, 1900.0, 25.0)
	reload = _clicks()
	for i in 8:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)


func play(stream: AudioStream, volume := 1.0) -> void:
	if stream == null:
		return
	var p := _players[_next]
	_next = (_next + 1) % _players.size()
	p.stream = stream
	p.volume_db = linear_to_db(volume)
	p.play()


## A gunshot: a burst of noise that dies away, darker the larger 'body'.
func _shot(length: float, decay: float, body: float) -> AudioStreamWAV:
	var n := int(RATE * length)
	var d := PackedFloat32Array()
	d.resize(n)
	var low := 0.0
	for i in n:
		var t := float(i) / RATE
		var noise := _rng.randf_range(-1.0, 1.0)
		low += (noise - low) * (1.0 - body)
		var env := exp(-t * decay)
		var thump := sin(TAU * 70.0 * t) * exp(-t * 18.0) * body
		d[i] = (low * 1.6 + thump) * env
	return _wav(d)


func _tone(length: float, freq: float, decay: float) -> AudioStreamWAV:
	var n := int(RATE * length)
	var d := PackedFloat32Array()
	d.resize(n)
	for i in n:
		var t := float(i) / RATE
		d[i] = sin(TAU * freq * t) * exp(-t * decay) * 0.6
	return _wav(d)


func _clicks() -> AudioStreamWAV:
	var n := int(RATE * 0.6)
	var d := PackedFloat32Array()
	d.resize(n)
	for at in [0.02, 0.38, 0.48]:
		var s := int(at * RATE)
		for i in int(RATE * 0.04):
			if s + i < n:
				d[s + i] += _rng.randf_range(-1.0, 1.0) * exp(-i / (RATE * 0.006)) * 0.7
	return _wav(d)


func _wav(d: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(d.size() * 2)
	for i in d.size():
		bytes.encode_s16(i * 2, int(clampf(d[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	return w
