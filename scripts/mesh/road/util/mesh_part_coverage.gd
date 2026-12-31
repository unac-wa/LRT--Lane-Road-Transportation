extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=mesh_part_coverage|deps=mesh_chunk_math.gd,surface_builder.gd|callers=mesh_sector_publisher.gd|risk=2
#@ai:tags=mesh,coverage,aabb,layer.mask

var bounds := AABB()
var dirty_bounds := AABB()
var layer_mask := 0


# @AI:WHY one pass: measure each surface once for indexing and invalidation
func _init(parts: Dictionary, dirty_mask: int) -> void:
	var has_bounds := false
	var has_dirty_bounds := false
	for layer: String in parts:
		var bit := MeshChunkMath.layer_bit(layer)
		layer_mask |= bit
		var surface: SurfaceBuilder = parts[layer]
		if surface == null or surface.is_empty():
			continue
		var box := surface.bounds()
		bounds = bounds.merge(box) if has_bounds else box
		has_bounds = true
		if dirty_mask != 0 and (dirty_mask & bit) != 0:
			dirty_bounds = dirty_bounds.merge(box) if has_dirty_bounds else box
			has_dirty_bounds = true
	if dirty_mask == 0:
		dirty_bounds = bounds
