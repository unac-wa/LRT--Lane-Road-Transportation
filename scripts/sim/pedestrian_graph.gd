class_name PedestrianGraph
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=sim.pedestrian_graph|deps=building_roads.gd,road_snapshot.gd,walk_query.gd,access_link.gd,road_graph.gd|callers=building_access.gd,test_pedestrian_graph.gd|risk=2
#@ai:tags=sim,pedestrian,graph,sidewalk,compile,path
# @AI:CONSTRAINT compiled routes are pure world-space data, no Node references

const Roads := preload("res://scripts/building/building_roads.gd")
const AccessLink = preload("res://scripts/building/access_link.gd")
const RoadSnapshot = preload("res://scripts/building/road_snapshot.gd")
const WalkQuery = preload("res://scripts/building/walk_query.gd")
const EPS := 0.002
const SEAM_HEIGHT := 0.015
const STREET_DISTANCE := 3.0
const MIN_STREET_DISTANCE := 0.35
const MIN_STREET_WIDTH := 0.4

var _nodes := PackedInt32Array()
var _links := PackedInt32Array()
var paths: Dictionary[int, PackedVector3Array] = {}


class WalkSegment:
	var a: int
	var b: int
	var edge: int
	var span: Roads.SidewalkSpan
	var cuts: Array[int] = []

	func _init(first: int, last: int, owner: int, surface: Roads.SidewalkSpan) -> void:
		a = first
		b = last
		edge = owner
		span = surface


class Attachment:
	var node: int
	var path: PackedVector3Array

	func _init(vertex: int, connector: PackedVector3Array) -> void:
		node = vertex
		path = connector


# A door whose own walk edge belongs to the visited block: the endpoint starts
# the local network instead of following the street outward.
class LocalDoor:
	var block: int = -1
	var path: PackedVector3Array = PackedVector3Array()


