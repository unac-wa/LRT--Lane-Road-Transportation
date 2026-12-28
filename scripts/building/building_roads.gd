extends "res://scripts/mesh/road/sidewalk_frontage.gd"

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.roads|deps=sidewalk_frontage.gd,road_snapshot.gd,road_spatial.gd,access_link.gd,geometry2d_util.gd|callers=building_plan.gd,building_access.gd,building_tool.gd,pedestrian_graph.gd,building_view.gd|risk=4
#@ai:tags=building,roads,connection,entry,frontage,spatial,path,door,corridor,grade
# @AI:INVARIANT link path/walk points use y as height in metres, xz as ground plane
# @AI:INVARIANT access corridor never climbs above MAX_PATH_GRADE nor steps over curb allowance

const AccessLink = preload("res://scripts/building/access_link.gd")
const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")
const RoadSpatial = preload("res://scripts/building/road_spatial.gd")
const FrontageIndex = RoadSpatial.FrontageIndex
const ObstacleIndex = RoadSpatial.ObstacleIndex

# @AI:VAR limits: search reach m ; height diff m ; grade ratio ; curb step m ; frontage m ; door reach m
const MAX_CONNECTION_DISTANCE := 24.0
const MAX_HEIGHT_DIFFERENCE := 0.45
const MAX_PATH_GRADE := 0.12
const CURB_STEP_ALLOWANCE := MeshContext.CURB_HEIGHT + 0.02
const MIN_FRONTAGE_WIDTH := 0.8
const DOOR_REACH := 2.25


# @AI:SCHEMA PathCandidate: target:Vector3 ; distance:float ; corridor:PackedVector2Array ; rim:PackedVector3Array ; bounds:Rect2 ; order:int
# @AI:WHY order = candidate creation index -> deterministic tie break between equal distances
class PathCandidate extends RefCounted:
	var target: Vector3
	var distance: float
	var corridor: PackedVector2Array
	var rim: PackedVector3Array
	var bounds: Rect2
	var order: int

	func _init(endpoint: Vector3, span: float, polygon: PackedVector2Array,
			opening: PackedVector3Array, box: Rect2, index: int) -> void:
		target = endpoint
		distance = span
		corridor = polygon
		rim = opening
		bounds = box
		order = index


# @AI:FN <=sidewalk_join.placement_error ; published road snapshot of the current mesh parts
# @AI:WHY facade entry point into RoadSnapshot.capture -> callers depend on building layer only
static func capture(builder: RoadMeshBuilder) -> RoadSnapshot:
	return RoadSnapshot.capture(builder)


# @AI:WHY thin wrapper when only the corridor polyline is needed
static func connect_path(origin: Vector2, roads: RoadSnapshot, blocked: Array[PackedVector2Array], width: float) -> PackedVector3Array:
	return connection(origin, roads, blocked, width).path


