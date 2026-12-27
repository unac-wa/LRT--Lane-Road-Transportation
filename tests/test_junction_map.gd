extends Node

var _failures := 0
var _app: RoadBuilderInput


func _ready() -> void:
	var window := get_window()
	window.size = Vector2i(1280, 720)
	_app = preload("res://tests/editor_fixture.tscn").instantiate()
	add_child(_app)
	await get_tree().process_frame
	await get_tree().process_frame
	var graph := _app.graph
	var junction := graph.add_node(Vector3.ZERO)
	for direction: Vector3 in [Vector3.FORWARD, Vector3.RIGHT, Vector3.BACK, Vector3.LEFT]:
		graph.add_edge(junction, graph.add_node(direction * 75.0))
	graph.set_junction_lights(junction, true)
	_app._selected_node = junction
	_app._update_info()
	var hud := _app.hud
	var deadline := Time.get_ticks_msec() + 5000
	while hud._junction_editor == null or hud._junction_editor.canvas.rows.is_empty():
		if Time.get_ticks_msec() >= deadline:
			printerr("FAIL: the fixture junction does not publish its map")
			get_tree().quit(1)
			return
		await get_tree().process_frame
	hud.open_junction_editor()
	await get_tree().process_frame
	await get_tree().process_frame
	var editor := hud._junction_editor
	var canvas := editor.canvas
	var source: Vector2i = canvas._guide_inlets.keys()[0]
	var source_index := canvas._guide_inlets[source]
	var targets: Array[Vector2i] = []
	for target in canvas._guide_outlets:
		if target.x != source.x:
			targets.append(target)
	if targets.size() < 2:
		printerr("FAIL: the fixture junction has fewer than two distinct outlets")
		get_tree().quit(1)
		return
	_click(canvas, canvas._badge(canvas.rows[source_index]))
	_check(canvas.selected == source_index and editor._sidebar.visible, "normal mode still picks the lane")
	_click(editor._guide_toggle, editor._guide_toggle.size * 0.5)
	await get_tree().process_frame
	_check(canvas.guide_mode and editor._guide_sidebar.visible and not editor._sidebar.visible,
		"guide tool switches to its own controls")
	_check(not editor._save.visible, "guide tool applies its edits immediately and hides the signal save button")
	canvas.orient(0.31)
	var anchor := canvas.size * Vector2(0.55, 0.53)
	_mouse(canvas, anchor, MOUSE_BUTTON_WHEEL_DOWN, true)
	_mouse(canvas, anchor, MOUSE_BUTTON_WHEEL_DOWN, false)
	_mouse(canvas, anchor, MOUSE_BUTTON_MIDDLE, true)
	_motion(canvas, anchor + Vector2(18, -15), Vector2(18, -15), MOUSE_BUTTON_MASK_MIDDLE)
	_mouse(canvas, anchor + Vector2(18, -15), MOUSE_BUTTON_MIDDLE, false)
	_click(canvas, canvas._badge(canvas.rows[source_index]))
	_check(canvas.guide_source_index() == source_index and _links(junction).is_empty(),
		"rotated, scaled and panned picking selects the source without editing")
	var position := canvas._outlet_badge(targets[0])
	_check(Rect2(Vector2.ZERO, canvas.size).has_point(position) and canvas._pick_guide(position) == targets[0],
		"the zoomed outlet badge remains visible and pickable")
	_mouse(canvas, position, MOUSE_BUTTON_LEFT, true)
	_check(_links(junction).is_empty(), "a pressed outlet does not edit")
	_motion(canvas, position + Vector2(12, 0), Vector2(12, 0), MOUSE_BUTTON_MASK_LEFT)
	_mouse(canvas, position, MOUSE_BUTTON_LEFT, false)
	_check(_links(junction).is_empty(), "dragging an outlet does not edit")
	_click(canvas, position)
	var first := Vector4i(source.x, source.y, targets[0].x, targets[0].y)
	_check(_links(junction).has(first) and canvas.guide_link_count() == 1,
		"outlet release publishes the authoritative link")
	_click(canvas, canvas._outlet_badge(targets[1]))
	var second := Vector4i(source.x, source.y, targets[1].x, targets[1].y)
	_check(_links(junction).has(first) and _links(junction).has(second) and canvas.guide_link_count() == 2,
		"the same source accepts multiple outlets")
	_click(canvas, position)
	_check(not _links(junction).has(first) and _links(junction).has(second), "clicking a linked outlet removes that pair")
	canvas.fit()
	await _capture("junction-map-guides")
	window.size = Vector2i(900, 580)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(editor._guide_sidebar.get_global_rect().end.x <= editor.get_global_rect().end.x and canvas.size.x > 240,
		"small layout keeps the map and its guide controls in view")
	await _capture("junction-map-narrow")
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	window.push_input(escape, true)
	_check(hud.is_junction_editor_open() and canvas.guide_source_index() < 0 and _links(junction).has(second),
		"escape clears the source and keeps the editor open")
	_click(editor._guide_toggle, editor._guide_toggle.size * 0.5)
	_check(not canvas.guide_mode and editor._save.visible,
		"leaving guide mode restores the signal settings and save button")
	_app._history_undo()
	_check(_links(junction).has(first) and _links(junction).has(second), "one undo restores the removed pair")
	_app._history_redo()
	_check(_links(junction).size() == 1 and _links(junction).has(second), "redo removes only the same pair")
	var job := _app.builder._pipeline.job
	deadline = Time.get_ticks_msec() + 5000
	while job.phase != MeshJob.RebuildPhase.IDLE or job.pending_delay >= 0.0:
		if Time.get_ticks_msec() >= deadline:
			_check(false, "mesh work settles before teardown")
			break
		await get_tree().process_frame
	window.size = Vector2i(1280, 720)
	_app._selected_node = junction
	_app._update_info()
	await get_tree().process_frame
	hud.open_junction_editor()
	await get_tree().process_frame
	await get_tree().process_frame
	await _capture("junction-map-settings")
	print("junction map: ALL PASS" if _failures == 0 else "junction map: %d FAILURES" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)


func _capture(name: String) -> void:
	var output := OS.get_environment("ROAD_JUNCTION_MAP_CAPTURE")
	if output.is_empty() or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	_check(get_viewport().get_texture().get_image().save_png(output.path_join(name + ".png")) == OK, "capture " + name)


func _links(junction: int) -> Array[Vector4i]:
	var design := _app.graph.get_junction_design(junction)
	var empty: Array[Vector4i] = []
	return design.guide_overrides if design != null else empty


func _click(control: Control, point: Vector2) -> void:
	_mouse(control, point, MOUSE_BUTTON_LEFT, true)
	_mouse(control, point, MOUSE_BUTTON_LEFT, false)


func _mouse(control: Control, point: Vector2, button: MouseButton, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = control.get_global_transform_with_canvas() * point
	event.button_index = button
	event.pressed = pressed
	get_viewport().push_input(event, true)


func _motion(control: Control, point: Vector2, relative: Vector2, button_mask: int) -> void:
	var transform := control.get_global_transform_with_canvas()
	var event := InputEventMouseMotion.new()
	event.position = transform * point
	event.relative = transform.basis_xform(relative)
	event.button_mask = button_mask
	get_viewport().push_input(event, true)


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		printerr("FAIL: ", message)
