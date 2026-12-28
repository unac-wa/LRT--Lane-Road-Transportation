class_name BuildingPlanState
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.plan_state|deps=block_record.gd,building_record.gd|callers=building_plan.gd,building_tool.gd,building_view.gd,building_access.gd,undo_history.gd,session_snapshot.gd,main.gd|risk=3
#@ai:tags=building,plan.state,snapshot,save,clone,undo

# @AI:INVARIANT next_id > every id in blocks and buildings
var next_id: int = 1
var blocks: Dictionary[int, BlockRecord] = {}
var buildings: Dictionary[int, BuildingRecord] = {}


func clone() -> BuildingPlanState:
	var copy := BuildingPlanState.new()
	copy.next_id = next_id
	for id: int in blocks:
		copy.blocks[id] = blocks[id].clone()
	for id: int in buildings:
		copy.buildings[id] = buildings[id].clone()
	return copy


func is_empty() -> bool:
	return blocks.is_empty() and buildings.is_empty()


func equals(other: BuildingPlanState) -> bool:
	if other == null or next_id != other.next_id or blocks.size() != other.blocks.size() or buildings.size() != other.buildings.size():
		return false
	for id: int in blocks:
		if not other.blocks.has(id) or not blocks[id].equals(other.blocks[id]):
			return false
	for id: int in buildings:
		if not other.buildings.has(id) or not buildings[id].equals(other.buildings[id]):
			return false
	return true


# @AI:SCHEMA returns {next_id:int ; blocks:{id:int -> BlockRecord.to_save()} ; buildings:{id:int -> BuildingRecord.to_save()}}
func to_save() -> Dictionary[String, Variant]:
	var block_rows := {}
	for id: int in blocks:
		block_rows[id] = blocks[id].to_save()
	var building_rows := {}
	for id: int in buildings:
		building_rows[id] = buildings[id].to_save()
	return {"next_id": next_id, "blocks": block_rows, "buildings": building_rows}
