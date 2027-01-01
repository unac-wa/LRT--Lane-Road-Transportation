extends RefCounted

# Templates stay read-only across mesh workers. Both boundaries carry road elevation.
const Template := preload("res://models/medians/median_template.gd")
const URBAN := preload("res://models/medians/urban.res")
const URBAN_SEAM := preload("res://models/medians/urban_seam.res")
const URBAN_END := preload("res://models/medians/urban_end.res")
const HIGHWAY := preload("res://models/medians/highway.res")
const HIGHWAY_END := preload("res://models/medians/highway_end.res")
const HEDGE := preload("res://models/medians/hedge.res")
const SHRUB := preload("res://models/medians/shrub.res")
const KERB := Color(0.51, 0.49, 0.46)
const SOIL := Color(0.105, 0.068, 0.038)
# @AI:VAR shrub planting: natural leaf green replaces the pink blossom tint; scale, yaw, hue and value vary per station
const SHRUB_LEAF := Color(0.11, 0.21, 0.055)
const SHRUB_LEAF_PEAK := 0.25
const SHRUB_SCALE_MIN := 0.85
const SHRUB_SCALE_MAX := 1.15
const SHRUB_LATERAL_JITTER := 0.08
const SHRUB_HUE_TINT := 0.06
const SHRUB_VALUE_TINT := 0.08
const BASE := Vector3.UP * MeshContext.ROAD_Y
const BED := Vector3.UP * MeshContext.CURB_HEIGHT

var _lo: PackedVector3Array
var _hi: PackedVector3Array
var _distance := PackedFloat32Array()
var _builder: SurfaceBuilder
var _normal_sign := -1.0


func _init(lo: PackedVector3Array, hi: PackedVector3Array, builder: SurfaceBuilder) -> void:
	_lo = lo
	_hi = hi
	_builder = builder
	_distance.append(0.0)
	for i in range(1, mini(lo.size(), hi.size())):
		var travel := ((lo[i] - lo[i - 1]) + (hi[i] - hi[i - 1])) * 0.5
		_distance.append(_distance[-1] + travel.length())
		# Ramp columns can run in the opposite order to edge offsets.
		var across := (hi[i] - lo[i]) + (hi[i - 1] - lo[i - 1])
		if travel.cross(across).y > RoadGeometry.EPS:
			_normal_sign = 1.0


func build(kind: int, caps: bool, preview := false) -> void:
	var length := _distance[-1]
	if length < RoadGeometry.EPS:
		return
	var rail := Lane.is_rail(kind)
	if preview:
		_build_silhouette(kind, _builder)
		return
	var highway := kind == Lane.Kind.MEDIAN_HIGHWAY
	var count := maxi(1, roundi(length / (3.0 if rail else 4.0)))
	var step := length / count
	_build_mid(kind)
	if not rail:
		_bed(caps)
	for i in count:
		var start := i * step
		var width := _width(start + step * 0.5)
		if width < MeshContext.MIN_MEDIAN_WIDTH:
			continue
		if rail:
			_place(HIGHWAY if highway else URBAN, start, step)
			if not highway and i + 1 < count:
				_place(URBAN_SEAM, start, step)
			if caps and i == count - 1:
				_place(HIGHWAY_END if highway else URBAN_END, start, step)
		elif width >= 0.38:
			if width >= 1.15:
				_place(HEDGE, start, step, -1)
				_place(HEDGE, start, step, 1)
			else:
				_place(HEDGE, start, step)
			if width >= 1.15 and step >= 1.3:
				_place(SHRUB, start, step)


func _segment(s: float) -> int:
	return clampi(_distance.bsearch(s), 1, _distance.size() - 1)


func _fraction(i: int, s: float) -> float:
	return clampf((s - _distance[i - 1]) / maxf(_distance[i] - _distance[i - 1], 0.00001), 0.0, 1.0)


func _width(s: float) -> float:
	var i := _segment(s)
	return (_hi[i - 1] - _lo[i - 1]).lerp(_hi[i] - _lo[i], _fraction(i, s)).length()