class WalkNetwork:
	const CELL := 8.0

	var points := PackedVector3Array()
	var neighbors: Array[Array] = []
	var segments: Array[WalkSegment] = []
	var indices: Dictionary[Vector3i, int] = {}
	var cells: Dictionary[Vector2i, Array] = {}
	var seeds: Dictionary[int, PackedVector3Array] = {}
	var half_width := 0.0
	var costs := PackedFloat64Array()
	var next := PackedInt32Array()
	var heap_nodes := PackedInt32Array()
	var heap_costs := PackedFloat64Array()

	func vertex(point: Vector3) -> int:
		var key := Vector3i((point / EPS).round())
		var existing: int = indices.get(key, -1)
		if existing >= 0:
			return existing
		var id := points.size()
		points.append(point)
		neighbors.append([])
		indices[key] = id
		return id

	func add_segment(a: Vector3, b: Vector3, eid: int, span: Roads.SidewalkSpan) -> void:
		var first := vertex(a)
		var last := vertex(b)
		if first == last:
			return
		var id := segments.size()
		segments.append(WalkSegment.new(first, last, eid, span))
		var lo := Vector2i((PedestrianGraph._xz(a).min(PedestrianGraph._xz(b)) / CELL).floor())
		var hi := Vector2i((PedestrianGraph._xz(a).max(PedestrianGraph._xz(b)) / CELL).floor())
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				var cell := Vector2i(x, y)
				if not cells.has(cell):
					cells[cell] = []
				cells[cell].append(id)

	func nearby(point: Vector2, radius: float) -> Dictionary[int, bool]:
		var extent := Vector2.ONE * radius
		var lo := Vector2i(((point - extent) / CELL).floor())
		var hi := Vector2i(((point + extent) / CELL).floor())
		var found: Dictionary[int, bool] = {}
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				for id: int in cells.get(Vector2i(x, y), []):
					found[id] = true
		return found

	func join_vertices(a: int, b: int) -> void:
		if a == b:
			return
		neighbors[a].append(b)
		neighbors[b].append(a)

	func connect_segments() -> void:
		for segment: WalkSegment in segments:
			var start := points[segment.a]
			var cuts := segment.cuts
			cuts.sort_custom(func(a: int, b: int) -> bool:
				return start.distance_squared_to(points[a]) < start.distance_squared_to(points[b])
			)
			var previous := segment.a
			for id: int in cuts:
				join_vertices(previous, id)
				previous = id
			join_vertices(previous, segment.b)

	func add_seed(id: int, tail: PackedVector3Array) -> void:
		if not seeds.has(id) or PedestrianGraph._length(tail) < PedestrianGraph._length(seeds[id]):
			seeds[id] = tail

	# Propagate from all viable exits once. Door approaches are one-way terminals.
	func solve() -> void:
		costs.resize(points.size())
		costs.fill(INF)
		next.resize(points.size())
		next.fill(-1)
		for id: int in seeds:
			var cost := PedestrianGraph._length(seeds[id])
			costs[id] = cost
			_push(id, cost)
		while not heap_nodes.is_empty():
			var cost := heap_costs[0]
			var id := _pop()
			if cost > costs[id]:
				continue
			for neighbor: int in neighbors[id]:
				var proposed := cost + points[id].distance_to(points[neighbor])
				if proposed < costs[neighbor]:
					costs[neighbor] = proposed
					next[neighbor] = id
					_push(neighbor, proposed)

	func route(attachments: Array[Attachment]) -> PackedVector3Array:
		var best: Attachment
		var distance := INF
		for attachment: Attachment in attachments:
			var cost := costs[attachment.node] + PedestrianGraph._length(attachment.path)
			if cost < distance:
				best = attachment
				distance = cost
		if best == null:
			return PackedVector3Array()
		var path := best.path.duplicate()
		var id := best.node
		while next[id] >= 0:
			PedestrianGraph._append_point(path, points[id])
			id = next[id]
		for point: Vector3 in seeds[id]:
			PedestrianGraph._append_point(path, point)
		return path

	func _push(id: int, cost: float) -> void:
		var index := heap_nodes.size()
		heap_nodes.append(id)
		heap_costs.append(cost)
		while index > 0:
			var parent := (index - 1) >> 1
			if heap_costs[parent] <= cost:
				break
			heap_nodes[index] = heap_nodes[parent]
			heap_costs[index] = heap_costs[parent]
			index = parent
		heap_nodes[index] = id
		heap_costs[index] = cost

	func _pop() -> int:
		var id := heap_nodes[0]
		var last := heap_nodes.size() - 1
		var last_node := heap_nodes[last]
		var last_cost := heap_costs[last]
		heap_nodes.resize(last)
		heap_costs.resize(last)
		if last == 0:
			return id
		var index := 0
		while index * 2 + 1 < last:
			var child := index * 2 + 1
			if child + 1 < last and heap_costs[child + 1] < heap_costs[child]:
				child += 1
			if last_cost <= heap_costs[child]:
				break
			heap_nodes[index] = heap_nodes[child]
			heap_costs[index] = heap_costs[child]
			index = child
		heap_nodes[index] = last_node
		heap_costs[index] = last_cost
		return id


# A bare road graph has no published walking surfaces or doors. Keep the
# topology-only entry point for callers without a frontage snapshot.
static func build(_graph: RoadGraph) -> PedestrianGraph:
	return PedestrianGraph.new()


