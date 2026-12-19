# The logo, drawn in code: a hexagon shield with a scope and a laser line.
# With 'wordmark' on, it also writes "AR SHOOTER" next to it, slanted.
class_name Logo
extends Control

@export var wordmark := false
@export var word_size := 40


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


func _draw() -> void:
	if wordmark:
		_draw_word()
	else:
		draw_shield(self, Rect2(Vector2.ZERO, size))


## Draws the shield inside r (it keeps its own shape, 120 by 132).
static func draw_shield(c: CanvasItem, r: Rect2) -> void:
	var k := minf(r.size.x / 120.0, r.size.y / 132.0)
	var o := r.position + (r.size - Vector2(120, 132) * k) / 2.0
	var p := func(x: float, y: float) -> Vector2: return o + Vector2(x, y) * k
	var outer := PackedVector2Array([p.call(60, 4), p.call(114, 34), p.call(114, 98), p.call(60, 128), p.call(6, 98), p.call(6, 34)])
	var inner := PackedVector2Array([p.call(60, 16), p.call(103, 40), p.call(103, 92), p.call(60, 116), p.call(17, 92), p.call(17, 40)])
	c.draw_colored_polygon(outer, Ui.PANEL)
	outer.append(outer[0])
	inner.append(inner[0])
	c.draw_polyline(inner, Ui.LINE, 2.0 * k, true)
	c.draw_polyline(outer, Ui.ACCENT, 4.0 * k, true)
	c.draw_arc(p.call(60, 66), 28 * k, 0, TAU, 48, Ui.TEXT, 3.5 * k, true)
	for l in [[60, 28, 60, 46], [60, 86, 60, 104], [22, 66, 40, 66], [80, 66, 98, 66]]:
		c.draw_line(p.call(l[0], l[1]), p.call(l[2], l[3]), Ui.TEXT, 3.5 * k, true)
	c.draw_line(p.call(30, 96), p.call(88, 38), Ui.LASER, 3.0 * k, true)
	c.draw_circle(p.call(60, 66), 5 * k, Ui.ACCENT, true, -1, true)


func _draw_word() -> void:
	var f := Ui.head_font()
	var fs := word_size
	var ar_w := f.get_string_size("AR", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var all_w := ar_w + fs * 0.25 + f.get_string_size("SHOOTER", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var base := f.get_ascent(fs)
	# slant to the right (skewX -8°), centered in the box
	var t := Transform2D(Vector2(1, 0), Vector2(-tan(deg_to_rad(8)), 1), Vector2((size.x - all_w) / 2.0, (size.y - f.get_height(fs)) / 2.0 + base))
	draw_set_transform_matrix(t)
	draw_string(f, Vector2.ZERO, "AR", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Ui.ACCENT)
	draw_string(f, Vector2(ar_w + fs * 0.25, 0), "SHOOTER", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Ui.TEXT)
	draw_set_transform_matrix(Transform2D.IDENTITY)
