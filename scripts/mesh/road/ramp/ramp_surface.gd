class_name RampSurface
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=ramp_surface|deps=ramp/ramp_plan.gd,geometry/road_mesh_geometry.gd,geometry/mesh_chunk_math.gd|callers=ramp/ramp_paint.gd|risk=4
#@ai:tags=ramp,mesh,grid,hermite,seam,gore,elevation,strip
# @AI:INVARIANT trunk and branch share the same seam sample set from row gore_row to row rows
# @AI:INVARIANT each row has one elevation per strip; post-gore rows share one elevation across the seam
# @AI:CONSTRAINT pure worker-safe: only reads RampPlan and math helpers

const STEP_LENGTH := 0.8
const MIN_ROWS := 4
const MAX_ROWS := 64
const FOLD_DOT := -0.5
const MIN_TRIANGLE_AREA_XZ := 0.000001

# @AI:VAR source plan and grid shape
var plan: RampPlan = null
var valid := false
var reason := ""
var rows := 0
var gore_row := 0

# @AI:VAR trunk rows [row][column]: column 0 = main outer edge, last = seam or gore main side
var trunk: Array[PackedVector3Array] = []
# @AI:VAR branch rows [row][column]: column 0 = gore branch side or seam, last = branch outer edge
var branch: Array[PackedVector3Array] = []

# @AI:VAR gore wedge boundary in world points, closed loop without duplicated tip, and its XZ projection
var gore_points := PackedVector3Array()
var gore_polygon := PackedVector2Array()
var gore_width_max := 0.0
var gore_triangles := PackedVector3Array()
var asphalt_triangles := PackedVector3Array()
var boundary := PackedVector3Array()
var _winding := 0.0


# @AI:FN <=paint/ramp_paint.gd:build ; solve all rows or return an invalid surface on bad plan data
static func build(p: RampPlan) -> RampSurface:
	var surface := RampSurface.new()
	if p == null or not p.valid:
		return surface
	surface.plan = p
	surface._solve()
	surface.plan = null
	return surface


