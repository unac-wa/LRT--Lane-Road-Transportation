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
	for j in points.size():
		var p := model.points[j]
		var s := start + step * p.x / pitch
		if model == SHRUB:
			s = start + step * 0.5 + p.x - 2.0
		var i := _segment(s)
		var t := _fraction(i, s)
		var a := _lo[i - 1].lerp(_lo[i], t)
		var b := _hi[i - 1].lerp(_hi[i], t)
		var y := p.y / Lane.RAIL_WIDTH
		if plant:
			var width := maxf(a.distance_to(b), 0.001)
			var offset := side * maxf(0.0, width * 0.5 - 0.34)
			var scale := minf(1.0, width * 0.72 / (1.1 if model == SHRUB else 0.42))
			y = (offset + p.y * scale) / width
		points[j] = a.lerp(b, 0.5 + y) + (BED if plant else BASE) + Vector3.UP * p.z
	_builder.add_template(points, model.indices, model.colors, _normal_sign > 0.0)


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
