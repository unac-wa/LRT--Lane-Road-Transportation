extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=access.link|deps=none|callers=building_roads.gd,building_access.gd,pedestrian_graph.gd,walk_query.gd|risk=2
#@ai:tags=building,access,link,door,entry,record

enum Kind { DOOR, ENTRY }

var path: PackedVector3Array = PackedVector3Array()
var corridor: PackedVector2Array = PackedVector2Array()
var rim: PackedVector3Array = PackedVector3Array()
var users: PackedInt32Array = PackedInt32Array()
var width: float = 0.0
var kind: Kind = Kind.DOOR


func is_empty() -> bool:
	return path.is_empty()
