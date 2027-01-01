extends Control

# Times are local to one cycle. The simulation has already applied its offset.
signal seeked(seconds: float)

const COLORS := [Color("#61dd9b"), Color("#ffd068"), Color("#ff7974")]
const LABELS := ["绿灯", "黄灯", "全红"]
var plan: SignalPlan
var selected := -1
var cursor := -1.0


func configure(next: SignalPlan, phase: int) -> void:
	plan = next
	selected = phase
	queue_redraw()


func time_before(index: int, state := 0) -> float:
	var total := 0.0
	for i in range(index + 1):
		var phase := plan.phases[i]
		if i < index or state > 0:
			total += phase.green
		if i < index or state > 1:
			total += phase.yellow
		if i < index or state > 2:
			total += phase.all_red
	return total


func _time_at(x: float) -> float:
	var cycle := plan.cycle_length()
	return clampf(x / maxf(size.x, 1.0) * cycle, 0.0, maxf(0.0, cycle - 0.00001))


func _gui_input(event: InputEvent) -> void:
	if plan == null or plan.cycle_length() <= 0.0:
		return
	var click: bool = event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed
	var drag: bool = event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0
	if click or drag:
		seeked.emit(_time_at(event.position.x))
		accept_event()


func _get_tooltip(at_position: Vector2) -> String:
	if plan == null or plan.cycle_length() <= 0.0:
		return "请先设置相位时长"
	var seconds := _time_at(at_position.x)
	var window := plan.window_at(seconds, plan.cycle_length())
	return "%.1f 秒 · 相位 %d · %s剩余 %.1f 秒\n点击或拖动预览放行情况" % [
		seconds, int(window.x) + 1, LABELS[int(window.y)], window.z]


func _draw() -> void:
	if plan == null or plan.cycle_length() <= 0.0:
		return
	var scale_x := size.x / plan.cycle_length()
	var x := 0.0
	var font := get_theme_default_font()
	var ink := Color("#10171e")
	for i in plan.phases.size():
		var phase := plan.phases[i]
		var start := x
		var times: Array[float] = [phase.green, phase.yellow, phase.all_red]
		for state in times.size():
			var width := times[state] * scale_x
			if width > 0.0:
				draw_rect(Rect2(x, 5, width, size.y - 10), COLORS[state])
				x += width
		var length := x - start
		if length > 2.0:
			draw_rect(Rect2(start, 5, 2, size.y - 10), ink)
			if i == selected:
				draw_rect(Rect2(start + 1, size.y - 3, length - 2, 2), Color.WHITE)
		if length > 24.0:
			var label := "相位 %d" % (i + 1) if length >= 65 else str(i + 1)
			draw_string(font, Vector2(start + 2, size.y * 0.5 + 5), label, HORIZONTAL_ALIGNMENT_CENTER, length - 2, 13, ink)
	if cursor >= 0.0:
		var point := Vector2(clampf(cursor * scale_x, 1.0, size.x - 1.0), 0)
		draw_line(point, point + Vector2.DOWN * size.y, ink, 5.0)
		draw_line(point, point + Vector2.DOWN * size.y, Color.WHITE, 2.0)
