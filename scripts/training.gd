# Training mode: targets that pop up anywhere around you (360 degrees) and slide
# sideways. One round lasts 60 seconds. Same buttons, aim and sensitivity as the real game.
# Without camera: a simple yard. With camera (ar = true): the real world behind the targets.
extends Node3D

signal quit

const ROUND_SECONDS := 60.0
const MAX_TARGETS := 3
const START_GRENADES := 1
const START_RIFLE_SPARE := 60
const START_PISTOL_SPARE := 24
const MAX_GRENADES := 4
const REGEN_AFTER := 10.0      # seconds without damage before health comes back
const REGEN_SPEED := 20.0      # health per second
const NADE_STEP := 1.0 / 60.0  # the grenade's flight is worked out in steps this long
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
var recoil := 0.0   # degrees, goes back to 0 by itself (climbs while you keep firing)
const MAX_RECOIL := 6.0
## a sight from the loot: "", "red_dot" or "holo" (lost when you die). [recoil, spread] multipliers
var sight := ""
var sights_owned: Array[String] = []   # the sights you picked up: choose one with the sight button
const SIGHTS := {"red_dot": [0.7, 0.6], "holo": [0.55, 0.45]}
var last_shot_dir := Vector3.FORWARD   # where the last bullet went
var _last_shot := -10.0
var _shake_until := 0.0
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

## add a few walls and crates (chosen before the round)
var with_obstacles := false
var obstacle_boxes: Array[Dictionary] = []   # {"xform": Transform3D, "half": Vector3}
var loot: Array[Dictionary] = []              # {"node", "pos", "kind", "gone", "aim"}
## true: you can also pick loot up by keeping the cross on it (you cannot walk to it)
var aim_pickup := true

var max_hp := 100.0   # rooms: 400
var hp := 100.0
var alive := true
var last_damage := -100.0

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
var died := false
var _msg := ""
var _msg_until := 0.0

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
var open_btn: Panel
var box_panel: Panel
var box_cards: Array[Panel] = []   # card i shows item box_items[i] of the open box
var box_items: Array[int] = []
var box_close: Panel
var open_box := -1     # the loot box whose panel is open, or -1
var near_box := -1     # the loot box close enough to open, or -1
var health_fill: Panel
var health_label: Label
var hurt: ColorRect
var pause_btn: Panel
var slot_boxes: Array[Panel] = []
var slot_labels: Array[Label] = []
var dot: Panel
var cross: Control
var cross_lines: Array[Panel] = []
var cross_ring: Panel
var cross_state := 0      # rooms: 0 nobody, 1 a player under the cross (red), 2 a stranger (grey)
var hud_root: Control
var mode_label: Label
var sight_btn: Panel
var sight_label: Label
var sight_panel: Panel
var sight_cards: Array[Panel] = []
var sight_choices: Array[String] = []
var arrows: Array[Polygon2D] = []
var overlay: Control
var touches := {}      # finger index -> what it is pressing
var fire_held := 0
var _shown_slot := -1
var _shown_aim := -1

var _mats := {}
var _rng := RandomNumberGenerator.new()
var _style_slot_on := Ui.style(Color(Ui.BG, 0.88), 10, 2, Ui.ACCENT)
var _style_slot_off := Ui.style(Ui.GLASS, 10)
var _style_aim_on := Ui.style(Color(Ui.ACCENT, 0.9), Ui.ROUND, 3, Color.WHITE)
var _style_aim_off := Ui.style(Ui.GLASS, Ui.ROUND, 3, Color.WHITE)


func _ready() -> void:
	_rng.randomize()
	if ar:
		blast_radius = 2.5   # a real place is small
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
	if with_obstacles:
		_build_obstacles(_rng)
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


## Plain walls around you, standing on the floor, 1, 1.5 or 2 m high.
## They stop bullets and grenades. Drawn as one flat box each: light on the phone.
func _build_obstacles(rng: RandomNumberGenerator) -> void:
	for i in 6:
		var a := i * TAU / 6.0 + rng.randf_range(-0.3, 0.3)
		var d := rng.randf_range(2.0, 5.0) if ar else rng.randf_range(5.0, 11.0)
		var height: float = [1.0, 1.5, 2.0][rng.randi_range(0, 2)]
		var size := Vector3(1.6 if ar else 3.2, height, 0.15 if ar else 0.3)
		var b := Node3D.new()
		b.position = Vector3(sin(a) * d, height / 2.0, cos(a) * d)
		b.rotation.y = a + rng.randf_range(-0.4, 0.4)
		add_child(b)
		_block(b, Vector3.ZERO, size, Color("#8D8F8A"))
		obstacle_boxes.append({"xform": b.transform, "half": size / 2.0})


