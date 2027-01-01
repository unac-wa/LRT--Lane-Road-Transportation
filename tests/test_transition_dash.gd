extends Node


func _ready() -> void:
	var ok := true
	for fixed in [false, true]:
		for mirror in [false, true]:
			if not await _branch(fixed, mirror):
				ok = false
	for widen in [false, true]:
		for reverse in [false, true]:
			for short in [false, true]:
				if not await _check(widen, reverse, short):
					ok = false
	var layout := MeshRibbon.dash_layout(37.0, 2.0, 6.0, true, true, 0.0, 0.0)
	ok = ok and is_equal_approx(layout.x, 1.0) and is_equal_approx(layout.y * 6.0, 37.0)
	print("transition dash PASS" if ok else "transition dash FAIL")
	get_tree().quit(0 if ok else 1)


func _check(widen: bool, reverse: bool, short: bool) -> bool:
	var graph := RoadGraph.new()
	add_child(graph)
	var mid := graph.add_node(Vector3.ZERO)
	var a := graph.add_edge(graph.add_node(Vector3(-37, 0, 0)), mid)
	var end := graph.add_node(Vector3(41, 0, 0))
	var b := graph.add_edge(end, mid) if reverse else graph.add_edge(mid, end)
	if widen:
		graph.set_lane_width(b, 0, 4.0)
	if short:
		for edge in [a, b]:
			for slot in [1, 3]:
				graph.set_marking_form(edge, slot, RoadEdge.MarkingForm.DASH_1_1)
	var builder := RoadMeshBuilder.new()
	add_child(builder)
	builder.setup(graph)
	await builder.mesh_rebuilt
	var ok := _continuous(builder, a, mid, b, short)
	if widen:
		for slide in [3.5, 5.25, 0.0]:
			graph.set_edge_end_offset(a, true, 0.0, slide)
			await builder.mesh_rebuilt
			ok = _continuous(builder, a, mid, b, short) and ok
		graph.set_edge_end_offset(b, reverse, 0.0, 4.75)
		await builder.mesh_rebuilt
		ok = _continuous(builder, a, mid, b, short) and ok
	builder.queue_free()
	graph.queue_free()
	return ok


func _continuous(builder: RoadMeshBuilder, a: int, mid: int, b: int, short: bool) -> bool:
	var spans: Array[Vector2] = []
	for parts in [builder.parts.edge_parts[a], builder.parts.node_parts[mid], builder.parts.edge_parts[b]]:
		var paint: SurfaceBuilder = parts.get(RoadMeshBuilder.LAYER_WHITE)
		if paint == null:
			continue
		var v := paint.triangles()
		for i in range(0, v.size(), 3):
			if absf(v[i].z - 3.5) > 0.6:
				continue
			var lo := minf(v[i].x, minf(v[i + 1].x, v[i + 2].x))
			var hi := maxf(v[i].x, maxf(v[i + 1].x, v[i + 2].x))
			spans.append(Vector2(lo, hi))
	spans.sort()
	var runs: Array[Vector2] = []
	for span in spans:
		if runs.is_empty() or runs[-1].y < span.x - 0.001:
			runs.append(span)
		else:
			runs[-1].y = maxf(runs[-1].y, span.y)
	var dash := 1.0 if short else 2.0
	var gap := 1.0 if short else 4.0
	var ok := runs.size() >= 5
	for i in range(1, runs.size() - 1):
		if absf(runs[i].y - runs[i].x - dash) > 0.05 or absf(runs[i].x - runs[i - 1].y - gap) > 0.1:
			ok = false
	if not ok:
		printerr("FAIL dash intervals ", runs)
	return ok


func _branch(fixed: bool, mirror: bool) -> bool:
	var graph := RoadGraph.new()
	add_child(graph)
	var mid := graph.add_node(Vector3.ZERO)
	var direction := -1.0 if mirror else 1.0
	var a := graph.add_edge(graph.add_node(Vector3(-37 * direction, 0, 0)), mid)
	var b := graph.add_edge(mid, graph.add_node(Vector3(41 * direction, 0, 0)))
	var builder := RoadMeshBuilder.new()
	add_child(builder)
	builder.setup(graph)
	await builder.mesh_rebuilt
	graph.add_lane(b, 0, fixed)
	graph.set_marking_form(b, 4, RoadEdge.MarkingForm.DASH_1_1)
	await builder.mesh_rebuilt
	var ok := _branch_geometry(builder, mid, a, b, direction)
	graph.set_edge_end_offset(a, true, 0.0, 3.5)
	await builder.mesh_rebuilt
	ok = _branch_geometry(builder, mid, a, b, direction) and ok
	builder.queue_free()
	graph.queue_free()
	return ok


func _branch_geometry(builder: RoadMeshBuilder, mid: int, a: int, b: int, direction: float) -> bool:
	var ok := false
	var added := false
	for item in builder._ctx.transition_paints:
		var wide: int = item.slot_a if item.edge_a == b else item.slot_b
		var narrow: int = item.slot_a if item.edge_a == a else item.slot_b
		if wide == 1:
			added = item.dashed and narrow != 3
		if wide == 4:
			ok = narrow == 3 and item.dashed
	# At 1.75 m from the node the short pattern is painted, the 2/4 pattern is in a gap.
	var white: SurfaceBuilder = builder.parts.node_parts[mid][RoadMeshBuilder.LAYER_WHITE]
	var vertices := white.triangles()
	var short_side := false
	var long_side := false
	for i in range(0, vertices.size(), 3):
		if vertices[i].z * direction < 2.6 or vertices[i].z * direction > 6.0:
			continue
		var lo := minf(vertices[i].x, minf(vertices[i + 1].x, vertices[i + 2].x))
		var hi := maxf(vertices[i].x, maxf(vertices[i + 1].x, vertices[i + 2].x))
		short_side = short_side or (lo <= 1.75 * direction and hi >= 1.75 * direction)
		long_side = long_side or (lo <= -1.75 * direction and hi >= -1.75 * direction)
	ok = ok and added
	if not ok or not short_side or long_side:
		printerr("FAIL branch paired=", ok, " short=", short_side, " long=", long_side)
	return ok and short_side and not long_side
