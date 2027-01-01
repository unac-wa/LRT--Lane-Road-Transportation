extends PropGenerator

# +X points toward the road for lamps and toward the footpath for access doors.
enum Model { ARTERIAL, LOCAL, BIN, CABINET, BOLLARD }
const PLATE_FIRST := Model.BOLLARD + 1
const MODELS := [
	preload("res://models/streets/lamp.res"),
	preload("res://models/streets/lamp_local.res"),
	preload("res://models/streets/bin.res"),
	preload("res://models/streets/cabinet.res"),
	preload("res://models/streets/bollard.res"),
	preload("res://models/streets/street_plate.res"),
	preload("res://models/streets/street_plate1.res"),
	preload("res://models/streets/street_plate2.res"),
	preload("res://models/streets/street_plate3.res"),
]
const DISTANT := {
	Model.ARTERIAL: preload("res://models/streets/lamp_mid.res"),
	Model.LOCAL: preload("res://models/streets/lamp_local_mid.res"),
	Model.BIN: preload("res://models/streets/bin_mid.res"),
	Model.BOLLARD: preload("res://models/streets/bollard_mid.res"),
}
const MAX_STATIONS := 400
const HIDDEN := 3


func kind() -> int:
	return SidewalkProp.Kind.STREET


func supports_lod(_species: int) -> bool:
	return true


func mesh_for(species: int, lod: int) -> ArrayMesh:
	if lod == 0:
		return MODELS[species]
	if DISTANT.has(species) and lod < HIDDEN:
		return DISTANT[species]
	return null


static func detail(species: int, distance: float, previous: int) -> int:
	var lamp := species <= Model.LOCAL
	var limit := 360.0 if lamp else (68.0 if species == Model.BOLLARD else 100.0)
	if distance > limit * (0.92 if previous == HIDDEN else 1.0):
		return HIDDEN
	var near := 76.0 if lamp else 24.0
	if DISTANT.has(species) and distance > near * (0.88 if previous == 1 else 1.0):
		return 1
	return 0


func generate(context: PropContext) -> Array[SidewalkProp]:
	var result: Array[SidewalkProp] = []
	if context.edge == null or context.edge.is_sidewalk() or context.curve == null:
		return result
	_side(context, 1.0, context.edge.sidewalk_left, result)
	_side(context, -1.0, context.edge.sidewalk_right, result)
	return result


func _side(ctx: PropContext, side: float, width: float, result: Array[SidewalkProp]) -> void:
	if width < 1.65:
		return
	var curve := ctx.curve
	var start := curve.trim_a + (curve.inset_left_a if side > 0 else curve.inset_right_a)
	var end := curve.total - curve.trim_b - (curve.inset_left_b if side > 0 else curve.inset_right_b)
	var span := end - start
	if span < 9.0:
		return
	var config := ctx.settings.lamps
	if config == null:
		config = FacilitySettings.lamps_for_width(curve.half_width * 2.0)
	var height := config.pole_height_m
	var local := height < 7.5
	var spacing := clampf(config.spacing_m, 2.0, 100.0)
	var both := config.side == FacilitySettings.Side.BOTH
	var enabled_side := both or (side > 0) == (config.side == FacilitySettings.Side.LEFT)
	var stagger := both and config.align == FacilitySettings.Align.STAGGERED
	var margin := 4.0 if config.avoid_junction else 1.0
	var occupied := PackedFloat32Array()
	if enabled_side:
		var model := Model.LOCAL if local else Model.ARTERIAL
		# Interleave the sides on a common half-spacing grid, even on exact multiples.
		var pitch := spacing * 0.5 if stagger else spacing
		var slots := 1 + floori((span - 2.0 * margin) / pitch)
		var first := start + (span - (slots - 1) * pitch) * 0.5
		var count := slots
		if stagger:
			first += pitch if side < 0 else 0.0
			count = (slots + int(side > 0)) / 2
		count = mini(count, MAX_STATIONS)
		for i in count:
			var station := first + i * spacing
			if not _place(ctx, station, side, model, 0.38, result, height / (6.0 if local else 9.0)):
				continue
			occupied.append(station)
			var approach := (i == 0 and side > 0 and ctx.crossing_a) or (i == count - 1 and side < 0 and ctx.crossing_b)
			if approach and height >= 4.0 and spacing >= 4.0 and width >= 2.25:
				_attach_plate(result[-1].transform, result)
	# Reserve the through walking band. Keep service cabinets and bins off bridges.
	if width < 2.25 or span < 18.0:
		return
	# A pair of bollards at actual crossing approaches, never at every road split.
	for at_start in [true, false]:
		if not (ctx.crossing_a if at_start else ctx.crossing_b):
			continue
		var origin := start if at_start else end
		var direction := 1.0 if at_start else -1.0
		if width >= 2.5:
			for gap in [1.9, 3.3]:
				_accessory(ctx, origin + direction * gap, side, Model.BOLLARD, occupied, result)
		if span >= 27.0 and at_start == (side > 0):
			for gap in [6.5, 8.5, 10.5]:
				if _accessory(ctx, origin + direction * gap, side, Model.BIN, occupied, result):
					break
	if width >= 2.65 and span >= 39.0 and (ctx.edge_id + int(side > 0)) % 3 == 0:
		_accessory(ctx, start + 13.5, side, Model.CABINET, occupied, result)


