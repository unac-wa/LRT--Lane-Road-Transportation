extends RefCounted
## Finds the owner of the closest 2D segment, preferring the lowest owner on ties.

const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")
const MAX_RING := 8

var _cell_size: float
var _starts := PackedVector2Array()
var _ends := PackedVector2Array()
var _owners := PackedInt32Array()
var _cells: Dictionary[Vector2i, PackedInt32Array] = {}
var _large_segments := PackedInt32Array()
var _visited := PackedInt32Array()
var _query_id := 0
var _best_distance_squared := INF
var _best_owner := -1


func _init(cell_size: float) -> void:
	_cell_size = cell_size


func add_segment(start: Vector2, end: Vector2, owner: int) -> void:
	var id := _owners.size()
	_starts.append(start)
	_ends.append(end)
	_owners.append(owner)
	_visited.append(0)
	var first := _cell(start.min(end))
	var last := _cell(start.max(end))
	# Long or diagonal segments can cover too many cells in their bounding box.
	if last.x - first.x > MAX_RING or last.y - first.y > MAX_RING:
		_large_segments.append(id)
		return
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var cell := Vector2i(x, y)
			var ids: PackedInt32Array = _cells.get(cell, PackedInt32Array())
			ids.append(id)
			_cells[cell] = ids


func nearest_owner(point: Vector2) -> int:
	_query_id += 1
	_best_distance_squared = INF
	_best_owner = -1
	if _owners.is_empty():
		return -1
	for id in _large_segments:
		_visit(id, point)
	var home := _cell(point)
	var max_ring := mini(MAX_RING, floori(sqrt(float(_owners.size())) * 0.5))
	_search_cell(home, point)
	for radius in range(max_ring + 1):
		var offset := Vector2i.ONE * radius
		var first := home - offset
		var last := home + offset
		if radius > 0:
			for x in range(first.x, last.x + 1):
				_search_cell(Vector2i(x, first.y), point)
				_search_cell(Vector2i(x, last.y), point)
			for y in range(first.y + 1, last.y):
				_search_cell(Vector2i(first.x, y), point)
				_search_cell(Vector2i(last.x, y), point)
		var low := point - Vector2(first) * _cell_size
		var high := Vector2(last + Vector2i.ONE) * _cell_size - point
		var gap := maxf(0.0, minf(minf(low.x, low.y), minf(high.x, high.y)))
		if gap * gap > _best_distance_squared:
			return _best_owner
	# Sparse or distant queries cost at most one bounded grid search and one
	# linear pass. Visited segments are still evaluated only once.
	for id in _owners.size():
		_visit(id, point)
	return _best_owner


func _cell(point: Vector2) -> Vector2i:
	return Vector2i((point / _cell_size).floor())


func _search_cell(cell: Vector2i, point: Vector2) -> void:
	if not _cells.has(cell):
		return
	for id in _cells[cell]:
		_visit(id, point)


func _visit(id: int, point: Vector2) -> void:
	if _visited[id] == _query_id:
		return
	_visited[id] = _query_id
	var t := Geometry.closest_param_on_segment(point, _starts[id], _ends[id])
	var distance := point.distance_squared_to(_starts[id].lerp(_ends[id], t))
	var owner := _owners[id]
	if distance < _best_distance_squared or (distance == _best_distance_squared and owner < _best_owner):
		_best_distance_squared = distance
		_best_owner = owner