# Access links carry the published curb endpoint. Walk meshes supply their heights
# and the only connections across trimmed sidewalk junctions.
# @AI:FN <=building_access.walking_paths ; query snapshot to compiled door paths
static func compile_paths(query: WalkQuery, roads: RoadSnapshot) -> PedestrianGraph:
	var graph := PedestrianGraph.new()
	var doors := query.doors
	var links: Array[AccessLink] = query.links
	if doors.is_empty() or links.is_empty():
		return graph

	var sidewalks: Array[Roads.SidewalkSpan] = roads.sidewalks
	var frontage := Roads.FrontageIndex.new(sidewalks)
	var footprints: Array[PackedVector2Array] = []
	footprints.assign(query.footprints.values())
	var buildings := Roads.ObstacleIndex.new(footprints)
	var road_obstacles := Roads.ObstacleIndex.new(roads.obstacles, roads.obstacle_bounds, roads.obstacle_edges)

	var block_edges := query.block_edges
	var door_blocks := query.door_blocks
	var walks := query.walks
	var widths := query.widths
	var all_owned: Dictionary[int, int] = {}
	var spans_by_block: Dictionary[int, Array] = {}
	for block: int in block_edges:
		for eid: int in block_edges[block]:
			all_owned[eid] = block
	for span: Roads.SidewalkSpan in sidewalks:
		if span.source_span != null or not all_owned.has(span.edge):
			continue
		var block: int = all_owned[span.edge]
		if not spans_by_block.has(block):
			spans_by_block[block] = []
		spans_by_block[block].append(span)

	var entries: Dictionary[int, Array] = {}
	var local_doors: Dictionary[int, LocalDoor] = {}
	for link: AccessLink in links:
		var raw: PackedVector3Array = link.path
		var users: PackedInt32Array = link.users
		if raw.size() < 2 or users.is_empty() or not _clear_link(raw, buildings, road_obstacles):
			continue
		var matches := _frontages(raw, frontage)
		var outward := _street_path(raw, frontage, matches, all_owned, buildings)
		if link.kind == AccessLink.Kind.DOOR:
			for id: int in users:
				if doors.has(id) and _xz(raw[0]).distance_to(doors[id]) <= EPS:
					if not outward.is_empty():
						graph.paths[id] = outward
					else:
						for index: int in matches:
							var span: Roads.SidewalkSpan = sidewalks[index]
							if all_owned.has(span.edge):
								var local := LocalDoor.new()
								local.block = all_owned[span.edge]
								local.path = raw
								local_doors[id] = local
								break
			continue
		var block: int = door_blocks.get(users[0], -1)
		if block >= 0 and not outward.is_empty():
			if not entries.has(block):
				entries[block] = []
			entries[block].append(outward)

	var doors_by_block: Dictionary[int, Array] = {}
	for id: int in doors:
		var block: int = door_blocks.get(id, -1)
		if local_doors.has(id):
			block = local_doors[id].block
		if entries.has(block) and not graph.paths.has(id):
			if not doors_by_block.has(block):
				doors_by_block[block] = []
			doors_by_block[block].append(id)
	var panels_by_block := _block_panels(roads, all_owned)
	for block: int in doors_by_block:
		var owned: PackedInt32Array = block_edges.get(block, PackedInt32Array())
		var width: float = widths.get(block, 2.0)
		var network := _walk_network(spans_by_block.get(block, []),
			walks.get(block, []) if owned.is_empty() else [], panels_by_block.get(block, []),
			buildings, road_obstacles)
		_compile_block(graph, network, doors, local_doors, doors_by_block[block], entries[block], width,
			buildings, road_obstacles)
	return graph


static func _compile_block(graph: PedestrianGraph, network: WalkNetwork, doors: Dictionary[int, Vector2],
		local_doors: Dictionary[int, LocalDoor], ids: Array, exits: Array, width: float, buildings: Roads.ObstacleIndex,
		roads: Roads.ObstacleIndex) -> void:
	for exit: PackedVector3Array in exits:
		for attachment: Attachment in _attachments(network, _xz(exit[0]), width, buildings, roads, true):
			var tail := attachment.path.duplicate()
			tail.reverse()
			for i in range(1, exit.size()):
				_append_point(tail, exit[i])
			network.add_seed(attachment.node, tail)
	if network.seeds.is_empty():
		return
	var attachments: Dictionary[int, Array] = {}
	for id: int in ids:
		var choices: Array[Attachment] = []
		if local_doors.has(id):
			var link: PackedVector3Array = local_doors[id].path
			choices = _attachments(network, _xz(link[-1]), width, buildings, roads, true)
			for attachment: Attachment in choices:
				var path := link.duplicate()
				for i in range(1, attachment.path.size()):
					_append_point(path, attachment.path[i])
				attachment.path = path
		else:
			choices = _attachments(network, doors[id], width, buildings, roads, false)
		if not choices.is_empty():
			attachments[id] = choices
	network.connect_segments()
	network.solve()
	for id: int in attachments:
		var path := network.route(attachments[id])
		if path.size() >= 2:
			graph.paths[id] = path


