extends Control

signal range_changed(start: float, end: float)
signal core_changed(core: Vector2)

const PAD := 8.0
var length := 0.0
var limits := Vector2.ZERO
var selection := Vector2.ZERO
var occupied: Array[Dictionary] = []
var core := Vector2.ZERO
var _anchor := 0.0
var _dragging_range := false
var _moving := false
var _move_offset := 0.0
var _move_length := 0.0
var _core_handle := -1


func _ready() -> void:
	custom_minimum_size.y = 39.0
	mouse_default_cursor_shape = CURSOR_HSIZE
	tooltip_text = "拖出区间，或拖动已有区间和两端"
	resized.connect(queue_redraw)


func _x(station: float) -> float:
	return PAD + station / maxf(length, 0.001) * maxf(size.x - PAD * 2.0, 1.0)


func _station(x: float) -> float:
	return clampf(snappedf((x - PAD) * length / maxf(size.x - 2.0 * PAD, 1.0), 0.1), limits.x, limits.y)


func _draw() -> void:
	var track := Rect2(Vector2(PAD, 8), Vector2(maxf(size.x - PAD * 2, 1.0), 10))
	draw_rect(track, HudChromeStyle.COLOR_DIM.darkened(0.45))
	if limits.y > limits.x:
		draw_rect(Rect2(_x(limits.x), 8, _x(limits.y) - _x(limits.x), 10), HudChromeStyle.COLOR_DIM)
	for record in occupied:
		var left := _x(float(record.start))
		var right := _x(float(record.end))
		draw_rect(Rect2(left, 9, maxf(right - left, 1.0), 8), HudChromeStyle.COLOR_ACCENT.darkened(0.4))
	if selection.y > selection.x:
		var accent := HudChromeStyle.COLOR_ACCENT
		draw_rect(Rect2(_x(selection.x), 6, _x(selection.y) - _x(selection.x), 14), accent.darkened(0.55))
		if core.y > core.x:
			draw_rect(Rect2(_x(core.x), 6, _x(core.y) - _x(core.x), 14), accent)
			for value in [core.x, core.y]:
				if value > selection.x and value < selection.y:
					draw_line(Vector2(_x(value), 7), Vector2(_x(value), 20), Color.WHITE, 1.0)
		for value in [selection.x, selection.y]:
			draw_line(Vector2(_x(value), 3), Vector2(_x(value), 23), accent, 2.0)
	var font := get_theme_default_font()
	var label := "B · %.1f m" % length
	draw_string(font, Vector2(PAD, 35), "A · 0 m", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, HudChromeStyle.COLOR_MUTED)
	draw_string(font, Vector2(size.x - PAD - font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x, 35),
		label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, HudChromeStyle.COLOR_MUTED)


func _gui_input(event: InputEvent) -> void:
	if limits.y <= limits.x:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			var station := _station(event.position.x)
			_moving = false
			_core_handle = -1
			_anchor = station
			if selection.y > selection.x:
				if absf(event.position.x - _x(selection.x)) <= 6.0:
					_anchor = selection.y
				elif absf(event.position.x - _x(selection.y)) <= 6.0:
					_anchor = selection.x
				elif core.y > core.x and core.x > selection.x and absf(event.position.x - _x(core.x)) <= 5.0:
					_core_handle = 0
				elif core.y > core.x and core.y < selection.y and absf(event.position.x - _x(core.y)) <= 5.0:
					_core_handle = 1
				elif station > selection.x and station < selection.y:
					_moving = true
					_move_offset = station - selection.x
					_move_length = selection.y - selection.x
			_dragging_range = true
		else:
			_dragging_range = false
		accept_event()
	elif event is InputEventMouseMotion and _dragging_range:
		if (event.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_dragging_range = false
			return
		var station := _station(event.position.x)
		if _core_handle == 0:
			core_changed.emit(Vector2(clampf(station, selection.x + 0.01, core.y - 0.01), core.y))
		elif _core_handle == 1:
			core_changed.emit(Vector2(core.x, clampf(station, core.x + 0.01, selection.y - 0.01)))
		elif _moving:
			var start := clampf(station - _move_offset, limits.x, maxf(limits.x, limits.y - _move_length))
			range_changed.emit(start, start + _move_length)
		else:
			range_changed.emit(minf(station, _anchor), maxf(station, _anchor))
		accept_event()
