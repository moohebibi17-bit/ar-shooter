# A small QR code maker (byte mode, error level M, versions 1 to 10: up to 213 bytes).
# A port of the core of Project Nayuki's "QR Code generator library" (MIT license,
# Copyright (c) Project Nayuki, https://www.nayuki.io/page/qr-code-generator-library).
# Used once when the lobby opens: nothing here runs every frame.
class_name Qr
extends RefCounted

# version 1..10, error level M
const ECC_PER_BLOCK := [-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26]
const BLOCKS := [-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5]
const MAX_VERSION := 10

var size := 0
var _mod: Array = []    # [y][x] -> bool (dark)
var _fn: Array = []     # [y][x] -> bool (part of the fixed patterns)


## The QR code for `text` as an image: black on white, `scale` pixels a square, with the
## white border scanners need. null if the text is too long.
static func image(text: String, scale := 8) -> Image:
	var q := Qr.new()
	if not q._encode(text.to_utf8_buffer()):
		return null
	var border := 4
	var n := (q.size + border * 2) * scale
	var img := Image.create(n, n, false, Image.FORMAT_L8)
	img.fill(Color.WHITE)
	for y in q.size:
		for x in q.size:
			if q._mod[y][x]:
				img.fill_rect(Rect2i((x + border) * scale, (y + border) * scale, scale, scale), Color.BLACK)
	return img


## true/false for each square, row by row (for tests).
func dark(x: int, y: int) -> bool:
	return _mod[y][x]


func _encode(data: PackedByteArray) -> bool:
	var ver := 0
	for v in range(1, MAX_VERSION + 1):
		var count_bits := 8 if v <= 9 else 16
		if 4 + count_bits + data.size() * 8 <= _data_codewords(v) * 8:
			ver = v
			break
	if ver == 0:
		return false
	# the bits: mode "byte", length, the bytes, end, padding
	var bits: Array[int] = []
	_add_bits(bits, 4, 4)
	_add_bits(bits, data.size(), 8 if ver <= 9 else 16)
	for b in data:
		_add_bits(bits, b, 8)
	var cap := _data_codewords(ver) * 8
	_add_bits(bits, 0, mini(4, cap - bits.size()))
	_add_bits(bits, 0, (8 - bits.size() % 8) % 8)
	var pad := 0xEC
	while bits.size() < cap:
		_add_bits(bits, pad, 8)
		pad ^= 0xEC ^ 0x11
	var words := PackedByteArray()
	words.resize(bits.size() / 8)
	for i in bits.size():
		words[i >> 3] |= bits[i] << (7 - (i & 7))

	size = ver * 4 + 17
	_mod = []
	_fn = []
	for y in size:
		var row := []
		row.resize(size)
		row.fill(false)
		_mod.append(row)
		_fn.append(row.duplicate())
	_draw_patterns(ver)
	_draw_codewords(_add_ecc(words, ver))
	var best := 0
	var least := 1 << 30
	for m in 8:
		_apply_mask(m)
		_draw_format(m)
		var p := _penalty()
		if p < least:
			least = p
			best = m
		_apply_mask(m)   # undo
	_apply_mask(best)
	_draw_format(best)
	return true


static func _add_bits(bits: Array[int], val: int, n: int) -> void:
	for i in range(n - 1, -1, -1):
		bits.append((val >> i) & 1)


static func _raw_modules(ver: int) -> int:
	var r := (16 * ver + 128) * ver + 64
	if ver >= 2:
		var na := ver / 7 + 2
		r -= (25 * na - 10) * na - 55
		if ver >= 7:
			r -= 36
	return r


static func _data_codewords(ver: int) -> int:
	return _raw_modules(ver) / 8 - ECC_PER_BLOCK[ver] * BLOCKS[ver]


# ---------------- the fixed patterns ----------------

func _set_fn(x: int, y: int, d: bool) -> void:
	_mod[y][x] = d
	_fn[y][x] = true


func _draw_patterns(ver: int) -> void:
	for i in size:
		_set_fn(6, i, i % 2 == 0)
		_set_fn(i, 6, i % 2 == 0)
	_finder(3, 3)
	_finder(size - 4, 3)
	_finder(3, size - 4)
	var pos := _align_positions(ver)
	var n := pos.size()
	for i in n:
		for j in n:
			if not ((i == 0 and j == 0) or (i == 0 and j == n - 1) or (i == n - 1 and j == 0)):
				_alignment(pos[i], pos[j])
	_draw_format(0)   # place holder, drawn again with the mask
	if ver >= 7:
		var rem := ver
		for i in 12:
			rem = (rem << 1) ^ ((rem >> 11) * 0x1F25)
		var bits := (ver << 12) | rem
		for i in 18:
			var b := ((bits >> i) & 1) != 0
			var a := size - 11 + i % 3
			var c := i / 3
			_set_fn(a, c, b)
			_set_fn(c, a, b)


func _finder(x: int, y: int) -> void:
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			var d := maxi(absi(dx), absi(dy))
			var xx := x + dx
			var yy := y + dy
			if xx >= 0 and xx < size and yy >= 0 and yy < size:
				_set_fn(xx, yy, d != 2 and d != 4)


func _alignment(x: int, y: int) -> void:
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			_set_fn(x + dx, y + dy, maxi(absi(dx), absi(dy)) != 1)


func _align_positions(ver: int) -> Array:
	if ver == 1:
		return []
	var n := ver / 7 + 2
	var step := (ver * 8 + n * 3 + 5) / (n * 4 - 4) * 2
	var result := [6]
	var p := size - 7
	while result.size() < n:
		result.insert(1, p)
		p -= step
	return result


