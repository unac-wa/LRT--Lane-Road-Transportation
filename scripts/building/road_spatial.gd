extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.road_spatial|deps=sidewalk_frontage.gd,geometry2d_util.gd|callers=building_roads.gd,road_snapshot.gd,building_access.gd,pedestrian_graph.gd|risk=4
#@ai:tags=building,frontage,obstacle,index,broad.phase,spatial,cell.grid,query
# @AI:INVARIANT results sorted ascending by original source index
# @AI:CONSTRAINT indices match source order; ties resolve to lower index

const Frontage = preload("res://scripts/mesh/road/sidewalk_frontage.gd")
const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")
# @AI:VAR eps: tolerance shared with sidewalk_frontage segment math
const EPS := Frontage.EPS


# @AI:BLOCK tags=frontage.index,broad.phase,cell.grid,stamp,query
# @AI:SCHEMA FrontageIndex: spans:Array ; cells:Dictionary[Vector2i,Array] ; boxes:Array[Rect2] ; outer_a/outer_ab/outer_len_sq ; edges/marks/last_param ; stamp:int
# @AI:FN <=sidewalk_frontage.gd:SidewalkSpan
# @AI:WHY stamp counter dedupes multi-cell hits without clearing marks per query
# Per-solve broad phase. Keep original indices and iteration order for openings
# spanning several quads and for equal-distance tie breaks.
class FrontageIndex extends RefCounted:
	# @AI:VAR grid: CELL cell size m ; LEN_SQ_EPS guard for zero-length span
	const CELL := 24.0
	const LEN_SQ_EPS := 0.000001

	# @AI:VAR geometry: spans ; cells grid ; boxes ; packed outer endpoints A/AB/len_sq ; edges owner
	var spans: Array
	var cells: Dictionary[Vector2i, Array] = {}
	var boxes: Array[Rect2] = []
	var outer_a := PackedVector2Array()
	var outer_ab := PackedVector2Array()
	var outer_len_sq := PackedFloat64Array()
	var edges := PackedInt32Array()
	# @AI:VAR scratch: marks stamp per span ; last_param projection t ; stamp query id
	var marks := PackedInt32Array()
	var last_param := PackedFloat32Array()
	# @AI:VAR near: 8-neighborhood cell set ; near_ready lazy flag
	var near_cells: Dictionary[Vector2i, bool] = {}
	var near_ready := false
	var stamp := 0

	# @AI:WHY index built once per solve -> repeated block queries are grid lookups
	func _init(source: Array) -> void:
		spans = source
		marks.resize(source.size())
		last_param.resize(source.size())
		for i in source.size():
			var span: Frontage.SidewalkSpan = source[i]
			var a := span.outer_a_xz
			var b := span.outer_b_xz
			var box := Rect2(a, b - a).abs()
			boxes.append(box)
			outer_a.append(a)
			var ab := b - a
			outer_ab.append(ab)
			outer_len_sq.append(ab.length_squared())
			edges.append(span.edge)
			var lo := Vector2i((box.position / CELL).floor())
			var hi := Vector2i((box.end / CELL).floor())
			for y in range(lo.y, hi.y + 1):
				for x in range(lo.x, hi.x + 1):
					var key := Vector2i(x, y)
					if not cells.has(key):
						cells[key] = []
					cells[key].append(i)

	# @AI:WHY filtered cells: block entry hides own edges without re-indexing geometry
	func with_excluded(excluded_edges: Dictionary[int, bool]) -> FrontageIndex:
		if excluded_edges.is_empty():
			return self
		var result := FrontageIndex.new([])
		result.spans = spans
		result.boxes = boxes
		result.outer_a = outer_a
		result.outer_ab = outer_ab
		result.outer_len_sq = outer_len_sq
		result.edges = edges
		result.marks.resize(edges.size())
		result.last_param.resize(edges.size())
		for key: Vector2i in cells:
			var source: Array = cells[key]
			var kept: Array[int] = []
			var changed := false
			for i: int in source:
				if excluded_edges.has(edges[i]):
					changed = true
				else:
					kept.append(i)
			if not changed:
				result.cells[key] = source
			elif not kept.is_empty():
				result.cells[key] = kept
		return result

	# @AI:WHY precompute cell plus 8 neighbors -> reject queries outside span coverage
	func _ensure_near_cells() -> void:
		if near_ready:
			return
		near_ready = true
		for key: Vector2i in cells:
			for y in range(key.y - 1, key.y + 2):
				for x in range(key.x - 1, key.x + 2):
					near_cells[Vector2i(x, y)] = true

	# @AI:INVARIANT true when point cell is in span coverage
	func _cell_has_near(point: Vector2) -> bool:
		_ensure_near_cells()
		return near_cells.has(Vector2i((point / CELL).floor()))

	# @AI:WHY box-level filter only -> callers check exact geometry
	# @AI:WHY packed geometry + squared distance: this loop runs for every building
	func nearby(point: Vector2, reach: float) -> Array[int]:
		var result: Array[int] = []
		if not _cell_has_near(point):
			return result
		stamp += 1
		var query := Rect2(point, Vector2.ZERO).grow(reach + EPS)
		var lo := Vector2i((query.position / CELL).floor())
		var hi := Vector2i((query.end / CELL).floor())
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				for i: int in cells.get(Vector2i(x, y), []):
					if marks[i] == stamp:
						continue
					marks[i] = stamp
					if boxes[i].intersects(query, true):
						result.append(i)
		result.sort()
		return result

	# @AI:WHY segment-distance filter ; writes projection t into last_param for nearest outer point
	func nearby_within(point: Vector2, reach: float) -> PackedInt32Array:
		var result := PackedInt32Array()
		if not _cell_has_near(point):
			return result
		stamp += 1
		var reach_sq := reach * reach
		var query := Rect2(point, Vector2.ZERO).grow(reach + EPS)
		var lo := Vector2i((query.position / CELL).floor())
		var hi := Vector2i((query.end / CELL).floor())
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				for i: int in cells.get(Vector2i(x, y), []):
					if marks[i] == stamp:
						continue
					marks[i] = stamp
					if not boxes[i].intersects(query, true):
						continue
					var len_sq := outer_len_sq[i]
					var a := outer_a[i]
					var ab := outer_ab[i]
					var t := clampf((point - a).dot(ab) / len_sq, 0.0, 1.0) if len_sq > LEN_SQ_EPS else 0.0
					if (point - a - ab * t).length_squared() <= reach_sq:
						last_param[i] = t
						result.append(i)
		result.sort()
		return result

	# @AI:INVARIANT distance in metres ; INF when no span within reach+EPS
	func nearest_outer(point: Vector2, reach: float) -> float:
		if not _cell_has_near(point):
			return INF
		stamp += 1
		var best_sq := INF
		var reach_sq := (reach + EPS) * (reach + EPS)
		var query := Rect2(point, Vector2.ZERO).grow(reach + EPS)
		var lo := Vector2i((query.position / CELL).floor())
		var hi := Vector2i((query.end / CELL).floor())
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				for i: int in cells.get(Vector2i(x, y), []):
					if marks[i] == stamp:
						continue
					marks[i] = stamp
					if not boxes[i].intersects(query, true):
						continue
					var len_sq := outer_len_sq[i]
					var a := outer_a[i]
					var ab := outer_ab[i]
					var t := clampf((point - a).dot(ab) / len_sq, 0.0, 1.0) if len_sq > LEN_SQ_EPS else 0.0
					var distance_sq := (point - a - ab * t).length_squared()
					if distance_sq < best_sq:
						best_sq = distance_sq
		return sqrt(best_sq) if best_sq <= reach_sq else INF


