extends RefCounted

# 里程使用未裁剪的平面弧长。车道渐变按 A→B，站点渐变按行车方向。
const EPS := 0.001


static func ratio(row: Dictionary, station: float, reverse := false) -> float:
	if station < row.start or station > row.end:
		return 0.0
	var a: float = row.taper_out if reverse else row.taper_in
	var b: float = row.taper_in if reverse else row.taper_out
	var grow := clampf((station - row.start) / a, 0.0, 1.0) if a > 0 else 1.0
	var shrink := clampf((row.end - station) / b, 0.0, 1.0) if b > 0 else 1.0
	return minf(grow, shrink)


static func breaks(edge: RoadEdge) -> PackedFloat32Array:
	var points := PackedFloat32Array()
	for row in edge.lane_edits + edge.bus_stops:
		var reverse := bool(row.get("forward", false))
		for s: float in [row.start, row.start + (row.taper_out if reverse else row.taper_in),
				row.end - (row.taper_in if reverse else row.taper_out), row.end]:
			if not points.has(s):
				points.append(s)
	points.sort()
	return points


static func section(edge: RoadEdge, station: float) -> LaneGroup:
	var group := edge.lane_group
	if edge.lane_edits.is_empty():
		return group
	group = group.copy()
	# 先确定存续车道宽度，再分摊增设车道。新增车道的限速、方向取自其依附车道。
	for row in edge.lane_edits:
		if row.kind != "width" or station < row.start or station > row.end:
			continue
		var index := group.index_of_uid(row.lane_id)
		if index >= 0:
			var lane := group.lanes[index]
			lane.width = lerpf(lane.width, row.width, ratio(row, station))
	for row in edge.lane_edits:
		if row.kind != "add":
			continue
		var amount: float = row.width * ratio(row, station)
		var index := group.index_of_uid(row.lane_id)
		if amount <= 0.0 or index < 0:
			continue
		make_room(group, edge.width, amount, row.get("bike_lane_ids", []))
		var extra := Lane.new(amount, Lane.Kind.MOTOR, group.lanes[index].forward)
		extra.uid = -row.id
		group.insert_lane(index + int(row.side > 0), extra, group.speed_limits[index])
	return group


static func make_room(group: LaneGroup, width: float, amount: float, bike_ids: Array) -> void:
	var free := (width - group.total_width()) * 0.5
	var positive := maxf(0.0, free - group.offset)
	var negative := maxf(0.0, free + group.offset)
	var available := positive + negative
	if available > EPS:
		var take := minf(amount, available)
		group.offset += (positive - negative) * 0.5 * take / available
		amount -= take
	if amount <= EPS or bike_ids.is_empty():
		return
	# 独立非机动车道只有勾选后才可缩窄，保留最小可用宽度。
	var capacity := 0.0
	for lane in group.lanes:
		if lane.kind == Lane.Kind.BIKE and bike_ids.has(lane.uid):
			capacity += maxf(0.0, lane.width - BikeLaneCalculator.MIN_BIKE_WIDTH)
	if capacity > EPS:
		for lane in group.lanes:
			if lane.kind == Lane.Kind.BIKE and bike_ids.has(lane.uid):
				lane.width -= maxf(0.0, lane.width - BikeLaneCalculator.MIN_BIKE_WIDTH) * minf(1.0, amount / capacity)


static func bike_width(width: float, group: LaneGroup, side: int) -> float:
	var auto := BikeLaneCalculator.compute(width, group.total_width(), group.offset)
	var result := auto.x if side > 0 else auto.y
	for i in group.lanes.size():
		var lane := group.lanes[-1 - i if side > 0 else i]
		if lane.kind != Lane.Kind.BIKE:
			break
		result += lane.width
	return result


static func outer_motor(group: LaneGroup, side: int, forward: bool) -> int:
	for i in group.lanes.size():
		var index := group.lanes.size() - i - 1 if side > 0 else i
		var lane := group.lanes[index]
		if Lane.is_median(lane.kind):
			break
		if lane.kind in [Lane.Kind.MOTOR, Lane.Kind.BUS] and lane.forward == forward:
			return index
	return -1


