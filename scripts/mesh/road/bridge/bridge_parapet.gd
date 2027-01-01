extends RefCounted

# 横断面以铺装外缘为原点，x 向桥外，y 向上。下托板与桥侧相接。
const WALL := [
	Vector2(0, -0.52), Vector2(0, 0.18), Vector2(0.105, 0.41),
	Vector2(0.145, 0.81), Vector2(0.17, 0.84), Vector2(0.33, 0.84),
	Vector2(0.36, 0.81), Vector2(0.36, -0.26), Vector2(0.32, -0.30),
]
const RAIL := [Vector2(0.18, 1.02), Vector2(0.18, 1.12), Vector2(0.32, 1.12), Vector2(0.32, 1.02)]
const STEEL := Color(0.43, 0.51, 0.57)
const POST_PITCH := 3.0


static func append_ramp(surface: SurfaceBuilder, p: RampPlan, start_height: float) -> void:
	# 只沿主路、分支的两条外缘延续。三条端面和导流区都保持开放。
	for main in [true, false]:
		var inner := PackedVector3Array()
		for row in range(p.surface.rows + 1):
			inner.append(p.surface.trunk[row][0] if main else p.surface.branch[row][-1])
		var start := p.port_double.lateral * p.double_outer_sign if main else p.port_branch.lateral * p.branch_outer_sign
		var end := p.port_single.lateral * (p.single_main_sign if main else p.single_branch_sign)
		var a := inner[0] + start * (p.double_outer_sw if main else p.branch_outer_sw)
		var b := inner[-1] + end * (p.single_main_sw if main else p.single_branch_sw)
		var outer := RampPaint.outer_sidewalk(inner, a, b)
		var sides := PackedVector3Array([start])
		for i in range(1, inner.size() - 1):
			var across := RoadGeometry.lateral(RoadGeometry.flat_normalized(inner[i + 1] - inner[i - 1]))
			sides.append(across if across.dot(sides[-1]) > 0.0 else -across)
		sides.append(end)
		append(surface, outer, sides, start_height)


static func append(surface: SurfaceBuilder, points: PackedVector3Array, sides: PackedVector3Array, start_height: float) -> void:
	var path := PackedVector3Array()
	var across := PackedVector3Array()
	for i in points.size():
		var above := points[i].y >= start_height
		if i > 0 and above != (points[i - 1].y >= start_height):
			var t := inverse_lerp(points[i - 1].y, points[i].y, start_height)
			var cut := points[i - 1].lerp(points[i], t)
			if path.is_empty() or path[-1].distance_to(cut) > RoadGeometry.EPS:
				path.append(cut)
				across.append(sides[i - 1].lerp(sides[i], t).normalized())
			if not above:
				_append_run(surface, path, across)
				path.clear()
				across.clear()
		if above and (path.is_empty() or path[-1].distance_to(points[i]) > RoadGeometry.EPS):
			path.append(points[i])
			across.append(sides[i])
	_append_run(surface, path, across)


static func _append_run(surface: SurfaceBuilder, points: PackedVector3Array, sides: PackedVector3Array) -> void:
	if points.size() < 2:
		return
	_sweep(surface, points, sides, WALL, Color.WHITE)
	_sweep(surface, points, sides, RAIL, STEEL)
	var length := 0.0
	for i in range(1, points.size()):
		length += points[i].distance_to(points[i - 1])
	if length < 0.25:
		return
	var pitch := length / ceilf(length / POST_PITCH)
	var next := pitch * 0.5
	for i in range(1, points.size()):
		var span := points[i].distance_to(points[i - 1])
		while next < span:
			var t := next / span
			var across := sides[i - 1].lerp(sides[i], t).normalized()
			var along := RoadGeometry.travel_from_lateral(across)
			along.y = (points[i].y - points[i - 1].y) * signf(along.dot(points[i] - points[i - 1])) / span
			var base := points[i - 1].lerp(points[i], t) + across * 0.25 + Vector3.UP * 0.84
			for axis in [across, along]:
				var half := (along if axis == across else across) * 0.045
				for sign_side in [-1.0, 1.0]:
					var normal: Vector3 = axis * sign_side
					var face := base + normal * 0.045
					var rise := Vector3.UP * 0.18
					_quad(surface, face - half, face + half, face + half + rise, face - half + rise, normal, STEEL)
			next += pitch
		next -= span


static func _sweep(surface: SurfaceBuilder, points: PackedVector3Array, sides: PackedVector3Array, profile: Array, color: Color) -> void:
	var caps := Geometry2D.triangulate_polygon(PackedVector2Array(profile))
	var previous := PackedVector3Array()
	for i in points.size():
		var ring := PackedVector3Array()
		for v: Vector2 in profile:
			ring.append(points[i] + sides[i] * v.x + Vector3.UP * v.y)
		if i > 0:
			var across := (sides[i - 1] + sides[i]).normalized()
			for j in ring.size():
				var delta: Vector2 = profile[j] - profile[j - 1]
				var normal := Vector3.UP * delta.x - across * delta.y
				_quad(surface, previous[j - 1], previous[j], ring[j], ring[j - 1], normal, color)
		if i == 0 or i == points.size() - 1:
			var normal := RoadGeometry.travel_from_lateral(sides[i])
			if normal.dot(points[i] - points[1 if i == 0 else i - 1]) < 0.0:
				normal = -normal
			for k in range(0, caps.size(), 3):
				surface.add_colored_tri(ring[caps[k]], ring[caps[k + 1]], ring[caps[k + 2]], normal, color)
		previous = ring


static func _quad(surface: SurfaceBuilder, a: Vector3, b: Vector3, c: Vector3, d: Vector3, outward: Vector3, color: Color) -> void:
	var normal := (b - a).cross(d - a).normalized()
	if normal.dot(outward) < 0:
		normal = -normal
	surface.add_colored_tri(a, b, c, normal, color)
	surface.add_colored_tri(a, c, d, normal, color)
