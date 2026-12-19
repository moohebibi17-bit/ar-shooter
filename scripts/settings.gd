# Player settings, saved on the phone between sessions.
extends Node

const FPS_OPTIONS := [30, 45, 60, 90]
const PATH := "user://settings.cfg"

var fps := 60
var sensitivity := 60        # aim sensitivity, 1 to 100
var volume := 80             # 0 to 100
var vibration := true
var battery_saver := true    # draws the 3D view at 75%: less heat
var camera_quality := 1      # for the camera modes: 0 low, 1 medium, 2 high
var player_name := ""
var best_training := 0
var best_camera := 0
var camera_colors := 0     # 0 normal, 1 colors swapped, 2 black and white: a fix if a phone shows wrong colors
var camera_rotation := 0  # quarter turns the player added, if the picture shows turned


func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) == OK:
		fps = cfg.get_value("s", "fps", fps)
		sensitivity = cfg.get_value("s", "sens", sensitivity)
		volume = cfg.get_value("s", "vol", volume)
		vibration = cfg.get_value("s", "vib", vibration)
		battery_saver = cfg.get_value("s", "saver", battery_saver)
		camera_quality = cfg.get_value("s", "camq", camera_quality)
		best_training = cfg.get_value("s", "best", best_training)
		player_name = cfg.get_value("s", "name", player_name)
		best_camera = cfg.get_value("s", "best_cam", best_camera)
		camera_rotation = cfg.get_value("s", "cam_rot", camera_rotation)
		camera_colors = cfg.get_value("s", "cam_col", camera_colors)
	if player_name == "":
		player_name = "لاعب %d" % randi_range(100, 999)
	apply()


func save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("s", "fps", fps)
	cfg.set_value("s", "sens", sensitivity)
	cfg.set_value("s", "vol", volume)
	cfg.set_value("s", "vib", vibration)
	cfg.set_value("s", "saver", battery_saver)
	cfg.set_value("s", "camq", camera_quality)
	cfg.set_value("s", "best", best_training)
	cfg.set_value("s", "name", player_name)
	cfg.set_value("s", "best_cam", best_camera)
	cfg.set_value("s", "cam_rot", camera_rotation)
	cfg.set_value("s", "cam_col", camera_colors)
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


func vibrate() -> void:
	if vibration:
		Input.vibrate_handheld(40)
