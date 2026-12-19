# A room match: the camera shows the real room, your friends are real people.
# ARCore says where each phone is; the phones share it, and the game builds a
# stick man around each phone: that is what your shots hit.
# Before the start, everyone stands together, so all phones agree where things are;
# the compass agrees which way is north.
extends "res://scripts/training.gd"

signal leave_room

const COUNTDOWN := 6.0
const REGEN_AFTER := 10.0      # seconds without damage before health comes back
const REGEN_SPEED := 20.0      # health per second
const PICKUP_DISTANCE := 0.4   # bring the camera this close to the loot (m)
const HEAD_RADIUS := 0.17
const BODY_RADIUS := 0.28

var info: Dictionary
var my_team := 0
var hp := 100.0
var alive := true
var last_damage := -100.0
var _sent_hp := 100
var _state_next := 0.0
var _pose_next := 0.0

var others := {}        # id -> {"pos", "yaw", "node", "parts", "team"}
var obstacle_boxes: Array[Dictionary] = []   # {"xform": Transform3D, "half": Vector3}
var loot: Array[Dictionary] = []              # {"node", "pos", "kind", "gone"}

var _align_sin := 0.0
var _align_cos := 0.0
var _align_start := Vector3.ZERO
var _aligned := false

var health_fill: Panel
var health_label: Label
var hurt: ColorRect
var _msg := ""
var _msg_until := 0.0


func _ready() -> void:
	ar = true
	super._ready()
	blast_radius = 2.5
	my_team = int(info.players.get(Net.my_id(), {"team": 0}).team)
	for id in info.players:
		if id != Net.my_id():
			_add_other(id, int(info.players[id].team))
	var rng := RandomNumberGenerator.new()
	rng.seed = int(info.seed)
	if info.get("obstacles", false):
		_build_obstacles(rng)
	_build_loot(rng)
	_build_health()
	Net.hit_received.connect(_on_hit)
	Net.pose_received.connect(_on_pose)
	Net.state_changed.connect(func(_id): _refresh_others())
	Net.loot_gone.connect(_on_loot_gone)
	Net.match_ended.connect(_on_match_end)


func restart() -> void:
	super.restart()
	countdown_end = now + COUNTDOWN
	grenades = 1
	weapons[0].reserve = 60
	weapons[1].reserve = 24


# ---------------- the world, shared by all phones ----------------

func _build_obstacles(rng: RandomNumberGenerator) -> void:
	for i in 6:
		var a := i * TAU / 6.0 + rng.randf_range(-0.3, 0.3)
		var d := rng.randf_range(2.0, 5.0)
		var wall := i % 2 == 0
		var size := Vector3(1.6, 1.0, 0.2) if wall else Vector3(0.8, 0.8, 0.8)
		var b := Node3D.new()
		b.position = Vector3(sin(a) * d, size.y / 2.0, cos(a) * d)
		b.rotation.y = a + (0.0 if wall else rng.randf_range(0, 1))
		add_child(b)
		_block(b, Vector3.ZERO, size, Color("#8D8F8A") if wall else Color("#8A6A48"))
		obstacle_boxes.append({"xform": b.transform, "half": size / 2.0})


func _build_loot(rng: RandomNumberGenerator) -> void:
	var font := load("res://fonts/Almarai-Bold.ttf")
	for i in 10:
		var a := i * TAU / 10.0 + rng.randf_range(-0.25, 0.25)
		var d := rng.randf_range(1.5, 6.0)
		var pos := Vector3(sin(a) * d, 0.0, cos(a) * d)
		var kind := "ammo" if i % 2 == 0 else "nade"
		var node := Node3D.new()
		node.position = pos
		add_child(node)
		if kind == "ammo":
			_block(node, Vector3(0, 0.07, 0), Vector3(0.28, 0.14, 0.16), Color("#5B6B3A"))
			_block(node, Vector3(0, 0.145, 0), Vector3(0.29, 0.02, 0.17), Ui.ACCENT)
		else:
			_sphere(node, Vector3(0, 0.08, 0), 0.08, _mat(Color("#3E5A3A")))
		var tag := Label3D.new()
		tag.text = "ذخيرة" if kind == "ammo" else "نيدة"
		tag.font = font
		tag.font_size = 48
		tag.pixel_size = 0.004
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.no_depth_test = true
		tag.modulate = Color.WHITE
		tag.outline_size = 8
		tag.position = Vector3(0, 0.35, 0)
		node.add_child(tag)
		loot.append({"node": node, "pos": pos, "kind": kind, "gone": false})


