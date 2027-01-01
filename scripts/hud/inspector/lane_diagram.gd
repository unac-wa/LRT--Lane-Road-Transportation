class_name HudLaneDiagram
extends Control

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=hud_lane_diagram|extends=Control|deps=hud_chrome_style.gd,hud_style.gd,lane.gd,bike_lane_calculator.gd,mixed_road_fields.gd|callers=lane_panel.gd|risk=3
#@ai:tags=hud,lane,diagram,width,drag,pick,order,double.click
# @AI:INVARIANT display order is right-to-left: lane index 0 sits on the right edge
# @AI:INVARIANT lane number = slot + 1, matching the junction editor; drawing order stays unchanged
# @AI:INVARIANT draft width only overrides the selected lane while a resize drag is active
# @AI:WHY own draw: the sample cross-section look (striped sidewalk, median, active handle) is not a widget

signal lane_selected(index: int)  # @AI:SIG emit=_press ; connect=lane_panel.gd:_bind_diagram
signal lane_double_clicked(index: int)  # @AI:SIG emit=_press ; connect=lane_panel.gd:_bind_diagram
signal lane_hovered(index: int)  # @AI:SIG emit=_hover ; connect=lane_panel.gd:_bind_diagram
signal width_previewed(value: float)  # @AI:SIG emit=_drag ; connect=lane_panel.gd:_bind_diagram
signal width_ended  # @AI:SIG emit=_cancel ; connect=lane_panel.gd:_bind_diagram
signal width_committed(value: float)  # @AI:SIG emit=_release ; connect=lane_panel.gd:_bind_diagram
signal field_previewed(key: StringName, index: int, value: float)
signal field_ended(key: StringName)
signal field_committed(key: StringName, index: int, value: float)
signal order_requested(from_index: int, to_index: int)  # @AI:SIG emit=_release ; connect=lane_panel.gd:_bind_diagram
signal menu_requested(position: Vector2)  # @AI:SIG emit=_press ; connect=lane_panel.gd:_bind_diagram

const MixedRoadFields := preload("res://scripts/game/app/model/mixed_road_fields.gd")

# @AI:VAR geometry: inner padding, grip half width, drag slop and handle pill
const PAD := 3.0
const SIDE_PAD := 10.0
const STOP_PAD := 30.0
const STOP_GRIP := 7.0
const GRIP := 5.0
const DRAG_THRESHOLD := 4.0
const DIVIDER_WIDTH := 2.0
const MEDIAN_GAP := 7.0
const HANDLE_W := 8.0
const HANDLE_H := 29.0
const LANE_HINT := "点击选中 · 双击切换方向 · 拖动边界调宽 · 拖动排序 · 右键菜单"
const FIELD_LABELS := {
	&"sidewalk_left": "左人行道",
	&"sidewalk_right": "右人行道",
	&"lane_setback": "停止线退缩",
	&"lane_setback_a": "隔离带 A 端退缩",
	&"lane_setback_b": "隔离带 B 端退缩",
	&"bike_setback_left": "左非机动车道退缩",
	&"bike_setback_right": "右非机动车道退缩",
}

# @AI:VAR palette: mirrors the sample lane panel colours
const BG := Color("#10151b")
const LANE_FILL := Color("#323942")
const LANE_HOVER := Color("#3c444e")
const ACTIVE_FILL := Color("#593a25")
const SIDEWALK_FILL := Color("#272d35")
const SIDEWALK_STRIPE := Color("#2d333b")
const SIDEWALK_TEXT := Color("#aeb6c0")
const BIKE_FILL := Color("#1e423e")
const MEDIAN_FILL := Color("#272c32")
const MEDIAN_GREEN_FILL := Color("#2b3a31")
const MEDIAN_EDGE := Color("#e4b55f")
const DIVIDER := Color("#9fa7b2")
const TEXT_TOP := Color("#bec6d3")
const TEXT_VALUE := Color("#e9edf2")
const HOVER_OUTLINE := Color("#65d3de")
const DROP_OUTLINE := Color("#ff943f")

# @AI:VAR style cache: colour|radius|border|width -> StyleBoxFlat
static var _boxes: Dictionary = {}

