extends SceneTree

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=route_planner_test|deps=route_planner.gd,lane_graph.gd,lane_group.gd|callers=none|risk=1
#@ai:tags=test,sim,route,planner,dijkstra,congestion,turn.cost,cache,heap
# @AI:FN run: godot --headless --path . --script res://tests/test_route_planner.gd
# @AI:INVARIANT prints route planner: ALL PASS and exits 0, or lists every failure and exits 1
# @AI:WHY a fake graph: RoadGraph logs through the Log autoload, which does not exist under --script
# @AI:INVARIANT forward lanes run b->a, so an a->b lane is the reverse slot 2 of a default group

const START_SLOT := 2
const EDGE_LENGTH := 100.0

var _failures := 0
var _graph: FakeGraph = null


# @AI:INVARIANT tangent_start points away from a into the edge, tangent_end away from b
class FakeEdge extends RefCounted:
	var a := 0
	var b := 0
	var length := 100.0
	var lane_group := LaneGroup.new()
	var tangent_start := Vector3(0, 0, 1)
	var tangent_end := Vector3(0, 0, -1)
	var crosswalk_length_a := 3.5
	var crosswalk_length_b := 3.5
	var marking_form := 0

	func get_marking_form(slot: int) -> int:
		return marking_form

	func get_tangent(node_id: int) -> Vector3:
		return tangent_start if node_id == a else tangent_end


class FakeGraph extends RefCounted:
	var edges: Dictionary[int, FakeEdge] = {}
	var designs: Dictionary[int, JunctionDesign] = {}

	func get_junction_design(node_id: int) -> JunctionDesign:
		return designs.get(node_id)


func _initialize() -> void:
	_test_plan_edges()
	_test_arrow_targets()
	_test_junction_approach()
	_test_approach_turn_lock()
	_test_missed_junction_exit(true)
	_test_missed_junction_exit(false)
	_test_cache()
	_test_unreachable()
	_test_congestion()
	_test_clear()
	_test_straight_preferred()
	print("route planner: %s" % ("ALL PASS" if _failures == 0 else "FAIL(%d)" % _failures))
	quit(0 if _failures == 0 else 1)


# @AI:FN <=_initialize ; the line a->b->c->d plus a 90 degree branch at b and one isolated edge
func _make_line_graph() -> FakeGraph:
	var graph := FakeGraph.new()
	_add_edge(graph, 1, 1, 2, EDGE_LENGTH, Vector3(0, 0, 1), Vector3(0, 0, -1))
	_add_edge(graph, 2, 2, 3, EDGE_LENGTH, Vector3(0, 0, 1), Vector3(0, 0, -1))
	_add_edge(graph, 3, 3, 4, EDGE_LENGTH, Vector3(0, 0, 1), Vector3(0, 0, -1))
	_add_edge(graph, 4, 2, 5, EDGE_LENGTH, Vector3(1, 0, 0), Vector3(-1, 0, 0))
	_add_edge(graph, 9, 7, 8, EDGE_LENGTH, Vector3(0, 0, 1), Vector3(0, 0, -1))
	return graph


# @AI:FN <=_initialize ; two paths of equal metres: one straight, one through a 90 degree corner
func _make_diamond_graph() -> FakeGraph:
	var graph := FakeGraph.new()
	_add_edge(graph, 1, 1, 2, EDGE_LENGTH, Vector3(0, 0, 1), Vector3(0, 0, -1))
	_add_edge(graph, 2, 2, 3, EDGE_LENGTH, Vector3(0, 0, 1), Vector3(0, 0, -1))
	_add_edge(graph, 3, 3, 4, EDGE_LENGTH, Vector3(0, 0, 1), Vector3(0, 0, -1))
	_add_edge(graph, 4, 2, 5, 40.0, Vector3(1, 0, 0), Vector3(-1, 0, 0))
	_add_edge(graph, 5, 5, 3, 60.0, Vector3(0, 0, 1), Vector3(0, 0, -1))
	return graph


