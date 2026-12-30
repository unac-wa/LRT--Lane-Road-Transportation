extends RefCounted

# 限制路内吸附范围，避免宽路中央误选另一侧。
const INSIDE_REACH := 3.5
const QUERY_STEP := 48.0


static func pick(builder: RoadMeshBuilder, camera: Camera3D, screen_pos: Vector2, preferred_height: float, expected_edge := -1) -> PointHit:
	if builder == null or camera == null:
		return PointHit.miss()
	var origin := camera.project_ray_origin(screen_pos)
	var ray := camera.project_ray_normal(screen_pos)
	if ray.y >= -GroundProbe.MIN_RAY_SLOPE:
		return PointHit.miss()
	var ids: Dictionary[int, bool] = {}
	if expected_edge >= 0:
		ids[expected_edge] = true
	else:
		# 空间索引按矩形查找，分段限制斜视时矩形覆盖的无关区域。
		var start := maxf(0.0, (RoadGraph.HEIGHT_MAX - origin.y) / ray.y)
		var end := minf(camera.far, (RoadGraph.HEIGHT_MIN - origin.y) / ray.y)
		while start < end:
			var until := minf(start + QUERY_STEP, end)
			for eid in builder.query_edges_near_segment(origin + ray * start, origin + ray * until, JunctionConfig.ramp_mouth_tol):
				ids[eid] = true
			start = until
	var best := Vector3.INF
	var distance := INF
	var ambiguous := false
	for eid in ids:
		if builder.is_sidewalk_edge(eid):
			continue
		var curve := builder.get_edge_curve(eid)
		if curve == null or curve.half_width <= RoadGeometry.EPS:
			continue
		var point := _pick_curve(curve, origin, ray, camera.far)
		if not point.is_finite():
			continue
		var gap := camera.unproject_position(point).distance_to(screen_pos)
		# 屏幕距离相同才参考指定标高，同层重合的候选留给建造校验。
		if absf(distance - gap) <= 0.5:
			if absf(best.y - point.y) <= RoadGraph.JUNCTION_HEIGHT_THRESHOLD:
				ambiguous = true
				continue
			var height := preferred_height if is_finite(preferred_height) else origin.y
			if absf(point.y - height) >= absf(best.y - height):
				continue
		elif gap > distance:
			continue
		best = point
		distance = gap
		ambiguous = false
	return PointHit.hit(best) if best.is_finite() and not ambiguous else PointHit.miss()


static func _pick_curve(curve: CurveSample, origin: Vector3, ray: Vector3, far: float) -> Vector3:
	var best := Vector3.INF
	var distance := INF
	# 在各采样环的真实标高上投射光标。沿程投影跨零时，射线穿过两环之间的路面。
	# 相邻段共用同一环的切向，弯道外侧不会留下两段坡面之间的空隙。
	var laterals := curve.lateral_table()
	var previous := 0.0
	var previous_t := 0.0
	for i in curve.points.size():
		var sample := curve.points[i]
		var t := (sample.y - origin.y) / ray.y
		var tangent := Vector3.UP.cross(laterals[i])
		if i == 0 and curve.start_dir.is_zero_approx():
			tangent = RoadGeometry.flat_normalized(curve.points[1] - sample)
		elif i == curve.points.size() - 1 and curve.end_dir.is_zero_approx():
			tangent = RoadGeometry.flat_normalized(sample - curve.points[i - 1])
		var along := (origin + ray * t - sample).dot(tangent)
		var start := previous
		var start_t := previous_t
		previous = along
		previous_t = t
		if i == 0 or start * along > 0.0 or is_equal_approx(start, along):
			continue
		var depth := lerpf(start_t, t, start / (start - along))
		if depth <= 0.0 or depth > far:
			continue
		var hit := origin + ray * depth
		var nearest := RampProbe._nearest_on_curve(curve, hit)
		var station := float(nearest.station)
		if not RampProbe._has_split_room(curve, station):
			continue
		var center: Vector3 = nearest.point
		var lateral := RoadGeometry.lateral(RoadGeometry.flat_normalized(nearest.tangent))
		var offset := curve.offset_at(station)
		var side := (hit - center).dot(lateral) - offset
		var gap := absf(side) - curve.half_width
		if absf(side) <= curve.half_width * JunctionConfig.ramp_near_center_ratio:
			continue
		if gap < -INSIDE_REACH or gap > JunctionConfig.ramp_mouth_tol or absf(gap) >= distance:
			continue
		best = center + lateral * (offset + signf(side) * curve.half_width)
		distance = absf(gap)
	return best
