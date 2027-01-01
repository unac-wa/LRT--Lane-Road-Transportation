class_name RoadStateCompare

## 比较存档记录包含的字段，供撤销历史与增量发布共用。

enum EdgeChange { NONE, PAINT, DECAL, GEOMETRY }


static func edge_change(a: RoadEdge, b: RoadEdge) -> EdgeChange:
	if not _same_geometry(a, b):
		return EdgeChange.GEOMETRY
	var decals := _lane_change(a.lane_group, b.lane_group)
	if decals == EdgeChange.GEOMETRY:
		return decals
	var paint_changed := not _same_sparse(a.marking_forms, b.marking_forms) \
		or not _same_sparse(a.marking_colors, b.marking_colors) \
		or not _same_sparse(a.marking_patterns, b.marking_patterns)
	if paint_changed:
		return EdgeChange.GEOMETRY if decals == EdgeChange.DECAL else EdgeChange.PAINT
	return decals


# @AI:INVARIANT compares the RoadEdge.to_dict fields outside lanes and markings.
static func _same_geometry(a: RoadEdge, b: RoadEdge) -> bool:
	if a.a != b.a or a.b != b.b or a.kind != b.kind:
		return false
	if a.width != b.width or a.sidewalk_left != b.sidewalk_left or a.sidewalk_right != b.sidewalk_right or a.stop_solid != b.stop_solid:
		return false
	if a.ctrl_a != b.ctrl_a or a.ctrl_b != b.ctrl_b or a.manual_curve != b.manual_curve:
		return false
	if a.tangent_start != b.tangent_start or a.tangent_end != b.tangent_end:
		return false
	if a.offset_a != b.offset_a or a.offset_b != b.offset_b or a.slide_a != b.slide_a or a.slide_b != b.slide_b:
		return false
	if a.crosswalk_length_a != b.crosswalk_length_a or a.crosswalk_length_b != b.crosswalk_length_b:
		return false
	if a.vertical_curve_a != b.vertical_curve_a or a.vertical_curve_b != b.vertical_curve_b:
		return false
	if a.bridge_piers != b.bridge_piers:
		return false
	if a.lane_edits != b.lane_edits or a.bus_stops != b.bus_stops:
		return false
	if a.bike_setback_left != b.bike_setback_left or a.bike_setback_right != b.bike_setback_right:
		return false
	return same_props(a.prop_override, b.prop_override)


static func _lane_change(a: LaneGroup, b: LaneGroup) -> EdgeChange:
	if a.offset != b.offset or a.speed_limits != b.speed_limits or a.lanes.size() != b.lanes.size():
		return EdgeChange.GEOMETRY
	var changed := EdgeChange.NONE
	for i in a.lanes.size():
		var left := a.lanes[i]
		var right := b.lanes[i]
		if left.uid != right.uid or left.width != right.width or left.kind != right.kind \
				or left.forward != right.forward or left.setback != right.setback \
				or left.setback_a != right.setback_a or left.setback_b != right.setback_b:
			return EdgeChange.GEOMETRY
		if left.arrow != right.arrow or left.arrow_size != right.arrow_size:
			changed = EdgeChange.DECAL
	return changed


# @AI:FN <=edge_change ; flat-pair equality: same iteration order and same values
# @AI:WHY order matters: RoadEdge._flat_pairs writes in dictionary order, an erase+re-add reorders the row
static func _same_sparse(a: Dictionary[int, int], b: Dictionary[int, int]) -> bool:
	if a.size() != b.size():
		return false
	if a.is_empty():
		return true
	var left_keys := a.keys()
	if left_keys != b.keys():
		return false
	for slot in left_keys:
		if a[slot] != b[slot]:
			return false
	return true


# @AI:FN <=_diff_scope, undo_history.gd:_same_state ; null on both is equal, field walk otherwise
static func same_design(a: JunctionDesign, b: JunctionDesign) -> bool:
	if a == null or b == null:
		return a == b
	if a.channelization != b.channelization:
		return false
	if a.wait_areas != b.wait_areas or a.wait_controls != b.wait_controls:
		return false
	var left_plan := a.signal_plan
	var right_plan := b.signal_plan
	if left_plan == null or right_plan == null:
		if left_plan != right_plan:
			return false
	elif left_plan.to_dict() != right_plan.to_dict():
		return false
	return a.guide_overrides == b.guide_overrides


static func same_props(a: SidewalkPropSettings, b: SidewalkPropSettings) -> bool:
	if a == null or b == null:
		return a == b
	return a.enabled == b.enabled and a.spacing_m == b.spacing_m \
		and a.margin_start_m == b.margin_start_m and a.margin_end_m == b.margin_end_m \
		and a.lateral_offset_m == b.lateral_offset_m and a.lateral_range_m == b.lateral_range_m \
		and a.left.species == b.left.species and a.right.species == b.right.species \
		and _same_lamps(a.lamps, b.lamps)


static func _same_lamps(a: FacilitySettings, b: FacilitySettings) -> bool:
	if a == null or b == null:
		return a == b
	return a.side == b.side and a.pole_height_m == b.pole_height_m and a.spacing_m == b.spacing_m \
		and a.align == b.align and a.avoid_junction == b.avoid_junction


# 中心点由成员位置计算，存档记录仅保存成员与匝道设置。
static func same_junction(a: JunctionGroup, b: JunctionGroup) -> bool:
	if a.id != b.id or a.rep != b.rep or a.kind != b.kind or a.members != b.members \
			or a.legacy != b.legacy or a.merged != b.merged or a.panel_members != b.panel_members or a.ramp != b.ramp:
		return false
	return not a.ramp or (a.ramp_run_m == b.ramp_run_m and a.ramp_gore_m == b.ramp_gore_m \
		and a.ramp_parallel_percent == b.ramp_parallel_percent and a.ramp_mode == b.ramp_mode)