# @AI:FN <=_make_line_graph, _make_diamond_graph ; one fake edge row
func _add_edge(graph: FakeGraph, edge_id: int, a: int, b: int, length: float, start_dir: Vector3, end_dir: Vector3) -> void:
	var edge := FakeEdge.new()
	edge.a = a
	edge.b = b
	edge.length = length
	edge.lane_group = LaneGroup.make_default()
	edge.tangent_start = start_dir
	edge.tangent_end = end_dir
	graph.edges[edge_id] = edge


# @AI:FN <=tests ; compile a fake graph, _curve_for reads the same provider
func _compile(graph: FakeGraph) -> LaneGraph:
	_graph = graph
	return LaneGraph.build(graph, Callable(self, "_curve_for"))


# @AI:FN <=_initialize ; the start edge is element 0 of the route, the target edge is the last one
func _test_plan_edges() -> void:
	var lanes := _compile(_make_line_graph())
	var planner := RoutePlanner.new()
	var from_lane := LaneGraph.encode(1, START_SLOT)
	_assert(lanes.exit_node[from_lane] == 2, "plan: the a to b lane leaves at node 2")
	var route_id := planner.plan(lanes, from_lane, 3)
	_assert(route_id != RoutePlanner.NO_ROUTE, "plan: edge 3 is reachable")
	var route := planner.edges(route_id)
	_assert(route == PackedInt32Array([1, 2, 3]), "plan: route is [1, 2, 3], got %s" % str(route))
	_assert(route[0] == 1, "plan: the start edge is included first")
	_assert(route[route.size() - 1] == 3, "plan: the target edge is included last")
	_assert(planner.plan(lanes, -1, 3) == RoutePlanner.NO_ROUTE, "plan: a bad lane id yields no route")
	_assert(planner.edges(RoutePlanner.NO_ROUTE).is_empty(), "plan: NO_ROUTE has no edges")


# @AI:FN <=_initialize ; a repeated request must hit the cache, not search again
func _test_cache() -> void:
	var lanes := _compile(_make_line_graph())
	var planner := RoutePlanner.new()
	var from_lane := LaneGraph.encode(1, START_SLOT)
	var first := planner.plan(lanes, from_lane, 3)
	var second := planner.plan(lanes, from_lane, 3)
	_assert(first >= 0, "cache: the first plan solves")
	_assert(first == second, "cache: the repeat returns the same route id, got %d and %d" % [first, second])
	_assert(planner.edges(first) == planner.edges(second), "cache: both ids carry the same edges")


# @AI:FN <=_initialize ; an edge of a disconnected component has no route
func _test_unreachable() -> void:
	var lanes := _compile(_make_line_graph())
	var planner := RoutePlanner.new()
	var from_lane := LaneGraph.encode(1, START_SLOT)
	_assert(planner.plan(lanes, from_lane, 9) == RoutePlanner.NO_ROUTE, "reach: the isolated edge yields NO_ROUTE")
	_assert(planner.plan(lanes, from_lane, 4) >= 0, "reach: the 90 degree branch is still reachable")


# @AI:FN <=_initialize ; observe raises the congestion EMA, decay lowers it and drops dead keys
func _test_congestion() -> void:
	var planner := RoutePlanner.new()
	_assert(is_zero_approx(planner.congestion(2)), "congestion: an unseen edge is free flowing")
	planner.observe(2, 5.0)
	var raised := planner.congestion(2)
	_assert(is_equal_approx(raised, RoutePlanner.CONGESTION_GAIN), "congestion: the sample is clamped to 1, got %.3f" % raised)
	planner.decay(60.0)
	var lowered := planner.congestion(2)
	_assert(lowered < raised, "congestion: decay lowers the value, %.4f -> %.4f" % [raised, lowered])
	planner.decay(600.0)
	_assert(is_zero_approx(planner.congestion(2)), "congestion: a long decay drops the entry, got %.6f" % planner.congestion(2))


