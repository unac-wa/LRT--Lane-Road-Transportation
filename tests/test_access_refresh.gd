extends SceneTree

const Roads = preload("res://scripts/building/building_roads.gd")
const Access = preload("res://scripts/building/building_access.gd")


func _initialize() -> void:
	var lines: Array[PackedVector2Array] = []
	for x in [0, 150, 200, 250]:
		var line := PackedVector2Array()
		for i in 301:
			line.append(Vector2(x, i))
		lines.append(line)
	var roads := Roads.with_networks(RoadSnapshot.new(), lines, 2.0, PackedInt32Array([1, 2, 3, 4]))
	var block := BlockRecord.new()
	block.id = 1
	block.sidewalk_edges = PackedInt32Array([1])
	block.settings.path_width = 2.0
	block.boundary = PackedVector2Array([Vector2(-5, -5), Vector2(5, -5), Vector2(5, 305), Vector2(-5, 305)])
	var state := BuildingPlanState.new()
	state.blocks[block.id] = block
	var row := BuildingRecord.new()
	row.id = 1
	row.block_id = block.id
	row.entrance = Vector2(1, 50)
	state.buildings[row.id] = row
	var start := Time.get_ticks_usec()
	var result := Access.solve(state, roads)
	var ms := (Time.get_ticks_usec() - start) / 1000.0
	print("Access refresh: ", ms, " ms, connected=", result.connected, " links=", result.links.size())
	quit(0 if ms < 200 and result.connected.has(1) and result.links.is_empty() else 1)