static func _walk_network(spans: Array, walks: Array, panels: Array,
		buildings: Roads.ObstacleIndex, roads: Roads.ObstacleIndex) -> WalkNetwork:
	var network := WalkNetwork.new()
	for span: Roads.SidewalkSpan in spans:
		network.half_width = maxf(network.half_width, 0.5 * maxf(
			absf(span.start_width), absf(span.end_width)))
		var a := span.inner_a_xz.lerp(span.outer_a_xz, 0.5)
		var b := span.inner_b_xz.lerp(span.outer_b_xz, 0.5)
		var walk := _surface_path(a, b, span)
		for i in range(1, walk.size()):
			if _clear(_xz(walk[i - 1]), _xz(walk[i]), buildings):
				network.add_segment(walk[i - 1], walk[i], span.edge, span)
	for line: PackedVector2Array in walks:
		for i in range(1, line.size()):
			if _clear(line[i - 1], line[i], buildings) and _clear(line[i - 1], line[i], roads):
				network.add_segment(_xyz(line[i - 1], MeshContext.ROAD_Y),
					_xyz(line[i], MeshContext.ROAD_Y), -1, null)
	for panel: Dictionary in panels:
		var triangles: PackedVector3Array = panel["triangles"]
		var edges: Dictionary = panel["edges"]
		_connect_panel(network, triangles, edges, buildings)
	return network


static func _block_panels(roads: RoadSnapshot, owners: Dictionary[int, int]) -> Dictionary[int, Array]:
	var result: Dictionary[int, Array] = {}
	var faces := roads.sidewalk_panels
	var adjacent := roads.sidewalk_node_edges
	for nid: int in faces:
		var by_block: Dictionary[int, Dictionary] = {}
		for eid: int in adjacent.get(nid, PackedInt32Array()):
			if not owners.has(eid):
				continue
			var block: int = owners[eid]
			if not by_block.has(block):
				by_block[block] = {}
			var edges: Dictionary = by_block[block]
			edges[eid] = true
		for block: int in by_block:
			var edges: Dictionary = by_block[block]
			if edges.size() < 2:
				continue
			if not result.has(block):
				result[block] = []
			result[block].append({"triangles": faces[nid], "edges": edges})
	return result


# Use triangle edge midpoints as portals across the published sidewalk panel.
static func _connect_panel(network: WalkNetwork, vertices: PackedVector3Array, edges: Dictionary,
		buildings: Roads.ObstacleIndex) -> void:
	for i in range(0, vertices.size() - 2, 3):
		var a := vertices[i]
		var b := vertices[i + 1]
		var c := vertices[i + 2]
		var center := (a + b + c) / 3.0
		var center_id := network.vertex(center)
		for portal: Vector3 in [a.lerp(b, 0.5), b.lerp(c, 0.5), c.lerp(a, 0.5)]:
			if _clear(_xz(center), _xz(portal), buildings):
				network.join_vertices(center_id, network.vertex(portal))
		var radius := maxf(_xz(center).distance_to(_xz(a)), maxf(
			_xz(center).distance_to(_xz(b)), _xz(center).distance_to(_xz(c)))) + EPS
		for index: int in network.nearby(_xz(center), radius):
			var segment := network.segments[index]
			if not edges.has(segment.edge):
				continue
			for id: int in [segment.a, segment.b]:
				var point := network.points[id]
				var y := _triangle_height(_xz(point), a, b, c)
				if absf(point.y - y) <= SEAM_HEIGHT and _clear(_xz(point), _xz(center), buildings):
					var seam := network.vertex(_xyz(_xz(point), y))
					network.join_vertices(id, seam)
					network.join_vertices(seam, center_id)


