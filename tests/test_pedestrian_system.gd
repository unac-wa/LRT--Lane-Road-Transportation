extends SceneTree

var _failures := 0


func _initialize() -> void:
	var world := SimWorld.new()
	# Two queues converge on a triangular wait. Only one cycle member
	# takes precedence, and neither upstream walker skips the queue.
	world.walking._leaders = PackedInt32Array([3, 2, 3, 1, 2, -1])
	world.walking._break_wait_cycles()
	_check(world.walking._leaders == PackedInt32Array([3, -1, 3, 1, 2, -1]), "循环等待仅放行环内一人")
	var store := world.pedestrians
	var route := PackedVector3Array([Vector3.ZERO, Vector3(0, 0, 4), Vector3(5, 0.14, 4)])
	world.publish_walks({7: route})
	world.advance(0.05)
	_check(store.count() == 1 and store.path[0] == 7, "无机动车车道也能出行")
	world.set_speed_scale(0)
	var at := store.position[0]
	world.advance(2.0)
	_check(store.position[0] == at and store.count() == 1, "暂停不推进也不增员")
	world.set_speed_scale(2)
	world.advance(0.1)
	_check(is_equal_approx(store.stride[0], store.speed[0] * 0.2), "倍速使用统一固定步长")
	world.publish_walks({7: route, 9: PackedVector3Array([Vector3(3, 0, 0), Vector3(3, 0, 4)])})
	_check(store.count() == 1 and store.position[0] != at, "未变路线保留位置")
	world.publish_walks({7: PackedVector3Array([Vector3.ZERO, Vector3.LEFT])})
	_check(store.count() == 0 and store.path[0] == -1, "路线变化释放旧实体")
	world.publish_walks({})
	world.publish_walks({7: route})
	var turned := false
	var came_back := false
	for frame in 600:
		world.step(0.05)
		for id in store.path.size():
			if store.path[id] < 0:
				continue
			turned = turned or store.direction[id].x > 0.9
			came_back = came_back or store.state[id] == 1
			_check(store.position[id].is_finite() and store.direction[id].is_normalized(), "姿态有效")
	_check(turned and came_back and world.stats().walk_arrivals >= 3, "折线行走、返程和到达回收")
	world.publish_walks({})
	_check(store.count() == 0, "空路网清理行人")
	var paths := {}
	for i in 180:
		paths[i + 1] = PackedVector3Array([Vector3(i * 2, 0, 0), Vector3(i * 2, 0, 500)])
	world.publish_walks(paths)
	var straight := world.walking.routes[1]
	_check(straight.outbound[1].distance_to(straight.inbound[-2]) > 0.5, "两点直线路线也分出往返步行线")
	for i in 1800:
		world.step(0.05)
	_check(store.count() == world.walking.LIMIT and store.path.size() == world.walking.LIMIT, "高需求受上限限制并复用槽位")
	world.free()
	print("pedestrian system: ", "ALL PASS" if _failures == 0 else "FAIL %d" % _failures)
	quit(int(_failures > 0))


func _check(ok: bool, detail: String) -> void:
	if not ok:
		push_error(detail)
		_failures += 1
