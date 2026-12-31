extends Node3D

const Street := preload("res://scripts/mesh/props/street_prop_generator.gd")
const Buildings := preload("res://scripts/building/building_mesh.gd")
var camera := Camera3D.new()
var props := SidewalkPropBuilder.new()
var failed := false


func _check(value: bool, message: String) -> void:
	if not value:
		failed = true
		push_error(message)


func _ready() -> void:
	add_child(camera)
	camera.position = Vector3(32, 7, 6)
	camera.look_at(Vector3.ZERO)
	var graph := RoadGraph.new()
	add_child(graph)
	var center := graph.add_node(Vector3.ZERO)
	for axis: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
		var eid := graph.add_edge(center, graph.add_node(axis * 92))
		if axis.x != 0.0:
			graph.add_median(eid, 2)
			graph.set_lane_kind(eid, 2, Lane.Kind.MEDIAN_RAIL)
	var narrow := RoadDefaults.new()
	narrow.width = 7.0
	var lanes := LaneGroup.make_default()
	lanes.remove_lane_at(0)
	lanes.remove_lane_at(2)
	graph.add_edge(graph.add_node(Vector3(12, 0, 112)), graph.add_node(Vector3(75, 0, 112)), narrow, lanes)
	var builder := RoadMeshBuilder.new()
	add_child(builder)
	props.street_facilities = true
	props.vegetation = false
	add_child(props)
	builder.set_signal_state_provider(func(_nid: int, edge: int, lane: int) -> int:
		return SignalUnit.State.GREEN if (edge <= 2) == (lane >= 0) else SignalUnit.State.RED,
		func(_nid: int, _edge: int, _lane: int) -> float: return 5.0)
	builder.setup(graph)
	props.setup(graph, builder)
	for frame in 360:
		await get_tree().process_frame
		if builder.geometry_settled() and props._road_ready and not props._dirty and not props._placing and props._pending_cells.is_empty():
			break
	_check(props.prop_count() > 0, "street batches absent")
	var signal_head := await _check_lane_display(builder, graph, center)
	var counts := {}
	for group: Array in props._cell_buckets.values():
		for bucket: PropBucket in group:
			counts[bucket.species] = counts.get(bucket.species, 0) + bucket.instance_count()
			for i in bucket.instance_count():
				var tr := bucket.transform_at(i)
				_check(tr.basis.determinant() > 0.0 and tr.is_finite(), "mirrored or invalid prop")
				_check(is_equal_approx(tr.origin.y, MeshContext.CURB_HEIGHT), "off sidewalk")
	print("Street counts ", counts, " active batches ", props._active.size())
	for model in Street.Model.values():
		_check(counts.has(model), "missing model %s" % model)
	_check(counts.get(Street.PLATE_FIRST, 0) == 2, "missing E-W plates")
	_check(counts.get(Street.PLATE_FIRST + 2, 0) == 2, "missing N-S plates")
	var context := PropContext.new()
	context.edge = graph.edges[1]
	context.curve = builder.get_edge_curve(1)
	context.settings = SidewalkPropSettings.new()
	var config := FacilitySettings.new()
	config.side = FacilitySettings.Side.RIGHT
	config.spacing_m = 18.0
	config.pole_height_m = 6.0
	context.settings.lamps = config
	context.settings = SidewalkPropSettings.from_dict(context.settings.to_dict())
	_check(context.settings.lamps.spacing_m == 18.0, "lost placement settings")
	var lamps := 0
	for item in Street.new().generate(context):
		if item.species != Street.Model.LOCAL:
			continue
		lamps += 1
		_check(item.transform.origin.z < 0 and item.transform.basis.x.z > 0.99, "wrong lamp side")
	_check(lamps >= 3, "missing local lamps")
	camera.position = Vector3(0, 480, 0)
	props._refresh_visibility()
	_check(props.prop_count() == 0, "distance culling failed")
	if not OS.get_cmdline_user_args().is_empty() and not failed:
		await _preview(OS.get_cmdline_user_args()[0], signal_head)
	await _check_wait_board(builder, graph, center)
	# Reuse unaffected rows, then replace one edge and remove it entirely.
	var untouched: RefCounted = props._street_parts[5]
	var previous: RefCounted = props._street_parts[1]
	props.rebuild()
	_check(previous == props._street_parts[1], "cache miss for unchanged edge")
	graph.set_edge_prop_override(1, context.settings)
	await builder.mesh_rebuilt
	await _settle(builder)
	_check(previous != props._street_parts.get(1), "stale lamp overrides")
	_check(untouched == props._street_parts.get(5), "unrelated street rebuilt")
	graph.remove_edge(5)
	await builder.mesh_rebuilt
	await _settle(builder)
	_check(not props._street_parts.has(5), "stale deleted street")
	print("street facilities: ", "FAIL" if failed else "ALL PASS")
	get_tree().quit(1 if failed else 0)


