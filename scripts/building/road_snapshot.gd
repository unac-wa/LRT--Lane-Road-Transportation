class_name RoadSnapshot
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.road_snapshot|deps=sidewalk_frontage.gd,road_spatial.gd,geometry2d_util.gd|callers=building_roads.gd,building_access.gd,pedestrian_graph.gd|risk=4
#@ai:tags=building,road.snapshot,sidewalk,frontage,obstacle,preview,edge.group,component,weld
# @AI:INVARIANT obstacle_edges[i] is owner edge id or -1 for node obstacle ; obstacle_nodes maps index -> nid
# @AI:INVARIANT snapshot treated immutable after capture ; filtered copies own new arrays, shared arrays never mutated
# @AI:INVARIANT listeners may read a retained snapshot on another thread while new publication occurs

const Frontage = preload("res://scripts/mesh/road/sidewalk_frontage.gd")
const RoadSpatial = preload("res://scripts/building/road_spatial.gd")
const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")

# @AI:VAR limits: EPS shared ; PREVIEW_EDGE first virtual owner id (-2,-3..) ; INV_WELD_STEP per metre ; cache cap
const EPS := Frontage.EPS
const PREVIEW_EDGE := -2
const INV_WELD_STEP := 100.0
const SURFACE_CACHE_LIMIT := 1024


# @AI:SCHEMA SidewalkComponent: edges:PackedInt32Array ; spans:Array[SidewalkSpan] ; candidates:PackedVector2Array
# @AI:WHY component = welded sidewalk cluster ; candidates = distinct outer midpoints for entry links
class SidewalkComponent extends RefCounted:
	var edges: PackedInt32Array = PackedInt32Array()
	var spans: Array[Frontage.SidewalkSpan] = []
	var candidates: PackedVector2Array = PackedVector2Array()


# @AI:SCHEMA EdgeGroups: order:PackedInt32Array ; spans:Dictionary[int,Array] ; rank:Dictionary[int,int]
# @AI:WHY cached grouping of spans per edge in first-occurrence order
class EdgeGroups extends RefCounted:
	var order: PackedInt32Array = PackedInt32Array()
	# @AI:SCHEMA spans: edge:int -> Array[Frontage.SidewalkSpan]
	var spans: Dictionary[int, Array] = {}
	var rank: Dictionary[int, int] = {}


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


# @AI:SCHEMA edge surface cache record: source:WeakRef ; walkable:bool ; obstacles ; spans ; first ; last ; published
# @AI:WHY WeakRef + instance id key -> cache dies with SurfaceBuilder without leaking ; published copy immutable
class EdgeSurface extends RefCounted:
	var source: WeakRef
	var walkable := false
	var obstacles: Array[PackedVector2Array] = []
	var spans: Array[Frontage.SidewalkSpan] = []
	var first := PackedInt32Array()
	var last := PackedInt32Array()
	var published: Array[Frontage.SidewalkSpan] = []
	var published_first := -1
	var published_edge := -1


# @AI:SCHEMA node surface cache record: source:WeakRef ; capture_top:bool ; obstacles ; top
class NodeSurface extends RefCounted:
	var source: WeakRef
	var capture_top := false
	var obstacles: Array[PackedVector2Array] = []
	var top := PackedVector3Array()


# @AI:VAR surface capture caches: keyed by SurfaceBuilder instance id
static var _edge_surface_cache: Dictionary[int, EdgeSurface] = {}
static var _node_surface_cache: Dictionary[int, NodeSurface] = {}

# @AI:VAR captured road geometry: obstacles and sidewalk spans in publication order
var sidewalks: Array[Frontage.SidewalkSpan] = []
var obstacles: Array[PackedVector2Array] = []
var obstacle_bounds: Array[Rect2] = []
var obstacle_edges: PackedInt32Array = PackedInt32Array()
var obstacle_nodes: Dictionary[int, int] = {}
var sidewalk_panels: Dictionary[int, PackedVector3Array] = {}
var sidewalk_node_edges: Dictionary[int, PackedInt32Array] = {}

