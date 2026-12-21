# A room match: the camera shows the real room, your friends are real people.
# Who a shot hits, in this order:
#  1. the vest marker of a player seen near the cross (any phone, ARCore or not);
#  2. ARCore: the stick man the game builds around each phone (the phones share where they are);
#  3. outdoors: GPS and the compass, when only one player is that way.
# With the person finder on (settings), a shot counts only if a real person is under the cross.
# Before the start, everyone stands together, so all phones agree where things are;
# the compass agrees which way is north. Hits on your own team count too.
extends "res://scripts/training.gd"

signal leave_room

const COUNTDOWN := 6.0
const RESULT_TIME := 3.0       # "you won / you lost" after a round
const NEXT_COUNTDOWN := 5.0    # then 5 seconds to the next round
const HEAD_RADIUS := 0.17
const BODY_RADIUS := 0.28

var info: Dictionary
var my_team := 0
var _sent_hp := Net.MAX_HP
var _result_until := 0.0
var _result_text := ""
var _state_next := 0.0
var _pose_next := 0.0
var kills := 0          # for your profile

var others := {}        # id -> {"pos", "yaw", "node", "parts", "team"}

var _align_sin := 0.0
var _align_cos := 0.0
var _align_start := Vector3.ZERO
var _aligned := false

var vision: Node                 # people and vest markers under the cross
var _boxes: Control              # green boxes around people (settings)
var _vision_next := 0.0
var _pending_shots: Array = []   # shots waiting for the camera picture
var _gps_next := 0.0
var _gps_tries := 0
var _gps_on := false
var my_gps: Array = []           # [lat, lon, accuracy m, time s]
const GPS_NADE_SLACK := 2.0     # meters given to GPS's error for grenades
const SEEN_FOR := 8.0           # a player seen by the camera stays "there" this long (seconds)
var _seen := {}                 # id -> [Vector2 meters from me (x east, y north), time]: seen by the camera
const HEAD_PART := 0.18          # the top of a person's box that counts as the head



func _ready() -> void:
	ar = true
	max_hp = Net.MAX_HP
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
	Net.round_ended.connect(_on_round_end)
	Net.player_renamed.connect(_on_renamed)
	Net.player_away.connect(_on_away)
	Net.connection_lost.connect(_on_lost)
	Net.connection_back.connect(_on_back)
	Net.nade_thrown.connect(_on_nade_thrown)
	vision = preload("res://scripts/vision.gd").new()
	vision.camera_view = camera_view
	add_child(vision)
	vision.seen.connect(_on_seen)
	_boxes = Control.new()
	_boxes.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_root.add_child(Ui.fill(_boxes))
	hud_root.move_child(_boxes, 1)
	_boxes.draw.connect(_draw_boxes)
	if Settings.debug:
		_dbg_build()


func _exit_tree() -> void:
	super._exit_tree()
	if _gps_on and Engine.has_singleton(vision.PLUGIN):
		Engine.get_singleton(vision.PLUGIN).stopGps()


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
	var shot := {"from": cam.global_position, "dir": last_shot_dir, "aim": vision.from_screen(aim_point()),
			"base": 30 if weapon().name == "مسدس" else 20}
	if not vision.available():
		_resolve_shot(shot, {})
		return
	# a picture from a moment ago is good enough (the rifle fires 10 a second)
	if vision.age() < 0.2 and (vision.last.get("with_people", false) or not Settings.ai_detect):
		_resolve_shot(shot, vision.last)
		return
	_pending_shots.append(shot)
	if not vision.busy() and not vision.request(Settings.ai_detect):
		_flush_shots({})   # no picture now: count it the old way


## The camera picture came back: settle the shots that waited for it, color the cross.
func _on_seen(r: Dictionary) -> void:
	_flush_shots(r)
	_note_sightings(r)
	if aiming or Settings.ai_boxes:
		_update_cross(r)
	if r.get("failed", false):
		_dbg_add("الكشف فشل: " + vision.error())
	_boxes.queue_redraw()


