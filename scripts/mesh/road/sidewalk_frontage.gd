extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=mesh.sidewalk_frontage|deps=none|callers=building_roads.gd,road_snapshot.gd,sidewalk_join.gd|risk=3
#@ai:tags=sidewalk,frontage,span,mesh,surface,capture,rim

const MAX_STRIP_QUADS := 12
const EPS := 0.001
const AREA_EPS := 0.0005


class SidewalkSpan:
	var inner_a: Vector3
	var inner_b: Vector3
	var outer_a: Vector3
	var outer_b: Vector3
	var inner_a_xz: Vector2
	var inner_b_xz: Vector2
	var outer_a_xz: Vector2
	var outer_b_xz: Vector2
	var outer_ab_xz: Vector2
	var outer_len_sq := 0.0
	var axis_xz: Vector2
	var lateral_xz: Vector2
	var start_width := 0.0
	var end_width := 0.0
	var before := 0.0
	var after := 0.0
	var length := 0.0
	var run_first := 0
	var run_last := 0
	var edge := -1
	var source_span: SidewalkSpan
	var is_cap := false

	func _init(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
		inner_a = a
		inner_b = b
		outer_a = d
		outer_b = c
		inner_a_xz = Vector2(a.x, a.z)
		inner_b_xz = Vector2(b.x, b.z)
		outer_a_xz = Vector2(d.x, d.z)
		outer_b_xz = Vector2(c.x, c.z)
		length = RoadGeometry.flat_distance(d, c)
		outer_ab_xz = outer_b_xz - outer_a_xz
		outer_len_sq = outer_ab_xz.length_squared()
		if length > 0.0:
			axis_xz = outer_ab_xz / length
			lateral_xz = axis_xz.orthogonal()
			start_width = lateral_xz.dot(inner_a_xz - outer_a_xz)
			end_width = lateral_xz.dot(inner_b_xz - outer_b_xz)


# @AI:FN <=road_snapshot._captured_edge_surface ; sidewalk_join._rim ; walkable spans and footprint from one published surface
# SurfaceBuilder retains the unindexed world vertices sent to the mesh publisher.
static func _capture_edge(surface: SurfaceBuilder, obstacles: Array[PackedVector2Array], sidewalks: Array[SidewalkSpan], walkable: bool, include_obstacles := true) -> void:
	if surface == null:
		return
	var vertices := surface._verts
	var normals := surface._normals
	var run: Array[SidewalkSpan] = []
	var index := 0
	while index < vertices.size():
		if normals[index].y <= 0.5:
			index += 3
			continue
		var quad := _read_quad(vertices, normals, index)
		if quad == null:
			_finish_run(run, obstacles, sidewalks, walkable, include_obstacles)
			if include_obstacles:
				_append_triangle(obstacles, vertices[index], vertices[index + 1], vertices[index + 2])
			index += 3
			continue
		if not run.is_empty() and (quad.inner_a != run[-1].inner_b or quad.outer_a != run[-1].outer_b):
			_finish_run(run, obstacles, sidewalks, walkable, include_obstacles)
		run.append(quad)
		index += 6
	_finish_run(run, obstacles, sidewalks, walkable, include_obstacles)


# An edge ribbon emits inner/inner/outer/outer quads. SurfaceBuilder may flip
# each triangle but keeps its first vertex and the shared diagonal.
static func _read_quad(vertices: PackedVector3Array, normals: PackedVector3Array, index: int) -> SidewalkSpan:
	if index + 5 >= vertices.size() or normals[index + 3].y <= 0.5 or vertices[index] != vertices[index + 3]:
		return null
	var a := vertices[index]
	var b := vertices[index + 1]
	var c := vertices[index + 2]
	var d := vertices[index + 4]
	var last := vertices[index + 5]
	if c != d and c != last:
		var swap := c
		c = b
		b = swap
	if c == d:
		d = last
	elif c != last:
		return null
	return SidewalkSpan.new(a, b, c, d)


# @AI:FN <=sidewalk_join._rim ; contiguous walkable quads become one run
static func _index_run(run: Array[SidewalkSpan], sidewalks: Array[SidewalkSpan]) -> void:
	var total := 0.0
	for quad: SidewalkSpan in run:
		quad.before = total
		total += quad.length
	var first_span := sidewalks.size()
	for quad: SidewalkSpan in run:
		quad.after = total - quad.before - quad.length
		if quad.length > EPS:
			sidewalks.append(quad)
	for index in range(first_span, sidewalks.size()):
		sidewalks[index].run_first = first_span
		sidewalks[index].run_last = sidewalks.size() - 1


static func _finish_run(run: Array[SidewalkSpan], obstacles: Array[PackedVector2Array], sidewalks: Array[SidewalkSpan], walkable: bool, include_obstacles: bool) -> void:
	if walkable:
		_index_run(run, sidewalks)
	if not include_obstacles:
		run.clear()
		return
	for first in range(0, run.size(), MAX_STRIP_QUADS):
		var last := mini(first + MAX_STRIP_QUADS, run.size()) - 1
		var polygon := PackedVector2Array([_xz(run[first].inner_a)])
		for index in range(first, last + 1):
			polygon.append(_xz(run[index].inner_b))
		polygon.append(_xz(run[last].outer_b))
		for index in range(last, first - 1, -1):
			polygon.append(_xz(run[index].outer_a))
		if JunctionHull.is_simple(polygon) and _area(polygon) > AREA_EPS:
			obstacles.append(polygon)
			continue
		# Degenerate or folded quads still contribute their projected surface triangles.
		for index in range(first, last + 1):
			var quad := run[index]
			_append_triangle(obstacles, quad.inner_a, quad.inner_b, quad.outer_b)
			_append_triangle(obstacles, quad.inner_a, quad.outer_b, quad.outer_a)
	run.clear()


static func _append_triangle(obstacles: Array[PackedVector2Array], a: Vector3, b: Vector3, c: Vector3) -> void:
	var polygon := PackedVector2Array([_xz(a), _xz(b), _xz(c)])
	if _area(polygon) > AREA_EPS:
		obstacles.append(polygon)


# @AI:FN <=road_snapshot.capture ; footprint bounds, shared geometry helper
static func _bounds(polygon: PackedVector2Array) -> Rect2:
	return Geometry2DUtil.polygon_bounds(polygon)


static func _area(polygon: PackedVector2Array) -> float:
	var double_area := 0.0
	for index in range(1, polygon.size() - 1):
		double_area += (polygon[index] - polygon[0]).cross(polygon[index + 1] - polygon[0])
	return absf(double_area) * 0.5


static func _xz(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)
