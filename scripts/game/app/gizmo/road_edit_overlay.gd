extends Node3D

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=road_edit_overlay|deps=curve_sample.gd,road_edge.gd,road_graph.gd,road_geometry.gd|callers=main_base.gd:_road_overlay|risk=3
#@ai:tags=gizmo,handle,overlay,projection,hover,drag,button
# Screen-space handles point back to editable geometry, including when their buttons need extra room.
const TINT := Color("#ff891e")
const HANDLE_INK := Color("#211811")
const WIDTH_BUTTON_SIZE := Vector2(42, 32)
const HEIGHT_BUTTON_SIZE := Vector2(52, 34)
const CURVE_BUTTON_SIZE := Vector2(50, 40)
const NODE_BUTTON_SIZE := Vector2(40, 38)
const HANDLE_HIT_MARGIN := 4.0
const PARAMETER_HANDLE_COUNT := 4
const CURVE_A := 4
const NODE_A := 6
const HANDLE_COUNT := 8
const FIELDS := [&"width", &"width", &"height_a", &"height_b"]
const TITLES := ["路宽", "路宽", "起点标高", "终点标高", "起点曲线", "终点曲线", "起点节点", "终点节点"]
const HANDLES_BY_PRIORITY := [6, 7, 2, 3, 4, 5, 0, 1]
const CAPTION_SIZE := 15
var _handle_anchors := PackedVector3Array()
var _anchor_screens := PackedVector2Array()
var _handle_positions := PackedVector2Array()
var _handle_canvas := Control.new()
var _handle_style := StyleBoxFlat.new()
var _handle_active_style := StyleBoxFlat.new()
var _width_locked := false
var _hovered := -1
var _outline := ImmediateMesh.new()
var _material := StandardMaterial3D.new()
var _guide := MeshInstance3D.new()
var _active := -1
var _shape_active := -1
var _active_offset := Vector2.ZERO
var _shape_caption := ""
var _parameter_moved := false
var _origin := Vector2.ZERO
var _button_origin := Vector2.ZERO
var _screen_axis := Vector2.ZERO
var _start := 0.0
var value := 0.0
var previewing := false
var _last_preview := 0
var _stride := 1

# Reuse the layout while the camera, viewport and geometry stay still.
var _proj_dirty := true
var _proj_camera_id := 0
var _proj_xform := Transform3D()
var _proj_projection := Projection()
var _proj_view_size := Vector2.ZERO


func _ready() -> void:
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.albedo_color = TINT
	_material.no_depth_test = true
	_guide.mesh = _outline
	_guide.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_guide)
	_handle_anchors.resize(HANDLE_COUNT)
	_anchor_screens.resize(HANDLE_COUNT)
	_handle_positions.resize(HANDLE_COUNT)
	_handle_positions.fill(Vector2.INF)
	_handle_canvas.name = "RoadParameterHandles"
	_handle_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_handle_canvas.draw.connect(_draw_handles)
	_handle_canvas.hide()
	add_child(_handle_canvas)
	for style: StyleBoxFlat in [_handle_style, _handle_active_style]:
		style.set_corner_radius_all(7)
		style.set_border_width_all(1)
		style.border_color = TINT
		style.shadow_color = Color(0, 0, 0, 0.45)
		style.shadow_size = 3
		style.shadow_offset = Vector2(0, 2)
	_handle_style.bg_color = Color("#25211e")
	_handle_active_style.bg_color = Color("#ffac59")
	set_process(false)


func clear() -> void:
	_active = -1
	_shape_active = -1
	_hovered = -1
	previewing = false
	_proj_dirty = true
	_outline.clear_surfaces()
	_handle_canvas.hide()
	set_process(false)


