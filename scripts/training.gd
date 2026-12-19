# Training mode: targets that pop up anywhere around you (360 degrees) and slide
# sideways. One round lasts 60 seconds. Same buttons, aim and sensitivity as the real game.
# Without camera: a simple yard. With camera (ar = true): the real world behind the targets.
extends Node3D

signal quit

const ROUND_SECONDS := 60.0
const MAX_TARGETS := 3
const START_GRENADES := 2
const HIP_FOV := 62.0
const AIM_FOV := 38.0
const EYE := Vector3(0, 1.6, 0)
const FUSE := 2.2
const BLAST_RADIUS := 4.5
const RISE_TIME := 0.25
const MAX_PITCH := deg_to_rad(80.0)
const GYRO_DEADZONE := 0.005   # rad/s: ignore the tiny drift of a phone held still

## true: the phone camera shows the real world behind the game
var ar := false
var camera_view: CanvasLayer
## ARCore, when the phone has it: then the game also sees you walk
var tracker: Node = null
## turns and moves ARCore's world into the game's (the room mode lines up all phones)
var ar_world := Transform3D()
var ar_zoom := 1.0

var cam: Camera3D
var gun: Node3D
var muzzle: MeshInstance3D
var gun_hip := Vector3(0.2, -0.19, -0.45)
var gun_aim := Vector3(0.0, -0.11, -0.32)
var gun_base := gun_hip
var gun_kick := 0.0
var muzzle_until := 0.0

# looking around: the phone's gyroscope turns the view, a finger on the screen fine-tunes it
var yaw := 0.0
var pitch := 0.0
var recoil := 0.0   # degrees, goes back to 0 by itself
var aiming := false
# camera mode: the view follows the phone exactly (turn and tilt), so the targets stay put on the real world
var ar_basis := Basis()
var ar_settle := 0.0

var weapons: Array[Weapon] = []
var current := 0
var grenades := 0
var nade_aiming := false   # the grenade button is held: show where it will land
var nade_marker: MeshInstance3D
var blast_radius := BLAST_RADIUS

var targets: Array[Dictionary] = []
var nades: Array[Dictionary] = []
var flashes: Array[Dictionary] = []

var now := 0.0
var next_spawn := 0.0
var round_end := 0.0
var countdown_end := 0.0
var running := false
var paused := false
var over := false
var score := 0
var shots := 0
var hits := 0
var heads := 0
var hit_mark_until := 0.0
var camera_status := ""

# interface
var hud: CanvasLayer
var time_label: Label
var score_label: Label
var status_label: Label
var center_label: Label
var nade_label: Label
var aim_btn: Panel
var fire_btn: Panel
var reload_btn: Panel
var nade_btn: Panel
var pause_btn: Panel
var slot_boxes: Array[Panel] = []
var slot_labels: Array[Label] = []
var dot: Panel
var arrows: Array[Polygon2D] = []
var overlay: Control
var touches := {}      # finger index -> what it is pressing
var fire_held := 0
var _shown_slot := -1
var _shown_aim := -1

var _mats := {}
var _rng := RandomNumberGenerator.new()
var _style_slot_on := Ui.style(Color(0.055, 0.067, 0.078, 0.88), 10, 2, Ui.ACCENT)
var _style_slot_off := Ui.style(Ui.GLASS, 10)
var _style_aim_on := Ui.style(Color(1.0, 0.54, 0.24, 0.9), Ui.ROUND, 3, Color.WHITE)
var _style_aim_off := Ui.style(Ui.GLASS, Ui.ROUND, 3, Color.WHITE)


func _ready() -> void:
	_rng.randomize()
	_build_world()
	cam = Camera3D.new()
	cam.position = EYE
	cam.fov = HIP_FOV
	cam.near = 0.05
	cam.far = 120.0
	add_child(cam)
	cam.make_current()
	_build_gun()
	_build_hud()
	restart()
	DisplayServer.screen_set_keep_on(true)


func _exit_tree() -> void:
	DisplayServer.screen_set_keep_on(false)


# ---------------- world ----------------

func _mat(c: Color, unshaded := false) -> StandardMaterial3D:
	var key := c.to_html() + str(unshaded)
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 1.0
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mats[key] = m
	return m


