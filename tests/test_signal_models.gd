extends SceneTree

var failures := 0
var current_state := SignalUnit.State.RED

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL: ", message)

func provider(_node: int, _edge: int, _slot: int) -> int:
	return current_state

func _initialize() -> void:
	call_deferred("run_checks")

func run_checks() -> void:
	_check_deadlines()
	var system := TrafficLightSystem.new()
	root.add_child(system)
	var spec := SignalSpec.new()
	spec.node_id = 1
	spec.edge_id = 2
	spec.pos = Vector3(10, 0, 20)
	spec.dir = Vector3.RIGHT
	spec.vehicle_pole_pos = Vector3(10, 0, 16)
	spec.lane_slots = PackedInt32Array([0, 1])
	spec.lane_kinds = PackedInt32Array([Lane.Kind.MOTOR, Lane.Kind.BIKE])
	spec.lane_offsets = PackedFloat32Array([-2, 2])
	spec.lane_turns = PackedInt32Array([-1, 0])
	spec.has_crosswalk = true
	spec.left_pole = -5
	spec.right_pole = 5
	system.set_signal_state_provider(provider, func(_n: int, _e: int, _s: int) -> float: return 23.0)
	system.set_signal_clock(18.0)
	system.rebuild([spec])
	var approach = system._approaches[Vector2i(1, 2)]
	check(approach.vehicle_rig.global_position.is_equal_approx(spec.vehicle_pole_pos), "mast placement")
	for i in 2:
		check(is_equal_approx(approach.vehicle_rig.position.x + approach.lanes[i].root.position.x, spec.lane_offsets[i]), "lane alignment %d" % i)
	var car: SignalUnit = approach.lanes[0]
	var bike: SignalUnit = approach.lanes[1]
	var walk: SignalUnit = approach.pedestrians[0]
	for head: SignalUnit in approach.pedestrians:
		check(is_equal_approx(head.root.position.y, 2.44), "raised pedestrian head")
	for post: MeshInstance3D in [approach.right_pole, approach.left_pole]:
		var bounds := post.get_aabb()
		check(is_zero_approx(post.position.y + bounds.position.y * post.scale.y), "pedestrian post starts at ground level")
		check(is_equal_approx(bounds.end.y * post.scale.y, 2.92), "pedestrian post reaches raised head")
	check(car.root.position.y + TrafficLightSystem.CAR.get_aabb().position.y >= 5.5, "vehicle clearance")
	check(car.root.position.y + TrafficLightSystem.WAIT_BOARD.get_aabb().position.y >= 5.5, "board clearance")
	check(car.turn == -1 and is_equal_approx(car.deadline, 23.0), "arrow and timer")
	check(is_equal_approx(system._display.get_shader_parameter(&"sim_seconds"), 18.0), "shared clock")
	check(approach.arm.transform.basis.determinant() > 0.0 and approach.arm.transform.basis.x.x < 0, "cantilever orientation")
	check(car.top.transform.basis.z.is_equal_approx(Vector3.UP), "street level hides top indicator")
	check(car.lamps[SignalUnit.State.RED].position.y > car.lamps[SignalUnit.State.GREEN].position.y, "car lamp order")
	check(bike.lamps[SignalUnit.State.RED].position.x < bike.lamps[SignalUnit.State.GREEN].position.x, "bike lamp order")
	for state in [SignalUnit.State.RED, SignalUnit.State.YELLOW, SignalUnit.State.GREEN, SignalUnit.State.ENTER_WAIT_AREA, SignalUnit.State.OFF]:
		current_state = state
		system.refresh_states()
		for unit: SignalUnit in [car, bike, walk]:
			for color in SignalUnit.STATE_COUNT:
				var lamp := unit.lamps[color]
				if lamp == null:
					continue
				var expected: bool = color == state or (color == SignalUnit.State.RED and state == SignalUnit.State.ENTER_WAIT_AREA) or (unit == walk and color == SignalUnit.State.RED and state == SignalUnit.State.YELLOW)
				check(lamp.visible == expected, "state %d lamp %d" % [state, color])
				if lamp.visible:
					if unit == car and color != SignalUnit.State.ENTER_WAIT_AREA:
						check(lamp.get_active_material(0) == system._display, "shared display shader")
						check(lamp.get_instance_shader_parameter(&"band") == float(color - 1), "LED color and position")
						check(lamp.get_instance_shader_parameter(&"turn") == -1.0, "LED left arrow")
						check(car.deadline == (23.0 if state in [SignalUnit.State.GREEN, SignalUnit.State.RED] else -1.0), "timer hidden on amber or wait")
						continue
					var expected_color := SignalUnit.color_for(state if unit == walk and state == SignalUnit.State.YELLOW else color)
					check((lamp.material_override as StandardMaterial3D).albedo_color.is_equal_approx(expected_color), "color %d lamp %d" % [state, color])
			check(unit.top.visible == (state != SignalUnit.State.OFF), "top indicator %d" % state)
	for mesh: ArrayMesh in [TrafficLightSystem.CAR, TrafficLightSystem.BIKE, TrafficLightSystem.WALK, TrafficLightSystem.MAST, TrafficLightSystem.POST, TrafficLightSystem.ARM]:
		var surface: Dictionary = mesh.get("_surfaces")[0]
		var lods: Array = surface.get("lods", [])
		check(not lods.is_empty(), "missing LOD " + mesh.resource_path)
		if not lods.is_empty():
			check((lods[1] as PackedByteArray).size() / 2 < mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size(), "LOD reduction " + mesh.resource_path)
	check(car.lamps[SignalUnit.State.RED].visibility_range_end == TrafficLightSystem.LENS_VIEW_END, "lens range")
	check(car.top.visibility_range_end == TrafficLightSystem.SIGNAL_VIEW_END, "top range")
	spec.vehicle_pole_pos = spec.pos
	system.rebuild([spec])
	check(approach.other_arm != null and approach.other_arm.transform.basis.x.x > 0.0, "two-sided cantilever")
	system.queue_free()
	print("signal models: ", "PASS" if failures == 0 else "FAIL %d" % failures)
	quit(0 if failures == 0 else 1)