# Sample by distance, independent of tessellation. Keep the shrub crown round.
func _place(model: Template, start: float, step: float, side := 0) -> void:
	var points := PackedVector3Array()
	points.resize(model.points.size())
	var plant := model == SHRUB or model == HEDGE
	var pitch := 4.0 if plant else 3.0
	# @AI:VAR shrub pose: centred station, yaw, size and lateral drift keep each planted shrub distinct
	var shrub_center := start + step * 0.5
	var shrub_cos := 1.0
	var shrub_sin := 0.0
	var shrub_scale := 1.0
	var shrub_shift := 0.0
	var colors := model.colors
	if model == SHRUB:
		var rng := _shrub_rng(start, side)
		var yaw := rng.randf() * TAU
		shrub_cos = cos(yaw)
		shrub_sin = sin(yaw)
		shrub_scale = rng.randf_range(SHRUB_SCALE_MIN, SHRUB_SCALE_MAX)
		shrub_shift = rng.randf_range(-SHRUB_LATERAL_JITTER, SHRUB_LATERAL_JITTER)
		colors = _shrub_colors(model.colors, rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
	for j in points.size():
		var p := model.points[j]
		var s := start + step * p.x / pitch
		var across_y := p.y
		var height := p.z
		# 相邻闭合绿篱的端盖不能焊在同一条边上，否则每条接缝会有四个面。
		if model == HEDGE:
			var gap := minf(MeshQuality.WELD_TOL * 2.0, step * 0.01)
			s = start + gap + (step - 2.0 * gap) * p.x / pitch
		# @AI:WHY rotate local x/y around the shrub centre: full yaw variation keeps the footprint on the strip
		if model == SHRUB:
			var local_x := p.x - 2.0
			s = shrub_center + (local_x * shrub_cos - p.y * shrub_sin) * shrub_scale
			across_y = local_x * shrub_sin + p.y * shrub_cos
			height = p.z * shrub_scale
		var i := _segment(s)
		var t := _fraction(i, s)
		var a := _lo[i - 1].lerp(_lo[i], t)
		var b := _hi[i - 1].lerp(_hi[i], t)
		var y := across_y / Lane.RAIL_WIDTH
		if plant:
			var width := maxf(a.distance_to(b), 0.001)
			var offset := side * maxf(0.0, width * 0.5 - 0.34)
			var scale := minf(1.0, width * 0.72 / (1.1 if model == SHRUB else 0.42))
			if model == SHRUB:
				offset += shrub_shift
				scale *= shrub_scale
			y = (offset + across_y * scale) / width
		points[j] = a.lerp(b, 0.5 + y) + (BED if plant else BASE) + Vector3.UP * height
	_builder.add_template(points, model.indices, colors, _normal_sign > 0.0)


# @AI:FN <=_place ; stable per shrub stream keyed by station and side, so rebuilds keep the same jitter
func _shrub_rng(start: float, side: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(round(start * 100.0)) * 7919 + (side + 2) * 104729 + 17
	return rng


# @AI:FN <=_place ; blossom vertices become natural leaf green, stems keep their bark colour
func _shrub_colors(source: PackedColorArray, hue: float, value: float) -> PackedColorArray:
	var result := PackedColorArray()
	result.resize(source.size())
	var brightness := 1.0 + value * SHRUB_VALUE_TINT
	var warm := 1.0 + hue * SHRUB_HUE_TINT
	var cool := 1.0 - hue * SHRUB_HUE_TINT
	for i in source.size():
		var c := source[i]
		if c.r > c.g * 2.0 and c.r > c.b * 2.0:
			var k := clampf(c.r / SHRUB_LEAF_PEAK, 0.25, 1.6)
			result[i] = Color(
				SHRUB_LEAF.r * k * warm * brightness,
				SHRUB_LEAF.g * k * brightness,
				SHRUB_LEAF.b * k * cool * brightness
			)
		else:
			result[i] = Color(c.r * brightness, c.g * brightness, c.b * brightness)
	return result


# Merged middle-distance cells only need the silhouette along the sampled path.
func _build_mid(kind: int) -> void:
	if _builder.mid_detail == null:
		_builder.mid_detail = SurfaceBuilder.new()
	_build_silhouette(kind, _builder.mid_detail)


func _build_silhouette(kind: int, mid: SurfaceBuilder) -> void:
	var green := kind == Lane.Kind.MEDIAN_GREEN
	var highway := kind == Lane.Kind.MEDIAN_HIGHWAY
	var color := Color(0.012, 0.265, 0.117) if highway else Color(0.55, 0.59, 0.65)
	if green:
		color = Color(0.07, 0.155, 0.032)
	var low := BASE if green else Vector3.UP * (0.46 if highway else 0.16)
	var high := Vector3.UP * (0.55 if green else (0.8 if highway else 0.88))
	for i in range(1, _distance.size()):
		var a := _lo[i - 1]
		var b := _lo[i]
		var c := _hi[i]
		var d := _hi[i - 1]
		var across := ((d - a) + (c - b)).normalized()
		if across == Vector3.ZERO or _distance[i] == _distance[i - 1]:
			continue
		mid.add_colored_tri(a + low, b + low, b + high, -across, color)
		mid.add_colored_tri(a + low, b + high, a + high, -across, color)
		mid.add_colored_tri(d + low, c + low, c + high, across, color)
		mid.add_colored_tri(d + low, c + high, d + high, across, color)
		if b != c:
			mid.add_colored_tri(a + high, b + high, c + high, Vector3.UP, color)
		if a != d:
			mid.add_colored_tri(a + high, c + high, d + high, Vector3.UP, color)


func _bed(caps: bool) -> void:
	for i in range(1, _distance.size()):
		var a := _lo[i - 1]
		var b := _lo[i]
		var c := _hi[i]
		var d := _hi[i - 1]
		var across := ((d - a) + (c - b)).normalized()
		if across == Vector3.ZERO or _distance[i] == _distance[i - 1]:
			continue
		var inset_a := ((d - a) * 0.15).limit_length(0.12)
		var inset_b := ((c - b) * 0.15).limit_length(0.12)
		_top(a, b, b + inset_b, a + inset_a, KERB)
		_top(a + inset_a, b + inset_b, c - inset_b, d - inset_a, SOIL)
		_top(d - inset_a, c - inset_b, c, d, KERB)
		_wall(a, b, -across)
		_wall(d, c, across)
		var travel := ((b - a) + (c - d)).normalized()
		if caps and i == 1:
			_wall(a, d, -travel)
		if caps and i == _distance.size() - 1:
			_wall(b, c, travel)


func _wall(a: Vector3, b: Vector3, normal: Vector3) -> void:
	if a.distance_squared_to(b) > 0.000001:
		_builder.add_colored_tri(a + BASE, b + BASE, b + BED, normal, KERB)
		_builder.add_colored_tri(a + BASE, b + BED, a + BED, normal, KERB)


func _top(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	if b != c:
		_builder.add_colored_tri(a + BED, b + BED, c + BED, Vector3.UP, color)
	if a != d:
		_builder.add_colored_tri(a + BED, c + BED, d + BED, Vector3.UP, color)
