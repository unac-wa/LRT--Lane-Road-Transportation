class_name RoadStateDiff
extends RefCounted

## 比较实时路网与目标快照。变更按受影响的发布层分类，不修改输入。

const DIFF_EDGE_LIMIT := 256
const DIFF_NODE_LIMIT := 256

var structural := false
var custom := false
var deleted_edges: Dictionary[int, bool] = {}
var deleted_nodes: Dictionary[int, bool] = {}
var seed_nodes: Dictionary[int, bool] = {}
var seed_edges: Dictionary[int, bool] = {}
var face_nodes: Dictionary[int, bool] = {}
var paint_edges: Dictionary[int, bool] = {}
var decal_edges: Dictionary[int, bool] = {}
var node_marks: Dictionary[int, bool] = {}
var switch_keys: Dictionary[int, bool] = {}


static func between(graph: RoadGraph, snapshot: RoadState) -> RoadStateDiff:
	var scope := RoadStateDiff.new()
	scope._compare_nodes(graph, snapshot)
	scope._compare_edges(graph, snapshot)
	scope._compare_groups(graph, snapshot)
	scope._compare_metadata(graph, snapshot)
	return scope


func _compare_nodes(graph: RoadGraph, snapshot: RoadState) -> void:
	for nid in graph.nodes:
		if not snapshot.nodes.has(nid):
			deleted_nodes[nid] = true
			structural = true
	for nid in snapshot.nodes:
		if not graph.nodes.has(nid):
			seed_nodes[nid] = true
			structural = true
			continue
		if graph.nodes[nid] != snapshot.nodes[nid] or graph.get_node_height(nid) != snapshot.node_heights.get(nid, 0.0):
			seed_nodes[nid] = true


func _compare_edges(graph: RoadGraph, snapshot: RoadState) -> void:
	for eid in graph.edges:
		if snapshot.edges.has(eid):
			continue
		deleted_edges[eid] = true
		structural = true
		var dead: RoadEdge = graph.edges[eid]
		seed_nodes[dead.a] = true
		seed_nodes[dead.b] = true
	for eid in snapshot.edges:
		var target: RoadEdge = snapshot.edges[eid]
		var live: RoadEdge = graph.edges.get(eid)
		if live == null:
			seed_edges[eid] = true
			seed_nodes[target.a] = true
			seed_nodes[target.b] = true
			structural = true
			continue
		match RoadStateCompare.edge_change(live, target):
			RoadStateCompare.EdgeChange.PAINT:
				paint_edges[eid] = true
			RoadStateCompare.EdgeChange.DECAL:
				decal_edges[eid] = true
			RoadStateCompare.EdgeChange.GEOMETRY:
				seed_edges[eid] = true
				if live.a != target.a or live.b != target.b:
					seed_nodes[live.a] = true
					seed_nodes[live.b] = true
					seed_nodes[target.a] = true
					seed_nodes[target.b] = true


func _compare_groups(graph: RoadGraph, snapshot: RoadState) -> void:
	var target_groups: Dictionary[int, JunctionGroup] = {}
	for group in snapshot.junctions:
		if group != null:
			target_groups[group.id] = group
	for jid in graph.junctions:
		var old_group: JunctionGroup = graph.junctions[jid]
		if old_group == null:
			continue
		var new_group: JunctionGroup = target_groups.get(jid)
		if new_group == null:
			structural = true
			for member in old_group.members:
				seed_nodes[member] = true
			continue
		if not RoadStateCompare.same_junction(old_group, new_group):
			structural = true
			for member in old_group.members:
				seed_nodes[member] = true
			for member in new_group.members:
				seed_nodes[member] = true
	for jid in target_groups:
		if graph.junctions.has(jid):
			continue
		structural = true
		for member in target_groups[jid].members:
			seed_nodes[member] = true


func _compare_metadata(graph: RoadGraph, snapshot: RoadState) -> void:
	var design_keys: Dictionary[int, bool] = {}
	for nid in graph.node_designs:
		design_keys[nid] = true
	for nid in snapshot.node_designs:
		design_keys[nid] = true
	for nid in design_keys:
		var target: JunctionDesign = snapshot.node_designs.get(nid) if snapshot.nodes.has(nid) else null
		if not RoadStateCompare.same_design(graph.node_designs.get(nid), target):
			node_marks[nid] = true
	var prop_keys: Dictionary[int, bool] = {}
	for nid in graph.node_prop_overrides:
		prop_keys[nid] = true
	for nid in snapshot.node_props:
		prop_keys[nid] = true
	for nid in prop_keys:
		var target: SidewalkPropSettings = snapshot.node_props.get(nid) if snapshot.nodes.has(nid) else null
		if not RoadStateCompare.same_props(graph.node_prop_overrides.get(nid), target):
			node_marks[nid] = true
	_diff_map(graph.transition_markings, snapshot.transition_markings, face_nodes)
	_diff_map(graph.transition_colors, snapshot.transition_colors, face_nodes)
	_diff_map(graph.transition_patterns, snapshot.transition_patterns, face_nodes)
	_diff_map(graph.transition_medians, snapshot.transition_medians, face_nodes)
	_diff_map(graph.transition_median_pairs, snapshot.transition_median_pairs, face_nodes)
	_diff_map(graph.junction_crosswalks, snapshot.junction_crosswalks, switch_keys)
	_diff_map(graph.junction_lights, snapshot.junction_lights, switch_keys)
	custom = snapshot.custom_markings != graph.custom_markings

func needs_full_rebuild() -> bool:
	var edge_count := deleted_edges.size() + seed_edges.size() + paint_edges.size() + decal_edges.size()
	var node_count := deleted_nodes.size() + seed_nodes.size() + face_nodes.size() + node_marks.size()
	return edge_count > DIFF_EDGE_LIMIT or node_count > DIFF_NODE_LIMIT


# 保留键第一次出现的顺序，仍按快照写入前的脏标记次序发布。
static func _diff_map(live: Dictionary, target: Dictionary, dirty: Dictionary[int, bool]) -> void:
	for nid: int in live:
		if not target.has(nid) or live[nid] != target[nid]:
			dirty[nid] = true
	for nid: int in target:
		if not live.has(nid):
			dirty[nid] = true