# @AI:VAR lane mirror reference owned by lane_panel; cells indexed by lane index
var _lanes: Array[Lane] = []
var _cells: Array[Rect2] = []
var _dividers: Array[Rect2] = []
var _medians: Array[Rect2] = []
var _left_side := Rect2()
var _right_side := Rect2()
var _left_bike := Rect2()
var _right_bike := Rect2()
var _bike_widths := Vector2.ZERO

# @AI:VAR layout inputs: road width, sidewalks, group offset and mixed flags
var _road_width := 0.0
var _sidewalks := Vector2.ZERO
var _bike_setbacks := Vector2.ZERO
var _width_locked := false
var _offset := 0.0
var _mixed_fields := MixedRoadFields.new()

# @AI:VAR interaction state: selected, hovered, pressed lane, drop target and draft width
var _selected := -1
var _hovered := -1
var _pressed := -1
var _drop := -1
var _press_point := Vector2.ZERO
var _resize := false
var _drag_scale := 1.0
var _draft_width := -1.0
var _drag_field: StringName = &""
var _drag_start := 0.0
var _draft_key: StringName = &""
var _draft_index := -1
var _draft_value := 0.0
var _hover_field: StringName = &""
var width_only := false


# @AI:FN engine enter tree ; start idle, repaint on resize, install tooltip
func _ready() -> void:
	set_process_input(false)
	mouse_exited.connect(_leave)
	resized.connect(_layout)
	tooltip_text = LANE_HINT


# @AI:FN <=lane_panel.gd:_refresh_diagram ; adopt the mirror and rebuild cell rects
func present(lanes: Array[Lane], selected_index: int, width: float, offset: float, sidewalks: Vector2, bike_setbacks := Vector2.ZERO, width_locked := false) -> void:
	if _dragging():
		_cancel()
	_draft_key = &""
	_lanes = lanes
	_selected = selected_index
	_road_width = width
	_offset = offset
	_sidewalks = sidewalks
	_bike_setbacks = bike_setbacks
	_width_locked = width_locked
	visible = not _lanes.is_empty()
	_layout()


# @AI:FN <=lane_panel.gd:_on_lane_hover_changed ; external hover mirror
func highlight(index: int) -> void:
	if _hovered != index:
		_hovered = index
		queue_redraw()


# @AI:FN <=lane_panel.gd:_preview_lane_width ; draft width of the selected lane, -1 clears
func preview_width(value: float) -> void:
	_draft_width = value
	_layout()


func preview_field(key: StringName, index: int, value: float) -> void:
	_draft_key = key
	_draft_index = index
	_draft_value = value
	_layout()


func clear_field_preview() -> void:
	if _draft_key != &"":
		_draft_key = &""
		_layout()


func _field_value(key: StringName, index := -1) -> float:
	if key == _draft_key and index == _draft_index:
		return _draft_value
	match key:
		&"width": return _road_width
		&"lane_offset": return _offset
		&"sidewalk_left": return _sidewalks.x
		&"sidewalk_right": return _sidewalks.y
		&"bike_setback_left": return _bike_setbacks.x
		&"bike_setback_right": return _bike_setbacks.y
		&"lane_setback": return _lanes[index].setback
		&"lane_setback_a": return _lanes[index].setback_a
		&"lane_setback_b": return _lanes[index].setback_b
	return 0.0


func _is_sidewalk(key: StringName) -> bool:
	return key == &"sidewalk_left" or key == &"sidewalk_right"


func _forward(key: StringName, index: int) -> bool:
	if key == &"lane_setback_a":
		return true
	if key == &"lane_setback_b":
		return false
	if key == &"lane_setback":
		return _lanes[index].forward
	return _lanes[_lanes.size() - 1 if key == &"bike_setback_left" else 0].forward


# @AI:FN <=lane_panel.gd:_apply_mixed_fields ; mixed width/kind flags per lane
func set_mixed_fields(fields: MixedRoadFields) -> void:
	_mixed_fields = fields
	queue_redraw()


# @AI:FN <=_layout ; effective lane width, draft overrides the selected lane only
func _width(index: int) -> float:
	if index == _selected and _draft_width >= 0.0:
		return _draft_width
	return _lanes[index].width