# @AI:BLOCK tags=connection,door,entry,path,corridor
# @AI:FN <=building_access.solve ; closest clear corridor from origin to a sidewalk curb
static func connection(origin: Vector2, roads: RoadSnapshot, blocked: Array[PackedVector2Array], width: float,
		spatial: FrontageIndex = null, road_obstacles: ObstacleIndex = null,
		blocked_obstacles: ObstacleIndex = null,
		origin_footprint: PackedVector2Array = PackedVector2Array()) -> AccessLink:
	var link := AccessLink.new()
	if not origin.is_finite() or not is_finite(width) or width <= EPS:
		return link
	# @AI:VAR candidates: sorted valid corridors ; indices: nearby span ids or all when no index
	var sidewalks: Array[SidewalkSpan] = roads.sidewalks
	var candidates: Array[PathCandidate] = []
	var indices: Variant = spatial.nearby_within(origin, MAX_CONNECTION_DISTANCE) \
		if spatial != null else range(sidewalks.size())
	for index: int in indices:
		var span: SidewalkSpan = sidewalks[index]
		var along := spatial.last_param[index] if spatial != null \
			else Geometry.closest_param_on_segment(origin, span.outer_a_xz, span.outer_b_xz)
		if spatial == null:
			var closest := span.outer_a_xz.lerp(span.outer_b_xz, along)
			if origin.distance_squared_to(closest) > MAX_CONNECTION_DISTANCE * MAX_CONNECTION_DISTANCE:
				continue
		var candidate := _path_candidate(origin, sidewalks, width, index, along,
			candidates.size(), origin_footprint)
		if candidate != null:
			candidates.append(candidate)
		# A sampled corner or an obstacle may leave space only farther along the same run.
		if absf(along - 0.5) * span.length > EPS:
			var middle := _path_candidate(origin, sidewalks, width, index, 0.5,
				candidates.size(), origin_footprint)
			if middle != null:
				candidates.append(middle)
	if candidates.is_empty():
		return link
	candidates.sort_custom(func(a: PathCandidate, b: PathCandidate) -> bool:
		return a.order < b.order if a.distance == b.distance else a.distance < b.distance
	)
	# @AI:VAR nearby: road + blocked obstacle polygons in query box ; indices injected per solve
	var nearby: Array[PackedVector2Array] = []
	var nearby_bounds: Array[Rect2] = []
	var query := Rect2(origin, Vector2.ZERO).grow(MAX_CONNECTION_DISTANCE + width)
	var road_index := road_obstacles if road_obstacles != null \
		else ObstacleIndex.new(roads.obstacles, roads.obstacle_bounds, roads.obstacle_edges)
	var blocked_index := blocked_obstacles if blocked_obstacles != null else ObstacleIndex.new(blocked)
	blocked_index.collect(query, nearby, nearby_bounds)
	road_index.collect(query, nearby, nearby_bounds)
	# @AI:WHY sorted candidates -> first clear corridor wins (shortest, lowest order)
	for candidate: PathCandidate in candidates:
		if _corridor_is_clear(candidate.corridor, candidate.bounds, nearby, nearby_bounds):
			link.path = PackedVector3Array([Vector3(origin.x, 0.0, origin.y), candidate.target])
			link.corridor = candidate.corridor
			link.rim = candidate.rim
			return link
	return link


# @AI:BLOCK tags=path.candidate,grade,width.fit,corridor,hull
# @AI:WHY reject candidate when span too short, grade too steep, lateral misaligned or hull non-simple
# @AI:INVARIANT preferred is clamped to [start, finish] inside span usable length
static func _path_candidate(origin: Vector2, sidewalks: Array[SidewalkSpan], width: float, index: int,
		preferred: float, order: int,
		origin_footprint: PackedVector2Array = PackedVector2Array()) -> PathCandidate:
	var span: SidewalkSpan = sidewalks[index]
	var a := span.outer_a_xz
	var b := span.outer_b_xz
	var half_width := width * 0.5
	var start := maxf(0.0, (half_width - span.before) / span.length)
	var finish := minf(1.0, 1.0 - (half_width - span.after) / span.length)
	if finish < start:
		return null
	var t := clampf(preferred, start, finish)
	var target := span.outer_a.lerp(span.outer_b, t)
	var target_xz := a.lerp(b, t)
	var delta := target_xz - origin
	var distance := delta.length()
	if distance <= EPS or distance > MAX_CONNECTION_DISTANCE:
		return null
	var target_drop := absf(target.y)
	if target_drop > MAX_HEIGHT_DIFFERENCE \
			or target_drop > maxf(CURB_STEP_ALLOWANCE, distance * MAX_PATH_GRADE):
		return null
	var axis := span.axis_xz
	var inward := span.inner_a_xz.lerp(span.inner_b_xz, t) - target_xz
	var lateral := span.lateral_xz
	if lateral.dot(inward) < 0.0:
		lateral = -lateral
	var direction := delta / distance
	var alignment := direction.dot(lateral)
	if alignment <= EPS or lateral.dot(inward) + EPS < width:
		return null
	var end_half_width := half_width / alignment
	var station := span.length * t
	if end_half_width > minf(span.before + station, span.after + span.length - station) + EPS:
		return null
	var path_side := direction.orthogonal() * half_width
	# @AI:WHY own-wall probe: a door edge angled into the own footprint is always blocked later
	if origin_footprint.size() >= 3:
		var probe := direction * 0.05
		if Geometry2D.is_point_in_polygon(origin - path_side + probe, origin_footprint) \
				or Geometry2D.is_point_in_polygon(origin + path_side + probe, origin_footprint):
			return null
	var rim := _opening(sidewalks, index, span.before + station, end_half_width, width)
	if rim.size() < 2:
		return null
	if axis.dot(path_side) > 0.0:
		rim.reverse()
	var corridor := PackedVector2Array([origin - path_side, origin + path_side])
	var box := Rect2(corridor[0], Vector2.ZERO).expand(corridor[1])
	for vertex: Vector3 in rim:
		var xz := Vector2(vertex.x, vertex.z)
		var reach := direction.dot(xz - origin)
		if reach <= EPS:
			return null
		var drop := absf(vertex.y)
		if drop > MAX_HEIGHT_DIFFERENCE or drop > maxf(CURB_STEP_ALLOWANCE, reach * MAX_PATH_GRADE):
			return null
		corridor.append(xz)
		box = box.expand(xz)
	if not JunctionHull.is_simple(corridor):
		return null
	return PathCandidate.new(target, distance, corridor, rim, box, order)


