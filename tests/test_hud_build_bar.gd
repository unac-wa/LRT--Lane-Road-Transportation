extends Node

var _failures := 0
var _app: RoadBuilderInput
var _bar: HudBuildBar


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		get_viewport().size = Vector2i(1280, 720)
	_app = preload("res://tests/editor_fixture.tscn").instantiate()
	add_child(_app)
	await get_tree().process_frame
	await get_tree().process_frame
	_app._road_presets = RoadPreset.seeds()
	_app.hud.set_build_presets(_app._road_presets)
	_app._set_tool(RoadHUD.Tool.BUILD)
	_bar = _app.hud._build_bar
	await _settle("presets")
	_check(_bar._drawers[0].is_visible_in_tree(), "presets visible on first use")
	var mode_y := _bar._mode_buttons[0].global_position.y
	_click(_bar._cards[1])
	_check(_bar._selected_id == "builtin.four", "clicking thumbnail selects road")
	_click(_bar._rename_button)
	_check(_bar._rename_row.is_visible_in_tree() and _bar._rename_edit.text == "双向四车道", "rename in place")
	await _settle("rename")
	_click(_bar._rename_cancel)
	_check(not _bar._rename_row.visible, "cancel restores filter")
	_click(_bar._tabs[1])
	await _settle("snap")
	_check(_bar._drawers[1].visible and not _bar._drawers[0].visible, "only alignment open")
	_check(absf(mode_y - _bar._mode_buttons[0].global_position.y) < 2.0, "mode row stays anchored")
	var distance := _bar._constraint_buttons[BuildConstraint.Kind.FIXED_DISTANCE]
	_click(distance)
	_check(_bar._distance_field.editable and _app._build_constraints.is_on(BuildConstraint.Kind.FIXED_DISTANCE), "distance switch enables editor")
	_check(_bar._tabs[1].text == distance.text, "active constraint remains visible in the heading")
	_click(distance)
	_click(_bar._tabs[2])
	await _settle("ramp")
	_check(_bar._drawers[2].visible and not _bar._drawers[1].visible, "only ramp open")
	_click(_bar._mode_buttons[BuildMode.Kind.TRANSITION])
	_check(_bar._tabs[2].disabled and not _bar._drawers[2].visible, "transition excludes ramps")
	_click(_bar._mode_buttons[BuildMode.Kind.STRAIGHT])
	_check(not _bar._tabs[2].disabled, "straight restores ramps")
	_bar._tabs[0].button_pressed = false
	await _settle("compact")
	_check(not _bar._drawers.any(func(drawer: Control) -> bool: return drawer.visible), "compact mode")
	_bar._tabs[0].button_pressed = true
	await _settle("")
	_click(_bar._cards.back())
	_check(_bar._tabs[2].disabled, "sidewalk excludes ramps")
	_click(_bar._cards[4])
	_check(_bar._drawers[2].visible, "selecting a ramp from sidewalk opens its settings")
	_bar._tabs[0].button_pressed = true
	_bar._search.text = "无此名称"
	_bar._search.text_changed.emit(_bar._search.text)
	_check(_bar._cards.is_empty() and _bar.get_node("%EmptyState").visible, "empty search")
	_bar._search.clear()
	var rows := RoadPreset.seeds()
	for i in 7:
		var extra := RoadPreset.new()
		extra.id = "extra%d" % i
		extra.name = "测试道路 %d" % i
		rows.append(extra)
	_bar.adopt_presets(rows)
	await _settle("")
	_click(_bar.get_node("%Next"))
	_check(not _bar._cards.front().visible and _bar._cards[_bar._card_flow.columns].visible, "next page")
	_click(_bar.get_node("%Previous"))
	_check(_bar._cards.front().visible, "previous page")
	print("HUD build bar: %d failures" % _failures)
	get_tree().quit(1 if _failures else 0)


func _settle(caption: String) -> void:
	for frame in 5:
		await get_tree().process_frame
	var dock := _app.hud._build_card
	_check(not dock.scroll.get_h_scroll_bar().visible and not dock.scroll.get_v_scroll_bar().visible, "no scrollbars " + caption)
	var folder := OS.get_environment("ROAD_UI_TEST")
	if not folder.is_empty() and not caption.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(folder.path_join("build-" + caption + ".png"))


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
