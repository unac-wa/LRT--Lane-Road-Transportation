extends RefCounted

const Frontage = preload("res://scripts/mesh/road/sidewalk_frontage.gd")

const INV_WELD_STEP := 100.0
const JOIN_TOLERANCE_SQUARED := 0.05 * 0.05


class Component extends RefCounted:
	var edges := PackedInt32Array()
	var spans: Array[Frontage.SidewalkSpan] = []
	var candidates := PackedVector2Array()


class EdgeSpans extends RefCounted:
	var rank: int
	var spans: Array[Frontage.SidewalkSpan] = []


class CandidateSet extends RefCounted:
	var points: Dictionary[Vector2, bool] = {}


# Store prepends in reverse order so extending a chain does not copy it.
class PathChain extends RefCounted:
	var front := PackedVector2Array()
	var back := PackedVector2Array()

	func _init(a: Vector2, b: Vector2) -> void:
		front.append(a)
		back.append(b)

	func extend(a: Vector2, b: Vector2) -> bool:
		if back[-1].distance_squared_to(a) <= JOIN_TOLERANCE_SQUARED:
			back.append(b)
		elif back[-1].distance_squared_to(b) <= JOIN_TOLERANCE_SQUARED:
			back.append(a)
		elif front[-1].distance_squared_to(b) <= JOIN_TOLERANCE_SQUARED:
			front.append(a)
		elif front[-1].distance_squared_to(a) <= JOIN_TOLERANCE_SQUARED:
			front.append(b)
		else:
			return false
		return true

	func points() -> PackedVector2Array:
		front.reverse()
		front.append_array(back)
		return front


var _by_edge: Dictionary[int, EdgeSpans] = {}
var _panel_nodes: Array[int]
var _panel_ids: Array[int]
var _incident: Dictionary[int, PackedInt32Array]


func _init(spans: Array[Frontage.SidewalkSpan], panels: Dictionary[int, PackedVector3Array],
		incident: Dictionary[int, PackedInt32Array]) -> void:
	_panel_nodes = panels.keys()
	_incident = incident
	for span in spans:
		var group: EdgeSpans = _by_edge.get(span.edge)
		if group == null:
			group = EdgeSpans.new()
			group.rank = _by_edge.size()
			_by_edge[span.edge] = group
		group.spans.append(span)


# Weld block-owned sidewalk centerlines and join trimmed approaches at panels.
func sidewalk_components(edges: PackedInt32Array, width: float) -> Array[Component]:
	var owned: Dictionary[int, bool] = {}
	for eid: int in edges:
		owned[eid] = true
	# @AI:VAR union: key_index weld key -> node ; parent union-find ; spans_by_edge owned spans ; min_side_width
	var key_index: Dictionary[int, int] = {}
	var parent := PackedInt32Array()
	var spans_by_edge: Dictionary[int, EdgeSpans] = {}
	var min_side_width := width * 0.75
	for eid: int in _owned_edges(owned):
		var edge_spans: EdgeSpans = _by_edge[eid]
		spans_by_edge[eid] = edge_spans
		for span: Frontage.SidewalkSpan in edge_spans.spans:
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
	for node in _panel_nodes:
		var first := -1
		for eid: int in _incident.get(node, PackedInt32Array()):
			if not spans_by_edge.has(eid):
				continue
			var index := _edge_root(parent, key_index, spans_by_edge[eid].spans, min_side_width)
			if index < 0:
				continue
			if first < 0:
				first = index
			else:
				parent[index] = first
	var components: Dictionary[int, Component] = {}
	var seen_candidates: Dictionary[int, CandidateSet] = {}
	for eid: int in spans_by_edge:
		var root := _edge_root(parent, key_index, spans_by_edge[eid].spans, min_side_width)
		if root < 0:
			continue
		var component: Component = components.get(root)
		if component == null:
			component = Component.new()
			components[root] = component
			seen_candidates[root] = CandidateSet.new()
		component.edges.append(eid)
		var seen: Dictionary[Vector2, bool] = seen_candidates[root].points
		for span: Frontage.SidewalkSpan in spans_by_edge[eid].spans:
			component.spans.append(span)
			var middle := _outer_midpoint(span)
			if not seen.has(middle):
				seen[middle] = true
				component.candidates.append(middle)
	var result: Array[Component] = []
	for component: Component in components.values():
		result.append(component)
	return result


# Merge unique centerline segments in publication order.
func block_paths(edges: PackedInt32Array, width: float) -> Array[PackedVector2Array]:
	var owned: Dictionary[int, bool] = {}
	for eid in edges:
		owned[eid] = true
	var seen: Dictionary[Vector4i, bool] = {}
	var chains: Array[PathChain] = []
	for eid in _owned_edges(owned):
		for span in _by_edge[eid].spans:
			if not _is_side_span(span, width):
				continue
			var a := _center_a(span)
			var b := _center_b(span)
			if a.distance_to(b) <= Frontage.EPS:
				continue
			var key := _segment_key(a, b)
			if seen.has(key):
				continue
			seen[key] = true
			var merged := false
			for chain in chains:
				if chain.extend(a, b):
					merged = true
					break
			if not merged:
				chains.append(PathChain.new(a, b))
	var paths: Array[PackedVector2Array] = []
	for chain in chains:
		paths.append(chain.points())
	return paths


func _owned_edges(owned: Dictionary[int, bool]) -> Array[int]:
	var result: Array[int] = []
	for eid in owned:
		if _by_edge.has(eid):
			result.append(eid)
	result.sort_custom(func(a: int, b: int) -> bool: return _by_edge[a].rank < _by_edge[b].rank)
	return result


# @AI:WHY root of first valid side span of this edge ; -1 when edge only has caps or slivers
static func _edge_root(parent: PackedInt32Array, key_index: Dictionary[int, int], spans: Array[Frontage.SidewalkSpan],
		min_side_width: float) -> int:
	for span: Frontage.SidewalkSpan in spans:
		if (span.inner_a_xz - span.outer_a_xz).length() <= min_side_width:
			continue
		var key := _weld_key((span.inner_a_xz + span.outer_a_xz) * 0.5)
		var index: int = key_index[key]
		var root := index
		while parent[root] != root:
			parent[root] = parent[parent[root]]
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