# @AI:VAR lazy caches: edge_groups: EdgeGroups ; access_cache: AccessCache
var edge_groups: EdgeGroups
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
		var asphalt := _captured_edge_surface(row.get(MeshContext.LAYER_ASPHALT), false)
		for polygon: PackedVector2Array in asphalt.obstacles:
			obstacles.append(polygon)
		var first := sidewalks.size()
		var sidewalk := _captured_edge_surface(row.get(MeshContext.LAYER_SIDEWALK), true)
		sidewalks.append_array(_published_edge_spans(sidewalk, first, eid))
		for polygon: PackedVector2Array in sidewalk.obstacles:
			obstacles.append(polygon)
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
		var node_asphalt := _captured_node_surface(row.get(MeshContext.LAYER_ASPHALT))
		for polygon: PackedVector2Array in node_asphalt.obstacles:
			obstacles.append(polygon)
		var surface: SurfaceBuilder = row.get(MeshContext.LAYER_SIDEWALK)
		var edges := PackedInt32Array()
		# @AI:WHY junction face joins incident sidewalk edges only when node has no road asphalt
		if surface != null and node_asphalt.obstacles.is_empty() and builder._ctx.graph != null:
			for eid: int in builder._ctx.graph.junction_incident_edges(nid):
				if builder.is_sidewalk_edge(eid):
					edges.append(eid)
		var node_sidewalk := _captured_node_surface(surface, edges.size() >= 2)
		for polygon: PackedVector2Array in node_sidewalk.obstacles:
			obstacles.append(polygon)
		if not node_sidewalk.top.is_empty():
			sidewalk_panels[nid] = node_sidewalk.top
			sidewalk_node_edges[nid] = edges
		for index in range(obstacle_first, obstacles.size()):
			obstacle_edges.append(-1)
			if sidewalk_panels.has(nid):
				obstacle_nodes[index] = nid
	# @AI:WHY bounds parallel to obstacles -> obstacle index and near filters skip polygon scans
	var obstacle_bounds: Array[Rect2] = []
	for polygon: PackedVector2Array in obstacles:
		obstacle_bounds.append(Geometry.polygon_bounds(polygon))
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


# @AI:WHY cached grouping reused by components, paths and street copies
# Sidewalk spans grouped by owning edge in first-occurrence order. Shared by
# components, paths and street copies; copies erase the cache when they rewrite spans.
func get_edge_groups() -> EdgeGroups:
	if edge_groups != null:
		return edge_groups
	var groups := EdgeGroups.new()
	for span: Frontage.SidewalkSpan in sidewalks:
		if not groups.spans.has(span.edge):
			groups.spans[span.edge] = []
			groups.rank[span.edge] = groups.order.size()
			groups.order.append(span.edge)
		var owned: Array = groups.spans[span.edge]
		owned.append(span)
	edge_groups = groups
	return groups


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


# @AI:BLOCK tags=component.union,edge.root,panel.join
# @AI:WHY union-find over welded centreline keys ; junction panels join trimmed arms like PedestrianGraph
# @AI:HAZARD spans thinner than min_side_width are caps or slivers and skipped
# Connected components of block-owned sidewalk edges, keyed by welded centreline points.
func sidewalk_components(edges: PackedInt32Array, width: float) -> Array[SidewalkComponent]:
	var owned: Dictionary[int, bool] = {}
	for eid: int in edges:
		owned[eid] = true
	# @AI:VAR union: key_index weld key -> node ; parent union-find ; spans_by_edge owned spans ; min_side_width
	var key_index: Dictionary[int, int] = {}
	var parent := PackedInt32Array()
	var spans_by_edge: Dictionary[int, Array] = {}
	var groups := get_edge_groups()
	var min_side_width := width * 0.75
	for eid: int in _owned_edges(groups, owned):
		var owned_spans: Array = groups.spans[eid]
		spans_by_edge[eid] = owned_spans
		for span: Frontage.SidewalkSpan in owned_spans:
			if (span.inner_a_xz - span.outer_a_xz).length() <= min_side_width:
				continue
			var key_a := _weld_key((span.inner_a_xz + span.outer_a_xz) * 0.5)
			var key_b := _weld_key((span.inner_b_xz + span.outer_b_xz) * 0.5)
			var index_a: int = key_index.get(key_a, -1)
			if index_a < 0:
				index_a = parent.size()
				key_index[key_a] = index_a
				parent.append(index_a)
			var index_b: int = key_index.get(key_b, -1)
			if index_b < 0:
				index_b = parent.size()
				key_index[key_b] = index_b
				parent.append(index_b)
			var root_a := index_a
			while parent[root_a] != root_a:
				parent[root_a] = parent[parent[root_a]]
				root_a = parent[root_a]
			var root_b := index_b
			while parent[root_b] != root_b:
				parent[root_b] = parent[parent[root_b]]
				root_b = parent[root_b]
			if root_a != root_b:
				parent[root_b] = root_a
	if spans_by_edge.is_empty():
		return []
	# Trimmed arms no longer share an end point. A published pedestrian
	# junction face joins these arms, just as it does in PedestrianGraph.
	var panels := sidewalk_panels
	var incident := sidewalk_node_edges
	for node: int in panels:
		var first := -1
		for eid: int in incident.get(node, PackedInt32Array()):
			if not spans_by_edge.has(eid):
				continue
			var index := _edge_root(parent, key_index, spans_by_edge[eid], min_side_width)
			if index < 0:
				continue
			if first < 0:
				first = index
			else:
				parent[index] = first
	var components: Dictionary[int, SidewalkComponent] = {}
	var seen_candidates: Dictionary[int, Dictionary] = {}
	for eid: int in spans_by_edge:
		var root := _edge_root(parent, key_index, spans_by_edge[eid], min_side_width)
		if root < 0:
			continue
		var component: SidewalkComponent = components.get(root)
		if component == null:
			component = SidewalkComponent.new()
			components[root] = component
			seen_candidates[root] = {}
		component.edges.append(eid)
		var seen: Dictionary = seen_candidates[root]
		for span: Frontage.SidewalkSpan in spans_by_edge[eid]:
			component.spans.append(span)
			var middle := _outer_midpoint(span)
			if not seen.has(middle):
				seen[middle] = true
				component.candidates.append(middle)
	var result: Array[SidewalkComponent] = []
	for component: SidewalkComponent in components.values():
		result.append(component)
	return result