# @AI:FN <=_layout ; pixel gap between two display-adjacent lanes
func _gap_width(lower: Lane, upper: Lane) -> float:
	if Lane.is_median(lower.kind) or Lane.is_median(upper.kind):
		return 0.0
	if lower.forward != upper.forward:
		return MEDIAN_GAP
	return DIVIDER_WIDTH


# @AI:FN <=_draw ; true when the gap is the opposite-direction median band
func _is_direction_gap(lower: Lane, upper: Lane) -> bool:
	if Lane.is_median(lower.kind) or Lane.is_median(upper.kind):
		return false
	return lower.forward != upper.forward


# @AI:BLOCK tags=lane.diagram,layout,draw
# @AI:FN <=present, preview_width, resized ; compute lane cells, gaps and sidewalks
func _layout() -> void:
	_cells.clear()
	_dividers.clear()
	_medians.clear()
	_left_side = Rect2()
	_right_side = Rect2()
	_left_bike = Rect2()
	_right_bike = Rect2()
	_bike_widths = Vector2.ZERO
	if _lanes.is_empty():
		queue_redraw()
		return
	var total := 0.0
	for i in _lanes.size():
		total += _width(i)
	var road := _field_value(&"width")
	var offset := _field_value(&"lane_offset")
	if _width_locked and _draft_width >= 0.0 and _selected >= 0 and _selected < _lanes.size():
		road += _draft_width - _lanes[_selected].width
	_bike_widths = BikeLaneCalculator.compute(road, total, offset)
	var spare := (road - total) * 0.5
	var left_walk := _field_value(&"sidewalk_left")
	var right_walk := _field_value(&"sidewalk_right")
	# Sub-metre spare strips remain unassigned pavement between the curb and lane group.
	var left_space := left_walk + maxf(spare - offset, 0.0)
	var right_space := right_walk + maxf(spare + offset, 0.0)
	var gap_total := 0.0
	for k in _lanes.size() - 1:
		var lower := _lanes.size() - 1 - k
		gap_total += _gap_width(_lanes[lower], _lanes[lower - 1])
	var inner := maxf(size.x - 2.0 * SIDE_PAD - gap_total, 1.0)
	var scale_x := inner / maxf(total + left_space + right_space, 0.01)
	if not _dragging():
		_drag_scale = scale_x
	var top := PAD
	var height := maxf(size.y - 2.0 * PAD, 1.0)
	var x := SIDE_PAD + left_space * scale_x
	_cells.resize(_lanes.size())
	for k in _lanes.size():
		var i := _lanes.size() - 1 - k
		var w := _width(i) * scale_x
		_cells[i] = Rect2(x, top, w, height)
		x += w
		if k < _lanes.size() - 1:
			var gap := _gap_width(_lanes[i], _lanes[i - 1])
			if gap > 0.0:
				var gap_rect := Rect2(x, top, gap, height)
				if _is_direction_gap(_lanes[i], _lanes[i - 1]):
					_medians.append(gap_rect)
				else:
					_dividers.append(gap_rect)
				x += gap
	_left_side = Rect2(SIDE_PAD, top, left_walk * scale_x, height)
	_right_side = Rect2(size.x - SIDE_PAD - right_walk * scale_x, top, right_walk * scale_x, height)
	if _bike_widths.x > 0.0:
		_left_bike = Rect2(_left_side.end.x, top, _bike_widths.x * scale_x, height)
	if _bike_widths.y > 0.0:
		_right_bike = Rect2(_cells[0].end.x, top, _bike_widths.y * scale_x, height)
	queue_redraw()


