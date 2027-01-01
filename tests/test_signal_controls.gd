extends Node

var _failures := 0
var _app: RoadBuilderInput
var _editor: HudSignalMapEditor
var _page: HudSignalPage
var _junction: int


func _ready() -> void:
	get_window().size = Vector2i(1280, 720)
	_app = preload("res://tests/editor_fixture.tscn").instantiate()
	add_child(_app)
	await get_tree().process_frame
	_junction = _app.graph.add_node(Vector3.ZERO)
	for direction: Vector3 in [Vector3.FORWARD, Vector3.RIGHT, Vector3.BACK, Vector3.LEFT]:
		_app.graph.add_edge(_junction, _app.graph.add_node(direction * 75.0))
	_app.graph.set_junction_lights(_junction, false)
	_app.graph.set_junction_crosswalk(_junction, false)
	await _wait_for(func() -> bool: return _app.builder.geometry_settled())
	_app._selected_node = _junction
	_app._update_info()
	var hud := _app.hud
	if hud == null:
		_check(false, "fixture starts with a HUD")
		_finish()
		return
	if not await _wait_for(func() -> bool:
		return hud._junction_editor != null and not hud._junction_editor.canvas.rows.is_empty()
	):
		_check(false, "fixture publishes its junction map")
		_finish()
		return
	_editor = hud._junction_editor
	_page = hud._signal_page
	await _test_junction_controls(hud)
	hud.open_section(RoadHUD.Tab.SIGNAL)
	await get_tree().process_frame
	_click(_page._map_edit)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_editor.visible and _page.get_draft() == null, "signal inspector opens the unconfigured junction map")
	_click(_editor._enable)
	if not await _wait_for(func() -> bool: return _page.get_draft() != null):
		_check(false, "enabling the selected junction installs a signal plan")
		_finish()
		return
	_check(_editor._enable.button_pressed and _editor._save.visible, "enabling lights reveals plan controls")
	_click(_editor._crosswalks)
	if not await _wait_for(func() -> bool: return _find_lane("walk") >= 0):
		_check(false, "enabling crossings exposes pedestrian control")
		_finish()
		return
	await _test_individual_controls()
	await _test_plan_shortcuts()
	await _test_signal_clock()
	await _test_narrow()
	await _wait_for(func() -> bool:
		var job := _app.builder._pipeline.job
		return job.phase == MeshJob.RebuildPhase.IDLE and job.pending_delay < 0.0
	)
	_finish()


func _test_junction_controls(hud: RoadHUD) -> void:
	hud.open_section(RoadHUD.Tab.JUNCTION)
	var page := hud._junction_page
	await get_tree().process_frame
	await get_tree().process_frame
	await _capture("junction")
	_check(page._lights_check.is_visible_in_tree() and not page._transition_median_check.visible,
		"four-way junction shows signal controls without transition settings")
	if page._arm_edges.is_empty():
		_check(false, "junction arm rows populated")
		return
	var arm := page._arm_rows[page._arm_edges[0]]
	var was_checked := arm.check.button_pressed
	_click(arm.check, Vector2(arm.check.size.x - 5.0, arm.check.size.y * 0.5))
	_check(arm.check.button_pressed != was_checked, "clicking the road name toggles the arm")
	_click(arm.check)
	_click(page._details_toggle)
	_check(not page._details_body.visible and page._lights_check.is_visible_in_tree()
		and page._channel_header.is_visible_in_tree(), "offset fold leaves other controls available")
	_click(page._details_toggle)
	hud.open_section(RoadHUD.Tab.MARKINGS)
	await get_tree().process_frame
	await get_tree().process_frame
	var markings := hud._junction_markings
	var row := markings._crosswalk_rows.values()[0] as CrosswalkRow
	_check(row.road_name.text.contains("#"), "crosswalk row identifies its road")
	_check(not markings._section.visible and markings._crosswalk_body.is_visible_in_tree(),
		"empty marking group leaves crosswalks directly available")
	_click(row.road_name)
	await get_tree().process_frame
	_check(row.length_field.has_focus(), "road name edits the corresponding crossing width")
	row.length_field.release_focus()
	await _capture("crosswalk")


func _capture(label: String) -> void:
	var path := OS.get_environment("ROAD_UI_TEST")
	if path.is_empty() or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path.path_join(label + ".png"))


