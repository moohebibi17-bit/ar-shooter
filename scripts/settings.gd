# Player settings, saved on the phone between sessions.
extends Node

const FPS_OPTIONS := [30, 45, 60, 90]
const PATH := "user://settings.cfg"

var fps := 60
var sensitivity := 60        # aim sensitivity, 1 to 100
var volume := 80             # 0 to 100
var vibration := true
var debug := false          # the diagnosis panel in room matches
var battery_saver := true    # draws the 3D view at 75%: less heat
var camera_quality := 1      # for the camera modes: 0 low, 1 medium, 2 high
var player_name := ""
var best_training := 0
var best_camera := 0
var camera_colors := 0     # 0 normal, 1 colors swapped, 2 black and white: a fix if a phone shows wrong colors
var camera_rotation := 0  # quarter turns the player added, if the picture shows turned

# ---- the buttons in the game: where they sit, how big, how see-through
## id -> [base width, base height, name shown in the controls screen]
const BUTTONS := {
	"aim": [88, 88, "تصويب"],
	"fire": [88, 88, "إطلاق"],
	"reload": [50, 50, "تلقيم"],
	"nade": [50, 50, "قنبلة"],
	"slot0": [136, 44, "السلاح 1"],
	"slot1": [136, 44, "السلاح 2"],
	"open": [64, 64, "فتح"],
	"sight": [76, 44, "المنظار"],
}
## id -> [center x, center y (parts of the screen, 0 to 1), size]
const DEFAULT_LAYOUT := {
	"aim": [0.104, 0.749, 1.0],
	"fire": [0.905, 0.749, 1.0],
	"reload": [0.802, 0.808, 1.0],
	"nade": [0.909, 0.536, 1.0],
	"slot0": [0.584, 0.908, 1.0],
	"slot1": [0.416, 0.908, 1.0],
	"open": [0.70, 0.56, 1.0],
	"sight": [0.27, 0.908, 1.0],
}
var layout := {}
var button_opacity := 100    # 30 to 100
var server_url := ""         # the game's server, as latest.json last said
var online_id := ""          # your player ID on the server
var online_token := ""       # proves to the server this phone is you (never shown)
var room_online := false     # rooms: false = same Wi-Fi, true = mobile data (through the server)
var account := ""            # "" = not chosen yet, "google" = signed in, "none" = plays without an account (Wi-Fi only)
var google_client := ""      # the Web client ID (from latest.json): accounts are on when it is set
var player_key := ""         # stays the same on this phone: lets a room know you when you come back
var aim_hold := true         # true: hold the aim button to aim; false: tap to turn it on and off
var ai_detect := true        # rooms: the person finder checks there is a real person under the cross
var ai_boxes := false        # rooms: green boxes around people all the time (strong phones)
var shake := true            # the screen shakes a little with each shot
var tag_id := -1             # the number of your vest marker (0..586)


func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) == OK:
		fps = cfg.get_value("s", "fps", fps)
		sensitivity = cfg.get_value("s", "sens", sensitivity)
		volume = cfg.get_value("s", "vol", volume)
		vibration = cfg.get_value("s", "vib", vibration)
		debug = cfg.get_value("s", "debug", debug)
		battery_saver = cfg.get_value("s", "saver", battery_saver)
		camera_quality = cfg.get_value("s", "camq", camera_quality)
		best_training = cfg.get_value("s", "best", best_training)
		player_name = cfg.get_value("s", "name", player_name)
		best_camera = cfg.get_value("s", "best_cam", best_camera)
		camera_rotation = cfg.get_value("s", "cam_rot", camera_rotation)
		camera_colors = cfg.get_value("s", "cam_col", camera_colors)
		layout = cfg.get_value("s", "layout", layout)
		button_opacity = cfg.get_value("s", "btn_alpha", button_opacity)
		aim_hold = cfg.get_value("s", "aim_hold", aim_hold)
		online_id = cfg.get_value("s", "oid", online_id)
		server_url = cfg.get_value("s", "server", server_url)
		room_online = cfg.get_value("s", "room_online", room_online)
		online_token = cfg.get_value("s", "otok", online_token)
		player_key = cfg.get_value("s", "pkey", player_key)
		account = cfg.get_value("s", "account", account)
		google_client = cfg.get_value("s", "gclient", google_client)
		ai_detect = cfg.get_value("s", "ai", ai_detect)
		ai_boxes = cfg.get_value("s", "ai_boxes", ai_boxes)
		shake = cfg.get_value("s", "shake", shake)
		tag_id = cfg.get_value("s", "tag", tag_id)
	if player_name == "":
		player_name = "لاعب %d" % randi_range(100, 999)
	if tag_id < 0:
		tag_id = randi_range(0, 586)
		save()
	if player_key == "":
		player_key = Crypto.new().generate_random_bytes(16).hex_encode()
		save()
	apply()


