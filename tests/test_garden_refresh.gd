extends SceneTree

const View = preload("res://scripts/building/building_view.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var view := View.new()
	root.add_child(view)
	var block := BlockRecord.new()
	block.id = 1
	block.boundary = PackedVector2Array([Vector2.ZERO, Vector2(80, 0),
		Vector2(80, 80), Vector2(0, 80)])
	block.settings = View.Community.settings("garden")
	block.settings.path_width = 2.0
	var original_seed := block.settings.seed
	var gate := View.AccessLink.new()
	gate.path = PackedVector3Array([Vector3.ZERO, Vector3.FORWARD])
	var entries: Array[View.AccessLink] = [gate]
	var inputs := View.GardenInputs.new(block, [], entries, [])
	gate.users.append(2)
	var same_geometry := inputs.matches(block, [], entries, [])
	gate.path[1] = Vector3.RIGHT
	var moved_gate := not inputs.matches(block, [], entries, [])
	var data := BuildingPlanState.new()
	data.blocks[block.id] = block
	var access := View.Access.Result.new()
	view.sync(data, access)
	var garden := view._gardens.get_child(0)
	var far := PackedVector2Array([Vector2(100, 100), Vector2(120, 100), Vector2(120, 120)])
	var roads := RoadSnapshot.new()
	roads.obstacles.append(far)
	view.sync(data, access, true, roads)
	var reused := not garden.is_queued_for_deletion()
	block.settings.seed = 9
	view.sync(data, access, true, null, null, true)
	view._process(0.0)
	var staged := not garden.is_queued_for_deletion()
	block.settings.seed = original_seed
	view.sync(data, access)
	var cancelled := view._pending_gardens.is_empty() and not garden.is_queued_for_deletion()
	block.settings.seed = 10
	view.sync(data, access, true, null, null, true)
	for i in 4:
		await process_frame
	var rebuilt := not is_instance_valid(garden) and view._gardens.get_child_count() == 1
	view.free()
	print("garden reuse=", reused, " invalidation=", rebuilt, " same_geometry=", same_geometry, " moved_gate=", moved_gate)
	quit(0 if reused and staged and cancelled and rebuilt and same_geometry and moved_gate else 1)