func sync(curve: CurveSample, edge: RoadEdge, locked := false) -> void:
	if dragging() or _shape_active >= 0:
		return
	if edge == null or curve == null or curve.points.size() < 2:
		_handle_canvas.hide()
		set_process(false)
		return
	_sync_parameter_anchors(curve, edge.width, curve.points[0].y, curve.points[-1].y)
	var ctrl_a := curve.p0 + edge.ctrl_a if curve.sweep_degraded else curve.ctrl_a
	var ctrl_b := curve.p3 + edge.ctrl_b if curve.sweep_degraded else curve.ctrl_b
	_handle_anchors[CURVE_A] = ctrl_a + Vector3.UP * curve.points[0].y
	_handle_anchors[CURVE_A + 1] = ctrl_b + Vector3.UP * curve.points[-1].y
	_handle_anchors[NODE_A] = _handle_anchors[2]
	_handle_anchors[NODE_A + 1] = _handle_anchors[3]
	_width_locked = locked and not edge.is_sidewalk()
	_proj_dirty = true
	_handle_canvas.show()
	set_process(true)
	_process(0.0)


func _sync_parameter_anchors(curve: CurveSample, width: float, height_a: float, height_b: float) -> void:
	var middle := (curve.trim_a + curve.total - curve.trim_b) * 0.5
	var pos := RoadGeometry.point_at_station(curve, middle)
	var side := curve.lateral_table()[RoadGeometry.station_index(curve.cum, middle)]
	_handle_anchors[0] = pos + side * (curve.offset_at(middle) - width * 0.5)
	_handle_anchors[1] = pos + side * (curve.offset_at(middle) + width * 0.5)
	_handle_anchors[2] = Vector3(curve.p0.x, height_a, curve.p0.z)
	_handle_anchors[3] = Vector3(curve.p3.x, height_b, curve.p3.z)


func begin(camera: Camera3D, screen: Vector2, edge: RoadEdge, graph: RoadGraph) -> bool:
	var index := _handle_at(camera, screen)
	if index < 0 or index >= PARAMETER_HANDLE_COUNT:
		return false
	# A disabled handle still owns its click so the world beneath it cannot receive it.
	if index < 2 and _width_locked:
		return true
	_active = index
	_button_origin = _handle_positions[index]
	_active_offset = _button_origin - _anchor_screens[index]
	_origin = screen
	_parameter_moved = false
	var axis := Vector3.UP
	if index < 2:
		axis = (_handle_anchors[index] - _handle_anchors[1 - index]).normalized() * 0.5
		_start = edge.width
	else:
		axis = camera.global_basis.y.normalized()
		_start = graph.get_node_height(edge.a if index == 2 else edge.b)
	_screen_axis = camera.unproject_position(_handle_anchors[index] + axis) - _anchor_screens[index]
	if index >= 2:
		_screen_axis = Vector2.UP * _screen_axis.length()
	if _screen_axis.length() < 0.5:
		_screen_axis = _parameter_direction(index) * 5.0
	value = _start
	_proj_dirty = true
	_handle_canvas.queue_redraw()
	return true


func curve_handle_at(camera: Camera3D, screen: Vector2) -> int:
	var index := _handle_at(camera, screen)
	return index - CURVE_A if index >= CURVE_A and index < NODE_A else -1


func node_handle_at(camera: Camera3D, screen: Vector2) -> int:
	var index := _handle_at(camera, screen)
	return index - NODE_A if index >= NODE_A else -1


func _handle_at(camera: Camera3D, screen: Vector2) -> int:
	if not _handle_canvas.visible or camera == null:
		return -1
	_project_handles(camera)
	return _pick_handle(screen)


func begin_shape_handle(is_node: bool, endpoint: int) -> void:
	_shape_active = (NODE_A if is_node else CURVE_A) + endpoint
	_active_offset = _handle_positions[_shape_active] - _anchor_screens[_shape_active]
	if not _active_offset.is_finite():
		_active_offset = Vector2.ZERO
	_shape_caption = ""
	_proj_dirty = true
	_handle_canvas.queue_redraw()


func _active_handle() -> int:
	return _active if dragging() else _shape_active


func _process(_delta: float) -> void:
	_project_handles(get_viewport().get_camera_3d())
	var hover := -1
	if _active_handle() < 0 and get_viewport().gui_get_hovered_control() == null:
		hover = _pick_handle(get_viewport().get_mouse_position())
	if hover != _hovered:
		_hovered = hover
		_handle_canvas.queue_redraw()


