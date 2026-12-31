extends RefCounted
## Main-thread cache of frontage extracted from published road mesh surfaces.

const Frontage = preload("res://scripts/mesh/road/sidewalk_frontage.gd")
const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")
const SURFACE_CACHE_LIMIT := 1024


# @AI:SCHEMA edge surface cache record: source:WeakRef ; walkable:bool ; obstacles ; spans ; first ; last ; published
# @AI:WHY WeakRef + instance id key -> cache dies with SurfaceBuilder without leaking ; published copy immutable
class EdgeSurface extends RefCounted:
	var source: WeakRef
	var walkable := false
	var obstacles: Array[PackedVector2Array] = []
	var bounds: Array[Rect2] = []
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
	var bounds: Array[Rect2] = []
	var top := PackedVector3Array()


# @AI:VAR surface capture caches: keyed by SurfaceBuilder instance id
static var _edge_surface_cache: Dictionary[int, EdgeSurface] = {}
static var _node_surface_cache: Dictionary[int, NodeSurface] = {}

# @AI:WHY WeakRef + instance id key -> reuse capture across refreshes, evict oldest over limit
# SurfaceBuilder instances stay alive across refreshes when their road part did not rebuild.
static func edge(surface: SurfaceBuilder, walkable: bool) -> EdgeSurface:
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
	_collect_bounds(record.obstacles, record.bounds)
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
static func node(surface: SurfaceBuilder, capture_top := false) -> NodeSurface:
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
	_collect_bounds(record.obstacles, record.bounds)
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


# @AI:WHY build fresh published copies with absolute run indices on first request, then reuse
# A retained snapshot may be read on another thread while a new one is published.
static func published_edge_spans(record: EdgeSurface, first: int, eid: int) -> Array[Frontage.SidewalkSpan]:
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


static func _collect_bounds(polygons: Array[PackedVector2Array], bounds: Array[Rect2]) -> void:
	for polygon in polygons:
		bounds.append(Geometry.polygon_bounds(polygon))