func _flush_shots(r: Dictionary) -> void:
	var shots := _pending_shots
	_pending_shots = []
	for shot in shots:
		_resolve_shot(shot, r)


func _resolve_shot(shot: Dictionary, r: Dictionary) -> void:
	var who := _identify(shot.aim, r, shot.from, shot.dir)
	if who.id < 0:
		if who.why != "":
			_dbg_add("طلقة: " + who.why)
		elif _dbg != null:
			_dbg_miss(shot.from, shot.from + shot.dir * 60.0)
		return
	if who.how == Net.HIT_GUN:
		# only with ARCore places do we know where the walls are
		if _obstacle_distance(shot.from, shot.dir, who.dist) < who.dist:
			_say("أوقف الحاجز الرصاصة")
			_dbg_add("طلقة على %s: أوقفها حاجز اللعبة" % _dbg_name(who.id))
			return
		if tracker != null and not who.box:
			var wall: float = tracker.center_depth()
			if wall > 0.0 and wall < who.dist - 1.2:
				_say("يوجد جدار بينكما")
				_dbg_add("طلقة على %s: جدار حقيقي (العمق %.1f م < %.1f م)" % [_dbg_name(who.id), wall, who.dist])
				return   # a real wall is in front: the depth camera sees it closer than the player
	hits += 1
	if who.head:
		heads += 1
	hit_mark_until = now + 0.12
	Sfx.play(Sfx.head if who.head else Sfx.hit)
	var dmg: int = shot.base
	if who.head:
		dmg = int(dmg * 1.5)
	# you hit someone: a light buzz, a bit more for the head, longer if it ends them
	var their_hp: int = Net.state.get(who.id, {"hp": Net.MAX_HP}).hp
	if dmg >= their_hp:
		kills += 1
		Settings.vibrate(120, 0.6)
	elif who.head:
		Settings.vibrate(45, 0.45)
	else:
		Settings.vibrate(25, 0.3)
	Net.claim_hit(who.id, dmg, who.head, who.how)
	var how: String = {Net.HIT_GUN: "ARCore", Net.HIT_TAG: "الشارة", Net.HIT_GPS: "GPS",
			Net.HIT_AI: "الكشف (آخر لاعب)"}.get(who.how, "")
	_dbg_add("إصابة %s%s بـ%s (%d)" % [_dbg_name(who.id), " في الرأس" if who.head else "", how, dmg])


## Who is under the cross (aim: screen 0..1 before zoom). {id, how, head, dist, box, stranger, why}
func _identify(aim: Vector2, r: Dictionary, from: Vector3, dir: Vector3) -> Dictionary:
	var out := {"id": -1, "how": -1, "head": false, "dist": 0.0, "box": false, "stranger": false, "why": ""}
	var ai: bool = Settings.ai_detect and r.get("with_people", false) and not r.get("failed", false)
	# the person under the cross: the smallest box that holds it
	var box := Rect2()
	for b in r.get("people", []):
		if (b as Rect2).grow(0.01).has_point(aim) and (not out.box or b.get_area() < box.get_area()):
			box = b
			out.box = true
	var head_line := box.position.y + box.size.y * HEAD_PART
	# 1. a vest marker near the cross
	var best_d := INF
	for t in r.get("tags", []):
		var pid := Net.player_with_tag(t.id)
		if pid < 0 or not _alive(pid):
			continue
		var d: float = t.pos.distance_to(aim)
		var near: bool = d <= maxf(0.06, t.size * 2.5) or (out.box and box.has_point(t.pos))
		if near and d < best_d:
			best_d = d
			out.id = pid
			out.how = Net.HIT_TAG
			out.head = out.box and aim.y < head_line
	if out.id >= 0:
		return out
	if ai and not out.box:
		out.why = "لا يوجد شخص تحت التصويب"
		return out
	# 2. the stick man (ARCore places): only if this phone knows where it is itself
	var st := _stick_hit(from, dir) if _knows_place() else {"id": -1}
	if st.id >= 0:
		out.id = st.id
		out.how = Net.HIT_GUN
		out.head = st.head
		out.dist = st.d
		return out
	# 3. GPS: the only player that way
	if ai and out.box:
		var g := _gps_pick(box)
		if g >= 0:
			out.id = g
			out.how = Net.HIT_GPS
			out.head = aim.y < head_line
			return out
		# 4. only one other player is left: the person seen is them (indoors, no GPS needed)
		var solo := _only_other()
		if solo >= 0:
			out.id = solo
			out.how = Net.HIT_AI
			out.head = aim.y < head_line
			return out
		out.stranger = true
		out.why = "شخص غير معروف (لا شارة، ولا موقع يطابقه)"
	return out