func _project_handles(camera: Camera3D) -> void:
	var camera_id := camera.get_instance_id() if camera != null else 0
	var xform := camera.global_transform if camera != null else Transform3D()
	var projection := camera.get_camera_projection() if camera != null else Projection()
	var view_size := get_viewport().get_visible_rect().size
	if not _proj_dirty and camera_id == _proj_camera_id and view_size == _proj_view_size and xform == _proj_xform and projection == _proj_projection:
		return
	_proj_dirty = false
	_proj_camera_id = camera_id
	_proj_view_size = view_size
	_proj_xform = xform
	_proj_projection = projection
	_handle_positions.fill(Vector2.INF)
	for index in HANDLE_COUNT:
		var anchor := _handle_anchors[index]
		_anchor_screens[index] = camera.unproject_position(anchor) if camera != null and not camera.is_position_behind(anchor) else Vector2.INF
	var bounds := Rect2(Vector2.ZERO, view_size).grow(-8.0)
	var active := _active_handle()
	if active >= 0:
		if _anchor_screens[active].is_finite():
			var center := _anchor_screens[active] + _active_offset
			if dragging() and active >= 2:
				center = _button_origin + _screen_axis * (value - _start)
			_handle_positions[active] = _fit_handle(center, _handle_size(active), bounds)
	else:
		for index: int in HANDLES_BY_PRIORITY:
			if _anchor_screens[index].is_finite() and bounds.grow(48.0).has_point(_anchor_screens[index]):
				_handle_positions[index] = _place_handle(index, bounds)
	_handle_canvas.queue_redraw()


func _place_handle(index: int, bounds: Rect2) -> Vector2:
	var anchor := _anchor_screens[index]
	var size := _handle_size(index)
	var direction := _preferred_direction(index)
	for distance: float in [28.0, 52.0, 76.0, 102.0]:
		for angle: float in [0.0, PI / 4.0, -PI / 4.0, PI / 2.0, -PI / 2.0, PI, 3.0 * PI / 4.0, -3.0 * PI / 4.0]:
			var center := _fit_handle(anchor + direction.rotated(angle) * distance, size, bounds)
			var rect := Rect2(center - size * 0.5, size)
			if not bounds.encloses(rect):
				continue
			var overlaps := false
			for other in HANDLE_COUNT:
				if _handle_positions[other].is_finite() and rect.intersects(_handle_rect(other).grow(2.0 * HANDLE_HIT_MARGIN)):
					overlaps = true
					break
			if not overlaps:
				return center
	return Vector2.INF


func _fit_handle(center: Vector2, size: Vector2, bounds: Rect2) -> Vector2:
	return center.clamp(bounds.position + size * 0.5, bounds.end - size * 0.5)


func _preferred_direction(index: int) -> Vector2:
	if index < PARAMETER_HANDLE_COUNT:
		return _parameter_direction(index)
	var chord := (_anchor_screens[NODE_A + 1] - _anchor_screens[NODE_A]).normalized()
	if not chord.is_finite() or chord.is_zero_approx():
		chord = Vector2.RIGHT
	if index >= NODE_A:
		return -chord if index == NODE_A else chord
	return chord.orthogonal()


func _parameter_direction(index: int) -> Vector2:
	if index >= 2:
		return Vector2.UP
	var direction := (_anchor_screens[index] - _anchor_screens[1 - index]).normalized()
	if not direction.is_finite() or direction.is_zero_approx():
		return Vector2.LEFT if index == 0 else Vector2.RIGHT
	return direction


func _handle_size(index: int) -> Vector2:
	if index < 2:
		return WIDTH_BUTTON_SIZE
	if index < CURVE_A:
		return HEIGHT_BUTTON_SIZE
	return CURVE_BUTTON_SIZE if index < NODE_A else NODE_BUTTON_SIZE


func _handle_rect(index: int) -> Rect2:
	var size := _handle_size(index)
	return Rect2(_handle_positions[index] - size * 0.5, size)


func _pick_handle(screen: Vector2) -> int:
	for index in HANDLE_COUNT:
		if _handle_positions[index].is_finite() and _handle_rect(index).grow(HANDLE_HIT_MARGIN).has_point(screen):
			return index
	return -1