# @AI:FN <=_layout, highlight ; paint background, sidewalks, dividers and lanes
func _draw() -> void:
	if _cells.is_empty():
		return
	draw_style_box(_box(BG, 11, Color(0.0, 0.0, 0.0, 0.0), 0), Rect2(Vector2.ZERO, size))
	_draw_sidewalk(_left_side, &"sidewalk_left", _mixed_fields.sidewalk_left)
	_draw_sidewalk(_right_side, &"sidewalk_right", _mixed_fields.sidewalk_right)
	_draw_bike(_left_bike, &"bike_setback_left", _bike_widths.x)
	_draw_bike(_right_bike, &"bike_setback_right", _bike_widths.y)
	for gap in _medians:
		draw_rect(gap, MEDIAN_FILL)
		draw_rect(Rect2(gap.position.x, gap.position.y, 2.0, gap.size.y), MEDIAN_EDGE)
		draw_rect(Rect2(gap.end.x - 2.0, gap.position.y, 2.0, gap.size.y), MEDIAN_EDGE)
	for gap in _dividers:
		var x := gap.position.x + maxf((gap.size.x - 2.0) * 0.5, 0.0)
		var y := gap.position.y
		while y < gap.end.y:
			var seg := minf(10.0, gap.end.y - y)
			draw_rect(Rect2(x, y, 2.0, seg), DIVIDER)
			y += 19.0
	for i in _cells.size():
		_draw_lane(i, _cells[i])
	if FIELD_LABELS.has(_draft_key):
		var label := "%s  %.2f m" % [_field_label(_draft_key, _draft_index), _draft_value]
		var badge := Rect2((size.x - 166.0) * 0.5, 2.0, 166.0, 23.0)
		draw_style_box(_box(BG, 6, HudChromeStyle.COLOR_ACCENT, 1), badge)
		_draw_text(badge, label, 16.0, 13, HudChromeStyle.COLOR_ACCENT_HOVER)


# @AI:FN <=_draw ; striped sidewalk with label, walk icon and width
func _draw_sidewalk(rect: Rect2, key: StringName, mixed: bool) -> void:
	# Keep an outside grip even when a sidewalk is zero metres wide.
	var x := 4.0 if key == &"sidewalk_left" else size.x - 4.0
	var grip := Rect2(x - 2.5, rect.get_center().y - HANDLE_H * 0.5, 5.0, HANDLE_H)
	var active := key == _draft_key or key == _hover_field
	draw_style_box(_box(HOVER_OUTLINE if active else SIDEWALK_TEXT, 3, BG, 0), grip)
	if rect.size.x <= 0.0:
		return
	draw_rect(rect, SIDEWALK_FILL)
	var s := rect.position.x - rect.size.y
	while s < rect.end.x:
		var s0 := maxf(0.0, rect.position.x - s)
		var s1 := minf(rect.size.y, rect.end.x - s)
		if s1 > s0:
			draw_line(Vector2(s + s0, rect.position.y + s0), Vector2(s + s1, rect.position.y + s1), SIDEWALK_STRIPE, 1.0)
		s += 6.0
	if active:
		draw_rect(rect, HOVER_OUTLINE, false, 1.0)
	_draw_text(rect, "人行", 19.0, 12, SIDEWALK_TEXT)
	var icon_size := mini(24, int(rect.size.x) - 2)
	if icon_size >= 10:
		var texture := HudChromeStyle.icon("walk", icon_size, SIDEWALK_TEXT)
		if texture != null:
			var icon_size_px := Vector2.ONE * icon_size
			draw_texture_rect(texture, Rect2(rect.get_center() - icon_size_px * 0.5, icon_size_px), false)
	_draw_width(rect, _field_value(key), SIDEWALK_TEXT, mixed and _draft_key != key)


func _draw_bike(rect: Rect2, key: StringName, width: float) -> void:
	if not rect.has_area():
		return
	draw_rect(rect, BIKE_FILL)
	var color := HudChromeStyle.COLOR_GREEN
	_draw_bike_icon(rect, color)
	_draw_travel(rect, key, -1, color)
	_draw_width(rect, width, color)


func _draw_bike_icon(rect: Rect2, color: Color) -> void:
	var extent := mini(21, int(rect.size.x) - 1)
	if extent >= 10:
		var pos := Vector2(rect.get_center().x - extent * 0.5, rect.position.y + 13.0 - extent * 0.5)
		draw_texture_rect(HudChromeStyle.icon("bike", extent, color), Rect2(pos, Vector2.ONE * extent), false)


func _draw_width(rect: Rect2, width: float, color: Color, mixed := false) -> void:
	var text := "%.2f" % width if rect.size.x >= 36.0 else String.num(width, 2)
	_draw_text(rect, "—" if mixed else text, rect.size.y - 7.0, 14 if rect.size.x >= 36.0 else 11, color, _value_font())


