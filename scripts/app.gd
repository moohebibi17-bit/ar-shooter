# Starts the app and draws the menus. Everything is built from code.
extends Node

const GAME_NAME := "AR Shooter"
const TrainingScene := preload("res://scripts/training.gd")
const BACKGROUND := preload("res://ui/bg.jpg")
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
	# the screens are laid out by hand: an Arabic phone must not mirror them
	get_tree().root.set_layout_direction(Window.LAYOUT_DIRECTION_LTR)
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
				_toast("تعذّر تشغيل الماسح. يلزم اتصال بالإنترنت في المرة الأولى (Google Play Services)"))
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
			_toast("مرحبًا %s!" % Settings.player_name)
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
	# the battlefield picture, covering the screen, a bit darker so the cards read well
	var bg := TextureRect.new()
	bg.texture = BACKGROUND
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(Ui.fill(bg))
	var shade := ColorRect.new()
	shade.color = Color(Ui.BG, 0.38)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(Ui.fill(shade))
	return root


# ---------------- home ----------------

func show_home() -> void:
	if Online.accounts_on() and Settings.account == "":
		show_sign_in("")
		return
	var root := _new_screen()
	_on_home = true

	# header: you on the right, profile and settings on the left
	var av := Ui.box(root, Ui.PANEL_2, Ui.ROUND, 2, Ui.ACCENT)
	Ui.place(av, 1, 0, -20, 12, 40, 40)
	Ui.fill(Ui.title(av, Settings.player_name.left(1).to_upper(), 18, Ui.ACCENT, HORIZONTAL_ALIGNMENT_CENTER))
	Ui.place(Ui.title(root, "مرحبًا %s!" % Settings.player_name, 17, Ui.TEXT), 1, 0, -70, 8, 260, 26)
	if Online.available():
		var on := Online.is_online()
		Ui.place(Ui.box(root, Ui.GREEN if on else Ui.MUTED, Ui.ROUND), 1, 0, -70, 40, 8, 8)
		Ui.place(Ui.label(root, "متصل" if on else Online.status_text(), 12, Ui.GREEN if on else Ui.MUTED), 1, 0, -84, 32, 240, 22)
	var set_b := Ui.button(root, "الإعدادات", Ui.PANEL, Ui.TEXT, 14, show_settings, 8)
	Ui.paint(set_b, Ui.PANEL, 8, 1, Ui.LINE)
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		(set_b.get_theme_stylebox(st) as StyleBoxFlat).content_margin_left = 30
	Ui.place(set_b, 0, 0, 20, 12, 124, 42)
	var gear := Control.new()
	gear.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gear.draw.connect(func():
		var c := gear.size / 2.0
		for i in 8:
			var a := i * TAU / 8.0
			gear.draw_line(c + Vector2.from_angle(a) * 5.0, c + Vector2.from_angle(a) * 9.0, Ui.TEXT, 3.5)
		gear.draw_circle(c, 6.5, Ui.TEXT)
		gear.draw_circle(c, 2.8, Ui.PANEL))
	set_b.add_child(gear)
	Ui.place(gear, 0, 0.5, 12, 0, 20, 20)
	var prof := Ui.button(root, "الملف الشخصي والأصدقاء", Ui.PANEL, Ui.TEXT, 14, show_profile, 8)
	Ui.paint(prof, Ui.PANEL, 8, 1, Ui.LINE)
	Ui.place(prof, 0, 0, 154, 12, 168, 42)
	if Online.available() and Online.requests.size() > 0:
		var badge := Ui.box(root, Ui.RED, 6)
		Ui.place(badge, 0, 0, 256, 2, 118, 20)
		Ui.fill(Ui.label(badge, "طلب صداقة جديد!", 11, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))

	# right column: the logo
	var brand := Control.new()
	brand.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(brand)
	Ui.place(brand, 1, 0, -20, 64, 300, 250)
	var shield := Logo.new()
	brand.add_child(shield)
	Ui.place(shield, 0.5, 0, 0, 22, 72, 80)
	var word := Logo.new()
	word.wordmark = true
	word.word_size = 44
	brand.add_child(word)
	Ui.place(word, 0.5, 0, 0, 108, 300, 56)
	var glow := Control.new()
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glow.draw.connect(func():
		var w := glow.size.x
		var y := glow.size.y / 2.0
		for i in 24:   # a thin amber line that fades at both ends
			var a := 1.0 - absf(i - 11.5) / 12.0
			glow.draw_line(Vector2(w * i / 24.0, y), Vector2(w * (i + 1) / 24.0, y), Color(Ui.ACCENT, a), 2.0)
			glow.draw_line(Vector2(w * i / 24.0, y), Vector2(w * (i + 1) / 24.0, y), Color(Ui.ACCENT, a * 0.18), 8.0)
		glow.draw_colored_polygon(PackedVector2Array([Vector2(w / 2 - 6, y), Vector2(w / 2, y - 4),
				Vector2(w / 2 + 6, y), Vector2(w / 2, y + 4)]), Ui.ACCENT))
	brand.add_child(glow)
	Ui.place(glow, 0.5, 0, 0, 160, 260, 10)
	Ui.place(Ui.title(brand, "الواقع هو الساحة", 20, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 170, 300, 30)
	var ver := "الإصدار %d" % BuildInfo.BUILD if BuildInfo.BUILD > 0 else "إصدار تجريبي"
	Ui.place(Ui.label(brand, ver, 12, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 206, 300, 18)

	# left: the room card (whole card is a button)
	var br := Ui.button(root, "", Ui.PANEL, Ui.TEXT, 14, show_room_menu.bind(""), 12)
	Ui.paint(br, Ui.PANEL, 12, 1, Ui.LINE)
	_span(br, 20, 336, 64, 140)
	Ui.accent_bar(br, 140)
	Ui.place(Ui.title(br, "العب مع أصدقائك", 30, Ui.TEXT), 1, 0, -22, 14, 340, 46)
	Ui.place(Ui.label(br, "بالواقع المعزز (AR) · فردي، ثنائي أو فرقة", 13, Ui.MUTED), 1, 0, -22, 64, 340, 22)
	var room_note := "في المكان نفسه · واي فاي أو بيانات الجوال"
	var note_color := Ui.MUTED
	if Online.accounts_on() and not Online.signed_in_now():
		room_note = "يتطلب حساب Google"
		note_color = Ui.ACCENT
	Ui.place(Ui.label(br, room_note, 13, note_color), 1, 0, -22, 90, 340, 22)
	var go := Ui.box(br, Ui.ACCENT, 10)
	Ui.place(go, 0, 0.5, 18, 0, 132, 60)
	Ui.fill(Ui.title(go, "ادخل", 22, Ui.ON_ACCENT, HORIZONTAL_ALIGNMENT_CENTER))

	# left: training
	var tr := Ui.box(root, Ui.PANEL, 12, 1, Ui.LINE)
	_span(tr, 20, 336, 216, 98)
	Ui.place(Ui.title(tr, "التدريب", 24, Ui.TEXT), 1, 0, -22, 12, 200, 36)
	Ui.place(Ui.label(tr, "أهداف متحركة بزاوية 360°", 13, Ui.MUTED), 1, 0, -22, 48, 200, 20)
	var best := Ui.title(tr, "أفضل نتيجة %d · بالكاميرا %d" % [Settings.best_training, Settings.best_camera], 13, Ui.MUTED)
	Ui.place(best, 1, 0, -22, 68, 220, 20)
	var cam := Ui.button(tr, "بالكاميرا", Ui.PANEL_2, Ui.TEXT, 15, start_camera, 8)
	Ui.paint(cam, Ui.PANEL_2, 8, 1, Ui.LASER)
	Ui.place(cam, 0, 0.5, 148, 0, 120, 50)
	Ui.place(Ui.button(tr, "بدون كاميرا", Ui.ACCENT, Ui.ON_ACCENT, 15, start_training, 8), 0, 0.5, 18, 0, 120, 50)

	# a new build is out: a bar at the bottom
	if Updater.available():
		var bar := Ui.button(root, "تحديث جديد متوفر (الإصدار %d) · اضغط للتنزيل" % Updater.latest,
				Color(Ui.ACCENT, 0.12), Ui.ACCENT, 14, Callable(), 8)
		Ui.paint(bar, Color(Ui.ACCENT, 0.12), 8, 1, Color(Ui.ACCENT, 0.5))
		bar.pressed.connect(func():
			Sfx.play(Sfx.click, 0.5)
			Updater.download()
			bar.text = "جارٍ التنزيل... افتح الملف وثبّته عند اكتماله")
		_span(bar, 20, 20, 326, 40)


## Stretches c across its parent: 'left' and 'right' px from the sides, at y with height h.
func _span(c: Control, left: float, right: float, y: float, h: float) -> void:
	c.anchor_left = 0
	c.anchor_right = 1
	c.anchor_top = 0
	c.anchor_bottom = 0
	c.offset_left = left
	c.offset_right = -right
	c.offset_top = y
	c.offset_bottom = y + h


## The top of a screen: back button on the right and the title next to it.
func _top(root: Control, title: String, back: String, on_back: Callable) -> void:
	Ui.place(Ui.button(root, back, Ui.PANEL, Ui.TEXT, 14, on_back, 8), 1, 0, -20, 12, 80, 42)
	Ui.place(Ui.title(root, title, 22, Ui.TEXT), 1, 0, -112, 10, 320, 44)


func start_training() -> void:
	_start_round(false)


func start_camera() -> void:
	_start_round(true)


## Before training: with or without walls.
func _start_round(ar: bool) -> void:
	var root := _new_screen()
	Ui.place(Ui.label(root, "تدريب بالكاميرا" if ar else "تدريب بدون كاميرا", 24, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 30, 400, 40)
	Ui.place(Ui.label(root, "هل تريد إضافة حواجز؟ (جدران تحتمي خلفها)", 15, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 80, 500, 26)
	Ui.place(Ui.button(root, "بدون حواجز", Ui.PANEL, Ui.TEXT, 18, _begin_round.bind(ar, false), 14), 0.5, 0.5, 130, 10, 230, 90)
	Ui.place(Ui.button(root, "إضافة حواجز", Ui.ACCENT, Ui.ON_ACCENT, 18, _begin_round.bind(ar, true), 14), 0.5, 0.5, -130, 10, 230, 90)
	Ui.place(Ui.button(root, "رجوع", Ui.LINE, Ui.TEXT, 14, show_home), 0.5, 1, 0, -24, 140, 42)


func _begin_round(ar: bool, obstacles: bool) -> void:
	if _menu != null:
		_menu.queue_free()
		_menu = null
	_menus_off()
	var t := TrainingScene.new()
	t.ar = ar
	t.with_obstacles = obstacles
	t.quit.connect(func():
		_end_round_node()
		show_home())
	_round = t
	add_child(t)


## No menu is open (a game is on): signals must not redraw one over it.
func _menus_off() -> void:
	_on_home = false
	_on_lobby = false
	_on_profile = false
	_on_sign_in = false


func _end_round_node() -> void:
	if _round != null:
		_round.queue_free()
		_round = null


# ---------------- room ----------------

func show_room_menu(message: String) -> void:
	var root := _new_screen()
	Net.leave()
	_top(root, "الغرفة", "رجوع", show_home)
	# without an account: training only (no rooms, Wi-Fi or mobile data)
	if Online.accounts_on() and not Online.signed_in_now():
		_need_account(root, "الغرف (واي فاي أو بيانات) تتطلب حسابًا. بدون حساب يمكنك اللعب في التدريب فقط")
		return

	# your name
	var name_edit := _field(root, Settings.player_name, 16, 15)
	name_edit.text_changed.connect(func(t):
		if t.strip_edges() != "":
			Settings.player_name = t.strip_edges()
			Settings.save())
	Ui.place(name_edit, 0, 0, 20, 12, 180, 42)
	Ui.place(Ui.label(root, "اسمك:", 13, Ui.MUTED), 0, 0, 206, 12, 56, 42)
	name_edit.text_submitted.connect(func(_t): Online.change_name(Settings.player_name))
	name_edit.focus_exited.connect(func(): Online.change_name(Settings.player_name))

	# same Wi-Fi, or mobile data through the server
	var data := Settings.room_online
	var how := Ui.segmented(root, ["واي فاي", "بيانات الجوال"],
			func(): return 1 if Settings.room_online else 0,
			func(i):
				Settings.room_online = i == 1
				Settings.save()
				show_room_menu(""),
			Callable(), 14)
	Ui.place(how, 0.5, 0, 0, 14, 260, 38)

	if message != "":
		Ui.place(Ui.label(root, message, 13, Ui.RED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 58, 640, 22)

	# make a room (right half)
	var make := Ui.box(root, Ui.PANEL, 12, 1, Ui.LINE)
	make.anchor_left = 0.5
	make.anchor_right = 1
	make.offset_left = 6
	make.offset_right = -20
	make.anchor_top = 0
	make.anchor_bottom = 1
	make.offset_top = 84
	make.offset_bottom = -16
	Ui.accent_bar(make)
	Ui.place(Ui.title(make, "إنشاء غرفة", 26, Ui.TEXT), 1, 0, -20, 16, 300, 40)
	Ui.place(Ui.label(make, "ينضم أصدقاؤك بالرمز الذي سيظهر لك", 14, Ui.MUTED), 1, 0, -20, 62, 340, 22)
	Ui.place(Ui.label(make, "عبر إنترنت الهاتف، بدون واي فاي" if data else "يجب أن تكونوا جميعًا على شبكة الواي فاي نفسها", 13, Ui.MUTED), 1, 0, -20, 88, 340, 22)
	Ui.place(Ui.button(make, "إنشاء", Ui.ACCENT, Ui.ON_ACCENT, 20, func():
		var err := Net.host_online() if data else Net.host_room()
		if err != "":
			show_room_menu(err)
		else:
			show_lobby(), 10), 1, 1, -20, -20, 160, 56)

	# join a room (left half)
	var join := Ui.box(root, Ui.PANEL, 12, 1, Ui.LINE)
	join.anchor_left = 0
	join.anchor_right = 0.5
	join.offset_left = 20
	join.offset_right = -6
	join.anchor_top = 0
	join.anchor_bottom = 1
	join.offset_top = 84
	join.offset_bottom = -16
	Ui.place(Ui.title(join, "الانضمام إلى غرفة", 26, Ui.TEXT), 1, 0, -20, 16, 300, 40)
	var code := _field(join, "", 6 if data else 3, 20)
	code.placeholder_text = "الرمز"
	code.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	code.add_theme_font_override("font", Ui.head_font())
	Ui.place(code, 1, 0, -20, 64, 140, 46)
	var do_join := func(ip: String):
		var err := Net.join_online(ip) if data else Net.join(ip)
		if err != "":
			show_room_menu(err)
		else:
			_wait_screen()
	Ui.place(Ui.button(join, "ادخل", Ui.ACCENT, Ui.ON_ACCENT, 17, func():
		var c: String = code.text.strip_edges()
		do_join.call(c if data else Net.code_to_ip(c)), 8),
			1, 0, -168, 64, 96, 46)
	if Engine.has_singleton(AR_PLUGIN):
		var scan := Ui.button(join, "مسح QR", Ui.PANEL_2, Ui.TEXT, 13, func():
			Engine.get_singleton(AR_PLUGIN).scanQr(), 8)
		Ui.paint(scan, Ui.PANEL_2, 8, 1, Ui.LASER)
		Ui.place(scan, 0, 0, 14, 64, 92, 46)
	if data:
		Ui.place(Ui.label(join, "الرمز مكوّن من 6 أرقام، أو اطلب دعوة من صديقك", 12, Ui.MUTED), 1, 0, -20, 124, 360, 20)
		Ui.place(Ui.label(join, Online.status_text(), 12, Ui.GREEN if Online.is_online() else Ui.ACCENT), 1, 0, -20, 148, 360, 20)
	else:
		Ui.place(Ui.label(join, "أو اختر غرفة:", 13, Ui.MUTED), 1, 0, -20, 120, 340, 20)
		_rooms_box = VBoxContainer.new()
		_rooms_box.add_theme_constant_override("separation", 6)
		join.add_child(_rooms_box)
		_rooms_box.anchor_right = 1
		_rooms_box.offset_left = 14
		_rooms_box.offset_right = -14
		_rooms_box.offset_top = 146
		_rooms_box.offset_bottom = 230
		Net.start_looking()
		_refresh_rooms(do_join)


## A text box in the game's look.
func _field(parent: Control, text: String, max_len: int, size: int) -> LineEdit:
	var e := LineEdit.new()
	e.text = text
	e.max_length = max_len
	e.alignment = HORIZONTAL_ALIGNMENT_CENTER
	e.add_theme_font_size_override("font_size", size)
	e.add_theme_color_override("font_color", Ui.TEXT)
	e.add_theme_color_override("font_placeholder_color", Ui.MUTED)
	e.add_theme_stylebox_override("normal", Ui.style(Ui.PANEL_2, 8, 1, Ui.LINE))
	e.add_theme_stylebox_override("focus", Ui.style(Ui.PANEL_2, 8, 2, Ui.ACCENT))
	parent.add_child(e)
	return e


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
		var b := Ui.button(box, "غرفة %s (%d)" % [r.name, r.count], Ui.LINE, Ui.TEXT, 14, do_join.bind(ip))
		b.custom_minimum_size = Vector2(0, 36)
		n += 1
	if n == 0:
		Ui.label(box, "لا توجد غرف قريبة… أو أدخل الرمز", 12, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	var box_id := box.get_instance_id()
	get_tree().create_timer(1.0).timeout.connect(func():
		if is_instance_valid(_rooms_box) and _rooms_box.get_instance_id() == box_id:
			_refresh_rooms(do_join))


func _wait_screen() -> void:
	var root := _new_screen()
	Ui.place(Ui.label(root, "جارٍ الانضمام إلى الغرفة…", 22, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0.5, 0, -10, 500, 40)
	Ui.place(Ui.button(root, "رجوع", Ui.PANEL, Ui.TEXT, 14, show_room_menu.bind("")), 0.5, 0.5, 0, 50, 120, 44)
	_on_lobby = true   # when the room answers, show it


func show_lobby() -> void:
	var root := _new_screen()
	_on_lobby = true
	var host := Net.is_host()
	_top(root, "", "خروج", show_room_menu.bind(""))
	# the code, big, in the middle
	var code_text := ""
	var title := "أنت في الغرفة"
	if host and (Net.online or Net.local_ip() != ""):
		code_text = str(Net.room_code())
		title = "رمز الغرفة"
	elif host:
		title = "أنت غير متصل بالواي فاي!"
	Ui.place(Ui.label(root, title, 12 if code_text != "" else 20, Ui.MUTED if code_text != "" else Ui.TEXT,
			HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 6 if code_text != "" else 14, 300, 20 if code_text != "" else 40)
	if code_text != "":
		Ui.place(Ui.title(root, code_text, 34, Ui.ACCENT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 20, 300, 44)
	Ui.place(Ui.label(root, Net.mode_name(), 15, Ui.LASER, HORIZONTAL_ALIGNMENT_LEFT), 0, 0, 20, 12, 260, 42)

	# the two teams; the room maker taps a player to move them
	for team in 2:
		var tc: Color = Ui.TEAM_A if team == 0 else Ui.TEAM_B
		var col := Ui.box(root, Ui.PANEL, 12, 1, Ui.LINE)
		Ui.place(col, 1 - team, 0, -20 if team == 0 else 20, 72, 260, 240)
		Ui.place(Ui.box(col, tc, 0), 1, 0, -12, 0, 90, 3)
		Ui.place(Ui.title(col, "الفريق %s" % ["أ", "ب"][team], 17, tc), 1, 0, -16, 8, 200, 28)
		var list := VBoxContainer.new()
		list.add_theme_constant_override("separation", 6)
		col.add_child(list)
		Ui.place(list, 0.5, 0, 0, 42, 232, 190)
		var n := 0
		for id in Net.players:
			var p: Dictionary = Net.players[id]
			if int(p.team) != team:
				continue
			var label := str(p.name) + (" (أنت)" if id == Net.my_id() else "")
			var b := Ui.button(list, label, Color(tc, 0.16), Ui.TEXT, 14, Net.switch_team.bind(id) if host else Callable(), 6)
			b.alignment = HORIZONTAL_ALIGNMENT_RIGHT
			b.custom_minimum_size = Vector2(0, 41)
			var bar := Ui.box(b, tc, 0)
			Ui.place(bar, 1, 0, 0, 0, 4, 41)
			# small, on the left: the vest marker, and "no ARCore" (that phone plays by marker and GPS)
			var no_ar: bool = not p.get("ar", true)
			if int(p.get("tag", -1)) >= 0:
				Ui.place(Ui.label(b, "شارة %d" % int(p.tag), 10, Ui.MUTED, HORIZONTAL_ALIGNMENT_LEFT), 0, 0.5, 8, -7 if no_ar else 0, 110, 14)
			if no_ar:
				Ui.place(Ui.label(b, "بدون ARCore", 10, Ui.ACCENT, HORIZONTAL_ALIGNMENT_LEFT), 0, 0.5, 8, 7, 110, 14)
			for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
				(b.get_theme_stylebox(st) as StyleBoxFlat).content_margin_right = 14
			n += 1
		for i in range(n, 4):
			var empty := Control.new()
			empty.custom_minimum_size = Vector2(0, 41)
			empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
			empty.draw.connect(_dashed.bind(empty))
			list.add_child(empty)
			Ui.fill(Ui.label(empty, "فارغ", 13, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER))

	# the middle: obstacles, friends, QR, start
	var mid := Ui.box(root, Ui.PANEL, 12, 1, Ui.LINE)
	Ui.place(mid, 0.5, 0, 0, 72, 268, 114)
	Ui.place(Ui.title(mid, "إضافة حواجز", 16, Ui.TEXT), 1, 0, -14, 8, 150, 26)
	Ui.place(Ui.label(mid, "للأماكن المفتوحة · 4 لكل فريق", 11, Ui.MUTED), 1, 0, -14, 38, 220, 20)
	if host:
		_switch(mid, 18, func(): return Net.obstacles, func(v): Net.set_obstacles(v))
	else:
		Ui.place(Ui.title(mid, "نعم" if Net.obstacles else "لا", 15, Ui.ACCENT, HORIZONTAL_ALIGNMENT_LEFT), 0, 0, 16, 18, 60, 28)
	# how many rounds: the first team to win most of them wins the match
	Ui.place(Ui.title(mid, "الجولات", 15, Ui.TEXT), 1, 0, -14, 72, 80, 28)
	if host:
		var opts := [3, 5]
		var rounds_row := Ui.segmented(mid, ["3 جولات", "5 جولات"],
				func(): return opts.find(Net.rounds),
				func(i): Net.set_rounds(opts[i]),
				Callable(), 13)
		Ui.place(rounds_row, 0, 0, 12, 70, 160, 32)
	else:
		Ui.place(Ui.title(mid, "%d جولات" % Net.rounds, 15, Ui.ACCENT, HORIZONTAL_ALIGNMENT_LEFT), 0, 0, 16, 72, 100, 28)
	var link := room_link()
	var has_invite := Net.online and Online.room_code != ""
	var has_qr := host and link != ""
	if has_invite:
		Ui.place(Ui.button(root, "دعوة الأصدقاء", Ui.PANEL_2, Ui.TEXT, 14, _invite_panel, 8),
				0.5, 0, 68 if has_qr else 0, 194, 130 if has_qr else 268, 40)
	if has_qr:
		var qb := Ui.button(root, "رمز QR للغرفة", Ui.PANEL_2, Ui.TEXT, 14, _show_qr.bind(link), 8)
		Ui.paint(qb, Ui.PANEL_2, 8, 1, Ui.LASER)
		Ui.place(qb, 0.5, 0, -68 if has_invite else 0, 194, 130 if has_invite else 268, 40)
	if host:
		Ui.place(Ui.label(root, "يضغط المضيف على لاعب لنقله إلى الفريق الآخر", 11, Ui.MUTED,
				HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 238, 268, 18)

	var why := Net.can_start()
	if host:
		var start := Ui.button(root, "ابدأ الجولة", Ui.ACCENT, Ui.ON_ACCENT, 22, Net.start_match, 12)
		start.disabled = why != ""
		Ui.place(start, 0.5, 0, 0, 258, 268, 56)
	Ui.place(Ui.label(root, why if why != "" else ("" if host else "بانتظار المضيف لبدء الجولة"), 12, Ui.MUTED,
			HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 318 if host else 240, 300, 22)


## A dashed outline (an empty place in a team).
func _dashed(c: Control) -> void:
	var r := Rect2(Vector2(1, 1), c.size - Vector2(2, 2))
	var pts := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for i in 4:
		c.draw_dashed_line(pts[i], pts[(i + 1) % 4], Ui.LINE, 1.5, 6.0)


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
	dim.color = Color(0, 0, 0, 0.75)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu.add_child(Ui.fill(dim))
	var card := Ui.box(dim, Ui.PANEL, 12, 1, Ui.LINE)
	Ui.place(card, 0.5, 0.5, 0, 0, 520, 340)
	Ui.accent_bar(card)
	# the code on a light square with amber corners
	var paper := Ui.box(card, Ui.TEXT, 6)
	Ui.place(paper, 0, 0.5, 24, 0, 270, 270)
	paper.draw.connect(func():
		var s := paper.size
		var a := Ui.ACCENT
		var L := 26.0
		var w := 4.0
		for c in [Vector2(-6, -6), Vector2(s.x + 6, -6), Vector2(-6, s.y + 6), Vector2(s.x + 6, s.y + 6)]:
			var dx := L if c.x < 0 else -L
			var dy := L if c.y < 0 else -L
			paper.draw_line(c, c + Vector2(dx, 0), a, w)
			paper.draw_line(c, c + Vector2(0, dy), a, w))
	var tex := TextureRect.new()
	tex.texture = ImageTexture.create_from_image(img)
	tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	paper.add_child(tex)
	Ui.place(tex, 0.5, 0.5, 0, 0, 246, 246)
	Ui.place(Ui.title(card, "رمز QR للغرفة", 22, Ui.TEXT), 1, 0, -22, 22, 190, 34)
	var room_code := str(Net.room_code())
	if room_code.is_valid_int():
		Ui.place(Ui.label(card, "رمز الغرفة", 12, Ui.MUTED), 1, 0, -22, 84, 190, 20)
		Ui.place(Ui.title(card, room_code, 40, Ui.ACCENT), 1, 0, -22, 104, 190, 56)
	var hint := Ui.label(card, "يضغط أصدقاؤك على \"مسح QR\" ويمسحون هذا الرمز", 13, Ui.MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	Ui.place(hint, 1, 0, -22, 172, 190, 50)
	Ui.place(Ui.button(card, "إغلاق", Ui.PANEL_2, Ui.TEXT, 15, dim.queue_free, 8), 1, 1, -22, -24, 120, 44)


## A QR code was read: get into that room.
func _on_qr_scanned(text: String) -> void:
	if Online.accounts_on() and not Online.signed_in_now():
		return
	var how := parse_room_link(text)
	if how.is_empty():
		_toast("هذا ليس رمز غرفة في AR Shooter")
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
	_menus_off()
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

	_top(root, "الإعدادات", "رجوع", show_home)
	Ui.place(Ui.button(root, "التحكم (مواضع الأزرار)", Ui.ACCENT, Ui.ON_ACCENT, 14, show_controls), 0, 0, 28, 18, 210, 44)
	Ui.place(Ui.button(root, "الكشف والشارة", Ui.PANEL_2, Ui.TEXT, 14, show_vision), 0, 0, 248, 18, 160, 44)

	# right panel: performance
	var perf := Ui.box(root, Ui.PANEL, 14)
	Ui.place(perf, 1, 1, -28, -20, 384, 290)
	_heading(perf, "الأداء")

	_row(perf, "معدل الإطارات (FPS)", 44)
	var fps_row := Ui.segmented(perf, Settings.FPS_OPTIONS,
			func(): return Settings.FPS_OPTIONS.find(Settings.fps),
			func(i): Settings.fps = Settings.FPS_OPTIONS[i]; Settings.apply(),
			func(i): return Settings.supports(Settings.FPS_OPTIONS[i]), 15)
	Ui.place(fps_row, 1, 0, -16, 76, 352, 36)
	_note(perf, "كلما ارتفع المعدل زادت حرارة الهاتف" if Settings.supports(90)
			else "شاشتك لا تدعم 90، الحد الأقصى 60", 116)

	_row(perf, "جودة الكاميرا", 150)
	var cam_row := Ui.segmented(perf, ["منخفضة", "متوسطة", "عالية"],
			func(): return Settings.camera_quality,
			func(i): Settings.camera_quality = i; Settings.save(),
			Callable(), 12)
	Ui.place(cam_row, 0, 0, 16, 148, 196, 32)

	_row(perf, "توفير البطارية", 200)
	_note(perf, "يخفض دقة الصورة لتقليل الحرارة", 226)
	_switch(perf, 204, func(): return Settings.battery_saver,
			func(v): Settings.battery_saver = v; Settings.apply())

	# left panel: controls and sound
	var ctl := Ui.box(root, Ui.PANEL, 14)
	Ui.place(ctl, 0, 1, 28, -20, 384, 290)
	_heading(ctl, "التحكم والصوت")

	_row(ctl, "حساسية التصويب", 48)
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

	_row(ctl, "الاهتزاز", 204)
	_switch(ctl, 204, func(): return Settings.vibration,
			func(v): Settings.vibration = v; Settings.save())

	_row(ctl, "وضع التشخيص", 236)
	_note(ctl, "لوحة صغيرة في مباريات الغرف لكشف الأخطاء", 262)
	_switch(ctl, 240, func(): return Settings.debug,
			func(v): Settings.debug = v; Settings.save())


## The person finder, the cross, and your vest marker (to print).
func show_vision() -> void:
	var root := _new_screen()
	_top(root, "الكشف والشارة", "رجوع", show_settings)

	var p := Ui.box(root, Ui.PANEL, 14)
	Ui.place(p, 0, 1, 28, -20, 384, 290)
	_heading(p, "التصويب في الغرف")
	_row(p, "كشف الأشخاص", 44)
	_note(p, "ذكاء اصطناعي: لا تُحسب الإصابة إلا على شخص حقيقي", 70)
	_switch(p, 48, func(): return Settings.ai_detect, func(v): Settings.ai_detect = v; Settings.save())
	_row(p, "المربعات الخضراء دائمًا", 104)
	_note(p, "للهواتف القوية: تزيد الحرارة والبطارية", 130)
	_switch(p, 108, func(): return Settings.ai_boxes, func(v): Settings.ai_boxes = v; Settings.save())
	_row(p, "هزة الشاشة عند الإطلاق", 164)
	_switch(p, 168, func(): return Settings.shake, func(v): Settings.shake = v; Settings.save())
	_note(p, "العلامة: بيضاء لا أحد · حمراء لاعب · رمادية شخص غريب", 214)
	_note(p, "تعمل العلامة عند الضغط على «تصويب»", 238)

	var m := Ui.box(root, Ui.PANEL, 14)
	Ui.place(m, 1, 1, -28, -20, 384, 290)
	_heading(m, "شارتك")
	var pic := TextureRect.new()
	pic.texture = ImageTexture.create_from_image(Tags.image(Settings.tag_id, 16))
	pic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	m.add_child(pic)
	Ui.place(pic, 0, 0, 16, 44, 160, 160)
	Ui.place(Ui.title(m, "رقم %d" % Settings.tag_id, 22, Ui.ACCENT), 1, 0, -16, 44, 180, 32)
	var how := Ui.label(m, "اطبعها والصقها على صدرك وظهرك. كلما كبرت قُرئت من مسافة أبعد", 12, Ui.MUTED)
	how.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	Ui.place(how, 1, 0, -16, 80, 180, 60)
	var msg := Ui.label(m, "", 12, Ui.GREEN, HORIZONTAL_ALIGNMENT_CENTER)
	Ui.place(msg, 0.5, 1, 0, -14, 352, 20)
	var save := func():
		var png := Tags.page(Settings.tag_id).save_png_to_buffer()
		var err := "no plugin"
		if Engine.has_singleton(AR_PLUGIN):
			err = Engine.get_singleton(AR_PLUGIN).savePicture(png, "AR-Shooter-tag-%d.png" % Settings.tag_id)
		msg.text = "حُفظت في الصور (Pictures/AR Shooter)" if err == "" else "تعذّر الحفظ: التقط صورة للشاشة واطبعها"
		msg.add_theme_color_override("font_color", Ui.GREEN if err == "" else Ui.RED)
	var another := func():
		Settings.tag_id = randi_range(0, Tags.COUNT - 1)
		Settings.save()
		show_vision()
	Ui.place(Ui.button(m, "حفظ للطباعة", Ui.ACCENT, Ui.ON_ACCENT, 14, save, 8), 1, 0, -16, 148, 180, 40)
	Ui.place(Ui.button(m, "رقم آخر", Ui.PANEL_2, Ui.TEXT, 13, another, 8), 1, 0, -16, 198, 180, 36)


func _heading(panel: Control, text: String) -> void:
	Ui.place(Ui.label(panel, text, 13, Ui.MUTED), 1, 0, -16, 14, 300, 22)


func _row(panel: Control, text: String, y: float) -> void:
	Ui.place(Ui.label(panel, text, 16, Ui.TEXT), 1, 0, -16, y, 200, 28)


func _note(panel: Control, text: String, y: float) -> void:
	Ui.place(Ui.label(panel, text, 12, Ui.MUTED), 1, 0, -16, y, 352, 20)


func _value(panel: Control, v: int, y: float) -> Label:
	var l := Ui.title(panel, str(v), 15, Ui.TEXT, HORIZONTAL_ALIGNMENT_LEFT)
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


## An on/off switch: amber with the knob on the left when on.
func _switch(panel: Control, y: float, get_value: Callable, set_value: Callable) -> void:
	var b := Ui.button(panel, "", Ui.LINE, Ui.TEXT, 12, Callable(), 4)
	Ui.place(b, 0, 0, 16, y, 56, 30)
	var knob := Ui.box(b, Ui.MUTED, Ui.ROUND)
	var draw := func():
		var on: bool = get_value.call()
		Ui.paint(b, Ui.ACCENT if on else Ui.LINE, 4)
		knob.add_theme_stylebox_override("panel", Ui.style(Ui.ON_ACCENT if on else Ui.MUTED, 3))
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
	Ui.place(Ui.button(bar, "تكبير +", Ui.LINE, Ui.TEXT, 14, func(): _ctl_resize(0.1)), 1, 0, -14, 34, 80, 40)
	Ui.place(Ui.button(bar, "تصغير −", Ui.LINE, Ui.TEXT, 14, func(): _ctl_resize(-0.1)), 1, 0, -100, 34, 80, 40)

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

	Ui.place(Ui.label(bar, "التصويب", 12, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, -112, 4, 150, 20)
	var aim_row := Ui.segmented(bar, ["ضغط مستمر", "ضغطة واحدة"],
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
	Ui.place(Ui.button(bar, "استعادة الافتراضي", Ui.LINE, Ui.TEXT, 13, func():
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
		_ctl_info.text = "اسحب الأزرار بإصبعك · اضغط على زر لتكبيره أو تصغيره"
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
		_ctl_info.text = "اختر زرًا أولًا (اضغط عليه)"
		return
	var v: Array = _ctl_layout[_ctl_selected]
	v[2] = clampf(snappedf(v[2] + step, 0.1), 0.6, 1.8)
	_ctl_draw()


# ---------------- account ----------------

## The first page: sign in with Google (to play online), or play without an account.
func show_sign_in(message := "") -> void:
	var root := _new_screen()
	_on_sign_in = true
	# left: the logo, big
	var brand := Ui.box(root, Ui.PANEL, 12, 1, Ui.LINE)
	brand.anchor_bottom = 1
	brand.offset_left = 20
	brand.offset_top = 20
	brand.offset_right = 380
	brand.offset_bottom = -20
	Ui.accent_bar(brand)
	var shield := Logo.new()
	brand.add_child(shield)
	Ui.place(shield, 0.5, 0.5, 0, -62, 110, 122)
	var word := Logo.new()
	word.wordmark = true
	word.word_size = 42
	brand.add_child(word)
	Ui.place(word, 0.5, 0.5, 0, 34, 340, 56)
	Ui.place(Ui.title(brand, "الواقع هو الساحة", 20, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0.5, 0, 82, 340, 30)

	# right: the words and the buttons
	var side := Control.new()
	root.add_child(side)
	side.anchor_right = 1
	side.anchor_bottom = 1
	side.offset_left = 400
	side.offset_right = -24
	side.offset_top = 20
	side.offset_bottom = -20
	Ui.place(Ui.title(side, "سجّل الدخول بحساب Google للعب عبر الإنترنت:", 20, Ui.TEXT), 1, 0, 0, 40, 420, 34)
	var why := Ui.label(side, "تُحفظ أصدقاؤك ودعواتك وإحصائياتك حتى لو غيّرت هاتفك", 14, Ui.MUTED)
	why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	Ui.place(why, 1, 0, 0, 80, 400, 44)
	Ui.place(Ui.button(side, "تسجيل الدخول بحساب Google", Ui.ACCENT, Ui.ON_ACCENT, 19, func():
		show_sign_in("جارٍ فتح حساب Google…")
		Online.sign_in_with_google(), 10), 1, 0, 0, 140, 360, 58)
	Ui.place(Ui.button(side, "العب بدون حساب", Ui.PANEL_2, Ui.TEXT, 15, func():
		Settings.account = "none"
		Settings.save()
		show_home(), 8), 1, 0, 0, 210, 360, 46)
	Ui.place(Ui.label(side, "بدون حساب: التدريب فقط", 12, Ui.MUTED), 1, 0, 0, 262, 360, 20)
	if message != "":
		Ui.place(Ui.label(side, message, 14, Ui.ACCENT), 1, 1, 0, -6, 420, 24)


## A small card: you need an account for this, with the button.
func _need_account(parent: Control, text: String) -> void:
	Ui.place(Ui.label(parent, text, 15, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0.5, 0, -40, 520, 26)
	Ui.place(Ui.button(parent, "تسجيل الدخول بحساب Google", Ui.ACCENT, Ui.ON_ACCENT, 16, func(): show_sign_in("")),
			0.5, 0.5, 0, 14, 280, 48)


# ---------------- profile and friends ----------------

## Your ID (to give to friends), your name, your numbers, and your friends.
func show_profile() -> void:
	var root := _new_screen()
	_on_profile = true
	_top(root, "الملف الشخصي والأصدقاء", "رجوع", show_home)
	if Online.accounts_on() and not Online.signed_in_now():
		_need_account(root, "لإضافة أصدقاء وحفظ إحصائياتك، سجّل الدخول بحساب Google")
		return
	if not Online.available() or not Online.is_online():
		Ui.place(Ui.label(root, Online.status_text(), 16, Ui.ACCENT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0.5, 0, 0, 600, 30)
		if Online.my_id != "":
			Ui.place(Ui.label(root, "معرّفك: %s" % Online.my_id, 15, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0.5, 0, 40, 600, 26)
		return

	# right: you
	var me := Ui.box(root, Ui.PANEL, 14)
	Ui.place(me, 1, 1, -28, -20, 300, 290)
	_heading(me, "أنت")
	Ui.place(Ui.label(me, "معرّفك", 13, Ui.MUTED), 1, 0, -16, 40, 200, 22)
	Ui.place(Ui.title(me, Online.my_id, 30, Ui.ACCENT, HORIZONTAL_ALIGNMENT_LEFT), 0, 0, 90, 34, 180, 40)
	Ui.place(Ui.button(me, "نسخ", Ui.LINE, Ui.TEXT, 13, func():
		DisplayServer.clipboard_set(Online.my_id)
		_toast("تم نسخ المعرّف، أرسله إلى صديقك")), 0, 0, 14, 38, 70, 34)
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
	Ui.place(Ui.label(me, "الاسم", 14, Ui.MUTED), 1, 0, -16, 88, 70, 40)
	var st: Dictionary = Online.stats
	var lines := [["المباريات", st.get("matches", 0)], ["الانتصارات", st.get("wins", 0)], ["الإقصاءات", st.get("kills", 0)]]
	for i in lines.size():
		var cell := Ui.box(me, Ui.LINE, 10)
		Ui.place(cell, 1, 0, -14 - i * 92, 146, 86, 70)
		Ui.place(Ui.title(cell, str(int(lines[i][1])), 24, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 6, 86, 34)
		Ui.place(Ui.label(cell, lines[i][0], 12, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 40, 86, 22)
	Ui.place(Ui.label(me, "تُحتسب في الغرف", 11, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 220, 260, 20)
	if Online.signed_in_now():
		Ui.place(Ui.button(me, "تسجيل الخروج", Ui.LINE, Ui.TEXT, 13, func():
			_confirm("تسجيل الخروج من حساب Google؟ سيبقى أصدقاؤك وإحصائياتك محفوظين", func():
				Online.sign_out()
				show_sign_in(""))), 0.5, 0, 0, 246, 170, 34)

	# left: friends
	var fr := Ui.box(root, Ui.PANEL, 14)
	Ui.place(fr, 0, 1, 28, -20, 470, 290)
	_heading(fr, "الأصدقاء (%d)" % Online.friends.size())
	var add := LineEdit.new()
	add.placeholder_text = "معرّف صديقك (8 أرقام)"
	add.max_length = 8
	add.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	add.alignment = HORIZONTAL_ALIGNMENT_CENTER
	add.add_theme_font_size_override("font_size", 15)
	add.add_theme_stylebox_override("normal", Ui.style(Ui.LINE, 10))
	add.add_theme_stylebox_override("focus", Ui.style(Ui.LINE, 10, 2, Ui.ACCENT))
	fr.add_child(add)
	Ui.place(add, 1, 0, -16, 40, 250, 40)
	Ui.place(Ui.button(fr, "إضافة صديق", Ui.ACCENT, Ui.ON_ACCENT, 14, func():
		if add.text.strip_edges().length() == 8:
			Online.add_friend(add.text)
		else:
			_toast("المعرّف مكوّن من 8 أرقام")), 1, 0, -276, 40, 120, 40)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	fr.add_child(scroll)
	Ui.place(scroll, 0.5, 0, 0, 92, 440, 186)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	scroll.add_child(list)
	for r in Online.requests:
		var row := _friend_row(list, "%s يريد إضافتك صديقًا" % r.name, Ui.ACCENT)
		var rid := str(r.id)
		_row_button(row, "قبول", Ui.ACCENT, Ui.ON_ACCENT, func(): Online.accept(rid))
		_row_button(row, "لا", Ui.LINE, Ui.TEXT, func(): Online.refuse(rid))
	var sorted: Array = Online.friends.duplicate()
	sorted.sort_custom(func(a, b): return a.online and not b.online)
	for f in sorted:
		var where := "في غرفة" if f.in_room else ("متصل" if f.online else "غير متصل")
		var row := _friend_row(list, "%s  ·  %s" % [f.name, where], Ui.GREEN if f.online else Ui.MUTED)
		var fid := str(f.id)
		var fname := str(f.name)
		if f.online and Net.online and Online.room_code != "":
			_row_button(row, "دعوة", Ui.ACCENT, Ui.ON_ACCENT, func(): Online.invite(fid))
		_row_button(row, "إزالة", Ui.LINE, Ui.TEXT, func(): _confirm("إزالة %s من الأصدقاء؟" % fname, func(): Online.remove_friend(fid)))
	if Online.friends.is_empty() and Online.requests.is_empty():
		Ui.label(list, "لا يوجد أصدقاء بعد. أرسل معرّفك إلى صديقك، أو أدخل معرّفه في الأعلى", 12, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER)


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
	Ui.place(Ui.button(card, "نعم", Ui.ACCENT, Ui.ON_ACCENT, 15, func():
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
	var b := Ui.box(layer, Color(Ui.PANEL_2, 0.96), 10, 1, Ui.LINE)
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
	Ui.place(Ui.title(card, "دعوة الأصدقاء إلى الغرفة", 18, Ui.TEXT), 1, 0, -20, 14, 300, 30)
	Ui.place(Ui.button(card, "إغلاق", Ui.LINE, Ui.TEXT, 13, func(): layer.queue_free()), 0, 0, 14, 12, 80, 34)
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
		_row_button(row, "دعوة", Ui.ACCENT, Ui.ON_ACCENT, func(): Online.invite(fid))
		n += 1
	if n == 0:
		Ui.label(list, "لا يوجد أصدقاء متصلون الآن", 14, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER)


## A friend invites you to their room (shown anywhere but in a game).
func _on_invite(from_id: String, from_name: String, code: String) -> void:
	if _round != null:
		return
	_confirm("%s يدعوك إلى غرفته. هل تنضم؟" % from_name, func():
		var err := Net.join_online(code)
		if err != "":
			show_room_menu(err)
		else:
			Settings.room_online = true
			_wait_screen())
