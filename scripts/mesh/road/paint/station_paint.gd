extends RefCounted

# Each strip uses the same pair of road frames. Lane topology is sampled just
# inside each interval so a zero-width insertion never connects unrelated slots.
const WHITE := Vector3i(RoadEdge.MarkingForm.SOLID, RoadEdge.MarkingColor.WHITE, RoadEdge.MarkingPattern.SINGLE)
const STOP_LINE := 0.45


class Section:
	var station: float
	var center: Vector3
	var lateral: Vector3
	var group: LaneGroup
	var bounds := PackedFloat64Array()
	var low: float
	var high: float

	func _init(edge: RoadEdge, curve: CurveSample, s: float, sample: float) -> void:
		station = s
		lateral = RoadMeshGeometry.face_lateral(curve, s)
		center = RoadGeometry.point_at_station(curve, s) + lateral * curve.offset_at(s)
		group = edge.lanes_at(sample)
		low = -curve.half_width - edge.bay_width(-1, s)
		high = curve.half_width + edge.bay_width(1, s)
		var x := group.offset - group.total_width() * 0.5
		bounds.append(x)
		for lane in group.lanes:
			x += lane.width
			bounds.append(x)
		# Independent bicycle lanes on the roadside follow the bypass as well.
		for side in [-1, 1]:
			var shift := high - curve.half_width if side > 0 else low + curve.half_width
			if is_zero_approx(shift):
				continue
			for i in group.lanes.size():
				var index := i if side < 0 else group.lanes.size() - i - 1
				if group.lanes[index].kind != Lane.Kind.BIKE:
					break
				bounds[index + 1 if side < 0 else index] += shift
				if i == 0:
					bounds[index if side < 0 else index + 1] += shift

	func point(x: float, height := MeshContext.MARK_Y) -> Vector3:
		return RoadGeometry.at_height(center + lateral * clampf(x, low, high), height)


static func build(paint: EdgePaintContext, bus: SurfaceBuilder, bike: SurfaceBuilder) -> void:
	var edge := paint.edge
	var grid := RoadMeshGeometry.station_grid(edge, paint.curve, paint.s0, paint.s1)
	for i in range(1, grid.size()):
		var a := Section.new(edge, paint.curve, grid[i - 1], grid[i - 1] + 0.0004)
		var b := Section.new(edge, paint.curve, grid[i], grid[i] - 0.0004)
		var mid := (a.station + b.station) * 0.5
		if a.bounds.size() != b.bounds.size():
			continue
		var lanes := a.group.lanes
		var slot := 0
		for j in lanes.size():
			var lane := lanes[j]
			if lane.uid >= 0:
				slot += 1
			if j > 0:
				var auto := MarkingCatalog.auto_boundary(lanes, j)
				var shift := MeshMarkingRules.median_line_shift(lanes, j)
				var key := slot - 1 if lane.uid >= 0 and slot > 1 else 0
				var prev := lanes[j - 1]
				var at_a := lane.forward or prev.forward
				var at_b := not lane.forward or not prev.forward
				var solid := (at_a and paint.a_deg >= 3 and mid < paint.s0 + paint.solid_len) or (at_b and paint.b_deg >= 3 and mid > paint.s1 - paint.solid_len)
				var setback := maxf(lane.end_setback(true), prev.end_setback(true))
				var end_setback := maxf(lane.end_setback(false), prev.end_setback(false))
				if mid >= paint.s0 + setback and mid <= paint.s1 - end_setback:
					_line(paint, a, b, a.bounds[j] + shift, b.bounds[j] + shift, key, auto, solid)
			if lane.kind == Lane.Kind.BUS or lane.kind == Lane.Kind.BIKE:
				var target := bus if lane.kind == Lane.Kind.BUS else bike
				_tint(target, a, b, j)
		for side in [-1, 1]:
			var positive: bool = side > 0
			var index := -1 if positive else 0
			var curb_a := a.high - MeshContext.EDGE_LINE_INSET if positive else a.low + MeshContext.EDGE_LINE_INSET
			var curb_b := b.high - MeshContext.EDGE_LINE_INSET if positive else b.low + MeshContext.EDGE_LINE_INSET
			_line(paint, a, b, curb_a, curb_b, RoadEdge.SLOT_CURB_LEFT if positive else RoadEdge.SLOT_CURB_RIGHT)
			var outer_a := a.bounds[index]
			var outer_b := b.bounds[index]
			if not lanes.is_empty() and lanes[index].kind != Lane.Kind.BIKE:
				outer_a += a.high - paint.curve.half_width if positive else a.low + paint.curve.half_width
				outer_b += b.high - paint.curve.half_width if positive else b.low + paint.curve.half_width
			if (curb_a - outer_a) * side > MeshContext.EDGE_LINE_MIN_CLEAR - MeshContext.EDGE_LINE_INSET:
				_line(paint, a, b, outer_a, outer_b, RoadEdge.SLOT_LANE_LEFT if positive else RoadEdge.SLOT_LANE_RIGHT)
		for stop in edge.bus_stops:
			if mid >= stop.start and mid <= stop.end:
				_stop_strip(paint, stop, a, b)
	for stop in edge.bus_stops:
		_stop_symbols(paint, stop)


