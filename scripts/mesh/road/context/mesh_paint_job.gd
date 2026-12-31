class_name MeshPaintJob
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=mesh_paint_job|deps=context/mesh_context.gd,node_info.gd,paint_sink.gd,surface_builder.gd|callers=job/mesh_dispatch.gd,paint/mesh_edge_paint.gd,paint/mesh_node_paint.gd|risk=4
#@ai:tags=mesh,paint.job,worker.thread,layers,sink,task.local
# @AI:INVARIANT one paint job per MeshTask: a worker writes this object, its builders and its sink only
# @AI:INVARIANT no Node, no facade field and no main-thread cache is reachable from here
# @AI:WHY structure over discipline: the old chain passed the whole builder to a worker and relied on comments

# @AI:VAR shared read-only view: graph snapshot, flags and the frozen node info of this job
var ctx: MeshContext
# @AI:VAR frozen node info: snap.info while a job runs, main thread only for the inline path
var info: Dictionary[int, NodeInfo] = {}
# @AI:VAR target builders indexed by MeshChunkMath.LAYER_ORDER
var _layers: Array[SurfaceBuilder] = []
# @AI:VAR pick caches of the finished task: anchors, seam paints, zebras, guide rows
var sink: PaintSink = null


# @AI:FN <=job/mesh_dispatch.gd:_task_edge, _task_node ; one task scope, one sink, fresh builders
func setup(p_ctx: MeshContext, p_info: Dictionary[int, NodeInfo], p_sink: PaintSink) -> void:
	ctx = p_ctx
	info = p_info
	sink = p_sink
	_layers.resize(MeshChunkMath.LAYER_ORDER.size())


# @AI:FN <=paint/mesh_edge_paint.gd:paint_edge ; register one layer builder of this task
func layer(name: String, scale: float) -> SurfaceBuilder:
	var builder := SurfaceBuilder.new(scale)
	var index := MeshChunkMath.LAYER_ORDER.find(name)
	assert(index >= 0, "Unregistered mesh paint layer")
	_layers[index] = builder
	return builder


# @AI:FN <=job/mesh_dispatch.gd:_task_edge, _task_node ; builders of the finished task, empty ones dropped
# @AI:WHY empty parts are dropped: the cache must stay small on lane-only or paint-free edges
func take_parts() -> Dictionary:
	var parts := {}
	for index in _layers.size():
		var builder := _layers[index]
		if builder != null and not builder.is_empty():
			parts[MeshChunkMath.LAYER_ORDER[index]] = builder
		_layers[index] = null
	return parts


func get_layer(name: String) -> SurfaceBuilder:
	var index := MeshChunkMath.LAYER_ORDER.find(name)
	return _layers[index] if index >= 0 else null
