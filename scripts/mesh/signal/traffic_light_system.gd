class_name TrafficLightSystem
extends Node3D

const SIGNAL_VIEW_END := 900.0
const SIGNAL_VIEW_END_MARGIN := 64.0
const ARM_HEIGHT := 5.55
const LENS_FRONT := 0.135
const LENS_VIEW_END := 320.0
const CAR := preload("res://models/streets/signal_car.res")
const BIKE := preload("res://models/streets/signal_bike.res")
const WALK := preload("res://models/streets/signal_walk.res")
const MAST := preload("res://models/streets/signal_mast.res")
const POST := preload("res://models/streets/signal_post.res")
const ARM := preload("res://models/streets/signal_arm.res")
const WAIT_BOARD := preload("res://models/streets/signal_wait.res")
const LED := preload("res://models/streets/signal_led.gdshader")
const STOP_ICON := preload("res://models/streets/signal_stop.res")
const STRIDE_ICON := preload("res://models/streets/signal_stride.res")
const CYCLE_ICON := preload("res://models/streets/signal_cycle.res")
const VEHICLE_HEAD_HEIGHT := 4.98
const PEDESTRIAN_HEAD_HEIGHT := 2.33
const PEDESTRIAN_POST_HEIGHT := 2.80
const PEDESTRIAN_POST_MESH_HEIGHT := 2.45


class Approach:
	var spec: SignalSpec
	var root: Node3D
	var vehicle_rig: Node3D
	var right_pole: MeshInstance3D
	var left_pole: MeshInstance3D
	var arm: MeshInstance3D
	var other_arm: MeshInstance3D
	var lanes: Array[SignalUnit] = []
	var pedestrians: Array[SignalUnit] = []


var _approaches: Dictionary[Vector2i, Approach] = {}
var _state_provider: Callable
var _deadline_provider: Callable
var _box_mesh: BoxMesh
var _top_mesh: QuadMesh
var _display_mesh: QuadMesh
var _amber_mesh: QuadMesh
var _display := ShaderMaterial.new()
var _clock := 0.0
var _lit: Array[StandardMaterial3D] = []


func set_signal_state_provider(provider: Callable, deadline: Callable = Callable()) -> void:
	_state_provider = provider
	_deadline_provider = deadline
	refresh_states()


func set_signal_clock(seconds: float) -> void:
	if seconds != _clock:
		_clock = seconds
		_display.set_shader_parameter(&"sim_seconds", seconds)


func rebuild(specs: Array[SignalSpec]) -> void:
	if not specs.is_empty():
		_ensure_resources()
	var next: Dictionary[Vector2i, Approach] = {}
	for spec in specs:
		var key := Vector2i(spec.node_id, spec.edge_id)
		var approach: Approach = _approaches.get(key)
		_approaches.erase(key)
		if approach != null and not approach.spec.same_layout(spec):
			_remove_approach(approach)
			approach = null
		if approach == null:
			approach = _build_approach(spec)
		_place_approach(approach, spec)
		next[key] = approach
	for key in _approaches:
		_remove_approach(_approaches[key])
	_approaches = next
	refresh_states()


func _ensure_resources() -> void:
	if _box_mesh != null:
		return
	_box_mesh = BoxMesh.new()
	_box_mesh.size = Vector3.ONE
	_top_mesh = QuadMesh.new()
	_top_mesh.size = Vector2(0.22, 0.061)
	_display.shader = LED
	_display.set_shader_parameter(&"sim_seconds", _clock)
	_display_mesh = QuadMesh.new()
	_display_mesh.size = Vector2(0.24, 0.51)
	_display_mesh.material = _display
	_amber_mesh = QuadMesh.new()
	_amber_mesh.size = Vector2(0.24, 0.24)
	_amber_mesh.material = _display
	for state in SignalUnit.STATE_COUNT:
		var color := SignalUnit.color_for(state)
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = 2.4
		_lit.append(material)


