class_name MeshSectorPublisher
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=mesh_sector_publisher|deps=cache/mesh_sector_index.gd,sector_layer.gd,surface_builder.gd,geometry/mesh_chunk_math.gd,util/mesh_part_coverage.gd|callers=context/mesh_job.gd,job/mesh_pipeline.gd,job/mesh_dispatch.gd,upload/mesh_lod_planner.gd,road_mesh_builder.gd|risk=5
#@ai:tags=sector,chunk,index,upload,compose,part.cache,dirty.set,dirty.layer,owner.slot,dirty.chunk,part.update,layer.mask
# @AI:INVARIANT one part is drawn by one chunk: the chunk holding its owner slot, never its 2..4 cells
# @AI:INVARIANT no chain type here: the sector index and sector layers are injected by the facade
# @AI:INVARIANT the visible plan travels as a read only parameter: the planner owns that table
# @AI:INVARIANT every chunk invalidation carries a layer mask: a layer uploads a chunk only when its bit is set
# @AI:INVARIANT every part write keeps the cache store paired with index_part: the index owns the coverage

# @AI:VAR chunk plane: every size is a power of two multiple of OWNER_SLOT
# @AI:SYNC context/mesh_job.gd:SECTOR_SIZES ; value list defined there only
const SECTOR_SIZES: Array[int] = [32, 64, 128, 256, 512]

# @AI:VAR resumable base pass: asphalt and sidewalk upload before the marking rows
# @AI:SYNC context/mesh_job.gd:UPLOAD_BASE_LAYERS ; value defined there only
const UPLOAD_BASE_LAYERS: PackedStringArray = ["asphalt", "sidewalk"]
# @AI:SYNC context/mesh_job.gd:LAYER_ASPHALT ; value defined there only
const LAYER_ASPHALT := "asphalt"
# @AI:SYNC context/mesh_job.gd:LAYER_SIDEWALK ; value defined there only
const LAYER_SIDEWALK := "sidewalk"

const PartCoverage = preload("res://scripts/mesh/road/util/mesh_part_coverage.gd")
# @AI:SYNC geometry/mesh_chunk_math.gd:LAYER_ORDER ; bit index of a layer inside the mask
const LAYER_ORDER: PackedStringArray = MeshChunkMath.LAYER_ORDER
# @AI:SYNC context/mesh_job.gd:PERF_SPIKE ; enable both to keep the chunk probes
const PERF_SPIKE := false


var sector_index: MeshSectorIndex
var _sector_layers: Array[SectorLayer] = []
var _dirty_layer_mask := 0
# @AI:VAR chunk invalidation: chunk key -> bit mask of the layers that must be recomposed
# @AI:SCHEMA dirty_chunk_layers: Vector3i(size, key.x, key.y) -> mask over MeshChunkMath.LAYER_ORDER
# @AI:WHY mask: a paint job keeps the asphalt mesh of every chunk it touches
var dirty_chunk_layers: Dictionary[Vector3i, int] = {}
var upload_usec := 0
# @AI:VAR slice deadline of the running rebuild: written by the pipeline each step
var budget_deadline := 0

# @AI:VAR resumable chunk upload: one layer may own hundreds of chunks across frames
var _upload_layer_name := ""
var _upload_chunk_keys: Array[Vector3i] = []
var _upload_cursor := 0
var _upload_base_cursor := 0


func setup(index: MeshSectorIndex) -> void:
	sector_index = index
	_sector_layers.resize(LAYER_ORDER.size())


func bind_layer(layer: String, sector: SectorLayer) -> void:
	var index := LAYER_ORDER.find(layer)
	assert(index >= 0, "Unregistered mesh sector layer")
	_sector_layers[index] = sector


func sector_layer(layer: String) -> SectorLayer:
	var index := LAYER_ORDER.find(layer)
	return _sector_layers[index] if index >= 0 else null


