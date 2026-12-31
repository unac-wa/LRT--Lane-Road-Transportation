extends Node

var _failures := 0


func _ready() -> void:
	var app := preload("res://tests/editor_fixture.tscn").instantiate() as RoadBuilderInput
	add_child(app)
	await _settle()
	var hud := app.hud
	var chrome := hud._chrome
	var graph := app.graph
	var center := graph.add_node(Vector3.ZERO)
	var edge := graph.add_edge(graph.add_node(Vector3(-50, 0, 0)), center)
	graph.add_edge(center, graph.add_node(Vector3(50, 0, 0)))
	graph.add_edge(center, graph.add_node(Vector3(0, 0, 50)))
	_check(app._build_junction_arms(center).size() == 3, "new junction has all arms before mesh publication")
	app._set_tool(RoadHUD.Tool.SELECT)
	app._selected_edge = edge
	app._update_info()
	await _settle()
	var rect := hud._inspector_card.get_rect()
	hud.open_section(RoadHUD.Tab.MARKINGS)
	await _settle()
	_check(rect.is_equal_approx(hud._inspector_card.get_rect()), "docked pages stay fixed")
	_click(chrome.context_bar.get_node("Body/HandlesLabel"))
	_check(not app._handles_visible, "caption toggles handles")
	_click(chrome.context_bar._handles_switch)
	_check(app._handles_visible, "switch toggles once")
	app._clear_selection()
	app._update_info()
	await _settle()
	_click(chrome.tool_rail._line_button)
	await _settle("paint")
	var options := chrome.tool_options
	_check(options._paint_settings.is_visible_in_tree() and not options._replace_row.visible, "paint opens with only paint options")
	_click(options._replace_check)
	await _settle("replace")
	_check(app._replace_active and not options._paint_settings.visible and options._replace_row.visible, "replace switches the tool and panel")
	_click(options._paint_button)
	_check(not app._replace_active, "back to paint")
	_click(chrome.tool_rail._build_button)
	await _settle("road")
	_check(not chrome.action_bar.visible and options._build_section.visible, "construction has one action dock")
	_click(chrome.tool_rail._building_button)
	await _settle("building")
	var panel := app._buildings._panel
	panel.show_state("select", "未接入人行道", BuildingRecord.new(), 3, 0)
	await _settle("house")
	_check(not panel._block_controls.visible and panel._buttons["roof"].is_visible_in_tree(), "house edits before block edits")
	_click(panel._block_toggle)
	_check(panel._buttons["regenerate"].is_visible_in_tree(), "expand block tools")
	_click(chrome.tool_rail._select_button)
	await _settle()
	var top := chrome.top_bar
	_check(top._status_check.button_pressed == chrome.footer.visible, "settings reflect actual footer visibility")
	var slot := SaveSlot.new()
	slot.name = "滨江路网 · 241001"
	slot.index = 4
	top.set_save_slots([slot], 4)
	_check(top._save_name.text == "滨江路网" and top._save_action.requires_confirmation, "overwrite keeps the base name")
	_click(top._files_button)
	await _settle("files")
	_check(top._files.visible and top._files.find_children("*", "OptionButton").is_empty(), "single-layer save list")
	top._clear_button.begin_confirm()
	top._save_delete.begin_confirm()
	_check(not top._clear_button._count.visible, "only one pending confirmation")
	top._save_option.select(0)
	top._save_option.item_selected.emit(0)
	_check(not top._save_delete._count.visible and not top._save_action.requires_confirmation, "changing slots cancels deletion")
	top._files.hide()
	await _settle()
	_click(top._settings_button)
	await _settle("settings")
	_check(top._settings.visible and top._ui_scale_option.get_child_count() == HudStyle.UI_SCALE_OPTIONS.size(), "all scales available inline")
	top._settings.hide()
	await _settle()
	hud.radial_menu.configure(RoadHUD.SelectionMode.ROAD, false)
	hud.radial_open(get_viewport().get_visible_rect().size / 2)
	await get_tree().create_timer(0.25).timeout
	await _settle("wheel")
	hud.radial_close()
	hud._apply_ui_scale_percent(200)
	hud._update_hud_scale()
	app._selected_edge = edge
	app._update_info()
	await _settle("zoomed")
	_check(chrome.tool_rail.get_rect().end.y <= chrome.footer.position.y, "all tools fit at 200%")
	_check(chrome.action_bar.get_rect().end.x <= hud._inspector_card.position.x, "actions clear the inspector at 200%")
	_check(chrome.top_bar.size.x <= chrome.size.x + 1, "header fits at 200%")
	app._clear_selection()
	app._update_info()
	app._set_tool(RoadHUD.Tool.BUILD)
	await _settle("zoomed-build")
	_check(not hud._build_card.panel.get_rect().intersects(chrome.tool_rail.get_rect()), "build dock clears the tool rail")
	print("HUD chrome: %d failures" % _failures)
	get_tree().quit(1 if _failures else 0)


func _settle(stage := "") -> void:
	for frame in 5:
		await get_tree().process_frame
	var folder := OS.get_environment("ROAD_UI_TEST")
	if not folder.is_empty() and stage != "" and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(folder.path_join(stage + ".png"))


func _click(control: Control) -> void:
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = control.get_global_rect().get_center()
		event.global_position = event.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		get_viewport().push_input(event, true)


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: " + message)