# @AI:WHY walk adjacent spans of the run to collect bends and grade breaks across opening width
# @AI:HAZARD duplicate rim points moved onto chord -> keeps hull simple, avoids zero-area quads
# Keep every bend and grade break across the opening, including those on
# neighbouring quads. A single height at the centre leaves corners floating.
static func _opening(sidewalks: Array[SidewalkSpan], index: int, station: float, half_opening: float,
		width: float) -> PackedVector3Array:
	var rim := PackedVector3Array()
	var span: SidewalkSpan = sidewalks[index]
	var from := station - half_opening
	var to := station + half_opening
	var first := index
	while first > span.run_first and sidewalks[first].before > from:
		first -= 1
	for cursor in range(first, span.run_last + 1):
		var part: SidewalkSpan = sidewalks[cursor]
		if part.before >= to:
			break
		var start_width := part.start_width
		var end_width := part.end_width
		var start := clampf((from - part.before) / part.length, 0.0, 1.0)
		var finish := clampf((to - part.before) / part.length, 0.0, 1.0)
		var narrowest := minf(absf(lerpf(start_width, end_width, start)),
			absf(lerpf(start_width, end_width, finish)))
		if narrowest + EPS < width:
			return PackedVector3Array()
		if rim.is_empty():
			rim.append(part.outer_a.lerp(part.outer_b, start))
		var end := part.outer_a.lerp(part.outer_b, finish)
		if rim[-1].distance_to(end) <= EPS:
			continue
		if rim.size() > 1:
			var prev := rim[-2]
			var last := rim[-1]
			var chord := end - prev
			var chord_sq := chord.length_squared()
			if chord_sq > EPS * EPS:
				var closest := prev + chord * clampf((last - prev).dot(chord) / chord_sq, 0.0, 1.0)
				if last.distance_squared_to(closest) < 0.00000001:
					rim[-1] = end
					continue
		rim.append(end)
	return rim


# @AI:FN <=pedestrian_graph._approach ; height step or grade limit between door and curb
static func _height_is_reachable(height: float, distance: float) -> bool:
	var difference := absf(height)
	return difference <= MAX_HEIGHT_DIFFERENCE \
		and difference <= maxf(CURB_STEP_ALLOWANCE, distance * MAX_PATH_GRADE)


# @AI:WHY area threshold AREA_EPS -> touching edges or vertex grazes do not block corridor
static func _corridor_is_clear(corridor: PackedVector2Array, box: Rect2,
		obstacles: Array[PackedVector2Array], bounds: Array[Rect2]) -> bool:
	for index in obstacles.size():
		if not box.intersects(bounds[index]):
			continue
		for overlap: PackedVector2Array in Geometry2D.intersect_polygons(corridor, obstacles[index]):
			if _area(overlap) > AREA_EPS:
				return false
	return true


# @AI:WHY angle from nearest reachable curb with frontage >= width ; 0 fallback
# Face the door toward the closest usable curb. Manual quarter turns are relative
# to this direction, so a template can also face an oblique street.
static func template_angle(center: Vector2, roads: RoadSnapshot, width: float) -> float:
	var best := MAX_CONNECTION_DISTANCE
	var angle := 0.0
	for span: SidewalkSpan in roads.sidewalks:
		var a := span.outer_a_xz
		var b := span.outer_b_xz
		var t := Geometry.closest_param_on_segment(center, a, b)
		var target := span.outer_a.lerp(span.outer_b, t)
		var delta := a.lerp(b, t) - center
		var distance := delta.length()
		if distance >= best or not _height_is_reachable(target.y, distance):
			continue
		var axis := (b - a).normalized()
		if axis.orthogonal().dot(delta) < 0.0:
			axis = -axis
		if axis.orthogonal().dot(span.inner_a_xz.lerp(span.inner_b_xz, t) - a.lerp(b, t)) < width - EPS:
			continue
		best = distance
		angle = axis.angle()
	return angle


