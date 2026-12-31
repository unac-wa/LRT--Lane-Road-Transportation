class_name RoadSnapshot
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.road_snapshot|deps=sidewalk_frontage.gd,road_spatial.gd,geometry2d_util.gd|callers=building_roads.gd,building_access.gd,pedestrian_graph.gd|risk=4
#@ai:tags=building,road.snapshot,sidewalk,frontage,obstacle,preview,edge.group,component,weld
# @AI:INVARIANT obstacle_edges[i] is owner edge id or -1 for node obstacle ; obstacle_nodes maps index -> nid
# @AI:INVARIANT snapshot treated immutable after capture ; filtered copies own new arrays, shared arrays never mutated
# @AI:INVARIANT listeners may read a retained snapshot on another thread while new publication occurs

const Frontage = preload("res://scripts/mesh/road/sidewalk_frontage.gd")
const SurfaceCapture = preload("res://scripts/building/road_surface_capture.gd")
const RoadSpatial = preload("res://scripts/building/road_spatial.gd")
const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")

# @AI:VAR limits: EPS shared ; PREVIEW_EDGE first virtual owner id (-2,-3..)
const EPS := Frontage.EPS
const PREVIEW_EDGE := -2


const SidewalkTopology = preload("res://scripts/building/util/sidewalk_topology.gd")
const SidewalkComponent = SidewalkTopology.Component


# @AI:SCHEMA BlockAccessCache: key:int ; spatial:FrontageIndex ; road_index:ObstacleIndex ; components:Array[SidewalkComponent]
class BlockAccessCache extends RefCounted:
	var key: int = 0
	var spatial: RoadSpatial.FrontageIndex
	var road_index: RoadSpatial.ObstacleIndex
	var components: Array[SidewalkComponent] = []


# @AI:SCHEMA AccessCache: spatial:FrontageIndex ; road_index:ObstacleIndex ; blocks:Dictionary[int,BlockAccessCache]
class AccessCache extends RefCounted:
	var spatial: RoadSpatial.FrontageIndex
	var road_index: RoadSpatial.ObstacleIndex
	var blocks: Dictionary[int, BlockAccessCache] = {}


# @AI:VAR captured road geometry: obstacles and sidewalk spans in publication order
var sidewalks: Array[Frontage.SidewalkSpan] = []
var obstacles: Array[PackedVector2Array] = []
var obstacle_bounds: Array[Rect2] = []
var obstacle_edges: PackedInt32Array = PackedInt32Array()
var obstacle_nodes: Dictionary[int, int] = {}
var sidewalk_panels: Dictionary[int, PackedVector3Array] = {}
var sidewalk_node_edges: Dictionary[int, PackedInt32Array] = {}

# Lazy topology belongs to the snapshot and is rebuilt for filtered copies.
var _topology: SidewalkTopology
var access_cache: AccessCache


