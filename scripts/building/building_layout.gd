extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.layout|deps=geometry2d_util.gd,block_settings.gd|callers=building_plan.gd,community_layout.gd,community_spec.gd,community_garden.gd,building_view.gd|risk=4
#@ai:tags=building,layout,compact,grid,path,footprint,shape,bounds
# @AI:INVARIANT boundary passes validate_boundary before layout
# @AI:INVARIANT layout runs in local frame: origin boundary[0], +X along axis
# @AI:INVARIANT same seed + inputs -> identical buildings and networks

const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")

# @AI:VAR layout constants: tolerance (m), grid cell (m), grid cap, corridor pitch (m)
const TOLERANCE := 0.001
const GRID_STEP := 2.5
const MAX_GRID_AXIS := 200
const CORRIDOR_PITCH := 22.0
const DIRECTIONS: Array[Vector2i] = [Vector2i.DOWN, Vector2i.RIGHT]


# @AI:VAR layout output row: world footprint, door point, floors, units, walk network index
class Building extends RefCounted:
	var footprint: PackedVector2Array = PackedVector2Array()
	var entrance: Vector2 = Vector2.ZERO
	var floors: int = 1
	var units: int = 1
	var network: int = 0

	func clone() -> Building:
		var copy := Building.new()
		copy.footprint = footprint.duplicate()
		copy.entrance = entrance
		copy.floors = floors
		copy.units = units
		copy.network = network
		return copy

	func equals(other: Building) -> bool:
		if other == null:
			return false
		return footprint == other.footprint and entrance == other.entrance \
			and floors == other.floors and units == other.units and network == other.network


# @AI:VAR walk network: world polylines generated for one corridor run
class Network extends RefCounted:
	var lines: Array[PackedVector2Array] = []

	func clone() -> Network:
		var copy := Network.new()
		for line: PackedVector2Array in lines:
			copy.lines.append(line.duplicate())
		return copy

	func equals(other: Network) -> bool:
		if other == null or lines.size() != other.lines.size():
			return false
		for index in lines.size():
			if lines[index] != other.lines[index]:
				return false
		return true


# @AI:VAR generator outcome: non-empty error or buildings + walk networks
class Result extends RefCounted:
	var error: String = ""
	var buildings: Array[Building] = []
	var networks: Array[Network] = []

	func is_ok() -> bool:
		return error.is_empty()

	func clone() -> Result:
		var copy := Result.new()
		copy.error = error
		for building: Building in buildings:
			copy.buildings.append(building.clone())
		for network: Network in networks:
			copy.networks.append(network.clone())
		return copy

	func equals(other: Result) -> bool:
		if other == null or error != other.error:
			return false
		if buildings.size() != other.buildings.size() or networks.size() != other.networks.size():
			return false
		for index in buildings.size():
			if not buildings[index].equals(other.buildings[index]):
				return false
		for index in networks.size():
			if not networks[index].equals(other.networks[index]):
				return false
		return true


# @AI:VAR door candidate: entrance point and fallback footprints in preference order
class Proposal extends RefCounted:
	var entrance: Vector2 = Vector2.ZERO
	var footprints: Array[PackedVector2Array] = []


# @AI:INVARIANT bounds == Geometry2dUtil.polygon_bounds(polygon) ; _edge_bounds parallel to edges
class Shape extends RefCounted:
	var polygon: PackedVector2Array
	var bounds: Rect2
	var _edge_bounds: Array[Rect2] = []

	func _init(points: PackedVector2Array) -> void:
		polygon = points
		bounds = Geometry.polygon_bounds(points)


# @AI:BLOCK tags=layout.validate,layout.fits,layout.generate
# @AI:FN <=building_plan.from_save,generate ; <=community_layout.generate ; <=building_plan.place
# @AI:WHY empty string means valid -> error text is the UI message (Chinese)
static func validate_boundary(boundary: PackedVector2Array) -> String:
	var count := boundary.size()
	if count < 3:
		return "边界至少需要三个顶点。"
	for point in boundary:
		if not point.is_finite():
			return "边界顶点坐标无效。"
	var hit := Geometry.SegmentHit.new()
	for i in count:
		var a := boundary[i]
		var b := boundary[(i + 1) % count]
		if a.distance_to(b) <= TOLERANCE:
			return "边界包含重复或距离过近的顶点。"
		for j in range(i + 1, count):
			var c := boundary[j]
			var d := boundary[(j + 1) % count]
			if not Geometry.segment_intersection_into(a, b, c, d, hit, TOLERANCE):
				continue
			var adjacent := j == i + 1 or (i == 0 and j == count - 1)
			if not adjacent or hit.kind == Geometry.SegmentHit.Kind.OVERLAP:
				return "边界存在自交或重叠的边。"
	var local := _transform_polygon(boundary, boundary[0], Vector2.RIGHT, true)
	if absf(Geometry.polygon_signed_area(local)) <= TOLERANCE:
		return "边界面积为零。"
	return ""