func _test_individual_controls() -> void:
	var motor := _find_lane("motor")
	var walk := _find_lane("walk")
	_pick_lane(walk)
	_check(_editor.canvas.selected == walk and not _editor._modes[SignalPlan.Mode.ENTER_WAIT].visible,
		"pedestrian selection exposes only stop and go")
	await _click_scrolled(_editor._modes[SignalPlan.Mode.GO])
	_check(_lane_mode(walk) == SignalPlan.Mode.GO, "the pedestrian command edits the active phase")
	_pick_lane(motor)
	_check(_editor.canvas.selected == motor, "the map badge selects a motor lane")
	var row: Dictionary = _editor.canvas.rows[motor]
	await _click_scrolled(_editor._kinds[JunctionDesign.WaitKind.STRAIGHT])
	var valid_wait := await _wait_for(func() -> bool:
		return bool(_editor.canvas.rows[motor].wait_valid)
	)
	_check(valid_wait, "straight wait control produces a path for the four-way fixture")
	if valid_wait:
		await _edit_number(_editor._length, "6.25")
		var wait := _app.graph.get_junction_design(_junction).wait_for(row.edge, row.slot)
		_check(is_equal_approx(wait.y, 6.25), "wait length preserves fractional metres")
		var original_count := _page.get_draft().phases.size()
		var saved_count := _saved_plan().phases.size()
		_editor._pair_wait()
		var paired := _page.get_draft()
		_check(paired.phases.size() == original_count + 1 and paired.lane_mode(0, row.key, row.arm) == SignalPlan.Mode.ENTER_WAIT, "wait pairing adds a release after the entry phase")
		_check(paired.lane_mode(1, row.key, row.arm) == SignalPlan.Mode.GO and paired.validation_error().is_empty(), "paired phase releases the selected lane")
		_editor._seek_preview(0.1)
		_check(_editor.canvas.preview_lamp(_editor.canvas.rows[motor]) == SignalPlan.State.ENTER_WAIT, "timeline shows entry into waiting area")
		_editor._seek_preview(paired.phases[0].green + paired.phases[0].yellow + paired.phases[0].all_red + 0.1)
		_check(_editor.canvas.preview_lamp(_editor.canvas.rows[motor]) == SignalPlan.State.GREEN, "timeline shows dedicated release")
		_editor._end_preview()
		_check(_saved_plan().phases.size() == saved_count and _page.current_phase() == 0, "preview leaves live signal and editing phase untouched")
		_page.select_phase(1)
		_page.remove_phase()
		_page.select_phase(0)
		await _click_scrolled(_editor._modes[SignalPlan.Mode.ENTER_WAIT])
		_check(_lane_mode(motor) == SignalPlan.Mode.ENTER_WAIT, "valid wait path enables the enter-only command")
		await _click_scrolled(_editor._kinds[JunctionDesign.WaitKind.NONE])
		_check(await _wait_for(func() -> bool: return not bool(_editor.canvas.rows[motor].wait_valid)),
			"turning off the wait area refreshes the selected lane")
		_check(not _editor._modes[SignalPlan.Mode.ENTER_WAIT].visible and _lane_mode(motor) == SignalPlan.Mode.STOP,
			"removing the wait path clears the incompatible command")
	await _edit_number(_editor._times[0], "31.4")
	await _edit_number(_editor._times[1], "4.2")
	await _edit_number(_editor._times[2], "1.6")
	var expected := Vector3(31.4, 4.2, 1.6)
	_check(_timing(0).is_equal_approx(expected), "all three timing fields retain tenths of a second")
	_check(not is_equal_approx(_saved_plan().phases[0].green, expected.x), "the inspector keeps timing edits in its draft")
	await _click_scrolled(_editor.get_node("%RoadHeader"))
	await _edit_number(_editor._road_field, "2.5")
	var lane := _app.graph.edges[int(row.edge)].lane_group.lanes[int(row.slot)]
	_check(is_equal_approx(lane.setback, 2.5), "the map still edits the individual stop-line setback")
	_check(await _wait_for(func() -> bool:
		return is_equal_approx(_editor.canvas.rows[motor].setback, 2.5)
	), "the map receives updated stop-line geometry")
	_check(_timing(0).is_equal_approx(expected) and _page.is_dirty(),
		"refreshing lane geometry preserves unsaved timing")
	_click(_editor._enable)
	_check(_editor._enable.button_pressed and _page.is_dirty(), "dirty plans cannot be silently disabled")
	_click(_editor._save)
	_check(not _page.is_dirty() and is_equal_approx(_saved_plan().phases[0].green, expected.x),
		"saving commits the map draft through the simulation")
	var count := _page.get_draft().phases.size()
	_click(_editor._add)
	_check(_page.get_draft().phases.size() == count + 1 and _page.current_phase() == count,
		"adding a phase selects its blank draft")
	_check(_lane_mode(motor) == SignalPlan.Mode.STOP, "new phase starts with all lanes stopped")
	_click(_editor._remove)
	_check(_page.get_draft().phases.size() == count, "removing a phase updates plan structure")
	_click(_editor._back)
	_check(_editor.visible and _editor.is_close_confirmation_open(), "returning with edits requires a decision")
	await _click_scrolled(_editor.get_node("%Continue"))
	_check(_editor.visible and _page.is_dirty(), "canceling the confirmation retains the draft")
	await _click_scrolled(_editor._save)
	await _capture("map")