# @AI:BLOCK tags=snapshot.capture,edge.capture,node.capture,obstacle.list
# @AI:WHY sort edge and node ids -> stable obstacle and span order independent of dictionary insertion
# @AI:FN <=sidewalk_frontage.gd:SidewalkSpan ; <=road_mesh_builder.gd:parts
# @AI:HAZARD requires all part rows to agree: call at end of committed mesh publication only
# Call at the end of a committed mesh publication, while all part rows agree.
static func capture(builder: RoadMeshBuilder) -> RoadSnapshot:
	var snapshot := RoadSnapshot.new()
	if builder == null or not builder.parts.ready:
		return snapshot
	# @AI:VAR outputs: obstacles and owners ; sidewalks and node panels per node id
	var obstacles: Array[PackedVector2Array] = []
	var obstacle_bounds: Array[Rect2] = []
	var obstacle_edges := PackedInt32Array()
	var obstacle_nodes: Dictionary[int, int] = {}
	var sidewalks: Array[Frontage.SidewalkSpan] = []
	var sidewalk_panels: Dictionary[int, PackedVector3Array] = {}
	var sidewalk_node_edges: Dictionary[int, PackedInt32Array] = {}
	var edge_ids := builder.parts.edge_parts.keys()
	edge_ids.sort()
	for eid: int in edge_ids:
		var row: Dictionary = builder.parts.edge_parts[eid]
		var obstacle_first := obstacles.size()
		var asphalt := SurfaceCapture.edge(row.get(MeshContext.LAYER_ASPHALT), false)
		obstacles.append_array(asphalt.obstacles)
		obstacle_bounds.append_array(asphalt.bounds)
		var first := sidewalks.size()
		var sidewalk := SurfaceCapture.edge(row.get(MeshContext.LAYER_SIDEWALK), true)
		sidewalks.append_array(SurfaceCapture.published_edge_spans(sidewalk, first, eid))
		obstacles.append_array(sidewalk.obstacles)
		obstacle_bounds.append_array(sidewalk.bounds)
		# @AI:WHY standalone sidewalk ribbon: mirror opposite side and dead-end caps walkable
		if builder.is_sidewalk_edge(eid) and first < sidewalks.size():
			var open_first := sidewalks.size()
			_add_open_sides(builder, eid, sidewalks, first)
			for index in range(open_first, sidewalks.size()):
				sidewalks[index].edge = eid
		for index in range(obstacle_first, obstacles.size()):
			obstacle_edges.append(eid)
	var node_ids := builder.parts.node_parts.keys()
	node_ids.sort()
	for nid: int in node_ids:
		var row: Dictionary = builder.parts.node_parts[nid]
		var obstacle_first := obstacles.size()
		var node_asphalt := SurfaceCapture.node(row.get(MeshContext.LAYER_ASPHALT))
		obstacles.append_array(node_asphalt.obstacles)
		obstacle_bounds.append_array(node_asphalt.bounds)
		var surface: SurfaceBuilder = row.get(MeshContext.LAYER_SIDEWALK)
		var edges := PackedInt32Array()
		# @AI:WHY junction face joins incident sidewalk edges only when node has no road asphalt
		if surface != null and node_asphalt.obstacles.is_empty() and builder._ctx.graph != null:
			for eid: int in builder._ctx.graph.junction_incident_edges(nid):
				if builder.is_sidewalk_edge(eid):
					edges.append(eid)
		var node_sidewalk := SurfaceCapture.node(surface, edges.size() >= 2)
		obstacles.append_array(node_sidewalk.obstacles)
		obstacle_bounds.append_array(node_sidewalk.bounds)
		if not node_sidewalk.top.is_empty():
			sidewalk_panels[nid] = node_sidewalk.top
			sidewalk_node_edges[nid] = edges
		for index in range(obstacle_first, obstacles.size()):
			obstacle_edges.append(-1)
			if sidewalk_panels.has(nid):
				obstacle_nodes[index] = nid
	snapshot.obstacles = obstacles
	snapshot.obstacle_bounds = obstacle_bounds
	snapshot.obstacle_edges = obstacle_edges
	snapshot.obstacle_nodes = obstacle_nodes
	snapshot.sidewalks = sidewalks
	snapshot.sidewalk_panels = sidewalk_panels
	snapshot.sidewalk_node_edges = sidewalk_node_edges
	return snapshot


# @AI:WHY unique negative owner per preview line -> opposite road sides never join
# Preview polylines may lie on opposite sides of a road. Give each its own
# temporary owner so only welded centerlines join their components.
static func preview_edges(lines: Array[PackedVector2Array]) -> PackedInt32Array:
	var result := PackedInt32Array()
	for index in lines.size():
		result.append(PREVIEW_EDGE - index)
	return result