static func _attachments(network: WalkNetwork, point: Vector2, width: float,
		buildings: Roads.ObstacleIndex, roads: Roads.ObstacleIndex, entry: bool) -> Array[Attachment]:
	var result: Array[Attachment] = []
	var reach := maxf(width * 0.5, network.half_width) + (0.0 if entry else Roads.DOOR_REACH) + EPS
	for index: int in network.nearby(point, reach):
		var segment := network.segments[index]
		var a := network.points[segment.a]
		var b := network.points[segment.b]
		var t := Geometry2DUtil.closest_param_on_segment(point, _xz(a), _xz(b))
		var base := a.lerp(b, t)
		if point.distance_to(_xz(base)) > reach or not _clear(point, _xz(base), buildings):
			continue
		var connector := _approach(point, base, segment.span, width, roads, entry)
		if connector.is_empty():
			continue
		var node := network.vertex(base)
		if node != segment.a and node != segment.b:
			segment.cuts.append(node)
		result.append(Attachment.new(node, connector))
	return result


static func _approach(point: Vector2, base: Vector3, span: Roads.SidewalkSpan, width: float,
		roads: Roads.ObstacleIndex, entry: bool) -> PackedVector3Array:
	if span == null:
		if not entry and not _clear(point, _xz(base), roads):
			return PackedVector3Array()
		return PackedVector3Array([_xyz(point, MeshContext.ROAD_Y if entry else 0.0), base])
	var start := point
	if not is_finite(_surface_height(start, span)):
		if entry:
			return PackedVector3Array()
		start = _walk_boundary(point, _xz(base), span)
		if not start.is_finite():
			return PackedVector3Array()
	var path := _surface_path(start, _xz(base), span)
	if path.is_empty():
		return path
	if not entry:
		var reach := point.distance_to(start)
		if reach > Roads.DOOR_REACH + EPS or not Roads._height_is_reachable(path[0].y, reach) \
				or not _clear(point, start, roads):
			return PackedVector3Array()
		path.insert(0, _xyz(point, 0.0))
	return path


# Find the last entry into the surface along the approach, so the suffix stays
# on the actual quad even if a deformed curb folds inward.
static func _walk_boundary(from: Vector2, to: Vector2, span: Roads.SidewalkSpan) -> Vector2:
	var boundary := PackedVector2Array([span.inner_a_xz, span.inner_b_xz, span.outer_b_xz, span.outer_a_xz])
	var picked := Vector2.INF
	var station := -1.0
	for i in boundary.size():
		var hit := Geometry2DUtil.segment_intersection(from, to, boundary[i], boundary[(i + 1) % 4])
		if hit.kind == Geometry2DUtil.SegmentHit.Kind.POINT and hit.lambda > station:
			picked = hit.point
			station = hit.lambda
	return picked


static func _frontages(raw: PackedVector3Array, index: Roads.FrontageIndex) -> PackedInt32Array:
	var matches := PackedInt32Array()
	var endpoint := raw[-1]
	for i: int in index.nearby_within(_xz(endpoint), EPS):
		var span: Roads.SidewalkSpan = index.spans[i]
		var t := Geometry2DUtil.closest_param_on_segment(_xz(endpoint), span.outer_a_xz, span.outer_b_xz)
		if endpoint.distance_to(span.outer_a.lerp(span.outer_b, t)) > EPS:
			continue
		var inward := span.inner_a_xz.lerp(span.inner_b_xz, t) - _xz(endpoint)
		if inward.dot(_xz(endpoint - raw[-2])) > 0.0:
			matches.append(i)
	return matches


