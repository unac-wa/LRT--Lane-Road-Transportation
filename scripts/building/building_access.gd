extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.access|deps=building_roads.gd,road_snapshot.gd,walk_query.gd,access_link.gd,building_plan.gd,building_plan_state.gd,building_record.gd,block_record.gd,geometry2d_util.gd|callers=building_tool.gd,building_view.gd|risk=4
#@ai:tags=building,access,solve,entry,door,walk,path,cache,span.grid
# @AI:INVARIANT every connected building id appears in Result.connected exactly once
# @AI:INVARIANT each building emits at most one DOOR link ; each connected sidewalk component one ENTRY link

const Roads = preload("res://scripts/building/building_roads.gd")
const Plan = preload("res://scripts/building/building_plan.gd")
const AccessLink = preload("res://scripts/building/access_link.gd")
const WalkQuery = preload("res://scripts/building/walk_query.gd")
const PlanState = preload("res://scripts/building/building_plan_state.gd")
const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")


# @AI:SCHEMA Result: links:Array[AccessLink] ; connected:Dictionary[int,bool] ; walks:Dictionary[int,Array]
# @AI:WHY plain snapshot data: preview/undo copies never own compiled paths
# Pure snapshot data for path finding. Preview and undo documents never own
# compiled paths. The main thread and the existing access worker both use this.
class Result:
	var links: Array[AccessLink] = []
	var connected: Dictionary[int, bool] = {}
	var walks: Dictionary[int, Array] = {}


# @AI:BLOCK tags=span.grid,nearest.component,broad.phase,ring.search
# @AI:SCHEMA SpanGrid: starts/ends:PackedVector2Array ; owners:PackedInt32Array ; boxes:Array[Rect2] ; cells:Dictionary[Vector2i,PackedInt32Array] ; marks:PackedInt32Array ; stamp:int ; min_cell/max_cell:Vector2i
# @AI:WHY expanding ring search with bounds prune -> stops once ring gap exceeds best distance
# Nearest-component broad phase over all spans of one block. Distances match
# _distance_to_outer, and equal distances keep the lower component index.
class SpanGrid:
	# @AI:VAR grid: CELL cell size m
	const CELL := 16.0

	# @AI:VAR spans: outer endpoints A/B ; owners component index ; boxes ; cells grid ; marks/stamp scratch
	var starts := PackedVector2Array()
	var ends := PackedVector2Array()
	var owners := PackedInt32Array()
	var boxes: Array[Rect2] = []
	var cells: Dictionary[Vector2i, PackedInt32Array] = {}
	var marks := PackedInt32Array()
	var stamp := 0
	# @AI:VAR extent: occupied cell bounds for ring iteration limit
	var min_cell := Vector2i.ZERO
	var max_cell := Vector2i.ZERO

	# @AI:WHY build grid once per block entry -> component lookup per building is grid query
	func _init(components: Array[RoadSnapshot.SidewalkComponent]) -> void:
		var first := true
		for index in components.size():
			for span: Roads.SidewalkSpan in components[index].spans:
				var a: Vector2 = span.outer_a_xz
				var b: Vector2 = span.outer_b_xz
				var id := starts.size()
				starts.append(a)
				ends.append(b)
				owners.append(index)
				var box := Rect2(a, b - a).abs()
				boxes.append(box)
				var lo := Vector2i((box.position / CELL).floor())
				var hi := Vector2i((box.end / CELL).floor())
				for cy in range(lo.y, hi.y + 1):
					for cx in range(lo.x, hi.x + 1):
						var key := Vector2i(cx, cy)
						var bucket: PackedInt32Array = cells.get(key, PackedInt32Array())
						bucket.append(id)
						cells[key] = bucket
				if first:
					min_cell = lo
					max_cell = hi
					first = false
				else:
					min_cell = min_cell.min(lo)
					max_cell = max_cell.max(hi)
		marks.resize(starts.size())

	# @AI:WHY -1 when no span exists ; tie-break lower component index
	func nearest_component(point: Vector2) -> int:
		if starts.is_empty():
			return -1
		stamp += 1
		var best := INF
		var best_owner := -1
		var home := Vector2i((point / CELL).floor())
		var max_radius := maxi(
			maxi(home.x - min_cell.x, max_cell.x - home.x),
			maxi(home.y - min_cell.y, max_cell.y - home.y)
		) + 2
		for radius in range(0, max_radius + 1):
			if radius > 0:
				var inner_lo := Vector2((home.x - radius + 1) * CELL, (home.y - radius + 1) * CELL)
				var inner_hi := Vector2((home.x + radius) * CELL, (home.y + radius) * CELL)
				var gap := minf(minf(point.x - inner_lo.x, inner_hi.x - point.x),
					minf(point.y - inner_lo.y, inner_hi.y - point.y))
				if gap > best:
					break
			var x_first := home.x - radius
			var x_last := home.x + radius
			var y_first := home.y - radius
			var y_last := home.y + radius
			for cy in range(y_first, y_last + 1):
				for cx in range(x_first, x_last + 1):
					if radius > 0 and cx != x_first and cx != x_last and cy != y_first and cy != y_last:
						continue
					var cell_spans: PackedInt32Array = cells.get(Vector2i(cx, cy), PackedInt32Array())
					if cell_spans.is_empty():
						continue
					if best < INF:
						var cell_lo_x := cx * CELL
						var cell_lo_y := cy * CELL
						var dx := maxf(maxf(cell_lo_x - point.x, point.x - (cell_lo_x + CELL)), 0.0)
						var dy := maxf(maxf(cell_lo_y - point.y, point.y - (cell_lo_y + CELL)), 0.0)
						if dx * dx + dy * dy > best * best:
							continue
					for id: int in cell_spans:
						if marks[id] == stamp:
							continue
						marks[id] = stamp
						var a := starts[id]
						var b := ends[id]
						var t := Geometry.closest_param_on_segment(point, a, b)
						var distance := point.distance_to(a.lerp(b, t))
						var owner := owners[id]
						if distance < best or (distance == best and (best_owner < 0 or owner < best_owner)):
							best = distance
							best_owner = owner
		return best_owner


