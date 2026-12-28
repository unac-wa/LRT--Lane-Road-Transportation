extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=walk.query|deps=access_link.gd|callers=building_access.gd,pedestrian_graph.gd|risk=2
#@ai:tags=building,walk,query,pedestrian,path,snapshot

const AccessLink = preload("res://scripts/building/access_link.gd")

# @AI:VAR doors and footprints: building id -> door point / footprint polygon
var doors: Dictionary[int, Vector2] = {}
# @AI:VAR home block: building id -> block id (-1 for templates)
var door_blocks: Dictionary[int, int] = {}
var footprints: Dictionary[int, PackedVector2Array] = {}
# @AI:VAR block inputs: block id -> walk polylines (Array[PackedVector2Array]) / owned edges / path width
var walks: Dictionary[int, Array] = {}
var block_edges: Dictionary[int, PackedInt32Array] = {}
var widths: Dictionary[int, float] = {}
# @AI:VAR solve output: access links and connected building flags
var links: Array[AccessLink] = []
var connected: Dictionary[int, bool] = {}
