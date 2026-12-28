extends "res://scripts/game/app/main.gd"

var _failures := 0


func _try_load_default_slot() -> bool:
	return false


func _tick_autosave() -> void:
	pass


func _ready() -> void:
	await super._ready()
	sim_world.set_speed_scale(0.0)
	var street := graph.add_edge(graph.add_node(Vector3(-140, 0, 105)), graph.add_node(Vector3(140, 0, 105)))
	await _settle_walks()
	_set_tool(RoadHUD.Tool.BUILDING)
	hud.building_panel.set_options(Plan.Community.settings("chinese"))
	for p in [Vector2(-100, -90), Vector2(100, -90), Vector2(100, 90), Vector2(-100, 90)]:
		_buildings.click(p, camera_rig.get_camera(), Vector2.ZERO)
	_buildings.command("preview")
	_check(_buildings.mode == "preview" and sim_world.walking.routes.is_empty(), "预览不会生成居民")
	_buildings.command("confirm")
	var count: int = _buildings.data.buildings.size()
	print("virtual routes=", sim_world.walking.routes.size(), " buildings=", count)
	_set_tool(RoadHUD.Tool.SELECT)
	await _settle_walks()
	var routes := sim_world.walking.routes
	for link: Plan.AccessLink in _buildings.access.links:
		print("entry ", link.path, " users=", link.users.size())
	print("published routes=", routes.size(), " links=", _buildings.access.links.size(),
		" doors=", _buildings.access.connected.size())
	_check(count > 0 and routes.size() == count, "真实人行道网格发布后每栋仍可走到街道")
	_check(_buildings.access.links.size() == 1 and absf(_buildings.access.links[0].path[0].x) < 10.0,
		"连通的小区在中轴附近共用临街主入口")
	var published := _buildings._roads
	var filtered := _buildings.Roads.without_edges(published, [street])
	_check(not filtered.sidewalks.is_empty(), "过滤车行道后仍保留小区人行道")
	for span in filtered.sidewalks:
		_check(span.run_first >= 0 and span.run_last < filtered.sidewalks.size()
			and filtered.sidewalks[span.run_first].edge == span.edge
			and filtered.sidewalks[span.run_last].edge == span.edge, "保留人行道的连续区间索引已更新")
	var street_only := _buildings.Roads.without_edges(published, _buildings.data.blocks.values()[0].sidewalk_edges)
	_check(not published.sidewalk_panels.is_empty() and street_only.sidewalk_panels.is_empty()
		and street_only.obstacle_nodes.is_empty(), "重生成时清除旧路口占地，保留原始快照")
	for id in routes:
		var path := routes[id].source
		var door: Vector2 = _buildings.data.buildings[id].entrance
		_check(Vector2(path[0].x, path[0].z).distance_to(door) < 0.05, "路径起点是入户门")
		_check(path[-1].z > 90.0 and path[-1].z < 101.5, "终点在同侧人行道")
	_check(sim_world.pedestrians.count() == 0, "暂停期间不出行")
	for i in 2100:
		sim_world.step(SimWorld.SIM_STEP)
	print("after 105s ", sim_world.stats())
	_check(sim_world.walking.arrivals > 0 and sim_world.pedestrians.count() > 0, "有在途居民和抵达居民")
	if "--walk-stress" in OS.get_cmdline_user_args():
		for minute in 8:
			var before := sim_world.walking.arrivals
			for step in 1200:
				sim_world.walking.tick(sim_world.pedestrians, SimWorld.SIM_STEP)
			var completed := sim_world.walking.arrivals - before
			print("walk stress ", minute + 1, " min, completed=", completed)
			_check(completed >= 5 and sim_world.pedestrians.count() < sim_world.walking.LIMIT,
				"共用出口持续通行且未堆积到全局人数上限")
	await get_tree().process_frame
	if "--resident-shot" in OS.get_cmdline_user_args():
		var focus := Vector3(0, 2, 81)
		if not _buildings.access.links.is_empty():
			focus = _buildings.access.links[0].path[0] + Vector3(0, 2, 0)
		camera_rig.set_pose(focus, 27, deg_to_rad(16.0), deg_to_rad(-25.0))
		hud.visible = false
		for frame in 30:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("res://.godot/resident_sim.png")
		camera_rig.set_pose(Vector3(0, 12, 9), 276.0, deg_to_rad(18.0), deg_to_rad(-48.0))
		for frame in 20:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("res://.godot/resident_block.png")
		hud.visible = true
	_begin_edit()
	graph.remove_edge_cascade(street)
	_end_edit("remove")
	await _settle_walks()
	print("after deleting street ", sim_world.stats())
	_check(sim_world.vehicles.count() == 0 and sim_world.bus.size() == 0, "暂停删路也会清理车辆并消费本帧事件")
	_check(sim_world.walking.routes.is_empty() and sim_world.pedestrians.count() == 0, "删除唯一临街出口清理旧行程")
	_history_undo()
	await _settle_walks()
	_check(sim_world.walking.routes.size() == count, "撤销修复真实路线")
	print("resident sim: ", "ALL PASS" if not _failures else "FAIL %d" % _failures)
	get_tree().quit(int(_failures > 0))


func _settle_walks() -> void:
	for i in 600:
		await get_tree().process_frame
		if builder.geometry_settled():
			_buildings.refresh_roads()
			await get_tree().process_frame
			if builder.geometry_settled():
				_buildings.refresh_roads()
				return
	_check(false, "路网发布超时")


func _check(ok: bool, hint: String) -> void:
	if not ok:
		push_error(hint)
		_failures += 1
