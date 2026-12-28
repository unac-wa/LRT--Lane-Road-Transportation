extends SceneTree

const ViewScript = preload("res://scripts/game/app/pedestrian_view.gd")

class TestView extends ViewScript:
	var poses: Array[Transform3D] = []
	func _set_part(part: int, index: int, root_transform: Transform3D, offset: Vector3, size: Vector3, angle: float, color: Color) -> void:
		if poses.size() < PARTS:
			poses.resize(PARTS)
		poses[part] = root_transform * Transform3D(Basis(Vector3.RIGHT, angle).scaled_local(size), offset)
		super._set_part(part, index, root_transform, offset, size, angle, color)

func _initialize() -> void:
	var view := TestView.new()
	root.add_child(view)
	var store := PedestrianStore.new()
	var id := store.alloc()
	store.position[id] = Vector3(2, 3, 4)
	view.sync(store)
	assert(view._batches.size() == 6)
	for batch in view._batches:
		assert(batch.visible_instance_count == 1)
	assert(view.poses[0].origin.distance_to(Vector3(2, 4.5322, 4)) < 0.001)
	var leg := view.poses[4]
	view.sync(store)
	assert(view.poses[4].is_equal_approx(leg))
	store.stride[id] = 0.36
	view.sync(store)
	assert(not view.poses[4].is_equal_approx(leg))
	store.direction[id] = Vector3.RIGHT
	view.sync(store)
	assert(view.poses[0].basis.z.normalized().dot(Vector3.RIGHT) > 0.99)
	store.release(id)
	view.sync(store)
	for batch in view._batches:
		assert(batch.visible_instance_count == 0)
	view.queue_free()
	print("pedestrian view tests passed")
	quit()