# @AI:BLOCK tags=access.solve,frontage,obstacle,index
# Generated walkways are road edges now: doors connect by proximity, and each
# connected sidewalk component gets one street entry link.
# @AI:WHY excluded set: block entry queries skip own walk edges without copying the road network
# @AI:FN <=building_tool.refresh_roads,_stage,_commit ; doors and street entries for every building
static func solve(data: PlanState, roads: RoadSnapshot) -> Result:
	var result := Result.new()
	var links := result.links
	var connected := result.connected

	# Lazy spatial index cache, reused across calls.
	var cache := roads.access_cache
	if cache == null:
		cache = RoadSnapshot.AccessCache.new()
		cache.spatial = Roads.FrontageIndex.new(roads.sidewalks)
		cache.road_index = Roads.ObstacleIndex.new(roads.obstacles, roads.obstacle_bounds, roads.obstacle_edges)
		roads.access_cache = cache
	var spatial: Roads.FrontageIndex = cache.spatial
	var road_index: Roads.ObstacleIndex = cache.road_index
	var block_cache: Dictionary[int, RoadSnapshot.BlockAccessCache] = cache.blocks

	# @AI:VAR rows: all buildings flattened ; blocked: footprints blocking corridors
	var rows: Array[BuildingRecord] = []
	rows.assign(data.buildings.values())

	var blocked: Array[PackedVector2Array] = []
	var blocked_bounds: Array[Rect2] = []
	blocked.resize(rows.size())
	blocked_bounds.resize(rows.size())
	for i in rows.size():
		var footprint: PackedVector2Array = rows[i].footprint
		blocked[i] = footprint
		blocked_bounds[i] = Geometry.polygon_bounds(footprint) if footprint.size() >= 3 else Rect2()
	var blocked_index := Roads.ObstacleIndex.new(blocked, blocked_bounds)

	# @AI:VAR block_rows: buildings grouped per block id for component assignment
	# One pass: mark doors near a sidewalk, connect the rest and group rows by block.
	var block_rows: Dictionary[int, Array] = {}
	for row: BuildingRecord in rows:
		var has_block := row.block_id >= 0
		# @AI:WHY door already within DOOR_REACH of sidewalk -> no explicit DOOR link needed
		if has_block and Roads.near_sidewalk(row.entrance, roads, Roads.DOOR_REACH, spatial):
			connected[row.id] = true
		else:
			var width := _width(data, row)
			var link := Roads.connection(row.entrance, roads, blocked, width, spatial, road_index,
				blocked_index, row.footprint)
			if link.is_empty():
				continue
			connected[row.id] = true
			# After regeneration a preserved doorway may be farther from the
			# new walk than the automatic doorstep reach. Keep its actual link.
			link.users = PackedInt32Array([row.id])
			link.width = width
			link.kind = AccessLink.Kind.DOOR
			links.append(link)
		if has_block:
			if block_rows.has(row.block_id):
				block_rows[row.block_id].append(row)
			else:
				block_rows[row.block_id] = [row]

	# One entry link per connected sidewalk component of each block.
	for block: BlockRecord in data.blocks.values():
		var edges: PackedInt32Array = block.sidewalk_edges
		if edges.is_empty():
			continue
		var width: float = block.settings.path_width
		# @AI:WHY cache key hash(edges,width) -> re-filter indices only when block walks change
		var key := hash(edges) ^ hash(width)
		var entry_cache: RoadSnapshot.BlockAccessCache = block_cache.get(block.id)
		if entry_cache == null or entry_cache.key != key:
			# @AI:VAR excluded: own block walk edge ids hidden from entry queries
			var excluded: Dictionary[int, bool] = {}
			for eid: int in edges:
				excluded[eid] = true
			entry_cache = RoadSnapshot.BlockAccessCache.new()
			entry_cache.key = key
			entry_cache.spatial = spatial.with_excluded(excluded)
			entry_cache.road_index = road_index.with_excluded(excluded)
			entry_cache.components = roads.sidewalk_components(edges, width)
			block_cache[block.id] = entry_cache
		var components: Array[RoadSnapshot.SidewalkComponent] = entry_cache.components
		if components.is_empty():
			continue

		var users_by_component := _users_by_component(block_rows.get(block.id, []), components)
		var block_spatial: Roads.FrontageIndex = entry_cache.spatial
		var block_road: Roads.ObstacleIndex = entry_cache.road_index
		for i in components.size():
			var users: PackedInt32Array = users_by_component.get(i, PackedInt32Array())
			if users.is_empty():
				continue
			var entry_link := _entry_link(
				block, components[i], roads, blocked, width,
				block_spatial, block_road, blocked_index
			)
			if entry_link.is_empty():
				continue
			entry_link.users = users
			entry_link.width = width
			entry_link.kind = AccessLink.Kind.ENTRY
			links.append(entry_link)

	return result