# @AI:FN <=_initialize ; clear invalidates every route id but keeps the congestion table
func _test_clear() -> void:
	var lanes := _compile(_make_line_graph())
	var planner := RoutePlanner.new()
	var from_lane := LaneGraph.encode(1, START_SLOT)
	var route_id := planner.plan(lanes, from_lane, 3)
	_assert(planner.is_valid(route_id), "clear: a solved route is valid")
	_assert(not planner.is_valid(RoutePlanner.NO_ROUTE), "clear: NO_ROUTE is never valid")
	planner.observe(1, 0.5)
	planner.clear()
	_assert(not planner.is_valid(route_id), "clear: the old id stops being valid")
	_assert(planner.edges(route_id).is_empty(), "clear: the old id yields no edges")
	_assert(planner.congestion(1) > 0.0, "clear: the congestion table survives")
	_assert(planner.is_valid(planner.plan(lanes, from_lane, 3)), "clear: a new plan reinstates a route")
	_assert(not planner.is_valid(route_id), "clear: a new route does not reuse a live vehicle's invalidated ID")


# @AI:FN <=_initialize ; equal metres, so only the turn penalty can pick the straight path
func _test_straight_preferred() -> void:
	var lanes := _compile(_make_diamond_graph())
	var planner := RoutePlanner.new()
	var from_lane := LaneGraph.encode(1, START_SLOT)
	var branch := lanes.next_states(LaneGraph.state_for(1, 2))
	_assert(branch.size() == 2, "straight: node 2 offers a straight link and a 90 degree link, got %d" % branch.size())
	var route := planner.edges(planner.plan(lanes, from_lane, 3))
	_assert(route == PackedInt32Array([1, 2, 3]), "straight: the cheaper straight path wins, got %s" % str(route))


# @AI:FN <=_graph ; straight test curve, the real builder is not needed here
func _curve_for(edge_id: int) -> CurveSample:
	var edge: FakeEdge = _graph.edges[edge_id]
	var curve := CurveSample.new()
	curve.a = edge.a
	curve.b = edge.b
	curve.total = edge.length
	curve.points = PackedVector3Array([Vector3.ZERO, edge.tangent_start * edge.length])
	curve.cum = PackedFloat32Array([0.0, edge.length])
	curve.start_dir = edge.tangent_start
	curve.end_dir = -edge.tangent_end
	return curve


# @AI:FN <=tests ; assertion sink
func _assert(condition: bool, message: String) -> void:
	if condition:
		return
	_failures += 1
	printerr("FAIL route planner: %s" % message)


func _test_arrow_targets() -> void:
	var graph := _make_line_graph()
	var group: LaneGroup = graph.edges[1].lane_group
	group.lanes[2].arrow = Lane.Arrow.LEFT
	group.lanes[3].arrow = Lane.Arrow.LEFT_STRAIGHT
	var lanes := _compile(graph)
	var inner := LaneGraph.encode(1, 2)
	var outer := LaneGraph.encode(1, 3)
	var planner := RoutePlanner.new()
	_assert(lanes.targets_of(inner).size() == 1 and lanes.edge_id_of[lanes.next_of(inner)] == 4, "left arrow selects the side road")
	_assert(lanes.targets_of(outer).size() == 2, "combined arrow retains both exits")
	_assert(planner.plan(lanes, inner, 3) == RoutePlanner.NO_ROUTE, "left-only lane cannot plan straight")
	_assert(planner.plan(lanes, outer, 3) != RoutePlanner.NO_ROUTE, "adjacent lane can still plan straight")
	var sim := SimWorld.new()
	sim.lanes = lanes
	sim.routes = planner
	for edge in [2, 4]:
		var id := sim.vehicles.alloc()
		sim.vehicles.lane[id] = outer
		sim.vehicles.route[id] = planner.plan(lanes, outer, edge)
		sim.vehicles.route_pos[id] = 0
		sim.vehicles.s[id] = lanes.lane_length(outer)
		sim._select_exits()
		sim._advance_lanes()
		_assert(lanes.edge_id_of[sim.vehicles.lane[id]] == edge and sim.vehicles.route_pos[id] == 1, "vehicle takes the requested branch and advances its route")
	sim.free()