static func stop_offset(edge: RoadEdge, stop: Dictionary, station: float) -> float:
	var group := section(edge, station)
	var index := outer_motor(group, stop.side, stop.forward)
	var center := group.offset - group.total_width() * 0.5
	if index >= 0:
		for i in index:
			center += group.lanes[i].width
		center += group.lanes[index].width * 0.5
	var bike := bike_width(edge.width, group, stop.side)
	var target := center
	if stop.bay:
		target = stop.side * (edge.width * 0.5 - bike + stop.depth * 0.5)
	elif bike > 0.0:
		target = stop.side * (edge.width - bike) * 0.5
	return lerpf(center, target, ratio(stop, station, stop.forward))


static func _next_id(rows: Array[Dictionary]) -> int:
	var id := 1
	for row in rows:
		id = maxi(id, row.id + 1)
	return id


static func _fit(row: Dictionary) -> void:
	var total: float = row.taper_in + row.taper_out
	var span: float = row.end - row.start
	if total > span and total > 0:
		row.taper_in *= span / total
		row.taper_out *= span / total


static func _portion(source: Dictionary, start: float, end: float, shift := 0.0) -> Dictionary:
	var part := source.duplicate(true)
	part.start = start - shift
	part.end = end - shift
	_fit(part)
	return part


static func _place(rows: Array[Dictionary], row: Dictionary, stop: bool) -> String:
	for old in rows:
		if old.id == row.id or old.end <= row.start or old.start >= row.end:
			continue
		if stop and old.side == row.side:
			return "同侧站区重叠，请移动站点或缩短区间"
	var next := maxi(_next_id(rows), row.id + 1)
	for i in range(rows.size() - 1, -1, -1):
		var old := rows[i]
		if old.id == row.id:
			rows.remove_at(i)
			continue
		if stop or old.lane_id != row.lane_id or old.kind != row.kind or old.end <= row.start or old.start >= row.end:
			continue
		rows.remove_at(i)
		if old.start < row.start - EPS:
			rows.append(_portion(old, old.start, row.start))
		if old.end > row.end + EPS:
			var tail := _portion(old, row.end, old.end)
			if old.start < row.start - EPS:
				tail.id = next
				next += 1
			rows.append(tail)
	rows.append(row)
	return ""


static func edit(edge: RoadEdge, data: Dictionary, stop: bool, remove: bool, lower: float, upper: float, loading := false) -> String:
	if edge.is_sidewalk():
		return "请选择车行道路段"
	var rows := edge.bus_stops if stop else edge.lane_edits
	var id := int(data.get("id", 0))
	if remove:
		for i in rows.size():
			if rows[i].id == id:
				rows.remove_at(i)
				return ""
		return "未找到对应区间"
	var start := float(data.get("start", -1.0))
	var end := float(data.get("end", -1.0))
	if not is_finite(start) or not is_finite(end) or start < lower - EPS or end > upper + EPS or end - start <= EPS:
		return "区间应位于可用路段 %.2f 至 %.2f m 内，并避开路口端面" % [lower, upper]
	var span := end - start
	var add: bool = data.get("kind", "width") == "add"
	var taper := minf(25.0 if stop else 12.0, span * 0.25) if stop or add else 0.0
	var row := {"id": id if id > 0 else _next_id(rows), "start": start, "end": end,
			"side": 1 if int(data.get("side", 1)) > 0 else -1,
			"taper_in": float(data.get("taper_in", taper)), "taper_out": float(data.get("taper_out", taper))}
	if not is_finite(row.taper_in) or not is_finite(row.taper_out) or minf(row.taper_in, row.taper_out) < 0:
		return "请检查两端渐变长度"
	if (stop or add) and minf(row.taper_in, row.taper_out) <= 0.0:
		return "两端渐变长度须大于零"
	if stop:
		if row.taper_in + row.taper_out >= span and not loading:
			return "进出站渐变之间需要保留停靠段"
		row.forward = bool(data.get("forward", row.side < 0))
		row.bay = bool(data.get("bay", true))
		row.depth = float(data.get("depth", 3.5))
		row.dwell = float(data.get("dwell", 10.0))
		if not is_finite(row.depth) or not is_finite(row.dwell) or row.depth <= 0 or row.dwell < 0:
			return "请检查港湾深度和停靠时长"
		var bikes := bike_width(edge.width, edge.lane_group, row.side)
		row.platform = row.bay and bool(data.get("platform", bikes > 0))
		if not loading and outer_motor(edge.lane_group, row.side, row.forward) < 0:
			return "该侧没有同向机动车道，请更改服务方向或设站侧"
	else:
		row.kind = "add" if add else "width"
		row.lane_id = int(data.get("lane_id", 0))
		var index := edge.lane_group.index_of_uid(row.lane_id)
		if index < 0:
			return "请选择仍存在的车道"
		var lane := edge.lane_group.lanes[index]
		if add and lane.kind not in [Lane.Kind.MOTOR, Lane.Kind.BUS]:
			return "请依附同向机动车道增设车道"
		row.width = float(data.get("width", Lane.DEFAULT_WIDTH))
		if not is_finite(row.width) or row.width <= 0:
			return "车道宽度须大于零"
		var eligible := PackedInt32Array()
		var requested: Variant = data.get("bike_lane_ids", [])
		if requested is Array or requested is PackedInt32Array:
			for bike in edge.lane_group.lanes:
				if bike.kind == Lane.Kind.BIKE and requested.has(bike.uid):
					eligible.append(bike.uid)
		row.bike_lane_ids = Array(eligible)
	_fit(row)
	return _place(rows, row, stop)


