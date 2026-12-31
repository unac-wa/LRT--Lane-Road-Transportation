class_name RoadState
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=road_snapshot|deps=road_graph.gd,road_edge.gd,graph_serializer.gd|callers=session_snapshot.gd|risk=2
#@ai:tags=save,road.snapshot,serialize,deep.copy,node.props,prop.override,junction.prop,node.height,roundtrip,transitions,junction.design,guide.line,channelization,wait.area,junction.group,migration,junction.switch,crosswalk,traffic.light,diff,incremental,undo.scope
# @AI:INVARIANT capture and apply both deep-copy: the snapshot never shares objects with RoadGraph
# @AI:INVARIANT ids are preserved so paint seam keys and custom anchors keep resolving
# @AI:INVARIANT junction ids survive apply_to: the groups are written back, never re-created
# @AI:INVARIANT apply_diff_to installs the same payload as apply_to and only marks the changed ids
# @AI:HAZARD apply never trusts the file: edges rebuild through RoadEdge.from_dict
# @AI:SYNC graph_serializer.gd:seam_rows,flag_rows,link_rows,custom_rows ; sparse paint rows are encoded there

# @AI:VAR frozen copy of the graph payload: topology, sparse paint, custom links
var nodes: Dictionary[int, Vector3] = {}
var edges: Dictionary[int, RoadEdge] = {}
# @AI:VAR nid -> elevation; sparse, a missing key means ground level
var node_heights: Dictionary[int, float] = {}
var clearance_target := RoadGraph.DEFAULT_CLEARANCE
var custom_markings: Array[Dictionary] = []
var transition_markings: Dictionary[int, Dictionary] = {}
var transition_colors: Dictionary[int, Dictionary] = {}
var transition_patterns: Dictionary[int, Dictionary] = {}
# @AI:VAR per node transition median switch; a missing key means false, the medians stay unjoined
var transition_medians: Dictionary[int, bool] = {}
# @AI:VAR per node manual median pairing; a missing key means fully auto
var transition_median_pairs: Dictionary[int, Array] = {}
# @AI:VAR per junction crosswalk switch: frozen copy of RoadGraph.junction_crosswalks
# @AI:SCHEMA junction_crosswalks: key:int -> bool; key = -(jid+1) when grouped, node id otherwise
var junction_crosswalks: Dictionary[int, bool] = {}
# @AI:VAR per junction traffic light switch: same key convention as junction_crosswalks
# @AI:SCHEMA junction_lights: key:int -> bool; a missing key means auto (degree > 2)
var junction_lights: Dictionary[int, bool] = {}
# @AI:VAR per node sidewalk prop overrides: frozen copies, never shared with RoadGraph
var node_props: Dictionary[int, SidewalkPropSettings] = {}

# @AI:VAR per node junction design: guide lines, channelization and wait areas of one node
# @AI:SCHEMA node_designs: nid:int -> JunctionDesign ; a missing key draws the plain junction
var node_designs: Dictionary[int, JunctionDesign] = {}

# @AI:VAR frozen junction groups, sorted by group id: one shared centre over several arm nodes
var junctions: Array[JunctionGroup] = []

# @AI:VAR [next_node, next_edge, next_custom, next_junction]: restored ids never collide with saved ones
var counters: PackedInt32Array = PackedInt32Array([1, 1, 1, 1])
var last_curve_edge := -1



# @AI:FN <=SessionSnapshot.capture ; deep copy of the live graph
static func capture(graph: RoadGraph) -> RoadState:
	var state := RoadState.new()
	if graph == null:
		return state
	for nid in graph.nodes:
		state.nodes[int(nid)] = graph.nodes[nid]
	for eid in graph.edges:
		state.edges[int(eid)] = graph.edges[eid].copy()
	state.node_heights = graph.node_heights.duplicate()
	state.clearance_target = graph.clearance_target
	state.custom_markings = GraphSerializer.custom_from(graph.custom_markings)
	state.transition_markings = GraphSerializer.seam_copy(graph.transition_markings)
	state.transition_colors = GraphSerializer.seam_copy(graph.transition_colors)
	state.transition_patterns = GraphSerializer.seam_copy(graph.transition_patterns)
	state.transition_medians = GraphSerializer.flag_copy(graph.transition_medians)
	state.transition_median_pairs = GraphSerializer.link_copy(graph.transition_median_pairs)
	state.junction_crosswalks = GraphSerializer.flag_copy(graph.junction_crosswalks)
	state.junction_lights = GraphSerializer.flag_copy(graph.junction_lights)
	state.node_props = _copy_prop_map(graph.node_prop_overrides, graph.nodes)
	state.node_designs = _copy_design_map(graph.node_designs, graph.nodes)
	state.junctions = _copy_junctions(graph.junctions)
	state.counters = graph.id_counters()
	state.last_curve_edge = graph.last_curve_edge
	return state


# @AI:FN <=SessionSnapshot.apply_to ; installs fresh edge copies, then one rebuild
func apply_to(graph: RoadGraph, migrate_legacy := true) -> void:
	if graph == null:
		return
	_install_into(graph)
	graph.restore_ids(counters)
	if migrate_legacy and junctions.is_empty() and JunctionConfig.migration_enabled:
		graph.migrate_legacy_junctions()
	graph.reset_spatial_index()
	# @AI:WHY reset: a load replaces every object, an old delete record must not evict a restored id
	graph.clear_deleted_queue()
	graph.rebuild()