## This phone has ARCore running and lined up with the others: its place is known.
func _knows_place() -> bool:
	return _aligned and tracker != null and tracker.running


## The one other player still in the game, or -1 if there are more (or none).
func _only_other() -> int:
	var found := -1
	for id in Net.players:
		if id == Net.my_id() or not _alive(id):
			continue
		if found >= 0:
			return -1
		found = id
	return found


func _alive(id: int) -> bool:
	var st: Dictionary = Net.state.get(id, {"alive": false})
	return st.alive and not st.get("away", false)


## The stick men (ARCore): which one the bullet goes through first. {id, head, d}
func _stick_hit(from: Vector3, dir: Vector3) -> Dictionary:
	var to := from + dir * 60.0
	var best := {"id": -1, "head": false, "d": INF}
	for id in others:
		var o: Dictionary = others[id]
		if not o.node.visible:
			continue
		var b := _body(o)
		var on_head := Geometry3D.segment_intersects_sphere(from, to, b.head, HEAD_RADIUS)
		if on_head.size() > 0 and from.distance_to(on_head[0]) < best.d:
			best = {"id": id, "head": true, "d": from.distance_to(on_head[0])}
		var cp := Geometry3D.get_closest_points_between_segments(from, to, Vector3(b.hips.x, 0.25, b.hips.z), b.neck)
		if cp[0].distance_to(cp[1]) < BODY_RADIUS and from.distance_to(cp[0]) < best.d - 0.2:
			best = {"id": id, "head": false, "d": from.distance_to(cp[0])}
	return best


## GPS: the one player that is that way, at about the distance the box says. -1 if none or many.
func _gps_pick(box: Rect2) -> int:
	if my_gps.is_empty() or _clock() - float(my_gps[3]) > 6.0:
		return -1
	var heading := _heading()
	if is_nan(heading):
		return -1
	# how far the person is, from how tall the box is (if the whole body shows)
	var vfov := deg_to_rad(tracker.base_fov if tracker != null and tracker.running else 50.0)
	var est := -1.0
	if box.position.y > 0.02 and box.end.y < 0.98 and box.size.y > 0.01:
		est = 1.7 / (box.size.y * 2.0 * tan(vfov / 2.0))
	var found := -1
	var n := 0
	for id in Net.gps:
		if id == Net.my_id() or not Net.players.has(id) or not _alive(id):
			continue
		var g: Array = Net.gps[id]
		if _clock() - float(g[3]) > 6.0:
			continue
		var off := Net.gps_offset(my_gps, g)
		var dist := off.length()
		var err := maxf(3.0, float(my_gps[2])) + maxf(3.0, float(g[2]))
		var diff := absf(wrapf(atan2(off.x, off.y) - heading, -PI, PI))
		var ok := dist <= err or diff <= atan2(err, dist) + deg_to_rad(8.0)
		if ok and est > 0.0:
			ok = absf(dist - est) <= err + 0.4 * est + 2.0
		if ok:
			n += 1
			found = id
	return found if n == 1 else -1


## Which way the cross points, from north, clockwise (radians); NAN if the phone cannot tell.
func _heading() -> float:
	if _aligned and tracker != null and tracker.running:
		var r := cam.global_basis.x
		return -atan2(-r.z, r.x)
	var y := compass_yaw()
	return NAN if is_nan(y) else -y