func _draw_handles() -> void:
	var active := _active_handle()
	var emphasized := active if active >= 0 else _hovered
	if emphasized >= CURVE_A and emphasized < NODE_A:
		_draw_tangent(emphasized)
	for index in HANDLE_COUNT:
		if _handle_positions[index].is_finite():
			_draw_leader(index, index == emphasized)
	for index in HANDLE_COUNT:
		if _handle_positions[index].is_finite():
			_draw_handle(index, index == emphasized)
	if emphasized >= 0 and _handle_positions[emphasized].is_finite():
		_draw_caption(emphasized)


func _draw_leader(index: int, highlighted: bool) -> void:
	var anchor := _anchor_screens[index]
	var center := _handle_positions[index]
	var color := TINT if highlighted else Color(TINT, 0.65)
	_handle_canvas.draw_line(anchor, center, Color(0.10, 0.08, 0.06, 0.85), 3.5, true)
	_handle_canvas.draw_line(anchor, center, color, 1.5, true)
	_handle_canvas.draw_circle(anchor, 3.5, Color(0.10, 0.08, 0.06))
	_handle_canvas.draw_circle(anchor, 2.0, color)


func _draw_tangent(index: int) -> void:
	var anchor := _anchor_screens[index]
	var origin := _anchor_screens[NODE_A + index - CURVE_A]
	if not origin.is_finite() or not anchor.is_finite():
		return
	_handle_canvas.draw_dashed_line(origin, anchor, Color(TINT, 0.85), 2.0, 7.0)


func _draw_handle(index: int, highlighted: bool) -> void:
	var rect := _handle_rect(index)
	var locked := index < 2 and _width_locked
	var ink := HANDLE_INK if highlighted and not locked else TINT
	_handle_canvas.draw_style_box(_handle_active_style if highlighted and not locked else _handle_style, rect)
	if index >= NODE_A:
		_draw_node_handle(index - NODE_A, rect, ink)
		return
	if index >= CURVE_A:
		_draw_curve_handle(index - CURVE_A, rect, ink)
		return
	if locked:
		var center := rect.get_center()
		_handle_canvas.draw_arc(center + Vector2(0, -3), 4, PI, TAU, 12, ink, 2.0, true)
		_handle_canvas.draw_rect(Rect2(center + Vector2(-7, -3), Vector2(14, 10)), ink, false, 2.0)
		return
	var elevation := index >= 2
	var axis := _parameter_direction(index)
	var center := rect.get_center() - (Vector2(8, 0) if elevation else Vector2.ZERO)
	_handle_canvas.draw_line(center - axis * 9, center + axis * 9, ink, 2.0, true)
	for direction: Vector2 in [-axis, axis]:
		var tip := center + direction * 9
		var base := tip - direction * 5
		var side := direction.orthogonal() * 4
		_handle_canvas.draw_polyline(PackedVector2Array([base + side, tip, base - side]), ink, 2.0, true)
	if elevation:
		var font := _handle_canvas.get_theme_default_font()
		var baseline := rect.get_center() + Vector2(3, (font.get_ascent(15) - font.get_descent(15)) * 0.5)
		_handle_canvas.draw_string(font, baseline, "A" if index == 2 else "B", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, ink)


func _draw_curve_handle(index: int, rect: Rect2, ink: Color) -> void:
	var center := rect.get_center() + Vector2(0, -3)
	var direction := 1.0 if index == 0 else -1.0
	var points := PackedVector2Array()
	for step in 13:
		var t := float(step) / 12.0
		var x := direction * lerpf(-13.0, 13.0, t)
		var y := lerpf(7.0, -7.0, t)
		y += sin(t * PI) * (5.0 if index == 0 else -5.0)
		points.append(center + Vector2(x, y))
	_handle_canvas.draw_polyline(points, ink, 2.2, true)
	for t in [0.0, 0.5, 1.0]:
		var position := points[roundi(t * 12.0)]
		var radius := 3.4 if is_equal_approx(t, 0.5) else 2.4
		_handle_canvas.draw_circle(position, radius, ink)
	var font := _handle_canvas.get_theme_default_font()
	_handle_canvas.draw_string(font, center + Vector2(-3.5, 17), "A" if index == 0 else "B",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 10, ink)