func _field_label(key: StringName, index: int) -> String:
	if key == &"lane_setback" and Lane.is_median(_lanes[index].kind):
		return "隔离带退缩"
	return FIELD_LABELS[key]


func _stop_scale(rect: Rect2) -> float:
	return maxf(rect.size.y - 2.0 * STOP_PAD, 1.0) / Lane.SETBACK_MAX


func _stop_y(rect: Rect2, forward: bool, setback: float) -> float:
	var distance := STOP_PAD + _stop_scale(rect) * setback
	return rect.position.y + distance if forward else rect.end.y - distance


func _stop_line(rect: Rect2, key: StringName, index: int) -> Rect2:
	var y := _stop_y(rect, _forward(key, index), _field_value(key, index))
	var inset := minf(rect.size.x * 0.2, GRIP) if rect.size.x > 8.0 else 0.0
	return Rect2(rect.position.x + inset, y - 2.0, rect.size.x - 2.0 * inset, 4.0)


func _draw_travel(rect: Rect2, key: StringName, index: int, color: Color, median_label := "") -> void:
	var line := _stop_line(rect, key, index)
	var y := line.get_center().y
	var draft := _draft_key == key and _draft_index == index
	var hover := _hover_field == key and (index < 0 or _hovered == index)
	var line_color := HudChromeStyle.COLOR_ACCENT_HOVER if draft else (HOVER_OUTLINE if hover else TEXT_VALUE)
	draw_style_box(_box(line_color, 2, BG, 0), line)
	# Move the arrow clear of the stop line as it passes through the centre.
	var icon_size := mini(28, int(rect.size.x) - 4) if median_label.is_empty() else 14
	if icon_size < 9:
		return
	var center := rect.get_center()
	var offset := icon_size * 0.5 + 6.0
	if absf(center.y - y) < offset:
		center.y = y + offset if y < center.y else y - offset
	if not median_label.is_empty():
		_draw_text(rect, median_label, center.y - rect.position.y + 5.0, 12, color)
		return
	var texture := HudChromeStyle.icon("up" if _forward(key, index) else "reverse", icon_size, color)
	if texture != null:
		var extent := Vector2.ONE * icon_size
		draw_texture_rect(texture, Rect2(center - extent * 0.5, extent), false)


# @AI:FN <=_draw_lane ; median cell with independent a / b retreat lines and kind label
func _draw_median(rect: Rect2, index: int, color: Color, label: String) -> void:
	for key: StringName in [&"lane_setback_a", &"lane_setback_b"]:
		var line := _stop_line(rect, key, index)
		var draft: bool = _draft_key == key and _draft_index == index
		var hover: bool = _hover_field == key and _hovered == index
		var line_color: Color = HudChromeStyle.COLOR_ACCENT_HOVER if draft else (HOVER_OUTLINE if hover else TEXT_VALUE)
		draw_style_box(_box(line_color, 2, BG, 0), line)
	var icon_size := mini(14, int(rect.size.x) - 4)
	if icon_size < 9:
		return
	var center := rect.get_center()
	_draw_text(rect, label, center.y - rect.position.y + 5.0, 12, color)