# @AI:FN <=building_tool.refresh_roads ; compiled walks for the current access links
# @AI:WHY fill WalkQuery then delegate compile -> walk polylines per building
static func walking_paths(data: PlanState, roads: RoadSnapshot, result: Result) -> Dictionary[int, PackedVector3Array]:
	if result.links.is_empty():
		return {}
	var query := WalkQuery.new()
	for row: BuildingRecord in data.buildings.values():
		query.footprints[row.id] = row.footprint
		if result.connected.has(row.id):
			query.doors[row.id] = row.entrance
			query.door_blocks[row.id] = row.block_id
	for block: BlockRecord in data.blocks.values():
		var edges: PackedInt32Array = block.sidewalk_edges
		var width: float = block.settings.path_width
		query.block_edges[block.id] = edges
		query.widths[block.id] = width
		query.walks[block.id] = roads.block_paths(edges, width)
	query.links = result.links
	query.connected = result.connected
	result.walks = query.walks
	return PedestrianGraph.compile_paths(query, roads).paths


# @AI:WHY block path width or default for free-standing buildings
static func _width(data: PlanState, row: BuildingRecord) -> float:
	if row.block_id >= 0 and data.blocks.has(row.block_id):
		return data.blocks[row.block_id].settings.path_width
	return Plan.DEFAULT_PATH_WIDTH


# @AI:WHY door belongs to nearest sidewalk component -> one street entry serves its users
static func _users_by_component(rows: Array, components: Array[RoadSnapshot.SidewalkComponent]) -> Dictionary[int, PackedInt32Array]:
	var assigned: Dictionary[int, PackedInt32Array] = {}
	var grid := SpanGrid.new(components)
	for row: BuildingRecord in rows:
		var best_index := grid.nearest_component(row.entrance)
		if best_index >= 0:
			var users: PackedInt32Array = assigned.get(best_index, PackedInt32Array())
			users.append(row.id)
			assigned[best_index] = users
	return assigned


# @AI:WHY score component candidate points by distance plus center penalty, then take first clear link
# @AI:HAZARD penalty disabled for compact profile -> corner entries allowed there
static func _entry_link(block: BlockRecord, component: RoadSnapshot.SidewalkComponent, street: RoadSnapshot,
		blocked: Array[PackedVector2Array], width: float, spatial: Roads.FrontageIndex,
		street_obstacles: Roads.ObstacleIndex, blocked_obstacles: Roads.ObstacleIndex) -> AccessLink:
	if street.sidewalks.is_empty():
		return AccessLink.new()
	var center := Geometry.polygon_bounds(block.boundary).get_center()
	var distances: Dictionary[Vector2, float] = {}
	for point: Vector2 in component.candidates:
		var best := spatial.nearest_outer(point, Roads.MAX_CONNECTION_DISTANCE)
		if best <= Roads.MAX_CONNECTION_DISTANCE + Roads.EPS:
			# Prefer the central walk over a slightly closer curved perimeter corner.
			var offset := (point - center).abs()
			var penalty := minf(4.0, minf(offset.x, offset.y) * 0.09) if block.settings.profile != "compact" else 0.0
			distances[point] = best + penalty
	var ordered := distances.keys()
	ordered.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		if is_equal_approx(distances[a], distances[b]):
			return a.distance_squared_to(center) < b.distance_squared_to(center)
		return distances[a] < distances[b]
	)
	for point: Vector2 in ordered:
		var link := Roads.connection(point, street, blocked, width, spatial,
			street_obstacles, blocked_obstacles)
		if not link.is_empty():
			return link
	return AccessLink.new()
