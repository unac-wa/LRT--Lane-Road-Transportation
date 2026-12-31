class_name MeshSectorIndex
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=mesh_sector_index|deps=sector_grid.gd,sector_lod.gd,mesh_chunk_math.gd|callers=context/mesh_job.gd,upload/mesh_sector_publisher.gd,upload/mesh_lod_planner.gd,job/mesh_pipeline.gd,job/mesh_dispatch.gd|risk=4
#@ai:tags=sector,chunk,index,lod,part.owner,owner.slot,chunk.tier
# @AI:INVARIANT no chain file, no RoadMeshBuilder reference, no SectorLayer ownership
# @AI:CONSTRAINT sector_layers stay in upload/mesh_sector_publisher.gd: uploading is not part data
# @AI:CONSTRAINT cell_tier stays here: the plan writes it, the publisher and the prop builder read it

# @AI:VAR sector plan: content-driven grid and its per-cell LOD tier table
var grid := SectorGrid.new()
var lod := SectorLod.new()


# @AI:VAR tier of every base cell: the plan writes it, visibility and the overlay pass read it
var cell_tier: Dictionary[Vector2i, int] = {}

var _parts: Dictionary[int, Placement] = {}
var _cells: Dictionary[Vector2i, CellBucket] = {}


class Placement:
	var surfaces: Dictionary
	var bounds: AABB
	var layers: int
	var cells: Array[Vector2i]
	var slot: Vector2i

	func _init(layer_parts: Dictionary, box: AABB, mask: int, coverage: Array[Vector2i]) -> void:
		surfaces = layer_parts
		bounds = box
		layers = mask
		cells = coverage
		slot = MeshChunkMath.owner_slot(box)


class CellBucket:
	var parts: Dictionary[int, Placement] = {}


func parts_in_cell(cell: Vector2i) -> CellBucket:
	return _cells.get(cell)


# @AI:INVARIANT the publisher removes previous coverage before indexing a replacement
func insert_part(handle: int, layer_parts: Dictionary, box: AABB, mask: int) -> void:
	if box.size == Vector3.ZERO:
		return
	var cells := grid.covers(box)
	if cells.is_empty():
		return
	var part := Placement.new(layer_parts, box, mask, cells)
	_parts[handle] = part
	var is_edge := handle >> MeshChunkMath.PART_KIND_SHIFT == 0
	for cell in cells:
		var bucket: CellBucket = _cells.get(cell)
		if bucket == null:
			bucket = CellBucket.new()
			_cells[cell] = bucket
			grid.add_cell(cell)
		bucket.parts[handle] = part
		if is_edge:
			grid.count_edge(cell)


func remove_part(handle: int) -> Placement:
	var part: Placement = _parts.get(handle)
	if part == null:
		return null
	_parts.erase(handle)
	var is_edge := handle >> MeshChunkMath.PART_KIND_SHIFT == 0
	for cell in part.cells:
		var bucket := _cells[cell]
		bucket.parts.erase(handle)
		if bucket.parts.is_empty():
			_cells.erase(cell)
			grid.remove_cell(cell)
		elif is_edge:
			grid.count_edge(cell, -1)
	return part


func clear_parts() -> void:
	_parts.clear()
	_cells.clear()
	grid.clear()
	lod.clear()