# @AI:FN <=_draw ; one lane cell: fill, number, arrow or kind, width and active handle
func _draw_lane(index: int, cell: Rect2) -> void:
	var lane := _lanes[index]
	var selected := index == _selected
	var mixed_kind := _mixed_fields.is_lane_kind_mixed(index)
	var mixed_width := _mixed_fields.is_lane_width_mixed(index)
	var is_median := not mixed_kind and Lane.is_median(lane.kind)
	if selected:
		draw_style_box(_box(ACTIVE_FILL, 7, HudChromeStyle.COLOR_ACCENT, 2), cell)
	else:
		var fill := LANE_FILL
		if is_median:
			fill = MEDIAN_GREEN_FILL if lane.kind == Lane.Kind.MEDIAN_GREEN else MEDIAN_FILL
		elif lane.kind == Lane.Kind.BIKE and not mixed_kind:
			fill = BIKE_FILL
		elif index == _hovered:
			fill = LANE_HOVER
		draw_rect(cell, fill)
		if is_median:
			draw_rect(Rect2(cell.position.x, cell.position.y, 2.0, cell.size.y), MEDIAN_EDGE)
			draw_rect(Rect2(cell.end.x - 2.0, cell.position.y, 2.0, cell.size.y), MEDIAN_EDGE)
		if index == _hovered or index == _drop:
			draw_rect(cell, DROP_OUTLINE if index == _drop else HOVER_OUTLINE, false, 2.0)
	var top_color := HudChromeStyle.COLOR_ACCENT if selected else TEXT_TOP
	# @AI:WHY adaptive fonts: 11-lane roads leave ~24 px per cell, number stays readable
	var caption := cell
	if lane.kind == Lane.Kind.BIKE and not mixed_kind and cell.size.x >= 38.0:
		caption.size.x *= 0.5
		_draw_bike_icon(Rect2(caption.position + Vector2.RIGHT * caption.size.x, caption.size), top_color)
	_draw_text(caption, "%02d" % (index + 1), 19.0, 12 if cell.size.x >= 26.0 else 11, top_color)
	if is_median:
		var kind_text := "栅栏" if lane.kind == Lane.Kind.MEDIAN_RAIL else "绿化"
		if lane.kind == Lane.Kind.MEDIAN_HIGHWAY:
			kind_text = "波形"
		_draw_median(cell, index, HudChromeStyle.COLOR_ACCENT_HOVER if selected else TEXT_VALUE, kind_text)
	elif mixed_kind:
		_draw_text(cell, "混合", cell.size.y * 0.5 + 5.0, 13, HudChromeStyle.COLOR_ACCENT_HOVER if selected else TEXT_TOP)
	else:
		var icon_color := HudChromeStyle.COLOR_GREEN if lane.kind == Lane.Kind.BIKE else TEXT_VALUE
		_draw_travel(cell, &"lane_setback", index, HudChromeStyle.COLOR_ACCENT_HOVER if selected else icon_color)
	var draft := selected and _draft_width >= 0.0
	_draw_width(cell, _width(index), HudChromeStyle.COLOR_ACCENT_HOVER if selected else TEXT_VALUE, mixed_width and not draft)
	if selected and not Lane.is_rail(lane.kind):
		var handle := Rect2(cell.end.x - 4.0, cell.get_center().y - HANDLE_H * 0.5, HANDLE_W, HANDLE_H)
		draw_style_box(_box(HudChromeStyle.COLOR_ACCENT, 4, Color("#342920"), 2), handle)


# @AI:FN <=_draw_sidewalk, _draw_lane ; centered single line, skipped when wider than the cell
func _draw_text(rect: Rect2, text: String, baseline: float, font_size: int, color: Color, font: Font = null) -> void:
	var use_font := font if font != null else get_theme_default_font()
	if use_font == null:
		return
	if use_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > rect.size.x - 2.0:
		return
	draw_string(use_font, Vector2(rect.position.x, rect.position.y + baseline), text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, font_size, color)


# @AI:FN <=_draw_lane, _draw_sidewalk ; bold face for widths and numbers
func _value_font() -> Font:
	return HudChromeStyle.bold_font(0.35)


# @AI:FN <=_draw ; cached rounded StyleBoxFlat per fill/radius/border
static func _box(fill: Color, radius: int, border: Color, border_width: int) -> StyleBoxFlat:
	var key := "%s|%d|%s|%d" % [fill.to_html(true), radius, border.to_html(true), border_width]
	if _boxes.has(key):
		return _boxes[key]
	var box := HudChromeStyle.flat_box(fill, border, radius, border_width)
	_boxes[key] = box
	return box


# @AI:BLOCK tags=lane.diagram,pick,drag,reorder,menu
# @AI:FN <=_gui_input, _press, _leave ; lane under point, grip hit widens the right boundary
func _hit(point: Vector2, grip: bool) -> int:
	for i in _cells.size():
		if width_only and (not grip or i != _selected):
			continue
		var rect := _cells[i]
		if grip:
			if Lane.is_rail(_lanes[i].kind):
				continue
			rect = Rect2(rect.end.x - GRIP, rect.position.y, GRIP * 2.0, rect.size.y)
		if rect.has_point(point):
			return i
	return -1