func _draw_format(mask: int) -> void:
	var data := (0 << 3) | mask   # level M is 0
	var rem := data
	for i in 10:
		rem = (rem << 1) ^ ((rem >> 9) * 0x537)
	var bits := ((data << 10) | rem) ^ 0x5412
	for i in range(0, 6):
		_set_fn(8, i, _bit(bits, i))
	_set_fn(8, 7, _bit(bits, 6))
	_set_fn(8, 8, _bit(bits, 7))
	_set_fn(7, 8, _bit(bits, 8))
	for i in range(9, 15):
		_set_fn(14 - i, 8, _bit(bits, i))
	for i in range(0, 8):
		_set_fn(size - 1 - i, 8, _bit(bits, i))
	for i in range(8, 15):
		_set_fn(8, size - 15 + i, _bit(bits, i))
	_set_fn(8, size - 8, true)


static func _bit(x: int, i: int) -> bool:
	return ((x >> i) & 1) != 0


# ---------------- data and error correction ----------------

func _add_ecc(data: PackedByteArray, ver: int) -> PackedByteArray:
	var nblocks: int = BLOCKS[ver]
	var ecc_len: int = ECC_PER_BLOCK[ver]
	var raw := _raw_modules(ver) / 8
	var nshort := nblocks - raw % nblocks
	var short_len := raw / nblocks
	var div := _rs_divisor(ecc_len)
	var blocks := []
	var k := 0
	for i in nblocks:
		var n := short_len - ecc_len + (0 if i < nshort else 1)
		var dat := data.slice(k, k + n)
		k += n
		var ecc := _rs_remainder(dat, div)
		if i < nshort:
			dat.append(0)   # a gap so all blocks line up
		dat.append_array(ecc)
		blocks.append(dat)
	var out := PackedByteArray()
	for i in blocks[0].size():
		for j in nblocks:
			if i != short_len - ecc_len or j >= nshort:
				out.append(blocks[j][i])
	return out


static func _rs_mul(x: int, y: int) -> int:
	var z := 0
	for i in range(7, -1, -1):
		z = (z << 1) ^ ((z >> 7) * 0x11D)
		z ^= ((y >> i) & 1) * x
	return z


static func _rs_divisor(degree: int) -> PackedByteArray:
	var r := PackedByteArray()
	r.resize(degree)
	r[degree - 1] = 1
	var root := 1
	for i in degree:
		for j in degree:
			r[j] = _rs_mul(r[j], root)
			if j + 1 < degree:
				r[j] ^= r[j + 1]
		root = _rs_mul(root, 0x02)
	return r


static func _rs_remainder(data: PackedByteArray, div: PackedByteArray) -> PackedByteArray:
	var r := PackedByteArray()
	r.resize(div.size())
	for b in data:
		var f := b ^ r[0]
		r.remove_at(0)
		r.append(0)
		for i in r.size():
			r[i] ^= _rs_mul(div[i], f)
	return r


func _draw_codewords(data: PackedByteArray) -> void:
	var i := 0
	var right := size - 1
	while right >= 1:
		if right == 6:
			right = 5
		for vert in size:
			for j in 2:
				var x := right - j
				var up := ((right + 1) & 2) == 0
				var y := size - 1 - vert if up else vert
				if not _fn[y][x] and i < data.size() * 8:
					_mod[y][x] = _bit(data[i >> 3], 7 - (i & 7))
					i += 1
		right -= 2


# ---------------- masks ----------------

func _apply_mask(m: int) -> void:
	for y in size:
		for x in size:
			var inv := false
			match m:
				0: inv = (x + y) % 2 == 0
				1: inv = y % 2 == 0
				2: inv = x % 3 == 0
				3: inv = (x + y) % 3 == 0
				4: inv = (x / 3 + y / 2) % 2 == 0
				5: inv = x * y % 2 + x * y % 3 == 0
				6: inv = (x * y % 2 + x * y % 3) % 2 == 0
				7: inv = ((x + y) % 2 + x * y % 3) % 2 == 0
			if inv and not _fn[y][x]:
				_mod[y][x] = not _mod[y][x]


func _penalty() -> int:
	var result := 0
	for pass_ in 2:   # rows, then columns
		for a in size:
			var run_color := false
			var run := 0
			var h := [0, 0, 0, 0, 0, 0, 0]
			for b in size:
				var c: bool = _mod[a][b] if pass_ == 0 else _mod[b][a]
				if c == run_color:
					run += 1
					if run == 5:
						result += 3
					elif run > 5:
						result += 1
				else:
					_history(run, h)
					if not run_color:
						result += _count_finder(h) * 40
					run_color = c
					run = 1
			if run_color:
				_history(run, h)
				run = 0
			run += size
			_history(run, h)
			result += _count_finder(h) * 40
	for y in size - 1:
		for x in size - 1:
			var c: bool = _mod[y][x]
			if c == _mod[y][x + 1] and c == _mod[y + 1][x] and c == _mod[y + 1][x + 1]:
				result += 3
	var dark_n := 0
	for y in size:
		for x in size:
			if _mod[y][x]:
				dark_n += 1
	var total := size * size
	var k := (absi(dark_n * 20 - total * 10) + total - 1) / total - 1
	return result + k * 10


func _history(run: int, h: Array) -> void:
	if h[0] == 0:
		run += size
	h.pop_back()
	h.push_front(run)


static func _count_finder(h: Array) -> int:
	var n: int = h[1]
	var core: bool = n > 0 and h[2] == n and h[3] == n * 3 and h[4] == n and h[5] == n
	return (1 if core and h[0] >= n * 4 and h[6] >= n else 0) + (1 if core and h[6] >= n * 4 and h[0] >= n else 0)