# @AI:FN <=building_plan.place ; <=community_layout._fits
# @AI:WHY clearance >= 0 and no blocker within clearance -> true
static func fits(footprint: PackedVector2Array, obstacles: Array[PackedVector2Array], clearance: float) -> bool:
	if not validate_boundary(footprint).is_empty() or not is_finite(clearance) or clearance < 0.0:
		return false
	var blockers: Array[Shape] = []
	for polygon: PackedVector2Array in obstacles:
		if polygon.size() >= 3:
			blockers.append(Shape.new(polygon))
	return _avoids(Shape.new(footprint), blockers, clearance)


# @AI:FN <=building_plan.generate ; <=building_layout._walkable_graph ; <=building_layout._reserve_paths
# @AI:WHY compact generator: sample grid -> walkable graph -> corridor runs -> door anchors -> first fitting footprint
static func generate(boundary: PackedVector2Array, settings: BlockSettings, obstacles: Array[PackedVector2Array], axis: Vector2) -> Result:
	var result := Result.new()
	result.error = validate_boundary(boundary)
	if not result.error.is_empty():
		return result
	var setback := settings.setback
	var spacing := settings.spacing
	var radius := settings.path_width * 0.5
	if not (is_finite(setback) and is_finite(spacing) and is_finite(radius)) or setback < 0.0 or spacing < 0.0 or radius <= TOLERANCE:
		result.error = "退距和间距须为非负值，步道须有有效宽度。"
		return result

	var origin := boundary[0]
	if not axis.is_finite() or axis.is_zero_approx():
		axis = _longest_edge_direction(boundary)
	axis = axis.normalized()
	var site := Shape.new(_transform_polygon(boundary, origin, axis, true))
	var blockers: Array[Shape] = []
	for polygon: PackedVector2Array in obstacles:
		if polygon.size() < 3:
			continue
		var local := Shape.new(_transform_polygon(polygon, origin, axis, true))
		if site.bounds.grow(setback).intersects(local.bounds, true):
			blockers.append(local)

	var rng := RandomNumberGenerator.new()
	rng.seed = settings.seed
	var counts := Vector2i(
		clampi(ceili(site.bounds.size.x / GRID_STEP), 1, MAX_GRID_AXIS),
		clampi(ceili(site.bounds.size.y / GRID_STEP), 1, MAX_GRID_AXIS)
	)
	var step := site.bounds.size / Vector2(counts)
	var grid_origin := site.bounds.position + step * 0.5
	var graph := _walkable_graph(grid_origin, step, counts, site, blockers, radius, setback)
	var planned: Array[Array] = []
	var corridors: Array[Shape] = []
	for group: Array in _components(graph):
		var reserved := _reserve_paths(group, graph, step)
		var paths: Array[PackedVector2Array] = []
		for direction: Vector2i in DIRECTIONS:
			for run: Array in _straight_runs(group, reserved, direction, []):
				var path := PackedVector2Array()
				for cell: Vector2i in run:
					path.append(grid_origin + Vector2(cell) * step)
				paths.append(path)
				corridors.append(Shape.new(_rectangle(_segment_bounds(path[0], path[-1]).grow(radius))))
		planned.append(paths)

	var buildings: Array[Building] = []
	var networks: Array[Network] = []
	var occupied: Array[Shape] = []
	for paths_variant: Variant in planned:
		var paths: Array[PackedVector2Array] = paths_variant
		var network := Network.new()
		var before := buildings.size()
		# The planning grid samples straight runs every few metres. Only
		# intersections, bends and actual doors need nodes in the road graph.
		var uses: Dictionary[Vector2, int] = {}
		for path: PackedVector2Array in paths:
			for vertex: Vector2 in path:
				uses[vertex] = uses.get(vertex, 0) + 1
		for path: PackedVector2Array in paths:
			var junctions := PackedVector2Array([path[0], path[-1]])
			for i in range(1, path.size() - 1):
				if uses[path[i]] > 1:
					junctions.append(path[i])
			var tangent := path[0].direction_to(path[-1])
			var length := path[0].distance_to(path[-1])
			var count := maxi(1, ceili(length / 3.0))
			for slot in count:
				var fraction := (float(slot) + 0.5) / float(count)
				var anchor := path[0].lerp(path[-1], fraction)
				var grid_vertex := path[roundi(fraction * (path.size() - 1))]
				if anchor.distance_to(grid_vertex) <= TOLERANCE:
					anchor = grid_vertex
				for side: float in [-1.0, 1.0]:
					var outward := tangent.orthogonal() * side
					var proposal := _propose(anchor, tangent, outward, rng, radius, spacing)
					var footprint := _first_fitting(proposal.footprints, site, blockers, corridors, occupied, spacing, setback)
					if footprint.is_empty():
						continue
					var branch := PackedVector2Array([proposal.entrance, anchor])
					var transverse := tangent.abs() * radius
					var branch_area := Shape.new(_rectangle(_segment_bounds(branch[0], branch[1]).grow_individual(
						transverse.x, transverse.y, transverse.x, transverse.y
					)))
					if not _within(branch_area, site, setback) or not _avoids(branch_area, blockers, setback) or not _avoids(branch_area, occupied, 0.0):
						continue
					occupied.append(Shape.new(footprint))
					corridors.append(branch_area)
					var world_branch := _transform_polygon(branch, origin, axis)
					network.lines.append(world_branch)
					junctions.append(anchor)
					var building := Building.new()
					building.footprint = _transform_polygon(footprint, origin, axis)
					building.entrance = world_branch[0]
					building.floors = rng.randi_range(1, 3)
					building.network = networks.size()
					buildings.append(building)
			network.lines.append(_transform_polygon(_ordered_vertices(junctions, tangent), origin, axis))
		if buildings.size() > before:
			networks.append(network)
	result.buildings = buildings
	result.networks = networks
	return result


