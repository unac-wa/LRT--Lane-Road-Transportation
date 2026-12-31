class_name RoadStateCodec

## ConfigFile 存档的编码、校验和旧版记录迁移。


# @AI:BLOCK tags=serialize,pairs,storage
# @AI:FN <=SessionSnapshot.to_dict ; every map becomes array pairs so ConfigFile round-trips
static func encode(state: RoadState) -> Dictionary:
	var node_rows: Array[Array] = []
	for nid in state.nodes:
		node_rows.append([int(nid), state.nodes[nid]])
	var edge_rows: Array[Array] = []
	for eid in state.edges:
		edge_rows.append([int(eid), state.edges[eid].to_dict()])
	return {
		"nodes": node_rows,
		"edges": edge_rows,
		"heights": _height_rows(state.node_heights),
		"clearance_target": state.clearance_target,
		"custom": GraphSerializer.custom_rows(state.custom_markings),
		"transitions": GraphSerializer.seam_rows(state.transition_markings),
		"transition_colors": GraphSerializer.seam_rows(state.transition_colors),
		"transition_patterns": GraphSerializer.seam_rows(state.transition_patterns),
		"transition_medians": GraphSerializer.flag_rows(state.transition_medians),
		"transition_median_pairs": GraphSerializer.link_rows(state.transition_median_pairs),
		"junction_crosswalks": GraphSerializer.flag_rows(state.junction_crosswalks),
		"junction_lights": GraphSerializer.flag_rows(state.junction_lights),
		"node_props": _prop_rows(state.node_props),
		"node_designs": _design_rows(state.node_designs),
		"junctions": _junction_rows(state.junctions),
		"counters": state.counters,
		"last_curve": state.last_curve_edge,
	}


# @AI:FN <=SaveSlot.read ; rebuilds nodes first so dangling edges can be rejected
static func decode(data: Dictionary) -> RoadState:
	var state := RoadState.new()
	var raw_nodes: Variant = data.get("nodes", [])
	if raw_nodes is Array:
		for row in raw_nodes:
			if not row is Array or row.size() != 2:
				continue
			var raw: Variant = row[1]
			if not raw is Vector3:
				continue
			var point: Vector3 = raw
			state.nodes[int(row[0])] = Vector3(point.x, 0.0, point.z)
	var raw_edges: Variant = data.get("edges", [])
	if raw_edges is Array:
		for row in raw_edges:
			if not row is Array or row.size() != 2 or not row[1] is Dictionary:
				continue
			var edge := RoadEdge.from_dict(row[1])
			if edge.a == edge.b or not state.nodes.has(edge.a) or not state.nodes.has(edge.b):
				continue
			state.edges[int(row[0])] = edge
	# @AI:WHY absent field: an old save file is entirely at ground level
	state.node_heights = _height_from(data.get("heights", []), state.nodes)
	var target: Variant = data.get("clearance_target")
	if (target is float or target is int) and is_finite(float(target)):
		state.clearance_target = clampf(float(target), 0.1, RoadGraph.HEIGHT_MAX)
	state.custom_markings = GraphSerializer.custom_from(data.get("custom", []))
	state.transition_markings = GraphSerializer.seam_from(data.get("transitions", []))
	state.transition_colors = GraphSerializer.seam_from(data.get("transition_colors", []))
	state.transition_patterns = GraphSerializer.seam_from(data.get("transition_patterns", []))
	# @AI:WHY absent field: an old save file keeps every transition median off
	state.transition_medians = GraphSerializer.flag_from(data.get("transition_medians", []))
	state.transition_median_pairs = GraphSerializer.link_from(data.get("transition_median_pairs", []))
	# @AI:WHY no node check: a stale junction key is harmless, the getter falls back to auto
	state.junction_crosswalks = GraphSerializer.flag_from(data.get("junction_crosswalks", []))
	state.junction_lights = GraphSerializer.flag_from(data.get("junction_lights", []))
	# @AI:WHY absent field: an old save file simply has no node override
	state.node_props = _prop_from(data.get("node_props", []))
	# @AI:WHY absent field: an old save file predates grouped junctions, apply_to migrates it
	state.junctions = _junction_from(data.get("junctions", []), state.nodes)
	state.node_designs = _design_from(state, data.get("node_designs", []))
	state.counters = _read_counters(data.get("counters", PackedInt32Array()))
	state.last_curve_edge = int(data.get("last_curve", -1))
	return state