func _settle(builder: RoadMeshBuilder) -> void:
	for frame in 500:
		await get_tree().process_frame
		if builder.geometry_settled() and not props._dirty and not props._placing and props._pending_cells.is_empty():
			return
	_check(false, "street rebuild timed out")


func _check_lane_display(builder: RoadMeshBuilder, graph: RoadGraph, center: int) -> Node3D:
	var key := Vector2i(center, 3)
	var approach := builder._traffic._approaches[key]
	var index := 0
	for i in approach.spec.lane_offsets.size():
		if approach.spec.lane_offsets[i] < approach.spec.lane_offsets[index]:
			index = i
	var head := approach.lanes[index]
	var slot := approach.spec.lane_slots[index]
	for arrow in [Lane.Arrow.RIGHT, Lane.Arrow.LEFT_STRAIGHT, Lane.Arrow.LEFT]:
		graph.set_lane_arrow(3, slot, arrow)
		await builder.mesh_rebuilt
		await _settle(builder)
		_check(builder._traffic._approaches[key].lanes[index] == head, "decal edit rebuilt the housing")
		var direction := 1 if arrow == Lane.Arrow.RIGHT else (-1 if arrow == Lane.Arrow.LEFT else 0)
		_check(head.turn == direction, "signal arrow stale on decal-only edit")
	_check(head.state == SignalUnit.State.RED and head.deadline == 5.0, "display time source")
	return head.root


func _check_wait_board(builder: RoadMeshBuilder, graph: RoadGraph, center: int) -> void:
	var key := Vector2i(center, 3)
	var approach := builder._traffic._approaches[key]
	var index := approach.spec.lane_kinds.find(Lane.Kind.MOTOR)
	var slot := approach.spec.lane_slots[index]
	var design := JunctionDesign.new()
	graph.set_lane_arrow(3, slot, Lane.Arrow.STRAIGHT)
	await builder.mesh_rebuilt
	await _settle(builder)
	design.set_wait_area(3, slot, JunctionDesign.WaitKind.STRAIGHT, 6.0)
	graph.set_junction_design(center, design)
	await builder.mesh_rebuilt
	await _settle(builder)
	approach = builder._traffic._approaches[key]
	var unit := approach.lanes[index]
	_check(unit.wait_board != null, "straight wait board missing")
	if unit.wait_board == null:
		return
	for other in approach.lanes:
		_check(other == unit or other.wait_board == null, "board on unrelated lane")
	for state: int in [SignalUnit.State.ENTER_WAIT_AREA, SignalUnit.State.RED, SignalUnit.State.YELLOW, SignalUnit.State.GREEN, SignalUnit.State.OFF]:
		builder.set_signal_state_provider(func(_n: int, _e: int, _s: int) -> int: return state)
		var allowed := state == SignalUnit.State.ENTER_WAIT_AREA
		var expected := 0.0 if state in [SignalUnit.State.OFF, SignalUnit.State.GREEN] else (1.0 if allowed else -1.0)
		_check(unit.wait_board.get_instance_shader_parameter(&"permission") == expected, "board state %d" % state)
		if state == SignalUnit.State.ENTER_WAIT_AREA:
			_check(unit.lamps[SignalUnit.State.RED].visible and not unit.lamps[state].visible, "red with entry sign")
		if not OS.get_cmdline_user_args().is_empty() and state in [SignalUnit.State.ENTER_WAIT_AREA, SignalUnit.State.RED, SignalUnit.State.GREEN]:
			var name_id := "wait_allow" if allowed else ("wait_dark" if state == SignalUnit.State.GREEN else "wait_stop")
			var target := unit.root.to_global(unit.wait_board.position * 0.61)
			await _shot(OS.get_cmdline_user_args()[0], name_id, target + unit.root.global_basis * Vector3(0.32,-0.48,2.28), target)
	design.set_wait_area(3, slot, JunctionDesign.WaitKind.LEFT, 6.0)
	graph.set_junction_design(center, design)
	await builder.mesh_rebuilt
	await _settle(builder)
	_check(builder._traffic._approaches[key].lanes[index].wait_board == null, "stale board after changing wait kind")