# @AI:BLOCK tags=snapshot.filter,edge.exclude,panel.drop,span.rebase
# @AI:WHY excluded edges filtered out ; junction panel dropped with its last incident sidewalk
# @AI:HAZARD rebase copies only: active background solve may still read unfiltered snapshot
# Copy without the excluded road edges. Junction panels go away with their last
# incident sidewalk; the lazy caches are rebuilt on the new snapshot.
func without_edges(excluded: PackedInt32Array) -> RoadSnapshot:
	var result := RoadSnapshot.new()
	if excluded.is_empty():
		result.sidewalks = sidewalks
		result.obstacles = obstacles
		result.obstacle_bounds = obstacle_bounds
		result.obstacle_edges = obstacle_edges
		result.obstacle_nodes = obstacle_nodes
		result.sidewalk_panels = sidewalk_panels
		result.sidewalk_node_edges = sidewalk_node_edges
		return result
	# @AI:VAR drop: excluded edge ids ; kept_*: filtered parallel arrays ; panels/incident: node panels kept
	var drop: Dictionary[int, bool] = {}
	for eid: int in excluded:
		drop[eid] = true
	var kept_obstacles: Array[PackedVector2Array] = []
	var kept_bounds: Array[Rect2] = []
	var kept_owners := PackedInt32Array()
	# A junction patch goes away with its last incident sidewalk. Keeping it
	# would force a regenerated block to route around its own old crossings.
	var panels: Dictionary[int, PackedVector3Array] = {}
	for nid: int in sidewalk_panels:
		panels[nid] = sidewalk_panels[nid]
	var incident: Dictionary[int, PackedInt32Array] = {}
	for nid: int in sidewalk_node_edges:
		var remaining := PackedInt32Array()
		for eid: int in sidewalk_node_edges[nid]:
			if not drop.has(eid):
				remaining.append(eid)
		if remaining.is_empty():
			panels.erase(nid)
		else:
			incident[nid] = remaining
	var nodes: Dictionary[int, int] = {}
	for index in obstacles.size():
		var owner := obstacle_edges[index] if index < obstacle_edges.size() else -1
		if drop.has(owner):
			continue
		if obstacle_nodes.has(index):
			var nid: int = obstacle_nodes[index]
			if not panels.has(nid):
				continue
			nodes[kept_obstacles.size()] = nid
		kept_obstacles.append(obstacles[index])
		kept_bounds.append(obstacle_bounds[index] if index < obstacle_bounds.size() else Geometry.polygon_bounds(obstacles[index]))
		kept_owners.append(owner)
	var kept_sidewalks: Array[Frontage.SidewalkSpan] = []
	var skipped := 0
	var remapped: Dictionary[Frontage.SidewalkSpan, Frontage.SidewalkSpan] = {}
	for span: Frontage.SidewalkSpan in sidewalks:
		if drop.has(span.edge):
			skipped += 1
		elif skipped == 0:
			kept_sidewalks.append(span)
		else:
			# Runs belong to one edge. Rebase copies only, since an active
			# background solve can still be reading the unfiltered snapshot.
			var copy := Frontage.SidewalkSpan.new(span.inner_a, span.inner_b, span.outer_b, span.outer_a)
			copy.edge = span.edge
			copy.before = span.before
			copy.after = span.after
			copy.run_first = span.run_first - skipped
			copy.run_last = span.run_last - skipped
			copy.is_cap = span.is_cap
			if span.source_span != null:
				copy.source_span = remapped.get(span.source_span, span.source_span)
			else:
				remapped[span] = copy
			kept_sidewalks.append(copy)
	result.sidewalk_panels = panels
	result.sidewalk_node_edges = incident
	result.obstacle_nodes = nodes
	result.obstacles = kept_obstacles
	result.obstacle_bounds = kept_bounds
	result.obstacle_edges = kept_owners
	result.sidewalks = kept_sidewalks
	return result


# @AI:WHY virtual walk lines become two opposing spans plus offset obstacle polygons per segment
# @AI:HAZARD owner -1 skips line entirely ; segments shorter than EPS ignored
# Virtual sidewalk spans for generated walk lines. Owners are an edge id or -1 to skip.
func with_networks(lines: Array[PackedVector2Array], width: float, owners: PackedInt32Array) -> RoadSnapshot:
	var result := RoadSnapshot.new()
	result.sidewalk_panels = sidewalk_panels
	result.sidewalk_node_edges = sidewalk_node_edges
	result.obstacle_nodes = obstacle_nodes
	# @AI:VAR output: copies of base arrays with virtual spans and obstacles appended
	var added_obstacles: Array[PackedVector2Array] = []
	added_obstacles.assign(obstacles)
	var added_bounds: Array[Rect2] = []
	added_bounds.assign(obstacle_bounds)
	var added_owners := obstacle_edges.duplicate()
	var added_sidewalks: Array[Frontage.SidewalkSpan] = []
	added_sidewalks.assign(sidewalks)
	var half := width * 0.5
	for line_index in lines.size():
		var line: PackedVector2Array = lines[line_index]
		if line.size() < 2:
			continue
		var line_owner := owners[line_index] if line_index < owners.size() else -1
		if line_owner == -1:
			continue
		for index in range(line.size() - 1):
			var a := line[index]
			var b := line[index + 1]
			var delta := b - a
			if delta.length() <= EPS:
				continue
			var side := delta.normalized().orthogonal() * half
			var a1 := Vector3(a.x - side.x, 0.0, a.y - side.y)
			var b1 := Vector3(b.x - side.x, 0.0, b.y - side.y)
			var a2 := Vector3(a.x + side.x, 0.0, a.y + side.y)
			var b2 := Vector3(b.x + side.x, 0.0, b.y + side.y)
			var left := Frontage.SidewalkSpan.new(a1, b1, b2, a2)
			left.edge = line_owner
			added_sidewalks.append(left)
			var right := Frontage.SidewalkSpan.new(a2, b2, b1, a1)
			right.edge = line_owner
			added_sidewalks.append(right)
			for polygon: PackedVector2Array in Geometry2D.offset_polyline(PackedVector2Array([a, b]), half, Geometry2D.JOIN_MITER, Geometry2D.END_BUTT):
				if polygon.size() >= 3 and Frontage._area(polygon) > Frontage.AREA_EPS:
					added_obstacles.append(polygon)
					added_bounds.append(Geometry.polygon_bounds(polygon))
					added_owners.append(line_owner)
		_add_preview_cap(added_sidewalks, line[0], line[0] - line[1], width, line_owner)
		_add_preview_cap(added_sidewalks, line[line.size() - 1], line[line.size() - 1] - line[line.size() - 2], width, line_owner)
	result.obstacles = added_obstacles
	result.obstacle_bounds = added_bounds
	result.obstacle_edges = added_owners
	result.sidewalks = added_sidewalks
	return result