# @AI:FN <=encode ; nid -> [nid, elev] pairs so ConfigFile round-trips
static func _height_rows(source: Dictionary[int, float]) -> Array[Array]:
	var rows: Array[Array] = []
	for nid in source:
		rows.append([int(nid), float(source[nid])])
	return rows


# @AI:FN <=decode ; bad or orphan rows skipped, zero dropped, value clamped
static func _height_from(raw: Variant, alive: Dictionary[int, Vector3]) -> Dictionary[int, float]:
	var result: Dictionary[int, float] = {}
	if not raw is Array:
		return result
	for row in raw:
		if not row is Array or row.size() != 2:
			continue
		var nid := int(row[0])
		if not alive.has(nid):
			continue
		var height := clampf(float(row[1]), RoadGraph.HEIGHT_MIN, RoadGraph.HEIGHT_MAX)
		if not is_zero_approx(height):
			result[nid] = height
	return result


# @AI:FN <=encode ; nid -> [nid, sidewalk_props dictionary] pairs so ConfigFile round-trips
# @AI:SCHEMA node_props: [[nid:int, sidewalk_props:Dictionary], ...]
static func _prop_rows(source: Dictionary[int, SidewalkPropSettings]) -> Array[Array]:
	var rows: Array[Array] = []
	for nid in source:
		var row: SidewalkPropSettings = source[nid]
		if row == null:
			continue
		rows.append([int(nid), row.to_dict()])
	return rows


# @AI:FN <=decode ; malformed rows skipped, unknown fields fall back inside SidewalkPropSettings
static func _prop_from(raw: Variant) -> Dictionary[int, SidewalkPropSettings]:
	var result: Dictionary[int, SidewalkPropSettings] = {}
	if not raw is Array:
		return result
	for row in raw:
		if not row is Array or row.size() != 2 or not row[1] is Dictionary:
			continue
		var data: Dictionary = row[1]
		result[int(row[0])] = SidewalkPropSettings.from_dict(data)
	return result


# @AI:FN <=encode ; nid -> [nid, design dictionary] pairs so ConfigFile round-trips
# @AI:SCHEMA design: {channelization, wait_areas, guide_overrides, signal_plan}
static func _design_rows(source: Dictionary[int, JunctionDesign]) -> Array[Array]:
	var rows: Array[Array] = []
	for nid in source:
		var design: JunctionDesign = source[nid]
		if design == null:
			continue
		rows.append([int(nid), _design_to_dict(design)])
	return rows


# @AI:FN <=_design_rows ; every field written, per-arm rows become fixed-shape arrays
# @AI:SCHEMA channelization: [[eid, enabled, lane_width, taper, island_width], ...]
# @AI:SCHEMA wait_areas: [[eid, slot, kind, length, [] or [x1, y1, x2, y2]], ...]
# @AI:SCHEMA guide_overrides: [[in_edge, in_lane, out_edge, out_lane], ...]
static func _design_to_dict(design: JunctionDesign) -> Dictionary:
	var channel_rows: Array[Array] = []
	for eid in design.channelization:
		var channel: Vector4 = design.channelization[eid]
		channel_rows.append([int(eid), channel.x > 0.5, channel.y, channel.z, channel.w])
	var wait_rows: Array[Array] = []
	for key in design.wait_areas:
		var wait: Vector2 = design.wait_areas[key]
		var pair := design.controls_for(key.x, key.y)
		var controls := [pair[0].x, pair[0].y, pair[1].x, pair[1].y] if pair.size() == 2 else []
		wait_rows.append([key.x, key.y, int(wait.x), wait.y, controls])
	var override_rows: Array[Array] = []
	for row in design.guide_overrides:
		override_rows.append([row.x, row.y, row.z, row.w])
	return {
		"channelization": channel_rows,
		"wait_areas": wait_rows,
		"signal_plan": design.signal_plan.to_dict() if design.signal_plan != null else {},
		"guide_overrides": override_rows,
	}


# @AI:FN <=decode ; malformed rows and orphan nodes skipped, missing fields fall back
static func _design_from(state: RoadState, raw: Variant) -> Dictionary[int, JunctionDesign]:
	var result: Dictionary[int, JunctionDesign] = {}
	if not raw is Array:
		return result
	for row in raw:
		if not row is Array or row.size() != 2 or not row[1] is Dictionary:
			continue
		var nid := int(row[0])
		if not state.nodes.has(nid):
			continue
		result[nid] = _design_decode(state, nid, row[1])
	return result