func _make_three_lane_approach(detour: bool, shared_left: bool = false) -> LaneGraph:
	var graph := _make_line_graph()
	graph.edges[1].length = 200.0
	var group := graph.edges[1].lane_group
	group.lanes[2].arrow = Lane.Arrow.STRAIGHT
	group.lanes[3].arrow = Lane.Arrow.LEFT_STRAIGHT
	var left := group.lanes[3].copy()
	left.arrow = Lane.Arrow.LEFT
	group.insert_lane(4, left)
	var design := JunctionDesign.new()
	design.guide_overrides.append(Vector4i(1, 3, 2, 2))
	if shared_left:
		design.guide_overrides.append(Vector4i(1, 4, 2, 3))
		design.guide_overrides.append(Vector4i(1, 4, 4, 3))
	graph.designs[2] = design
	if detour:
		_add_edge(graph, 6, 3, 5, EDGE_LENGTH, Vector3.RIGHT, Vector3.RIGHT)
		graph.edges[2].lane_group.lanes[2].arrow = Lane.Arrow.LEFT_STRAIGHT
		graph.edges[2].lane_group.lanes[3].arrow = Lane.Arrow.LEFT_STRAIGHT
	return _compile(graph)


func _test_junction_approach() -> void:
	var sim := SimWorld.new()
	sim.lanes = _make_three_lane_approach(false)
	var lanes := sim.lanes
	var right := LaneGraph.encode(1, 2)
	var middle := LaneGraph.encode(1, 3)
	var left := LaneGraph.encode(1, 4)
	sim._sinks = PackedInt32Array([4])
	var id := sim.vehicles.alloc()
	var station := lanes.change_limit(right) - 85.0
	sim.vehicles.lane[id] = right
	sim.vehicles.s[id] = station
	sim.vehicles.speed[id] = 15.0
	sim.vehicles.desired_speed[id] = 15.0
	var requested := sim._ensure_route(id, right)
	_assert(sim.routes.edges(requested) == PackedInt32Array([1, 4]), "first hop considers the reachable left-turn lane")
	_assert(lanes.manual_next_of(middle) and not lanes.approach_serves(middle, 4), "the middle lane's manual guide overrides its left arrow")
	var late_slots := ChangeSystem.approach_slots(lanes, right, lanes.change_limit(right), 15.0)
	_assert(sim.routes.plan(lanes, right, 4, late_slots) == RoutePlanner.NO_ROUTE, "the route cache distinguishes an approach inside the solid zone")
	lanes.cross_left[middle] = 0
	var blocked_slots := ChangeSystem.approach_slots(lanes, right, station, 15.0)
	_assert(sim.routes.plan(lanes, right, 4, blocked_slots) == RoutePlanner.NO_ROUTE, "a solid boundary blocks reachability to the turn lane")
	ChangeSystem.tick(sim.vehicles, lanes, sim.routes, ChangeSystem.DECISION_INTERVAL)
	_assert(sim.vehicles.lane[id] == right, "a solid boundary prevents starting an impossible two-step change")
	lanes.cross_left[middle] = 1

	ChangeSystem.tick(sim.vehicles, lanes, sim.routes, ChangeSystem.DECISION_INTERVAL)
	_assert(sim.vehicles.lane[id] == middle, "two hops start outside the single-hop lookahead and enter the middle lane")
	for step in 5:
		sim.vehicles.s[id] = station + (step + 1) * 15.0 * ChangeSystem.DECISION_INTERVAL
		ChangeSystem.tick(sim.vehicles, lanes, sim.routes, ChangeSystem.DECISION_INTERVAL)
		if step < 4:
			_assert(sim.vehicles.lane[id] == middle, "the next hop waits for cooldown")
	_assert(sim.vehicles.lane[id] == left, "the second hop reaches the left-turn lane before the solid zone")
	sim.vehicles.s[id] = lanes.lane_length(left)
	sim._select_exits()
	sim._advance_lanes()
	_assert(lanes.edge_id_of[sim.vehicles.lane[id]] == 4 and sim.vehicles.route_pos[id] == 1, "the car follows the planned left turn")
	sim.free()