func sidewalk_components(edges: PackedInt32Array, width: float) -> Array[SidewalkComponent]:
	return _sidewalk_topology().sidewalk_components(edges, width)


func block_paths(edges: PackedInt32Array, width: float) -> Array[PackedVector2Array]:
	return _sidewalk_topology().block_paths(edges, width)


func _sidewalk_topology() -> SidewalkTopology:
	if _topology == null:
		_topology = SidewalkTopology.new(sidewalks, sidewalk_panels, sidewalk_node_edges)
	return _topology


# @AI:WHY mirror opposite side per run and cap open dead ends -> whole ribbon walkable
# A standalone sidewalk is one walkable ribbon. Its other side and open end
# caps can be entered; the footprint is recorded once.
static func _add_open_sides(builder: RoadMeshBuilder, eid: int, spans: Array[Frontage.SidewalkSpan], first: int) -> void:
	var last := spans.size() - 1
	# @AI:VAR opposite: mirrored run spans flushed per run end
	var opposite: Array[Frontage.SidewalkSpan] = []
	for i in range(first, last + 1):
		var q := spans[i]
		var mirror := Frontage.SidewalkSpan.new(q.outer_a, q.outer_b, q.inner_b, q.inner_a)
		mirror.source_span = q
		opposite.append(mirror)
		if i == q.run_last:
			Frontage._index_run(opposite, spans)
			opposite.clear()
	var start := spans[first]
	var end := spans[last]
	if builder.is_sidewalk_dead_end(eid, false):
		_add_cap(spans, start.inner_a, start.outer_a, start.inner_b, start.outer_b, start)
	if builder.is_sidewalk_dead_end(eid, true):
		_add_cap(spans, end.inner_b, end.outer_b, end.inner_a, end.outer_a, end)


# @AI:HAZARD zero-length end edge skipped -> never appends degenerate cap span
static func _add_cap(spans: Array[Frontage.SidewalkSpan], a: Vector3, b: Vector3, next_a: Vector3,
		next_b: Vector3, source: Frontage.SidewalkSpan) -> void:
	# The first tessellation interval is arbitrary. Use the inward normal and
	# the usable width of the end face, independent of the sampling density.
	var along := Frontage._xz(b - a)
	if along.length() <= EPS:
		return
	var inward := along.orthogonal()
	if inward.dot(Frontage._xz(next_a + next_b - a - b)) < 0.0:
		inward = -inward
	var depth := Vector3(inward.x, 0, inward.y)
	var cap := Frontage.SidewalkSpan.new(a + depth, b + depth, b, a)
	cap.source_span = source
	cap.is_cap = true
	cap.run_first = spans.size()
	cap.run_last = spans.size()
	spans.append(cap)


# @AI:WHY virtual end cap span at line start/end -> preview line behaves like sidewalk ribbon
static func _add_preview_cap(spans: Array[Frontage.SidewalkSpan], point: Vector2, outward: Vector2, width: float, owner: int) -> void:
	if outward.length() <= EPS:
		return
	var direction := outward.normalized()
	var half := width * 0.5
	var across := direction.orthogonal() * half
	var c1 := point - across
	var c2 := point + across
	var inward := -direction * half
	var cap := Frontage.SidewalkSpan.new(
		Vector3(c1.x + inward.x, 0.0, c1.y + inward.y),
		Vector3(c2.x + inward.x, 0.0, c2.y + inward.y),
		Vector3(c2.x, 0.0, c2.y),
		Vector3(c1.x, 0.0, c1.y)
	)
	cap.edge = owner
	spans.append(cap)
