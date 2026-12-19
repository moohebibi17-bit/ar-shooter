# A room match: the camera shows the real room, your friends are real people.
# ARCore says where each phone is; the phones share it, and the game builds a
# stick man around each phone: that is what your shots hit.
# Before the start, everyone stands together, so all phones agree where things are;
# the compass agrees which way is north.
extends "res://scripts/training.gd"

signal leave_room

const COUNTDOWN := 6.0
const HEAD_RADIUS := 0.17
const BODY_RADIUS := 0.28

var info: Dictionary
var my_team := 0
var _sent_hp := 100
var _state_next := 0.0
var _pose_next := 0.0
var kills := 0          # for your profile

var others := {}        # id -> {"pos", "yaw", "node", "parts", "team"}

var _align_sin := 0.0
var _align_cos := 0.0
var _align_start := Vector3.ZERO
var _aligned := false



func _ready() -> void:
	ar = true
	aim_pickup = false   # in the room you walk to the loot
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
	Net.hit_received.connect(_on_hit)
	Net.pose_received.connect(_on_pose)
	Net.state_changed.connect(func(_id): _refresh_others())
	Net.loot_gone.connect(_on_loot_gone)
	Net.match_ended.connect(_on_match_end)
	Net.player_renamed.connect(_on_renamed)
	Net.player_away.connect(_on_away)
	Net.connection_lost.connect(_on_lost)
	Net.connection_back.connect(_on_back)
	if Settings.debug:
		_dbg_build()


func restart() -> void:
	super.restart()
	countdown_end = now + COUNTDOWN


func _reset_loot() -> void:
	pass   # the room's loot comes from the shared seed, built in _ready


# ---------------- the world, shared by all phones ----------------

## Loot is numbered box * 8 + thing, so the room maker can say who got each thing.
func _on_loot_gone(index: int, by: int) -> void:
	var i := index / 8
	var k := index % 8
	if i < 0 or i >= loot.size() or k >= loot[i].items.size():
		return
	var it: Dictionary = loot[i].items[k]
	if it.gone:
		return   # already known (sent again after coming back)
	var mine: bool = by == Net.my_id()
	_item_taken(i, k)
	if mine:
		_give_item(it.kind, it.count)


func _take_item(i: int, k: int) -> void:
	if not alive:
		return
	var it: Dictionary = loot[i].items[k]
	if it.gone or it.get("asked", false):
		return
	if it.kind == "nade" and grenades >= MAX_GRENADES:
		_say("لديك %d قنابل، لا يمكنك حمل المزيد" % MAX_GRENADES)
		return
	it.asked = true   # ask once; the room maker answers who got it
	Net.want_loot(i * 8 + k)


# ---------------- the other players ----------------

func _add_other(id: int, team: int) -> void:
	var node := Node3D.new()
	node.visible = false
	add_child(node)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.albedo_color = Color(Ui.TEAM_A, 0.75) if team == 0 else Color(Ui.TEAM_B, 0.8)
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
	others[id].t = Time.get_ticks_msec()
	if not others[id].node.visible:
		_refresh_others()


func _refresh_others() -> void:
	for id in others:
		var o: Dictionary = others[id]
		var st: Dictionary = Net.state.get(id, {"alive": false})
		o.node.visible = o.seen and st.alive and not st.get("away", false)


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
		if _dbg != null:
			_dbg_miss(from, to)
		return
	if _obstacle_distance(from, dir, best_d) < best_d:
		_say("أوقف الحاجز الرصاصة")
		_dbg_add("طلقة على %s: أوقفها حاجز اللعبة" % _dbg_name(best_id))
		return
	if tracker != null:
		var wall: float = tracker.center_depth()
		if wall > 0.0 and wall < best_d - 0.6:
			_say("يوجد جدار بينكما")
			_dbg_add("طلقة على %s: جدار حقيقي (العمق %.1f م < %.1f م)" % [_dbg_name(best_id), wall, best_d])
			return   # a real wall is in front: the depth camera sees it closer than the player
	hits += 1
	if best_head:
		heads += 1
	hit_mark_until = now + 0.12
	Sfx.play(Sfx.head if best_head else Sfx.hit)
	var dmg := 30 if weapon().name == "مسدس" else 20
	if best_head:
		dmg = int(dmg * 1.5)
	# you hit your friend: a light buzz, a bit more for the head, longer if it ends him
	var their_hp: int = Net.state.get(best_id, {"hp": 100}).hp
	if dmg >= their_hp:
		kills += 1
		Settings.vibrate(120, 0.6)
	elif best_head:
		Settings.vibrate(45, 0.45)
	else:
		Settings.vibrate(25, 0.3)
	Net.claim_hit(best_id, dmg, best_head, Net.HIT_GUN)
	_dbg_add("إصابة %s%s على بعد %.1f م (%d)" % [_dbg_name(best_id), " في الرأس" if best_head else "", best_d, dmg])


