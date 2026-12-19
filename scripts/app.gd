# Starts the app and draws the menus. Everything is built from code.
extends Node

const GAME_NAME := "AR Shooter"
const TrainingScene := preload("res://scripts/training.gd")

var _menu: CanvasLayer
var _on_home := false


func _ready() -> void:
	RenderingServer.set_default_clear_color(Ui.BG)
	Updater.found.connect(func(): if _on_home: show_home())
	show_home()


func _new_screen() -> Control:
	if _menu != null:
		_menu.queue_free()
	_menu = CanvasLayer.new()
	add_child(_menu)
	_on_home = false
	var root := Control.new()
	Ui.fill(root)
	_menu.add_child(root)
	var bg := ColorRect.new()
	bg.color = Ui.BG
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(Ui.fill(bg))
	return root


# ---------------- home ----------------

func show_home() -> void:
	var root := _new_screen()
	_on_home = true

	Ui.place(Ui.label(root, GAME_NAME, 24, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 22, 400, 40)
	Ui.place(Ui.button(root, "الإعدادات", Ui.PANEL, Ui.TEXT, 14, show_settings), 0, 0, 28, 20, 110, 44)

	# big card: the camera mode. For now alone, with targets on the real world;
	# playing against friends (battle royale) comes next.
	var br := Ui.button(root, "", Ui.ACCENT, Ui.ON_ACCENT, 14, start_camera, 16)
	Ui.place(br, 1, 1, -28, -24, 430, 258)
	Ui.place(Ui.label(br, "بالكاميرا (AR) · باتل روايال مع صحابك قريباً", 14, Ui.ON_ACCENT), 1, 0, -22, 18, 390, 24)
	Ui.place(Ui.label(br, "الكاميرا", 34, Ui.ON_ACCENT), 1, 0.5, -22, -14, 380, 48)
	Ui.place(Ui.label(br, "أهداف تطلع فوق الدنيا الحقيقية · أحسن نتيجة %d" % Settings.best_camera, 14, Ui.ON_ACCENT), 1, 0.5, -22, 22, 380, 24)
	var go := Ui.box(br, Ui.ON_ACCENT, 10)
	Ui.place(go, 1, 1, -22, -20, 110, 42)
	Ui.fill(Ui.label(go, "ابدا", 16, Ui.ACCENT, HORIZONTAL_ALIGNMENT_CENTER))

	# training card
	var tr := Ui.button(root, "", Ui.PANEL, Ui.TEXT, 14, start_training, 16)
	Ui.place(tr, 0, 1, 28, -24, 320, 258)
	Ui.place(Ui.label(tr, "تدريب", 30, Ui.TEXT), 1, 0.5, -22, -40, 280, 44)
	Ui.place(Ui.label(tr, "بلا كاميرا · أهداف تتحرك 360°", 14, Ui.MUTED), 1, 0.5, -22, -6, 280, 24)
	Ui.place(Ui.label(tr, "أحسن نتيجة %d" % Settings.best_training, 14, Ui.MUTED), 1, 0.5, -22, 20, 280, 24)
	var play := Ui.box(tr, Ui.ACCENT, 10)
	Ui.place(play, 1, 1, -22, -20, 110, 42)
	Ui.fill(Ui.label(play, "ابدا", 16, Ui.ON_ACCENT, HORIZONTAL_ALIGNMENT_CENTER))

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


func _start_round(ar: bool) -> void:
	if _menu != null:
		_menu.queue_free()
		_menu = null
	_on_home = false
	var t := TrainingScene.new()
	t.ar = ar
	t.quit.connect(func():
		t.queue_free()
		show_home())
	add_child(t)


# ---------------- settings ----------------

func show_settings() -> void:
	var root := _new_screen()

	Ui.place(Ui.button(root, "رجوع", Ui.PANEL, Ui.TEXT, 14, show_home), 1, 0, -28, 18, 80, 44)
	Ui.place(Ui.label(root, "الإعدادات", 22, Ui.TEXT), 1, 0, -122, 18, 300, 44)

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

	_row(ctl, "فيبرور كي تتضرب", 204)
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
