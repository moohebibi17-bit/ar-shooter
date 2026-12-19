# Starts the app and draws the menus. Everything is built from code.
extends Node

const GAME_NAME := "AR Shooter"
const TrainingScene := preload("res://scripts/training.gd")
const MatchScene := preload("res://scripts/match.gd")

var _menu: CanvasLayer
var _on_home := false
var _on_lobby := false
var _on_profile := false
var _on_sign_in := false
var _sign_in_msg := ""
var _profile_msg := ""
var _round: Node = null
var _rooms_box: VBoxContainer


func _ready() -> void:
	RenderingServer.set_default_clear_color(Ui.BG)
	Updater.found.connect(func(): if _on_home: show_home())
	Net.room_changed.connect(func(): if _on_lobby: show_lobby())
	Net.match_started.connect(_start_match)
	Net.left_room.connect(func(reason):
		_end_round_node()
		show_room_menu(reason))
	Online.invite_received.connect(_on_invite)
	if Engine.has_singleton(AR_PLUGIN):
		var p := Engine.get_singleton(AR_PLUGIN)
		p.connect("qr_scanned", _on_qr_scanned)
		p.connect("qr_failed", func(why: String):
			if why != "cancel":
				_toast("السكانر ما خدمش. لازم الإنترنت أول مرة (Google Play Services)"))
	Online.profile_changed.connect(func(): if _on_profile: show_profile())
	Online.friends_changed.connect(func(): if _on_profile: show_profile())
	Online.status_changed.connect(func():
		if _on_profile:
			show_profile()
		elif _on_home:
			show_home())
	Online.notice.connect(func(t): _toast(t))
	Online.signed_in.connect(func():
		if _on_sign_in or _on_profile:
			_toast("مرحبا %s!" % Settings.player_name)
			show_home())
	Online.sign_in_failed.connect(func(text: String):
		if _on_sign_in:
			show_sign_in(text)
		elif text != "":
			_toast(text))
	Online.sign_in_needed.connect(func():
		if _round == null:
			show_sign_in(""))
	show_home()


func _new_screen() -> Control:
	if _menu != null:
		_menu.queue_free()
	_menu = CanvasLayer.new()
	add_child(_menu)
	_on_home = false
	_on_profile = false
	_on_sign_in = false
	var root := Control.new()
	Ui.fill(root)
	_menu.add_child(root)
	_on_lobby = false
	_rooms_box = null
	Net.stop_looking()
	var bg := ColorRect.new()
	bg.color = Ui.BG
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(Ui.fill(bg))
	return root


# ---------------- home ----------------