static func _street_path(raw: PackedVector3Array, frontage: Roads.FrontageIndex,
		matches: PackedInt32Array, owned: Dictionary[int, int], buildings: Roads.ObstacleIndex) -> PackedVector3Array:
	var endpoint := raw[-1]
	var best := PackedVector3Array()
	var best_distance := 0.0
	for index in matches:
		var span: Roads.SidewalkSpan = frontage.spans[index]
		if owned.has(span.edge):
			continue
		var t := Geometry2DUtil.closest_param_on_segment(_xz(endpoint), span.outer_a_xz, span.outer_b_xz)
		var base := span.source_span if span.source_span != null else span
		var cursor := index
		if span.is_cap:
			var at_start := span.outer_a.distance_to(base.inner_a) <= EPS
			cursor = base.run_first if at_start else base.run_last
			if frontage.spans[cursor] != base:
				continue
			t = 0.0 if at_start else 1.0
		var center := _center_at(base, t)
		var lead := _surface_path(_xz(endpoint), center, base)
		if lead.is_empty() or not _clear(_xz(endpoint), center, buildings):
			continue
		for direction: int in [1, -1]:
			var tail := lead.duplicate()
			var moved := _extend_street(frontage.spans, cursor, t, direction, tail, buildings)
			if moved < MIN_STREET_DISTANCE or moved + EPS < best_distance:
				continue
			if moved > best_distance + EPS or best.is_empty() or _length(tail) < _length(best):
				best = tail
				best_distance = moved
	if best.is_empty():
		return best
	var path := raw.duplicate()
	for i in range(1, best.size()):
		_append_point(path, best[i])
	return path


static func _extend_street(spans: Array, index: int, station: float, direction: int,
		tail: PackedVector3Array, buildings: Roads.ObstacleIndex) -> float:
	var moved := 0.0
	while index >= 0 and index < spans.size() and moved < STREET_DISTANCE - EPS:
		var span: Roads.SidewalkSpan = spans[index]
		var start_width := absf(lerpf(span.start_width, span.end_width, station))
		if start_width < MIN_STREET_WIDTH:
			break
		var end := 1.0 if direction > 0 else 0.0
		var end_width := absf(span.end_width if direction > 0 else span.start_width)
		if end_width < MIN_STREET_WIDTH:
			end = lerpf(station, end, (start_width - MIN_STREET_WIDTH) / (start_width - end_width))
		var advance := minf(absf(end - station), (STREET_DISTANCE - moved) / span.length)
		var finish := station + direction * advance
		var a := _center_at(span, station)
		var b := _center_at(span, finish)
		var base := span.source_span if span.source_span != null else span
		var part := _surface_path(a, b, base)
		if part.is_empty() or not _clear(a, b, buildings):
			break
		for point: Vector3 in part:
			_append_point(tail, point)
		moved += span.length * advance
		var next_index := index + direction
		if next_index < span.run_first or next_index > span.run_last or next_index >= spans.size():
			break
		var neighbor: Roads.SidewalkSpan = spans[next_index]
		if not _shared_section(span, neighbor, direction):
			break
		if absf(finish - (1.0 if direction > 0 else 0.0)) * span.length > EPS:
			break
		index = next_index
		station = 0.0 if direction > 0 else 1.0
	return moved


static func _shared_section(a: Roads.SidewalkSpan, b: Roads.SidewalkSpan, direction: int) -> bool:
	if direction < 0:
		return _shared_section(b, a, 1)
	return a.edge == b.edge and a.inner_b.distance_to(b.inner_a) <= EPS \
		and a.outer_b.distance_to(b.outer_a) <= EPS


static func _center_at(span: Roads.SidewalkSpan, t: float) -> Vector2:
	return span.inner_a_xz.lerp(span.outer_a_xz, 0.5).lerp(
		span.inner_b_xz.lerp(span.outer_b_xz, 0.5), t)