# @AI:FN <=building_plan.generate,building_tool ; snapshot with excluded block-owned sidewalk edges
static func without_edges(roads: RoadSnapshot, excluded: PackedInt32Array) -> RoadSnapshot:
	return roads.without_edges(excluded)


# @AI:WHY forwarders keep callers decoupled from RoadSnapshot API surface
static func preview_edges(lines: Array[PackedVector2Array]) -> PackedInt32Array:
	return RoadSnapshot.preview_edges(lines)


# @AI:WHY forwarder -> RoadSnapshot.with_networks
static func with_networks(roads: RoadSnapshot, lines: Array[PackedVector2Array], width: float, owners: PackedInt32Array) -> RoadSnapshot:
	return roads.with_networks(lines, width, owners)


# @AI:WHY forwarder -> RoadSnapshot.sidewalk_components
static func sidewalk_components(roads: RoadSnapshot, edges: PackedInt32Array, width: float) -> Array[RoadSnapshot.SidewalkComponent]:
	return roads.sidewalk_components(edges, width)


# @AI:WHY forwarder -> RoadSnapshot.block_paths
static func block_paths(roads: RoadSnapshot, edges: PackedInt32Array, width: float) -> Array[PackedVector2Array]:
	return roads.block_paths(edges, width)


# @AI:WHY door within DOOR_REACH of any sidewalk outer edge -> no explicit link needed
static func near_sidewalk(point: Vector2, roads: RoadSnapshot, reach := DOOR_REACH, spatial: FrontageIndex = null) -> bool:
	var spans: Array[SidewalkSpan] = roads.sidewalks
	for i: int in (spatial.nearby(point, reach) if spatial != null and reach <= MAX_CONNECTION_DISTANCE else range(spans.size())):
		var span: SidewalkSpan = spans[i]
		var a := span.outer_a_xz
		var b := span.outer_b_xz
		var t := Geometry.closest_param_on_segment(point, a, b)
		if point.distance_to(a.lerp(b, t)) <= reach:
			return true
	return false


# @AI:WHY fast proximity check first, full corridor search only when door is set back
static func reachable(point: Vector2, roads: RoadSnapshot, blocked: Array[PackedVector2Array], width: float, reach := DOOR_REACH) -> bool:
	if near_sidewalk(point, roads, reach):
		return true
	return not connection(point, roads, blocked, width).is_empty()


# @AI:WHY boundary tangent of nearest reachable curb -> initial orientation for new buildings
# @AI:INVARIANT returned axis normalized to canonical half plane (x>0 or x==0 and y>=0)
static func street_axis(boundary: PackedVector2Array, roads: RoadSnapshot) -> Vector2:
	if boundary.size() < 3:
		return Vector2.ZERO
	var query := _bounds(boundary).grow(MAX_CONNECTION_DISTANCE)
	var best := MAX_CONNECTION_DISTANCE
	var axis := Vector2.ZERO
	for span: SidewalkSpan in roads.sidewalks:
		var a := span.outer_a_xz
		var b := span.outer_b_xz
		if not Rect2(a.min(b), (b - a).abs()).grow(EPS).intersects(query):
			continue
		var tangent := (b - a) / span.length
		var side := tangent.orthogonal()
		for index in boundary.size():
			var from := boundary[index]
			var to := boundary[(index + 1) % boundary.size()]
			var params := Geometry.segment_closest_params(a, b, from, to)
			var curb := span.outer_a.lerp(span.outer_b, params.x)
			var distance := _xz(curb).distance_to(from.lerp(to, params.y))
			if distance >= best or not _height_is_reachable(curb.y, distance):
				continue
			var inward := _xz(span.inner_a.lerp(span.inner_b, params.x) - curb)
			if absf(side.dot(inward)) < MIN_FRONTAGE_WIDTH:
				continue
			best = distance
			axis = tangent
	return -axis if axis.x < -EPS or (absf(axis.x) <= EPS and axis.y < 0.0) else axis
