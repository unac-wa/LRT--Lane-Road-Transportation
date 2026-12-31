class_name CurveProjection

## 在 XZ 平面找最近点，返回沿曲线的三维位置与里程。

# 长度平方小于这个值的采样段没有足够的平面跨度。
const MIN_PLANAR_LENGTH_SQUARED := 0.0001


class Hit:
	var point: Vector3
	var tangent: Vector3
	var station: float


static func nearest_xz(curve: CurveSample, endpoint: Vector3) -> Hit:
	if curve == null or curve.points.size() < 2:
		return null
	var points := curve.points
	var best_distance_squared := INF
	var segment := 0
	var fraction := 0.0
	for i in range(points.size() - 1):
		var start := points[i]
		var end := points[i + 1]
		var dx := end.x - start.x
		var dz := end.z - start.z
		var length_squared := dx * dx + dz * dz
		var weight := 0.0
		if length_squared > MIN_PLANAR_LENGTH_SQUARED:
			weight = clampf(((endpoint.x - start.x) * dx + (endpoint.z - start.z) * dz) / length_squared, 0.0, 1.0)
		var error_x := endpoint.x - (start.x + dx * weight)
		var error_z := endpoint.z - (start.z + dz * weight)
		var distance_squared := error_x * error_x + error_z * error_z
		if distance_squared < best_distance_squared:
			best_distance_squared = distance_squared
			segment = i
			fraction = weight

	var hit := Hit.new()
	if curve.has_cubic_frames() and curve.p0 != curve.p3:
		var estimate := RoadGeometry.param_between(curve, segment, fraction)
		var param := RoadGeometry.refine_planar_param(curve, endpoint, estimate)
		hit.station = RoadGeometry.station_at_param(curve, param)
		hit.point = RoadGeometry.bezier_point(curve.p0, curve.ctrl_a, curve.ctrl_b, curve.p3, param)
		hit.point.y = RoadGeometry.point_at_station(curve, hit.station).y
		hit.tangent = curve.p0.bezier_derivative(curve.ctrl_a, curve.ctrl_b, curve.p3, param)
		return hit

	hit.point = points[segment].lerp(points[segment + 1], fraction)
	hit.tangent = points[segment + 1] - points[segment]
	# 仅无贝塞尔参数的采样需要累加折线长度。
	var prefix := 0.0
	for i in segment:
		prefix += points[i].distance_to(points[i + 1])
	hit.station = prefix + points[segment].distance_to(points[segment + 1]) * fraction
	return hit