func _dragging() -> bool:
	return _pressed >= 0 or _drag_field != &""


func _field_at(point: Vector2, index: int) -> StringName:
	if width_only or _cells.is_empty() or not Rect2(Vector2.ZERO, size).has_point(point):
		return &""
	if point.x < _left_side.end.x:
		return &"sidewalk_left"
	# The last lane's resize grip extends slightly past its right edge.
	if point.x >= size.x - GRIP or (point.x >= _right_side.position.x and _hit(point, true) < 0):
		return &"sidewalk_right"
	var key: StringName
	var cell: Rect2
	if _left_bike.has_point(point):
		key = &"bike_setback_left"
		cell = _left_bike
	elif _right_bike.has_point(point):
		key = &"bike_setback_right"
		cell = _right_bike
	elif index >= 0 and not _mixed_fields.is_lane_kind_mixed(index):
		cell = _cells[index]
		if Lane.is_median(_lanes[index].kind):
			for median_key: StringName in [&"lane_setback_a", &"lane_setback_b"]:
				var median_line := _stop_line(cell, median_key, index)
				if absf(point.y - median_line.get_center().y) <= STOP_GRIP and point.x >= median_line.position.x and point.x <= median_line.end.x:
					return median_key
			return &""
		key = &"lane_setback"
	else:
		return &""
	var line := _stop_line(cell, key, index)
	if absf(point.y - line.get_center().y) <= STOP_GRIP and point.x >= line.position.x and point.x <= line.end.x:
		return key
	return &""


func _update_hover(point: Vector2) -> void:
	var index := _hit(point, false)
	var key := _field_at(point, index)
	var grip := _hit(point, true) if key == &"" else -1
	if _hover_field != key:
		_hover_field = key
		queue_redraw()
	_hover(grip if grip >= 0 else index)
	if key != &"":
		var hint := "左右拖动调宽" if _is_sidewalk(key) else "上下拖动调整退缩"
		mouse_default_cursor_shape = CURSOR_HSIZE if _is_sidewalk(key) else CURSOR_VSIZE
		tooltip_text = "%s  %.2f m\n%s" % [_field_label(key, index), _field_value(key, index), hint]
	elif grip >= 0 or index >= 0:
		mouse_default_cursor_shape = CURSOR_HSIZE if grip >= 0 else CURSOR_POINTING_HAND
		tooltip_text = "拖动车道边界调整区间宽度" if width_only else LANE_HINT
	else:
		mouse_default_cursor_shape = CURSOR_ARROW
		tooltip_text = ""
		if _left_bike.has_point(point) or _right_bike.has_point(point):
			var width := _bike_widths.x if _left_bike.has_point(point) else _bike_widths.y
			tooltip_text = "非机动车道  %.2f m\n宽度由路面余量决定 · 拖动白线调整退缩" % width


# @AI:FN <=_gui_input, _leave ; hover change emits once so the 3D band follows
func _hover(index: int) -> void:
	if _hovered == index:
		return
	_hovered = index
	queue_redraw()
	lane_hovered.emit(index)


# @AI:FN <=mouse_exited ; clear hover when the cursor leaves the diagram
func _leave() -> void:
	_hover_field = &""
	_hover(-1)
	queue_redraw()


# @AI:FN <=_press, _hover ; left press selects, right press opens the menu, drag resizes or reorders
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if not _dragging():
			_update_hover(event.position)
			return
		_drag(event.position)
		accept_event()
	elif event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		accept_event()
		if event.pressed:
			_press(event.position, event.button_index, event.double_click)
		elif _dragging() and event.button_index == MOUSE_BUTTON_LEFT:
			_drag(event.position)
			_release()
			_update_hover(event.position)