# @AI:BLOCK tags=diff,incremental,undo.scope
# @AI:FN <=undo_history.gd:_jump,_after_jump,rollback ; incremental install: only the changed ids are marked dirty
# @AI:WHY scoped: undo/redo used to mark_all and rebuild every edge, node and panel of the network
# @AI:INVARIANT the delete queue is kept: removed ids must reach the mesh cache eviction, a restored id is skipped
func apply_diff_to(graph: RoadGraph, migrate_legacy := false) -> void:
	if graph == null:
		return
	var scope := RoadStateDiff.between(graph, self)
	if scope.needs_full_rebuild() or (migrate_legacy and junctions.is_empty() and JunctionConfig.migration_enabled):
		apply_to(graph, migrate_legacy)
		return
	_install_into(graph)
	graph.restore_ids(counters, false)
	graph.reset_spatial_index()
	graph.commit_diff(scope)


# @AI:FN <=apply_to, apply_diff_to ; copies the snapshot payload into the live graph
# @AI:INVARIANT ids are written as is; counters and the dirty commit stay with the caller
func _install_into(graph: RoadGraph) -> void:
	graph.nodes.clear()
	graph.edges.clear()
	graph.node_heights.clear()
	for nid in nodes:
		graph.nodes[int(nid)] = nodes[nid]
	# @AI:WHY copy in again: a second apply must not hand the graph the snapshot's own objects
	for eid in edges:
		graph.edges[int(eid)] = edges[eid].copy()
	graph.node_heights = node_heights.duplicate()
	graph.clearance_target = clearance_target
	graph.custom_markings.clear()
	for link in custom_markings:
		graph.custom_markings.append(link.duplicate(true))
	graph.transition_markings = GraphSerializer.seam_copy(transition_markings)
	graph.transition_colors = GraphSerializer.seam_copy(transition_colors)
	graph.transition_patterns = GraphSerializer.seam_copy(transition_patterns)
	graph.transition_medians = GraphSerializer.flag_copy(transition_medians)
	graph.transition_median_pairs = GraphSerializer.link_copy(transition_median_pairs)
	graph.junction_crosswalks = GraphSerializer.flag_copy(junction_crosswalks)
	graph.junction_lights = GraphSerializer.flag_copy(junction_lights)
	graph.node_prop_overrides = _copy_prop_map(node_props, graph.nodes)
	graph.node_designs = _copy_design_map(node_designs, graph.nodes)
	graph.last_curve_edge = last_curve_edge
	_install_junctions(graph)


# @AI:FN <=apply_to ; writes the saved groups and their node map back, ids untouched
# @AI:WHY migration lives here: from_dict is static and has no graph to split the old nodes on
# @AI:SYNC road_graph.gd:_validate_junctions ; rebuild repairs a member list that outlived its nodes
func _install_junctions(graph: RoadGraph) -> void:
	graph.junctions.clear()
	graph.node_junction.clear()
	for group in junctions:
		if group == null:
			continue
		var install := group.copy()
		graph.junctions[install.id] = install
		for nid in install.members:
			graph.node_junction[nid] = install.id


# @AI:FN <=SaveSlot.read ; true when the snapshot carries at least one node
func has_content() -> bool:
	return not nodes.is_empty()


# @AI:FN <=SessionSnapshot.to_dict ; ConfigFile representation delegated to the codec.
func to_dict() -> Dictionary:
	return RoadStateCodec.encode(self)


# @AI:FN <=SessionSnapshot.from_dict ; validates old and current save rows.
static func from_dict(data: Dictionary) -> RoadState:
	return RoadStateCodec.decode(data)


# @AI:BLOCK tags=node.props,prop.override,serialize
# @AI:FN <=capture, apply_to ; deep copies keyed by node id, overrides of missing nodes dropped
# @AI:INVARIANT runtime values are SidewalkPropSettings, string keys exist only in to_dict
static func _copy_prop_map(source: Dictionary[int, SidewalkPropSettings], alive: Dictionary[int, Vector3]) -> Dictionary[int, SidewalkPropSettings]:
	var result: Dictionary[int, SidewalkPropSettings] = {}
	for nid in source:
		if not alive.has(nid):
			continue
		var row: SidewalkPropSettings = source[nid]
		if row == null:
			continue
		result[int(nid)] = row.copy()
	return result


# @AI:BLOCK tags=junction.design,guide.line,channelization,wait.area,serialize
# @AI:FN <=capture, apply_to ; deep copies keyed by node id, designs of missing nodes dropped
# @AI:INVARIANT runtime values are JunctionDesign, string keys exist only in to_dict
static func _copy_design_map(source: Dictionary[int, JunctionDesign], alive: Dictionary[int, Vector3]) -> Dictionary[int, JunctionDesign]:
	var result: Dictionary[int, JunctionDesign] = {}
	for nid in source:
		if not alive.has(nid):
			continue
		var row: JunctionDesign = source[nid]
		if row == null:
			continue
		result[int(nid)] = row.copy()
	return result


# @AI:BLOCK tags=junction.group,group.save,migration
# @AI:FN <=capture ; deep copies sorted by group id, so a round trip never reorders
static func _copy_junctions(source: Dictionary[int, JunctionGroup]) -> Array[JunctionGroup]:
	var result: Array[JunctionGroup] = []
	for jid in source:
		var group: JunctionGroup = source[jid]
		if group == null:
			continue
		result.append(group.copy())
	result.sort_custom(JunctionGroup.id_less)
	return result