# @AI:BLOCK tags=layout.frame,layout.geometry,layout.graph,layout.corridor,layout.footprint
# @AI:WHY longest edge -> natural street frontage axis
static func _longest_edge_direction(polygon: PackedVector2Array) -> Vector2:
	var longest := Vector2.ZERO
	for i in polygon.size():
		var edge := polygon[(i + 1) % polygon.size()] - polygon[i]
		if edge.length_squared() > longest.length_squared():
			longest = edge
	return longest


# @AI:WHY one mapper for both directions -> local frame <-> world space
static func _transform_polygon(polygon: PackedVector2Array, origin: Vector2, tangent: Vector2, to_local := false) -> PackedVector2Array:
	var normal := Vector2(-tangent.y, tangent.x)
	var result := PackedVector2Array()
	for point in polygon:
		if to_local:
			var offset := point - origin
			result.append(Vector2(offset.dot(tangent), offset.dot(normal)))
		else:
			result.append(origin + point.x * tangent + point.y * normal)
	return result


static func _rectangle(bounds: Rect2) -> PackedVector2Array:
	return PackedVector2Array([
		bounds.position, Vector2(bounds.end.x, bounds.position.y),
		bounds.end, Vector2(bounds.position.x, bounds.end.y),
	])


static func _segment_bounds(a: Vector2, b: Vector2) -> Rect2:
	return Rect2(a.min(b), (b - a).abs())


# @AI:WHY bounding-box reject first -> avoids polygon work for obvious misses
static func _within(footprint: Shape, site: Shape, clearance: float) -> bool:
	return site.bounds.encloses(footprint.bounds) \
		and Geometry2D.is_point_in_polygon(footprint.polygon[0], site.polygon) \
		and not _edges_too_close(footprint.polygon, site, clearance)


static func _avoids(footprint: Shape, blockers: Array[Shape], clearance: float) -> bool:
	var search := footprint.bounds.grow(clearance + TOLERANCE)
	for blocker in blockers:
		if not search.intersects(blocker.bounds, true):
			continue
		if Geometry2D.is_point_in_polygon(footprint.polygon[0], blocker.polygon) \
				or Geometry2D.is_point_in_polygon(blocker.polygon[0], footprint.polygon) \
				or _edges_too_close(footprint.polygon, blocker, clearance):
			return false
	return true