func _block(parent: Node3D, pos: Vector3, size: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = _mat(color)
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _sphere(parent: Node3D, pos: Vector3, radius: float, m: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = 12
	sm.rings = 6
	mi.mesh = sm
	mi.material_override = m
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _build_world() -> void:
	var we := WorldEnvironment.new()
	var e := Environment.new()
	if ar:
		e.background_mode = Environment.BG_CANVAS   # the camera picture, drawn on layer -1
		e.background_canvas_max_layer = -1
	else:
		e.background_mode = Environment.BG_COLOR
		e.background_color = Color("#A9C6DB")
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.62, 0.62, 0.62)
	we.environment = e
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.light_energy = 0.9
	sun.shadow_enabled = false   # shadows cost a lot on phones
	add_child(sun)

	if ar:
		camera_view = preload("res://scripts/camera_view.gd").new()
		camera_view.status_changed.connect(func(text): camera_status = text)
		var Tracker := preload("res://scripts/ar_tracker.gd")
		if Tracker.availability() >= 1:
			tracker = Tracker.new()
			add_child(tracker)
			camera_view.tracker = tracker
		add_child(camera_view)
		return

	_block(self, Vector3(0, -0.05, 0), Vector3(70, 0.1, 70), Color("#9B917F"))

	# a ring of low buildings around the yard, so turning around has landmarks
	for i in 12:
		var a := deg_to_rad(i * 30.0)
		var dir := Vector3(sin(a), 0, cos(a))
		var h := 4.0 + (i % 3) * 1.5
		var b := Node3D.new()
		b.position = dir * 26.0 + Vector3.UP * h / 2.0
		b.rotation.y = a   # its front (-z) faces the middle
		add_child(b)
		_block(b, Vector3.ZERO, Vector3(13.5, h, 2.0), Color("#CDB896"))
		for w in [-1, 0, 1]:
			_block(b, Vector3(w * 4.0, 0.15 * h, -1.04), Vector3(1.4, 1.8, 0.1), Color("#5E6F7C"))
	# a few crates for depth
	for i in 6:
		var a := deg_to_rad(i * 60.0 + 25.0)
		var dir := Vector3(sin(a), 0, cos(a))
		_block(self, dir * (17.0 + (i % 2) * 3.0) + Vector3.UP * 0.6, Vector3.ONE * 1.2, Color("#8A6A48"))


func _build_gun() -> void:
	gun = Node3D.new()
	gun.position = gun_hip
	cam.add_child(gun)
	var dark := Color("#2B2E31")
	_block(gun, Vector3(0, 0, -0.05), Vector3(0.05, 0.07, 0.42), dark)
	_block(gun, Vector3(0, -0.07, 0), Vector3(0.04, 0.1, 0.06), Color("#3A3F44"))
	_block(gun, Vector3(0, -0.06, 0.12), Vector3(0.04, 0.09, 0.05), dark)
	muzzle = _sphere(gun, Vector3(0, 0, -0.3), 0.04, _mat(Ui.ACCENT, true))
	muzzle.visible = false


# ---------------- interface ----------------

func _round_button(root: Control, fill: Color, border: int, border_color: Color,
		ax: float, ay: float, x: float, y: float, d: float, text := "", size := 11) -> Panel:
	var p := Ui.box(root, fill, Ui.ROUND, border, border_color)
	Ui.place(p, ax, ay, x, y, d, d)
	if text != "":
		Ui.fill(Ui.label(p, text, size, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
	return p


func _pill(root: Control, x: float, w: float) -> Label:
	var bg := Ui.box(root, Ui.GLASS, 14)
	Ui.place(bg, 0.5, 0, x, 10, w, 28)
	return Ui.fill(Ui.label(bg, "", 14, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)) as Label


func _build_hud() -> void:
	hud = CanvasLayer.new()
	add_child(hud)
	var root := Control.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(Ui.fill(root))

	# crosshair
	var cross := Control.new()
	cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(cross)
	Ui.place(cross, 0.5, 0.5, 0, 0, 40, 40)
	dot = Ui.box(cross, Color.WHITE, Ui.ROUND)
	Ui.place(dot, 0.5, 0.5, 0, 0, 5, 5)
	for p in [Vector4(0, 12, 2.5, 9), Vector4(0, -12, 2.5, 9), Vector4(12, 0, 9, 2.5), Vector4(-12, 0, 9, 2.5)]:
		Ui.place(Ui.box(cross, Color.WHITE, 2), 0.5, 0.5, p.x, p.y, p.z, p.w)

	# arrows that point to targets you cannot see
	for i in MAX_TARGETS:
		var a := Polygon2D.new()
		a.polygon = PackedVector2Array([Vector2(12, 0), Vector2(-7, -10), Vector2(-2, 0), Vector2(-7, 10)])
		a.color = Ui.ACCENT
		a.visible = false
		hud.add_child(a)
		arrows.append(a)

	# top: time and points
	time_label = _pill(root, 64, 116)
	score_label = _pill(root, -64, 116)
	center_label = Ui.label(root, "", 44, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	Ui.place(center_label, 0.5, 0.5, 0, -60, 400, 60)
	status_label = Ui.label(root, "", 15, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	Ui.place(status_label, 0.5, 0.5, 0, 44, 500, 24)

	pause_btn = Ui.box(root, Ui.GLASS, 10)
	Ui.place(pause_btn, 1, 0, -16, 10, 44, 44)
	Ui.fill(Ui.label(pause_btn, "II", 16, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
	var tag := Ui.box(root, Ui.GLASS, 8)
	Ui.place(tag, 0, 0, 16, 10, 70, 26)
	Ui.fill(Ui.label(tag, "كاميرا" if ar else "تدريب", 13, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))

	# left: aim (tap to aim, tap again to stop)
	aim_btn = _round_button(root, Ui.GLASS, 3, Color.WHITE, 0, 1, 44, -54, 88, "إيم", 17)

	# right: fire, reload, grenade
	fire_btn = _round_button(root, Color(1.0, 0.35, 0.3, 0.85), 3, Color.WHITE, 1, 1, -36, -54, 88)
	Ui.place(Ui.box(fire_btn, Color.WHITE, Ui.ROUND), 0.5, 0.5, 0, 0, 16, 16)
	reload_btn = _round_button(root, Ui.GLASS, 2, Color(1, 1, 1, 0.7), 1, 1, -142, -50, 50, "ريلود")
	nade_btn = _round_button(root, Ui.GLASS, 2, Color(1, 1, 1, 0.7), 1, 1, -52, -156, 50)
	nade_label = Ui.fill(Ui.label(nade_btn, "", 11, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)) as Label

	# bottom middle: the two weapons
	for i in 2:
		var b := Ui.box(root, Ui.GLASS, 10)
		Ui.place(b, 0.5, 1, 71 if i == 0 else -71, -14, 136, 44)
		slot_boxes.append(b)
		slot_labels.append(Ui.fill(Ui.label(b, "", 13, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)) as Label)


# ---------------- touch ----------------
# Several fingers at once: each finger is matched to the button under it when it lands.
# A finger that lands anywhere else turns the view as it slides.

func _role_at(pos: Vector2) -> String:
	var map := [[fire_btn, "fire"], [aim_btn, "aim"], [reload_btn, "reload"], [nade_btn, "nade"],
			[slot_boxes[0], "slot0"], [slot_boxes[1], "slot1"], [pause_btn, "pause"]]
	for pair in map:
		if (pair[0] as Control).get_global_rect().grow(6).has_point(pos):
			return pair[1]
	return "look"


func _input(event: InputEvent) -> void:
	# A finger lifting is always counted, even on the pause screen, so the gun never keeps firing.
	if event is InputEventScreenTouch and not event.pressed:
		if touches.get(event.index, "") == "nade" and nade_aiming:
			nade_aiming = false
			if not (paused or over):
				_throw_grenade()   # let go of the button: throw
		touches.erase(event.index)
		_count_fire()
		if not (paused or over):
			get_viewport().set_input_as_handled()
		return
	if paused or over:
		return
	if event is InputEventScreenTouch:
		var role := _role_at(event.position)
		touches[event.index] = role
		_count_fire()
		_press(role)
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var role: String = touches.get(event.index, "look")
		if role == "look" or role == "fire":   # you can also slide the fire button to aim
			_drag(event.relative)
		get_viewport().set_input_as_handled()


## How many fingers are on the fire button right now.
func _count_fire() -> void:
	fire_held = 0
	for r in touches.values():
		if r == "fire":
			fire_held += 1


func _press(role: String) -> void:
	match role:
		"fire":
			if not weapon().automatic:
				_try_fire()
		"aim":
			aiming = not aiming
			Sfx.play(Sfx.click, 0.5)
		"reload":
			_reload()
		"nade":
			if running and grenades > 0:
				nade_aiming = true   # hold to see where it lands, let go to throw
		"slot0":
			_switch(0)
		"slot1":
			_switch(1)
		"pause":
			_pause()


func _drag(rel: Vector2) -> void:
	if ar:
		return   # with the camera, only the phone moves the view, or the targets would slide off the real world
	var k := Settings.sensitivity / 60.0 * 0.25 * (0.55 if aiming else 1.0)
	yaw -= deg_to_rad(rel.x * k)
	pitch = clampf(pitch - deg_to_rad(rel.y * k), -MAX_PITCH, MAX_PITCH)


func _look(delta: float) -> void:
	if ar:
		_look_ar(delta)
		return
	# Godot gives the gyroscope already turned to match the screen: x right, y up,
	# z out of the screen, the same axes as the camera.
	var g := Input.get_gyroscope()
	if g.length() > GYRO_DEADZONE:
		var base := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		yaw += (base * g).y * delta          # turning around the up axis of the world
		pitch = clampf(pitch + g.x * delta, -MAX_PITCH, MAX_PITCH)
	recoil = lerpf(recoil, 0.0, minf(1.0, delta * 9.0))
	cam.basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch + deg_to_rad(recoil))
	cam.fov = lerpf(cam.fov, AIM_FOV if aiming else HIP_FOV, minf(1.0, delta * 14.0))


func _look_ar(delta: float) -> void:
	if tracker != null and tracker.running:
		var st: String = tracker.status()
		if st.begins_with("error"):
			# ARCore did not start on this phone: go back to the plain camera and the gyroscope
			camera_view.use_plain_camera()
			tracker.queue_free()
			tracker = null
			camera_status = ""
			return
		camera_status = "ثبّت «Google Play Services for AR» من البلاي ستور، ورجع" if st == "install" else ""
	if tracker != null and tracker.running:
		tracker.update(get_viewport().get_visible_rect().size)
		recoil = lerpf(recoil, 0.0, minf(1.0, delta * 9.0))
		ar_zoom = lerpf(ar_zoom, 1.6 if aiming else 1.0, minf(1.0, delta * 14.0))
		var t: Transform3D = ar_world * tracker.pose
		t.basis = t.basis * Basis(Vector3.RIGHT, deg_to_rad(recoil))
		cam.transform = t
		cam.fov = rad_to_deg(2.0 * atan(tan(deg_to_rad(tracker.base_fov) / 2.0) / ar_zoom))
		camera_view.set_zoom(ar_zoom)
		return
	var g := Input.get_gyroscope()
	if g.length() > GYRO_DEADZONE:
		ar_basis = ar_basis * Basis(g.normalized(), g.length() * delta)
	# Gravity tells which way is down: pull the tilt slowly toward it, so it never drifts.
	var grav := Input.get_gravity()
	if grav.length() > 5.0:
		var measured := -grav.normalized()                    # up, seen from the phone
		var predicted := (ar_basis.inverse() * Vector3.UP).normalized()
		var axis := measured.cross(predicted)
		if axis.length() > 0.0001:
			var k := 1.0 if ar_settle < 0.3 else minf(1.0, delta * 2.0)
			ar_basis = ar_basis * Basis(axis.normalized(), measured.angle_to(predicted) * k)
	ar_settle += delta
	ar_basis = ar_basis.orthonormalized()
	recoil = lerpf(recoil, 0.0, minf(1.0, delta * 9.0))
	cam.basis = ar_basis * Basis(Vector3.RIGHT, deg_to_rad(recoil))
	cam.fov = lerpf(cam.fov, AIM_FOV if aiming else HIP_FOV, minf(1.0, delta * 14.0))


# ---------------- round ----------------

func weapon() -> Weapon:
	return weapons[current]


func restart() -> void:
	for t in targets:
		if t.alive:
			t.node.queue_free()
	targets.clear()
	for n in nades:
		n.node.queue_free()
	nades.clear()
	weapons = [Weapon.rifle(), Weapon.pistol()]
	current = 0
	grenades = START_GRENADES
	score = 0
	shots = 0
	hits = 0
	heads = 0
	aiming = false
	yaw = 0.0
	pitch = 0.0
	recoil = 0.0
	over = false
	paused = false
	touches.clear()
	fire_held = 0
	nade_aiming = false
	_shown_slot = -1
	if overlay != null:
		overlay.queue_free()
		overlay = null
	countdown_end = now + 3.0
	running = false


func _process(delta: float) -> void:
	if paused:
		return
	_look(delta)
	if over:
		return
	now += delta

	if not running:
		var left := countdown_end - now
		center_label.text = str(ceili(left)) if left > 0 else ""
		if left <= 0:
			running = true
			round_end = now + ROUND_SECONDS
			next_spawn = now
	else:
		if now >= next_spawn:
			_spawn_target()
		if now >= round_end:
			_end_round()
			return

	for w in weapons:
		w.tick(now)
	var w := weapon()
	if w.mag == 0 and w.start_reload(now):
		Sfx.play(Sfx.reload)   # empty magazine: reload by itself
	if fire_held > 0 and w.automatic:
		_try_fire()

	_update_targets(delta)
	_update_nades(delta)
	_update_nade_marker()
	_update_flashes()

	# gun sways back after each shot, and moves to the middle when aiming
	gun_kick = lerpf(gun_kick, 0.0, minf(1.0, delta * 18.0))
	gun_base = gun_base.lerp(gun_aim if aiming else gun_hip, minf(1.0, delta * 14.0))
	gun.position = gun_base + Vector3(0, 0, gun_kick)
	if muzzle.visible and now > muzzle_until:
		muzzle.visible = false

	_refresh_hud()


func _spawn_target() -> void:
	next_spawn = now + _rng.randf_range(0.7, 1.3)
	targets = targets.filter(func(t): return t.alive)
	if targets.size() >= MAX_TARGETS:
		return
	var node := Node3D.new()
	add_child(node)
	var body := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.25
	cm.height = 1.7
	cm.radial_segments = 12
	cm.rings = 4
	body.mesh = cm
	body.material_override = _mat(Ui.ACCENT)
	body.position = Vector3(0, 0.85, 0)
	body.scale = Vector3(1, 1, 0.7)
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(body)
	_sphere(node, Vector3(0, 1.88, 0), 0.18, _mat(Color("#F2F4F5")))
	var dist := _rng.randf_range(4.0, 9.0) if ar else _rng.randf_range(7.0, 16.0)
	var here := Vector3(cam.global_position.x, 0, cam.global_position.z) if ar else Vector3.ZERO
	var t := {
		"node": node, "center": here, "angle": _rng.randf() * TAU, "radius": dist,
		"speed": _rng.randf_range(-2.2, 2.2) / dist,   # metres per second -> radians per second
		"born": now, "end": now + _rng.randf_range(2.6, 3.6), "alive": true, "rise": 0.01,
	}
	_place_target(t)
	targets.append(t)


func _place_target(t: Dictionary) -> void:
	var a: float = t.angle
	t.node.position = t.get("center", Vector3.ZERO) + Vector3(sin(a), 0, cos(a)) * t.radius
	t.node.rotation.y = a
	t.node.scale = Vector3(1, t.rise, 1)


func _update_targets(delta: float) -> void:
	for t in targets:
		if not t.alive:
			continue
		t.angle += t.speed * delta
		var up := clampf((now - t.born) / RISE_TIME, 0, 1)
		var down := clampf((t.end - now) / RISE_TIME, 0, 1)
		t.rise = maxf(0.01, minf(up, down))
		_place_target(t)
		if now >= t.end:
			t.alive = false
			t.node.queue_free()


func _kill(t: Dictionary, head: bool) -> void:
	if not t.alive:
		return
	t.alive = false
	_flash(t.node.position + Vector3.UP * (1.88 if head else 1.0), 0.1, 0.7, Color.WHITE)
	t.node.queue_free()
	score += 150 if head else 100
	if head:
		heads += 1
	hit_mark_until = now + 0.12
	Settings.vibrate()


func _try_fire() -> void:
	if not running:
		return
	var w := weapon()
	if w.reloading:
		return
	if w.mag == 0:
		if w.reserve == 0:
			Sfx.play(Sfx.empty, 0.6)
		return
	if not w.can_fire(now):
		return
	w.fired(now)
	shots += 1
	Sfx.play(w.sound, 0.8)
	recoil += w.recoil * (0.6 if aiming else 1.0)
	gun_kick = 0.05
	muzzle.visible = true
	muzzle_until = now + 0.04

	var spread := w.spread * (0.2 if aiming else 1.0)
	var b := cam.global_basis
	var dir := -b.z
	dir = dir.rotated(b.y.normalized(), deg_to_rad(_rng.randf_range(-spread, spread)))
	dir = dir.rotated(b.x.normalized(), deg_to_rad(_rng.randf_range(-spread, spread)))
	var from := cam.global_position
	var to := from + dir * 100.0

	var best: Dictionary = {}
	var best_d := INF
	var best_head := false
	for t in targets:
		if not t.alive:
			continue
		var p: Vector3 = t.node.position
		var s: float = t.rise
		var on_head := Geometry3D.segment_intersects_sphere(from, to, p + Vector3(0, 1.88 * s, 0), 0.18)
		if on_head.size() > 0 and from.distance_to(on_head[0]) < best_d:
			best = t
			best_d = from.distance_to(on_head[0])
			best_head = true
		var cp := Geometry3D.get_closest_points_between_segments(from, to,
				p + Vector3(0, 0.25 * s, 0), p + Vector3(0, 1.45 * s, 0))
		if cp[0].distance_to(cp[1]) < 0.25 and from.distance_to(cp[0]) < best_d - 0.3:
			best = t
			best_d = from.distance_to(cp[0])
			best_head = false
	if not best.is_empty():
		hits += 1
		Sfx.play(Sfx.head if best_head else Sfx.hit)
		_kill(best, best_head)


func _reload() -> void:
	if weapon().start_reload(now):
		Sfx.play(Sfx.reload)


func _switch(i: int) -> void:
	if i == current:
		return
	weapon().cancel_reload()
	current = i
	Sfx.play(Sfx.click)


func _nade_start() -> Array:
	var fwd := -cam.global_basis.z.normalized()
	var speed := 6.0 if ar else 11.0   # with the camera you play in a room: a softer throw
	return [cam.global_position + fwd * 0.6, (fwd + Vector3.UP * 0.35).normalized() * speed]


## Where the grenade will first touch the ground.
func _nade_landing() -> Vector3:
	var s := _nade_start()
	var p: Vector3 = s[0]
	var v: Vector3 = s[1]
	for i in 300:
		v.y -= 9.8 * 0.02
		p += v * 0.02
		if p.y <= 0.07:
			return Vector3(p.x, 0.02, p.z)
	return Vector3(p.x, 0.02, p.z)


func _update_nade_marker() -> void:
	if nade_marker == null:
		nade_marker = MeshInstance3D.new()
		var disc := CylinderMesh.new()
		disc.top_radius = 1.0
		disc.bottom_radius = 1.0
		disc.height = 0.02
		disc.radial_segments = 32
		disc.rings = 1
		nade_marker.mesh = disc
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color = Color(1.0, 0.35, 0.3, 0.35)
		m.no_depth_test = true
		nade_marker.material_override = m
		nade_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(nade_marker)
	nade_marker.visible = nade_aiming and grenades > 0
	if nade_marker.visible:
		nade_marker.position = _nade_landing()
		nade_marker.scale = Vector3(blast_radius, 1, blast_radius)


func _throw_grenade() -> void:
	if not running or grenades <= 0:
		return
	grenades -= 1
	var s := _nade_start()
	var node := _sphere(self, s[0], 0.07, _mat(Color("#3E5A3A")))
	nades.append({"node": node, "vel": s[1], "at": now + FUSE})
	Sfx.play(Sfx.click)


func _update_nades(delta: float) -> void:
	for n in nades.duplicate():
		var v: Vector3 = n.vel
		v.y -= 9.8 * delta
		var p: Vector3 = n.node.position + v * delta
		if p.y < 0.07:   # bounce on the ground
			p.y = 0.07
			if v.y < 0:
				v = Vector3(v.x * 0.7, -v.y * 0.35, v.z * 0.7)
			v.x *= 1.0 - minf(1.0, delta * 3.0)
			v.z *= 1.0 - minf(1.0, delta * 3.0)
		n.vel = v
		n.node.position = p
		if now >= n.at:
			for t in targets:
				if t.alive and (t.node.position + Vector3.UP * 0.9).distance_to(p) <= blast_radius:
					_kill(t, false)
			_on_blast(p)
			Sfx.play(Sfx.boom)
			Settings.vibrate()
			_flash(p, 0.15, blast_radius * 0.8, Ui.ACCENT)
			n.node.queue_free()
			nades.erase(n)


## For the room mode: a grenade went off at p.
func _on_blast(_p: Vector3) -> void:
	pass


## A quick ball of light that grows and fades.
func _flash(at: Vector3, from_r: float, to_r: float, color: Color) -> void:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = color
	var node := _sphere(self, at, 1.0, m)
	node.scale = Vector3.ONE * from_r
	flashes.append({"node": node, "mat": m, "start": now, "from": from_r, "to": to_r, "color": color})


func _update_flashes() -> void:
	for f in flashes.duplicate():
		var k: float = (now - f.start) / 0.35
		if k >= 1.0:
			f.node.queue_free()
			flashes.erase(f)
			continue
		f.node.scale = Vector3.ONE * lerpf(f.from, f.to, k)
		var c: Color = f.color.lerp(Color("#FFE2B0"), k)
		c.a = 1.0 - k
		f.mat.albedo_color = c


func _end_round() -> void:
	running = false
	over = true
	for t in targets:
		if t.alive:
			t.node.queue_free()
	targets.clear()
	for a in arrows:
		a.visible = false
	var best := score > (Settings.best_camera if ar else Settings.best_training)
	if best:
		if ar:
			Settings.best_camera = score
		else:
			Settings.best_training = score
		Settings.save()
	center_label.text = ""
	_refresh_hud()
	_show_results(best)


# ---------------- hud refresh ----------------

func _refresh_hud() -> void:
	var left := maxf(0.0, round_end - now) if running else (0.0 if over else ROUND_SECONDS)
	var s := ceili(left)
	time_label.text = "الوقت %d:%02d" % [s / 60, s % 60]
	score_label.text = "النقاط %d" % score

	for i in 2:
		var w := weapons[i]
		slot_labels[i].text = "%s   %d / %d" % [w.name, w.mag, w.reserve]
	if _shown_slot != current:
		_shown_slot = current
		for i in 2:
			slot_boxes[i].add_theme_stylebox_override("panel", _style_slot_on if i == current else _style_slot_off)
			slot_labels[i].add_theme_color_override("font_color", Ui.ACCENT if i == current else Ui.MUTED)
	if _shown_aim != int(aiming):
		_shown_aim = int(aiming)
		aim_btn.add_theme_stylebox_override("panel", _style_aim_on if aiming else _style_aim_off)

	var cw := weapon()
	var status := ""
	if camera_status != "":
		status = camera_status
	elif not running and not over:
		status = "حرّك التيليفون باش تدور · ولا مرّر صبعك على الشاشة"
	elif cw.reloading:
		status = "ريلود..."
	elif cw.mag == 0 and cw.reserve == 0:
		status = "ما بقاش الرصاص: بدّل السلاح"
	status_label.text = status
	nade_label.text = "نيدة ×%d" % grenades

	var marked := now < hit_mark_until
	dot.modulate = Ui.RED if marked else Color.WHITE
	dot.scale = Vector2.ONE * (2.0 if marked else 1.0)
	dot.pivot_offset = dot.size / 2.0

	_update_arrows()


func _update_arrows() -> void:
	var shown := 0
	var vs := get_viewport().get_visible_rect().size
	var half := vs / 2.0
	var inv := cam.global_transform.affine_inverse()
	for t in targets:
		if not t.alive or shown >= arrows.size():
			continue
		var p: Vector3 = t.node.position + Vector3.UP
		if not cam.is_position_behind(p):
			var sp := cam.unproject_position(p)
			if sp.x > vs.x * 0.05 and sp.x < vs.x * 0.95 and sp.y > vs.y * 0.05 and sp.y < vs.y * 0.95:
				continue
		var local := inv * p
		var d := Vector2(local.x, -local.y)
		if d.length_squared() < 0.0001:
			d = Vector2.RIGHT
		d = d.normalized()
		var a := arrows[shown]
		shown += 1
		a.visible = true
		a.position = half + Vector2(d.x * (half.x - 40.0), d.y * (half.y - 40.0))
		a.rotation = d.angle()
	for i in range(shown, arrows.size()):
		arrows[i].visible = false


# ---------------- panels ----------------

func _pause() -> void:
	if over or paused:
		return
	paused = true
	touches.clear()
	fire_held = 0
	nade_aiming = false
	var card := _panel("وقفت اللعب", "", 338 if ar else 230)
	_panel_button(card, 60, "كمّل", Ui.ACCENT, Ui.ON_ACCENT, _resume)
	_panel_button(card, 114, "عاود من الأول", Ui.LINE, Ui.TEXT, restart)
	_panel_button(card, 168, "الرئيسية", Ui.LINE, Ui.TEXT, func(): quit.emit())
	if ar:   # if the camera picture shows sideways or upside down
		_panel_button(card, 222, "الصورة مقلوبة؟ دوّرها", Ui.LINE, Ui.TEXT, func():
			Settings.camera_rotation = (Settings.camera_rotation + 1) % 4
			Settings.save()
			if camera_view != null:
				camera_view.apply_rotation())
		_panel_button(card, 276, "الألوان غالطين؟ بدّلهم", Ui.LINE, Ui.TEXT, func():
			Settings.camera_colors = (Settings.camera_colors + 1) % 3
			Settings.save()
			if camera_view != null:
				camera_view.apply_rotation())


func _resume() -> void:
	paused = false
	if overlay != null:
		overlay.queue_free()
		overlay = null


func _show_results(best: bool) -> void:
	var acc := roundi(100.0 * hits / shots) if shots > 0 else 0
	var card := _panel("رقم جديد!" if best else "كمل الوقت", "النقاط %d" % score)
	var line := Ui.label(card, "ضربات %d من %d   ·   الدقة \u2066%d%%\u2069   ·   في الراس %d" % [hits, shots, acc, heads],
			14, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	Ui.place(line, 0.5, 0, 0, 96, 400, 22)
	Ui.place(Ui.label(card, "أحسن نتيجة %d" % (Settings.best_camera if ar else Settings.best_training), 13, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER),
			0.5, 0, 0, 120, 380, 20)
	_panel_button(card, 150, "عاود", Ui.ACCENT, Ui.ON_ACCENT, restart)
	_panel_button(card, 204, "الرئيسية", Ui.LINE, Ui.TEXT, func(): quit.emit())


func _panel(title: String, big: String, height := 0) -> Control:
	if overlay != null:
		overlay.queue_free()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	hud.add_child(Ui.fill(dim))
	overlay = dim
	var card := Ui.box(dim, Ui.PANEL, 16)
	if height == 0:
		height = 270 if big != "" else 230
	Ui.place(card, 0.5, 0.5, 0, 0, 440, height)
	Ui.place(Ui.label(card, title, 20, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 14 if big != "" else 16, 380, 30)
	if big != "":
		Ui.place(Ui.label(card, big, 32, Ui.ACCENT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 46, 380, 44)
	return card


func _panel_button(card: Control, y: float, text: String, bg: Color, fg: Color, action: Callable) -> void:
	Ui.place(Ui.button(card, text, bg, fg, 16, action), 0.5, 0, 0, y, 300, 46)