func _on_loot_gone(index: int, by: int) -> void:
	if index < 0 or index >= loot.size():
		return
	var l: Dictionary = loot[index]
	l.gone = true
	l.node.visible = false
	if by != Net.my_id():
		return
	Sfx.play(Sfx.reload)
	if l.kind == "ammo":
		weapons[0].reserve += 30
		weapons[1].reserve += 12
		_say("خذيت ذخيرة")
	else:
		grenades = mini(4, grenades + 1)
		_say("خذيت نيدة")


func _check_loot() -> void:
	if not alive or tracker == null or not tracker.tracking:
		return
	var eye := cam.global_position
	for i in loot.size():
		var l: Dictionary = loot[i]
		if not l.gone and eye.distance_to(l.pos + Vector3(0, 0.08, 0)) <= PICKUP_DISTANCE:
			l.gone = true   # ask once; the room maker answers who got it
			Net.want_loot(i)


# ---------------- the other players ----------------

func _add_other(id: int, team: int) -> void:
	var node := Node3D.new()
	node.visible = false
	add_child(node)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.albedo_color = Color(0.3, 0.6, 1.0, 0.7) if team == my_team else Color(1.0, 0.3, 0.25, 0.8)
	var parts := []
	for i in 9:   # head, body, 2 upper arms, 2 forearms, 2 legs, a hip bar
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.035, 1.0, 0.035)
		mi.mesh = bm
		mi.material_override = m
		node.add_child(mi)
		parts.append(mi)
	var head := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = HEAD_RADIUS
	sm.height = HEAD_RADIUS * 2.0
	sm.radial_segments = 12
	sm.rings = 6
	head.mesh = sm
	var hm := m.duplicate()
	hm.albedo_color.a = 0.35
	head.material_override = hm
	node.add_child(head)
	parts[0] = head
	others[id] = {"pos": Vector3.ZERO, "yaw": 0.0, "node": node, "parts": parts, "team": team, "seen": false}


func _on_pose(id: int, pos: Vector3, yaw: float) -> void:
	if not others.has(id):
		return
	others[id].pos = pos
	others[id].yaw = yaw
	others[id].seen = true
	if not others[id].node.visible:
		_refresh_others()


func _refresh_others() -> void:
	for id in others:
		var o: Dictionary = others[id]
		o.node.visible = o.seen and Net.state.get(id, {"alive": false}).alive


## The stick man around a phone: the head just behind the phone, the body down to the floor.
func _body(o: Dictionary) -> Dictionary:
	var fwd := Vector3(-sin(o.yaw), 0, -cos(o.yaw))
	var head: Vector3 = o.pos - fwd * 0.15 + Vector3(0, 0.02, 0)
	var neck := head - Vector3(0, HEAD_RADIUS + 0.05, 0)
	var hips := Vector3(head.x, maxf(0.4, head.y * 0.55), head.z)
	return {"head": head, "neck": neck, "hips": hips, "fwd": fwd}


