extends Node3D

# Isolate placement costs from road meshing and GPU uploads. No camera.
var curves: Dictionary[int, CurveSample] = {}


func _ready() -> void:
	Log.set_enabled(false)
	var graph := RoadGraph.new()
	add_child(graph)
	var props := SidewalkPropBuilder.new()
	props.street_facilities = true
	props.vegetation = false
	add_child(props)
	for i in 320:
		var a := Vector3((i % 20) * 100.0, 0, (i / 20) * 40.0)
		var b := a + Vector3.RIGHT * 90.0
		var eid := graph.add_edge(graph.add_node(a), graph.add_node(b))
		var curve := CurveSample.new()
		curve.points = PackedVector3Array([a, b])
		curve.cum = PackedFloat32Array([0, 90])
		curve.total = 90
		curve.half_width = 7
		curve.start_dir = Vector3.RIGHT
		curve.end_dir = Vector3.RIGHT
		curves[eid] = curve
	props.setup(graph, null)
	props._curve_source = func(eid: int) -> CurveSample: return curves[eid]
	for mode in ["full", "unchanged", "one_edge"]:
		var times: Array[int] = []
		for i in 11:
			if mode == "full":
				props.clear()
			elif mode == "one_edge":
				graph.edges[42].sidewalk_left = 2.5 if i % 2 == 0 else 3.0
			var start := Time.get_ticks_usec()
			props.rebuild()
			times.append(Time.get_ticks_usec() - start)
		times.sort()
		print(mode, " median ms ", times[5] / 1000.0, " cells ", props._cell_buckets.size())
	props.clear()
	var start_frame := Engine.get_process_frames()
	await props.rebuild(false, true)
	print("staged frames ", Engine.get_process_frames() - start_frame)
	get_tree().quit(0 if props._street_parts.size() == curves.size() else 1)