static func _tint(target: SurfaceBuilder, a: Section, b: Section, j: int) -> void:
	var start_a := a.bounds[j]
	var end_a := a.bounds[j + 1]
	var start_b := b.bounds[j]
	var end_b := b.bounds[j + 1]
	if a.group.lanes[j].kind == Lane.Kind.BUS:
		# A bypass shifts only the bicycle strip, never the adjacent bus lane.
		if j > 0 and a.group.lanes[j - 1].kind == Lane.Kind.BIKE:
			start_a = end_a - a.group.lanes[j].width
			start_b = end_b - b.group.lanes[j].width
		else:
			end_a = start_a + a.group.lanes[j].width
			end_b = start_b + b.group.lanes[j].width
	var p := a.point(start_a, MeshContext.TINT_Y)
	var q := b.point(start_b, MeshContext.TINT_Y)
	var r := b.point(end_b, MeshContext.TINT_Y)
	var t := a.point(end_a, MeshContext.TINT_Y)
	if q.distance_to(r) > 0.001:
		target.add_tri(p, q, r, Vector3.UP)
	if p.distance_to(t) > 0.001:
		target.add_tri(p, r, t, Vector3.UP)


static func _line(p: EdgePaintContext, a: Section, b: Section, x: float, y: float, slot: int, auto := WHITE, solid := false) -> void:
	var edge := p.edge
	var color := edge.get_marking_color(slot)
	if color == RoadEdge.MarkingColor.AUTO:
		color = auto.y
	var rows := MeshMarkingRules.form_rows(edge.get_marking_form(slot), 0.0, MeshContext.LINE_WIDTH, auto.x, color, edge.get_marking_pattern(slot), auto.z)
	for row in rows:
		var layout := MeshRibbon.dash_layout(p.s1 - p.s0, row.dash_len, row.dash_period,
			p.a_deg == MeshContext.DEGREE_PASS_THROUGH, p.b_deg == MeshContext.DEGREE_PASS_THROUGH,
			p.curve.trim_a, p.curve.trim_b)
		_band(p.builder_for(color), a, b, x + row.offset, y + row.offset, row.width,
			0.0 if solid else row.dash_len, layout.y, p.s0 - layout.x)