## The compass: which way the phone's right side points, from east toward north (radians).
static func compass_yaw() -> float:
	var grav := Input.get_gravity()
	var mag := Input.get_magnetometer()
	if grav.length() < 5.0 or mag.length() < 1.0:
		return NAN
	var up := -grav.normalized()
	var east := (-mag).cross(up).normalized()
	var south := -up.cross(east).normalized()
	return atan2(-south.x, east.x)


## While aiming: what is under the cross colors it (red: a player, grey: a stranger).
func _update_cross(r: Dictionary) -> void:
	if not alive or not running:
		cross_state = 0
		return
	var b := cam.global_basis
	var dir := (-b.z).rotated(b.x.normalized(), deg_to_rad(recoil))
	var who := _identify(vision.from_screen(aim_point()), r, cam.global_position, dir)
	cross_state = 1 if who.id >= 0 else (2 if who.stranger or (who.box and who.id < 0 and Settings.ai_detect) else 0)


## Green boxes around the people seen (settings: always on).
func _draw_boxes() -> void:
	if not Settings.ai_boxes or vision.age() > 0.6:
		return
	var vs := get_viewport().get_visible_rect().size
	for b in vision.last.get("people", []):
		var a: Vector2 = vision.to_screen(b.position) * vs
		var c: Vector2 = vision.to_screen(b.end) * vs
		_boxes.draw_rect(Rect2(a, c - a), Ui.GREEN, false, 2.0)


## Once a second: this phone's GPS to everyone (outdoors it is how phones without ARCore are found).
func _gps_tick() -> void:
	if now < _gps_next or not Engine.has_singleton(vision.PLUGIN):
		return
	_gps_next = now + 1.0
	var p := Engine.get_singleton(vision.PLUGIN)
	if not _gps_on:
		if _gps_tries >= 3 or now < _gps_tries * 6.0:
			return
		_gps_tries += 1
		if OS.request_permission("android.permission.ACCESS_FINE_LOCATION"):
			p.startGps()
			_gps_on = true
		return
	var f: String = p.getGps()
	if f == "":
		return
	var v := f.split(",")
	if v.size() < 4 or float(v[3]) > 10.0:
		return
	my_gps = [float(v[0]), float(v[1]), float(v[2]), _clock()]
	Net.send_gps(my_gps[0], my_gps[1], my_gps[2])


func _clock() -> float:
	return Time.get_ticks_msec() / 1000.0


func _on_blast(p: Vector3) -> void:
	var turn := _north_turn()
	var land := Vector2.INF   # where it fell from me, in meters: x east, y north
	if not is_nan(turn):
		var rel := (p - cam.global_position).rotated(Vector3.UP, turn)
		land = Vector2(rel.x, -rel.z)
	for id in others:
		var o: Dictionary = others[id]
		var d := INF
		var how := Net.HIT_NADE
		var where := ""
		if _knows_place() and o.node.visible:
			d = Vector3(o.pos.x, o.pos.y * 0.5, o.pos.z).distance_to(p)
		elif land != Vector2.INF:
			# no ARCore on one side: GPS, or where the camera last saw them, with the compass
			var rel := _rel_of(id)
			if not rel.is_empty():
				d = maxf(0.0, (rel[0] - land).length() - float(rel[1]))
				how = Net.HIT_GPS_NADE
				where = rel[2]
		if d > blast_radius:
			if d < INF:
				_dbg_add("قنبلة: %s على بعد %.1f م منها%s" % [_dbg_name(id), d, " (" + where + ")" if where != "" else ""])
			continue
		# inside the blast: it ends them
		var dmg := int(Net.state.get(id, {"hp": Net.MAX_HP}).hp)
		dmg = clampi(dmg, 10, Net.MAX_HP)
		if Net.state.get(id, {"alive": false}).alive:
			kills += 1
		var at := p if how == Net.HIT_NADE else Vector3(land.x, 0, land.y)
		Net.claim_hit(id, dmg, false, how, at)
		_dbg_add("قنبلة على %s%s (%d)" % [_dbg_name(id), " بـ" + where if where != "" else "", dmg])


