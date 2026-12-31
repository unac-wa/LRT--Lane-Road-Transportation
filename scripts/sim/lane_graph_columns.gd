extends RefCounted

# Storage layout and default values for the lane graph's packed columns.
# Growing in place preserves the ids of existing lanes and reuses deleted slots.
static func ensure_capacity(table: LaneGraph, max_edge: int) -> void:
	if table.total_lanes > 0 and max_edge <= table._max_edge:
		return
	var old_total := table.total_lanes
	table._max_edge = max_edge
	table.total_lanes = ((max_edge << LaneGraph.SLOT_BITS) | LaneGraph.SLOT_MASK) + 1
	table.length.resize(table.total_lanes)
	table.trim_entry.resize(table.total_lanes)
	table.next_gap.resize(table.total_lanes)
	table.width.resize(table.total_lanes)
	table.center.resize(table.total_lanes)
	table.speed_limit.resize(table.total_lanes)
	table.forward.resize(table.total_lanes)
	table.edge_id_of.resize(table.total_lanes)
	table.slot_of.resize(table.total_lanes)
	table.next_lane.resize(table.total_lanes)
	table.manual.resize(table.total_lanes)
	table.left_lane.resize(table.total_lanes)
	table.right_lane.resize(table.total_lanes)
	table.cross_left.resize(table.total_lanes)
	table.cross_right.resize(table.total_lanes)
	table.entry_node.resize(table.total_lanes)
	table.exit_node.resize(table.total_lanes)
	table.stop_line.resize(table.total_lanes)
	table.solid_s.resize(table.total_lanes)
	table.arm_index.resize(table.total_lanes)
	table.turn_cap.resize(table.total_lanes)
	table.turn_side.resize(table.total_lanes)
	table._in_p.resize(table.total_lanes)
	table._out_p.resize(table.total_lanes)
	table._in_t.resize(table.total_lanes)
	table._out_t.resize(table.total_lanes)
	if old_total == 0:
		table.speed_limit.fill(LaneGraph.DEFAULT_SPEED)
		table.forward.fill(1)
		table.edge_id_of.fill(-1)
		table.slot_of.fill(-1)
		table.next_lane.fill(-1)
		table.left_lane.fill(-1)
		table.right_lane.fill(-1)
		table.entry_node.fill(-1)
		table.exit_node.fill(-1)
		table.stop_line.fill(LaneGraph.NO_STOP_LINE)
		table.solid_s.fill(LaneGraph.NO_SOLID)
		table.arm_index.fill(-1)
		return
	for lane_id in range(old_total, table.total_lanes):
		table.speed_limit[lane_id] = LaneGraph.DEFAULT_SPEED
		table.forward[lane_id] = 1
		table.edge_id_of[lane_id] = -1
		table.slot_of[lane_id] = -1
		table.next_lane[lane_id] = -1
		table.left_lane[lane_id] = -1
		table.right_lane[lane_id] = -1
		table.entry_node[lane_id] = -1
		table.exit_node[lane_id] = -1
		table.stop_line[lane_id] = LaneGraph.NO_STOP_LINE
		table.solid_s[lane_id] = LaneGraph.NO_SOLID
		table.arm_index[lane_id] = -1