# @AI:FN <=_gui_input ; select the hit lane, then double click flips, drag resizes/reorders or opens the menu
func _press(point: Vector2, button: int, double_click := false) -> void:
	if _dragging():
		_cancel()
	var index := _hit(point, false)
	var key := _field_at(point, index) if button == MOUSE_BUTTON_LEFT else &""
	_press_point = point
	if key != &"":
		if key in [&"lane_setback", &"lane_setback_a", &"lane_setback_b"]:
			lane_selected.emit(index)
		_pressed = index
		_drag_field = key
		_drag_start = _field_value(key, index)
		set_process_input(true)
		return
	var grip := _hit(point, true) if button == MOUSE_BUTTON_LEFT else -1
	if grip >= 0:
		index = grip
	if index < 0:
		return
	lane_selected.emit(index)
	if button == MOUSE_BUTTON_RIGHT:
		menu_requested.emit(get_screen_transform() * point)
		return
	if double_click:
		_cancel()
		lane_double_clicked.emit(index)
		return
	_pressed = index
	_resize = grip >= 0
	set_process_input(true)


# @AI:FN <=_gui_input ; grip drag previews width, body drag picks a drop target
func _drag(point: Vector2) -> void:
	var delta := point - _press_point
	if _drag_field != &"":
		_drag_value(delta)
		return
	var dx := delta.x
	if absf(dx) < DRAG_THRESHOLD and _draft_width < 0.0 and _drop < 0:
		return
	if _resize:
		var lane := _lanes[_pressed]
		var next := snappedf(lane.width + dx / _drag_scale, HudStyle.LANE_WIDTH_STEP)
		if Lane.is_median(lane.kind):
			next = Lane.fit_width(lane.kind, next)
		else:
			next = clampf(next, HudStyle.LANE_WIDTH_MIN, HudStyle.LANE_WIDTH_MAX)
		if not is_equal_approx(next, _draft_width):
			width_previewed.emit(next)
	else:
		_drop = _hit(point, false)
		queue_redraw()


func _drag_value(delta: Vector2) -> void:
	var sidewalk := _is_sidewalk(_drag_field)
	var distance := delta.x if sidewalk else delta.y
	if absf(distance) < (DRAG_THRESHOLD if sidewalk else 2.0) and _draft_key == &"":
		return
	var value: float
	if sidewalk:
		var sign_x := -1.0 if _drag_field == &"sidewalk_left" else 1.0
		value = snappedf(_drag_start + distance * sign_x / _drag_scale, HudStyle.SIDEWALK_STEP)
		value = clampf(value, HudStyle.SIDEWALK_MIN, HudStyle.SIDEWALK_MAX)
	else:
		var sign_y := 1.0 if _forward(_drag_field, _pressed) else -1.0
		value = snappedf(_drag_start + distance * sign_y / _stop_scale(_cells[0]), 0.5)
		value = clampf(value, 0.0, Lane.SETBACK_MAX)
	if not is_equal_approx(value, _field_value(_drag_field, _pressed)):
		preview_field(_drag_field, _pressed, value)
		field_previewed.emit(_drag_field, _pressed, value)


# @AI:FN <=_gui_input ; release commits a width change or requests the reorder
func _release() -> void:
	var index := _pressed
	if _drag_field != &"":
		var key := _drag_field
		var value := _field_value(key, index)
		var changed := not is_equal_approx(value, _drag_start)
		_cancel()
		if changed:
			field_committed.emit(key, index, value)
		return
	var target := _drop
	var width := _draft_width
	_cancel()
	if width >= 0.0 and not is_equal_approx(width, _lanes[index].width):
		width_committed.emit(width)
	elif target >= 0 and target != index:
		order_requested.emit(index, target)


# @AI:FN <=_release, _press, _input ; abort drag and close any active width preview
func _cancel() -> void:
	_pressed = -1
	_drop = -1
	_drag_field = &""
	set_process_input(false)
	if _draft_key != &"":
		var key := _draft_key
		clear_field_preview()
		field_ended.emit(key)
	if _draft_width >= 0.0:
		_draft_width = -1.0
		width_ended.emit()
	queue_redraw()


# @AI:FN <=engine input ; ESC aborts an active drag
func _input(event: InputEvent) -> void:
	if event.is_action_pressed(&"cancel") or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT):
		_cancel()
		get_viewport().set_input_as_handled()


# @AI:FN <=engine notification ; focus loss or hiding aborts an active drag
func _notification(what: int) -> void:
	if _dragging() and (what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or (what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree())):
		_cancel()
