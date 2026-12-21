# Shows the phone's back camera full screen, behind the 3D game.
# Godot gives the picture as two textures (brightness and color); the shader joins them.
extends CanvasLayer

signal status_changed(text: String)

const SHADER := """
shader_type canvas_item;
uniform sampler2D y_tex : filter_linear;
uniform sampler2D uv_tex : filter_linear;
uniform bool rgb_mode = false;
uniform int colors = 0;          // 0 normal, 1 blue and red swapped, 2 black and white
uniform int rot = 0;            // quarter turns, clockwise
uniform vec2 img_size = vec2(640.0, 480.0);
uniform vec2 screen_size = vec2(844.0, 390.0);
uniform float zoom = 1.0;       // aiming makes the picture bigger

void fragment() {
	vec2 disp = (rot % 2 == 1) ? img_size.yx : img_size;
	float s = max(screen_size.x / disp.x, screen_size.y / disp.y);   // fill the screen, crop the rest
	vec2 scaled = disp * s;
	vec2 p = ((UV - 0.5) / zoom + 0.5) * screen_size;
	p = (p - (screen_size - scaled) * 0.5) / scaled;
	vec2 q = p;
	if (rot == 1) q = vec2(p.y, 1.0 - p.x);
	else if (rot == 2) q = vec2(1.0 - p.x, 1.0 - p.y);
	else if (rot == 3) q = vec2(1.0 - p.y, p.x);
	if (rgb_mode) {
		COLOR = vec4(texture(y_tex, q).rgb, 1.0);
	} else {
		float y = texture(y_tex, q).r;
		vec2 c = texture(uv_tex, q).rg - vec2(0.5);
		if (colors == 1) c = c.yx;
		if (colors == 2) c = vec2(0.0);
		COLOR = vec4(y + 1.402 * c.y, y - 0.344136 * c.x - 0.714136 * c.y, y + 1.772 * c.x, 1.0);
	}
}
"""

## With ARCore: ARCore draws the camera straight into an ExternalTexture on the GPU
## (no copy, no delay). bl/br/tl/tr say where the screen's corners fall on it.
const OES_SHADER := """
shader_type canvas_item;
uniform samplerExternalOES cam;
uniform vec2 bl = vec2(0.0, 1.0);
uniform vec2 br = vec2(1.0, 1.0);
uniform vec2 tl = vec2(0.0, 0.0);
uniform vec2 tr = vec2(1.0, 0.0);
uniform float zoom = 1.0;
uniform int colors = 0;

void fragment() {
	vec2 p = (UV - 0.5) / zoom + 0.5;
	vec2 q = mix(mix(tl, tr, p.x), mix(bl, br, p.x), p.y);
	vec3 c = texture(cam, q).rgb;
	if (colors == 2) c = vec3(dot(c, vec3(0.299, 0.587, 0.114)));
	COLOR = vec4(c, 1.0);
}
"""

## Picture height wanted for each camera quality: low, medium, high.
const HEIGHTS := [480, 720, 1080]

var feed: CameraFeed
## With ARCore, the picture comes from the plugin instead of Godot's camera
var tracker: Node = null
var _last_frame := -1
var _ar_y: ImageTexture
var _ar_uv: ImageTexture
var _rect: ColorRect
var _mat: ShaderMaterial
var _auto_rot := 0
var _format_name := ""
var _info: Label
var _info_next := 0.0
var _y_tex: CameraTexture
var _uv_tex: CameraTexture
var _oes: ExternalTexture
var _oes_mat: ShaderMaterial
var _oes_on := false
var _oes_wait := 0.0
var _corners := PackedFloat32Array()
var _img_size := Vector2(640, 480)
## Some phones send the color part in a way Godot reads wrong (all red or green):
## then the picture is shown in black and white and the person finder gets no colors.
var colors_bad := false
var _col_next := 0.0
var _col_bad_count := 0
var _col_checks := 0
var zoom := 1.0