static func _surface_path(a: Vector2, b: Vector2, span: Roads.SidewalkSpan) -> PackedVector3Array:
	var ay := _surface_height(a, span)
	var by := _surface_height(b, span)
	if not is_finite(ay) or not is_finite(by):
		return PackedVector3Array()
	var path := PackedVector3Array([_xyz(a, ay)])
	var diagonal := Geometry2DUtil.segment_intersection(a, b, span.inner_a_xz, span.outer_b_xz)
	if diagonal.kind == Geometry2DUtil.SegmentHit.Kind.POINT:
		var mid := diagonal.point
		if not is_finite(_surface_height(a.lerp(mid, 0.5), span)) \
				or not is_finite(_surface_height(mid.lerp(b, 0.5), span)):
			return PackedVector3Array()
		var height := lerpf(span.inner_a.y, span.outer_b.y, diagonal.mu)
		if absf(height - lerpf(ay, by, diagonal.lambda)) > EPS * 0.1:
			_append_point(path, _xyz(mid, height))
	elif not is_finite(_surface_height(a.lerp(b, 0.5), span)):
		return PackedVector3Array()
	_append_point(path, _xyz(b, by))
	return path


static func _surface_height(point: Vector2, span: Roads.SidewalkSpan) -> float:
	var y := _triangle_height(point, span.inner_a, span.inner_b, span.outer_b)
	return y if is_finite(y) else _triangle_height(point, span.inner_a, span.outer_b, span.outer_a)


static func _triangle_height(p: Vector2, a: Vector3, b: Vector3, c: Vector3) -> float:
	var ab := _xz(b - a)
	var ac := _xz(c - a)
	var denom := ab.cross(ac)
	if absf(denom) <= 0.000001:
		return INF
	var ap := p - _xz(a)
	var u := ap.cross(ac) / denom
	var v := ab.cross(ap) / denom
	var slack := EPS / maxf(ab.length(), ac.length())
	if u < -slack or v < -slack or u + v > 1.0 + slack:
		return INF
	return a.y + u * (b.y - a.y) + v * (c.y - a.y)


static func _clear(a: Vector2, b: Vector2, index: Roads.ObstacleIndex) -> bool:
	if a.distance_squared_to(b) <= EPS * EPS or index.polygons.is_empty():
		return true
	var polygons: Array[PackedVector2Array] = []
	var bounds: Array[Rect2] = []
	index.collect(Rect2(a, b - a).abs().grow(EPS), polygons, bounds)
	if polygons.is_empty():
		return true
	var segment := PackedVector2Array([a, b])
	for polygon in polygons:
		for overlap in Geometry2D.intersect_polyline_with_polygon(segment, polygon):
			for i in range(1, overlap.size()):
				if overlap[i - 1].distance_to(overlap[i]) > EPS:
					return false
	return true


static func _clear_link(path: PackedVector3Array, buildings: Roads.ObstacleIndex,
		roads: Roads.ObstacleIndex) -> bool:
	for i in range(1, path.size()):
		var a := _xz(path[i - 1])
		var b := _xz(path[i])
		if not _clear(a, b, buildings) or not _clear(a, b, roads):
			return false
	return true


static func _append_point(path: PackedVector3Array, point: Vector3) -> void:
	if path.is_empty() or path[-1].distance_squared_to(point) > EPS * EPS:
		path.append(point)


static func _length(path: PackedVector3Array) -> float:
	var result := 0.0
	for i in range(1, path.size()):
		result += path[i - 1].distance_to(path[i])
	return result


static func _xz(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)


static func _xyz(point: Vector2, height: float) -> Vector3:
	return Vector3(point.x, height, point.y)


func is_empty() -> bool:
	return _nodes.is_empty() and _links.is_empty() and paths.is_empty()


func to_dict() -> Dictionary:
	var data := {"nodes": _nodes, "links": _links}
	if not paths.is_empty():
		data["paths"] = paths.duplicate()
	return data


static func from_dict(data: Dictionary) -> PedestrianGraph:
	var graph := PedestrianGraph.new()
	graph._nodes = PackedInt32Array(data.get("nodes", PackedInt32Array()))
	graph._links = PackedInt32Array(data.get("links", PackedInt32Array()))
	graph.paths.assign(data.get("paths", {}))
	return graph