func _check_deadlines() -> void:
	var clock := SignalController.new()
	var plan := SignalPlan.from_dict(1, {"offset": 1.5, "phases": [
		{"green": 7, "yellow": 2, "all_red": 1},
		{"green": 0, "yellow": 0, "all_red": 1},
		{"green": 4, "yellow": 0, "all_red": 0}
	]})
	var key := SignalPlan.lane_key(2, 0)
	plan.set_lane_mode(2, key, SignalPlan.Mode.GO)
	clock.set_plan(plan)
	var revision := clock.lamp_revision
	var other := plan.duplicate_plan()
	other.node_id = 2
	clock.set_plan(other)
	check(not clock.lamp_changed_since(1, revision) and clock.lamp_changed_since(2, revision), "refresh only edited junction")
	clock.remove_plan(2)
	check(clock.lamp_changed_since(2, revision), "removed junction goes dark")
	check(clock.lane_deadline(1, 0, key, false) == 9.5, "red across skipped and conflicting phases")
	check(clock.lane_deadline(1, 0, "2:1", false) < 0.0, "steady red stays blank")
	clock.tick(9.5)
	check(clock.lane_state(1, 0, key, false) == SignalPlan.State.GREEN, "green boundary")
	check(clock.lane_deadline(1, 0, key, false) == 13.5, "wrap to next cycle")
	plan.set_lane_mode(0, key, SignalPlan.Mode.GO)
	clock.set_plan(plan)
	check(clock.lane_deadline(1, 0, key, false) == 20.5, "adjacent green phases")
	clock.tick(11.0)
	check(clock.lane_state(1, 0, key, false) == SignalPlan.State.YELLOW, "amber boundary")
	check(clock.lane_deadline(1, 0, key, false) == 22.5, "amber duration")
	plan.set_lane_mode(2, key, SignalPlan.Mode.ENTER_WAIT)
	clock.set_plan(plan)
	clock.tick(2.0)
	check(clock.lane_deadline(1, 0, key, true) == 24.5, "valid waiting area releases first")
	check(clock.lane_deadline(1, 0, key, false) == 28.5, "invalid waiting area stays red")