static func restore(edge: RoadEdge, data: Dictionary) -> void:
	for key in ["lane_edits", "bus_stops"]:
		var raw: Variant = data.get(key, [])
		if raw is Array:
			for item in raw:
				if item is Dictionary:
					edit(edge, item, key == "bus_stops", false, 0.0, INF, true)


static func shorten(edge: RoadEdge, length: float) -> bool:
	var changed := false
	for rows in [edge.lane_edits, edge.bus_stops]:
		for i in range(rows.size() - 1, -1, -1):
			var row: Dictionary = rows[i]
			if row.end <= length + EPS:
				continue
			changed = true
			if row.start >= length - EPS:
				rows.remove_at(i)
			else:
				if row.has("bay"):
					# Keep a berth between the two tapers even after shortening the road.
					var factor: float = (length - row.start) / (row.end - row.start)
					row.taper_in *= factor
					row.taper_out *= factor
				row.end = length
				_fit(row)
	return changed


static func split(edge: RoadEdge, lower: RoadEdge, upper: RoadEdge, station: float) -> void:
	for stop in edge.bus_stops:
		if stop.end <= station + EPS:
			lower.bus_stops.append(stop.duplicate(true))
		else:
			upper.bus_stops.append(_portion(stop, stop.start, stop.end, station))
	for row in edge.lane_edits:
		if row.start < station - EPS:
			lower.lane_edits.append(_portion(row, row.start, minf(row.end, station)))
		if row.end > station + EPS:
			upper.lane_edits.append(_portion(row, maxf(row.start, station), row.end, station))


static func append_part(merged: RoadEdge, edge: RoadEdge, offset: float, span: float, reverse: bool) -> void:
	for src in edge.lane_edits + edge.bus_stops:
		var row := src.duplicate(true)
		var stop := row.has("bay")
		var target := merged.bus_stops if stop else merged.lane_edits
		row.start = offset + (span - src.end if reverse else src.start)
		row.end = offset + (span - src.start if reverse else src.end)
		if reverse:
			row.side = -src.side
			if stop:
				row.forward = not src.forward
			else:
				row.taper_in = src.taper_out
				row.taper_out = src.taper_in
		if not stop:
			var index := edge.lane_group.index_of_uid(src.lane_id)
			if index < 0 or index >= merged.lane_group.lanes.size():
				continue
			row.lane_id = merged.lane_group.lanes[index].uid
			var ids := []
			for uid in src.get("bike_lane_ids", []):
				var bike_index := edge.lane_group.index_of_uid(uid)
				if bike_index >= 0 and bike_index < merged.lane_group.lanes.size():
					ids.append(merged.lane_group.lanes[bike_index].uid)
			row.bike_lane_ids = ids
		for saved in target:
			if saved.id == row.id:
				row.id = _next_id(target)
				break
		target.append(row)