## Where another player is from me, in meters (x east, y north), without ARCore places:
## [offset, error to allow, how] from GPS (outdoors) or from where the camera last saw them; [] if unknown.
func _rel_of(id: int) -> Array:
	if not my_gps.is_empty() and Net.gps.has(id) and _clock() - float(my_gps[3]) <= 6.0 \
			and _clock() - float(Net.gps[id][3]) <= 6.0 and float(my_gps[2]) <= 20.0 and float(Net.gps[id][2]) <= 20.0:
		return [Net.gps_offset(my_gps, Net.gps[id]), GPS_NADE_SLACK, "GPS"]
	if _seen.has(id) and _clock() - float(_seen[id][1]) <= SEEN_FOR:
		return [_seen[id][0], 1.0, "الكاميرا"]
	return []


## The camera saw people: remember where the players among them are (marker on them, or the last one left).
func _note_sightings(r: Dictionary) -> void:
	if r.get("failed", false) or not r.get("with_people", false):
		return
	var h := _heading()
	if is_nan(h):
		return
	var people: Array = r.get("people", [])
	for b in people:
		var id := -1
		for t in r.get("tags", []):
			if (b as Rect2).grow(0.02).has_point(t.pos):
				id = Net.player_with_tag(t.id)
		if id < 0 and people.size() == 1:
			id = _only_other()
		if id < 0 or id == Net.my_id():
			continue
		_seen[id] = [_sight_offset(b, h), _clock()]


## A person's box on the screen -> meters from me (x east, y north), heading h from north.
func _sight_offset(b: Rect2, h: float) -> Vector2:
	var vfov := deg_to_rad(tracker.base_fov if tracker != null and tracker.running else 50.0)
	var vs := get_viewport().get_visible_rect().size
	var dist := 4.0   # feet or head cut off: a guess
	if b.position.y > 0.02 and b.end.y < 0.98 and b.size.y > 0.01:
		dist = clampf(1.7 / (b.size.y * 2.0 * tan(vfov / 2.0)), 0.5, 40.0)
	if _knows_place():
		var depth: float = tracker.center_depth()
		if depth > 0.3 and absf(b.get_center().x - 0.5) < 0.15:
			dist = depth   # ARCore measured it
	var a := h + atan((b.get_center().x - 0.5) * 2.0 * tan(vfov / 2.0) * vs.x / vs.y)
	return Vector2(sin(a), cos(a)) * dist


## How much to turn this phone's world so that -z points north (0 when ARCore is lined up);
## NAN without a compass.
func _north_turn() -> float:
	if _knows_place():
		return 0.0
	var h := _heading()
	if is_nan(h):
		return NAN
	var f := -cam.global_basis.z
	return atan2(f.x, -f.z) - h


func _throw_grenade() -> void:
	var before := nades.size()
	super._throw_grenade()
	if nades.size() == before:
		return
	var path: PackedVector3Array = nades.back().path
	var world := path if _knows_place() else PackedVector3Array()
	var north := PackedVector3Array()
	var turn := _north_turn()
	if not is_nan(turn):
		var feet := Vector3(cam.global_position.x, 0, cam.global_position.z)
		for q in path:
			north.append((q - feet).rotated(Vector3.UP, turn))
	Net.send_nade(world, north)


## Another player threw a grenade: draw it where it really flies.
func _on_nade_thrown(from: int, world: PackedVector3Array, north: PackedVector3Array) -> void:
	var path := PackedVector3Array()
	if world.size() > 1 and _knows_place():
		path = world
	elif north.size() > 1 and not _rel_of(from).is_empty():
		var turn := _north_turn()
		if not is_nan(turn):
			var off: Vector2 = _rel_of(from)[0]
			var base := Vector3(off.x, 0, -off.y)
			var feet := Vector3(cam.global_position.x, 0, cam.global_position.z)
			for q in north:
				path.append((base + q).rotated(Vector3.UP, -turn) + feet)
	if path.is_empty():
		_say("%s رمى قنبلة" % _player_name(from))
		_dbg_add("قنبلة من %s: لا يُعرف مكانها هنا" % _dbg_name(from))
		return
	var node := _sphere(self, path[0], 0.07, _mat(Color("#3E5A3A")))
	nades.append({"node": node, "path": path, "start": now, "remote": true})