func _build_approach(spec: SignalSpec) -> Approach:
	var approach := Approach.new()
	var root := Node3D.new()
	root.name = "Approach_%d_%d" % [spec.node_id, spec.edge_id]
	add_child(root)
	approach.root = root
	if not spec.lane_slots.is_empty():
		var rig := _make_part(root, MAST)
		rig.name = "VehicleSignals"
		approach.vehicle_rig = rig
		approach.arm = _make_part(rig, ARM)
		approach.arm.position.y = ARM_HEIGHT
		for i in spec.lane_slots.size():
			var bike := spec.lane_kinds[i] == Lane.Kind.BIKE
			var unit := _build_head(rig, "Lane_%d" % spec.lane_slots[i], bike, false)
			if not bike and spec.lane_slots[i] in spec.straight_wait_slots:
				unit.wait_board = _make_part(unit.root, WAIT_BOARD)
				unit.wait_board.name = "StraightWaitBoard"
			approach.lanes.append(unit)
	if spec.has_crosswalk:
		approach.right_pole = _make_part(root, POST)
		approach.left_pole = _make_part(root, POST)
		var post_scale := PEDESTRIAN_POST_HEIGHT / PEDESTRIAN_POST_MESH_HEIGHT
		approach.right_pole.scale.y = post_scale
		approach.left_pole.scale.y = post_scale
		approach.pedestrians.append(_build_head(root, "CrosswalkRight", false, true))
		approach.pedestrians.append(_build_head(root, "CrosswalkLeft", false, true))
	return approach


func _build_head(parent: Node3D, head_name: String, bike: bool, pedestrian: bool) -> SignalUnit:
	var unit := SignalUnit.new()
	var head := _make_part(parent, WALK if pedestrian else (BIKE if bike else CAR))
	head.name = head_name
	unit.root = head
	unit.lamps.resize(SignalUnit.STATE_COUNT)
	var height := 0.51
	if pedestrian:
		height = 0.34
		unit.lamps[SignalUnit.State.RED] = _make_light(head, STOP_ICON, Vector3(0.0, 0.16, LENS_FRONT))
		unit.lamps[SignalUnit.State.GREEN] = _make_light(head, STRIDE_ICON, Vector3(0.0, -0.16, LENS_FRONT))
	else:
		var offset := Vector3(-0.22, 0.0, 0.0) if bike else Vector3(0.0, 0.27, 0.0)
		if bike:
			height = 0.16
		for state in [SignalUnit.State.RED, SignalUnit.State.YELLOW, SignalUnit.State.GREEN]:
			var pos := Vector3(0.0, 0.0, LENS_FRONT) + offset * (int(state) - SignalUnit.State.YELLOW)
			var face := _amber_mesh if state == SignalUnit.State.YELLOW else _display_mesh
			var lens := _make_light(head, CYCLE_ICON if bike else face, pos)
			if not bike:
				lens.position.y *= 0.5
				lens.set_instance_shader_parameter(&"band", float(state - SignalUnit.State.YELLOW))
			unit.lamps[state] = lens
		var entry := _make_light(head, _box_mesh, Vector3(0.0, -0.118 if bike else -0.455, LENS_FRONT))
		entry.scale = Vector3(0.28, 0.037, 0.006)
		unit.lamps[SignalUnit.State.ENTER_WAIT_AREA] = entry
	# Keep the top-down state indicator clear of the crossbar.
	unit.top = _make_light(head, _top_mesh, Vector3(0.0, height + 0.005, 0.098))
	unit.top.rotation.x = -PI * 0.5
	unit.top.visibility_range_end = SIGNAL_VIEW_END
	return unit


func _place_approach(approach: Approach, spec: SignalSpec) -> void:
	approach.spec = spec
	approach.root.position = spec.pos
	# Local +Z faces approaching drivers and +X is to their right.
	approach.root.rotation.y = atan2(spec.dir.x, spec.dir.z)
	if approach.vehicle_rig != null:
		approach.vehicle_rig.position = approach.root.transform.affine_inverse() * spec.vehicle_pole_pos
		# Keep each head aligned with the approaching lane as the mast shifts to the curb.
		var arm_min := 0.0
		var arm_max := 0.0
		for i in approach.lanes.size():
			var x := spec.lane_offsets[i] - approach.vehicle_rig.position.x
			var lane := approach.lanes[i]
			var turn := spec.lane_turns[i] if i < spec.lane_turns.size() else 0
			if lane.turn != turn and spec.lane_kinds[i] != Lane.Kind.BIKE:
				lane.turn = turn
				for state in 3:
					lane.lamps[state].set_instance_shader_parameter(&"turn", float(turn))
			var y := ARM_HEIGHT - 0.19 if spec.lane_kinds[i] == Lane.Kind.BIKE else VEHICLE_HEAD_HEIGHT
			lane.root.position = Vector3(x, y, 0.0)
			if lane.wait_board != null:
				# Prefer the right side, but clear the mast on short cantilevers.
				var offset := -0.99 if x < 0.0 and x > -1.75 else 0.99
				lane.wait_board.position.x = offset
				arm_min = minf(arm_min, x + offset - 0.36)
				arm_max = maxf(arm_max, x + offset + 0.36)
			arm_min = minf(arm_min, x - 0.2)
			arm_max = maxf(arm_max, x + 0.2)
		_place_arm(approach.arm, arm_min if arm_min < 0.0 else arm_max)
		if arm_min < 0.0 and arm_max > 0.0:
			if approach.other_arm == null:
				approach.other_arm = _make_part(approach.vehicle_rig, ARM)
			_place_arm(approach.other_arm, arm_max)
		elif approach.other_arm != null:
			approach.other_arm.queue_free()
			approach.other_arm = null
	if spec.has_crosswalk:
		approach.right_pole.position.x = spec.right_pole
		approach.left_pole.position.x = spec.left_pole
		var right := approach.pedestrians[0].root
		right.position = Vector3(spec.right_pole - 0.18, PEDESTRIAN_HEAD_HEIGHT, 0.0)
		right.rotation.y = -PI * 0.5
		var left := approach.pedestrians[1].root
		left.position = Vector3(spec.left_pole + 0.18, PEDESTRIAN_HEAD_HEIGHT, 0.0)
		left.rotation.y = PI * 0.5


