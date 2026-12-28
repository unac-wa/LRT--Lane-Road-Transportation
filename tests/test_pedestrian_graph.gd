extends SceneTree

const Roads := preload("res://scripts/building/building_roads.gd")
const Walks := preload("res://scripts/building/building_sidewalks.gd")
const AccessLink := preload("res://scripts/building/access_link.gd")
const WalkQuery := preload("res://scripts/building/walk_query.gd")
var _failures := 0
var _published := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Log.set_enabled(false)
	_test_street()
	_test_block_graph()
	await _test_published_panel_and_end_cap()
	print("pedestrian graph: %s" % ("ALL PASS" if _failures == 0 else "FAIL(%d)" % _failures))
	quit(0 if _failures == 0 else 1)


func _test_street() -> void:
	var span := Roads.SidewalkSpan.new(Vector3(-15, 0.06, 7), Vector3(15, 0.36, 7),
		Vector3(15, 0.36, 5), Vector3(-15, 0.06, 5))
	span.edge = 1
	var roads := RoadSnapshot.new()
	roads.sidewalks.append(span)
	var door := Vector2(0, 0)
	var link := Roads.connection(door, roads, [], 1.5)
	_check(not link.is_empty(), "坡边应生成建筑接入")
	if link.is_empty():
		return
	link.kind = AccessLink.Kind.DOOR
	link.users = PackedInt32Array([1])
	var access := WalkQuery.new()
	access.doors[1] = door
	access.links.append(link)
	var graph := PedestrianGraph.compile_paths(access, roads)
	var path: PackedVector3Array = graph.paths.get(1, PackedVector3Array())
	_check(path.size() > 2, "临街路径应延伸至同侧人行道内")
	if path.size() > 2:
		_check(path[0] == Vector3.ZERO and path.has(link.path[-1]), "应保留门和真实接入末端")
		_check(path[-1].z > 5.0 and path[-1].z < 7.0, "延伸折线应留在人行道")
		_check(absf(path[-1].y - (0.21 + path[-1].x * 0.01)) < 0.001, "延伸折线应沿实际坡度变化")
	_check(PedestrianGraph.from_dict(graph.to_dict()).paths == graph.paths, "应可往返序列化折线")
	_check(PedestrianGraph.from_dict({"nodes": PackedInt32Array([2])}).paths.is_empty(),
		"应可读取旧图数据")
	var jump := Roads.SidewalkSpan.new(Vector3(17, 0.38, 7), Vector3(23, 0.44, 7),
		Vector3(23, 0.44, 5), Vector3(17, 0.38, 5))
	jump.edge = span.edge
	span.run_last = 1
	jump.run_last = 1
	roads.sidewalks.append(jump)
	var lip := Vector2(13.5, 0)
	var lip_link := Roads.connection(lip, roads, [], 1.5)
	if not lip_link.is_empty():
		lip_link.kind = AccessLink.Kind.DOOR
		lip_link.users = PackedInt32Array([1])
		var gap_query := WalkQuery.new()
		gap_query.doors[1] = lip
		gap_query.links.append(lip_link)
		var at_gap := PedestrianGraph.compile_paths(gap_query, roads)
		var gap_path: PackedVector3Array = at_gap.paths.get(1, PackedVector3Array())
		_check(not gap_path.is_empty() and gap_path[-1].x <= 15.0, "同路段错开的路面不能跨过空隙")
	else:
		_check(false, "断开测试应生成接入")
	var vanished := PedestrianGraph.compile_paths(access, RoadSnapshot.new())
	_check(vanished.paths.is_empty(), "已消失的临街面不可作为出口")


func _test_block_graph() -> void:
	var span := Roads.SidewalkSpan.new(Vector3(-30, 0.16, 7), Vector3(30, 0.16, 7),
		Vector3(30, 0.16, 5), Vector3(-30, 0.16, 5))
	span.edge = 10
	var roads := RoadSnapshot.new()
	roads.sidewalks.append(span)
	var first := Roads.connection(Vector2(0, -1), roads, [], 1.5)
	var second := Roads.connection(Vector2(15, -3), roads, [], 1.5)
	for entry: AccessLink in [first, second]:
		entry.kind = AccessLink.Kind.ENTRY
		entry.users = PackedInt32Array([1])
	if first.is_empty() or second.is_empty():
		_check(false, "区块应有两处可用的真实临街接入")
		return

	var access := WalkQuery.new()
	access.doors = {1: Vector2(1, -10), 2: Vector2(17, -10), 3: Vector2(23, -17), 4: Vector2(-3, -10)}
	access.door_blocks = {1: 5, 2: 5, 3: 5, 4: 5}
	access.widths[5] = 2.0
	access.walks[5] = [
		PackedVector2Array([Vector2(0, -1), Vector2(0, -10)]),
		PackedVector2Array([Vector2(0, -10), Vector2(15, -10), Vector2(17, -10)]),
		PackedVector2Array([Vector2(15, -10), Vector2(15, -3)]),
		PackedVector2Array([Vector2(22, -17), Vector2(24, -17)]),
	]
	access.footprints[4] = PackedVector2Array([Vector2(-3, -10), Vector2(-2, -11),
		Vector2(-1, -11), Vector2(-1, -9), Vector2(-3, -9)])
	access.links = [first, second]
	var paths := PedestrianGraph.compile_paths(access, roads).paths
	_check(paths.size() == 2 and paths.has(1) and paths.has(2),
		"仅已连通且门口短接无障碍的建筑应有路径")
	if paths.has(1) and paths.has(2):
		_check(paths[1].has(first.path[-1]) and paths[2].has(second.path[-1]),
			"两个门应从共用网络分别选最近的已发布出口")
		_check(paths[1].has(Vector3(0, MeshContext.ROAD_Y, -10)),
			"转向应经过共享的区块步道顶点")
	access.footprints.clear()
	_check(PedestrianGraph.compile_paths(access, roads).paths.has(4), "清除占地后应恢复门口短接")