func _on_blast(p: Vector3) -> void:
	for id in others:
		var o: Dictionary = others[id]
		if not o.node.visible or o.team == my_team:
			continue
		var center := Vector3(o.pos.x, o.pos.y * 0.5, o.pos.z)
		var d := center.distance_to(p)
		if d <= blast_radius:
			var dmg := int(90.0 * (1.0 - d / blast_radius)) + 10
			if Net.state.get(id, {"alive": false}).alive and dmg >= int(Net.state[id].hp):
				kills += 1
			Net.claim_hit(id, dmg, false, Net.HIT_NADE, p)


func _on_hit(_from: int, damage: int) -> void:
	_dbg_add("أصابك %s (%d)" % [_dbg_name(_from), damage])
	if not alive:
		return
	_hurt(damage)
	if hp <= 0.0:
		alive = false
		fire_held = 0
		Net.send_state(0, false)
	else:
		_send_hp()


# ---------------- lost line ----------------

func _on_renamed(old_id: int, new_id: int) -> void:
	if others.has(old_id):
		others[new_id] = others[old_id]
		others.erase(old_id)


func _on_away(id: int, away: bool) -> void:
	if id == Net.my_id() or not Net.players.has(id):
		return
	_say(("انقطع اتصال %s… بانتظاره 30 ثانية" if away else "عاد %s") % Net.players[id].name)
	_refresh_others()


var _lost_card: Control


