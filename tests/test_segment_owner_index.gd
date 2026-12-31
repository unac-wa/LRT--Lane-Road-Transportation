extends SceneTree

const SegmentIndex = preload("res://scripts/core/util/segment_owner_index.gd")


func _initialize() -> void:
	var index := SegmentIndex.new(16.0)
	var valid := index.nearest_owner(Vector2.ZERO) == -1
	var starts := PackedVector2Array([Vector2(0, -8), Vector2(0, 8), Vector2(-200, 20)])
	var ends := PackedVector2Array([Vector2(8, -8), Vector2(8, 8), Vector2(200, 20)])
	var owners := PackedInt32Array([8, 3, 12])
	var rng := RandomNumberGenerator.new()
	rng.seed = 4182
	for owner in range(20, 200):
		var a := Vector2(rng.randf_range(-100, 100), rng.randf_range(-100, 100))
		starts.append(a)
		ends.append(a + Vector2(rng.randf_range(0, 30), rng.randf_range(0, 30)))
		owners.append(owner)
	for i in owners.size():
		index.add_segment(starts[i], ends[i], owners[i])
	var queries := PackedVector2Array([Vector2(4, 0), Vector2(2, 22), Vector2(100000, -100000)])
	for i in 240:
		queries.append(Vector2(rng.randf_range(-170, 170), rng.randf_range(-170, 170)))
	for point in queries:
		var best := INF
		var winner := -1
		for i in owners.size():
			var t := Geometry2DUtil.closest_param_on_segment(point, starts[i], ends[i])
			var distance := point.distance_squared_to(starts[i].lerp(ends[i], t))
			if distance < best or (distance == best and owners[i] < winner):
				best = distance
				winner = owners[i]
		if index.nearest_owner(point) != winner:
			push_error("Closest segment differs from the linear reference at %s" % point)
			valid = false
	var tied := SegmentIndex.new(16.0)
	tied.add_segment(Vector2(0, -8), Vector2(8, -8), 8)
	tied.add_segment(Vector2(0, 8), Vector2(8, 8), 3)
	valid = valid and tied.nearest_owner(Vector2(4, 0)) == 3
	print("segment owner index: ALL PASS" if valid else "segment owner index: FAILED")
	quit(0 if valid else 1)
