extends SceneTree


class Network:
	var edges: Dictionary[int, RoadEdge] = {}
	func degree(_node: int) -> int:
		return 1
	func incident_edges(_node: int) -> PackedInt32Array:
		return PackedInt32Array([1])


func _curve(_eid: int) -> CurveSample:
	var curve := CurveSample.new()
	curve.a = 1
	curve.b = 2
	curve.total = 200.0
	curve.points = [Vector3.ZERO, Vector3(200, 0, 0)]
	curve.cum = [0.0, 200.0]
	curve.start_dir = Vector3.RIGHT
	curve.end_dir = Vector3.LEFT
	return curve


var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func _initialize() -> void:
	var graph := Network.new()
	var edge := RoadEdge.new(1, 2)
	edge.width = 21.0
	edge.lane_group = LaneGroup.make_default()
	graph.edges[1] = edge
	var uid := edge.lane_group.lanes[0].uid
	var row := LaneGraph.encode(1, 0)
	var world := SimWorld.new()
	world.max_vehicles = 0
	world.setup(graph, _curve)
	var store := world.vehicles
	var manager := world.station_traffic
	var model := RoadEdge.Stations
	check(model.edit(edge, {"kind":"add", "lane_id":uid, "start":40.0, "end":160.0, "side":-1}, false, false, 0, 200) == "", "add")
	world.step(0.05)
	var id := store.alloc()
	store.lane[id] = row
	store.s[id] = 39.9
	store.speed[id] = 8.0
	store.desired_speed[id] = 10.0
	var occupied := false
	for i in 300:
		world.step(0.05)
		if store.lane_index.detached.has(id):
			occupied = true
			if store.s[id] > 80.0 and store.s[id] < 90.0:
				var station := 200.0 - store.s[id]
				check(manager.lateral(world.lanes, id, row, station) < world.lanes.center_at(row, station) - 2.0, "lateral")
	check(occupied and manager.trips.is_empty() and not store.lane_index.detached.has(id), "enter and merge")
	store.release(id)
	edge.lane_edits.clear()
	check(model.edit(edge, {"kind":"width", "lane_id":uid, "start":20.0, "end":80.0, "width":5.0}, false, false, 0, 200) == "", "width")
	world.rebuild()
	check(absf(world.lanes.center_at(row + 1, 50) - world.lanes.center_at(row + 1, 100)) > 0.1, "width changes trajectory")
	edge.lane_edits.clear()
	var view := SimView.new()
	view.setup(world)
	for bay in [true, false]:
		edge.bus_stops.clear()
		check(model.edit(edge, {"start":70.0,"end":150.0,"taper_in":15.0,"taper_out":25.0,"side":-1,"forward":true,"bay":bay,"dwell":2.0}, true, false, 0, 200) == "", "stop")
		world.rebuild()
		check(world.try_bus_stop(1, 1) == "公交已发车", "depart")
		check(world.try_bus_stop(1, 1) != "公交已发车", "occupied")
		var bus: int = manager.trips.keys()[0]
		var still := 0
		var block := -1
		for i in 520:
			world.step(0.05)
			if i % 20 == 0:
				view.sync(0.05)
			if store.lane[bus] < 0:
				break
			if is_equal_approx(store.s[bus], 85.0) and store.speed[bus] == 0.0:
				still += 1
				if still == 1:
					block = store.alloc()
					store.s[block] = 86.0
					store.lane[block] = row
					store.speed[block] = 0.0
					store.desired_speed[block] = 0.0
				if still == 55:
					store.release(block)
		check(still >= 55 and store.lane[bus] < 0, "yield and release")
		view.sync(0.05)
	view.free()
	world.free()
	print("station traffic: ", "PASS" if failures == 0 else "FAIL")
	quit(int(failures > 0))
