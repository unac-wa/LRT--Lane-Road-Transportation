extends Control

signal previewed(slides: Vector2)

## 两端各自使用 0–12 m 的刻度。退缩改变端面，保留节点位置和横向偏移。
const GRIP := 9.0
const STEP := 0.25

var _slides := Vector2.ZERO
var _draft := Vector2.ZERO
var _active := -1
var _press_x := 0.0


func _ready() -> void:
	custom_minimum_size = Vector2(112, 36)
	mouse_default_cursor_shape = CURSOR_HSIZE
	tooltip_text = "向内拖动 A / B 端面增加退缩，向外拖动减小（0–12 m）\nEsc 取消，节点和车道停止线退缩值不变"
	set_process_input(false)


func present(slides: Vector2) -> void:
	_slides = slides
	_cancel()


func preview_value(value: float, index: int) -> void:
	_draft[index] = value
	queue_redraw()


func clear_preview() -> void:
	_draft = _slides
	queue_redraw()


func _scale() -> float:
	return (size.x * 0.5 - GRIP * 2.0) / HudStyle.ARM_SLIDE_LIMIT


func _draw() -> void:
	var accent := HudChromeStyle.COLOR_ACCENT
	var from := GRIP + clampf(_draft.x, 0.0, HudStyle.ARM_SLIDE_LIMIT) * _scale()
	var to := size.x - GRIP - clampf(_draft.y, 0.0, HudStyle.ARM_SLIDE_LIMIT) * _scale()
	var y := size.y * 0.5
	draw_rect(Rect2(0, y - 10, size.x, 20), Color("#10151b"))
	draw_rect(Rect2(from, y - 10, to - from, 20), Color("#404852"))
	draw_dashed_line(Vector2(from, y), Vector2(to, y), HudChromeStyle.COLOR_MUTED, 1.5, 6.0)
	for i in 2:
		var x := from if i == 0 else to
		var center := Vector2(x, y)
		draw_circle(center, GRIP, accent if i == _active else Color("#342920"))
		draw_circle(center, GRIP, accent, false, 1.5, true)
		var ink := Color("#191d23") if i == _active else accent
		var dx := 2.0 if i == 0 else -2.0
		draw_polyline(PackedVector2Array([center + Vector2(-dx, -4), center + Vector2(dx, 0), center + Vector2(-dx, 4)]), ink, 2.0, true)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_active = int(event.position.x >= size.x * 0.5)
			_press_x = event.position.x
			set_process_input(true)
			queue_redraw()
		elif _active >= 0:
			_drag(event.position.x)
			var end := _active
			var value := _draft[end]
			_cancel()
			if not is_equal_approx(value, _slides[end]):
				HudLaneBus.end_slide_edited.emit(end == 1, value)
		accept_event()
	elif event is InputEventMouseMotion and _active >= 0:
		_drag(event.position.x)
		accept_event()


func _drag(x: float) -> void:
	var delta := (x - _press_x) * (1.0 if _active == 0 else -1.0)
	var value := _slides[_active] + snappedf(delta / _scale(), STEP)
	if is_zero_approx(delta):
		value = _slides[_active]
	elif absf(delta) < 3.0 and _draft[_active] == _slides[_active]:
		return
	_draft[_active] = clampf(value, 0.0, HudStyle.ARM_SLIDE_LIMIT)
	queue_redraw()
	previewed.emit(_draft)


func _cancel() -> void:
	_active = -1
	set_process_input(false)
	clear_preview()
	previewed.emit(_slides)


func _input(event: InputEvent) -> void:
	if event.is_action_pressed(&"cancel") or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT):
		_cancel()
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if _active >= 0 and (what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or (what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree())):
		_cancel()
