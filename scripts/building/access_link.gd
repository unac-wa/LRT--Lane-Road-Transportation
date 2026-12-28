extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=access.link|deps=none|callers=building_roads.gd,building_access.gd,pedestrian_graph.gd,walk_query.gd|risk=2
#@ai:tags=building,access,link,door,entry,record

enum Kind { DOOR, ENTRY }

# @AI:VAR route geometry: polyline, footprint corridor and sidewalk rim strip
var path: PackedVector3Array = PackedVector3Array()
var corridor: PackedVector2Array = PackedVector2Array()
var rim: PackedVector3Array = PackedVector3Array()
# @AI:VAR contract: building ids served, path width (m) and link kind
var users: PackedInt32Array = PackedInt32Array()
var width: float = 0.0
var kind: Kind = Kind.DOOR


# @AI:WHY path is the only required field -> empty path means no route found
func is_empty() -> bool:
	return path.is_empty()
