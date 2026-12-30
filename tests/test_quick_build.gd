extends "res://tests/test_viaduct.gd"


func _ready() -> void:
	app = MAIN.instantiate()
	app.spawn_demo_network = false
	app.autosave_idle_msec = 3600000
	app.log_enabled = false
	add_child(app)
	await get_tree().process_frame
	await get_tree().process_frame
	app._on_clear_requested()
	app._set_tool(RoadHUD.Tool.BUILD)
	graph = app.graph
	# 等启动时的旧场景和清空任务发布完毕，避免复用相同 id 的缓存。
	while not app.builder.geometry_settled():
		await get_tree().process_frame
	_line(Vector3(-250, 7, 0), Vector3(250, 7, 0))
	_line(Vector3(-250, 0, 32), Vector3(250, 0, 32), true)
	await app.builder.mesh_rebuilt
	_test_heights()
	await _test_shortcuts()
	print("quick build: ALL PASS" if failed == 0 else "quick build: %d FAILURES" % failed)
	get_tree().quit(0 if failed == 0 else 1)


func _button(key: String) -> BaseButton:
	return app.hud.find_child(key, true, false) as BaseButton


func _press(key: String) -> void:
	var button := _button(key)
	_check(button != null and button.is_visible_in_tree() and not button.disabled, "可见且可操作 " + key)
	if button != null:
		button.pressed.emit()


func _test_heights() -> void:
	_heights(3, 8)
	_press("HeightSwap")
	_check(app._build_height_a == 8 and app._build_height_b == 3, "起终点标高交换")
	_press("HeightFlat")
	_check(app._build_height_b == 8, "一键等高")
	_press("HeightZero")
	_check(app._build_height_a == 0 and app._build_height_b == 0, "两端回到地面")


func _aim(point: Vector3) -> Vector3:
	var camera := app.camera_rig.get_camera()
	camera.global_position = point + Vector3(0, 75, 44)
	camera.look_at(point)
	var hit := app._build_hit_at(camera.unproject_position(point))
	_check(hit.is_hit(), "屏幕射线有落点")
	return hit.point


func _test_shortcuts() -> void:
	_button("RampOptions").button_pressed = true
	_press("RampEntry")
	_check(app._build_preset != null and app._build_preset.id == "builtin.ramp", "普通双向道路一键切到高速匝道")
	_check(app._snap_ramp_height and app._ramp_drafts[1].speed_lane and not app._ramp_drafts[0].speed_lane, "入口方案选中加速车道")
	_button("RampRemember").button_pressed = true
	var start := _aim(Vector3(-160, 0, 27))
	_check(start.distance_to(Vector3(-160, 0, 25)) < 0.05, "从车道内部吸附到地面路侧")
	_place(start)
	app._on_build_mode_changed(BuildMode.Kind.ARC)
	_check(app._has_build_draft() and not app._can_snap_ramp(), "切到曲线保留起点，控制点不取路面高度")
	app._on_build_mode_changed(BuildMode.Kind.STRAIGHT)
	var end := _aim(Vector3(-80, 7, 5))
	_check(end.distance_to(Vector3(-80, 7, 7)) < 0.05, "自动取得高架路侧及标高")
	_press("RampReverse")
	_check(_caption(end).contains("方向不符") and app._has_build_draft(), "反向不丢失草稿")
	_press("RampReverse")
	var hint := _caption(end)
	_check(hint.contains("加速车道") and hint.contains("已锁定") and not hint.contains("禁止建造"), "两端预览 " + hint)
	_place(end)
	_check(graph.junctions.size() == 2 and not app._has_build_draft(), "两次落点建立入口")
	if graph.junctions.size() != 2:
		return
	await app.builder.mesh_rebuilt
	_check(app._ramp_drafts[1].speed_lane and app._ramp_drafts[0].required, "记住两端配置")
	_press("RampExit")
	_check(app._ramp_drafts[0].speed_lane and not app._ramp_drafts[1].speed_lane, "下匝道使用减速车道")
	_button("RampRemember").button_pressed = false
	_place(_aim(Vector3(80, 7, 5)))
	_check(is_equal_approx(app._draft_start_height(), 7.0), "起点沿用高架实际标高")
	_place(_aim(Vector3(160, 0, 27)))
	_check(graph.junctions.size() == 4 and not app._has_build_draft(), "两次落点建立出口")
	if graph.junctions.size() != 4:
		return
	await app.builder.mesh_rebuilt
	_check(not app._ramp_drafts[0].required and not app._ramp_drafts[1].required, "关闭记忆后下一笔不锁定")
	var branch := -1
	for eid in graph.edges:
		var group := graph.ramp_at_branch(graph.edges[eid].b)
		if group != null and group.ramp_speed_lane:
			branch = eid
			break
	_check(branch >= 0, "入口分支存在")
	if branch < 0:
		return
	app._set_tool(RoadHUD.Tool.SELECT)
	app._selected_edge = branch
	app._update_info()
	_press("CopyButton")
	_check(app._tool == RoadHUD.Tool.BUILD and app._ramp_drafts[1].speed_lane and app._ramp_drafts[0].required, "照此建造复用匝道接法")
	_press("RampDirect")
	_check(not app._ramp_drafts[1].speed_lane and app._ramp_drafts[1].required, "两端直连")
	_heights(1, 2)
	_check(not app._snap_ramp_height and not _button("RampSnapHeight").button_pressed, "手输标高优先")
	_press("RampReset")
	_check(not app._remember_ramp and not app._ramp_drafts[0].required, "重置")
	_press("RampEntry")
	_button("RampRemember").button_pressed = true
	app._on_road_preset_selected("builtin.two")
	_check(not app._ramp_drafts[0].required and not app._snap_ramp_height, "匝道设置不影响普通道路")