## Distance along the ray to the first obstacle, or INF.
func _obstacle_distance(from: Vector3, dir: Vector3, max_d: float) -> float:
	var best := INF
	for o in obstacle_boxes:
		var inv: Transform3D = o.xform.affine_inverse()
		var a: Vector3 = inv * from
		var b: Vector3 = inv * (from + dir * max_d)
		var box := AABB(-o.half, o.half * 2.0)
		var hit = box.intersects_segment(a, b)
		if hit != null:
			best = minf(best, a.distance_to(hit))
	return best


## Which obstacle the point is inside, or -1.
func _inside_obstacle(p: Vector3, pad := 0.0) -> int:
	for i in obstacle_boxes.size():
		var o: Dictionary = obstacle_boxes[i]
		var l: Vector3 = o.xform.affine_inverse() * p
		var h: Vector3 = o.half + Vector3.ONE * pad
		if absf(l.x) <= h.x and absf(l.y) <= h.y and absf(l.z) <= h.z:
			return i
	return -1


## What a box can hold: name, a line about it, how many.
const ITEMS := {
	"rifle_ammo": ["ذخيرة البندقية", "للبندقية", 30],
	"pistol_ammo": ["ذخيرة المسدس", "للمسدس", 12],
	"nade": ["قنبلة", "ارمِها لتنفجر", 1],
	"red_dot": ["نقطة حمراء", "تصويب أدق", 1],
	"holo": ["منظار هولو", "أدق وارتداد أقل", 1],
}
const OPEN_DISTANCE := 1.0    # with ARCore: walk this close to a box to open it (m)


## Small loot boxes on the ground, with ammo, a grenade, or both.
func _build_loot(rng: RandomNumberGenerator) -> void:
	var font := load("res://fonts/Almarai-Bold.ttf")
	var big := 1.0 if ar else 2.2   # in the yard they are far: make them bigger
	for i in 10:
		var a := i * TAU / 10.0 + rng.randf_range(-0.25, 0.25)
		var d := rng.randf_range(1.5, 6.0) if ar else rng.randf_range(3.0, 12.0)
		var pos := Vector3(sin(a) * d, 0.0, cos(a) * d)
		for k in 5:   # not inside a wall
			if _inside_obstacle(pos + Vector3(0, 0.1, 0), 0.3) < 0:
				break
			pos *= 0.8
		var items := []
		match rng.randi_range(0, 2):
			0:
				items = [["rifle_ammo", 30], ["pistol_ammo", 12]]
			1:
				items = [["nade", 1]]
			_:
				items = [["rifle_ammo", 30], ["pistol_ammo", 12], ["nade", 1]]
		var extra := rng.randf()   # some boxes also hold a sight
		if extra < 0.25:
			items.append(["red_dot", 1])
		elif extra < 0.35:
			items.append(["holo", 1])
		var node := Node3D.new()
		node.position = pos
		node.rotation.y = rng.randf() * TAU
		node.scale = Vector3.ONE * big
		add_child(node)
		# a small box, 25 x 15 x 15 cm, with an orange band
		_block(node, Vector3(0, 0.075, 0), Vector3(0.25, 0.15, 0.15), Color("#556B3A"))
		_block(node, Vector3(0, 0.152, 0), Vector3(0.255, 0.012, 0.155), Color("#46582F"))
		_block(node, Vector3(0, 0.075, 0), Vector3(0.04, 0.152, 0.152), Ui.ACCENT)
		var tag := Label3D.new()
		tag.text = "إمدادات"
		tag.font = font
		tag.font_size = 40
		tag.pixel_size = 0.0035
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.no_depth_test = true
		tag.modulate = Color.WHITE
		tag.outline_size = 8
		tag.position = Vector3(0, 0.28, 0)
		node.add_child(tag)
		var list := []
		for it in items:
			list.append({"kind": it[0], "count": it[1], "gone": false})
		loot.append({"node": node, "pos": pos, "items": list, "gone": false, "big": big})


## A new round: fresh loot (the room builds its own from the shared seed).
func _reset_loot() -> void:
	_close_box()
	for l in loot:
		l.node.queue_free()
	loot.clear()
	_build_loot(_rng)


## Which box is close enough to open: walk to it with ARCore, or (where you
## cannot walk) put the cross on it.
func _check_loot(_delta: float) -> void:
	near_box = -1
	if alive and running:
		var walking: bool = ar and tracker != null and tracker.running and tracker.tracking
		var eye := cam.global_position
		var fwd := -cam.global_basis.z.normalized()
		var best := INF
		for i in loot.size():
			var l: Dictionary = loot[i]
			if l.gone:
				continue
			var c: Vector3 = l.pos + Vector3(0, 0.075 * l.big, 0)
			if walking:
				var flat := Vector2(eye.x - c.x, eye.z - c.z).length()
				if flat <= OPEN_DISTANCE and flat < best:
					best = flat
					near_box = i
			elif aim_pickup:
				var along := (c - eye).dot(fwd)
				var off := (eye + fwd * along).distance_to(c)
				if along > 0.0 and along < 16.0 and off < 0.3 * l.big + along * 0.02 and along < best:
					best = along
					near_box = i
	if open_box >= 0:
		var l: Dictionary = loot[open_box]
		var walking: bool = ar and tracker != null and tracker.running and tracker.tracking
		var far := walking and Vector2(cam.global_position.x - l.pos.x, cam.global_position.z - l.pos.z).length() > OPEN_DISTANCE + 0.5
		if l.gone or far or not alive or not running:
			_close_box()   # walked away, or nothing left
	open_btn.visible = near_box >= 0 and open_box < 0


