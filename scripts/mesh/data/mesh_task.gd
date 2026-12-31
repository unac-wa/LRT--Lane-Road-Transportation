class_name MeshTask
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=mesh_parallel_task|deps=paint_sink.gd|callers=road_mesh_builder.gd|risk=3
#@ai:tags=mesh,worker.thread,batch,result
# @AI:INVARIANT exactly one worker writes a task; the main thread reads it only after completion
# @AI:INVARIANT a task touches no builder field, no Node and no SceneTree
# @AI:VAR task_id < 0 means deferred main-thread execution
# @AI:VAR merge_cursor advances after each result; the job cursor advances only after its sink

enum Kind { EDGE, NODE }

var kind := Kind.EDGE
var batch: PackedInt32Array = PackedInt32Array()
var task_id := -1
var dispatched := false
var merge_cursor := 0
var geometry_error := ""
# @AI:VAR true = rebuild the marking layers only, the asphalt, sidewalk and median parts stay
var paint_only := false
var sink := PaintSink.new()

var edge_results: Array[EdgeResult] = []
var node_results: Array[NodeResult] = []


class EdgeResult:
	var edge_id: int
	var curve: CurveSample
	var parts: Dictionary

	func _init(id: int, sample: CurveSample, surfaces: Dictionary) -> void:
		edge_id = id
		curve = sample
		parts = surfaces


class NodeResult:
	var node_id: int
	var parts: Dictionary
	var crosswalks: Dictionary

	func _init(id: int, surfaces: Dictionary, zebra_surfaces: Dictionary) -> void:
		node_id = id
		parts = surfaces
		crosswalks = zebra_surfaces


# @AI:FN <=road_mesh_builder._dispatch_mesh
func _init(p_kind: int = Kind.EDGE, p_batch := PackedInt32Array()) -> void:
	kind = p_kind
	batch = p_batch
