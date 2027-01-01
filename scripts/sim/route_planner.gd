class_name RoutePlanner
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=sim.route_planner|deps=lane_graph.gd|callers=sim_world.gd,change_system.gd|risk=3
#@ai:tags=sim,route,planner,dijkstra,edge.route,congestion,turn.cost,heap,cache
# @AI:IMPL edge level Dijkstra over LaneGraph.next_states, one cached route per directed start and destination
# @AI:IMPL packed binary min heap preserves the 64-bit state id and cost precision
# @AI:INVARIANT a route is the edge sequence from the start edge to the target edge, both included
# @AI:INVARIANT congestion only biases the cost, the cache key ignores it, so a pair keeps one route
# @AI:WHY the turn term needs turn_dot: two paths of equal length are ranked by how straight they go
# @AI:CONSTRAINT no Node, no mesh, no Log dependency (must run under --script)

# @AI:VAR sentinel for every failure: bad lane, unreachable target, expansion overflow
const NO_ROUTE := -1

# @AI:VAR cache guard: past this many routes the whole route table is dropped
const MAX_ROUTES := 2048

# @AI:VAR single search guard: a pop budget, so a broken graph cannot stall the frame
const MAX_EXPANSIONS := 4096

# @AI:VAR seconds of one full reversal: a straight link adds 0, a U turn adds TURN_TIME
const TURN_TIME := 4.0

# @AI:VAR congestion multiplier: a jammed edge costs at most (1 + this) times its free flow time
const CONGESTION_WEIGHT := 1.5

# @AI:VAR per second decay exponent of the congestion table
const CONGESTION_DECAY := 0.05

# @AI:VAR EMA gain applied by observe: 0 keeps the old value, 1 jumps to the sample
const CONGESTION_GAIN := 0.2

# @AI:VAR congestion below this is dropped from the table, so idle edges cost no memory
const MIN_CONGESTION := 0.001

# @AI:VAR route table: route id -> edge sequence, ids never get reused after clear
var _routes: Array[PackedInt32Array] = []
var _first_route_id := 0

# @AI:VAR cache: (from edge, exit node, to edge, reachable start slots) -> route id
var _keys: Dictionary[Vector4i, int] = {}

# @AI:VAR congestion: edge id -> 0..1 density, missing means free flow
var _congestion: Dictionary[int, float] = {}

var _heap := preload("res://scripts/sim/util/state_min_heap.gd").new()


# @AI:FN <=sim_world, change_system ; edge route of a lane toward a target edge, NO_ROUTE when unsolved
# @AI:INVARIANT the start state is the from lane's own directed edge, so element 0 is the start edge
func plan(lanes: LaneGraph, from_lane: int, to_edge: int, start_slots: int = 0) -> int:
	if lanes == null or from_lane < 0 or to_edge < 0:
		return NO_ROUTE
	if not lanes.is_valid(from_lane):
		return NO_ROUTE
	var from_edge: int = lanes.edge_id_of[from_lane]
	# 双向主线上，只有驶向分流口的那一端可以进入匝道。
	if start_slots == 0 and lanes.junction_targets.has(from_lane):
		start_slots = 1 << lanes.slot_of[from_lane]
	var key := Vector4i(from_edge, lanes.exit_node[from_lane], to_edge, start_slots)
	var cached: int = _keys.get(key, NO_ROUTE)
	if is_valid(cached):
		return cached
	var start := LaneGraph.state_for(from_edge, lanes.exit_node[from_lane])
	var route := _search(lanes, start, to_edge, start_slots)
	if route.is_empty():
		return NO_ROUTE
	return _store(key, route)


# @AI:FN <=sim_world, change_system ; copy of a cached edge sequence, empty for a bad id
func edges(route_id: int) -> PackedInt32Array:
	if not is_valid(route_id):
		return PackedInt32Array()
	return _routes[route_id - _first_route_id]


# @AI:FN <=edges, clear ; true while the id still points into the route table
func is_valid(route_id: int) -> bool:
	return route_id >= _first_route_id and route_id < _first_route_id + _routes.size()


# @AI:FN <=sim_world rebuild ; drop the route cache, the congestion table survives
func clear() -> void:
	_first_route_id += _routes.size()
	_routes.clear()
	_keys.clear()