func _preview(folder: String, signal_head: Node3D) -> void:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-64, -32, 0)
	light.shadow_enabled = true
	light.light_energy = 1.28
	add_child(light)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("caddf1")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d6e5ff")
	env.ambient_light_energy = 0.65
	env.fog_enabled = true
	env.fog_density = 0.002
	env.fog_sky_affect = 0.0
	camera.environment = env
	camera.fov = 45
	get_viewport().msaa_3d = Viewport.MSAA_4X
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(800, 800)
	ground.mesh = plane
	var base := StandardMaterial3D.new()
	base.albedo_color = Color("778460")
	ground.material_override = base
	ground.position.y = -0.04
	add_child(ground)
	for i in 6:
		for side in [-1, 1]:
			for sign_x in [-1, 1]:
				var position_a := Vector2(sign_x * (25 + 24 * i), side * 23)
				var shape := PackedVector2Array()
				for point in [Vector2(-10,-7), Vector2(10,-7), Vector2(10,7), Vector2(-10,7)]:
					shape.append(position_a + point)
				var building := BuildingRecord.create(i, -1, shape, position_a - Vector2(0, 7 * side))
				building.floors = 5 + (i * 7) % 10
				building.profile = "garden"
				building.units = 2
				var instance := MeshInstance3D.new()
				instance.mesh = Buildings.build(building)
				add_child(instance)
	var viewport := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(viewport, true)
	await _shot(folder, "signal", signal_head.to_global(Vector3(0.55, -0.42, 1.87)), signal_head.global_position)
	await _shot(folder, "signal_arm", signal_head.to_global(Vector3(2.4, -2.8, 10)), signal_head.to_global(Vector3(3.6, -0.96, 0)))
	await _shot(folder, "avenue", Vector3(37, 3.2, 5), Vector3(8, 3.7, 1))
	await _scale_preview(folder)
	await _shot(folder, "crossing", Vector3(0, 2.9, 10), Vector3(11, 3.5, 4))
	await _shot(folder, "kerb", Vector3(24, 1.6, 10.2), Vector3(21, 1.1, 7.45))
	await _shot(folder, "local", Vector3(12, 3.5, 111), Vector3(32, 3.4, 113))
	for group: Array in props._cell_buckets.values():
		for bucket: PropBucket in group:
			if bucket.species == Street.Model.BIN and bucket.transform_at(0).origin.x > 12:
				var bin_pos := bucket.transform_at(0).origin
				await _shot(folder, "bin", bin_pos + Vector3(1.35, 1.1, 1.9), bin_pos + Vector3(-0.15, 0.5, 0))
	for group: Array in props._cell_buckets.values():
		for bucket: PropBucket in group:
			if bucket.species == Street.PLATE_FIRST and bucket.transform_at(0).origin.x > 0:
				var anchor := bucket.transform_at(0).origin
				await _shot(folder, "plate", anchor + Vector3(2.6, 1.7, 3.6), anchor + Vector3(0.75, 2.4, 0))


func _shot(folder: String, id: String, eye: Vector3, target: Vector3) -> void:
	camera.position = eye
	camera.look_at(target)
	var timings: Array[float] = []
	var rid := get_viewport().get_viewport_rid()
	for frame in 40:
		if frame % 8 == 0:
			props._refresh_visibility()
		await RenderingServer.frame_post_draw
		if frame >= 20:
			timings.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	timings.sort()
	print(id, " GPU median ms ", timings[10], " visible props ", props.prop_count())
	get_viewport().get_texture().get_image().save_png(folder.path_join(id + ".png"))

func _scale_preview(folder: String) -> void:
	var people := PedestrianStore.new()
	var walkers := preload("res://scripts/game/app/pedestrian_view.gd").new()
	add_child(walkers)
	for x: float in [11.8, 15.8, 17.2]:
		var id := people.alloc()
		people.position[id] = Vector3(x, MeshContext.CURB_HEIGHT, 8.85)
		people.direction[id] = Vector3.LEFT
	walkers.sync(people)
	var fleet := SimView.new()
	fleet.setup(null)
	add_child(fleet)
	for i in 2:
		var size := fleet._size_for(i)
		var origin := Vector3(13 + 6*i, size.y * 0.5, 5.3)
		fleet._multimesh.set_instance_transform(i, Transform3D(SimView._travel_basis(Vector3.LEFT, size), origin))
	fleet._multimesh.visible_instance_count = 2
	await _shot(folder, "scale", Vector3(2, 1.65, -9), Vector3(11, 2.85, 5))
	await _shot(folder, "scale_curb", Vector3(6, 1.55, 10.4), Vector3(13, 1.48, 6.8))
	fleet.queue_free()
	walkers.queue_free()