func layer_is_dirty(layer: String) -> bool:
	return (_dirty_layer_mask & MeshChunkMath.layer_bit(layer)) != 0


# @AI:FN <=job/mesh_pipeline.gd:_begin_rebuild, _finish_rebuild ; job scope drops the cursors
# @AI:WHY reset: a leftover chunk list would upload keys of the previous job
func reset_cursors() -> void:
	_upload_layer_name = ""
	_upload_chunk_keys.clear()
	_upload_cursor = 0
	_upload_base_cursor = 0


# @AI:FN <=job/mesh_pipeline.gd:_prepare_scope, _begin_rebuild ; gate every layer of one bit mask
# @AI:INVARIANT the gate alone uploads nothing: a layer still needs its bit in dirty_chunk_layers
func mark_dirty_mask(mask: int) -> void:
	_dirty_layer_mask |= mask


# @AI:FN <=job/mesh_pipeline.gd:_finish_rebuild ; a finished job drops its whole invalidation set
# @AI:WHY kept by the caller: a part dropped at finish still needs one more upload pass
func reset_dirty() -> void:
	_dirty_layer_mask = 0
	dirty_chunk_layers.clear()


# @AI:BLOCK tags=sector,chunk,index,lod,upload,prop.bridge
# @AI:FN <=sidewalk_prop_builder._refresh_visibility ; one name for the shared 128m cell grid
# @AI:WHY query per cell: props bucket on the same grid, two independent cull paths would disagree
func is_cell_visible(cell: Vector2i) -> bool:
	return sector_index.cell_tier.has(cell)


# @AI:FN <=sidewalk_prop_builder._refresh_visibility ; false until the first plan exists
# @AI:WHY guard: without a plan every cell would read as hidden and every tree would vanish
func has_visible_plan() -> bool:
	return not sector_index.cell_tier.is_empty()


# @AI:FN <=sidewalk_prop_builder._refresh_visibility ; plan keys as a list, caller must not mutate
# @AI:WHY list: the prop builder walks visible cells once per refresh instead of probing per cache entry
func visible_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for cell: Vector2i in sector_index.cell_tier:
		cells.append(cell)
	return cells


# @AI:INVARIANT the caller stores the surfaces in MeshPartCache before indexing them
func index_part(kind: int, owner: int, layer_parts: Dictionary, changed_layers := 0) -> void:
	var handle := MeshChunkMath.part_handle(kind, owner)
	unindex_part(handle, changed_layers)
	var coverage := PartCoverage.new(layer_parts, changed_layers)
	sector_index.insert_part(handle, layer_parts, coverage.bounds, coverage.layer_mask)
	var dirty_mask := coverage.layer_mask if changed_layers == 0 else coverage.layer_mask & changed_layers
	_mark_chunks_dirty(coverage.dirty_bounds, dirty_mask)


func unindex_part(handle: int, changed_layers := 0) -> void:
	var previous := sector_index.remove_part(handle)
	if previous == null:
		return
	var dirty_mask := previous.layers if changed_layers == 0 else previous.layers & changed_layers
	_mark_chunks_dirty(previous.bounds, dirty_mask)


# @AI:FN <=index_part, unindex_part ; the part box touches every size, the plan keeps one
# @AI:WHY mask union: two writers of the same chunk accumulate the layers that went stale
# @AI:WHY empty box: a mask that selects no geometry of this part must not dirty the origin chunk
func _mark_chunks_dirty(box: AABB, mask: int) -> void:
	if mask == 0 or box.size == Vector3.ZERO:
		return
	if not box.position.is_finite() or not box.end.is_finite():
		return
	mark_dirty_mask(mask)
	for size in SECTOR_SIZES:
		var chunk_size := float(size)
		for key in MeshChunkMath.chunk_keys_in_rect(box.position.x, box.position.z, box.end.x, box.end.z, chunk_size):
			var chunk := Vector3i(size, key.x, key.y)
			dirty_chunk_layers[chunk] = int(dirty_chunk_layers.get(chunk, 0)) | mask