func _limb(mi: MeshInstance3D, a: Vector3, b: Vector3) -> void:
	var mid := (a + b) / 2.0
	var len := maxf(0.01, a.distance_to(b))
	var up := (b - a).normalized()
	var side := up.cross(Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	mi.transform = Transform3D(Basis(side, up * len, side.cross(up)), mid)


func _draw_others() -> void:
	for id in others:
		var o: Dictionary = others[id]
		if not o.node.visible:
			continue
		var b := _body(o)
		var right := Vector3.UP.cross(b.fwd).normalized() * -1.0
		var sh_l: Vector3 = b.neck - right * 0.18 - Vector3(0, 0.05, 0)
		var sh_r: Vector3 = b.neck + right * 0.18 - Vector3(0, 0.05, 0)
		var hands: Vector3 = o.pos - Vector3(0, 0.05, 0)   # holding the phone
		var p: Array = o.parts
		p[0].position = b.head
		_limb(p[1], b.neck, b.hips)
		_limb(p[2], sh_l, sh_r)
		_limb(p[3], sh_l, (sh_l + hands) / 2.0 - Vector3(0, 0.12, 0))
		_limb(p[4], (sh_l + hands) / 2.0 - Vector3(0, 0.12, 0), hands)
		_limb(p[5], sh_r, (sh_r + hands) / 2.0 - Vector3(0, 0.12, 0))
		_limb(p[6], (sh_r + hands) / 2.0 - Vector3(0, 0.12, 0), hands)
		var foot_l: Vector3 = Vector3(b.hips.x, 0.0, b.hips.z) - right * 0.15
		var foot_r: Vector3 = Vector3(b.hips.x, 0.0, b.hips.z) + right * 0.15
		_limb(p[7], b.hips, foot_l)
		_limb(p[8], b.hips, foot_r)


# ---------------- shooting ----------------

func _spawn_target() -> void:
	pass   # no targets: your friends are the targets


func _end_round() -> void:
	pass   # a match ends when a team is out, not on time


func _try_fire() -> void:
	if not alive:
		return
	var before := shots
	super._try_fire()
	if shots != before:
		_shoot_players()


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


func _shoot_players() -> void:
	var from := cam.global_position
	var dir := -cam.global_basis.z.normalized()
	var to := from + dir * 60.0
	var best_id := -1
	var best_d := INF
	var best_head := false
	for id in others:
		var o: Dictionary = others[id]
		if not o.node.visible or o.team == my_team:
			continue
		var b := _body(o)
		var on_head := Geometry3D.segment_intersects_sphere(from, to, b.head, HEAD_RADIUS)
		if on_head.size() > 0 and from.distance_to(on_head[0]) < best_d:
			best_id = id
			best_d = from.distance_to(on_head[0])
			best_head = true
		var cp := Geometry3D.get_closest_points_between_segments(from, to, Vector3(b.hips.x, 0.25, b.hips.z), b.neck)
		if cp[0].distance_to(cp[1]) < BODY_RADIUS and from.distance_to(cp[0]) < best_d - 0.2:
			best_id = id
			best_d = from.distance_to(cp[0])
			best_head = false
	if best_id < 0:
		return
	if _obstacle_distance(from, dir, best_d) < best_d:
		_say("الحاجز حبس الرصاصة")
		return
	if tracker != null:
		var wall: float = tracker.center_depth()
		if wall > 0.0 and wall < best_d - 0.6:
			_say("كاين حيط بيناتكم")
			return   # a real wall is in front: the depth camera sees it closer than the player
	hits += 1
	if best_head:
		heads += 1
	hit_mark_until = now + 0.12
	Sfx.play(Sfx.head if best_head else Sfx.hit)
	var dmg := 30 if weapon().name == "مسدس" else 20
	if best_head:
		dmg = int(dmg * 1.5)
	Net.send_hit(best_id, dmg)


func _on_blast(p: Vector3) -> void:
	for id in others:
		var o: Dictionary = others[id]
		if not o.node.visible or o.team == my_team:
			continue
		var center := Vector3(o.pos.x, o.pos.y * 0.5, o.pos.z)
		var d := center.distance_to(p)
		if d <= blast_radius:
			Net.send_hit(id, int(90.0 * (1.0 - d / blast_radius)) + 10)


func _on_hit(_from: int, damage: int) -> void:
	if not alive:
		return
	hp = maxf(0.0, hp - damage)
	last_damage = now
	hurt.color.a = 0.45
	Sfx.play(Sfx.hit, 0.7)
	Settings.vibrate()
	if hp <= 0.0:
		alive = false
		fire_held = 0
		Net.send_state(0, false)
	else:
		_send_hp()


func _send_hp() -> void:
	_sent_hp = int(hp)
	Net.send_state(_sent_hp, alive)


# ---------------- each frame ----------------

func _process(delta: float) -> void:
	if running:
		round_end = now + 999.0
	if not running and not over:
		_align()
	super._process(delta)
	if over:
		return
	# health comes back by itself after 10 seconds without damage
	if alive and hp < 100.0 and now - last_damage >= REGEN_AFTER:
		hp = minf(100.0, hp + REGEN_SPEED * delta)
	if alive and int(hp) != _sent_hp and now >= _state_next:
		_state_next = now + 0.5
		_send_hp()
	if now >= _pose_next and _aligned:
		_pose_next = now + 0.1
		var r := cam.global_basis.x
		Net.send_pose(cam.global_position, atan2(-r.z, r.x))
	hurt.color.a = maxf(0.0, hurt.color.a - delta * 1.5)
	_check_loot()
	_draw_others()


## During the countdown: work out how ARCore's world sits against north and the start spot.
func _align() -> void:
	if tracker == null or not tracker.running or not tracker.tracking:
		return
	var grav := Input.get_gravity()
	var mag := Input.get_magnetometer()
	if grav.length() < 5.0 or mag.length() < 1.0:
		return
	var up := -grav.normalized()
	var east := (-mag).cross(up).normalized()
	var south := -up.cross(east).normalized()
	var yaw_compass := atan2(-south.x, east.x)
	var r: Vector3 = tracker.pose.basis.x
	var yaw_ar := atan2(-r.z, r.x)
	_align_sin += sin(yaw_compass - yaw_ar)
	_align_cos += cos(yaw_compass - yaw_ar)
	_align_start = tracker.pose.origin
	var rot := Basis(Vector3.UP, atan2(_align_sin, _align_cos))
	var start := Vector3(_align_start.x, 0, _align_start.z)
	ar_world = Transform3D(rot, -(rot * start))
	_aligned = true


# ---------------- interface ----------------

func _build_health() -> void:
	var root: Control = time_label.get_parent().get_parent()
	var bg := Ui.box(root, Ui.GLASS, 8)
	Ui.place(bg, 0, 0, 96, 10, 170, 26)
	health_fill = Ui.box(bg, Ui.GREEN, 6)
	Ui.place(health_fill, 0, 0.5, 3, 0, 164, 20)
	health_label = Ui.fill(Ui.label(bg, "", 13, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)) as Label
	hurt = ColorRect.new()
	hurt.color = Color(1, 0.1, 0.1, 0)
	hurt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(Ui.fill(hurt))
	root.move_child(hurt, 0)


func _say(text: String) -> void:
	_msg = text
	_msg_until = now + 2.0


func _refresh_hud() -> void:
	super._refresh_hud()
	time_label.text = "فريقك %d" % Net.alive_count(my_team)
	score_label.text = "العدو %d" % Net.alive_count(1 - my_team)
	health_fill.size.x = 164.0 * hp / 100.0
	health_fill.add_theme_stylebox_override("panel", Ui.style(Ui.GREEN if hp > 35 else Ui.RED, 6))
	health_label.text = "الصحة %d" % int(hp)
	if not running and not over:
		status_label.text = "قفو كامل في نفس البلاصة حتى تبدا اللعبة"
		if tracker == null:
			status_label.text = "تيليفونك ما فيهش ARCore: ما يقدرش يشوف صحابك"
	elif not alive:
		status_label.text = "متّ! استنى حتى تكمل الجولة"
	elif now < _msg_until:
		status_label.text = _msg
	elif hp < 100.0 and now - last_damage < REGEN_AFTER:
		status_label.text = "الصحة تطلع بعد %d ثواني" % ceili(REGEN_AFTER - (now - last_damage))


func _pause() -> void:
	if over or paused:
		return
	paused = true
	touches.clear()
	fire_held = 0
	nade_aiming = false
	var card := _panel("الروم", "", 284)
	_panel_button(card, 60, "كمّل", Ui.ACCENT, Ui.ON_ACCENT, _resume)
	_panel_button(card, 114, "خرج من الروم", Ui.LINE, Ui.TEXT, func(): leave_room.emit())
	_panel_button(card, 168, "الصورة مقلوبة؟ دوّرها", Ui.LINE, Ui.TEXT, func():
		Settings.camera_rotation = (Settings.camera_rotation + 1) % 4
		Settings.save()
		camera_view.apply_rotation())
	_panel_button(card, 222, "الألوان غالطين؟ بدّلهم", Ui.LINE, Ui.TEXT, func():
		Settings.camera_colors = (Settings.camera_colors + 1) % 3
		Settings.save()
		camera_view.apply_rotation())


func _on_match_end(winner: int) -> void:
	over = true
	running = false
	paused = false
	touches.clear()
	fire_held = 0
	var win := winner == my_team
	var card := _panel("ربحتو!" if win else "خسرتو", "ضربات %d" % hits)
	Ui.place(Ui.label(card, "في الراس %d   ·   ضربتو %d مرة" % [heads, shots], 14, Ui.MUTED,
			HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 100, 400, 22)
	_panel_button(card, 150, "رجوع للروم", Ui.ACCENT, Ui.ON_ACCENT, func(): quit.emit())
	_panel_button(card, 204, "خرج", Ui.LINE, Ui.TEXT, func(): leave_room.emit())