func _ready() -> void:
	layer = -1   # behind the 3D world (the environment draws layers up to -1 as background)
	_rect = ColorRect.new()
	_rect.color = Color.BLACK
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = Shader.new()
	_mat.shader.code = SHADER
	add_child(Ui.fill(_rect))
	# small line at the bottom with what the camera sends: helps to fix a wrong picture
	_info = Ui.label(self, "", 10, Color(1, 1, 1, 0.6), HORIZONTAL_ALIGNMENT_LEFT)
	_info.z_index = 100
	Ui.place(_info, 0, 1, 8, -2, 600, 14)
	if OS.get_name() == "Android" and not OS.request_permission("CAMERA"):
		status_changed.emit.call_deferred("اسمح للعبة باستخدام الكاميرا")
		get_tree().on_request_permissions_result.connect(_on_permission)
		return
	_start.call_deferred()


## ARCore did not work: use Godot's own camera instead.
func use_plain_camera() -> void:
	tracker = null
	_rect.material = null
	_start()


func set_zoom(z: float) -> void:
	zoom = z
	_mat.set_shader_parameter("zoom", z)
	if _oes_mat != null:
		_oes_mat.set_shader_parameter("zoom", z)


func _on_permission(permission: String, granted: bool) -> void:
	if not permission.ends_with("CAMERA"):
		return
	if granted:
		_start()
	else:
		status_changed.emit("لا يمكن لعب هذا الوضع بدون الكاميرا")


func _start() -> void:
	if tracker != null:
		tracker.start()
		_mat.set_shader_parameter("rgb_mode", false)
		apply_rotation()
		# the fast way: ARCore draws into our texture on the GPU
		_oes = ExternalTexture.new()
		_oes.size = Vector2(1920, 1080)
		_oes_mat = ShaderMaterial.new()
		_oes_mat.shader = Shader.new()
		_oes_mat.shader.code = OES_SHADER
		_oes_mat.set_shader_parameter("cam", _oes)
		_oes_wait = 0.0
		status_changed.emit("")
		return
	CameraServer.monitoring_feeds = true
	var feeds := CameraServer.feeds()
	for f in feeds:
		if f.get_position() == CameraFeed.FEED_BACK:
			feed = f
			break
	if feed == null and feeds.size() > 0:
		feed = feeds[0]
	if feed == null:
		status_changed.emit("لم يتم العثور على كاميرا في هذا الهاتف")
		return

	var size := _pick_format()
	_auto_rot = posmod(roundi(rad_to_deg(feed.feed_transform.get_rotation()) / 90.0), 4)
	feed.feed_is_active = true
	if not feed.feed_is_active:
		status_changed.emit("تعذّر تشغيل الكاميرا")
		return

	var y_tex := CameraTexture.new()
	y_tex.camera_feed_id = feed.get_id()
	y_tex.which_feed = CameraServer.FEED_Y_IMAGE
	y_tex.camera_is_active = true
	var uv_tex := CameraTexture.new()
	uv_tex.camera_feed_id = feed.get_id()
	uv_tex.which_feed = CameraServer.FEED_CBCR_IMAGE
	_y_tex = y_tex
	_uv_tex = uv_tex
	_mat.set_shader_parameter("y_tex", y_tex)
	_mat.set_shader_parameter("uv_tex", uv_tex)
	_mat.set_shader_parameter("rgb_mode", feed.get_datatype() == CameraFeed.FEED_RGB)
	_mat.set_shader_parameter("img_size", size)
	_img_size = size
	_rect.material = _mat
	apply_rotation()
	status_changed.emit("")