# @AI:WHY merge span centreline segments into polylines with 0.05 m endpoint tolerance
# @AI:WHY segment key order-independent -> duplicate spans seen once
# Centreline polylines of block-owned sidewalk edges, merged from published spans.
func block_paths(edges: PackedInt32Array, width: float) -> Array[PackedVector2Array]:
	var owned: Dictionary[int, bool] = {}
	for eid: int in edges:
		owned[eid] = true
	# @AI:VAR seen: welded segment keys ; chains: merged polylines
	var seen: Dictionary[Vector4i, bool] = {}
	var chains: Array[PackedVector2Array] = []
	var groups := get_edge_groups()
	for eid: int in _owned_edges(groups, owned):
		for span: Frontage.SidewalkSpan in groups.spans[eid]:
			if not _is_side_span(span, width):
				continue
			var a := _center_a(span)
			var b := _center_b(span)
			if a.distance_to(b) <= EPS:
				continue
			var key := _segment_key(a, b)
			if seen.has(key):
				continue
			seen[key] = true
			var merged := false
			for index in chains.size():
				var chain := chains[index]
				if chain[chain.size() - 1].distance_to(a) <= 0.05:
					chain.append(b)
					chains[index] = chain
					merged = true
					break
				if chain[chain.size() - 1].distance_to(b) <= 0.05:
					chain.append(a)
					chains[index] = chain
					merged = true
					break
				if chain[0].distance_to(b) <= 0.05:
					var grown_back := PackedVector2Array([a])
					grown_back.append_array(chain)
					chains[index] = grown_back
					merged = true
					break
				if chain[0].distance_to(a) <= 0.05:
					var grown_front := PackedVector2Array([b])
					grown_front.append_array(chain)
					chains[index] = grown_front
					merged = true
					break
			if not merged:
				chains.append(PackedVector2Array([a, b]))
	return chains


# @AI:WHY build fresh published copies with absolute run indices on first request, then reuse
# A retained snapshot may be read on another thread while a new one is published.
static func _published_edge_spans(record: EdgeSurface, first: int, eid: int) -> Array[Frontage.SidewalkSpan]:
	if record.published_first == first and record.published_edge == eid:
		return record.published
	var published: Array[Frontage.SidewalkSpan] = []
	for index in record.spans.size():
		var source: Frontage.SidewalkSpan = record.spans[index]
		var span := Frontage.SidewalkSpan.new(source.inner_a, source.inner_b, source.outer_b, source.outer_a)
		span.before = source.before
		span.after = source.after
		span.run_first = first + record.first[index]
		span.run_last = first + record.last[index]
		span.edge = eid
		published.append(span)
	record.published = published
	record.published_first = first
	record.published_edge = eid
	return published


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


# @AI:WHY WeakRef + instance id key -> reuse capture across refreshes, evict oldest over limit
# SurfaceBuilder instances stay alive across refreshes when their road part did not rebuild.
static func _captured_edge_surface(surface: SurfaceBuilder, walkable: bool) -> EdgeSurface:
	if surface == null:
		return EdgeSurface.new()
	var id := surface.get_instance_id()
	var cached: EdgeSurface = _edge_surface_cache.get(id)
	if cached != null and cached.source.get_ref() == surface and cached.walkable == walkable:
		return cached
	var record := EdgeSurface.new()
	record.source = weakref(surface)
	record.walkable = walkable
	Frontage._capture_edge(surface, record.obstacles, record.spans, walkable, true)
	record.first.resize(record.spans.size())
	record.last.resize(record.spans.size())
	for index in record.spans.size():
		record.first[index] = record.spans[index].run_first
		record.last[index] = record.spans[index].run_last
	_edge_surface_cache[id] = record
	if _edge_surface_cache.size() > SURFACE_CACHE_LIMIT:
		_edge_surface_cache.erase(_edge_surface_cache.keys()[0])
	return record