# @AI:FN <=build ; rows, elevation series, column Hermite curves and seam samples
func _solve() -> void:
	var p := plan
	var n_t := p.trunk_lane_count
	var n_b := p.branch_lane_count
	if n_t < 1 or n_b < 1:
		reason = "lane_empty"
		return
	rows = clampi(int(ceil(p.patch_length / STEP_LENGTH)), MIN_ROWS, MAX_ROWS)
	gore_row = clampi(int(round(p.gore_fraction * float(rows))), 1, rows - 1)
	var trunk_start_dir := RoadGeometry.flat_normalized(-p.port_double.outward)
	var trunk_end_dir := RoadGeometry.flat_normalized(p.port_single.outward)
	var branch_start_dir := RoadGeometry.flat_normalized(-p.port_branch.outward)
	var handle := 0.0 if p.linear_fallback else 1.0
	var opposite := hermite_xz(p.trunk_double_cols[0], p.trunk_single_cols[0], trunk_start_dir, trunk_end_dir, handle, p.gore_fraction)
	var lateral := RoadGeometry.flat_normalized(p.gore_tip - opposite)
	var at_gore := RoadGeometry.travel_from_lateral(lateral)
	if at_gore.dot(p.axis_double_to_single) < 0.0:
		at_gore = -at_gore
	var gore_outer := p.gore_tip + lateral * p.auxiliary_width
	var end_width := RampPlan.flat_distance(p.seam_end, p.branch_single_cols[-1])
	var r_u := p.trunk_double_cols[n_t]
	var l_b := p.branch_double_cols[0]
	# 用相对主路边界的位移描述导流区。两条内缘在鼻端必须具有同一条切线，
	# 否则主路宽度有变化时，最后几个采样会交叉。
	var opening := l_b - r_u
	var main_reach := RampPlan.flat_distance(r_u, p.seam_end) * p.gore_fraction
	var branch_reach := RampPlan.flat_distance(l_b, p.gore_tip)
	var near_side := RoadGeometry.flat_normalized(r_u - p.trunk_double_cols[0])
	var closing_rate := -branch_start_dir.dot(near_side)
	if closing_rate > RoadGeometry.EPS:
		branch_reach = minf(branch_reach, 2.5 * maxf(opening.dot(near_side), 0.0) / closing_rate)
	var relative_slope := branch_start_dir * branch_reach - trunk_start_dir * main_reach
	trunk.resize(rows + 1)
	branch.resize(rows + 1)
	for i in range(rows + 1):
		var before := i <= gore_row
		var t := float(i) / float(gore_row) if before else float(i - gore_row) / float(rows - gore_row)
		var u_row := p.gore_fraction * t if before else lerpf(p.gore_fraction, 1.0, t)
		var trunk_row := PackedVector3Array()
		trunk_row.resize(n_t + 1)
		var main_outer := hermite_xz(p.trunk_double_cols[0], p.trunk_single_cols[0], trunk_start_dir, trunk_end_dir, handle, u_row)
		trunk_row[0] = main_outer
		var seam := hermite_xz(r_u, p.seam_end, trunk_start_dir, trunk_end_dir, handle, u_row)
		if p.linear_fallback:
			seam = r_u.lerp(p.gore_tip, t) if before else p.gore_tip.lerp(p.seam_end, t)
		trunk_row[n_t] = seam
		_place_lane_columns(trunk_row, p.trunk_double_cols, p.trunk_single_cols, u_row)
		trunk[i] = trunk_row
		var branch_row := PackedVector3Array()
		branch_row.resize(n_b + 1)
		var branch_outer: Vector3
		var taper := _taper_progress(p.parallel_share, t) if not before else 0.0
		if before:
			var inner := seam + (opening * (1.0 + 2.0 * t) + relative_slope * t) * (1.0 - t) * (1.0 - t)
			if p.linear_fallback:
				inner = l_b.lerp(p.gore_tip, t)
			if i == 0:
				inner = l_b
			branch_row[0] = seam if i == gore_row else inner
			branch_outer = hermite_xz(p.branch_double_cols[n_b], gore_outer, branch_start_dir, at_gore, handle, t)
		else:
			# 鼻端后先保持可用车道宽度，再沿主路法向渐变。保留的附加车道不断头。
			branch_row[0] = seam
			var width := lerpf(p.auxiliary_width, end_width, taper)
			# 收束最后一排仍要与接缝分开，避免焊点容差将两个顶点合并。
			if i < rows and end_width < MeshQuality.WELD_TOL * 2.0:
				width = maxf(width, MeshQuality.WELD_TOL * 2.0)
			branch_outer = seam + RoadGeometry.flat_normalized(seam - main_outer) * width
			if i == rows:
				branch_outer = p.branch_single_cols[-1]
		if p.linear_fallback and not p.speed_lane:
			branch_outer = p.branch_double_cols[n_b].lerp(p.branch_single_cols[-1], u_row)
		elif p.linear_fallback and before:
			branch_outer = p.branch_double_cols[n_b].lerp(gore_outer, t)
		branch_row[n_b] = branch_outer
		_place_lane_columns(branch_row, p.branch_double_cols, p.branch_single_cols, taper if p.lane_count_mismatch else u_row)
		branch[i] = branch_row
	_apply_profile()
	_build_gore_loop()
	if not _all_finite():
		reason = "grid_non_finite"
		return
	valid = _tessellate(n_t, n_b)


func _place_lane_columns(row: PackedVector3Array, start: PackedVector3Array, end: PackedVector3Array, progress: float) -> void:
	var start_width := RampPlan.flat_distance(start[0], start[-1])
	var end_width := RampPlan.flat_distance(end[0], end[-1])
	for index in range(1, row.size() - 1):
		var from := RampPlan.flat_distance(start[0], start[index]) / start_width
		var to := RampPlan.flat_distance(end[0], end[index]) / end_width if end_width >= RampPlan.MIN_WIDTH else from
		row[index] = row[0].lerp(row[-1], lerpf(from, to, progress))