func _draw_node_handle(index: int, rect: Rect2, ink: Color) -> void:
	var center := rect.get_center() + Vector2(-5, 0)
	var diamond := PackedVector2Array([
		center + Vector2(0, -9), center + Vector2(9, 0),
		center + Vector2(0, 9), center + Vector2(-9, 0)])
	_handle_canvas.draw_colored_polygon(diamond, Color("#382617"))
	diamond.append(diamond[0])
	_handle_canvas.draw_polyline(diamond, ink, 2.0, true)
	_handle_canvas.draw_line(center + Vector2(-3, 0), center + Vector2(3, 0), ink, 2.0, true)
	_handle_canvas.draw_line(center + Vector2(0, -3), center + Vector2(0, 3), ink, 2.0, true)
	var font := _handle_canvas.get_theme_default_font()
	_handle_canvas.draw_string(font, center + Vector2(12, 4), "A" if index == 0 else "B",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, ink)


func _draw_caption(index: int) -> void:
	var title: String = TITLES[index]
	var hint: String
	if dragging():
		title = "%s  %.2f m" % [title, value]
		hint = "松手应用 · Esc 取消"
	elif _shape_active >= 0 and not _shape_caption.is_empty():
		title += "  " + _shape_caption
		hint = "松手应用 · Esc 取消"
	elif index >= NODE_A:
		hint = "拖动位置 · 单击选择节点"
	elif index >= CURVE_A:
		hint = "拖动控制点，调整曲线"
	elif index >= 2:
		title = "%s  %.2f m" % [title, _handle_anchors[index].y]
		hint = "拖动调整节点标高"
	else:
		var width := _handle_anchors[0].distance_to(_handle_anchors[1])
		title = "%s  %.2f m" % [title, width]
		hint = "路宽随车道宽度变化" if _width_locked else "沿箭头拖动调整路宽"
	var font := _handle_canvas.get_theme_default_font()
	var width := maxf(font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, CAPTION_SIZE).x,
		font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x)
	var size := Vector2(width + 20.0, 48)
	var handle := _handle_rect(index)
	var bounds := get_viewport().get_visible_rect().grow(-8.0)
	var positions := [
		Vector2(handle.get_center().x - size.x * 0.5, handle.position.y - size.y - 8.0),
		Vector2(handle.get_center().x - size.x * 0.5, handle.end.y + 8.0),
		Vector2(handle.end.x + 8.0, handle.get_center().y - size.y * 0.5),
		Vector2(handle.position.x - size.x - 8.0, handle.get_center().y - size.y * 0.5),
	]
	var origin := Vector2.ZERO
	var least_overlap := INF
	for candidate: Vector2 in positions:
		candidate = candidate.clamp(bounds.position, bounds.end - size)
		var tooltip := Rect2(candidate, size)
		var overlap := 0.0
		for other in HANDLE_COUNT:
			if _handle_positions[other].is_finite():
				overlap += tooltip.intersection(_handle_rect(other)).get_area()
		if overlap < least_overlap:
			least_overlap = overlap
			origin = candidate
		if is_zero_approx(overlap):
			break
	_handle_canvas.draw_style_box(_handle_style, Rect2(origin, size))
	_handle_canvas.draw_string(font, origin + Vector2(10, 18), title, HORIZONTAL_ALIGNMENT_LEFT, -1, CAPTION_SIZE, Color.WHITE)
	_handle_canvas.draw_string(font, origin + Vector2(10, 37), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("#e2d3c4"))


func dragging() -> bool:
	return _active >= 0


func changed_value() -> bool:
	return not is_equal_approx(value, _start)


func field() -> StringName:
	return FIELDS[_active]


func move(screen: Vector2) -> void:
	if not _parameter_moved and screen.distance_squared_to(_origin) < 16.0:
		return
	_parameter_moved = true
	var delta := (screen - _origin).dot(_screen_axis) / _screen_axis.length_squared()
	value = _start + snappedf(delta, 0.25)
	if _active < 2:
		value = maxf(0.25, value)
	else:
		value = clampf(value, RoadGraph.HEIGHT_MIN, RoadGraph.HEIGHT_MAX)
	_proj_dirty = true
	_handle_canvas.queue_redraw()