func _test_approach_turn_lock() -> void:
	var lanes := _make_three_lane_approach(false, true)
	var left := LaneGraph.encode(1, 4)
	var middle := LaneGraph.encode(1, 3)
	var store := VehicleStore.new()
	var planner := RoutePlanner.new()
	var id := store.alloc()
	var lead := store.alloc()
	store.lane[id] = left
	store.lane[lead] = left
	store.controlled[lead] = true
	store.s[id] = lanes.change_limit(left) - 30.0
	store.s[lead] = store.s[id] + 8.0
	store.speed[id] = 10.0
	store.desired_speed[id] = 15.0
	_assert(lanes.approach_serves(left, 4) and not lanes.approach_serves(middle, 4), "only the left lane allows the planned turn")
	ChangeSystem.tick(store, lanes, planner, ChangeSystem.DECISION_INTERVAL)
	_assert(store.lane[id] == middle, "the empty middle lane is attractive without a planned turn")
	FollowSystem.move_to_lane(store, id, left, lead)
	store.change_cool[id] = 0.0
	store.stay_bias[id] = 0.0
	store.manoeuvre[id] = 0.0
	store.route[id] = planner.plan(lanes, left, 4)
	store.route_pos[id] = 0
	ChangeSystem.tick(store, lanes, planner, ChangeSystem.DECISION_INTERVAL)
	_assert(store.lane[id] == left, "the vehicle stays in a lane that permits its planned turn")


func _test_missed_junction_exit(detour: bool) -> void:
	var sim := SimWorld.new()
	sim.lanes = _make_three_lane_approach(detour)
	var lanes := sim.lanes
	var right := LaneGraph.encode(1, 2)
	var middle := LaneGraph.encode(1, 3)
	sim._sinks = PackedInt32Array([4])
	var id := sim.vehicles.alloc()
	var station := lanes.change_limit(right) - 85.0
	sim.vehicles.lane[id] = right
	sim.vehicles.s[id] = station
	sim.vehicles.speed[id] = 15.0
	sim.vehicles.desired_speed[id] = 15.0
	var route := sim._ensure_route(id, right)
	_assert(sim.routes.edges(route) == PackedInt32Array([1, 4]), "the intended turn is planned before encountering the queue")
	var queued := sim.vehicles.alloc()
	sim.vehicles.lane[queued] = middle
	sim.vehicles.s[queued] = station
	sim.vehicles.controlled[queued] = true
	ChangeSystem.tick(sim.vehicles, lanes, sim.routes, ChangeSystem.DECISION_INTERVAL)
	_assert(sim.vehicles.lane[id] == right, "a queue blocks the first safe lane change")
	sim._select_exits()
	var straight := lanes.next_of(right)
	var exit_blocker := sim.vehicles.alloc()
	FollowSystem.move_to_lane(sim.vehicles, exit_blocker, straight, -1)
	sim.vehicles.s[id] = lanes.lane_length(right)
	sim._advance_lanes()
	_assert(sim.vehicles.lane[id] == right and sim.vehicles.route[id] == route and sim.vehicles.route_pos[id] == 0, "a blocked legal exit preserves the old route until transfer")
	FollowSystem.move_to_lane(sim.vehicles, exit_blocker, -1, -1)
	sim.vehicles.release(exit_blocker)
	sim._advance_lanes()
	_assert(sim.vehicles.lane[id] == straight and sim.vehicles.destination_edge[id] == 4, "the missed turn takes a legal exit and preserves its destination")
	if detour:
		_assert(sim.routes.edges(sim.vehicles.route[id]) == PackedInt32Array([2, 6, 4]) and sim.vehicles.route_pos[id] == 0, "it recalculates from the actual exit back to the same destination")
	else:
		_assert(sim.vehicles.route[id] == RoutePlanner.NO_ROUTE, "the vehicle continues legally when the destination is unreachable")
		lanes.next_lane[straight] = -1
		lanes.junction_targets[straight] = PackedInt32Array()
		sim.vehicles.s[id] = lanes.lane_length(straight)
		sim._advance_lanes()
		_assert(sim.vehicles.lane[id] == -1 and sim.vehicles.destination_edge[id] == -1, "a vehicle at the end of its legal path retires and clears its destination")
	sim.free()