func show_home() -> void:
	if Online.accounts_on() and Settings.account == "":
		show_sign_in("")
		return
	var root := _new_screen()
	_on_home = true

	Ui.place(Ui.label(root, GAME_NAME, 24, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 22, 400, 40)
	Ui.place(Ui.button(root, "الإعدادات", Ui.PANEL, Ui.TEXT, 14, show_settings), 0, 0, 28, 20, 110, 44)
	Ui.place(Ui.button(root, "البروفايل والصحاب", Ui.PANEL, Ui.TEXT, 14, show_profile), 0, 0, 146, 20, 160, 44)
	if Online.available():
		var dot := Ui.box(root, Ui.GREEN if Online.is_online() else Ui.MUTED, Ui.ROUND)
		Ui.place(dot, 0, 0, 316, 38, 9, 9)
		if Online.requests.size() > 0:
			Ui.place(Ui.label(root, "طلب صداقة جديد!", 12, Ui.ACCENT, HORIZONTAL_ALIGNMENT_LEFT), 0, 0, 330, 30, 140, 24)

	# big card: the room, to play with friends with the camera
	var br := Ui.button(root, "", Ui.ACCENT, Ui.ON_ACCENT, 14, show_room_menu.bind(""), 16)
	Ui.place(br, 1, 1, -28, -24, 430, 258)
	Ui.place(Ui.label(br, "بالكاميرا (AR) · سولو، ديو ولا سكواد", 14, Ui.ON_ACCENT), 1, 0, -22, 18, 390, 24)
	Ui.place(Ui.label(br, "الروم مع صحابك", 34, Ui.ON_ACCENT), 1, 0.5, -22, -14, 380, 48)
	var room_note := "كونو في نفس البلاصة · ويفي ولا بيانات"
	if Online.accounts_on() and not Online.signed_in_now():
		room_note = "تحتاج حساب Google"
	Ui.place(Ui.label(br, room_note, 14, Ui.ON_ACCENT), 1, 0.5, -22, 22, 380, 24)
	var go := Ui.box(br, Ui.ON_ACCENT, 10)
	Ui.place(go, 1, 1, -22, -20, 110, 42)
	Ui.fill(Ui.label(go, "ادخل", 16, Ui.ACCENT, HORIZONTAL_ALIGNMENT_CENTER))

	# training card: in a virtual yard, or on the real world with the camera
	var tr := Ui.box(root, Ui.PANEL, 16)
	Ui.place(tr, 0, 1, 28, -24, 320, 258)
	Ui.place(Ui.label(tr, "تدريب", 30, Ui.TEXT), 1, 0.5, -22, -40, 280, 44)
	Ui.place(Ui.label(tr, "أهداف تتحرك 360°", 14, Ui.MUTED), 1, 0.5, -22, -6, 280, 24)
	Ui.place(Ui.label(tr, "أحسن نتيجة %d · بالكاميرا %d" % [Settings.best_training, Settings.best_camera], 14, Ui.MUTED), 1, 0.5, -22, 20, 280, 24)
	Ui.place(Ui.button(tr, "بلا كاميرا", Ui.ACCENT, Ui.ON_ACCENT, 15, start_training), 1, 1, -22, -20, 130, 42)
	Ui.place(Ui.button(tr, "بالكاميرا", Ui.LINE, Ui.TEXT, 15, start_camera), 0, 1, 22, -20, 130, 42)

	var ver := "نسخة %d" % BuildInfo.BUILD if BuildInfo.BUILD > 0 else "نسخة تجريبية"
	Ui.place(Ui.label(root, ver, 11, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 1, 0, -4, 200, 16)

	# a new build is out: offer it at the top
	if Updater.available():
		var bar := Ui.button(root, "كاين تحديث جديد (نسخة %d) · اضغط باش تحمّلو" % Updater.latest,
				Ui.GREEN, Ui.ON_ACCENT, 14, Callable(), 10)
		bar.pressed.connect(func():
			Sfx.play(Sfx.click, 0.5)
			Updater.download()
			bar.text = "راه يتحمّل... كي يكمل، افتحو وثبّتو")
		Ui.place(bar, 0.5, 0, 0, 66, 380, 36)


func start_training() -> void:
	_start_round(false)


func start_camera() -> void:
	_start_round(true)


## Before training: with or without walls.
func _start_round(ar: bool) -> void:
	var root := _new_screen()
	Ui.place(Ui.label(root, "تدريب بالكاميرا" if ar else "تدريب بلا كاميرا", 24, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 30, 400, 40)
	Ui.place(Ui.label(root, "تحب نزيدو حواجز؟ (حيوط تتخبّى موراهم)", 15, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 80, 500, 26)
	Ui.place(Ui.button(root, "بلا حواجز", Ui.PANEL, Ui.TEXT, 18, _begin_round.bind(ar, false), 14), 0.5, 0.5, 130, 10, 230, 90)
	Ui.place(Ui.button(root, "زيد حواجز", Ui.ACCENT, Ui.ON_ACCENT, 18, _begin_round.bind(ar, true), 14), 0.5, 0.5, -130, 10, 230, 90)
	Ui.place(Ui.button(root, "رجوع", Ui.LINE, Ui.TEXT, 14, show_home), 0.5, 1, 0, -24, 140, 42)


func _begin_round(ar: bool, obstacles: bool) -> void:
	if _menu != null:
		_menu.queue_free()
		_menu = null
	_on_home = false
	var t := TrainingScene.new()
	t.ar = ar
	t.with_obstacles = obstacles
	t.quit.connect(func():
		_end_round_node()
		show_home())
	_round = t
	add_child(t)


func _end_round_node() -> void:
	if _round != null:
		_round.queue_free()
		_round = null


# ---------------- room ----------------

func show_room_menu(message: String) -> void:
	var root := _new_screen()
	Net.leave()
	Ui.place(Ui.button(root, "رجوع", Ui.PANEL, Ui.TEXT, 14, show_home), 1, 0, -28, 18, 80, 44)
	Ui.place(Ui.label(root, "الروم", 22, Ui.TEXT), 1, 0, -122, 18, 300, 44)
	# without an account: training only (no rooms, Wi-Fi or mobile data)
	if Online.accounts_on() and not Online.signed_in_now():
		_need_account(root, "الروم (ويفي ولا بيانات) تحتاج حساب. بلا حساب تقدر تلعب التدريب برك")
		return

	# your name
	var name_edit := LineEdit.new()
	name_edit.text = Settings.player_name
	name_edit.max_length = 16
	name_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_edit.add_theme_font_size_override("font_size", 15)
	name_edit.add_theme_stylebox_override("normal", Ui.style(Ui.PANEL, 10))
	name_edit.add_theme_stylebox_override("focus", Ui.style(Ui.PANEL, 10, 2, Ui.ACCENT))
	name_edit.text_changed.connect(func(t):
		if t.strip_edges() != "":
			Settings.player_name = t.strip_edges()
			Settings.save())
	root.add_child(name_edit)
	Ui.place(name_edit, 0, 0, 28, 18, 220, 44)
	Ui.place(Ui.label(root, "اسمك:", 14, Ui.MUTED), 0, 0, 256, 18, 60, 44)
	name_edit.text_submitted.connect(func(_t): Online.change_name(Settings.player_name))
	name_edit.focus_exited.connect(func(): Online.change_name(Settings.player_name))

	# same Wi-Fi, or mobile data through the server
	var data := Settings.room_online
	var how := Ui.segmented(root, ["ويفي", "بيانات الجوال"],
			func(): return 1 if Settings.room_online else 0,
			func(i):
				Settings.room_online = i == 1
				Settings.save()
				show_room_menu(""),
			Callable(), 14)
	Ui.place(how, 0.5, 0, 0, 98, 300, 38)

	# make a room
	var make := Ui.box(root, Ui.PANEL, 16)
	Ui.place(make, 1, 1, -28, -24, 384, 210)
	Ui.place(Ui.label(make, "اصنع روم", 24, Ui.TEXT), 1, 0, -20, 18, 340, 36)
	Ui.place(Ui.label(make, "صحابك يدخلو بالكود اللي يبانلك", 14, Ui.MUTED), 1, 0, -20, 56, 340, 22)
	Ui.place(Ui.label(make, "بالإنترنت تاع التيليفون، بلا ويفي" if data else "لازم تكونو كامل في نفس الويفي", 13, Ui.MUTED), 1, 0, -20, 80, 340, 22)
	Ui.place(Ui.button(make, "اصنع", Ui.ACCENT, Ui.ON_ACCENT, 16, func():
		var err := Net.host_online() if data else Net.host_room()
		if err != "":
			show_room_menu(err)
		else:
			show_lobby()), 1, 1, -20, -20, 130, 44)

	# join a room
	var join := Ui.box(root, Ui.PANEL, 16)
	Ui.place(join, 0, 1, 28, -24, 384, 210)
	Ui.place(Ui.label(join, "ادخل لروم", 24, Ui.TEXT), 1, 0, -20, 18, 340, 36)
	var code := LineEdit.new()
	code.placeholder_text = "الكود"
	code.max_length = 6 if data else 3
	code.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	code.alignment = HORIZONTAL_ALIGNMENT_CENTER
	code.add_theme_font_size_override("font_size", 18)
	code.add_theme_stylebox_override("normal", Ui.style(Ui.LINE, 10))
	code.add_theme_stylebox_override("focus", Ui.style(Ui.LINE, 10, 2, Ui.ACCENT))
	join.add_child(code)
	Ui.place(code, 1, 0, -20, 60, 150, 44)
	var do_join := func(ip: String):
		var err := Net.join_online(ip) if data else Net.join(ip)
		if err != "":
			show_room_menu(err)
		else:
			_wait_screen()
	Ui.place(Ui.button(join, "ادخل", Ui.ACCENT, Ui.ON_ACCENT, 16, func():
		var c: String = code.text.strip_edges()
		do_join.call(c if data else Net.code_to_ip(c))),
			1, 0, -180, 60, 100, 44)
	if Engine.has_singleton(AR_PLUGIN):
		Ui.place(Ui.button(join, "سكاني QR", Ui.LINE, Ui.TEXT, 13, func():
			Engine.get_singleton(AR_PLUGIN).scanQr()), 0, 0, 14, 60, 84, 44)
	if data:
		Ui.place(Ui.label(join, "الكود فيه 6 أرقام. ولا صاحبك يعرضك من الروم تاعو", 12, Ui.MUTED), 1, 0, -20, 116, 344, 20)
		Ui.place(Ui.label(join, Online.status_text(), 12, Ui.GREEN if Online.is_online() else Ui.ACCENT), 1, 0, -20, 142, 344, 20)
	else:
		Ui.place(Ui.label(join, "ولا اختار روم:", 13, Ui.MUTED), 1, 0, -20, 112, 340, 20)
		_rooms_box = VBoxContainer.new()
		_rooms_box.add_theme_constant_override("separation", 6)
		join.add_child(_rooms_box)
		Ui.place(_rooms_box, 0.5, 0, 0, 136, 344, 64)
		Net.start_looking()
		_refresh_rooms(do_join)

	if message != "":
		Ui.place(Ui.label(root, message, 14, Ui.RED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 70, 600, 24)


## The rooms seen on the Wi-Fi, refreshed every second while this screen is open.
func _refresh_rooms(do_join: Callable) -> void:
	var box := _rooms_box
	if box == null or not is_instance_valid(box):
		return
	for c in box.get_children():
		c.queue_free()
	var n := 0
	for ip in Net.found:
		if n >= 2:
			break
		var r: Dictionary = Net.found[ip]
		var b := Ui.button(box, "روم %s (%d)" % [r.name, r.count], Ui.LINE, Ui.TEXT, 14, do_join.bind(ip))
		b.custom_minimum_size = Vector2(0, 36)
		n += 1
	if n == 0:
		Ui.label(box, "ما كاين حتى روم قريبة… ولا اكتب الكود", 12, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	var box_id := box.get_instance_id()
	get_tree().create_timer(1.0).timeout.connect(func():
		if is_instance_valid(_rooms_box) and _rooms_box.get_instance_id() == box_id:
			_refresh_rooms(do_join))


func _wait_screen() -> void:
	var root := _new_screen()
	Ui.place(Ui.label(root, "راني ندخل للروم…", 22, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0.5, 0, -10, 500, 40)
	Ui.place(Ui.button(root, "رجوع", Ui.PANEL, Ui.TEXT, 14, show_room_menu.bind("")), 0.5, 0.5, 0, 50, 120, 44)
	_on_lobby = true   # when the room answers, show it


func show_lobby() -> void:
	var root := _new_screen()
	_on_lobby = true
	var host := Net.is_host()
	Ui.place(Ui.button(root, "خرج", Ui.PANEL, Ui.TEXT, 14, show_room_menu.bind("")), 1, 0, -28, 18, 80, 44)
	var title := "راك في الروم"
	if host and Net.online:
		title = "كود الروم: %s" % Net.room_code()
	elif host:
		title = "كود الروم: %s" % Net.room_code() if Net.local_ip() != "" else "ما راكش في الويفي!"
	Ui.place(Ui.label(root, title, 22, Ui.TEXT), 1, 0, -122, 18, 320, 44)
	Ui.place(Ui.label(root, Net.mode_name(), 18, Ui.ACCENT, HORIZONTAL_ALIGNMENT_LEFT), 0, 0, 28, 18, 360, 44)

	# the two teams; the room maker taps a player to move them
	for team in 2:
		var col := Ui.box(root, Ui.PANEL, 14)
		Ui.place(col, 1 - team, 0, -28 if team == 0 else 28, 76, 250, 220)
		Ui.place(Ui.label(col, "الفريق %s" % ["أ", "ب"][team], 16, Ui.MUTED), 1, 0, -16, 10, 200, 26)
		var list := VBoxContainer.new()
		list.add_theme_constant_override("separation", 6)
		col.add_child(list)
		Ui.place(list, 0.5, 0, 0, 44, 220, 170)
		for id in Net.players:
			var p: Dictionary = Net.players[id]
			if int(p.team) != team:
				continue
			var label := str(p.name) + (" (انت)" if id == Net.my_id() else "")
			var b := Ui.button(list, label, Ui.LINE, Ui.TEXT, 14, Net.switch_team.bind(id) if host else Callable())
			b.custom_minimum_size = Vector2(0, 34)
	Ui.place(Ui.label(root, "صاحب الروم يضغط على لاعب باش يبدّلو فريق" if host else "", 12, Ui.MUTED,
			HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 80, 260, 20)

	# obstacles, chosen before the game
	var mid := Ui.box(root, Ui.PANEL, 14)
	Ui.place(mid, 0.5, 0, 0, 110, 260, 110)
	Ui.place(Ui.label(mid, "زيد حواجز", 16, Ui.TEXT), 1, 0, -16, 12, 150, 28)
	Ui.place(Ui.label(mid, "للبلايص المحلولة", 12, Ui.MUTED), 1, 0, -16, 40, 150, 20)
	if host:
		_switch(mid, 14, func(): return Net.obstacles, func(v): Net.set_obstacles(v))
	else:
		Ui.place(Ui.label(mid, "إيه" if Net.obstacles else "لا", 15, Ui.ACCENT, HORIZONTAL_ALIGNMENT_LEFT), 0, 0, 16, 14, 60, 28)
	Ui.place(Ui.label(mid, "الأكبر: 4 في الفريق", 12, Ui.MUTED), 1, 0, -16, 72, 200, 20)
	var link := room_link()
	var has_invite := Net.online and Online.room_code != ""
	if has_invite:
		Ui.place(Ui.button(root, "اعرض صحابك", Ui.LINE, Ui.TEXT, 14, _invite_panel), 0.5, 0, 67, 230, 126, 42)
	if host and link != "":
		Ui.place(Ui.button(root, "QR تاع الروم", Ui.LINE, Ui.TEXT, 14, _show_qr.bind(link)),
				0.5, 0, -67 if has_invite else 0, 230, 126 if has_invite else 260, 42)

	var why := Net.can_start()
	if host:
		var start := Ui.button(root, "ابدا الجولة", Ui.ACCENT, Ui.ON_ACCENT, 17, Net.start_match)
		start.disabled = why != ""
		Ui.place(start, 0.5, 1, 0, -60, 260, 48)
	Ui.place(Ui.label(root, why if why != "" else ("" if host else "نستناو صاحب الروم يبدا"), 13, Ui.MUTED,
			HORIZONTAL_ALIGNMENT_CENTER), 0.5, 1, 0, -20, 500, 24)


# ---------------- joining with a QR code ----------------

const AR_PLUGIN := "ArShooterAR"


## What the room maker's QR code says: how to get in.
func room_link() -> String:
	if not Net.is_host():
		return ""
	if Net.online:
		return "arshooter://join?mode=online&code=%s" % Online.room_code if Online.room_code != "" else ""
	var ip := Net.local_ip()
	return "arshooter://join?mode=lan&ip=%s" % ip if ip != "" else ""


func _show_qr(link: String) -> void:
	var img := Qr.image(link, 6)
	if img == null:
		return
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.7)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu.add_child(Ui.fill(dim))
	var card := Ui.box(dim, Ui.PANEL, 16)
	Ui.place(card, 0.5, 0.5, 0, 0, 300, 360)
	var tex := TextureRect.new()
	tex.texture = ImageTexture.create_from_image(img)
	tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	card.add_child(tex)
	Ui.place(tex, 0.5, 0, 0, 16, 240, 240)
	Ui.place(Ui.label(card, "صحابك يضغطو \"سكاني QR\" ويسكانيو هذا", 13, Ui.MUTED,
			HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 262, 280, 22)
	Ui.place(Ui.button(card, "سكّر", Ui.LINE, Ui.TEXT, 14, dim.queue_free), 0.5, 1, 0, -14, 120, 40)


## A QR code was read: get into that room.
func _on_qr_scanned(text: String) -> void:
	if Online.accounts_on() and not Online.signed_in_now():
		return
	var how := parse_room_link(text)
	if how.is_empty():
		_toast("هذا ماشي QR تاع روم AR Shooter")
		return
	var err := ""
	if how.mode == "online":
		Settings.room_online = true
		err = Net.join_online(how.code)
	else:
		Settings.room_online = false
		err = Net.join(how.ip)
	Settings.save()
	if err != "":
		show_room_menu(err)
	else:
		_wait_screen()


## {"mode": "lan", "ip": ...} or {"mode": "online", "code": ...}, or {} if it is not a room link.
static func parse_room_link(text: String) -> Dictionary:
	text = text.strip_edges()
	var head := "arshooter://join?"
	if not text.begins_with(head):
		return {}
	var q := {}
	for part in text.substr(head.length()).split("&"):
		var kv := part.split("=", true, 1)
		if kv.size() == 2:
			q[kv[0]] = kv[1].uri_decode()
	if q.get("mode") == "online" and str(q.get("code", "")).length() == 6 and str(q.code).is_valid_int():
		return {"mode": "online", "code": str(q.code)}
	if q.get("mode") == "lan" and str(q.get("ip", "")).is_valid_ip_address() and ":" not in str(q.ip):
		return {"mode": "lan", "ip": str(q.ip)}
	return {}


func _start_match(info: Dictionary) -> void:
	if _menu != null:
		_menu.queue_free()
		_menu = null
	_on_home = false
	_on_lobby = false
	_end_round_node()
	var m := MatchScene.new()
	m.info = info
	m.quit.connect(func():
		_end_round_node()
		if Net.in_room():
			Net.back_to_room()
			show_lobby()
		else:
			show_room_menu(""))
	m.leave_room.connect(func():
		_end_round_node()
		Net.leave()
		show_home())
	_round = m
	add_child(m)


# ---------------- settings ----------------

func show_settings() -> void:
	var root := _new_screen()

	Ui.place(Ui.button(root, "رجوع", Ui.PANEL, Ui.TEXT, 14, show_home), 1, 0, -28, 18, 80, 44)
	Ui.place(Ui.label(root, "الإعدادات", 22, Ui.TEXT), 1, 0, -122, 18, 300, 44)
	Ui.place(Ui.button(root, "التحكم (بلايص الأزرار)", Ui.ACCENT, Ui.ON_ACCENT, 14, show_controls), 0, 0, 28, 18, 210, 44)

	# right panel: performance
	var perf := Ui.box(root, Ui.PANEL, 14)
	Ui.place(perf, 1, 1, -28, -20, 384, 290)
	_heading(perf, "الأداء")

	_row(perf, "الفريمات (FPS)", 44)
	var fps_row := Ui.segmented(perf, Settings.FPS_OPTIONS,
			func(): return Settings.FPS_OPTIONS.find(Settings.fps),
			func(i): Settings.fps = Settings.FPS_OPTIONS[i]; Settings.apply(),
			func(i): return Settings.supports(Settings.FPS_OPTIONS[i]), 15)
	Ui.place(fps_row, 1, 0, -16, 76, 352, 36)
	_note(perf, "كل ما تطلع، يسخن التيليفون أكثر" if Settings.supports(90)
			else "الشاشة تاعك ما تدعمش 90، أكبر حاجة 60", 116)

	_row(perf, "جودة الكاميرا", 150)
	var cam_row := Ui.segmented(perf, ["منخفضة", "متوسطة", "عالية"],
			func(): return Settings.camera_quality,
			func(i): Settings.camera_quality = i; Settings.save(),
			Callable(), 12)
	Ui.place(cam_row, 0, 0, 16, 148, 196, 32)

	_row(perf, "توفير البطارية", 200)
	_note(perf, "ينقص دقة الصورة باش يسخن أقل", 226)
	_switch(perf, 204, func(): return Settings.battery_saver,
			func(v): Settings.battery_saver = v; Settings.apply())

	# left panel: controls and sound
	var ctl := Ui.box(root, Ui.PANEL, 14)
	Ui.place(ctl, 0, 1, 28, -20, 384, 290)
	_heading(ctl, "التحكم والصوت")

	_row(ctl, "حساسية الإيم", 48)
	var sens_value := _value(ctl, Settings.sensitivity, 48)
	var sens := _slider(ctl, 1, 100, Settings.sensitivity, func(v):
		Settings.sensitivity = int(v)
		sens_value.text = str(int(v)))
	Ui.place(sens, 0.5, 0, 0, 80, 352, 28)

	_row(ctl, "الصوت", 124)
	var vol_value := _value(ctl, Settings.volume, 124)
	var vol := _slider(ctl, 0, 100, Settings.volume, func(v):
		Settings.volume = int(v)
		vol_value.text = str(int(v))
		Settings.apply())
	Ui.place(vol, 0.5, 0, 0, 156, 352, 28)

	_row(ctl, "الفيبرور", 204)
	_switch(ctl, 204, func(): return Settings.vibration,
			func(v): Settings.vibration = v; Settings.save())


func _heading(panel: Control, text: String) -> void:
	Ui.place(Ui.label(panel, text, 13, Ui.MUTED), 1, 0, -16, 14, 300, 22)


func _row(panel: Control, text: String, y: float) -> void:
	Ui.place(Ui.label(panel, text, 16, Ui.TEXT), 1, 0, -16, y, 200, 28)


func _note(panel: Control, text: String, y: float) -> void:
	Ui.place(Ui.label(panel, text, 12, Ui.MUTED), 1, 0, -16, y, 352, 20)


func _value(panel: Control, v: int, y: float) -> Label:
	var l := Ui.label(panel, str(v), 15, Ui.TEXT, HORIZONTAL_ALIGNMENT_LEFT)
	Ui.place(l, 0, 0, 16, y, 60, 28)
	return l


func _slider(panel: Control, lo: float, hi: float, v: float, on_change: Callable) -> HSlider:
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 1
	s.value = v
	s.focus_mode = Control.FOCUS_NONE
	var track := Ui.style(Ui.LINE, 4)
	track.content_margin_top = 4
	track.content_margin_bottom = 4
	s.add_theme_stylebox_override("slider", track)
	var filled := Ui.style(Ui.ACCENT, 4)
	s.add_theme_stylebox_override("grabber_area", filled)
	s.add_theme_stylebox_override("grabber_area_highlight", filled)
	var knob := _circle_texture(22, Ui.TEXT)
	s.add_theme_icon_override("grabber", knob)
	s.add_theme_icon_override("grabber_highlight", knob)
	s.value_changed.connect(on_change)
	s.drag_ended.connect(func(_c): Settings.save())
	panel.add_child(s)
	return s


func _circle_texture(d: int, color: Color) -> Texture2D:
	var img := Image.create(d, d, false, Image.FORMAT_RGBA8)
	var r := d / 2.0
	for y in d:
		for x in d:
			var dist := Vector2(x + 0.5 - r, y + 0.5 - r).length()
			img.set_pixel(x, y, Color(color, clampf(r - dist, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


## An on/off switch: orange with the knob on the left when on.
func _switch(panel: Control, y: float, get_value: Callable, set_value: Callable) -> void:
	var b := Ui.button(panel, "", Ui.LINE, Ui.TEXT, 12, Callable(), 15)
	Ui.place(b, 0, 0, 16, y, 56, 30)
	var knob := Ui.box(b, Ui.MUTED, Ui.ROUND)
	var draw := func():
		var on: bool = get_value.call()
		Ui.paint(b, Ui.ACCENT if on else Ui.LINE, 15)
		knob.add_theme_stylebox_override("panel", Ui.style(Ui.ON_ACCENT if on else Ui.MUTED, Ui.ROUND))
		Ui.place(knob, 0.0 if on else 1.0, 0.5, 4.0 if on else -4.0, 0, 22, 22)
	b.pressed.connect(func():
		Sfx.play(Sfx.click, 0.5)
		set_value.call(not get_value.call())
		draw.call())
	draw.call()


# ---------------- controls: move the game buttons ----------------

var _ctl_items := {}      # id -> Panel
var _ctl_selected := ""
var _ctl_layout := {}     # being edited; saved with the save button
var _ctl_info: Label
var _ctl_grab := Vector2.ZERO   # where on the button the finger took it


## Drag each button where you like it; tap one to choose it, then make it bigger or smaller.
func show_controls() -> void:
	var root := _new_screen()
	_ctl_items.clear()
	_ctl_selected = ""
	_ctl_layout = {}
	for id in Settings.BUTTONS:
		_ctl_layout[id] = Settings.button_place(id).duplicate()
	var opacity := [Settings.button_opacity]
	var hold := [Settings.aim_hold]

	# a faint picture of the game behind, so you see where the middle is
	Ui.place(Ui.box(root, Color(1, 1, 1, 0.5), Ui.ROUND), 0.5, 0.5, 0, 0, 6, 6)

	for id in Settings.BUTTONS:
		var round: bool = Settings.BUTTONS[id][0] == Settings.BUTTONS[id][1]
		var p := Ui.box(root, Color(0.2, 0.24, 0.28, 0.9), Ui.ROUND if round else 10, 2, Color(1, 1, 1, 0.7))
		p.mouse_filter = Control.MOUSE_FILTER_STOP
		Ui.fill(Ui.label(p, Settings.BUTTONS[id][2], 12, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
		_ctl_items[id] = p
		p.gui_input.connect(_ctl_input.bind(id))

	# the tools, at the top
	var bar := Ui.box(root, Ui.PANEL, 12)
	Ui.place(bar, 0.5, 0, 0, 8, 800, 96)
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_ctl_info = Ui.label(bar, "", 13, Ui.MUTED)
	Ui.place(_ctl_info, 1, 0, -14, 6, 300, 22)
	Ui.place(Ui.button(bar, "أكبر +", Ui.LINE, Ui.TEXT, 14, func(): _ctl_resize(0.1)), 1, 0, -14, 34, 80, 40)
	Ui.place(Ui.button(bar, "أصغر −", Ui.LINE, Ui.TEXT, 14, func(): _ctl_resize(-0.1)), 1, 0, -100, 34, 80, 40)

	Ui.place(Ui.label(bar, "الشفافية", 12, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 40, 4, 130, 20)
	var op_label := Ui.label(bar, "", 14, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
	Ui.place(op_label, 0.5, 0, 40, 34, 50, 40)
	var show_op := func():
		op_label.text = "%d" % opacity[0]
		for id in _ctl_items:
			_ctl_items[id].modulate.a = opacity[0] / 100.0
	Ui.place(Ui.button(bar, "+", Ui.LINE, Ui.TEXT, 16, func():
		opacity[0] = mini(100, opacity[0] + 10)
		show_op.call()), 0.5, 0, 90, 34, 40, 40)
	Ui.place(Ui.button(bar, "−", Ui.LINE, Ui.TEXT, 16, func():
		opacity[0] = maxi(30, opacity[0] - 10)
		show_op.call()), 0.5, 0, -10, 34, 40, 40)

	Ui.place(Ui.label(bar, "الإيم", 12, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, -112, 4, 150, 20)
	var aim_row := Ui.segmented(bar, ["شد", "ضغطة"],
			func(): return 0 if hold[0] else 1,
			func(i): hold[0] = i == 0,
			Callable(), 13)
	Ui.place(aim_row, 0.5, 0, -112, 34, 150, 40)

	Ui.place(Ui.button(bar, "حفظ", Ui.ACCENT, Ui.ON_ACCENT, 15, func():
		Settings.layout = _ctl_layout.duplicate(true)
		Settings.button_opacity = opacity[0]
		Settings.aim_hold = hold[0]
		Settings.save()
		show_settings()), 0, 0, 14, 8, 90, 38)
	Ui.place(Ui.button(bar, "رجوع", Ui.LINE, Ui.TEXT, 13, show_settings), 0, 0, 14, 52, 90, 36)
	Ui.place(Ui.button(bar, "كيما كانو", Ui.LINE, Ui.TEXT, 13, func():
		for id in Settings.BUTTONS:
			_ctl_layout[id] = Settings.DEFAULT_LAYOUT[id].duplicate()
		opacity[0] = 100
		show_op.call()
		_ctl_draw()), 0, 0, 112, 52, 92, 36)

	show_op.call()
	_ctl_draw()


func _ctl_draw() -> void:
	for id in _ctl_items:
		var p: Panel = _ctl_items[id]
		var saved = Settings.layout
		Settings.layout = _ctl_layout
		Settings.lay(p, id)
		Settings.layout = saved
		p.add_theme_stylebox_override("panel", Ui.style(Color(0.2, 0.24, 0.28, 0.9),
				Ui.ROUND if Settings.BUTTONS[id][0] == Settings.BUTTONS[id][1] else 10,
				3 if id == _ctl_selected else 2, Ui.ACCENT if id == _ctl_selected else Color(1, 1, 1, 0.7)))
	if _ctl_selected == "":
		_ctl_info.text = "اسحب الأزرار بصبعك · اضغط على زر باش تكبّرو ولا تصغّرو"
	else:
		_ctl_info.text = "%s · الحجم \u2066%d%%\u2069" % [Settings.BUTTONS[_ctl_selected][2], roundi(_ctl_layout[_ctl_selected][2] * 100)]


## The button follows the spot under the finger (not how far it moved), so it
## always goes the same way as the finger.
func _ctl_input(event: InputEvent, id: String) -> void:
	var p: Panel = _ctl_items[id]
	var pressed: bool = (event is InputEventMouseButton or event is InputEventScreenTouch) and event.pressed
	var moved: bool = (event is InputEventMouseMotion and event.button_mask != 0) or event is InputEventScreenDrag
	if not pressed and not moved:
		return
	var on_screen: Vector2 = p.get_global_transform_with_canvas() * event.position   # finger, in screen points
	var center: Vector2 = p.get_global_transform_with_canvas() * (p.size / 2.0)
	if pressed:
		_ctl_selected = id
		_ctl_grab = on_screen - center
		_ctl_draw()
		return
	var vs := get_viewport().get_visible_rect().size
	var c := on_screen - _ctl_grab
	var v: Array = _ctl_layout[id]
	v[0] = clampf(c.x / vs.x, 0.03, 0.97)
	v[1] = clampf(c.y / vs.y, 0.05, 0.95)
	_ctl_selected = id
	_ctl_draw()


func _ctl_resize(step: float) -> void:
	if _ctl_selected == "":
		_ctl_info.text = "اختار زر قبل (اضغط عليه)"
		return
	var v: Array = _ctl_layout[_ctl_selected]
	v[2] = clampf(snappedf(v[2] + step, 0.1), 0.6, 1.8)
	_ctl_draw()


# ---------------- account ----------------

## The first page: sign in with Google (to play online), or play without an account.
func show_sign_in(message := "") -> void:
	var root := _new_screen()
	_on_sign_in = true
	Ui.place(Ui.label(root, GAME_NAME, 30, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 40, 500, 44)
	var card := Ui.box(root, Ui.PANEL, 16)
	Ui.place(card, 0.5, 0.5, 0, 20, 520, 250)
	Ui.place(Ui.label(card, "ادخل بحساب Google باش تلعب بالإنترنت:", 16, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER),
			0.5, 0, 0, 20, 480, 26)
	Ui.place(Ui.label(card, "الصحاب، الدعوات، والإحصائيات تاعك يتحفظو حتى إذا بدّلت التيليفون", 13, Ui.MUTED,
			HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 50, 480, 22)
	Ui.place(Ui.button(card, "ادخل بحساب Google", Ui.ACCENT, Ui.ON_ACCENT, 17, func():
		show_sign_in("راه يحل حساب Google…")
		Online.sign_in_with_google()), 0.5, 0, 0, 92, 300, 50)
	Ui.place(Ui.button(card, "العب بلا حساب", Ui.LINE, Ui.TEXT, 14, func():
		Settings.account = "none"
		Settings.save()
		show_home()), 0.5, 0, 0, 158, 300, 42)
	Ui.place(Ui.label(card, "بلا حساب: التدريب برك", 12, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER),
			0.5, 0, 0, 208, 480, 20)
	if message != "":
		Ui.place(Ui.label(root, message, 14, Ui.ACCENT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 1, 0, -24, 640, 24)


## A small card: you need an account for this, with the button.
func _need_account(parent: Control, text: String) -> void:
	Ui.place(Ui.label(parent, text, 15, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0.5, 0, -40, 520, 26)
	Ui.place(Ui.button(parent, "ادخل بحساب Google", Ui.ACCENT, Ui.ON_ACCENT, 16, func(): show_sign_in("")),
			0.5, 0.5, 0, 14, 280, 48)


# ---------------- profile and friends ----------------

## Your ID (to give to friends), your name, your numbers, and your friends.
func show_profile() -> void:
	var root := _new_screen()
	_on_profile = true
	Ui.place(Ui.button(root, "رجوع", Ui.PANEL, Ui.TEXT, 14, show_home), 1, 0, -28, 18, 80, 44)
	Ui.place(Ui.label(root, "البروفايل والصحاب", 22, Ui.TEXT), 1, 0, -122, 18, 320, 44)
	if Online.accounts_on() and not Online.signed_in_now():
		_need_account(root, "باش تزيد صحاب وتحفظ الإحصائيات، ادخل بحساب Google")
		return
	if not Online.available() or not Online.is_online():
		Ui.place(Ui.label(root, Online.status_text(), 16, Ui.ACCENT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0.5, 0, 0, 600, 30)
		if Online.my_id != "":
			Ui.place(Ui.label(root, "الـ ID تاعك: %s" % Online.my_id, 15, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0.5, 0, 40, 600, 26)
		return

	# right: you
	var me := Ui.box(root, Ui.PANEL, 14)
	Ui.place(me, 1, 1, -28, -20, 300, 290)
	_heading(me, "انت")
	Ui.place(Ui.label(me, "الـ ID تاعك", 13, Ui.MUTED), 1, 0, -16, 40, 200, 22)
	Ui.place(Ui.label(me, Online.my_id, 30, Ui.ACCENT, HORIZONTAL_ALIGNMENT_LEFT), 0, 0, 90, 34, 180, 40)
	Ui.place(Ui.button(me, "انسخ", Ui.LINE, Ui.TEXT, 13, func():
		DisplayServer.clipboard_set(Online.my_id)
		_toast("تنسخ الـ ID، ابعثو لصاحبك")), 0, 0, 14, 38, 70, 34)
	var name_edit := LineEdit.new()
	name_edit.text = Settings.player_name
	name_edit.max_length = 16
	name_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_edit.add_theme_font_size_override("font_size", 15)
	name_edit.add_theme_stylebox_override("normal", Ui.style(Ui.LINE, 10))
	name_edit.add_theme_stylebox_override("focus", Ui.style(Ui.LINE, 10, 2, Ui.ACCENT))
	var save_name := func():
		var t := name_edit.text.strip_edges()
		if t != "" and t != Settings.player_name:
			Settings.player_name = t
			Settings.save()
			Online.change_name(t)
	name_edit.text_submitted.connect(func(_t): save_name.call())
	name_edit.focus_exited.connect(save_name)
	me.add_child(name_edit)
	Ui.place(name_edit, 0, 0, 14, 88, 190, 40)
	Ui.place(Ui.label(me, "الإسم", 14, Ui.MUTED), 1, 0, -16, 88, 70, 40)
	var st: Dictionary = Online.stats
	var lines := [["الماتشات", st.get("matches", 0)], ["ربحت", st.get("wins", 0)], ["قتلت", st.get("kills", 0)]]
	for i in lines.size():
		var cell := Ui.box(me, Ui.LINE, 10)
		Ui.place(cell, 1, 0, -14 - i * 92, 146, 86, 70)
		Ui.place(Ui.label(cell, str(int(lines[i][1])), 24, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 6, 86, 34)
		Ui.place(Ui.label(cell, lines[i][0], 12, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 40, 86, 22)
	Ui.place(Ui.label(me, "يتحسبو في الروم", 11, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 220, 260, 20)
	if Online.signed_in_now():
		Ui.place(Ui.button(me, "خرج من الحساب", Ui.LINE, Ui.TEXT, 13, func():
			_confirm("تخرج من حساب Google؟ الصحاب والإحصائيات يبقاو محفوظين", func():
				Online.sign_out()
				show_sign_in(""))), 0.5, 0, 0, 246, 170, 34)

	# left: friends
	var fr := Ui.box(root, Ui.PANEL, 14)
	Ui.place(fr, 0, 1, 28, -20, 470, 290)
	_heading(fr, "الصحاب (%d)" % Online.friends.size())
	var add := LineEdit.new()
	add.placeholder_text = "ID تاع صاحبك (8 أرقام)"
	add.max_length = 8
	add.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	add.alignment = HORIZONTAL_ALIGNMENT_CENTER
	add.add_theme_font_size_override("font_size", 15)
	add.add_theme_stylebox_override("normal", Ui.style(Ui.LINE, 10))
	add.add_theme_stylebox_override("focus", Ui.style(Ui.LINE, 10, 2, Ui.ACCENT))
	fr.add_child(add)
	Ui.place(add, 1, 0, -16, 40, 250, 40)
	Ui.place(Ui.button(fr, "زيد صاحب", Ui.ACCENT, Ui.ON_ACCENT, 14, func():
		if add.text.strip_edges().length() == 8:
			Online.add_friend(add.text)
		else:
			_toast("الـ ID فيه 8 أرقام")), 1, 0, -276, 40, 120, 40)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	fr.add_child(scroll)
	Ui.place(scroll, 0.5, 0, 0, 92, 440, 186)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	scroll.add_child(list)
	for r in Online.requests:
		var row := _friend_row(list, "%s يحب يولّي صاحبك" % r.name, Ui.ACCENT)
		var rid := str(r.id)
		_row_button(row, "قبول", Ui.ACCENT, Ui.ON_ACCENT, func(): Online.accept(rid))
		_row_button(row, "لا", Ui.LINE, Ui.TEXT, func(): Online.refuse(rid))
	var sorted: Array = Online.friends.duplicate()
	sorted.sort_custom(func(a, b): return a.online and not b.online)
	for f in sorted:
		var where := "في روم" if f.in_room else ("متصل" if f.online else "مش متصل")
		var row := _friend_row(list, "%s  ·  %s" % [f.name, where], Ui.GREEN if f.online else Ui.MUTED)
		var fid := str(f.id)
		var fname := str(f.name)
		if f.online and Net.online and Online.room_code != "":
			_row_button(row, "اعرض", Ui.ACCENT, Ui.ON_ACCENT, func(): Online.invite(fid))
		_row_button(row, "نحّي", Ui.LINE, Ui.TEXT, func(): _confirm("تنحّي %s من الصحاب؟" % fname, func(): Online.remove_friend(fid)))
	if Online.friends.is_empty() and Online.requests.is_empty():
		Ui.label(list, "مازال ما عندك صحاب. ابعث الـ ID تاعك لصاحبك، ولا اكتب تاعو هنا الفوق", 12, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER)


func _friend_row(list: Control, text: String, dot_color: Color) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 38)
	row.add_theme_constant_override("separation", 6)
	list.add_child(row)
	var dot := Ui.box(row, dot_color, Ui.ROUND)
	dot.custom_minimum_size = Vector2(10, 10)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l := Ui.label(row, text, 14, Ui.TEXT)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.clip_text = true
	return row


## Buttons go on the left side of a row (the name is on the right).
func _row_button(row: HBoxContainer, text: String, bg: Color, fg: Color, action: Callable) -> void:
	var b := Ui.button(row, text, bg, fg, 13, action)
	b.custom_minimum_size = Vector2(70, 34)
	row.move_child(b, 0)


func _confirm(question: String, yes: Callable) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	layer.add_child(Ui.fill(dim))
	var card := Ui.box(dim, Ui.PANEL, 16)
	Ui.place(card, 0.5, 0.5, 0, 0, 420, 160)
	Ui.place(Ui.label(card, question, 17, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 24, 380, 50)
	Ui.place(Ui.button(card, "إيه", Ui.ACCENT, Ui.ON_ACCENT, 15, func():
		layer.queue_free()
		yes.call()), 0.5, 1, 80, -20, 140, 44)
	Ui.place(Ui.button(card, "لا", Ui.LINE, Ui.TEXT, 15, func(): layer.queue_free()), 0.5, 1, -80, -20, 140, 44)


## A short message at the bottom for 2.5 seconds.
func _toast(text: String) -> void:
	if text == "":
		return
	var layer := CanvasLayer.new()
	layer.layer = 30
	add_child(layer)
	var b := Ui.box(layer, Color(0.09, 0.11, 0.13, 0.95), 12, 1, Ui.LINE)
	Ui.place(b, 0.5, 1, 0, -70, 520, 44)
	Ui.fill(Ui.label(b, text, 14, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER))
	get_tree().create_timer(2.5).timeout.connect(layer.queue_free)


## In the lobby: the friends who are on, with a button to invite each.
func _invite_panel() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	layer.add_child(Ui.fill(dim))
	var card := Ui.box(dim, Ui.PANEL, 16)
	Ui.place(card, 0.5, 0.5, 0, 0, 460, 300)
	Ui.place(Ui.label(card, "اعرض صحابك للروم", 18, Ui.TEXT), 1, 0, -20, 14, 300, 30)
	Ui.place(Ui.button(card, "سكّر", Ui.LINE, Ui.TEXT, 13, func(): layer.queue_free()), 0, 0, 14, 12, 80, 34)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 6)
	card.add_child(list)
	Ui.place(list, 0.5, 0, 0, 60, 420, 230)
	var n := 0
	for f in Online.friends:
		if not f.online:
			continue
		var row := _friend_row(list, str(f.name), Ui.GREEN)
		var fid := str(f.id)
		_row_button(row, "اعرض", Ui.ACCENT, Ui.ON_ACCENT, func(): Online.invite(fid))
		n += 1
	if n == 0:
		Ui.label(list, "حتى صاحب ما راهو متصل ضرك", 14, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER)


## A friend invites you to their room (shown anywhere but in a game).
func _on_invite(from_id: String, from_name: String, code: String) -> void:
	if _round != null:
		return
	_confirm("%s يعرضك للروم تاعو. تدخل؟" % from_name, func():
		var err := Net.join_online(code)
		if err != "":
			show_room_menu(err)
		else:
			Settings.room_online = true
			_wait_screen())
