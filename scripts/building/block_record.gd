class_name BlockRecord
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.block_record|deps=block_settings.gd|callers=building_plan_state.gd,building_plan.gd,community_spec.gd,building_access.gd,building_view.gd,community_frontage.gd,community_garden.gd,building_tool.gd|risk=2
#@ai:tags=building,block,record,boundary,sidewalk,save


# @AI:VAR block data: id, block outline, generation settings and owned road edges
var id: int = 0
var boundary: PackedVector2Array = PackedVector2Array()
var settings: BlockSettings = BlockSettings.new()
var sidewalk_edges: PackedInt32Array = PackedInt32Array()


func clone() -> BlockRecord:
	var copy := BlockRecord.new()
	copy.id = id
	copy.boundary = boundary.duplicate()
	copy.settings = settings.clone()
	copy.sidewalk_edges = sidewalk_edges.duplicate()
	return copy


func equals(other: BlockRecord) -> bool:
	if other == null:
		return false
	return id == other.id and boundary == other.boundary and settings.equals(other.settings) \
		and sidewalk_edges == other.sidewalk_edges


# @AI:SCHEMA id:int ; boundary:PackedVector2Array ; settings:Dictionary ; sidewalk_edges:Array[int]
func to_save() -> Dictionary[String, Variant]:
	return {"id": id, "boundary": boundary, "settings": settings.to_save(), "sidewalk_edges": Array(sidewalk_edges)}
