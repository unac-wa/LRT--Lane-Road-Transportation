extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.sidewalks|deps=road_graph.gd,road_defaults.gd,road_edge.gd|callers=building_tool.gd|risk=3
#@ai:tags=building,sidewalk,write,erase,edge,weld

const WELD_STEP := 0.01
const MIN_SEGMENT := 0.05


class WriteResult extends RefCounted:
	var edges: PackedInt32Array = PackedInt32Array()
	var line_edges: PackedInt32Array = PackedInt32Array()


# @AI:FN <=building_tool._confirm ; =>building_plan.gd:PlanState.block.sidewalk_edges
# Writes generated walk polylines as main-program SIDEWALK edges, welded at shared points.
# @AI:WHY line_edges parallel to lines -> first edge id per line, -1 when line skipped
static func write(graph: RoadGraph, lines: Array[PackedVector2Array], width: float) -> WriteResult:
	var result := WriteResult.new()
	if graph == null or not is_finite(width) or width <= 0.0:
		return result
	var defaults := RoadDefaults.new()
	defaults.width = width
	var node_of: Dictionary[Vector2i, int] = {}
	for line: PackedVector2Array in lines:
		var first_edge := -1
		if line.size() >= 2:
			var previous := -1
			for point: Vector2 in line:
				if not point.is_finite():
					previous = -1
					continue
				var key := _key(point)
				if not node_of.has(key):
					node_of[key] = graph.add_node(Vector3(point.x, 0.0, point.y), 0.0)
				var nid: int = node_of[key]
				if previous != -1 and previous != nid and _length(graph, previous, nid) >= MIN_SEGMENT:
					var eid := graph.add_edge(previous, nid, defaults, null, RoadEdge.Kind.SIDEWALK)
					if eid >= 0:
						result.edges.append(eid)
						if first_edge < 0:
							first_edge = eid
				previous = nid
		result.line_edges.append(first_edge)
	graph.explode_pending_junctions()
	return result


# @AI:WHY cascade -> owned nodes with no remaining edges are removed
static func erase(graph: RoadGraph, edges: PackedInt32Array) -> void:
	if graph == null:
		return
	for id: int in edges:
		if graph.edges.has(id):
			graph.remove_edge_cascade(id)


# @AI:WHY weld grid -> endpoints within WELD_STEP share one road node
static func _key(point: Vector2) -> Vector2i:
	return Vector2i(roundi(point.x / WELD_STEP), roundi(point.y / WELD_STEP))


static func _length(graph: RoadGraph, a: int, b: int) -> float:
	return graph.nodes[a].distance_to(graph.nodes[b])