func _player_name(id: int) -> String:
	return str(Net.players.get(id, {}).get("name", "لاعب"))


func _on_hit(_from: int, damage: int) -> void:
	_dbg_add("أصابك %s (%d)" % [_dbg_name(_from), damage])
	if not alive:
		return
	_hurt(damage)
	if hp <= 0.0:
		alive = false
		fire_held = 0
		sight = ""
		sights_owned.clear()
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
	if not running and not over and Net.round_no == 1:
		_align()   # the first round only: then everyone has walked away from the start
	super._process(delta)
	if not running and not over and now < _result_until:
		center_label.text = _result_text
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
	_gps_tick()
	_vision_tick()
	if _dbg != null and now >= _dbg_next:
		_dbg_tick()


## While aiming (or with the boxes on): look at a picture now and then.
func _vision_tick() -> void:
	vision.tracker = tracker if tracker != null and tracker.running else null
	if not _pending_shots.is_empty() and not vision.busy():
		_flush_shots({})   # the picture never came
	if vision.age() > 0.6 and cross_state != 0:
		cross_state = 0
		_boxes.queue_redraw()
	if not vision.available() or not alive or not running:
		return
	# while aiming: often; otherwise once a second, to know where the others are (grenades)
	if not vision.busy() and now >= _vision_next and (aiming or Settings.ai_boxes or Settings.ai_detect):
		if vision.request(Settings.ai_detect):
			_vision_next = now + (0.15 if aiming or Settings.ai_boxes else 1.0)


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
	mode_label.text = "الجولة %d" % Net.round_no
	time_label.text = "فريقك %d" % Net.alive_count(my_team)
	score_label.text = "العدو %d" % Net.alive_count(1 - my_team)
	if not running and not over:
		status_label.text = "قفوا جميعًا في المكان نفسه حتى تبدأ المباراة"
		if Net.round_no > 1:
			status_label.text = "النتيجة %s · الجولة %d تبدأ بعد قليل" % [_score_text(), Net.round_no]
		if tracker == null:
			status_label.text = "بدون ARCore: تُحسب الإصابات بالشارة أو بالـGPS"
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


## A round is over: "you won" or "you lost", then 5 seconds, then the next round.
func _on_round_end(winner: int, seed: int) -> void:
	var won := winner == my_team
	_result_text = "لقد فزت!" if won else "لقد خسرت"
	Sfx.play(Sfx.head if won else Sfx.empty)
	var kept := [hits, heads, shots]
	restart()   # full health, fresh guns, no sights
	hits = kept[0]
	heads = kept[1]
	shots = kept[2]
	countdown_end = now + RESULT_TIME + NEXT_COUNTDOWN
	_result_until = now + RESULT_TIME
	_pending_shots.clear()
	cross_state = 0
	# new loot for the new round, the same on every phone
	_close_box()
	for l in loot:
		l.node.queue_free()
	loot.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	_build_loot(rng)
	_send_hp()
	_refresh_others()
	_dbg_add("انتهت الجولة: %s · النتيجة %s" % [_result_text, _score_text()])


## Rounds won: your team first.
func _score_text() -> String:
	return "%d - %d" % [Net.wins[my_team], Net.wins[1 - my_team]]


