extends RefCounted


static func append_point(path: PackedVector3Array, point: Vector3, epsilon: float) -> void:
	if path.is_empty() or path[-1].distance_squared_to(point) > epsilon * epsilon:
		path.append(point)


static func length(path: PackedVector3Array) -> float:
	var result := 0.0
	for i in range(1, path.size()):
		result += path[i - 1].distance_to(path[i])
	return result