func _test_plan_shortcuts() -> void:
	var duplicate := _editor.get_node_or_null("%DuplicatePhase") as Button
	var copy := _editor.get_node_or_null("%CopyTiming") as Button
	var paste := _editor.get_node_or_null("%PasteTiming") as Button
	var group_stop := _editor.get_node_or_null("%GroupStop") as Button
	var group_go := _editor.get_node_or_null("%GroupGo") as Button
	var quick := _editor.get_node_or_null("%QuickToggle") as Button
	if duplicate == null or copy == null or paste == null or group_stop == null or group_go == null or quick == null:
		_check(false, "the map provides all timing and lane shortcuts")
		return
	var motor := _find_lane("motor")
	var row: Dictionary = _editor.canvas.rows[motor]
	var peer := _find_lane("motor", row.edge, motor + 1)
	var walk := _find_lane("walk", row.edge)
	var other := _find_lane("motor", -1, peer + 1)
	_pick_lane(motor)
	await _click_scrolled(_editor._phase_list.get_child(0))
	_check(_page.current_phase() == 0, "selecting the first phase tab changes the scope")
	var source := _page.get_draft().phases[_page.current_phase()].duplicate(true)
	var count := _page.get_draft().phases.size()
	_click(duplicate)
	_check(_page.current_phase() == count and _page.get_draft().phases.size() == count + 1,
		"duplicate appends and selects a phase")
	_check(_page.get_draft().phases[_page.current_phase()] == source, "duplicate copies timing and per-lane commands")
	_check(_saved_plan().phases.size() == count, "duplicate remains in the shared draft before save")
	if peer < 0 or walk < 0 or other < 0:
		_check(false, "fixture contains a sibling lane, crossing and separate road")
		return
	var untouched := Vector2i(_lane_mode(walk), _lane_mode(other))
	await _click_scrolled(group_stop)
	_check(_lane_mode(motor) == SignalPlan.Mode.STOP and _lane_mode(peer) == SignalPlan.Mode.STOP,
		"batch stop applies to both motor lanes on the selected road")
	await _click_scrolled(group_go)
	_check(_lane_mode(motor) == SignalPlan.Mode.GO and _lane_mode(peer) == SignalPlan.Mode.GO,
		"batch go applies to both motor lanes on the selected road")
	_check(Vector2i(_lane_mode(walk), _lane_mode(other)) == untouched,
		"batch controls leave the crossing and neighboring road unchanged")
	_check(_page.get_draft().phases[0] == source, "editing duplicate commands preserves the original phase")
	_pick_lane(peer)
	_check(_editor.canvas.selected == peer and _lane_mode(peer) == SignalPlan.Mode.GO, "normal map click only selects")
	_click(quick)
	_pick_lane(peer)
	_check(_lane_mode(peer) == SignalPlan.Mode.STOP and _lane_mode(motor) == SignalPlan.Mode.GO,
		"quick edit toggles only the lane clicked")
	_pick_lane(peer)
	_check(_lane_mode(peer) == SignalPlan.Mode.GO, "quick edit toggles the lane back")
	_click(_editor._guide_toggle)
	_check(_editor.canvas.guide_mode and not quick.button_pressed, "guide mode exits quick edit")
	await get_tree().process_frame
	await get_tree().process_frame
	_click(_editor._guide_toggle)
	_check(not _editor.canvas.guide_mode and _page.current_phase() == count and _editor.canvas.selected == peer and _page.is_dirty(),
		"switching tools preserves the draft, phase and selected lane")
	var phase := _page.get_draft().phases[count].duplicate(true)
	HudSignalBus.signal_monitor_changed.emit([{
		"node": _junction, "online": true, "phase_count": count, "index": 0,
		"state": SignalPlan.State.YELLOW, "remaining": 2.1, "states": {row.key: SignalPlan.State.YELLOW},
	}])
	_check(_page.get_draft().phases[count] == phase and _editor.canvas.selected == peer,
		"live lamp updates preserve the pending phase and selection")
	await _click_scrolled(copy)
	_check(_page.can_paste_timing(), "copying from the map enables the shared clipboard")
	await _edit_number(_editor._times[0], "47.3")
	_check(is_equal_approx(_timing(count).x, 47.3), "editing copied phase timing changes the current draft")
	await _click_scrolled(paste)
	_check(_timing(count).is_equal_approx(_timing(0)), "pasting restores only the copied times")
	_check(_page.get_draft().phases[count].modes == phase.modes, "pasting times preserves lane commands")
	_click(_editor._save)
	_click(_editor._back)
	await get_tree().process_frame
	_check(not _editor.visible and _saved_plan().phases.size() == count + 1, "saved duplicate persists on leaving the map")
	await _test_inspector(count, str(row.key), _timing(0))