func _tessellate(n_t: int, n_b: int) -> bool:
	if not JunctionHull.is_simple(gore_polygon):
		reason = "gore_boundary"
		return false
	for row in trunk:
		boundary.append(row[0])
	for i in range(rows, -1, -1):
		boundary.append(branch[i][n_b])
	boundary.append(branch[0][0])
	boundary.append(trunk[0][n_t])
	var outline := PackedVector2Array()
	for point in boundary:
		outline.append(PointUtil.point_to_xz(point))
	_winding = signf(RoadPolygon.signed_area(outline))
	if is_zero_approx(_winding) or not JunctionHull.is_simple(outline):
		reason = "patch_boundary"
		return false
	if signf(RoadPolygon.signed_area(gore_polygon)) != _winding:
		reason = "gore_orientation"
		return false
	for i in range(rows - 1):
		if not _append_quad(trunk[i][0], trunk[i + 1][0], trunk[i + 1][n_t], trunk[i][n_t]):
			reason = "main_strip"
			return false
		if not _append_quad(branch[i][0], branch[i + 1][0], branch[i + 1][n_b], branch[i][n_b]):
			reason = "branch_strip"
			return false
	if not _append_gore_triangles():
		reason = "gore_triangles"
		return false
	# The single face is one edge in the road sweep. The last band retains the
	# previous row's shared seam vertex and joins both strips to this full edge.
	var main_corner := trunk[rows][0]
	var branch_corner := branch[rows][n_b]
	var seam := trunk[rows - 1][n_t]
	if not _append_triangle(trunk[rows - 1][0], main_corner, seam) \
			or not _append_triangle(seam, main_corner, branch_corner) \
			or not _append_triangle(seam, branch_corner, branch[rows - 1][n_b]):
		reason = "single_face"
		return false
	return true


func _append_gore_triangles() -> bool:
	var start := asphalt_triangles.size()
	# 同站位连接两侧内缘，避免跨越整条长楔的瘦三角形和跨坡插值。
	for i in range(gore_row - 1):
		if not _append_quad(trunk[i][-1], trunk[i + 1][-1], branch[i + 1][0], branch[i][0]):
			return false
	if not _append_triangle(trunk[gore_row - 1][-1], trunk[gore_row][-1], branch[gore_row - 1][0]):
		return false
	gore_triangles = asphalt_triangles.slice(start)
	return true


func _append_quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> bool:
	if _triangle_valid(a, b, c) and _triangle_valid(a, c, d):
		asphalt_triangles.append_array(PackedVector3Array([a, b, c, a, c, d]))
		return true
	if _triangle_valid(a, b, d) and _triangle_valid(b, c, d):
		asphalt_triangles.append_array(PackedVector3Array([a, b, d, b, c, d]))
		return true
	return false


func _append_triangle(a: Vector3, b: Vector3, c: Vector3) -> bool:
	if not _triangle_valid(a, b, c):
		return false
	asphalt_triangles.append_array(PackedVector3Array([a, b, c]))
	return true


func _triangle_valid(a: Vector3, b: Vector3, c: Vector3) -> bool:
	var ab := b - a
	var ac := c - a
	return _winding * (ab.x * ac.z - ab.z * ac.x) > MIN_TRIANGLE_AREA_XZ


# 五次渐变使平行段与收束段交界处的横向速度、加速度都为零。
static func _taper_progress(parallel: float, t: float) -> float:
	var u := clampf((t - parallel) / maxf(1.0 - parallel, 0.00001), 0.0, 1.0)
	return u * u * u * (10.0 + u * (6.0 * u - 15.0))