# Clip both edges of each stripe to the pavement, retaining a triangle at a
# clipped tip. Dash phase is measured from the start of the whole marking.
static func _band(target: SurfaceBuilder, a: Section, b: Section, x: float, y: float, width: float, dash := 0.0, period := 0.0, origin := 0.0) -> void:
	var half := width * 0.5
	var p := a.point(x - half)
	var q := b.point(y - half)
	var r := b.point(y + half)
	var t := a.point(x + half)
	var length := b.station - a.station
	var pos := 0.0
	while pos < length - 0.0001:
		var run := length - pos
		if dash > 0.0 and period > dash:
			var phase := fposmod(a.station + pos - origin, period)
			if phase >= period - 0.00001:
				phase = 0.0
			if phase >= dash - 0.00001:
				pos += period - phase
				continue
			run = minf(run, dash - phase)
		var lo := pos / length
		var hi := (pos + run) / length
		var u := p.lerp(q, lo)
		var v := p.lerp(q, hi)
		var w := t.lerp(r, hi)
		var z := t.lerp(r, lo)
		if v.distance_to(w) > 0.001:
			target.add_band_tri(u, v, w, Vector3.UP, Vector2.ZERO, Vector2(0, run), Vector2(1, run))
		if u.distance_to(z) > 0.001:
			target.add_band_tri(u, w, z, Vector3.UP, Vector2.ZERO, Vector2(1, run), Vector2.RIGHT)
		pos += run


static func _stop_strip(p: EdgePaintContext, stop: Dictionary, a: Section, b: Section) -> void:
	var edge := p.edge
	var side := int(stop.side)
	var x := edge.width * 0.5 - edge.stop_bike_width(stop, a.station)
	var y := edge.width * 0.5 - edge.stop_bike_width(stop, b.station)
	if not stop.bay:
		x = absf(edge.stop_offset(stop, a.station)) - 1.25
		y = absf(edge.stop_offset(stop, b.station)) - 1.25
	var taper: bool = stop.bay and edge.bay_ratio(stop, (a.station + b.station) * 0.5) < 0.99999
	_band(p.white, a, b, side * (x + STOP_LINE * 0.5), side * (y + STOP_LINE * 0.5),
		STOP_LINE, 1.0 if taper else 0.0, 2.0, stop.start)


# Stroke coordinates for 公、交、车 and the two end chevrons, read in travel direction.
const SYMBOLS := [
	[Vector4(3,1,0,5), Vector4(7,1,10,5), Vector4(5,4,2,9), Vector4(2,9,9,8), Vector4(7,6,10,10)],
	[Vector4(4,0,5,2), Vector4(0,2,10,2), Vector4(3,3,0,5), Vector4(7,3,10,5), Vector4(3,5,6,8), Vector4(6,8,10,10), Vector4(7,5,4,8), Vector4(4,8,0,10)],
	[Vector4(0,2,10,2), Vector4(5,0,1,5), Vector4(1,5,9,5), Vector4(5,4,5,10), Vector4(0,8,10,8)],
]


static func _stop_symbols(p: EdgePaintContext, stop: Dictionary) -> void:
	var start := float(stop.start)
	var finish := float(stop.end)
	if stop.bay:
		start += stop.taper_out if stop.forward else stop.taper_in
		finish -= stop.taper_in if stop.forward else stop.taper_out
	start = maxf(start, p.s0)
	finish = minf(finish, p.s1)
	if finish - start < 3.0:
		return
	var travel := -1.0 if stop.forward else 1.0
	var center := (start + finish) * 0.5
	_crossings(p, stop, start, finish)
	var scale := minf(1.0, (finish - start) / 9.0)
	var width := minf(float(stop.depth) if stop.bay else 2.5, 3.0)
	for i in SYMBOLS.size():
		for stroke: Vector4 in SYMBOLS[i]:
			var path := PackedVector3Array()
			for v in [Vector2(stroke.x, stroke.y), Vector2(stroke.z, stroke.w)]:
				var s: float = center + travel * scale * ((1 - i) * 2.0 + (5.0 - v.y) * 0.16)
				var section := Section.new(p.edge, p.curve, s, s)
				path.append(section.point(p.edge.stop_offset(stop, s) + travel * (v.x - 5.0) * width * 0.045))
			MeshRibbon.marking_quad(p.white, path[0], path[1], 0.11 * scale, 0.0)
	for direction in [-1, 1]:
		var path := PackedVector3Array()
		for k in [-1, 0, 1]:
			var s: float = center + direction * scale * (3.9 if k == 0 else 3.3)
			var section := Section.new(p.edge, p.curve, s, s)
			path.append(section.point(p.edge.stop_offset(stop, s) + k * width * 0.32))
		MeshRibbon.draw_solid_polyline(p.white, path, 0.20, 0.0)