# @AI:WHY same cache pattern as edge surface, keyed also by capture_top flag
static func _captured_node_surface(surface: SurfaceBuilder, capture_top := false) -> NodeSurface:
	if surface == null:
		return NodeSurface.new()
	var id := surface.get_instance_id()
	var cached: NodeSurface = _node_surface_cache.get(id)
	if cached != null and cached.source.get_ref() == surface and cached.capture_top == capture_top:
		return cached
	var record := NodeSurface.new()
	record.source = weakref(surface)
	record.capture_top = capture_top
	record.top = _capture_node(surface, record.obstacles, capture_top)
	_node_surface_cache[id] = record
	if _node_surface_cache.size() > SURFACE_CACHE_LIMIT:
		_node_surface_cache.erase(_node_surface_cache.keys()[0])
	return record


# @AI:WHY upward faces (normal.y > 0.5) become obstacles ; capture_top also collects non-degenerate panels
static func _capture_node(surface: SurfaceBuilder, obstacles: Array[PackedVector2Array],
		capture_top: bool) -> PackedVector3Array:
	if surface == null:
		return PackedVector3Array()
	var vertices := surface._verts
	var normals := surface._normals
	var top := PackedVector3Array()
	for index in range(0, vertices.size(), 3):
		if normals[index].y > 0.5:
			var a := vertices[index]
			var b := vertices[index + 1]
			var c := vertices[index + 2]
			Frontage._append_triangle(obstacles, a, b, c)
			if capture_top and Frontage._area(PackedVector2Array([Frontage._xz(a), Frontage._xz(b), Frontage._xz(c)])) > Frontage.AREA_EPS:
				top.append(a)
				top.append(b)
				top.append(c)
	return top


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


# @AI:WHY owned-only order: block scans must not walk every edge on the map
static func _owned_edges(groups: EdgeGroups, owned: Dictionary[int, bool]) -> Array[int]:
	var result: Array[int] = []
	for eid: int in owned:
		if groups.spans.has(eid):
			result.append(eid)
	result.sort_custom(func(a: int, b: int) -> bool:
		return groups.rank[a] < groups.rank[b]
	)
	return result


# @AI:WHY root of first valid side span of this edge ; -1 when edge only has caps or slivers
static func _edge_root(parent: PackedInt32Array, key_index: Dictionary[int, int], spans: Array,
		min_side_width: float) -> int:
	for span: Frontage.SidewalkSpan in spans:
		if (span.inner_a_xz - span.outer_a_xz).length() <= min_side_width:
			continue
		var key := _weld_key((span.inner_a_xz + span.outer_a_xz) * 0.5)
		var index: int = key_index[key]
		var root := index
		while parent[root] != root:
			root = parent[root]
		return root
	return -1


# @AI:WHY quantize to centimetres -> endpoints within rounding weld together
static func _weld(point: Vector2) -> Vector2i:
	return Vector2i(roundi(point.x * INV_WELD_STEP), roundi(point.y * INV_WELD_STEP))


# @AI:WHY pack quantized x and y into one int key
static func _weld_key(point: Vector2) -> int:
	return (roundi(point.x * INV_WELD_STEP) << 32) ^ (roundi(point.y * INV_WELD_STEP) & 0xFFFFFFFF)


# @AI:WHY width test distinguishes side spans from caps
static func _is_side_span(span: Frontage.SidewalkSpan, width: float) -> bool:
	return (span.inner_a_xz - span.outer_a_xz).length() > width * 0.75


# @AI:WHY midpoints of inner and outer edges = centreline endpoints
static func _center_a(span: Frontage.SidewalkSpan) -> Vector2:
	return (span.inner_a_xz + span.outer_a_xz) * 0.5


static func _center_b(span: Frontage.SidewalkSpan) -> Vector2:
	return (span.inner_b_xz + span.outer_b_xz) * 0.5


# @AI:WHY outer edge midpoint -> candidate street entry point
static func _outer_midpoint(span: Frontage.SidewalkSpan) -> Vector2:
	return (span.outer_a_xz + span.outer_b_xz) * 0.5


# @AI:WHY canonical direction -> segment key independent of span orientation
static func _segment_key(a: Vector2, b: Vector2) -> Vector4i:
	var ka := _weld(a)
	var kb := _weld(b)
	if ka.x > kb.x or (ka.x == kb.x and ka.y > kb.y):
		return Vector4i(kb.x, kb.y, ka.x, ka.y)
	return Vector4i(ka.x, ka.y, kb.x, kb.y)
