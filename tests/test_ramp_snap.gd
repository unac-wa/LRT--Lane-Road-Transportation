extends Node

const RampSnap := preload("res://scripts/game/app/build/ramp_snap.gd")

var graph := RoadGraph.new()
var builder := RoadMeshBuilder.new()
var camera := Camera3D.new()
var failures := 0


func _add(height: float, rise := 0.0, sidewalk := false) -> int:
	var a := graph.add_node(Vector3.ZERO, height)
	var b := graph.add_node(Vector3.RIGHT * 100.0, height + rise)
	var eid := graph.add_edge(a, b, null, null, RoadEdge.Kind.SIDEWALK if sidewalk else RoadEdge.Kind.ROAD)
	var curve := CurveSample.new()
	curve.points = [Vector3(0, height, 0), Vector3(100, height + rise, 0)]
	curve.total = curve.points[0].distance_to(curve.points[1])
	curve.half_width = 7.0
	builder._ctx.edge_curves[eid] = curve
	builder._ctx.spatial_dirty = true
	return eid


func _check(ok: bool, message: String) -> void:
	if not ok:
		printerr(message)
		failures += 1


func _pick(point: Vector3, eid := -1) -> PointHit:
	return RampSnap.pick(builder, camera, camera.unproject_position(point), 0.0, eid)


func _ready() -> void:
	add_child(graph)
	builder.setup(graph)
	add_child(camera)
	camera.position = Vector3(50, 65, 65)
	camera.look_at(Vector3(50, 0, 0))
	var main := _add(5, 10)
	_add(0)
	var hit := _pick(Vector3(50, 10, 6.8))
	_check(hit.valid and hit.point.distance_to(Vector3(50, 10, 7)) < 0.01, "graded deck")
	_check(_pick(Vector3(50, 10, 5.5), main).point.distance_to(Vector3(50, 10, 7)) < 0.01, "inside lane")
	var probe := RampProbe.probe_endpoint(graph, builder.query_edges_near_segment, builder.get_edge_curve, hit.point, Vector3.RIGHT, hit.point.y, RampPort.Kind.DIVERGE)
	_check(probe.ok and probe.port.main_edge == main, "probe")
	_check(not _pick(Vector3(50, 10, 0), main).valid, "center")
	_check(not _pick(Vector3(50, 10, 11), main).valid, "outside")
	builder.get_edge_curve(main).offset_a = -2.0
	hit = _pick(Vector3(2, 5.2, -8), main)
	_check(hit.valid and hit.point.z < -8.5, "offset")
	_check(not _pick(Vector3(50, 15, 7), _add(15, 0, true)).valid, "sidewalk")
	_add(5, 10)
	_check(not _pick(Vector3(50, 10, 7)).valid, "ambiguous")
	var bend := _add(12)
	var curve := builder.get_edge_curve(bend)
	curve.p0 = curve.points[0]
	curve.p3 = curve.points[1]
	curve.ctrl_a = Vector3(30, 12, 20)
	curve.ctrl_b = Vector3(70, 12, 20)
	curve.points = [curve.p0, Vector3(50, 12, 15), curve.p3]
	curve.params = [0, 0.5, 1]
	curve.total = 2.0 * curve.p0.distance_to(curve.points[1])
	curve.cum = [0, curve.total * 0.5, curve.total]
	hit = _pick(Vector3(50, 12, 21), bend)
	_check(hit.valid and hit.point.distance_to(Vector3(50, 12, 22)) < 0.01, "outer curve seam")
	builder.free()
	print("ramp snap failures: ", failures)
	get_tree().quit(int(failures > 0))