## Chooses the smallest picture that is good enough: less work, less heat.
func _pick_format() -> Vector2:
	var want: int = HEIGHTS[clampi(Settings.camera_quality, 0, 2)]
	var best := -1
	var best_score := INF
	var formats: Array = feed.get_formats()
	for i in formats.size():
		var f: Dictionary = formats[i]
		var w := int(f.get("width", 0))
		var h := int(f.get("height", 0))
		if w <= 0 or h <= 0:
			continue
		var score := absf(mini(w, h) - want) + (0.0 if str(f.get("format", "")).begins_with("YUV") else 5000.0)
		if float(maxi(w, h)) / mini(w, h) < 1.5:
			score += 200.0   # prefer wide pictures: the screen is wide
		if score < best_score:
			best_score = score
			best = i
	if best < 0:
		return Vector2(640, 480)
	feed.set_format(best, {})
	_format_name = "%sx%s %s" % [formats[best].width, formats[best].height, formats[best].get("format", "")]
	return Vector2(int(formats[best].width), int(formats[best].height))


## Turns the picture by the automatic amount plus the player's fixes from the settings.
func apply_rotation() -> void:
	_mat.set_shader_parameter("rot", posmod(_auto_rot + Settings.camera_rotation, 4))
	var c := Settings.camera_colors
	if c == 0 and colors_bad:
		c = 2
	_mat.set_shader_parameter("colors", c)
	if _oes_mat != null:
		_oes_mat.set_shader_parameter("colors", Settings.camera_colors)


func _process(_delta: float) -> void:
	if _rect.material != null:
		_mat.set_shader_parameter("screen_size", get_viewport().get_visible_rect().size)
	if tracker != null and tracker.running:
		_update_ar_picture()
	var now := Time.get_ticks_msec() / 1000.0
	if tracker != null and tracker.running and now >= _info_next:
		_info_next = now + 2.0
		var st: String = tracker.status()
		_info.text = ("GPU · " if _oes_on else "") + "ARCore %s · %s · الأرض %s · العمق %.1f" % [st, "يتتبّع" if tracker.tracking else "يبحث",
				"وُجدت" if tracker.floor_found else "-", tracker.center_depth()]
	if feed != null and tracker == null and now >= _col_next:
		_check_colors(now)
	if feed != null and now >= _info_next:
		_info_next = now + 2.0
		_info.text = "%s · t%d · r%d+%d · c%d%s" % [_format_name, feed.get_datatype(), _auto_rot,
				Settings.camera_rotation, Settings.camera_colors, _sample()] + (" · ألوان خاطئة: أبيض وأسود" if colors_bad else "")


## Puts the newest ARCore picture on screen.
func _update_ar_picture() -> void:
	var p: Object = tracker.plugin
	if _oes != null and not _oes_on and _oes_wait < 2.0:
		# hand our texture to ARCore once Godot has made it; if it never comes, copy pictures instead
		_oes_wait += get_process_delta_time()
		var tid := _oes.get_external_texture_id()
		if tid != 0:
			p.useTexture(tid)
			_oes_on = true
			_rect.material = _oes_mat
		return
	if _oes_on:
		var c: PackedFloat32Array = p.getScreenUV()
		if c.size() == 8 and c != _corners and (c[0] != 0.0 or c[2] != 0.0 or c[4] != 0.0):
			_corners = c
			_oes_mat.set_shader_parameter("bl", Vector2(c[0], c[1]))
			_oes_mat.set_shader_parameter("br", Vector2(c[2], c[3]))
			_oes_mat.set_shader_parameter("tl", Vector2(c[4], c[5]))
			_oes_mat.set_shader_parameter("tr", Vector2(c[6], c[7]))
		return
	var id: int = p.getFrameId()
	if id == _last_frame or id == 0:
		return
	_last_frame = id
	var info: PackedInt32Array = p.getImageInfo()
	var w := info[0]
	var h := info[1]
	if w <= 0 or h <= 0:
		return
	var yi := Image.create_from_data(w, h, false, Image.FORMAT_R8, p.getImageY())
	var uvi := Image.create_from_data(w / 2, h / 2, false, Image.FORMAT_RG8, p.getImageUV())
	if _ar_y == null or _ar_y.get_width() != w:
		_ar_y = ImageTexture.create_from_image(yi)
		_ar_uv = ImageTexture.create_from_image(uvi)
		_mat.set_shader_parameter("y_tex", _ar_y)
		_mat.set_shader_parameter("uv_tex", _ar_uv)
		_mat.set_shader_parameter("img_size", Vector2(w, h))
		_auto_rot = info[2]
		apply_rotation()
		_rect.material = _mat
	else:
		_ar_y.update(yi)
		_ar_uv.update(uvi)


