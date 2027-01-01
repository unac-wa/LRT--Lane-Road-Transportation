extends RefCounted

const Footprint := preload("res://scripts/mesh/road/bridge/bridge_footprint.gd")
const Parapet := preload("res://scripts/mesh/road/bridge/bridge_parapet.gd")
const CONCRETE_COLOR := Color(0.51, 0.51, 0.48)
const COLUMN_RADIUS := 0.54
const FOOTING_TOP := 0.17
const RING_SIDES := 16
const BEARING_COLOR := Color(0.17, 0.20, 0.22)

static var _concrete: StandardMaterial3D


static func build(edge_id: int, rows: Array[Array], width: Vector2, curve: CurveSample, stations: PackedFloat32Array, depth: float, footing_radius: float, material: Material) -> Node3D:
	var container := Node3D.new()
	container.name = "Bridge_%d" % edge_id
	if rows.is_empty() and stations.is_empty():
		return container
	var surface := SurfaceBuilder.new(SurfaceBuilder.SIDEWALK_UV_SCALE)
	for section: Array[Footprint.Ring] in rows:
		_append_deck(surface, section, width, depth)
	for station in stations:
		var ring := Footprint.Ring.new(curve, station)
		var ahead := RoadGeometry.point_at_station(curve, station + COLUMN_RADIUS)
		var behind := RoadGeometry.point_at_station(curve, station - COLUMN_RADIUS)
		var grade := (ahead.y - behind.y) / maxf(RoadGeometry.flat_distance(behind, ahead), RoadGeometry.EPS)
		_append_pier(surface, ring, depth, footing_radius, grade)
	var instance := MeshInstance3D.new()
	instance.name = "Concrete"
	instance.mesh = surface.build(_material() if material == null else material)
	container.add_child(instance)
	return container


static func _material() -> StandardMaterial3D:
	if _concrete == null:
		_concrete = StandardMaterial3D.new()
		_concrete.albedo_color = CONCRETE_COLOR
		_concrete.roughness = 0.92
		_concrete.vertex_color_use_as_albedo = true
	return _concrete


static func _append_deck(surface: SurfaceBuilder, rows: Array[Footprint.Ring], width: Vector2, depth: float) -> void:
	var top := Vector3.UP * (MeshContext.ROAD_Y - 0.006)
	var bottom := Vector3.UP * (MeshContext.ROAD_Y - depth)
	for index in rows.size() - 1:
		var a := rows[index]
		var b := rows[index + 1]
		var lo_a := a.center + a.lateral * width.x
		var hi_a := a.center + a.lateral * width.y
		var lo_b := b.center + b.lateral * width.x
		var hi_b := b.center + b.lateral * width.y
		var side := (a.lateral + b.lateral).normalized()
		var normal := (hi_a - lo_a).cross(lo_b - lo_a).normalized()
		if normal.y < 0.0:
			normal = -normal
		surface.add_quad(lo_a + top, lo_b + top, hi_b + top, hi_a + top, normal)
		surface.add_quad(lo_a + bottom, lo_b + bottom, hi_b + bottom, hi_a + bottom, -normal)
		surface.add_wall(lo_a + bottom, lo_b + bottom, depth - 0.006, -side)
		surface.add_wall(hi_a + bottom, hi_b + bottom, depth - 0.006, side)
	_append_cap(surface, rows[0], width, bottom, depth - 0.006, -1.0)
	_append_cap(surface, rows[-1], width, bottom, depth - 0.006, 1.0)
	for offset in [width.x, width.y]:
		var points := PackedVector3Array()
		var sides := PackedVector3Array()
		for row in rows:
			points.append(row.center + row.lateral * offset)
			sides.append(row.lateral * signf(offset))
		# 路段的起桥位置已按纵断面精确裁剪。
		Parapet.append(surface, points, sides, -INF)


static func _append_cap(surface: SurfaceBuilder, ring: Footprint.Ring, width: Vector2, bottom: Vector3, height: float, direction: float) -> void:
	var lo := ring.center + ring.lateral * width.x + bottom
	var hi := ring.center + ring.lateral * width.y + bottom
	surface.add_wall(lo, hi, height, RoadGeometry.travel_from_lateral(ring.lateral) * direction)


static func _append_pier(surface: SurfaceBuilder, ring: Footprint.Ring, depth: float, radius: float, grade: float) -> void:
	var underside := MeshContext.ROAD_Y + ring.center.y - depth
	# 矮墩按实际可用高度压缩墩头。半径始终不超过布墩校验的底座范围。
	var scale := minf((underside - FOOTING_TOP) / 1.4, 1.0)
	var profile := [
		Vector2(radius, -0.05), Vector2(radius, FOOTING_TOP - 0.06),
		Vector2(radius - 0.06, FOOTING_TOP), Vector2(COLUMN_RADIUS, FOOTING_TOP),
		Vector2(COLUMN_RADIUS, underside - scale * 1.13),
		Vector2(radius, underside - scale * 0.36), Vector2(radius, underside - scale * 0.17),
		Vector2(COLUMN_RADIUS, underside - scale * 0.17), Vector2(COLUMN_RADIUS, underside),
	]
	var along := RoadGeometry.travel_from_lateral(ring.lateral)
	var previous := PackedVector3Array()
	for j in profile.size():
		var section: Vector2 = profile[j]
		var current := PackedVector3Array()
		for i in RING_SIDES:
			var angle := TAU * i / RING_SIDES
			var point := ring.center + (ring.lateral * cos(angle) + along * sin(angle)) * section.x
			# 支座顶面随梁底纵坡，墩身竖直。
			point.y = section.y + (grade * sin(angle) * section.x if j == profile.size() - 1 else 0.0)
			current.append(point)
		if j > 0:
			var color := BEARING_COLOR if j == profile.size() - 1 else Color.WHITE
			for i in RING_SIDES:
				var a := previous[i - 1]
				var b := previous[i]
				var c := current[i]
				var d := current[i - 1]
				var normal := (b - a).cross(d - a).normalized()
				surface.add_colored_tri(a, b, c, normal, color)
				surface.add_colored_tri(a, c, d, normal, color)
		previous = current