# 用分支中心线的平面里程求纵坡。鼻端之后两条带共用主路标高。
func _apply_profile() -> void:
	var p := plan
	var stations := PackedFloat64Array([0.0])
	var previous := (branch[0][0] + branch[0][-1]) * 0.5
	for i in range(1, gore_row + 1):
		var center := (branch[i][0] + branch[i][-1]) * 0.5
		stations.append(stations[-1] + RampPlan.flat_distance(previous, center))
		previous = center
	var reach := maxf(stations[-1], 0.001)
	var g := p.gore_fraction
	var m0 := RoadMeshGeometry.limit_tangent(-p.grade_double * p.length_double, p.h_double, p.h_single)
	var m1 := RoadMeshGeometry.limit_tangent(p.grade_single * p.length_double, p.h_double, p.h_single)
	var slope := 6.0 * g * (1.0 - g) * (p.h_single - p.h_double) + (3.0 * g - 1.0) * (g - 1.0) * m0 + g * (3.0 * g - 2.0) * m1
	var b0 := RoadMeshGeometry.limit_tangent(-p.grade_branch * reach, p.h_branch, p.gore_height)
	var b1 := RoadMeshGeometry.limit_tangent(slope * reach / p.length_double, p.h_branch, p.gore_height)
	for i in range(rows + 1):
		var u := g * float(i) / gore_row if i <= gore_row else lerpf(g, 1.0, float(i - gore_row) / (rows - gore_row))
		var main_y := p.gore_height if i == gore_row else MeshChunkMath.hermite_scalar(p.h_double, p.h_single, m0, m1, u)
		var branch_y := main_y if i >= gore_row else MeshChunkMath.hermite_scalar(p.h_branch, p.gore_height, b0, b1, stations[i] / reach)
		for col in trunk[i].size():
			trunk[i][col].y = main_y
		for col in branch[i].size():
			branch[i][col].y = branch_y


# @AI:FN <=_solve ; closed wedge loop without duplicating the gore tip
func _build_gore_loop() -> void:
	gore_points = PackedVector3Array()
	gore_width_max = 0.0
	for i in range(0, gore_row + 1):
		gore_points.append(trunk[i][-1])
		gore_width_max = maxf(gore_width_max, RampPlan.flat_distance(trunk[i][-1], branch[i][0]))
	for i in range(gore_row - 1, -1, -1):
		gore_points.append(branch[i][0])
	gore_polygon = PackedVector2Array()
	for point in gore_points:
		gore_polygon.append(Vector2(point.x, point.z))


# @AI:FN <=_solve ; reject any non-finite grid vertex before paint runs on a worker
func _all_finite() -> bool:
	for row in trunk:
		for point in row:
			if not RampPlan._finite3(point):
				return false
	for row in branch:
		for point in row:
			if not RampPlan._finite3(point):
				return false
	return true


# @AI:FN <=_solve ; planar cubic Hermite between two port columns along flat tangents
static func hermite_xz(p0: Vector3, p1: Vector3, dir0: Vector3, dir1: Vector3, ratio: float, t: float) -> Vector3:
	var chord := RampPlan.flat_distance(p0, p1)
	var reach := chord * ratio
	if dir0.dot(dir1) < FOLD_DOT:
		reach *= 0.5
	var m0x := dir0.x * reach
	var m0z := dir0.z * reach
	var m1x := dir1.x * reach
	var m1z := dir1.z * reach
	var t2 := t * t
	var t3 := t2 * t
	var h00 := 2.0 * t3 - 3.0 * t2 + 1.0
	var h10 := t3 - 2.0 * t2 + t
	var h01 := -2.0 * t3 + 3.0 * t2
	var h11 := t3 - t2
	return Vector3(
		h00 * p0.x + h10 * m0x + h01 * p1.x + h11 * m1x,
		0.0,
		h00 * p0.z + h10 * m0z + h01 * p1.z + h11 * m1z
	)
