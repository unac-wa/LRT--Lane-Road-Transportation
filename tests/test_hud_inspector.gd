extends Node

var _failures := 0
var _app: RoadBuilderInput


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		get_viewport().size = Vector2i(1280, 720)
	_app = preload("res://tests/editor_fixture.tscn").instantiate()
	add_child(_app)
	await get_tree().process_frame
	await get_tree().process_frame
	_app._set_tool(RoadHUD.Tool.SELECT)
	var graph := _app.graph
	var a := graph.add_node(Vector3(-40, 0, 0))
	var b := graph.add_node(Vector3(40, 0, 0))
	_app._selected_edge = graph.add_edge(a, b)
	_app._selected_lane = 0
	_app._update_info()
	var hud := _app.hud
	var card := hud._inspector_card
	hud.open_section(RoadHUD.Tab.SURFACE)
	await _settle("surface")
	for arrow_id in range(Lane.Arrow.STRAIGHT, Lane.ARROW_COUNT):
		_check(hud._surface_page._arrow_buttons[arrow_id].icon != null, Lane.arrow_label(arrow_id))
	await _click(hud._tab_bar._buttons[RoadHUD.Tab.MARKINGS])
	await _settle("markings")
	_check(not card._footer.visible and hud._markings_page.is_visible_in_tree(), "markings are live")
	_check(hud._markings_page._form_buttons.size() == RoadEdge.MARKING_FORM_COUNT, "all line patterns reachable")
	var preview := hud._markings_page._preview
	var strokes := preview._build_layout()
	_check(strokes[0].slot == 3 and strokes[0].x < strokes[1].x, "leftmost divider matches the section's lane order")
	_check(hud._markings_page._position_text(3).contains("01 / 02"), "display numbers count from left")
	await _click(hud._tab_bar._buttons[RoadHUD.Tab.PROPS])
	await _settle("facilities")
	var props := hud._props_page
	_check(card._footer.visible and props.can_apply_lamps(), "lamps have an apply action")
	var avoid := props._avoid_switch
	var initial := avoid.is_on()
	var row := props._avoid_button
	hud._prop_card.scroll.ensure_control_visible(row)
	await _click(row)
	_check(avoid.is_on() != initial and props._facility.avoid_junction == avoid.is_on(), "whole switch row toggles once")
	await _click(avoid)
	_check(avoid.is_on() == initial, "switch itself toggles only once")
	hud._prop_card.scroll.scroll_vertical = 0
	await _click(props._kind_buttons[FacilitySettings.Kind.GUARDRAIL])
	await _settle("guardrail")
	_check(not card._footer.visible and props._preview_only.visible and not props._pole_field.is_visible_in_tree(), "preview-only guardrail has no lamp actions")
	await _click(props._kind_buttons[FacilitySettings.Kind.TREE])
	await _settle("tree")
	_check(props._tree_section.visible and not card._footer.visible, "trees use immediate changes")
	await _click(hud._tab_bar._buttons[RoadHUD.Tab.PRESETS])
	var library := hud._presets_page
	HudBuildBus.road_presets_changed.emit(RoadPreset.seeds())
	await _settle("presets")
	_check(card._footer.visible and library.can_apply_road(), "road library has apply action")
	_check(library._cards[0].width_label.is_visible_in_tree(), "selected width stays visible")
	var walk_filter := library._chips_row.find_children("*", "Button", false, false)
	var walk_found := false
	for item: Button in walk_filter:
		if item.text == "步行道路":
			await _click(item)
			walk_found = library._cards.size() == 1 and library._cards[0].preset.id == RoadPreset.SIDEWALK_ID
	_check(walk_found, "sidewalk category available")
	if walk_found:
		_check(library._cards[0].preview._walk_only, "sidewalk cards do not draw motor lanes")
	var modes := library.get_node("Body/Modes")
	await _click(modes.get_child(1))
	await _settle("lane-presets")
	_check(library._lane_body.visible and not library.can_apply_road() and not card._footer.visible, "lane library hides road action")
	await _click(modes.get_child(0))
	_check(library._road_body.visible and card._footer.visible, "return to roads")
	library._on_search_changed("no-such-item")
	_check(not card._footer.visible, "empty results cannot be applied")
	print("HUD inspector: %d failures" % _failures)
	get_tree().quit(1 if _failures else 0)


func _settle(label: String) -> void:
	for i in 4:
		await get_tree().process_frame
	var folder := OS.get_environment("INSPECTOR_TEST_SHOTS")
	if not folder.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(folder.path_join(label + ".png"))


func _click(control: Control) -> void:
	await get_tree().process_frame
	var point := control.get_global_transform_with_canvas() * (control.size * 0.5)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		get_viewport().push_input(event, true)
	await get_tree().process_frame


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: %s" % message)