func save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("s", "fps", fps)
	cfg.set_value("s", "sens", sensitivity)
	cfg.set_value("s", "vol", volume)
	cfg.set_value("s", "vib", vibration)
	cfg.set_value("s", "debug", debug)
	cfg.set_value("s", "saver", battery_saver)
	cfg.set_value("s", "camq", camera_quality)
	cfg.set_value("s", "best", best_training)
	cfg.set_value("s", "name", player_name)
	cfg.set_value("s", "best_cam", best_camera)
	cfg.set_value("s", "cam_rot", camera_rotation)
	cfg.set_value("s", "cam_col", camera_colors)
	cfg.set_value("s", "layout", layout)
	cfg.set_value("s", "btn_alpha", button_opacity)
	cfg.set_value("s", "aim_hold", aim_hold)
	cfg.set_value("s", "oid", online_id)
	cfg.set_value("s", "server", server_url)
	cfg.set_value("s", "room_online", room_online)
	cfg.set_value("s", "otok", online_token)
	cfg.set_value("s", "pkey", player_key)
	cfg.set_value("s", "account", account)
	cfg.set_value("s", "gclient", google_client)
	cfg.set_value("s", "ai", ai_detect)
	cfg.set_value("s", "ai_boxes", ai_boxes)
	cfg.set_value("s", "shake", shake)
	cfg.set_value("s", "tag", tag_id)
	cfg.save(PATH)


## 90 FPS is offered only on screens that can show it.
func supports(f: int) -> bool:
	if f <= 60:
		return true
	return DisplayServer.screen_get_refresh_rate() >= f - 1


func apply() -> void:
	Engine.max_fps = fps if supports(fps) else 60
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(volume / 100.0, 0.0001)))
	get_tree().root.scaling_3d_scale = 0.75 if battery_saver else 1.0
	save()


func vibrate(ms := 40, strength := -1.0) -> void:
	if vibration:
		Input.vibrate_handheld(ms, strength)


## Where button id sits: [center x, center y, size].
func button_place(id: String) -> Array:
	var v: Array = layout.get(id, DEFAULT_LAYOUT[id])
	return v if v.size() == 3 else DEFAULT_LAYOUT[id]


## Puts control c where the player chose for button id.
func lay(c: Control, id: String) -> void:
	var p := button_place(id)
	var w: float = BUTTONS[id][0] * p[2]
	var h: float = BUTTONS[id][1] * p[2]
	# keep left as left, even when the phone's language is Arabic (Godot flips the screen then)
	c.layout_direction = Control.LAYOUT_DIRECTION_LTR
	c.anchor_left = p[0]
	c.anchor_right = p[0]
	c.anchor_top = p[1]
	c.anchor_bottom = p[1]
	c.offset_left = -w / 2.0
	c.offset_right = w / 2.0
	c.offset_top = -h / 2.0
	c.offset_bottom = h / 2.0
