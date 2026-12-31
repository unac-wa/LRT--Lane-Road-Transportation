extends RefCounted

# Keep directed state IDs and priorities in separate packed columns. IDs can use
# 64 bits and priorities must retain float64 precision for stale-entry checks.
var _states := PackedInt64Array()
var _costs := PackedFloat64Array()
var popped_cost := 0.0


func is_empty() -> bool:
	return _states.is_empty()


func clear() -> void:
	_states.clear()
	_costs.clear()


func push(state: int, cost: float) -> void:
	var index := _states.size()
	_states.append(state)
	_costs.append(cost)
	if index == 0 or _costs[(index - 1) >> 1] <= cost:
		return
	while index > 0:
		var parent := (index - 1) >> 1
		if _costs[parent] <= cost:
			break
		_states[index] = _states[parent]
		_costs[index] = _costs[parent]
		index = parent
	_states[index] = state
	_costs[index] = cost


func pop() -> int:
	var top := _states[0]
	popped_cost = _costs[0]
	var last := _states.size() - 1
	var state := _states[last]
	var cost := _costs[last]
	_states.resize(last)
	_costs.resize(last)
	if last == 0:
		return top
	var index := 0
	while true:
		var left := index * 2 + 1
		if left >= last:
			break
		var child := left
		var right := left + 1
		if right < last and _costs[right] < _costs[left]:
			child = right
		if cost <= _costs[child]:
			break
		_states[index] = _states[child]
		_costs[index] = _costs[child]
		index = child
	_states[index] = state
	_costs[index] = cost
	return top