# @AI:WHY edge-to-edge distance check -> catches gaps smaller than clearance even when polygons do not overlap
static func _edges_too_close(a: PackedVector2Array, other: Shape, clearance: float) -> bool:
	var b := other.polygon
	var b_count := b.size()
	if other._edge_bounds.is_empty():
		other._edge_bounds.resize(b_count)
		for j in b_count:
			other._edge_bounds[j] = _segment_bounds(b[j], b[(j + 1) % b_count])
	var limit := maxf(TOLERANCE, clearance - TOLERANCE)
	var a_count := a.size()
	for i in a_count:
		var a_start := a[i]
		var a_end := a[(i + 1) % a_count]
		var search := _segment_bounds(a_start, a_end).grow(limit)
		for j in b_count:
			if search.intersects(other._edge_bounds[j], true) \
					and Geometry.distance_segment_segment(a_start, a_end, b[j], b[(j + 1) % b_count]) < limit:
				return true
	return false


# @AI:WHY grid graph -> cells whose clearance disc clears blockers and stays inside setback
# @AI:SCHEMA value = Array[Vector2i] neighbor cells (4-neighborhood)
static func _walkable_graph(origin: Vector2, step: Vector2, counts: Vector2i, site: Shape, blockers: Array[Shape], radius: float, setback: float) -> Dictionary[Vector2i, Array]:
	var graph: Dictionary[Vector2i, Array] = {}
	for y in counts.y:
		for x in counts.x:
			var cell := Vector2i(x, y)
			var point := origin + Vector2(cell) * step
			for direction: Vector2i in DIRECTIONS:
				var next := cell + direction
				if next.x >= counts.x or next.y >= counts.y:
					continue
				var sweep := _segment_bounds(point, origin + Vector2(next) * step).grow(radius)
				var corridor := Shape.new(_rectangle(sweep))
				if _within(corridor, site, setback) and _avoids(corridor, blockers, setback):
					_connect(graph, cell, next)
	return graph


static func _connect(graph: Dictionary[Vector2i, Array], a: Vector2i, b: Vector2i) -> void:
	if not graph.has(a):
		graph[a] = []
	if not graph.has(b):
		graph[b] = []
	var from_a: Array = graph[a]
	from_a.append(b)
	var from_b: Array = graph[b]
	from_b.append(a)


# @AI:WHY flood fill -> one connected walkable region per group ; values Array[Vector2i]
static func _components(graph: Dictionary[Vector2i, Array]) -> Array[Array]:
	var groups: Array[Array] = []
	var visited: Dictionary[Vector2i, bool] = {}
	for cell: Vector2i in graph:
		if visited.has(cell):
			continue
		var group: Array = [cell]
		visited[cell] = true
		var cursor := 0
		while cursor < group.size():
			var current: Vector2i = group[cursor]
			for neighbor: Vector2i in graph[current]:
				if not visited.has(neighbor):
					visited[neighbor] = true
					group.append(neighbor)
			cursor += 1
		groups.append(group)
	return groups


# @AI:WHY prune branches then keep corridor cells -> remaining cells are path cells
static func _reserve_paths(group: Array, graph: Dictionary[Vector2i, Array], step: Vector2) -> Dictionary[Vector2i, Array]:
	var minimum: Vector2i = group[0]
	var maximum := minimum
	for cell: Vector2i in group:
		minimum = minimum.min(cell)
		maximum = maximum.max(cell)

	var runs := _straight_runs(group, graph, Vector2i.DOWN, _lane_indices(minimum.x, maximum.x, step.x))
	if float(maximum.y - minimum.y) * step.y >= CORRIDOR_PITCH:
		runs.append_array(_straight_runs(group, graph, Vector2i.RIGHT, _lane_indices(minimum.y, maximum.y, step.y)))
	if runs.is_empty():
		var longest: Array = []
		for direction: Vector2i in DIRECTIONS:
			for run: Array in _straight_runs(group, graph, direction, []):
				if longest.is_empty() or run.size() > longest.size():
					longest = run
		runs.append(longest)

	# Connect the corridor runs through the full walkable graph, including around concave corners.
	var root: Vector2i = runs[0][0]
	var parent: Dictionary[Vector2i, Vector2i] = {root: root}
	var order: Dictionary[Vector2i, int] = {root: 0}
	var queue: Array[Vector2i] = [root]
	var cursor := 0
	while cursor < queue.size():
		var cell := queue[cursor]
		for neighbor: Vector2i in graph[cell]:
			if not parent.has(neighbor):
				parent[neighbor] = cell
				order[neighbor] = queue.size()
				queue.append(neighbor)
		cursor += 1

	var reserved: Dictionary[Vector2i, Array] = {}
	for run: Array in runs:
		var nearest: Vector2i = run[0]
		var joined := false
		for i in run.size():
			var cell: Vector2i = run[i]
			joined = joined or reserved.has(cell)
			if order[cell] < order[nearest]:
				nearest = cell
			if i > 0:
				var previous: Vector2i = run[i - 1]
				_connect(reserved, previous, cell)
		if not joined and nearest != root:
			var next: Vector2i = parent[nearest]
			while not reserved.has(next):
				_connect(reserved, nearest, next)
				nearest = next
				next = parent[nearest]
			_connect(reserved, nearest, next)
	return reserved