func _place_arm(arm: MeshInstance3D, reach: float) -> void:
	arm.position = Vector3(reach * 0.5, ARM_HEIGHT, -0.25)
	arm.rotation.y = PI if reach < 0.0 else 0.0
	arm.scale.x = absf(reach)


func _remove_approach(approach: Approach) -> void:
	remove_child(approach.root)
	approach.root.queue_free()


func _make_light(root: Node3D, mesh: Mesh, pos: Vector3) -> MeshInstance3D:
	var light := _make_part(root, mesh)
	light.visible = false
	light.position = pos
	light.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	light.visibility_range_end = LENS_VIEW_END
	return light


func _make_part(root: Node3D, mesh: Mesh) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.visibility_range_end = SIGNAL_VIEW_END
	instance.visibility_range_end_margin = SIGNAL_VIEW_END_MARGIN
	root.add_child(instance)
	return instance


func refresh_states(changed: Callable = Callable()) -> void:
	var has_provider := _state_provider.is_valid()
	for key in _approaches:
		if changed.is_valid() and not changed.call(key.x):
			continue
		var approach := _approaches[key]
		var spec := approach.spec
		for i in approach.lanes.size():
			var state := int(_state_provider.call(spec.node_id, spec.edge_id, spec.lane_slots[i])) if has_provider else SignalUnit.State.OFF
			var unit := approach.lanes[i]
			_apply_state(unit, state)
			if spec.lane_kinds[i] == Lane.Kind.BIKE:
				continue
			var deadline := -1.0
			if _deadline_provider.is_valid() and state in [SignalUnit.State.RED, SignalUnit.State.GREEN]:
				deadline = _deadline_provider.call(spec.node_id, spec.edge_id, spec.lane_slots[i])
			if unit.deadline != deadline:
				unit.deadline = deadline
				unit.lamps[SignalUnit.State.RED].set_instance_shader_parameter(&"deadline", deadline)
				unit.lamps[SignalUnit.State.GREEN].set_instance_shader_parameter(&"deadline", deadline)
		if spec.has_crosswalk:
			var state := int(_state_provider.call(spec.node_id, spec.edge_id, -1)) if has_provider else SignalUnit.State.OFF
			for unit in approach.pedestrians:
				_apply_state(unit, state)


func _apply_state(unit: SignalUnit, state: int) -> void:
	if unit.state == state:
		return
	unit.state = state
	if unit.wait_board != null:
		var permission := 0.0
		if state == SignalUnit.State.ENTER_WAIT_AREA:
			permission = 1.0
		elif state in [SignalUnit.State.RED, SignalUnit.State.YELLOW]:
			permission = -1.0
		unit.wait_board.set_instance_shader_parameter(&"permission", permission)
	for color in SignalUnit.STATE_COUNT:
		var lamp := unit.lamps[color]
		if lamp == null:
			continue
		# The static housing already includes the dark glass behind each light.
		var walk_yellow := color == SignalUnit.State.RED and state == SignalUnit.State.YELLOW and unit.lamps[state] == null
		var wait_red := color == SignalUnit.State.RED and state == SignalUnit.State.ENTER_WAIT_AREA
		lamp.visible = color == state or wait_red or walk_yellow
		if unit.wait_board != null and color == SignalUnit.State.ENTER_WAIT_AREA:
			lamp.visible = false
		if lamp.visible and lamp.mesh != _display_mesh and lamp.mesh != _amber_mesh:
			lamp.material_override = _lit[state] if walk_yellow else _lit[color]
	unit.top.visible = state >= 0 and state < SignalUnit.STATE_COUNT
	if unit.top.visible:
		unit.top.material_override = _lit[state]