# @AI:FN <=road_mesh_builder.setup, job/mesh_pipeline.gd:_begin_rebuild all branch
# @AI:WHY full job drops the index, the build repopulates it
func clear() -> void:
	for sector in _sector_layers:
		if sector != null:
			sector.clear_cache()
	sector_index.clear_parts()
	dirty_chunk_layers.clear()


# @AI:BLOCK tags=compose,chunk,upload
# @AI:FN <=_compose_cell, road_mesh_builder.upload/mesh_lod_planner._chunk_conflict ; base cells under one chunk key
func base_cells_for(chunk_size: float, key: Vector2i) -> Array[Vector2i]:
	var x0 := float(key.x) * chunk_size
	var z0 := float(key.y) * chunk_size
	var last := chunk_size - 0.001
	return sector_index.grid.covers(AABB(Vector3(x0, 0.0, z0), Vector3(last, 0.0, last)))


# @AI:FN <=job/mesh_pipeline.gd:_step_rebuild UPLOAD_MARKINGS, upload_base_layers ; dirty chunks of one layer, resumable
# @AI:WHY chunk cursor: one layer owns hundreds of chunks after a full rebuild
# @AI:INVARIANT the dirty flag clears only when the last chunk of the layer is uploaded
func upload_layer(layer: String, plan: Dictionary[Vector3i, int], all_dirty: bool) -> bool:
	if not layer_is_dirty(layer):
		return true
	if _upload_layer_name != layer:
		_upload_layer_name = layer
		_upload_chunk_keys = _collect_dirty_chunks(layer, plan, all_dirty)
		_upload_cursor = 0
	var started := Time.get_ticks_usec()
	while _upload_cursor < _upload_chunk_keys.size():
		var chunk: Vector3i = _upload_chunk_keys[_upload_cursor]
		_upload_cursor += 1
		if _chunk_visible(plan, layer, chunk):
			upload_chunk_cell(layer, float(chunk.x), Vector2i(chunk.y, chunk.z))
		if Time.get_ticks_usec() >= budget_deadline:
			upload_usec += Time.get_ticks_usec() - started
			return false
	upload_usec += Time.get_ticks_usec() - started
	_upload_layer_name = ""
	_upload_chunk_keys.clear()
	_upload_cursor = 0
	_dirty_layer_mask &= ~MeshChunkMath.layer_bit(layer)
	return true


# @AI:FN <=job/mesh_pipeline.gd:_step_rebuild UPLOAD_BASE ; resumable two-layer pass
func upload_base_layers(plan: Dictionary[Vector3i, int], all_dirty: bool) -> bool:
	while _upload_base_cursor < UPLOAD_BASE_LAYERS.size():
		if not upload_layer(UPLOAD_BASE_LAYERS[_upload_base_cursor], plan, all_dirty):
			return false
		_upload_base_cursor += 1
	return true


# @AI:FN <=upload_layer ; dirty chunks this layer must repaint, visible ones only
# @AI:WHY hidden chunks are evicted: a retained mesh would keep stale geometry until it shows again
# @AI:WHY layer bit: a chunk that only lost another layer keeps this layer's mesh untouched
func _collect_dirty_chunks(layer: String, plan: Dictionary[Vector3i, int], all_dirty: bool) -> Array[Vector3i]:
	var keys: Array[Vector3i] = []
	var bit := MeshChunkMath.layer_bit(layer)
	if all_dirty:
		# @AI:WHY full job: clear emptied the plan, so this pass yields no key here;
		# the repaint of a full job rides the compose queue that the planner fills in DETAIL
		for chunk in plan:
			var cell: Vector3i = chunk
			if (plan[cell] & bit) != 0:
				keys.append(cell)
		return keys
	var sector := sector_layer(layer)
	for chunk in dirty_chunk_layers:
		var cell: Vector3i = chunk
		if (int(dirty_chunk_layers[cell]) & bit) == 0:
			continue
		if not plan.has(cell) or (plan[cell] & bit) == 0:
			if sector != null:
				sector.clear_cell(float(cell.x), Vector2i(cell.y, cell.z))
			continue
		keys.append(cell)
	return keys