func _test_published_panel_and_end_cap() -> void:
	var graph := RoadGraph.new()
	var builder := RoadMeshBuilder.new()
	root.add_child(graph)
	root.add_child(builder)
	var street_a := graph.add_node(Vector3(-25, 0, 16))
	var street_b := graph.add_node(Vector3(25, 0, 16))
	var street := RoadDefaults.new()
	street.sidewalk_left = 3.0
	street.sidewalk_right = 3.0
	var street_id := graph.add_edge(street_a, street_b, street)
	var written := Walks.write(graph, [
		PackedVector2Array([Vector2(0, 0), Vector2(0, -9)]),
		PackedVector2Array([Vector2(0, -9), Vector2(-11, -9)]),
		PackedVector2Array([Vector2(0, -9), Vector2(12, -9)]),
	], 2.0)
	builder.mesh_rebuilt.connect(func() -> void: _published = true)
	builder.setup(graph)
	for frame in 600:
		if _published:
			break
		await process_frame
	_check(_published, "道路应发布实际人行道几何")
	if not _published:
		return
	var roads := Roads.capture(builder)
	_check(not roads.sidewalk_panels.is_empty(), "独立人行道交叉口应发布可行走补片")
	var outside := Vector2(15, -9)
	var standalone := Roads.connection(outside, roads, [], 1.5)
	if standalone.is_empty():
		_check(false, "独立人行道开放端面应可接入")
	else:
		standalone.kind = AccessLink.Kind.DOOR
		standalone.users = PackedInt32Array([3])
		var standalone_query := WalkQuery.new()
		standalone_query.doors[3] = outside
		standalone_query.links.append(standalone)
		var paths := PedestrianGraph.compile_paths(standalone_query, roads).paths
		_check(paths.has(3) and paths[3][-1].x < 12.0
			and absf(paths[3][-1].y - MeshContext.ROAD_Y) < 0.001, "开放端面应沿真实独立人行道向内走")

	var excluded: Dictionary[int, bool] = {}
	for eid: int in written.edges:
		excluded[eid] = true
	var spatial := Roads.FrontageIndex.new(roads.sidewalks).with_excluded(excluded)
	var road_index := Roads.ObstacleIndex.new(roads.obstacles, roads.obstacle_bounds,
		roads.obstacle_edges).with_excluded(excluded)
	var entry := Roads.connection(Vector2(0, 0), roads, [], 1.5, spatial, road_index)
	if entry.is_empty():
		_check(false, "至普通道路应生成区块入口")
	else:
		entry.kind = AccessLink.Kind.ENTRY
		entry.users = PackedInt32Array([1])
		var access := WalkQuery.new()
		access.doors = {1: Vector2(-10, -9), 2: Vector2(11, -9), 3: outside}
		access.door_blocks = {1: 5, 2: 5}
		access.block_edges[5] = written.edges
		access.links.append(entry)
		if not standalone.is_empty():
			access.links.append(standalone)
		var paths := PedestrianGraph.compile_paths(access, roads).paths
		_check(paths.has(1) and paths.has(2), "分支应经过发布的交叉口顶面通往同一个出口")
		if paths.has(3):
			_check(paths[3].has(standalone.path[-1]) and paths[3].has(entry.path[-1]),
				"模板入口应经过独立人行道端面及区块出口")
		else:
			_check(false, "接入区块人行道的模板入口应取得出区路径")
		roads.sidewalk_panels = {}
		var disconnected := PedestrianGraph.compile_paths(access, roads).paths
		_check(disconnected.is_empty(), "缺失交叉口面板时应保留实际路面断点")
	var old_span: Roads.SidewalkSpan
	for span: Roads.SidewalkSpan in roads.sidewalks:
		if written.edges.has(span.edge) and span.source_span == null:
			old_span = span
			break
	if old_span != null:
		var old_index := old_span.run_first
		_published = false
		graph.remove_edge(street_id)
		for frame in 600:
			if _published:
				break
			await process_frame
		var published := Roads.capture(builder)
		var published_first: Roads.SidewalkSpan = published.sidewalks[0]
		_check(_published and published_first.edge == old_span.edge and published_first.run_first < old_index
			and old_span.run_first == old_index, "重发路缘索引应保留旧快照的数据")
	builder.queue_free()
	graph.queue_free()
	await process_frame


func _check(ok: bool, label: String) -> void:
	if ok:
		return
	_failures += 1
	push_error(label)