# @AI:BLOCK tags=obstacle.index,broad.phase,collect,cell.grid
# @AI:SCHEMA ObstacleIndex: polygons:Array ; boxes:Array[Rect2] ; owners:PackedInt32Array ; cells:Dictionary[Vector2i,Array] ; marks:PackedInt32Array ; stamp:int
# @AI:WHY bounds test identical to _collect_obstacles -> index never widens or narrows results
# Per-solve obstacle broad phase. Query keeps the same bounds test as _collect_obstacles.
class ObstacleIndex extends RefCounted:
	# @AI:VAR grid: cell size m for polygon bucketing
	const CELL := 24.0

	# @AI:VAR geometry: polygons ; boxes ; owner edge id per polygon (-1 none) ; cells grid
	var polygons: Array
	var boxes: Array[Rect2] = []
	var owners := PackedInt32Array()
	var cells: Dictionary[Vector2i, Array] = {}
	# @AI:VAR scratch: marks stamp per polygon ; stamp query id
	var marks := PackedInt32Array()
	var stamp := 0

	# @AI:INVARIANT accepts Array[PackedVector2Array] , Array[Rect2] , PackedInt32Array
	# @AI:WHY precomputed bounds optional -> shared across instances ; empty bounds computed here
	func _init(source: Array, source_bounds: Array = [],
			source_owners: PackedInt32Array = PackedInt32Array()) -> void:
		polygons = source
		marks.resize(source.size())
		for i in source.size():
			var polygon: PackedVector2Array = source[i]
			owners.append(source_owners[i] if i < source_owners.size() else -1)
			if polygon.size() < 3:
				boxes.append(Rect2())
				continue
			var box: Rect2 = source_bounds[i] if i < source_bounds.size() else Geometry.polygon_bounds(polygon)
			boxes.append(box)
			var lo := Vector2i((box.position / CELL).floor())
			var hi := Vector2i((box.end / CELL).floor())
			for y in range(lo.y, hi.y + 1):
				for x in range(lo.x, hi.x + 1):
					var key := Vector2i(x, y)
					if not cells.has(key):
						cells[key] = []
					cells[key].append(i)

	# @AI:WHY filtered cells: block entry hides own obstacles without copying polygons
	func with_excluded(excluded_edges: Dictionary[int, bool]) -> ObstacleIndex:
		if excluded_edges.is_empty():
			return self
		var result := ObstacleIndex.new([])
		result.polygons = polygons
		result.boxes = boxes
		result.owners = owners
		result.marks.resize(owners.size())
		for key: Vector2i in cells:
			var source: Array = cells[key]
			var kept: Array[int] = []
			var changed := false
			for i: int in source:
				if excluded_edges.has(owners[i]):
					changed = true
				else:
					kept.append(i)
			if not changed:
				result.cells[key] = source
			elif not kept.is_empty():
				result.cells[key] = kept
		return result

	# @AI:WHY append mode with parallel bounds arrays -> caller keeps polygon and box in sync
	func collect(query: Rect2, nearby: Array[PackedVector2Array], nearby_bounds: Array[Rect2]) -> void:
		stamp += 1
		var lo := Vector2i((query.position / CELL).floor())
		var hi := Vector2i((query.end / CELL).floor())
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				for i: int in cells.get(Vector2i(x, y), []):
					if marks[i] == stamp:
						continue
					marks[i] = stamp
					if not boxes[i].intersects(query):
						continue
					var polygon: PackedVector2Array = polygons[i]
					nearby.append(polygon)
					nearby_bounds.append(boxes[i])