func preview(curve: CurveSample, edge: RoadEdge, key: StringName, index: int, next: float, locked: bool) -> void:
	if curve == null or curve.points.size() < 2:
		return
	var now := Time.get_ticks_usec()
	if previewing and now - _last_preview < 8000:
		return
	_last_preview = now
	previewing = true
	var group := edge.lane_group.copy()
	var width := edge.width
	match key:
		&"lane_width":
			if index >= 0 and index < group.lane_count():
				var lane := group.lanes[index]
				next = Lane.edit_width(lane.kind, next)
				if locked:
					width += next - lane.width
				lane.width = next
		&"width":
			width = next
		&"lane_offset":
			group.offset = next
	var offsets := PackedFloat32Array([-width * 0.5, width * 0.5])
	var cursor := group.offset - group.total_width() * 0.5
	offsets.append(cursor)
	for lane in group.lanes:
		cursor += lane.width
		offsets.append(cursor)
	if key == &"sidewalk_left":
		offsets.append(width * 0.5 + next)
	if key == &"sidewalk_right":
		offsets.append(-width * 0.5 - next)
	var from_height := next if key == &"height_a" else curve.points[0].y
	var to_height := next if key == &"height_b" else curve.points[-1].y
	if dragging():
		_sync_parameter_anchors(curve, width, from_height, to_height)
		_proj_dirty = true
	var sides := curve.lateral_table()
	_outline.clear_surfaces()
	for offset in offsets:
		_outline.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, _material)
		var i := 0
		while true:
			var station := curve.cum[i]
			var pos := curve.points[i] + sides[i] * (curve.offset_at(station) + offset)
			if key == &"height_a" or key == &"height_b":
				pos.y = lerpf(from_height, to_height, smoothstep(0.0, curve.total, station))
			_outline.surface_add_vertex(pos + Vector3.UP * 0.12)
			if i == curve.points.size() - 1:
				break
			i = mini(i + _stride, curve.points.size() - 1)
		_outline.surface_end()
	var elapsed := Time.get_ticks_usec() - now
	if elapsed > 1600:
		_stride = mini(_stride * 2, 16)
	elif elapsed < 450:
		_stride = maxi(_stride / 2, 1)


func show_batch(ids: PackedInt32Array, builder: RoadMeshBuilder) -> void:
	_outline.clear_surfaces()
	if ids.size() < 2:
		return
	for id in ids:
		var curve := builder.get_edge_curve(id)
		if curve == null or curve.points.size() < 2:
			continue
		_outline.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, _material)
		for point in curve.points:
			_outline.surface_add_vertex(point + Vector3.UP * 0.2)
		_outline.surface_end()


func _start_shape() -> void:
	previewing = true
	_outline.clear_surfaces()


func preview_curve(curve: CurveSample, target: Vector3, at_a: bool) -> void:
	var start := curve.p0 + Vector3.UP * curve.points[0].y
	var end := curve.p3 + Vector3.UP * curve.points[-1].y
	var a := target if at_a else curve.ctrl_a + Vector3.UP * start.y
	var b := curve.ctrl_b + Vector3.UP * end.y if at_a else target
	_start_shape()
	_handle_anchors[CURVE_A if at_a else CURVE_A + 1] = target
	_shape_caption = "控制柄 %.2f m" % RoadGeometry.flat_distance(target, start if at_a else end)
	_proj_dirty = true
	_outline.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, _material)
	_outline.surface_add_vertex(a)
	for i in 33:
		_outline.surface_add_vertex(start.bezier_interpolate(a, b, end, i / 32.0))
	_outline.surface_add_vertex(b)
	_outline.surface_end()


func preview_arm(center: Vector3, side: Vector3, width: float, slide: float) -> void:
	_start_shape()
	_outline.surface_begin(Mesh.PRIMITIVE_LINES, _material)
	_outline.surface_add_vertex(center - side * width * 0.5)
	_outline.surface_add_vertex(center + side * width * 0.5)
	_outline.surface_end()


func preview_node(graph: RoadGraph, member: int, target: Vector3, _whole: bool) -> void:
	_start_shape()
	if _shape_active < NODE_A:
		return
	_handle_anchors[_shape_active] = target + Vector3.UP * graph.get_node_height(member)
	_shape_caption = "X %.1f m  Z %.1f m" % [target.x, target.z]
	_proj_dirty = true
