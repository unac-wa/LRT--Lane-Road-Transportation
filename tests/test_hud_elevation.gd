extends Node

var _failures := 0


func _ready() -> void:
	var editor := preload("res://tests/editor_fixture.tscn").instantiate() as RoadBuilderInput
	add_child(editor)
	await get_tree().process_frame
	await get_tree().process_frame
	editor._set_tool(RoadHUD.Tool.SELECT)
	var graph := editor.graph
	var a := graph.add_node(Vector3(20, 0, -30))
	var b := graph.add_node(Vector3(80, 0, 50))
	var eid := graph.add_edge(a, b)
	await _settle(editor.builder)
	editor._selected_edge = eid
	editor._update_info()
	editor.hud.open_section(RoadHUD.Tab.ELEVATION)
	await get_tree().process_frame
	await get_tree().process_frame
	var page := editor.hud._elevation_page
	var buttons := page._mode_buttons
	_check(page.is_visible_in_tree() and buttons[0].button_pressed, "a rotated straight road starts in straight mode")
	_check(is_equal_approx(page._length_m, 100.0), "initial length")
	_check(not page._details.visible, "a flat road starts with bridge details collapsed")
	buttons[0].button_pressed = false
	_check(buttons[0].button_pressed and not graph.edges[eid].manual_curve, "clicking the active button keeps auto tangents intact")
	buttons[1].button_pressed = true
	_check(graph.edges[eid].manual_curve and buttons[1].button_pressed, "curve button edits the selected edge")
	_check(page._plan_preview.is_curved() and page._length_m > 100.0, "preview follows the edited curve before publication")
	await _settle(editor.builder)
	var sample := editor.builder.get_edge_curve(eid)
	_check(is_equal_approx(page._length_m, sample.total), "plan metric follows the published arc length")
	var previous := graph.edges[eid].ctrl_a
	buttons[0].button_pressed = true
	_check(graph.edges[eid].manual_curve and graph.edges[eid].ctrl_a.is_equal_approx((graph.nodes[b] - graph.nodes[a]) / 3.0), "straight uses endpoint-relative collinear handles")
	_check(not page._plan_preview.is_curved() and buttons[0].button_pressed, "straight restores the preview")
	await _settle(editor.builder)
	editor._history_undo()
	_check(graph.edges[eid].ctrl_a.is_equal_approx(previous), "one undo restores the curve")
	await _settle(editor.builder)
	editor._selected_edge = eid
	editor._update_info()
	editor.hud.open_section(RoadHUD.Tab.ELEVATION)
	_check(buttons[1].button_pressed, "reselecting reads the restored geometry")
	buttons[2].button_pressed = true
	_check(not graph.edges[eid].manual_curve, "auto removes manual control")
	await _settle(editor.builder)
	_check(not page._plan_preview.is_curved(), "an isolated automatic road is straight")
	var next := graph.add_edge(b, graph.add_node(Vector3(180, 0, 50)))
	await _settle(editor.builder)
	_check(buttons[2].button_pressed and page._plan_preview.is_curved(), "the shared tangent of two roads creates an automatic curve")
	var auto_length := page._length_m
	buttons[1].button_pressed = true
	await _settle(editor.builder)
	_check(graph.edges[eid].manual_curve and is_equal_approx(page._length_m, auto_length), "manual mode keeps an existing bend")
	buttons[0].button_pressed = true
	await _settle(editor.builder)
	_check(not page._plan_preview.is_curved(), "manual straight overrides a shared tangent")
	buttons[2].button_pressed = true
	await _settle(editor.builder)
	_check(buttons[2].button_pressed and is_equal_approx(page._length_m, auto_length), "automatic smoothing restores the shared tangent")
	graph.remove_edge(next)
	await _settle(editor.builder)
	graph.set_node_height(b, 12.0)
	editor._update_info(false)
	await _settle(editor.builder)
	await get_tree().process_frame
	var profile := page._profile_preview
	_check(is_equal_approx(profile.slope_percent, 12.0), "average grade uses plan length")
	_check(profile._profile_y(12.0) > profile.PROFILE_TOP_PAD, "steep profiles leave space to raise the upper endpoint")
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = Vector2(profile._profile_x_b(), profile._profile_y(12.0))
	profile._gui_input(press)
	var motion := InputEventMouseMotion.new()
	motion.position = press.position + Vector2.DOWN * 5.0
	profile._gui_input(motion)
	_check(profile.height_b_m < 12.0 and is_equal_approx(graph.get_node_height(b), 12.0), "drag only previews")
	var cancel := InputEventAction.new()
	cancel.action = &"cancel"
	cancel.pressed = true
	profile._input(cancel)
	_check(not profile.is_dragging() and is_equal_approx(page._height_b_m, 12.0), "cancel restores the inspector draft")
	profile._gui_input(press)
	press.pressed = false
	press.position = motion.position
	profile._gui_input(press)
	_check(is_equal_approx(graph.get_node_height(b), profile.height_b_m) and profile.height_b_m < 12.0, "release commits the preview")
	await _settle(editor.builder)
	page._details_button.button_pressed = false
	HudSurfaceBus.bridge_changed.emit(eid, 5.0, PackedFloat32Array([30, 60]), 4.0, "")
	_check(not page._details.visible and page._details_button.text.contains("净空差 1.00 m"), "warnings keep the panel collapsed")
	page._details_button.button_pressed = true
	_check(page._details.visible and page._pier_row.visible and page._bridge_note.text.contains("差 1.00 m"), "expanding reveals pier and clearance controls")
	print("HUD elevation: ALL PASS" if _failures == 0 else "HUD elevation: %d FAILURES" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)


func _settle(builder: RoadMeshBuilder) -> void:
	for frame in 180:
		if builder.geometry_settled():
			return
		await get_tree().process_frame
	_check(false, "geometry did not settle")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: %s" % message)
