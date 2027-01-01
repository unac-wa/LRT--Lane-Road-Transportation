extends RefCounted

# 屏幕投影只用于选择里程，不会移动原道路、控制点或相机。
var edge_id := -1
var anchor := NAN
var last := NAN
var _strip: MeshInstance3D


func clear() -> void:
	if is_instance_valid(_strip):
		_strip.queue_free()
		_strip = null
	edge_id = -1
	anchor = NAN
	last = NAN


func begin(id: int) -> void:
	clear()
	edge_id = id


func station(camera: Camera3D, curve: CurveSample, pixel: Vector2) -> float:
	var nearest := INF
	var result := NAN
	for i in range(1, curve.points.size()):
		var a := curve.points[i - 1]
		var b := curve.points[i]
		if camera.is_position_behind(a) or camera.is_position_behind(b):
			continue
		var p := camera.unproject_position(a)
		var q := camera.unproject_position(b)
		var delta := q - p
		if delta.length_squared() < 0.00001:
			continue
		var t := clampf((pixel - p).dot(delta) / delta.length_squared(), 0.0, 1.0)
		var gap := pixel.distance_to(p + t * delta)
		if gap >= nearest:
			continue
		var lateral := RoadGeometry.lateral(RoadGeometry.flat_normalized(b - a))
		var extent := q.distance_to(camera.unproject_position(b + lateral * curve.half_width))
		if is_nan(anchor) and gap > extent + 18.0:
			continue
		if camera.projection == Camera3D.PROJECTION_PERSPECTIVE:
			var za := -camera.to_local(a).z
			var zb := -camera.to_local(b).z
			t = t * za / lerpf(zb, za, t)
		result = lerpf(curve.cum[i - 1], curve.cum[i], t)
		nearest = gap
	return clampf(result, curve.trim_a, curve.total - curve.trim_b) if is_finite(result) else NAN


func preview(parent: Node3D, curve: CurveSample, value: float) -> void:
	last = value
	if not is_instance_valid(_strip):
		_strip = MeshInstance3D.new()
		_strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.albedo_color = Color(0.12, 0.85, 0.95, 0.52)
		_strip.material_override = material
		parent.add_child(_strip)
	var mesh := ImmediateMesh.new()
	var start := minf(anchor, value)
	var end := maxf(anchor, value)
	if end - start >= 0.01:
		mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		var steps := maxi(1, ceili((end - start) / 2.0))
		for i in steps + 1:
			var s := lerpf(start, end, float(i) / steps)
			var lat := RoadMeshGeometry.face_lateral(curve, s)
			var center := RoadGeometry.point_at_station(curve, s) + lat * curve.offset_at(s) + Vector3.UP * (MeshContext.MARK_Y + 0.08)
			mesh.surface_add_vertex(center - lat * curve.half_width)
			mesh.surface_add_vertex(center + lat * curve.half_width)
		mesh.surface_end()
	_strip.mesh = mesh
