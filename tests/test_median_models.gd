extends Node3D

const KINDS := [Lane.Kind.MEDIAN_RAIL, Lane.Kind.MEDIAN_HIGHWAY, Lane.Kind.MEDIAN_GREEN]


func _ready() -> void:
	var graph := RoadGraph.new()
	for i in KINDS.size():
		var z := 24.0 * i
		var a := graph.add_node(Vector3(0, 0, z))
		var b := graph.add_node(Vector3(42, 0, z))
		var edge := graph.add_edge(a, b)
		var slot := graph.add_median(edge, 2)
		graph.set_lane_kind(edge, slot, KINDS[i])
		if i == 1:
			graph.set_edge_curve(edge, Vector3(14, 0, 0), Vector3(-12, 0, 6))
			graph.set_node_height(b, 1.0)
		if i == 2:
			graph.set_lane_width(edge, slot, 2.2)
	# A rail in the last slot must survive the edge-line inset and stop before the T.
	var junction := graph.add_node(Vector3(42, 0, -48))
	var outer := graph.add_edge(graph.add_node(Vector3(0, 0, -48)), junction)
	graph.set_lane_kind(outer, graph.add_median(outer), Lane.Kind.MEDIAN_HIGHWAY)
	graph.add_edge(junction, graph.add_node(Vector3(82, 0, -48)))
	graph.add_edge(junction, graph.add_node(Vector3(42, 0, -84)))
	var builder := RoadMeshBuilder.new()
	add_child(builder)
	builder.setup(graph)
	await builder.mesh_rebuilt
	for frame in 120:
		await get_tree().process_frame
		if builder.geometry_settled() and builder.planner.compose_pending() == 0:
			break
	var found := {}
	var outer_end := -INF
	for node in builder.find_children("Median*", "MeshInstance3D", true, false):
		var mesh: ArrayMesh = node.mesh
		if mesh == null or mesh.get_surface_count() == 0:
			continue
		var data := mesh.surface_get_arrays(0)
		var colors: PackedColorArray = data[Mesh.ARRAY_COLOR]
		var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
		if colors.size() != vertices.size():
			push_error("Lost vertex colours during sector composition")
			get_tree().quit(1)
			return
		for j in vertices.size():
			var p := vertices[j]
			if p.z < -30:
				outer_end = maxf(outer_end, p.x)
			elif p.y > 0.35:
				found[roundi(p.z / 24.0)] = true
	print("Median roads ", found, " outer end ", outer_end)
	if found.size() != 3 or outer_end < 10.0 or outer_end > 35.0 or not _narrow_bed():
		get_tree().quit(1)
		return
	if not _check_posts() or not _check_lod(builder.publisher):
		get_tree().quit(1)
		return
	if not await _check_drag_median(builder, graph, graph.edges.keys()[0], MeshContext.LAYER_MEDIAN_RAIL) \
			or not await _check_drag_median(builder, graph, graph.edges.keys()[2], MeshContext.LAYER_MEDIAN_GREEN):
		push_error("Expected a simplified median during drag and full detail after release")
		get_tree().quit(1)
		return
	if OS.get_cmdline_user_args().has("bench"):
		_benchmark()
	elif not OS.get_cmdline_user_args().is_empty():
		await _preview(OS.get_cmdline_user_args()[0])
	print("median models: ALL PASS")
	get_tree().quit()


func _check_drag_median(builder: RoadMeshBuilder, graph: RoadGraph, eid: int, layer: String) -> bool:
	var nid: int = graph.edges[eid].b
	var original: SurfaceBuilder = builder.parts.edge_parts[eid][layer]
	builder.set_dragging(true)
	builder.set_geometry_dragging(true)
	graph.move_node(nid, graph.nodes[nid] + Vector3(0, 0, 2))
	var preview: SurfaceBuilder = original
	for frame in 240:
		await get_tree().process_frame
		preview = builder.parts.edge_parts[eid][layer]
		if preview != original:
			break
	builder.set_dragging(false)
	builder.set_geometry_dragging(false)
	for frame in 240:
		await get_tree().process_frame
		if builder.geometry_settled():
			break
	var final: SurfaceBuilder = builder.parts.edge_parts[eid][layer]
	print(layer, " vertices before/drag/after ", original._verts.size(), "/", preview._verts.size(), "/", final._verts.size())
	return builder.geometry_settled() and preview != original and final != preview \
		and not preview.is_empty() and preview._verts.size() * 4 < final._verts.size()


