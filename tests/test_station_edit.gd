extends Node

const MAIN := preload("res://scenes/main.tscn")
var failed := 0
var picked := Vector2.ZERO


func _check(ok: bool, label: String) -> void:
	if not ok:
		failed += 1
		printerr("FAIL: ", label)


func _ready() -> void:
	_check_sections()
	var app: RoadBuilderInput = MAIN.instantiate()
	app.spawn_demo_network = false
	app.log_enabled = false
	app.autosave_idle_msec = 3600000
	add_child(app)
	await get_tree().process_frame
	await get_tree().process_frame
	app._on_clear_requested()
	app._set_tool(RoadHUD.Tool.SELECT)
	var graph := app.graph
	var b := graph.add_node(Vector3(150, 0, 0))
	var eid := graph.add_edge(graph.add_node(Vector3.ZERO), b)
	await get_tree().process_frame
	while not app.builder.geometry_settled():
		await get_tree().process_frame
	app._selected_edge = eid
	app._selected_lane = 3
	app._update_info()
	var camera := app.camera_rig.get_camera()
	HudSurfaceBus.station_range_picked.connect(func(_id: int, a: float, z: float): picked = Vector2(a, z))
	HudSurfaceBus.station_action.emit(&"pick_range", {"edge_id": eid})
	app._station_drag(camera.unproject_position(Vector3(10, 0, 0)), false)
	app._station_drag(camera.unproject_position(Vector3(25, 0, 0)), true)
	_check(picked.distance_to(Vector2(10, 25)) < 0.2, "沿三维道路拾取实际米数")
	var edge := graph.edges[eid]
	var uid := edge.lane_group.lanes[3].uid
	app._on_lane_add_requested()
	_check(edge.lane_group.lanes.size() == 5 and edge.width == 14.0, "整段增道保留固定路幅")
	app._history_undo()
	edge = graph.edges[eid]
	app._selected_edge = eid
	app._selected_lane = 3
	app._update_info()
	HudSurfaceBus.station_action.emit(&"lane_edit_upsert", {"edge_id": eid, "lane_id": uid,
			"kind": "add", "start": 30.0, "end": 120.0, "taper_in": 10.0, "taper_out": 20.0})
	HudSurfaceBus.station_action.emit(&"bus_stop_upsert", {"edge_id": eid, "side": 1, "forward": false,
			"start": 30.0, "end": 100.0, "bay": true})
	_check(edge.lane_edits.size() == 1 and edge.bus_stops.size() == 1, "主场景接受两类保存事件")
	if not edge.lane_edits.is_empty() and not edge.bus_stops.is_empty():
		var data: Dictionary = bytes_to_var(var_to_bytes(RoadState.capture(graph).to_dict()))
		var loaded := RoadState.from_dict(data).edges[eid]
		_check(loaded.lanes_at(60).lanes.size() == 5 and loaded.bus_stops.size() == 1, "存档恢复沿程数据")
		var history := UndoHistory.new()
		history.begin(graph)
		graph.move_node(b, Vector3(45, 0, 0))
		history.commit(graph, "shorten")
		var row := edge.lane_edits[0]
		_check(is_equal_approx(row.end, 45) and is_equal_approx(row.taper_in, 5) and is_equal_approx(row.taper_out, 10), "截短时按比例压缩渐变")
		_check(history.undo(graph) and graph.edges[eid].lane_edits[0].end == 120, "撤销同时恢复原区间")
		history.begin(graph)
		graph.move_node(b, Vector3(30, 0, 0))
		history.commit(graph, "remove")
		_check(graph.edges[eid].lane_edits.is_empty(), "截到起点时删除区间")
		history.undo(graph)
		history.begin(graph)
		graph.move_node(b, Vector3(180, 0, 0))
		history.commit(graph, "stretch")
		_check(graph.edges[eid].lane_edits[0].end == 120, "加长保留绝对里程")
		await get_tree().process_frame
		while not app.builder.geometry_settled():
			await get_tree().process_frame
		var count := graph.nodes.size()
		var blocked := app._topology.split_edge(eid, Vector3(60, 0, 0))
		_check(blocked.is_empty() and app._topology.blocked_stop and graph.nodes.size() == count, "站内切分无副作用")
		var result := app._topology.split_edge(eid, Vector3(15, 0, 0))
		_check(not result.is_empty(), "允许站外切分")
		if not result.is_empty():
			var stops := graph.edges[result.upper].bus_stops
			_check(graph.edges[result.lower].bus_stops.is_empty() and stops.size() == 1 and absf(stops[0].start - 15) < 0.1 and absf(stops[0].end - 85) < 0.1, "迁移整站并换算里程")
	# The split publishes two new meshes asynchronously. Keep the scene alive until upload.
	app._clear_selection()
	await get_tree().process_frame
	while not app.builder.geometry_settled():
		await get_tree().process_frame
	app.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	print("Station edit: ALL PASS" if failed == 0 else "Station edit: %d FAILURES" % failed)
	get_tree().quit(0 if failed == 0 else 1)


func _check_sections() -> void:
	var edge := RoadEdge.new()
	edge.lane_group = LaneGroup.make_default()
	var group := edge.lane_group
	group.offset = 1.0
	edge.width = group.total_width() + 4.0
	var uid := group.lanes[3].uid
	group.speed_limits[3] = 60
	var edit := {"kind": "add", "lane_id": uid, "width": 3.0, "start": 10, "end": 90}
	_check(RoadEdge.Stations.edit(edge, edit, false, false, 0, 100).is_empty(), "新增车道")
	var section := edge.lanes_at(50)
	_check(is_equal_approx(section.offset, 0.25) and section.lanes.size() == 5, "按 1:3 权重腾宽")
	group.insert_lane(0, Lane.new())
	_check(group.index_of_uid(uid) == 4 and group.speed_limits[4] == 60 and edge.lanes_at(50).lanes.size() == 6, "插入后保留身份与限速")
	edit.kind = "width"
	edit.width = 6.0
	RoadEdge.Stations.edit(edge, edit, false, false, 0, 100)
	edit.merge({"start": 40, "end": 60, "width": 8.0}, true)
	RoadEdge.Stations.edit(edge, edit, false, false, 0, 100)
	for s in [20, 50, 70]:
		_check(edge.lanes_at(s).lanes[4].width == (8.0 if s == 50 else 6.0), "超宽可提交，后写覆盖重叠部分")
	var bike := Lane.new(3.0, Lane.Kind.BIKE)
	group.insert_lane(0, bike)
	group.offset = 0.0
	RoadEdge.Stations.make_room(group, group.total_width(), 1.0, [])
	_check(bike.width == 3.0, "独立非机动车道未勾选时不参与腾宽")
	RoadEdge.Stations.make_room(group, group.total_width(), 1.0, [bike.uid])
	_check(bike.width == 2.0, "允许腾宽的独立车道按需收窄")