# The island occupies the extra two metres between the bay and the bicycle
# bypass. Its top is cut from the same road frames as the curb and collision.
static func build_platforms(edge: RoadEdge, curve: CurveSample, sidewalk: SurfaceBuilder) -> void:
	for stop in edge.bus_stops:
		if not stop.bay:
			continue
		var start := maxf(curve.trim_a, stop.start + (stop.taper_out if stop.forward else stop.taper_in))
		var finish := minf(curve.total - curve.trim_b, stop.end - (stop.taper_in if stop.forward else stop.taper_out))
		if start >= finish or not stop.platform:
			continue
		var grid := RoadMeshGeometry.station_grid(edge, curve, start, finish)
		var inner := PackedVector3Array()
		var outer := PackedVector3Array()
		for s in grid:
			var frame := Section.new(edge, curve, s, s)
			var x := edge.width * 0.5 - edge.stop_bike_width(stop, s) + float(stop.depth)
			inner.append(frame.point(stop.side * x, 0.0))
			outer.append(frame.point(stop.side * (x + 2.0), 0.0))
		var h := MeshContext.CURB_HEIGHT
		for j in range(1, grid.size()):
			var normal := RoadGeometry.lateral(RoadGeometry.flat_normalized(inner[j] - inner[j - 1])) * float(stop.side)
			sidewalk.add_quad(inner[j - 1] + Vector3.UP * h, inner[j] + Vector3.UP * h,
				outer[j] + Vector3.UP * h, outer[j - 1] + Vector3.UP * h, Vector3.UP)
			sidewalk.add_wall(inner[j - 1], inner[j], h, -normal)
			if edge.stop_bike_width(stop, grid[j]) > 0.01:
				sidewalk.add_wall(outer[j - 1], outer[j], h, normal)
		if grid.size() > 1:
			sidewalk.add_wall(inner[0], outer[0], h, RoadGeometry.flat_normalized(inner[0] - inner[1]))
			sidewalk.add_wall(inner[-1], outer[-1], h, RoadGeometry.flat_normalized(inner[-1] - inner[-2]))


# One zebra crossing serves the island. Without an island two crossings lead
# directly from the vehicle doors across the continuous bicycle strip.
static func _crossings(p: EdgePaintContext, stop: Dictionary, start: float, finish: float) -> void:
	if not stop.bay:
		return
	var centers := [0.5] if stop.platform else [0.25, 0.75]
	for fraction: float in centers:
		var center := lerpf(start, finish, fraction)
		for k in range(-2, 3):
			var s := center + k * 0.32
			var bike := p.edge.stop_bike_width(stop, s)
			if bike < 0.5:
				continue
			var frame := Section.new(p.edge, p.curve, s, s)
			var curb := frame.high if stop.side > 0 else frame.low
			var a := frame.point(curb - stop.side * (bike - 0.08))
			var b := frame.point(curb - stop.side * 0.45)
			MeshRibbon.marking_quad(p.white, a, b, 0.18, 0.0)


static func lane_center(edge: RoadEdge, uid: int, station: float) -> float:
	var group := edge.lanes_at(station)
	var x := group.offset - group.total_width() * 0.5
	for lane in group.lanes:
		if lane.uid == uid:
			return x + lane.width * 0.5
		x += lane.width
	return INF
