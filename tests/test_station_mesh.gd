extends Node

var published := false


func _ready() -> void:
	var graph := RoadGraph.new()
	add_child(graph)
	var eid := graph.add_edge(graph.add_node(Vector3.ZERO), graph.add_node(Vector3(140, 0, 0)))
	var edge: RoadEdge = graph.edges[eid]
	edge.width = 11.0
	edge.sidewalk_left = 2.0
	edge.lane_group.replace_lanes([Lane.new(3.5, Lane.Kind.MOTOR, true), Lane.new(3.5, Lane.Kind.MOTOR, false)])
	edge.bus_stops.append({"id": 1, "side": 1, "forward": false, "start": 60.0, "end": 120.0,
		"taper_in": 20.0, "taper_out": 15.0, "depth": 3.0, "bay": true, "platform": true, "dwell": 12.0})
	edge.lane_edits.append({"id": 1, "lane_id": edge.lane_group.lanes[0].uid, "kind": "add", "side": -1,
		"start": 10.0, "end": 50.0, "taper_in": 10.0, "taper_out": 10.0, "width": 3.0})
	var builder := RoadMeshBuilder.new()
	add_child(builder)
	builder.mesh_rebuilt.connect(func(): published = true)
	builder.setup(graph)
	for i in 900:
		if published:
			break
		await get_tree().process_frame
	var surface := SurfaceBuilder.new()
	var sidewalk := SurfaceBuilder.new()
	var curve := builder.get_edge_curve(eid)
	builder._edge_paint.build_edge_surface(eid, curve, surface, sidewalk)
	var areas := RoadAreaBuilder.new()
	areas.graph = graph
	areas.builder = builder
	var shape := areas._build_edge_shape(eid)
	areas.free()
	var white := SurfaceBuilder.new()
	builder._build_edge_markings(eid, curve, builder._collect_node_info(), white,
		SurfaceBuilder.new(), SurfaceBuilder.new(), SurfaceBuilder.new(), SurfaceBuilder.new())
	var ok := published and shape != null and not white.is_empty() and surface.quality_report().is_clean() and sidewalk.quality_report().is_clean()
	for point in [Vector3(60, 0, 5.5), Vector3(70, 0, 8), Vector3(80, 0, 10.5), Vector3(105, 0, 10.5), Vector3(120, 0, 5.5)]:
		ok = ok and _has_point(surface.triangles(), point) and _has_point(shape.get_faces(), point)
		ok = ok and _has_point(sidewalk.triangles(), point + Vector3(0, 0, 2))
	for v in white.triangles():
		ok = ok and v.z <= 5.51 + edge.bay_width(1, v.x) and v.z >= -5.51
	print("station mesh: ", "PASS" if ok else "FAIL")
	get_tree().quit(0 if ok else 1)


func _has_point(points: PackedVector3Array, target: Vector3) -> bool:
	for v in points:
		if absf(v.x - target.x) < 0.01 and absf(v.z - target.z) < 0.01:
			return true
	return false
