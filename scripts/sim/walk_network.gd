extends RefCounted

# Weld published walk segments, attach portals and propagate shortest paths
# from the block exits. The compiler supplies geometric decisions at the edges.
const Roads = preload("res://scripts/building/building_roads.gd")
const MinHeap = preload("res://scripts/sim/util/state_min_heap.gd")
const Polyline = preload("res://scripts/sim/util/polyline_3d.gd")
const CELL := 8.0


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


class Seed:
	var path: PackedVector3Array
	var length: float

	func _init(tail: PackedVector3Array, distance: float) -> void:
		path = tail
		length = distance


var points := PackedVector3Array()
var neighbors: Array[Array] = []
var segments: Array[WalkSegment] = []
var indices: Dictionary[Vector3i, int] = {}
var cells: Dictionary[Vector2i, Array] = {}
var _seeds: Dictionary[int, Seed] = {}
var half_width := 0.0
var costs := PackedFloat64Array()
var next := PackedInt32Array()
var _heap := MinHeap.new()
var _epsilon: float


func _init(epsilon: float) -> void:
	_epsilon = epsilon


func vertex(point: Vector3) -> int:
	var key := Vector3i((point / _epsilon).round())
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
	var start := PointUtil.point_to_xz(a)
	var end := PointUtil.point_to_xz(b)
	var lo := Vector2i((start.min(end) / CELL).floor())
	var hi := Vector2i((start.max(end) / CELL).floor())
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
	var length := Polyline.length(tail)
	if not _seeds.has(id) or length < _seeds[id].length:
		_seeds[id] = Seed.new(tail, length)


func has_seeds() -> bool:
	return not _seeds.is_empty()


# Propagate from all viable exits once. Door approaches are one-way terminals.
func solve() -> void:
	costs.resize(points.size())
	costs.fill(INF)
	next.resize(points.size())
	next.fill(-1)
	for id: int in _seeds:
		var cost := _seeds[id].length
		costs[id] = cost
		_heap.push(id, cost)
	while not _heap.is_empty():
		var id := _heap.pop()
		var cost := _heap.popped_cost
		if cost > costs[id]:
			continue
		for neighbor: int in neighbors[id]:
			var proposed := cost + points[id].distance_to(points[neighbor])
			if proposed < costs[neighbor]:
				costs[neighbor] = proposed
				next[neighbor] = id
				_heap.push(neighbor, proposed)


func route(attachments: Array[Attachment]) -> PackedVector3Array:
	var best: Attachment
	var distance := INF
	for attachment: Attachment in attachments:
		var cost := costs[attachment.node] + Polyline.length(attachment.path)
		if cost < distance:
			best = attachment
			distance = cost
	if best == null:
		return PackedVector3Array()
	var path := best.path.duplicate()
	var id := best.node
	while next[id] >= 0:
		Polyline.append_point(path, points[id], _epsilon)
		id = next[id]
	for point: Vector3 in _seeds[id].path:
		Polyline.append_point(path, point, _epsilon)
	return path