func _on_lost() -> void:
	touches.clear()
	fire_held = 0
	var card := _panel("انقطع الاتصال", "")
	_lost_card = overlay
	Ui.place(Ui.label(card, "جارٍ إعادة الاتصال تلقائيًا… لديك 30 ثانية", 15, Ui.MUTED,
			HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 60, 400, 24)
	_panel_button(card, 110, "إعادة الاتصال", Ui.ACCENT, Ui.ON_ACCENT, func(): Net.reconnect_now())
	_panel_button(card, 164, "مغادرة الغرفة", Ui.LINE, Ui.TEXT, func(): leave_room.emit())


func _on_back() -> void:
	if overlay != null and overlay == _lost_card:
		_resume()
	_lost_card = null
	_say("عدت إلى الغرفة")
	_refresh_others()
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
	if alive and int(hp) != _sent_hp and now >= _state_next:
		_state_next = now + 0.5
		_send_hp()
	if now >= _pose_next and _aligned:
		_pose_next = now + (0.1 if Net.players.size() <= 4 else 0.2)   # fewer when the room is full
		var r := cam.global_basis.x
		Net.send_pose(cam.global_position, atan2(-r.z, r.x))
	_draw_others()
	if _dbg != null and now >= _dbg_next:
		_dbg_tick()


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
	if not _aligned:
		_dbg_add("المعايرة: البوصلة %d° · نقطة البداية (%.2f, %.2f)" % [roundi(rad_to_deg(yaw_compass)), start.x, start.z])
	_aligned = true


# ---------------- interface ----------------

func _refresh_hud() -> void:
	super._refresh_hud()
	time_label.text = "فريقك %d" % Net.alive_count(my_team)
	score_label.text = "العدو %d" % Net.alive_count(1 - my_team)
	if not running and not over:
		status_label.text = "قفوا جميعًا في المكان نفسه حتى تبدأ المباراة"
		if tracker == null:
			status_label.text = "هاتفك لا يدعم ARCore: لا يمكنه رؤية أصدقائك"
	elif not alive:
		status_label.text = "تم إقصاؤك! انتظر حتى تنتهي الجولة"
	elif now < _msg_until:
		status_label.text = _msg
	elif hp < 100.0 and now - last_damage < REGEN_AFTER:
		status_label.text = "تتعافى الصحة بعد %d ثوانٍ" % ceili(REGEN_AFTER - (now - last_damage))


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
	var card := _panel("الغرفة", "", 284)
	_panel_button(card, 60, "متابعة", Ui.ACCENT, Ui.ON_ACCENT, _resume)
	_panel_button(card, 114, "مغادرة الغرفة", Ui.LINE, Ui.TEXT, func(): leave_room.emit())
	_panel_button(card, 168, "الصورة مقلوبة؟ قم بتدويرها", Ui.LINE, Ui.TEXT, func():
		Settings.camera_rotation = (Settings.camera_rotation + 1) % 4
		Settings.save()
		camera_view.apply_rotation())
	_panel_button(card, 222, "الألوان غير صحيحة؟ بدّلها", Ui.LINE, Ui.TEXT, func():
		Settings.camera_colors = (Settings.camera_colors + 1) % 3
		Settings.save()
		camera_view.apply_rotation())
	if _dbg != null:
		card.offset_top -= 27
		card.offset_bottom += 27
		_panel_button(card, 276, "نسخ سجل التشخيص", Ui.PANEL_2, Ui.LASER, func():
			DisplayServer.clipboard_set(_dbg_text())
			_say("تم نسخ السجل: ألصقه في المحادثة"))


func _on_match_end(winner: int) -> void:
	over = true
	running = false
	paused = false
	touches.clear()
	fire_held = 0
	var win := winner == my_team
	if Online.is_online():
		Online.report_match(win, kills)
	var card := _panel("النصر!" if win else "الهزيمة", "الإصابات %d" % hits)
	Ui.place(Ui.label(card, "في الرأس %d   ·   أُصبت %d مرة" % [heads, shots], 14, Ui.MUTED,
			HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 100, 400, 22)
	_panel_button(card, 150, "العودة إلى الغرفة", Ui.ACCENT, Ui.ON_ACCENT, func(): quit.emit())
	_panel_button(card, 204, "خروج", Ui.LINE, Ui.TEXT, func(): leave_room.emit())


# ---------------- diagnosis panel (Settings.debug) ----------------
# A small box in the corner: where you are, where the others are, the delay to the room
# maker, and why hits were or were not counted. Updated twice a second, only when it is on.
# Everything also goes to a log that the pause menu copies, to paste to whoever fixes it.

const REASONS := {
	"no match": "الجولة لم تبدأ", "who": "لاعب غير معروف", "same team": "نفس الفريق",
	"dead": "أحدكما خارج اللعب", "away": "اللاعب منقطع", "no place": "لا يُعرف مكان أحدكما",
	"too far": "بعيد جدًا", "damage": "ضرر غير صحيح", "not facing": "لست مواجهًا له (عند المضيف)",
	"too fast": "سرعة إطلاق زائدة", "blast place": "مكان الانفجار بعيد",
	"too many grenades": "قنابل كثيرة", "kind": "نوع غير معروف",
}

var _dbg: Label = null
var _dbg_next := 0.0
var _dbg_snap_next := 0.0
var _dbg_ping := -1
var _dbg_events: Array[String] = []   # the last few, on screen
var _dbg_log: Array[String] = []      # everything, for the copy button (kept short)


func _dbg_build() -> void:
	var root: Control = hud.get_child(0)
	var bg := Ui.box(root, Color(0, 0, 0, 0.55), 6, 1, Color(Ui.LASER, 0.5))
	Ui.place(bg, 0, 0, 12, 44, 330, 196)
	_dbg = Ui.label(bg, "", 10, Color.WHITE)
	_dbg.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_dbg.autowrap_mode = TextServer.AUTOWRAP_OFF
	_dbg.clip_text = true
	Ui.fill(_dbg)
	_dbg.offset_left = 8
	_dbg.offset_right = -8
	_dbg.offset_top = 6
	Net.my_hit_refused.connect(func(target: int, why: String):
		_dbg_add("المضيف رفض إصابتك لـ %s: %s" % [_dbg_name(target), REASONS.get(why, why)]))
	Net.ping_measured.connect(func(ms: int): _dbg_ping = ms)
	Net.hit_refused.connect(func(from: int, why: String):
		if from != Net.my_id():
			_dbg_add("(مضيف) رُفضت إصابة من %s: %s" % [_dbg_name(from), REASONS.get(why, why)]))
	Net.player_away.connect(func(id: int, away: bool):
		_dbg_add("%s %s" % [_dbg_name(id), "انقطع" if away else "عاد"]))
	Net.connection_lost.connect(func(): _dbg_add("انقطع اتصالك بالغرفة"))
	Net.connection_back.connect(func(): _dbg_add("عاد اتصالك بالغرفة"))
	_dbg_add("بداية: الإصدار %d · %s · %s · %s · %d لاعبين" % [BuildInfo.BUILD, OS.get_model_name(),
			"بيانات" if Net.online else "واي فاي", "مضيف" if Net.is_host() else "ضيف", Net.players.size()])
	if tracker == null:
		_dbg_add("لا يوجد ARCore على هذا الهاتف")


func _dbg_name(id: int) -> String:
	return str(Net.players.get(id, {"name": "#%d" % id}).name)


func _dbg_add(line: String) -> void:
	if _dbg == null:
		return
	var t := "%5.1f" % (Time.get_ticks_msec() / 1000.0)
	_dbg_events.append(line)
	if _dbg_events.size() > 4:
		_dbg_events.pop_front()
	_dbg_log.append(t + "  " + line)
	if _dbg_log.size() > 400:
		_dbg_log.pop_front()


## A shot that touched nobody: how far it passed from the nearest enemy (shows bad alignment).
func _dbg_miss(from: Vector3, to: Vector3) -> void:
	var best := INF
	var who := -1
	for id in others:
		var o: Dictionary = others[id]
		if not o.node.visible or o.team == my_team:
			continue
		var b := _body(o)
		var cp := Geometry3D.get_closest_points_between_segments(from, to, Vector3(b.hips.x, 0.25, b.hips.z), b.head)
		var d: float = cp[0].distance_to(cp[1])
		if d < best:
			best = d
			who = id
	if who >= 0 and best < 1.5:
		_dbg_add("خطأ: الطلقة مرّت على بعد %.2f م من %s" % [best, _dbg_name(who)])


func _dbg_lines() -> Array[String]:
	var l: Array[String] = []
	var p := cam.global_position
	var r := cam.global_basis.x
	var yaw := roundi(rad_to_deg(atan2(-r.z, r.x)))
	var track := "لا يوجد"
	if tracker != null:
		track = "يتتبّع" if tracker.tracking else "ضائع"
	l.append("التتبّع: %s · المعايرة: %s · الإطارات %d" % [track, "نعم" if _aligned else "لا", Engine.get_frames_per_second()])
	l.append("أنا: (%.2f, %.2f) ارتفاع %.2f · الاتجاه %d°" % [p.x, p.z, p.y, yaw])
	l.append("الشبكة: %s · %s · ping %s" % ["بيانات" if Net.online else "واي فاي",
			"مضيف" if Net.is_host() else "ضيف", ("%d ms" % _dbg_ping) if _dbg_ping >= 0 else "…"])
	var ms := Time.get_ticks_msec()
	for id in others:
		var o: Dictionary = others[id]
		var st: Dictionary = Net.state.get(id, {})
		var age := "لم يصل" if not o.seen else "%d ms" % (ms - int(o.get("t", ms)))
		l.append("%s%s: %.1f م · آخر موقع %s · صحة %d%s" % [_dbg_name(id), " (فريقي)" if o.team == my_team else "",
				Vector2(o.pos.x - p.x, o.pos.z - p.z).length(), age, int(st.get("hp", 0)),
				" · منقطع" if st.get("away", false) else ""])
	return l


func _dbg_tick() -> void:
	_dbg_next = now + 0.5
	var lines := _dbg_lines()
	_dbg.text = "\n".join(lines + ["—"] + _dbg_events)
	if now >= _dbg_snap_next:
		_dbg_snap_next = now + 2.0
		Net.ping_host()
		_dbg_log.append("%5.1f  [حالة] %s" % [Time.get_ticks_msec() / 1000.0, " | ".join(lines)])


func _dbg_text() -> String:
	return "سجل تشخيص AR Shooter\n" + "\n".join(_dbg_log) + "\n[الآن] " + " | ".join(_dbg_lines())