func _narrow_bed() -> bool:
	var painter := MeshEdgePaint.new()
	var bed := SurfaceBuilder.new()
	var lo := PackedVector3Array([Vector3.ZERO, Vector3(4, 1, 0)])
	var hi := PackedVector3Array([Vector3(0, 0, 0.55), Vector3(4, 1, 0.55)])
	painter.build_median_strip_points(lo, hi, Lane.Kind.MEDIAN_GREEN, bed, true)
	var bounds := bed.bounds()
	return bounds.position.z >= -0.001 and bounds.end.z <= 0.551 and bounds.end.y > 1.3 and bounds.end.y < 1.7


func _preview(folder: String) -> void:
	var grass := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(500, 500)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("677655")
	plane.material = mat
	grass.mesh = plane
	grass.position.y = -0.05
	add_child(grass)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -35, 0)
	sun.shadow_enabled = true
	sun.light_energy = 1.2
	add_child(sun)
	var camera := Camera3D.new()
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color("bad7ec")
	camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	camera.environment.ambient_light_color = Color.WHITE
	camera.environment.ambient_light_energy = 0.55
	camera.fov = 45
	add_child(camera)
	var viewport := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(viewport, true)
	for i in KINDS.size():
		var origin := Vector3(0, 0, 24 * i)
		camera.position = origin + Vector3(0.3, 1.9 if i < 2 else 2.7, 3.2 if i < 2 else 4.2)
		camera.look_at(origin + Vector3(5, 0.52, 0))
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var samples: Array[float] = []
		for frame in 35:
			await RenderingServer.frame_post_draw
			if frame >= 10:
				samples.append(RenderingServer.viewport_get_measured_render_time_gpu(viewport))
		samples.sort()
		print("View ", i, " median GPU ms ", samples[12])
		var img := get_viewport().get_texture().get_image()
		img.save_png(folder.path_join("median%d.png" % i))


func _benchmark() -> void:
	var painter := MeshEdgePaint.new()
	for kind: int in KINDS:
		var width := 1.5 if kind == Lane.Kind.MEDIAN_GREEN else 0.25
		var lo := PackedVector3Array([Vector3.ZERO, Vector3(120, 0, 0)])
		var hi := PackedVector3Array([Vector3(0, 0, width), Vector3(120, 0, width)])
		var builds: Array[int] = []
		var uploads: Array[int] = []
		var tris := 0
		for repeat in 7:
			var surface := SurfaceBuilder.new()
			var start := Time.get_ticks_usec()
			painter.build_median_strip_points(lo, hi, kind, surface, true)
			var built := Time.get_ticks_usec()
			var mesh := surface.build(null)
			uploads.append(Time.get_ticks_usec() - built)
			builds.append(built - start)
			tris = mesh.surface_get_array_len(0) / 3
		builds.sort()
		uploads.sort()
		print("BENCH 120m ", kind, " build_us=", builds[3], " upload_us=", uploads[3], " tris=", tris)


func _check_posts() -> bool:
	var surface := SurfaceBuilder.new()
	MeshEdgePaint.new().build_median_strip_points(
		PackedVector3Array([Vector3.ZERO, Vector3(9, 0, 0)]),
		PackedVector3Array([Vector3(0, 0, 0.25), Vector3(9, 0, 0.25)]),
		Lane.Kind.MEDIAN_RAIL, surface, true)
	# The blue/white split is unique to the upright pickets. Count their two X faces.
	var xs: Array[float] = []
	for point in surface.triangles():
		if absf(point.y - 0.3775) < 0.001 and not xs.has(point.x):
			xs.append(point.x)
	xs.sort()
	var previous := 0.125
	for i in range(0, xs.size() - 1, 2):
		var center := (xs[i] + xs[i + 1]) * 0.5
		if center - previous > 0.26:
			return false
		previous = center
		if previous > 2.8 and previous < 3.0:
			previous = 3.125
		elif previous > 5.8 and previous < 6.0:
			previous = 6.125
	print("Urban pickets on 3 panels: ", xs.size() / 2)
	return xs.size() == 76 and absf(8.875 - previous - 0.225) < 0.005


func _check_lod(publisher: MeshSectorPublisher) -> bool:
	for layer in [MeshContext.LAYER_MEDIAN_RAIL, MeshContext.LAYER_MEDIAN_GREEN]:
		var near := publisher._compose_cell(layer, SectorLod.CELL_NEAR, Vector2i.ZERO)
		var mid := publisher._compose_cell(layer, SectorLod.CELL_MID, Vector2i.ZERO)
		print(layer, " near/mid triangles ", near._verts.size() / 3, "/", mid._verts.size() / 3)
		if mid.is_empty() or mid._verts.size() >= near._verts.size() / 2:
			return false
	return true