# +X is east, +Z south. Keep the lettering upright on both faces, independent
# of the direction the edge was drawn. Only cardinal approaches use these plates.
func _attach_plate(mast: Transform3D, result: Array[SidewalkProp]) -> void:
	var front := mast.basis.x
	var east_west := absf(front.z) > 0.92
	if not east_west and absf(front.x) <= 0.92:
		return
	if (east_west and front.z < 0.0) or (not east_west and front.x < 0.0):
		front = -front
	var row := mast.origin.z if east_west else mast.origin.x
	var plate := SidewalkProp.new()
	plate.kind = kind()
	plate.species = PLATE_FIRST + (0 if east_west else 2) + posmod(roundi(row / 80.0), 2)
	plate.transform = Transform3D(Basis(front, Vector3.UP, front.cross(Vector3.UP)), mast.origin)
	result.append(plate)


func _accessory(ctx: PropContext, station: float, side: float, model: int, occupied: PackedFloat32Array, result: Array[SidewalkProp]) -> bool:
	for other in occupied:
		if absf(other - station) < 1.25:
			return false
	var offset := 0.28 if model == Model.BOLLARD else 0.52
	if _place(ctx, station, side, model, offset, result):
		occupied.append(station)
		return true
	return false


func _place(ctx: PropContext, station: float, side: float, model: int, offset: float, result: Array[SidewalkProp], height_scale := 1.0) -> bool:
	var curve := ctx.curve
	var index := RoadGeometry.station_index_from(curve.cum, station, 0)
	var center := RoadGeometry.point_at_station_from(curve, station, index)
	if model >= Model.BIN and center.y >= RoadBridgePlan.START_HEIGHT:
		return false
	var lateral := RoadMeshGeometry.face_lateral(curve, station)
	var pos := center + lateral * (curve.offset_at(station) + side * (curve.half_width + ctx.edge.bay_width(int(side), station) + offset))
	var front := lateral * side * (-1.0 if model < Model.BIN else 1.0)
	if not pos.is_finite() or front.length_squared() < 0.5:
		return false
	var prop := SidewalkProp.new()
	prop.kind = kind()
	prop.species = model
	prop.transform = Transform3D(Basis(front, Vector3.UP * height_scale, front.cross(Vector3.UP)), RoadGeometry.at_height(pos, MeshContext.CURB_HEIGHT))
	result.append(prop)
	return true
