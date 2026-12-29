extends Node

var _failures := 0
var _commits := 0
var _app: RoadBuilderInput


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		get_viewport().size = Vector2i(1600, 900)
	_app = preload("res://tests/editor_fixture.tscn").instantiate()
	add_child(_app)
	await get_tree().process_frame
	await get_tree().process_frame
	_app._set_tool(RoadHUD.Tool.SELECT)
	var graph := _app.graph
	var a := graph.add_node(Vector3(-40, 0, 0))
	var b := graph.add_node(Vector3(40, 0, 0))
	var eid := graph.add_edge(a, b)
	graph.set_edge_param(eid, RoadEdge.Param.WIDTH, 18.0)
	graph.set_edge_end_offset(eid, false, 1.0, 0.0)
	await _settle()
	_app._selected_edge = eid
	_app._selected_lane = 0
	_app._update_info()
	_app.hud.open_section(RoadHUD.Tab.SURFACE)
	for i in 4:
		await get_tree().process_frame
	var page := _app.hud._surface_page
	var diagram := page._diagram
	var edge := graph.edges[eid]
	var caption := page._lane_width.get_parent().get_parent().get_parent().get_child(0) as Control
	_button(caption, caption.size * 0.5, true)
	_button(caption, caption.size * 0.5, false)
	await get_tree().process_frame
	_check(page._lane_width.has_focus(), "clicking the width caption edits the number")
	page._lane_width.release_focus()
	var lock := page._lane_speed_lock
	var locked := lock.button_pressed
	for i in 2:
		_button(lock, lock.size * 0.5, true)
		_button(lock, lock.size * 0.5, false)
		_check(lock.button_pressed == (locked if i else not locked) and not page._lane_speed.has_focus(), "speed lock remains independent")
	_check(diagram.is_visible_in_tree() and page._slide_row.visible, "selected road shows section and end faces")
	_check(diagram._bike_widths.is_equal_approx(Vector2(2, 2)), "symmetric bike lanes")
	HudSurfaceBus.lane_offset_changed.emit(1.25)
	_check(not diagram._left_bike.has_area() and diagram._right_bike.has_area(), "sub-metre strip hidden")
	HudSurfaceBus.lane_offset_changed.emit(0.0)
	page._width_field.preview_changed.emit(15.0)
	_check(not diagram._left_bike.has_area() and not diagram._right_bike.has_area() and edge.width == 18.0, "road draft hides bike lanes without committing")
	page._width_field.preview_ended.emit()
	HudSurfaceBus.lane_width_lock_changed.emit(true)
	var grip := Vector2(diagram._cells[1].end.x, diagram.size.y * 0.5)
	_button(diagram, grip, true)
	_move(diagram, grip + Vector2(16, 0))
	_check(page._width_field.get_value() > 18.0 and diagram._bike_widths.is_equal_approx(Vector2(2, 2)), "locked width preserves both strips during drag")
	_escape()
	_button(diagram, grip, false)
	HudSurfaceBus.lane_width_lock_changed.emit(false)
	_check(edge.width == 18.0 and page._width_field.get_value() == 18.0, "width draft cancelled")
	HudSurfaceBus.sidewalk_left_changed.connect(func(_v: float) -> void: _commits += 1)
	var start := diagram._left_side.get_center()
	_button(diagram, start, true)
	_move(diagram, start - Vector2(20, 0))
	_check(edge.sidewalk_left == 3.0 and page._sidewalk_left.get_value() > 3.0, "preview without graph mutation")
	_escape()
	_button(diagram, start, false)
	_check(_commits == 0 and page._sidewalk_left.get_value() == 3.0, "cancel restores field")
	_drag(diagram, start, Vector2(-20, 0))
	_check(_commits == 1 and edge.sidewalk_left > 3.0 and edge.sidewalk_right == 3.0, "left drag commits once")
	_drag(diagram, diagram._right_side.get_center(), Vector2(-120, 0))
	_check(edge.sidewalk_right == 0.0, "right width clamped at zero")
	_drag(diagram, Vector2(diagram.size.x - 4, diagram.size.y * 0.5), Vector2(28, 0))
	_check(edge.sidewalk_right > 0.0, "outside grip restores a zero width sidewalk")
	for i in [0, 3]:
		var cell := diagram._cells[i]
		var lane := edge.lane_group.lanes[i]
		var y := diagram._stop_y(cell, lane.forward, 0.0)
		_drag(diagram, Vector2(cell.get_center().x, y), Vector2(0, 24 if lane.forward else -24))
		_check(lane.setback > 0 and page._lane_setback.get_value() == lane.setback and page._selected_lane == i, "direction-aware lane retreat")
	for left in [true, false]:
		var rect := diagram._left_bike if left else diagram._right_bike
		var y := diagram._stop_y(rect, not left, 0.0)
		_drag(diagram, Vector2(rect.get_center().x, y), Vector2(0, -26 if left else 32))
	_check(edge.bike_setback_left > 0 and edge.bike_setback_right > edge.bike_setback_left, "independent bike retreats")
	var left_setback := edge.bike_setback_left
	_app._history_undo()
	_check(graph.edges[eid].bike_setback_left == left_setback and graph.edges[eid].bike_setback_right == 0.0, "undo right bike only")
	_app._history_redo()
	edge = graph.edges[eid]
	_app._selected_edge = eid
	_app._update_info()
	_app.hud.open_section(RoadHUD.Tab.SURFACE)
	await _settle()
	await get_tree().process_frame
	_check(edge.slide_a == 0.0 and edge.slide_b == 0.0, "stop lines do not move faces")
	var track := page._end_slide
	_button(track, Vector2(9, 18), true)
	_move(track, Vector2(35, 18))
	_check(edge.slide_a == 0 and page._slide_fields[0].get_value() > 0, "face drag previews locally")
	_escape()
	_button(track, Vector2(35, 18), false)
	_check(edge.slide_a == 0 and page._slide_fields[0].get_value() == 0, "escape discards face draft")
	_drag(track, Vector2(9, 18), Vector2(19, 0))
	var slide_a := edge.slide_a
	_check(slide_a > 0 and edge.offset_a == 1.0 and edge.slide_b == 0, "A end keeps its lateral offset")
	_drag(track, Vector2(track.size.x - 9, 18), Vector2(-20, 0))
	_check(edge.slide_b > 0 and edge.slide_a == slide_a, "B end moves independently")
	_app._history_undo()
	_check(graph.edges[eid].slide_b == 0.0 and graph.edges[eid].slide_a == slide_a, "undo B only")
	_app._history_redo()
	_check(graph.edges[eid].slide_b > 0, "redo B")
	await _settle()
	if DisplayServer.get_name() != "headless" and OS.has_environment("ROAD_UI_TEST"):
		_app._selected_edge = eid
		_app._update_markers()
		_app._update_info()
		_app.hud.open_section(RoadHUD.Tab.SURFACE)
		await _capture("surface")
		_app.hud.open_section(RoadHUD.Tab.ELEVATION)
		HudSurfaceBus.curve_shape_requested.emit(true)
		HudSurfaceBus.node_height_changed.emit(true, 3.0)
		await _settle()
		await _capture("profile")
	print("HUD cross section: %d failures" % _failures)
	get_tree().quit(1 if _failures else 0)


func _settle() -> void:
	for i in 240:
		if _app.builder.geometry_settled():
			return
		await get_tree().process_frame
	_check(false, "geometry did not settle")


func _capture(name: String) -> void:
	var folder := OS.get_environment("ROAD_UI_TEST")
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(folder.path_join(name + ".png"))


func _drag(control: Control, start: Vector2, delta: Vector2) -> void:
	_button(control, start, true)
	_move(control, start + delta * 0.5)
	_button(control, start + delta, false)


func _button(control: Control, local: Vector2, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = control.get_global_transform_with_canvas() * local
	event.global_position = event.position
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	get_viewport().push_input(event, true)


func _move(control: Control, local: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = control.get_global_transform_with_canvas() * local
	event.global_position = event.position
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(event, true)


func _escape() -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE
	event.pressed = true
	get_viewport().push_input(event, true)


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		push_error(message)
