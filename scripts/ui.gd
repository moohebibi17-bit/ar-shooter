# Small helpers to build the interface from code, in the colors of the mockups.
class_name Ui
extends RefCounted

const BG := Color("#0B0E0D")
const PANEL := Color("#141A17D9")   # a bit see-through over the background
const PANEL_2 := Color("#1C2420E6")
const LINE := Color("#2B3530")
const ACCENT := Color("#F5B82E")
const ON_ACCENT := Color("#1A1203")
const TEXT := Color("#ECEFE9")
const MUTED := Color("#9BA79F")
const GREEN := Color("#5BD08A")
const RED := Color("#FF5D4F")
const LASER := Color("#3FD0E8")
const TEAM_A := Color("#4DA3FF")
const TEAM_B := Color("#FF7A2F")
const GRID := Color("#18201C")
const GLASS := Color(0.043, 0.055, 0.051, 0.72)
const ROUND := 999  # corner radius that makes a circle


## Puts c at anchor (ax, ay) of its parent, moved by (x, y), size w by h.
## The point (ax, ay) of c itself sits on that spot. y points down.
static func place(c: Control, ax: float, ay: float, x: float, y: float, w: float, h: float) -> Control:
	c.anchor_left = ax
	c.anchor_right = ax
	c.anchor_top = ay
	c.anchor_bottom = ay
	c.offset_left = x - ax * w
	c.offset_top = y - ay * h
	c.offset_right = c.offset_left + w
	c.offset_bottom = c.offset_top + h
	return c


static func fill(c: Control) -> Control:
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return c


static func style(color: Color, radius := 10, border := 0, border_color := Color.WHITE) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	if radius >= ROUND:
		s.set_corner_radius_all(radius)
	else:
		# cut corners: top-left and bottom-right cut, the other two nearly square
		var cut := clampi(radius, 8, 12) if radius > 4 else radius
		s.corner_radius_top_left = cut
		s.corner_radius_bottom_right = cut
		s.corner_radius_top_right = mini(radius, 2)
		s.corner_radius_bottom_left = mini(radius, 2)
		s.corner_detail = 1
	s.set_border_width_all(border)
	s.border_color = border_color
	s.anti_aliasing = true
	return s


## A plain colored box; it lets touches through.
static func box(parent: Node, color: Color, radius := 10, border := 0, border_color := Color.WHITE) -> Panel:
	var p := Panel.new()
	p.add_theme_stylebox_override("panel", style(color, radius, border, border_color))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(p)
	return p


static var _head: FontVariation
static var _body: Font

## Changa, heavy: titles, buttons and numbers.
static func head_font() -> Font:
	if _head == null:
		_head = FontVariation.new()
		_head.base_font = load("res://fonts/Changa.ttf")
		_head.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 700}
	return _head


static func body_font() -> Font:
	if _body == null:
		_body = load("res://fonts/Almarai-Bold.ttf")
	return _body


## A label in Changa (titles and numbers).
static func title(parent: Node, text: String, size: int, color: Color,
		align := HORIZONTAL_ALIGNMENT_RIGHT) -> Label:
	var l := label(parent, text, size, color, align)
	l.add_theme_font_override("font", head_font())
	return l


## A thin amber bar at the top right of a card.
static func accent_bar(card: Control, w := 110.0) -> void:
	place(box(card, ACCENT, 0), 1, 0, -12, 0, w, 3)


## The faint grid behind the screens.
static func grid(parent: Control, step := 36.0) -> Control:
	var g := Control.new()
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	g.draw.connect(func():
		var sz := g.size
		var x := 0.0
		while x < sz.x:
			g.draw_line(Vector2(x, 0), Vector2(x, sz.y), GRID, 1.0)
			x += step
		var y := 0.0
		while y < sz.y:
			g.draw_line(Vector2(0, y), Vector2(sz.x, y), GRID, 1.0)
			y += step)
	g.resized.connect(g.queue_redraw)
	parent.add_child(fill(g))
	return g


static func label(parent: Node, text: String, size: int, color: Color,
		align := HORIZONTAL_ALIGNMENT_RIGHT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.clip_text = false
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


static func button(parent: Node, text: String, bg: Color, fg: Color, size: int,
		on_press: Callable, radius := 10) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", head_font())
	b.add_theme_font_size_override("font_size", size)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(c, fg)
	b.add_theme_color_override("font_disabled_color", Color(fg, 0.35))
	paint(b, bg, radius)
	if on_press.is_valid():
		b.pressed.connect(func():
			Sfx.play(Sfx.click, 0.5)
			on_press.call())
	parent.add_child(b)
	return b


static func paint(b: Button, bg: Color, radius := 10, border := 0, border_color := Color.WHITE) -> void:
	b.add_theme_stylebox_override("normal", style(bg, radius, border, border_color))
	b.add_theme_stylebox_override("hover", style(bg, radius, border, border_color))
	b.add_theme_stylebox_override("pressed", style(bg.darkened(0.15), radius, border, border_color))
	b.add_theme_stylebox_override("hover_pressed", style(bg.darkened(0.15), radius, border, border_color))
	b.add_theme_stylebox_override("disabled", style(Color(bg, bg.a * 0.4), radius, border, border_color))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())


## A row of choices; 'enabled' may turn some off. The first one is on the right.
static func segmented(parent: Node, labels: Array, get_index: Callable, set_index: Callable,
		enabled: Callable, size: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)
	var buttons: Array[Button] = []
	var redraw := func():
		for i in buttons.size():
			var on: bool = get_index.call() == i
			paint(buttons[i], ACCENT if on else LINE, 8)
			for c in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
				buttons[i].add_theme_color_override(c, ON_ACCENT if on else TEXT)
	for i in labels.size():
		var b := button(row, str(labels[i]), LINE, TEXT, size, Callable())
		row.move_child(b, 0)   # first choice on the right
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.disabled = enabled.is_valid() and not enabled.call(i)
		buttons.append(b)
	for i in buttons.size():
		buttons[i].pressed.connect(func():
			Sfx.play(Sfx.click, 0.5)
			set_index.call(i)
			redraw.call())
	redraw.call()
	return row
