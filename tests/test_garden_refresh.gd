extends SceneTree

const View = preload("res://scripts/building/building_view.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var view := View.new()
	root.add_child(view)
	var block := {"id": 1, "boundary": PackedVector2Array([Vector2.ZERO, Vector2(80, 0),
		Vector2(80, 80), Vector2(0, 80)]), "settings": {"profile": "garden", "path_width": 2.0}}
	var data := {"buildings": {}, "blocks": {1: block}}
	var access := {"links": []}
	view.sync(data, access)
	var garden := view._gardens.get_child(0)
	var far := PackedVector2Array([Vector2(100, 100), Vector2(120, 100), Vector2(120, 120)])
	view.sync(data, access, true, {"obstacles": [far]})
	var reused := not garden.is_queued_for_deletion()
	block.settings.seed = 9
	view.sync(data, access, true, {}, {}, true)
	view._process(0.0)
	var staged := not garden.is_queued_for_deletion()
	block.settings.erase("seed")
	view.sync(data, access)
	var cancelled := view._pending_gardens.is_empty() and not garden.is_queued_for_deletion()
	block.settings.seed = 10
	view.sync(data, access, true, {}, {}, true)
	for i in 4:
		await process_frame
	var rebuilt := not is_instance_valid(garden) and view._gardens.get_child_count() == 1
	view.free()
	print("garden reuse=", reused, " invalidation=", rebuilt)
	quit(0 if reused and staged and cancelled and rebuilt else 1)