# @AI:WHY CORRIDOR_PITCH spacing -> one lane line every step metres, endpoints included
static func _lane_indices(first: int, last: int, step: float) -> Array[int]:
	var width := last - first + 1
	var count := clampi(roundi(width * step / CORRIDOR_PITCH), 1, width)
	var indices: Array[int] = []
	for i in count:
		indices.append(first + floori((float(i) + 0.5) * float(width) / float(count)))
	return indices


# @AI:WHY contiguous cells along one axis -> one straight polyline run ; values Array[Vector2i]
static func _straight_runs(group: Array, graph: Dictionary[Vector2i, Array], direction: Vector2i, lanes: Array[int]) -> Array[Array]:
	var runs: Array[Array] = []
	for cell: Vector2i in group:
		if not lanes.is_empty() and not lanes.has(cell.x if direction == Vector2i.DOWN else cell.y):
			continue
		var neighbors: Array = graph.get(cell, [])
		if not neighbors.has(cell + direction) or neighbors.has(cell - direction):
			continue
		var run: Array = [cell]
		var end := cell
		while graph[end].has(end + direction):
			end += direction
			run.append(end)
		runs.append(run)
	return runs


# @AI:WHY door snaps to anchor side -> candidate footprints tried toward sidewalk first
static func _propose(anchor: Vector2, tangent: Vector2, outward: Vector2, rng: RandomNumberGenerator, radius: float, spacing: float) -> Proposal:
	var proposal := Proposal.new()
	var entrance := anchor + outward * (radius + clampf(spacing, 0.75, 2.0))
	var width := rng.randf_range(6.0, 10.0)
	var depth := rng.randf_range(6.0, 10.0)
	proposal.entrance = entrance
	if rng.randf() < 0.33:
		proposal.footprints.append(_footprint(entrance, tangent, outward, width, depth, true))
	proposal.footprints.append(_footprint(entrance, tangent, outward, width, depth, false))
	proposal.footprints.append(_footprint(entrance, tangent, outward, 6.0, 5.0, false))
	proposal.footprints.append(_footprint(entrance, tangent, outward, 4.0, 4.0, false))
	return proposal


static func _footprint(entrance: Vector2, tangent: Vector2, outward: Vector2, width: float, depth: float, notch: bool) -> PackedVector2Array:
	var half_span := tangent * width * 0.5
	var back := outward * depth
	var footprint := PackedVector2Array([entrance - half_span, entrance + half_span])
	if notch:
		var inset := outward * maxf(4.0, depth * 0.55)
		footprint.append_array(PackedVector2Array([
			entrance + half_span + inset, entrance + inset, entrance + back,
		]))
	else:
		footprint.append(entrance + half_span + back)
	footprint.append(entrance - half_span + back)
	return footprint


# @AI:WHY first candidate passing all clearance checks wins -> stable preference order
static func _first_fitting(candidates: Array[PackedVector2Array], site: Shape, blockers: Array[Shape], corridors: Array[Shape], occupied: Array[Shape], spacing: float, setback: float) -> PackedVector2Array:
	for polygon in candidates:
		var footprint := Shape.new(polygon)
		if _within(footprint, site, setback) and _avoids(footprint, blockers, setback) \
				and _avoids(footprint, corridors, 0.0) and _avoids(footprint, occupied, spacing):
			return polygon
	return PackedVector2Array()


# @AI:WHY reorder vertices along tangent -> footprint edges stay comparable and CCW
static func _ordered_vertices(points: PackedVector2Array, tangent: Vector2) -> PackedVector2Array:
	var sorted := Array(points)
	sorted.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.dot(tangent) < b.dot(tangent))
	var result := PackedVector2Array()
	for point: Vector2 in sorted:
		if result.is_empty() or point.distance_to(result[-1]) > TOLERANCE:
			result.append(point)
	return result
