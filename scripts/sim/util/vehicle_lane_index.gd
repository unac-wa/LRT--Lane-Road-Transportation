extends RefCounted

# Lane -> vehicle slots in ascending station order. Slot membership uses lane + 1
# so that zero is the sentinel and resizing the column initializes new slots.
var order: Dictionary[int, PackedInt32Array] = {}
# Off-line pockets retain their route lane while following a separate queue.
var detached: Dictionary[int, bool] = {}
var _membership := PackedInt32Array()


func sync(lanes: PackedInt32Array, stations: PackedFloat32Array, lane_limit: int) -> void:
	var rows := lanes.size()
	if _membership.size() != rows:
		_membership.resize(rows)
	for lane: int in order.keys():
		var ids := order[lane]
		var in_bounds := lane_limit < 0 or lane < lane_limit
		var write := 0
		for read in ids.size():
			var id := ids[read]
			if in_bounds and lanes[id] == lane and not detached.has(id):
				if write != read:
					ids[write] = id
				write += 1
			elif _membership[id] == lane + 1:
				_membership[id] = 0
		if write == 0:
			order.erase(lane)
		elif write != ids.size():
			ids.resize(write)
			order[lane] = ids

	for id in rows:
		var lane := lanes[id]
		if lane < 0 or (lane_limit >= 0 and lane >= lane_limit) or _membership[id] == lane + 1 or detached.has(id):
			continue
		var ids: PackedInt32Array = order.get(lane, PackedInt32Array())
		var position := ids.size()
		if position > 0 and stations[ids[position - 1]] > stations[id]:
			position = _upper_bound(ids, stations, stations[id])
		ids.insert(position, id)
		order[lane] = ids
		_membership[id] = lane + 1


func tracks_slot_count(count: int) -> bool:
	return _membership.size() == count


# Moves made during simulation must be visible to other systems in the same tick.
# The caller supplies the vehicle immediately ahead or -1 to append.
func move(id: int, target: int, target_leader: int, slot_count: int) -> void:
	if id >= _membership.size():
		_membership.resize(slot_count)
	var source := _membership[id] - 1
	if source >= 0:
		var source_ids := order[source]
		source_ids.remove_at(source_ids.find(id))
		if source_ids.is_empty():
			order.erase(source)
		else:
			order[source] = source_ids
	if target >= 0:
		var target_ids: PackedInt32Array = order.get(target, PackedInt32Array())
		var insert_at := target_ids.find(target_leader) if target_leader >= 0 else target_ids.size()
		target_ids.insert(insert_at, id)
		order[target] = target_ids
	_membership[id] = target + 1


func lane_slice(lane: int) -> PackedInt32Array:
	return order.get(lane, PackedInt32Array())


func neighbors(lane: int, station: float, skip_id: int, stations: PackedFloat32Array) -> Vector2i:
	var ids := lane_slice(lane)
	var count := ids.size()
	var position := _upper_bound(ids, stations, station)
	var leader := ids[position] if position < count else -1
	var follower := ids[position - 1] if position > 0 else -1
	if leader == skip_id:
		leader = ids[position + 1] if position + 1 < count else -1
	if follower == skip_id:
		follower = ids[position - 2] if position > 1 else -1
	return Vector2i(leader, follower)


static func _upper_bound(ids: PackedInt32Array, stations: PackedFloat32Array, station: float) -> int:
	var lo := 0
	var hi := ids.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if stations[ids[mid]] <= station:
			lo = mid + 1
		else:
			hi = mid
	return lo