func _test_inspector(phase: int, key: String, copied_timing: Vector3) -> void:
	if not _page._details_toggle.button_pressed:
		await _click_scrolled(_page._details_toggle)
	_check(_page.current_phase() == phase, "map and inspector share the selected phase")
	var line := _page._phase_row
	await _capture("signal")
	await _edit_number(line.green, "33.7")
	await _click_scrolled(line.paste)
	_check(_timing(phase).is_equal_approx(copied_timing), "inspector can paste timing copied from the map")
	var row: SignalLaneRow = _page._lane_rows.get(key)
	if row == null:
		_check(false, "the inspector renders a single-lane stop button")
		return
	await _click_scrolled(row.buttons[SignalPlan.Mode.STOP])
	_check(_page.get_draft().lane_mode(phase, key, 0) == SignalPlan.Mode.STOP,
		"the inspector command updates the same draft")
	await _click_scrolled(line.save)
	_check(_saved_plan().lane_mode(phase, key, 0) == SignalPlan.Mode.STOP and not _page.is_dirty(),
		"saving the inspector phase commits its individual lane edit")
	await _edit_number(line.green, "36.8")
	await _click_scrolled(_app.hud._inspector_card._footer_button)
	_check(is_equal_approx(_saved_plan().phases[phase].green, 36.8) and not _page.is_dirty(),
		"the fixed signal footer commits the plan")


func _test_signal_clock() -> void:
	var world: SimWorld = _app.sim_world
	var speed := world.speed_scale()
	world.set_speed_scale(0.0)
	var traffic := _app.builder._traffic
	if not await _wait_for(func() -> bool:
		return _app.builder.geometry_settled() and not traffic._approaches.is_empty()
	):
		_check(false, "fixture publishes the signal housings")
		world.set_speed_scale(speed)
		return
	var clock := world.signals
	var before := clock.clock_seconds()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(clock.clock_seconds() == before and is_equal_approx(traffic._clock, before), "pause freezes the LED clock")
	var timers := 0
	for approach in traffic._approaches.values():
		var spec: SignalSpec = approach.spec
		for i in spec.lane_slots.size():
			var head: SignalUnit = approach.lanes[i]
			var slot := spec.lane_slots[i]
			var state := world.signal_state_for(spec.node_id, spec.edge_id, slot)
			_check(state == head.state, "saved commands drive the physical lights")
			if state not in [SignalUnit.State.RED, SignalUnit.State.GREEN]:
				continue
			var deadline := world.signal_deadline_for(spec.node_id, spec.edge_id, slot)
			_check(is_equal_approx(head.deadline, deadline), "saved timing reaches the lane display")
			if deadline > before:
				timers += 1
	_check(timers > 0, "at least one live countdown")
	world.set_speed_scale(1.0)
	_check(await _wait_for(func() -> bool: return traffic._clock > before), "resuming advances the LED clock")
	world.set_speed_scale(speed)