# @AI:FN <=_design_from ; rebuilds through the model setters so every value is clamped
static func _design_decode(state: RoadState, nid: int, data: Dictionary) -> JunctionDesign:
	var design := JunctionDesign.new()
	var plan_data: Variant = data.get("signal_plan", {})
	if plan_data is Dictionary and not plan_data.is_empty():
		var plan := SignalPlan.from_dict(nid, plan_data)
		if plan.validation_error().is_empty():
			design.signal_plan = plan
	var channel: Variant = data.get("channelization", [])
	if channel is Array:
		for row in channel:
			if not row is Array or row.size() != 5:
				continue
			design.set_channelization(int(row[0]), bool(row[1]), float(row[2]), float(row[3]), float(row[4]))
	var waits: Variant = data.get("wait_areas", [])
	if waits is Array:
		for row in waits:
			if not row is Array or row.size() not in [4, 5]:
				continue
			var eid := int(row[0])
			if not state.edges.has(eid):
				continue
			if row.size() == 4:
				_migrate_arm_wait(state, nid, design, eid, int(row[1]), float(row[2]))
			elif int(row[1]) < state.edges[eid].lane_group.lane_count():
				var slot := int(row[1])
				design.set_wait_area(eid, slot, int(row[2]), float(row[3]))
				# 旧版第 5 项是标量弯度，不能恢复为唯一的两点，沿用默认车流轨迹。
				var coords: Variant = row[4]
				if coords is Array and coords.size() == 4 and coords.all(func(value): return value is int or value is float):
					design.set_wait_controls(eid, slot, PackedVector2Array([
						Vector2(coords[0], coords[1]), Vector2(coords[2], coords[3])]))
	var overrides: Variant = data.get("guide_overrides", [])
	if overrides is Array:
		for row in overrides:
			if not row is Array or row.size() != 4:
				continue
			design.add_guide_override(int(row[0]), int(row[1]), int(row[2]), int(row[3]))
	return design


# Legacy rows painted the entire approach (or the leftmost two lanes).
static func _migrate_arm_wait(state: RoadState, nid: int, design: JunctionDesign, eid: int, kind: int, length: float) -> void:
	if kind == JunctionDesign.WaitKind.NONE:
		return
	var edge := state.edges[eid]
	var at_a := edge.a == nid
	if not at_a and edge.b != nid:
		var found := false
		for group in state.junctions:
			if group.rep == nid and (group.members.has(edge.a) or group.members.has(edge.b)):
				at_a = group.members.has(edge.a)
				found = true
				break
		if not found:
			return
	var lanes := edge.lane_group.lanes
	var added := 0
	for i in lanes.size():
		var slot := lanes.size() - 1 - i if at_a else i
		if Lane.is_median(lanes[slot].kind) or lanes[slot].forward != at_a:
			continue
		design.set_wait_area(eid, slot, kind, length)
		added += 1
		if kind == JunctionDesign.WaitKind.LEFT and added == 2:
			break


# @AI:FN <=encode ; [jid, rep, kind, [members...], legacy, merged, [panel...], ramp] rows that ConfigFile can hold
static func _junction_rows(source: Array[JunctionGroup]) -> Array[Array]:
	var rows: Array[Array] = []
	for group in source:
		if group == null:
			continue
		rows.append(group.to_row())
	return rows


# @AI:FN <=decode ; drops a group with a missing node, a stale rep or a node owned twice
static func _junction_from(raw: Variant, alive: Dictionary[int, Vector3]) -> Array[JunctionGroup]:
	var result: Array[JunctionGroup] = []
	if not raw is Array:
		return result
	var owned: Dictionary[int, bool] = {}
	for row in raw:
		var group := JunctionGroup.from_row(row)
		if group == null:
			continue
		var valid := group.members.has(group.rep)
		for nid in group.members:
			if not alive.has(nid) or owned.has(nid):
				valid = false
				break
		if not valid:
			continue
		for nid in group.members:
			owned[nid] = true
		result.append(group)
	result.sort_custom(JunctionGroup.id_less)
	return result


# @AI:FN <=decode ; always four entries, floors at 1, a 3 entry legacy save keeps the junction floor
static func _read_counters(raw: Variant) -> PackedInt32Array:
	var result: PackedInt32Array = PackedInt32Array([1, 1, 1, 1])
	if not (raw is PackedInt32Array or raw is Array):
		return result
	var rows: Array = Array(raw) if raw is PackedInt32Array else raw
	for i in mini(rows.size(), 4):
		result[i] = maxi(int(rows[i]), 1)
	return result