# @AI:FN <=sim_world sampling ; fold one density sample into the edge congestion
# @AI:INVARIANT density is clamped to 0..1, so a bad caller cannot invert the cost
func observe(edge_id: int, density: float) -> void:
	var sample := clampf(density, 0.0, 1.0)
	var prev: float = _congestion.get(edge_id, 0.0)
	_congestion[edge_id] = lerpf(prev, sample, CONGESTION_GAIN)


# @AI:FN <=sim_world tick ; decay every edge, a value near zero leaves the table
func decay(dt: float) -> void:
	if dt <= 0.0 or _congestion.is_empty():
		return
	var factor := exp(-CONGESTION_DECAY * dt)
	var stale: Array[int] = []
	for edge_id in _congestion:
		var value: float = _congestion[edge_id] * factor
		if value < MIN_CONGESTION:
			stale.append(edge_id)
		else:
			_congestion[edge_id] = value
	for edge_id in stale:
		_congestion.erase(edge_id)


# @AI:FN <=_enter_cost, sim_world ; current congestion bias of an edge, 0 when free flowing
func congestion(edge_id: int) -> float:
	var value: float = _congestion.get(edge_id, 0.0)
	return value


# @AI:BLOCK tags=dijkstra,search,backtrack ; one bounded search, the heap is reused between calls
# @AI:FN <=plan ; cheapest edge sequence from a start state to any state on to_edge
# @AI:WHY the start state never counts as arrival: a target on the start edge needs a real loop
func _search(lanes: LaneGraph, start: int, to_edge: int, start_slots: int) -> PackedInt32Array:
	var empty := PackedInt32Array()
	var parents: Dictionary[int, int] = {}
	var best: Dictionary[int, float] = {}
	_heap.clear()
	best[start] = 0.0
	_heap.push(start, 0.0)
	var expansions := 0
	while not _heap.is_empty():
		var state := _heap.pop()
		var cost := _heap.popped_cost
		var known: float = best.get(state, INF)
		if cost > known:
			continue
		expansions += 1
		if expansions > MAX_EXPANSIONS:
			return empty
		var edge_id := LaneGraph.state_edge(state)
		if state != start and edge_id == to_edge:
			return _backtrack(parents, state)
		for next_state in lanes.route_states(state, start_slots if state == start else 0):
			var next_edge := LaneGraph.state_edge(next_state)
			var next_cost := cost + _enter_cost(lanes, edge_id, next_edge)
			var seen: float = best.get(next_state, INF)
			if next_cost >= seen:
				continue
			best[next_state] = next_cost
			parents[next_state] = state
			_heap.push(next_state, next_cost)
	return empty


# @AI:FN <=_search ; free flow time of one edge plus the congestion bias and the turn penalty
# @AI:INVARIANT prev_edge = -1 for the start edge: turn_dot answers 1.0 there, so the turn costs 0
func _enter_cost(lanes: LaneGraph, prev_edge: int, edge_id: int) -> float:
	var metres := lanes.edge_length(edge_id)
	var speed := lanes.edge_speed_of(edge_id)
	var free_flow := metres / speed
	var biased := free_flow * (1.0 + CONGESTION_WEIGHT * congestion(edge_id))
	var turn := TURN_TIME * (1.0 - lanes.turn_dot(prev_edge, edge_id)) * 0.5
	return biased + turn


# @AI:FN <=_search ; walk the parent chain back to the start state, oldest edge first
func _backtrack(parents: Dictionary[int, int], goal: int) -> PackedInt32Array:
	var route := PackedInt32Array()
	var cursor := goal
	while true:
		route.append(LaneGraph.state_edge(cursor))
		if not parents.has(cursor):
			break
		cursor = parents[cursor]
	route.reverse()
	return route


# @AI:FN <=plan ; append a solved route, clearing the table first when it is full
func _store(key: Vector4i, route: PackedInt32Array) -> int:
	if _routes.size() >= MAX_ROUTES:
		clear()
	_routes.append(route)
	var route_id := _first_route_id + _routes.size() - 1
	_keys[key] = route_id
	return route_id
