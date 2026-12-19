# ARCore, through the game's Android plugin: where the phone is in the room
# (it follows you when you walk), the floor, and the camera picture.
extends Node

const PLUGIN := "ArShooterAR"

var plugin: Object = null
var running := false
var tracking := false
var pose := Transform3D()        # the phone, in the game's world: floor at y = 0
var floor_found := false
var base_fov := 62.0             # what the camera picture shows, top to bottom, in degrees
var _floor_offset := 1.4         # until the floor is found, guess the phone is 1.4 m above it


static func plugin_present() -> bool:
	return Engine.has_singleton(PLUGIN)


## 2 = this phone can use ARCore, 1 = still checking, 0 = no.
static func availability() -> int:
	if not plugin_present():
		return 0
	return Engine.get_singleton(PLUGIN).availability()


func start() -> void:
	plugin = Engine.get_singleton(PLUGIN)
	plugin.start()
	running = true


func _exit_tree() -> void:
	if running and plugin != null:
		plugin.stop()
	running = false


func status() -> String:
	return plugin.getStatus() if plugin != null else ""


func update(screen: Vector2) -> void:
	if not running:
		return
	var p: PackedFloat32Array = plugin.getPose()
	if p.size() < 8:
		return
	tracking = int(p[7]) == 2
	var fy: float = plugin.getFloorY()
	if not is_nan(fy):
		floor_found = true
		_floor_offset = lerpf(_floor_offset, -fy, 0.1)
	pose = Transform3D(Basis(Quaternion(p[3], p[4], p[5], p[6]).normalized()),
			Vector3(p[0], p[1] + _floor_offset, p[2]))
	# ARCore says exactly how much of the camera the screen shows (when it draws into our texture)
	var pf: float = plugin.getProjectionFov()
	if pf > 1.0:
		base_fov = pf
		return
	var k: PackedFloat32Array = plugin.getIntrinsics()
	if k.size() == 4 and k[1] > 0.0 and k[2] > 0.0:
		# the picture fills the screen and the rest is cut: see how much of its height shows
		var s := maxf(screen.x / k[2], screen.y / k[3])
		base_fov = rad_to_deg(2.0 * atan(screen.y / s / 2.0 / k[1]))


## How far the real thing in the middle of the screen is (a wall, a person), or -1.
func center_depth() -> float:
	return plugin.getCenterDepth() if plugin != null else -1.0