## Quarter turns that make the camera picture upright on the screen.
func turns() -> int:
	return posmod(_auto_rot + Settings.camera_rotation, 4)


## Godot's own camera (no ARCore): the picture now, to look for people and markers.
## [brightness bytes, color bytes (half size, two a pixel), width, height], or [] if none.
func picture() -> Array:
	if _y_tex == null:
		return []
	var y: Image = _y_tex.get_image()
	if y == null or y.is_empty():
		return []
	var uv := PackedByteArray()
	if y.get_format() != Image.FORMAT_R8 and y.get_format() != Image.FORMAT_L8:
		y = y.duplicate()
		y.convert(Image.FORMAT_L8)   # a color picture: the brightness is enough for markers
	elif _uv_tex != null and not colors_bad:
		var c: Image = _uv_tex.get_image()
		if c != null and not c.is_empty() and c.get_format() == Image.FORMAT_RG8:
			uv = c.get_data()
	return [y.get_data(), uv, y.get_width(), y.get_height()]


## A place on the upright picture (0..1) -> on the screen (0..1), before the aim zoom.
## The picture fills the screen and the rest is cut, as the shader does.
func upright_to_view(p: Vector2) -> Vector2:
	var screen := get_viewport().get_visible_rect().size
	var disp := Vector2(_img_size.y, _img_size.x) if turns() % 2 == 1 else _img_size
	var s := maxf(screen.x / disp.x, screen.y / disp.y)
	var scaled := disp * s
	return (p * scaled + (screen - scaled) * 0.5) / screen


## Looks at the color part of the picture now and then: a real scene is about grey on average
## (both values near 128). Far from it three times in a row means the phone's colors come wrong.
func _check_colors(now: float) -> void:
	_col_checks += 1
	_col_next = now + (1.0 if _col_checks < 20 else 5.0)
	if colors_bad or _uv_tex == null or feed.get_datatype() == CameraFeed.FEED_RGB:
		return
	var y: Image = _y_tex.get_image() if _y_tex != null else null
	if y == null or y.is_empty():
		return   # no picture yet
	var img: Image = _uv_tex.get_image()
	var bad := img == null or img.is_empty() or img.get_format() != Image.FORMAT_RG8
	if not bad:
		var su := 0.0
		var sv := 0.0
		var n := 0
		for i in 8:
			for j in 8:
				var c := img.get_pixel(img.get_width() * (i * 2 + 1) / 16, img.get_height() * (j * 2 + 1) / 16)
				su += c.r8
				sv += c.g8
				n += 1
		bad = absf(su / n - 128.0) > 40.0 or absf(sv / n - 128.0) > 40.0
	_col_bad_count = _col_bad_count + 1 if bad else 0
	if _col_bad_count >= 3:
		colors_bad = true
		apply_rotation()


## Reads the middle of the picture (brightness, then the two color values).
func _sample() -> String:
	var out := ""
	for t in [_y_tex, _uv_tex]:
		if t == null:
			continue
		var img: Image = t.get_image()
		if img == null or img.is_empty():
			out += " · -"
			continue
		var c := img.get_pixel(img.get_width() / 2, img.get_height() / 2)
		out += " · %d,%d,%d" % [c.r8, c.g8, c.b8]
	return out


func _exit_tree() -> void:
	if tracker != null:
		return
	if feed != null:
		feed.feed_is_active = false
	CameraServer.monitoring_feeds = false
