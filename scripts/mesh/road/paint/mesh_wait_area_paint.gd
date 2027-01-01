extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=mesh_wait_area_paint|deps=mesh_paint_job.gd,junction_lane_path.gd,junction_design_rules.gd,mesh_ribbon.gd|callers=mesh_node_paint.gd|risk=3
#@ai:tags=mesh,junction.design,wait.area,marking
# @AI:INVARIANT computes paint buffers from the frozen road snapshot

const JunctionPath = preload("res://scripts/core/road/junction_lane_path.gd")
const LINE_WIDTH := MeshContext.LINE_WIDTH
const MARK_Y := MeshContext.MARK_Y
const UP := MeshContext.UP


# @AI:BLOCK tags=junction.design,wait.area
static func draw(node: NodeInfo, design: JunctionDesign, white: SurfaceBuilder, paint: MeshPaintJob) -> void:
	if design.wait_areas.is_empty():
		return
	var entries: Array[JunctionPath.End] = []
	var exits: Array[JunctionPath.End] = []
	for arm in node.arms:
		if arm.absorbed:
			continue
		var edge := paint.ctx.snap_edge(arm.edge_id)
		var curve := paint.ctx.snap_curve(arm.edge_id)
		if edge != null and curve != null:
			JunctionDesignRules.collect_wait_ends(arm, edge, curve, design, entries, exits)
	for source in entries:
		var path := JunctionPath.build(source, exits, design)
		if path != null:
			_draw_wait_area(path, source.width, white, paint)


# @AI:WHY shared arc length: the stop line is perpendicular to the vehicle heading at its stop
static func _draw_wait_area(path: JunctionPath.Wait, width: float, white: SurfaceBuilder, paint: MeshPaintJob) -> void:
	var half := width * 0.5 - LINE_WIDTH
	var stop := path.pose_at(path.stop)
	var right := stop.basis.z * half
	# @AI:WHY lift above MARK_Y: stop line always covers every other marking, no z-fighting
	MeshRibbon.marking_quad(white, stop.origin - right, stop.origin + right, MeshContext.STOP_LINE_WIDTH, MARK_Y + MeshContext.STOP_LINE_LIFT)
	var shape := MeshMarkingRules.dash_shape(RoadEdge.MarkingForm.DASH_1_1)
	var rail_end := path.stop - MeshContext.STOP_LINE_WIDTH * 0.5
	for side in [-half, half]:
		var points := PackedVector3Array()
		for i in path.points.size():
			if path.cum[i] >= rail_end:
				break
			points.append(path.points[i] + RoadGeometry.lateral(path.headings[i]).normalized() * side)
		var end := path.pose_at(rail_end)
		points.append(end.origin + end.basis.z * side)
		MeshRibbon.draw_dashed_polyline(white, points, LINE_WIDTH, shape.x, shape.x + shape.y, MARK_Y)
	_draw_wait_arrow(path, half - LINE_WIDTH * 0.5, paint)


static func _draw_wait_arrow(path: JunctionPath.Wait, available_half_width: float, paint: MeshPaintJob) -> void:
	var left := path.kind == JunctionDesign.WaitKind.LEFT
	var layer := MeshContext.LAYER_WAIT_ARROW_LEFT if left else MeshContext.LAYER_WAIT_ARROW_STRAIGHT
	var aspect := paint.ctx.wait_arrow_left_aspect if left else paint.ctx.wait_arrow_straight_aspect
	if aspect <= 0.0 or available_half_width <= RoadGeometry.EPS:
		return
	var length := minf(MeshContext.WAIT_ARROW_MAX_LENGTH, path.stop * 0.5)
	length = minf(length, available_half_width * 2.0 / aspect)
	var half_span := length * aspect * 0.5
	var start := (path.stop - length) * 0.5
	var surface := paint.get_layer(layer)
	if surface == null:
		surface = paint.layer(layer, SurfaceBuilder.MARKING_UV_SCALE)
	var segments := ceili(length / JunctionPath.SAMPLE_STEP)
	var lift := MARK_Y + MeshContext.ARROW_STICKER_LIFT
	var tail := path.pose_at(start)
	var v0 := 1.0
	for segment in range(1, segments + 1):
		var along := float(segment) / segments
		var tip := path.pose_at(start + length * along)
		var v1 := 1.0 - along
		var tail_center := RoadGeometry.at_height(tail.origin, lift)
		var tip_center := RoadGeometry.at_height(tip.origin, lift)
		var tail_right := tail.basis.z * half_span
		var tip_right := tip.basis.z * half_span
		surface.add_band_quad(
			tail_center - tail_right, tip_center - tip_right, tip_center + tip_right, tail_center + tail_right, UP,
			Vector2(0.0, v0), Vector2(0.0, v1), Vector2(1.0, v1), Vector2(1.0, v0))
		tail = tip
		v0 = v1