func _open_box(i: int) -> void:
	if i < 0 or i >= loot.size() or loot[i].gone:
		return
	open_box = i
	Sfx.play(Sfx.click, 0.5)
	_refresh_box_panel()


func _close_box() -> void:
	open_box = -1
	if box_panel != null:
		box_panel.visible = false


## The panel: one card per thing in the box. Tap a card to take it.
func _refresh_box_panel() -> void:
	for c in box_panel.get_children():
		c.queue_free()
	box_cards.clear()
	box_items.clear()
	if open_box < 0:
		box_panel.visible = false
		return
	box_panel.visible = true
	Ui.place(Ui.title(box_panel, "صندوق إمدادات", 16, Ui.TEXT), 1, 0, -16, 8, 200, 28)
	Ui.place(Ui.label(box_panel, "اضغط على عنصر لأخذه", 12, Ui.MUTED), 1, 0, -90, 8, 220, 28)
	box_close = Ui.box(box_panel, Color(1, 1, 1, 0.14), Ui.ROUND)
	Ui.place(box_close, 0, 0, 10, 6, 32, 32)
	Ui.fill(Ui.label(box_close, "✕", 16, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
	var items: Array = loot[open_box].items
	var n := 0
	for k in items.size():
		var it: Dictionary = items[k]
		if it.gone:
			continue
		var info: Array = ITEMS[it.kind]
		var card := Ui.box(box_panel, Color(0.86, 0.88, 0.9, 0.92), 6)
		Ui.place(card, 1, 0, -10 - (n % 3) * 142, 46 + (n / 3) * 70, 136, 64)
		# a little drawing of the thing, on the right
		var pic := Control.new()
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(pic)
		Ui.place(pic, 1, 0.5, -6, 0, 44, 44)
		if it.kind == "nade":
			Ui.place(Ui.box(pic, Color("#3E5A3A"), Ui.ROUND), 0.5, 0.5, 0, 3, 30, 30)
			Ui.place(Ui.box(pic, Color("#2B2E31"), 3), 0.5, 0.5, 0, -14, 12, 8)
		elif it.kind == "red_dot" or it.kind == "holo":
			Ui.place(Ui.box(pic, Color("#2B2E31"), 5), 0.5, 0.5, 0, 0, 40, 30)
			if it.kind == "holo":
				Ui.place(Ui.box(pic, Color(0, 0, 0, 0), Ui.ROUND, 2, Ui.LASER), 0.5, 0.5, 0, 0, 20, 20)
			Ui.place(Ui.box(pic, Ui.RED, Ui.ROUND), 0.5, 0.5, 0, 0, 6, 6)
		else:
			Ui.place(Ui.box(pic, Color("#556B3A"), 4), 0.5, 0.5, 0, 0, 40, 26)
			Ui.place(Ui.box(pic, Ui.ACCENT, 1), 0.5, 0.5, 0, 0, 6, 26)
			if it.kind == "pistol_ammo":
				Ui.place(Ui.box(pic, Color("#C9A24A"), 2), 0.5, 0.5, 12, -6, 8, 8)
		Ui.place(Ui.label(card, info[0], 13, Color("#15191D")), 1, 0, -54, 6, 80, 20)
		Ui.place(Ui.label(card, info[1], 10, Color("#4A535C")), 1, 0, -54, 24, 80, 18)
		Ui.place(Ui.title(card, str(it.count), 15, Color("#15191D"), HORIZONTAL_ALIGNMENT_LEFT), 0, 1, 6, -4, 40, 22)
		box_cards.append(card)
		box_items.append(k)
		n += 1
	box_panel.offset_bottom = box_panel.offset_top + 52 + ceili(n / 3.0) * 70


## Take thing k out of box i (the room asks the room maker first).
func _take_item(i: int, k: int) -> void:
	var it: Dictionary = loot[i].items[k]
	if it.gone:
		return
	if it.kind == "nade" and grenades >= MAX_GRENADES:
		_say("لديك %d قنابل، لا يمكنك حمل المزيد" % MAX_GRENADES)
		return
	_item_taken(i, k)
	_give_item(it.kind, it.count)


## Thing k of box i is gone (whoever took it).
func _item_taken(i: int, k: int) -> void:
	var l: Dictionary = loot[i]
	l.items[k].gone = true
	var left := 0
	for it in l.items:
		if not it.gone:
			left += 1
	if left == 0:
		l.gone = true
		l.node.visible = false
	if open_box == i:
		_refresh_box_panel()


func _give_item(kind: String, count: int) -> void:
	Sfx.play(Sfx.reload)
	match kind:
		"rifle_ammo":
			weapons[0].reserve += count
		"pistol_ammo":
			weapons[1].reserve += count
		"nade":
			grenades = mini(MAX_GRENADES, grenades + count)
		"red_dot", "holo":
			if not sights_owned.has(kind):
				sights_owned.append(kind)
			if sight == "":
				sight = kind   # the first one goes on by itself; change it with the sight button
	_say("حصلت على " + ITEMS[kind][0])


func _hurt(damage: float) -> void:
	hp = maxf(0.0, hp - damage)
	last_damage = now
	hurt.color.a = 0.45
	Sfx.play(Sfx.hit, 0.7)
	Settings.vibrate()


func _say(text: String) -> void:
	_msg = text
	_msg_until = now + 2.0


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
	return Ui.fill(Ui.title(bg, "", 15, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)) as Label


func _build_hud() -> void:
	hud = CanvasLayer.new()
	add_child(hud)
	var root := Control.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(Ui.fill(root))
	hud_root = root

	# crosshair (with the camera it climbs with the recoil)
	cross = Control.new()
	cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(cross)
	Ui.place(cross, 0.5, 0.5, 0, 0, 40, 40)
	cross_ring = Ui.box(cross, Color(0, 0, 0, 0), Ui.ROUND, 2, Color.WHITE)
	Ui.place(cross_ring, 0.5, 0.5, 0, 0, 30, 30)
	cross_ring.visible = false
	dot = Ui.box(cross, Color.WHITE, Ui.ROUND)
	Ui.place(dot, 0.5, 0.5, 0, 0, 5, 5)
	for p in [Vector4(0, 12, 2.5, 9), Vector4(0, -12, 2.5, 9), Vector4(12, 0, 9, 2.5), Vector4(-12, 0, 9, 2.5)]:
		var line := Ui.box(cross, Color.WHITE, 2)
		Ui.place(line, 0.5, 0.5, p.x, p.y, p.z, p.w)
		cross_lines.append(line)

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
	center_label = Ui.title(root, "", 44, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	Ui.place(center_label, 0.5, 0.5, 0, -60, 400, 60)
	status_label = Ui.label(root, "", 15, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	Ui.place(status_label, 0.5, 0.5, 0, 44, 500, 24)

	pause_btn = Ui.box(root, Ui.GLASS, 10)
	Ui.place(pause_btn, 1, 0, -16, 10, 44, 44)
	Ui.fill(Ui.label(pause_btn, "II", 16, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
	var tag := Ui.box(root, Ui.GLASS, 8)
	Ui.place(tag, 0, 0, 16, 10, 70, 26)
	mode_label = Ui.fill(Ui.label(tag, "كاميرا" if ar else "التدريب", 13, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)) as Label

	# health, top left
	var hbg := Ui.box(root, Ui.GLASS, 8)
	Ui.place(hbg, 0, 0, 96, 10, 170, 26)
	health_fill = Ui.box(hbg, Ui.GREEN, 6)
	Ui.place(health_fill, 0, 0.5, 3, 0, 164, 20)
	health_label = Ui.fill(Ui.title(hbg, "", 13, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)) as Label
	hurt = ColorRect.new()
	hurt.color = Color(1, 0.1, 0.1, 0)
	hurt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(Ui.fill(hurt))
	root.move_child(hurt, 0)

	# the game buttons sit where the player put them (settings, controls)
	var alpha := Settings.button_opacity / 100.0
	aim_btn = _round_button(root, Ui.GLASS, 3, Color.WHITE, 0, 0, 0, 0, 88, "تصويب", 17)
	fire_btn = _round_button(root, Color(1.0, 0.35, 0.3, 0.85), 3, Color.WHITE, 0, 0, 0, 0, 88)
	Ui.place(Ui.box(fire_btn, Color.WHITE, Ui.ROUND), 0.5, 0.5, 0, 0, 16, 16)
	reload_btn = _round_button(root, Ui.GLASS, 2, Color(1, 1, 1, 0.7), 0, 0, 0, 0, 50, "تلقيم")
	nade_btn = _round_button(root, Ui.GLASS, 2, Color(1, 1, 1, 0.7), 0, 0, 0, 0, 50)
	nade_label = Ui.fill(Ui.title(nade_btn, "", 11, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)) as Label
	open_btn = _round_button(root, Color(0.3, 0.76, 0.54, 0.9), 3, Color.WHITE, 0, 0, 0, 0, 64, "فتح", 15)
	open_btn.visible = false
	for pair in [[aim_btn, "aim"], [fire_btn, "fire"], [reload_btn, "reload"], [nade_btn, "nade"], [open_btn, "open"]]:
		Settings.lay(pair[0], pair[1])
		pair[0].modulate.a = alpha
	for i in 2:
		var b := Ui.box(root, Ui.GLASS, 10)
		Settings.lay(b, "slot%d" % i)
		b.modulate.a = alpha
		slot_boxes.append(b)
		slot_labels.append(Ui.fill(Ui.title(b, "", 13, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)) as Label)

	# the sight button: opens the list of sights you have, to fit one or change it
	sight_btn = Ui.box(root, Ui.GLASS, 10)
	Settings.lay(sight_btn, "sight")
	sight_btn.modulate.a = alpha
	sight_label = Ui.fill(Ui.title(sight_btn, "المنظار", 12, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)) as Label
	sight_btn.visible = false
	sight_panel = Ui.box(root, Color(Ui.BG, 0.9), 12)
	Ui.place(sight_panel, 0.5, 0.5, 0, 6, 444, 130)
	sight_panel.visible = false

	# the open box: a panel in the middle with what is inside
	box_panel = Ui.box(root, Color(Ui.BG, 0.86), 12)
	Ui.place(box_panel, 0.5, 0.5, 0, 6, 444, 190)
	box_panel.visible = false


# ---------------- touch ----------------
# Several fingers at once: each finger is matched to the button under it when it lands.
# A finger that lands anywhere else turns the view as it slides.

func _role_at(pos: Vector2) -> String:
	if sight_panel.visible:
		for i in sight_cards.size():
			if sight_cards[i].get_global_rect().has_point(pos):
				return "sightcard%d" % i
		return "sightclose"   # a tap anywhere else closes the list
	if box_panel.visible:
		if box_close.get_global_rect().grow(8).has_point(pos):
			return "close"
		for i in box_cards.size():
			if box_cards[i].get_global_rect().has_point(pos):
				return "card%d" % i
		if box_panel.get_global_rect().has_point(pos):
			return "none"
	if open_btn.visible and open_btn.get_global_rect().grow(6).has_point(pos):
		return "open"
	var map := [[fire_btn, "fire"], [aim_btn, "aim"], [reload_btn, "reload"], [nade_btn, "nade"],
			[slot_boxes[0], "slot0"], [slot_boxes[1], "slot1"], [pause_btn, "pause"], [sight_btn, "sight"]]
	if not sight_btn.visible:
		map.pop_back()
	for pair in map:
		if (pair[0] as Control).get_global_rect().grow(6).has_point(pos):
			return pair[1]
	return "look"


func _input(event: InputEvent) -> void:
	# A finger lifting is always counted, even on the pause screen, so the gun never keeps firing.
	if event is InputEventScreenTouch and not event.pressed:
		if touches.get(event.index, "") == "aim" and Settings.aim_hold:
			touches.erase(event.index)
			if not touches.values().has("aim"):
				aiming = false   # finger off the aim button: back to normal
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
		if role == "look" or role == "fire" or role == "nade":   # slide the fire or grenade button to aim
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
			aiming = true if Settings.aim_hold else not aiming
			Sfx.play(Sfx.click, 0.5)
		"open":
			_open_box(near_box)
		"close":
			_close_box()
		"reload":
			_reload()
		"nade":
			if running and alive and grenades > 0:
				nade_aiming = true   # hold to see where it lands, let go to throw
			elif running and grenades == 0:
				_say("لا توجد قنابل: ابحث عنها على الأرض")
		"slot0":
			_switch(0)
		var r when r.begins_with("card"):
			_take_item(open_box, box_items[int(r.substr(4))])
		"sight":
			_open_sights()
		"sightclose":
			sight_panel.visible = false
		var r when r.begins_with("sightcard"):
			sight = sight_choices[int(r.substr(9))]
			sight_panel.visible = false
			Sfx.play(Sfx.reload, 0.6)
			_say("تم تركيب " + ITEMS[sight][0] if sight != "" else "بدون منظار")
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
	_recoil_back(delta)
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
		camera_status = "ثبّت «Google Play Services for AR» من متجر Play ثم عُد" if st == "install" else ""
	if tracker != null and tracker.running:
		tracker.update(get_viewport().get_visible_rect().size)
		_recoil_back(delta)
		ar_zoom = lerpf(ar_zoom, 1.6 if aiming else 1.0, minf(1.0, delta * 14.0))
		cam.transform = ar_world * tracker.pose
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
	_recoil_back(delta)
	cam.basis = ar_basis
	cam.fov = lerpf(cam.fov, AIM_FOV if aiming else HIP_FOV, minf(1.0, delta * 14.0))


## The kick goes back down once you stop firing for a moment (so it climbs while you hold).
func _recoil_back(delta: float) -> void:
	if now - _last_shot > 0.12:
		recoil = lerpf(recoil, 0.0, minf(1.0, delta * 7.0))


## How far above the middle the cross is, in pixels (camera modes: the recoil moves it).
func aim_offset() -> float:
	if not ar or recoil <= 0.01:
		return 0.0
	var h := get_viewport().get_visible_rect().size.y
	var focal := h / 2.0 / tan(deg_to_rad(cam.fov) / 2.0)
	return tan(deg_to_rad(recoil)) * focal


## Where the cross is on the screen, 0..1.
func aim_point() -> Vector2:
	var h := get_viewport().get_visible_rect().size.y
	return Vector2(0.5, 0.5 - aim_offset() / h)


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
	weapons[0].reserve = START_RIFLE_SPARE
	weapons[1].reserve = START_PISTOL_SPARE
	current = 0
	grenades = START_GRENADES
	hp = max_hp
	alive = true
	died = false
	last_damage = -100.0
	_msg_until = 0.0
	score = 0
	shots = 0
	hits = 0
	heads = 0
	aiming = false
	yaw = 0.0
	pitch = 0.0
	recoil = 0.0
	sight = ""
	sights_owned.clear()
	if sight_panel != null:
		sight_panel.visible = false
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
	_reset_loot()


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
	if died:
		_end_round()
		return
	_update_nades()
	_update_nade_marker()
	_update_flashes()
	# health comes back by itself after 10 seconds without damage
	if alive and hp < max_hp and now - last_damage >= REGEN_AFTER:
		hp = minf(max_hp, hp + REGEN_SPEED * max_hp / 100.0 * delta)
	hurt.color.a = maxf(0.0, hurt.color.a - delta * 1.5)
	_check_loot(delta)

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
	var shooter := _rng.randf() < 0.4   # some of them shoot back
	if shooter:
		_block(node, Vector3(0.28, 1.2, -0.25), Vector3(0.06, 0.08, 0.45), Color("#2B2E31"))
	var dist := _rng.randf_range(4.0, 9.0) if ar else _rng.randf_range(7.0, 16.0)
	var here := Vector3(cam.global_position.x, 0, cam.global_position.z) if ar else Vector3.ZERO
	var t := {
		"node": node, "center": here, "angle": _rng.randf() * TAU, "radius": dist,
		"speed": _rng.randf_range(-2.2, 2.2) / dist,   # metres per second -> radians per second
		"born": now, "end": now + _rng.randf_range(2.6, 3.6), "alive": true, "rise": 0.01,
		"shoot_at": now + _rng.randf_range(1.0, 2.2) if shooter else INF,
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
		if now >= t.shoot_at and alive:
			t.shoot_at = INF
			_target_shoots(t)
		if now >= t.end:
			t.alive = false
			t.node.queue_free()


## A target fires at you: it can miss, and walls and crates protect you.
func _target_shoots(t: Dictionary) -> void:
	var gun_at: Vector3 = t.node.global_transform * Vector3(0.28, 1.2, -0.5)
	_flash(gun_at, 0.05, 0.25, Ui.ACCENT)
	Sfx.play(Sfx.pistol, 0.35)
	var eye := cam.global_position
	var d := gun_at.distance_to(eye)
	if _obstacle_distance(gun_at, (eye - gun_at).normalized(), d) < d:
		return   # you are behind cover
	if _rng.randf() < 0.3:
		_hurt(10)
		if hp <= 0.0:
			alive = false
			died = true   # the round ends on the next frame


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
	var sm: Array = SIGHTS.get(sight, [1.0, 1.0])
	var b := cam.global_basis
	var dir := -b.z
	if ar and recoil > 0.0:
		dir = dir.rotated(b.x.normalized(), deg_to_rad(recoil))   # the cross has climbed: so has the bullet
	recoil = minf(MAX_RECOIL, recoil + w.recoil * (0.6 if aiming else 1.0) * sm[0])
	_last_shot = now
	gun_kick = 0.05
	muzzle.visible = true
	muzzle_until = now + 0.04
	if Settings.shake:
		_shake_until = now + 0.07

	var spread: float = w.spread * (0.2 if aiming else 1.0) * sm[1]
	dir = dir.rotated(b.y.normalized(), deg_to_rad(_rng.randf_range(-spread, spread)))
	dir = dir.rotated(b.x.normalized(), deg_to_rad(_rng.randf_range(-spread, spread)))
	last_shot_dir = dir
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
	if not best.is_empty() and _obstacle_distance(from, dir, best_d) < best_d:
		best = {}   # the bullet hit a wall or a crate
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
	var speed := 6.0 if ar else 12.0   # with the camera you play in a room: a softer throw
	# thrown a bit upward from where you look; look higher to throw farther
	var dir := (fwd + Vector3.UP * 0.3).normalized()
	return [cam.global_position + fwd * 0.4 - Vector3(0, 0.1, 0), dir * speed]


## The whole flight, one point per NADE_STEP, until it goes off: it bounces on the
## ground and on walls and crates, rolls a little, then stops.
func _nade_path() -> PackedVector3Array:
	var s := _nade_start()
	var p: Vector3 = s[0]
	var v: Vector3 = s[1]
	var pts := PackedVector3Array([p])
	var dt := NADE_STEP
	for i in int(FUSE / dt):
		v.y -= 9.8 * dt
		var np := p + v * dt
		if np.y < 0.07:   # the ground
			np.y = 0.07
			if v.y < 0.0:
				v = Vector3(v.x * 0.6, -v.y * 0.3, v.z * 0.6)
				if v.y < 0.8:
					v.y = 0.0
			var f := 1.0 - minf(1.0, dt * 4.0)   # rolling slows it down
			v.x *= f
			v.z *= f
		var hit := _inside_obstacle(np, 0.07)
		if hit >= 0:   # a wall or a crate: bounce back off the side it hit
			var o: Dictionary = obstacle_boxes[hit]
			var lp: Vector3 = o.xform.affine_inverse() * p
			var lv: Vector3 = o.xform.basis.inverse() * v
			var h: Vector3 = o.half + Vector3.ONE * 0.07
			for ax in 3:
				if absf(lp[ax]) >= h[ax]:
					lv[ax] = -lv[ax] * 0.4
				else:
					lv[ax] *= 0.7
			v = o.xform.basis * lv
			np = p
		p = np
		pts.append(p)
	return pts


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
		m.albedo_color = Color(1.0, 0.25, 0.2, 0.75)
		m.no_depth_test = true
		nade_marker.material_override = m
		nade_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(nade_marker)
	var show := nade_aiming and grenades > 0 and alive
	nade_marker.visible = show
	if not show:
		return
	var path := _nade_path()
	var end := path[path.size() - 1]
	nade_marker.position = Vector3(end.x, 0.02, end.z)
	# a small spot, only where it lands (the blast is bigger)
	var r := 0.18 if ar else 0.45
	nade_marker.scale = Vector3(r, 1, r)


func _throw_grenade() -> void:
	if not running or grenades <= 0 or not alive:
		return
	grenades -= 1
	var path := _nade_path()
	var node := _sphere(self, path[0], 0.07, _mat(Color("#3E5A3A")))
	nades.append({"node": node, "path": path, "start": now})
	Sfx.play(Sfx.click)


## Each grenade follows the path that was shown, so it goes off right on the red circle.
func _update_nades() -> void:
	for n in nades.duplicate():
		var path: PackedVector3Array = n.path
		var i := mini(int((now - n.start) / NADE_STEP), path.size() - 1)
		n.node.position = path[i]
		if now - n.start >= FUSE:
			var p: Vector3 = path[path.size() - 1]
			if not n.get("remote", false):   # another player's grenade: they count its harm
				for t in targets:
					if t.alive and (t.node.position + Vector3.UP * 0.9).distance_to(p) <= blast_radius:
						_kill(t, false)
				_on_blast(p)
				Settings.vibrate()
			Sfx.play(Sfx.boom)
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
	nade_aiming = false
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
		status = "حرّك الهاتف للالتفاف · أو مرّر إصبعك على الشاشة"
	elif now < _msg_until:
		status = _msg
	elif cw.reloading:
		status = "جارٍ التلقيم..."
	elif cw.mag == 0 and cw.reserve == 0:
		status = "نفدت الذخيرة: بدّل السلاح"
	elif hp < max_hp and now - last_damage < REGEN_AFTER:
		status = "تتعافى الصحة بعد %d ثوانٍ" % ceili(REGEN_AFTER - (now - last_damage))
	status_label.text = status
	nade_label.text = ("ارمِ!" if nade_aiming else "قنبلة ×%d" % grenades)
	health_fill.size.x = 164.0 * hp / max_hp
	health_fill.add_theme_stylebox_override("panel", Ui.style(Ui.GREEN if hp > 0.35 * max_hp else Ui.RED, 6))
	sight_btn.visible = not sights_owned.is_empty()
	sight_label.text = "المنظار" if sight == "" else ITEMS[sight][0]
	health_label.text = "الصحة %d" % int(hp)

	_refresh_cross()

	_update_arrows()


## The list of your sights (like the attachments menu): tap one to fit it.
func _open_sights() -> void:
	if sight_panel.visible:
		sight_panel.visible = false
		return
	_close_box()
	for c in sight_panel.get_children():
		c.queue_free()
	sight_cards.clear()
	sight_choices.clear()
	Ui.place(Ui.title(sight_panel, "المنظار", 16, Ui.TEXT), 1, 0, -16, 8, 200, 28)
	Ui.place(Ui.label(sight_panel, "اختر ما تركّبه على السلاح", 12, Ui.MUTED), 1, 0, -100, 8, 220, 28)
	var choices: Array[String] = [""]
	choices.append_array(sights_owned)
	for n in choices.size():
		var k: String = choices[n]
		var on := k == sight
		var card := Ui.box(sight_panel, Color(0.86, 0.88, 0.9, 0.92) if not on else Color(Ui.ACCENT, 0.95), 6, 2 if on else 0, Color.WHITE)
		Ui.place(card, 1, 0, -10 - n * 142, 46, 136, 64)
		var pic := Control.new()
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(pic)
		Ui.place(pic, 1, 0.5, -6, 0, 44, 44)
		Ui.place(Ui.box(pic, Color("#2B2E31"), 5), 0.5, 0.5, 0, 0, 40, 30)
		if k == "holo":
			Ui.place(Ui.box(pic, Color(0, 0, 0, 0), Ui.ROUND, 2, Ui.LASER), 0.5, 0.5, 0, 0, 20, 20)
		if k != "":
			Ui.place(Ui.box(pic, Ui.RED, Ui.ROUND), 0.5, 0.5, 0, 0, 6, 6)
		var dark := Color("#15191D")
		Ui.place(Ui.label(card, "بدون منظار" if k == "" else ITEMS[k][0], 13, dark), 1, 0, -54, 6, 80, 20)
		Ui.place(Ui.label(card, "مركّب" if on else ("التصويب العادي" if k == "" else ITEMS[k][1]), 10, Color("#4A535C")), 1, 0, -54, 26, 80, 18)
		sight_cards.append(card)
		sight_choices.append(k)
	sight_panel.visible = true


## The cross: where it is (recoil), how it looks (sight), its color (rooms: who is under it).
func _refresh_cross() -> void:
	var off := aim_offset()
	cross.offset_top = -20.0 - off
	cross.offset_bottom = 20.0 - off
	var col: Color = [Color.WHITE, Ui.RED, Color(0.6, 0.6, 0.6)][cross_state]
	for l in cross_lines:
		l.visible = sight != "red_dot"
		l.modulate = col
	cross_ring.visible = sight == "holo" or (sight == "red_dot" and cross_state != 0)
	cross_ring.modulate = Ui.LASER if sight == "holo" and cross_state == 0 else col
	var marked := now < hit_mark_until
	dot.modulate = Ui.RED if marked or sight == "red_dot" else col
	dot.scale = Vector2.ONE * (2.0 if marked else (1.5 if sight == "red_dot" else 1.0))
	dot.pivot_offset = dot.size / 2.0
	# a small shake of the screen with each shot (settings)
	hud_root.position = Vector2(randf_range(-3, 3), randf_range(-3, 3)) if now < _shake_until else Vector2.ZERO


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
	if Settings.aim_hold:
		aiming = false
	_close_box()
	var card := _panel("اللعبة متوقفة", "", 338 if ar else 230)
	_panel_button(card, 60, "متابعة", Ui.ACCENT, Ui.ON_ACCENT, _resume)
	_panel_button(card, 114, "إعادة من البداية", Ui.LINE, Ui.TEXT, restart)
	_panel_button(card, 168, "القائمة الرئيسية", Ui.LINE, Ui.TEXT, func(): quit.emit())
	if ar:   # if the camera picture shows sideways or upside down
		_panel_button(card, 222, "الصورة مقلوبة؟ قم بتدويرها", Ui.LINE, Ui.TEXT, func():
			Settings.camera_rotation = (Settings.camera_rotation + 1) % 4
			Settings.save()
			if camera_view != null:
				camera_view.apply_rotation())
		_panel_button(card, 276, "الألوان غير صحيحة؟ بدّلها", Ui.LINE, Ui.TEXT, func():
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
	var title := "رقم قياسي جديد!" if best else ("تم إقصاؤك!" if died else "انتهى الوقت")
	var card := _panel(title, "النقاط %d" % score)
	var line := Ui.label(card, "الإصابات %d من %d   ·   الدقة \u2066%d%%\u2069   ·   في الرأس %d" % [hits, shots, acc, heads],
			14, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	Ui.place(line, 0.5, 0, 0, 96, 400, 22)
	Ui.place(Ui.label(card, "أفضل نتيجة %d" % (Settings.best_camera if ar else Settings.best_training), 13, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER),
			0.5, 0, 0, 120, 380, 20)
	_panel_button(card, 150, "إعادة", Ui.ACCENT, Ui.ON_ACCENT, restart)
	_panel_button(card, 204, "القائمة الرئيسية", Ui.LINE, Ui.TEXT, func(): quit.emit())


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
	Ui.place(Ui.title(card, title, 22, Ui.TEXT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 14 if big != "" else 16, 380, 30)
	if big != "":
		Ui.place(Ui.title(card, big, 34, Ui.ACCENT, HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 46, 380, 44)
	return card


func _panel_button(card: Control, y: float, text: String, bg: Color, fg: Color, action: Callable) -> void:
	Ui.place(Ui.button(card, text, bg, fg, 16, action), 0.5, 0, 0, y, 300, 46)