func _test_narrow() -> void:
	_app.hud._apply_ui_scale_percent(200.0)
	get_window().size = Vector2i(800, 600)
	_app.hud.open_junction_editor()
	await get_tree().process_frame
	await get_tree().process_frame
	var card: Control = _editor.get_node("Card")
	_check(_editor.get_global_rect().encloses(card.get_global_rect()),
		"map card fits within the narrow window")
	_check(_editor.canvas.size.x > 200.0 and _editor.canvas.size.y > 120.0,
		"narrow window leaves space for the map")
	_pick_lane(_find_lane("motor"))
	if not _editor.get_node("%RoadBody").visible:
		await _click_scrolled(_editor.get_node("%RoadHeader"))
	await get_tree().process_frame
	_editor._sidebar.scroll_vertical = 0
	await get_tree().process_frame
	var scroll := InputEventMouseButton.new()
	scroll.position = _editor._sidebar.get_global_transform_with_canvas() * Vector2(15, 120)
	scroll.button_index = MOUSE_BUTTON_WHEEL_DOWN
	scroll.pressed = true
	get_viewport().push_input(scroll, true)
	scroll.pressed = false
	get_viewport().push_input(scroll, true)
	await get_tree().process_frame
	_check(_editor._sidebar.scroll_vertical > 0, "mouse wheel scrolls the sidebar on a narrow window")
	var bounds := _editor.get_global_rect()
	_check(_editor._back.is_visible_in_tree() and bounds.encloses(_editor._back.get_global_rect())
		and _editor._save.is_visible_in_tree() and bounds.encloses(_editor._save.get_global_rect()),
		"navigation and save stay reachable on a narrow window")
	var phase := _page.current_phase()
	var timing := _timing(phase)
	_page.set_timing(42.5, timing.y, timing.z)
	await _click_scrolled(_editor._back)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_editor.is_close_confirmation_open() and bounds.encloses(_editor._save.get_global_rect()),
		"inline exit controls fit on a narrow window")
	await _capture("exit")
	_click(_editor._save)
	_check(not _editor.visible and is_equal_approx(_saved_plan().phases[phase].green, 42.5),
		"save and return commits the pending signal plan")


func _find_lane(kind: String, edge := -1, start := 0) -> int:
	for i in range(start, _editor.canvas.rows.size()):
		var row := _editor.canvas.rows[i]
		if row.kind == kind and (edge < 0 or row.edge == edge):
			return i
	return -1


func _pick_lane(index: int) -> void:
	var canvas := _editor.canvas
	_click(canvas, canvas._badge(canvas.rows[index]))


func _lane_mode(index: int) -> int:
	var row: Dictionary = _editor.canvas.rows[index]
	return _page.get_draft().lane_mode(_page.current_phase(), row.key, row.arm)


func _timing(index: int) -> Vector3:
	var phase := _page.get_draft().phases[index]
	return Vector3(phase.green, phase.yellow, phase.all_red)


func _saved_plan() -> SignalPlan:
	return _app.sim_world.signals.plan_for(_junction)


func _click_scrolled(control: Control) -> void:
	await get_tree().process_frame
	var ancestor := control.get_parent()
	while ancestor != null:
		if ancestor is ScrollContainer:
			ancestor.ensure_control_visible(control)
		ancestor = ancestor.get_parent()
	await get_tree().process_frame
	await get_tree().process_frame
	_click(control)


func _edit_number(field: DragNumber, value: String) -> void:
	await _click_scrolled(field)
	_check(field.has_focus(), "%s receives numerical input" % field.get_path())
	field.text = value
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.pressed = true
	get_viewport().push_input(enter, true)
	enter.pressed = false
	get_viewport().push_input(enter, true)


func _click(control: Control, local := Vector2.INF) -> void:
	var point := control.size * 0.5 if local == Vector2.INF else local
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = control.get_global_transform_with_canvas() * point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		get_viewport().push_input(event, true)


func _wait_for(condition: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 6000
	while not condition.call():
		if Time.get_ticks_msec() >= deadline:
			return false
		await get_tree().process_frame
	return true


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		printerr("FAIL: ", message)


func _finish() -> void:
	print("signal controls: ALL PASS" if _failures == 0 else "signal controls: %d FAILURES" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)