func _on_match_end(winner: int) -> void:
	over = true
	running = false
	paused = false
	touches.clear()
	fire_held = 0
	var win := winner == my_team
	if Online.is_online():
		Online.report_match(win, kills)
	var card := _panel("النصر!" if win else "الهزيمة", "النتيجة %s" % _score_text())
	Ui.place(Ui.label(card, "الإصابات %d   ·   في الرأس %d" % [hits, heads], 14, Ui.MUTED,
			HORIZONTAL_ALIGNMENT_CENTER), 0.5, 0, 0, 100, 400, 22)
	_panel_button(card, 150, "العودة إلى الغرفة", Ui.ACCENT, Ui.ON_ACCENT, func(): quit.emit())
	_panel_button(card, 204, "خروج", Ui.LINE, Ui.TEXT, func(): leave_room.emit())


# ---------------- diagnosis panel (Settings.debug) ----------------
# A small box in the corner: where you are, where the others are, the delay to the room
# maker, and why hits were or were not counted. Updated twice a second, only when it is on.
# Everything also goes to a log that the pause menu copies, to paste to whoever fixes it.

const REASONS := {
	"no match": "الجولة لم تبدأ", "who": "لاعب غير معروف",
	"dead": "أحدكما خارج اللعب", "away": "اللاعب منقطع", "no place": "لا يُعرف مكان أحدكما",
	"too far": "بعيد جدًا", "damage": "ضرر غير صحيح", "not facing": "لست مواجهًا له (عند المضيف)",
	"too fast": "سرعة إطلاق زائدة", "blast place": "مكان الانفجار بعيد",
	"too many grenades": "قنابل كثيرة", "kind": "نوع غير معروف",
	"not alone": "ليس آخر لاعب متبقٍّ",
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
	Ui.place(bg, 0, 0, 12, 44, 330, 226)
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
		if not o.node.visible:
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
	var seen := "لا يعمل" if not vision.available() else "لا صورة بعد"
	if not vision.last.is_empty():
		var tags := []
		for t in vision.last.tags:
			tags.append(str(t.id))
		seen = "%d أشخاص · شارات [%s] · %d ms · قبل %.1f ث" % [vision.last.people.size(), ",".join(tags),
				int(vision.last.ms), vision.age()]
	l.append("الكشف: %s · شارتي %d" % [seen, Settings.tag_id])
	l.append("GPS: %s" % (_gps_status() if my_gps.is_empty() else "±%d م · قبل %d ث · %d لاعبين" % [int(my_gps[2]),
			int(_clock() - float(my_gps[3])), Net.gps.size()]))
	var ms := Time.get_ticks_msec()
	for id in others:
		var o: Dictionary = others[id]
		var st: Dictionary = Net.state.get(id, {})
		var age := "لم يصل" if not o.seen else "%d ms" % (ms - int(o.get("t", ms)))
		var g := "بلا GPS"
		if _seen.has(id) and _clock() - float(_seen[id][1]) <= SEEN_FOR:
			g = "رأيته قبل %d ث على %.0f م · " % [int(_clock() - float(_seen[id][1])), (_seen[id][0] as Vector2).length()] + g
		if Net.gps.has(id):
			g = "GPS ±%d م قبل %d ث" % [int(Net.gps[id][2]), int(_clock() - float(Net.gps[id][3]))]
			if not my_gps.is_empty():
				g += " · يبعد %.0f م" % Net.gps_offset(my_gps, Net.gps[id]).length()
		l.append("%s%s: %.1f م · آخر موقع %s · صحة %d · %s%s" % [_dbg_name(id), " (فريقي)" if o.team == my_team else "",
				Vector2(o.pos.x - p.x, o.pos.z - p.z).length(), age, int(st.get("hp", 0)), g,
				" · منقطع" if st.get("away", false) else ""])
	return l


## Why this phone has no GPS yet.
func _gps_status() -> String:
	if not Engine.has_singleton(vision.PLUGIN):
		return "لا يوجد"
	if not _gps_on:
		return "الإذن مرفوض" if _gps_tries >= 3 else "ينتظر الإذن"
	if not Engine.get_singleton(vision.PLUGIN).gpsEnabled():
		return "الموقع مطفأ في الهاتف"
	return "يبحث… (لا يعمل داخل المباني)"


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