# @AI:FN <=upload_layer ; layer bit test for one chunk
func _chunk_visible(plan: Dictionary[Vector3i, int], layer: String, chunk: Vector3i) -> bool:
	var mask: int = plan.get(chunk, 0)
	return (mask & MeshChunkMath.layer_bit(layer)) != 0


# @AI:FN <=upload/mesh_lod_planner.gd:drain_compose, upload_layer ; compose one cached chunk and swap its mesh
func upload_chunk_cell(layer: String, chunk_size: float, key: Vector2i) -> void:
	var sector := sector_layer(layer)
	if sector == null:
		return
	var probe := Time.get_ticks_usec() if PERF_SPIKE else 0
	var surface := _compose_cell(layer, chunk_size, key)
	if PERF_SPIKE:
		var composed := Time.get_ticks_usec()
		if composed - probe >= 1000:
			print("PERF CHUNK compose layer=%s size=%.0f key=%s verts=%d cost=%.2fms" % [layer, chunk_size, str(key), surface._verts.size(), (composed - probe) / 1000.0])
	if surface.is_empty():
		sector.mark_empty(chunk_size, key)
	else:
		sector.upload_cell(chunk_size, key, surface)
	if PERF_SPIKE:
		var done := Time.get_ticks_usec()
		if done - probe >= 1000:
			print("PERF CHUNK upload layer=%s size=%.0f cost=%.2fms" % [layer, chunk_size, (done - probe) / 1000.0])


# @AI:FN <=upload_chunk_cell ; the parts this chunk owns, seen dedup over the crossed base cells
# @AI:WHY owner filter: a part is indexed in every cell it crosses AND a subdivided cell hands its
# whole bucket to each leaf chunk, so membership alone pasted one part into 2..16 chunk meshes
# @AI:INVARIANT UVs are composed against the same world grid as the cached parts
func _compose_cell(layer: String, chunk_size: float, key: Vector2i) -> SurfaceBuilder:
	var result := SurfaceBuilder.new(_layer_uv_scale(layer))
	result.uv_origin = Vector2(key) * chunk_size
	var cells := base_cells_for(chunk_size, key)
	var owner_slots := MeshChunkMath.owner_slots_in_chunk(chunk_size, key)
	if cells.size() == 1:
		var bucket := sector_index.parts_in_cell(cells[0])
		if bucket != null:
			for handle in bucket.parts:
				var placement := bucket.parts[handle]
				if owner_slots.has_point(placement.slot):
					result.append_from(placement.surfaces.get(layer))
		return result
	var seen: Dictionary[int, bool] = {}
	var mid_detail := chunk_size >= SectorLod.CELL_MID
	for base_key in cells:
		var bucket := sector_index.parts_in_cell(base_key)
		if bucket == null:
			continue
		for handle in bucket.parts:
			var placement := bucket.parts[handle]
			if not owner_slots.has_point(placement.slot) or seen.has(handle):
				continue
			seen[handle] = true
			var part: SurfaceBuilder = placement.surfaces.get(layer)
			if part != null and mid_detail and part.mid_detail != null:
				part = part.mid_detail
			result.append_from(part)
	return result


# @AI:FN <=_compose_cell ; uv density must match what the cached part was built with
func _layer_uv_scale(layer: String) -> float:
	if layer == LAYER_ASPHALT:
		return SurfaceBuilder.ASPHALT_UV_SCALE
	if layer == LAYER_SIDEWALK:
		return SurfaceBuilder.SIDEWALK_UV_SCALE
	return SurfaceBuilder.MARKING_UV_SCALE
