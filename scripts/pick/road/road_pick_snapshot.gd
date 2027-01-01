class_name RoadPickSnapshot
extends PickSnapshot

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=road_pick_snapshot|deps=pick_snapshot.gd,road_edge.gd,road_pick_target.gd|callers=road_pick_target.gd,eyedropper_tool.gd,main.gd|risk=3
#@ai:tags=pick,road,snapshot,deep.copy,lane.group,marking,node
# @AI:INVARIANT edge is a RoadEdge.copy(): lanes, speed limits and marking maps are isolated
# @AI:INVARIANT node positions are world space with y forced 0, matching the graph
# @AI:INVARIANT template() returns a NEW copy per call: no road ever shares lanes

# @AI:VAR stable type id, RoadPickTarget mirrors it so the two files stay acyclic
const TYPE_ID := "road"

# @AI:VAR full road parameter set, deep-copied at capture time
var edge: RoadEdge = null

# @AI:VAR source endpoint coordinates, y = 0
var node_a := Vector3.ZERO
var node_b := Vector3.ZERO


# @AI:FN <=road_pick_target.gd:capture ; takes copies, never keeps the source refs
static func from_edge(edge_id: int, source: RoadEdge, pos_a: Vector3, pos_b: Vector3) -> RoadPickSnapshot:
	var result := RoadPickSnapshot.new()
	result.type_id = TYPE_ID
	result.source_id = edge_id
	result.label = ("人行道 #%d" if source.is_sidewalk() else "道路 #%d") % edge_id
	result.edge = source.copy()
	result.node_a = Vector3(pos_a.x, 0.0, pos_a.z)
	result.node_b = Vector3(pos_b.x, 0.0, pos_b.z)
	return result


# @AI:FN =>main_base.gd:_add_edge ; reusable parameters, with default alignment and endpoint geometry
func template() -> RoadEdge:
	if edge == null:
		return null
	var result := RoadEdge.new()
	result.kind = edge.kind
	result.width = edge.width
	result.sidewalk_left = edge.sidewalk_left
	result.sidewalk_right = edge.sidewalk_right
	result.stop_solid = edge.stop_solid
	result.lane_group = edge.lane_group.copy()
	for lane in result.lane_group.lanes:
		lane.setback = 0.0
		lane.setback_a = 0.0
		lane.setback_b = 0.0
	result.marking_forms = edge.marking_forms.duplicate()
	result.marking_colors = edge.marking_colors.duplicate()
	result.marking_patterns = edge.marking_patterns.duplicate()
	for slot in [RoadEdge.SLOT_STOP_LINE, RoadEdge.SLOT_CROSSWALK_A, RoadEdge.SLOT_CROSSWALK_B]:
		result.marking_forms.erase(slot)
		result.marking_colors.erase(slot)
		result.marking_patterns.erase(slot)
	result.prop_override = edge.prop_override.copy() if edge.prop_override != null else null
	result.enforce_kind()
	return result


# @AI:FN <=eyedropper_tool.snapshot_label ; core counts of the absorbed road
func status_text() -> String:
	if edge == null:
		return "未吸取"
	if edge.is_sidewalk():
		return "已吸取人行道 #%d · 宽 %.1f m · 长 %.1f m" % [source_id, edge.width, node_a.distance_to(node_b)]
	return "已吸取道路 #%d · 宽 %.1f m · %d 车道 · 长 %.1f m" % [
		source_id, edge.width, edge.lane_group.lane_count(), node_a.distance_to(node_b)]


# @AI:FN <=logs, future storage ; edge record flattened by RoadEdge.to_dict
func to_dict() -> Dictionary:
	var result := super.to_dict()
	result["a"] = node_a
	result["b"] = node_b
	result["edge"] = edge.to_dict() if edge != null else {}
	return result
