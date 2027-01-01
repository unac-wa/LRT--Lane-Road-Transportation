extends RefCounted

# s starts at the trimmed entry in travel direction. Only the two conversion
# points (construction and rendering) need to know that forward means B -> A.
class Passage:
	var lane: int
	var owner_uid: int
	var source: Dictionary
	var start: float
	var enter: float
	var merge: float
	var finish: float
	var berth: float
	var bike_lane := -1
	var separate := true
	var trial := false

	func _init(lanes: LaneGraph, row: int, data: Dictionary, is_trial: bool) -> void:
		lane = row
		owner_uid = lanes.profiles[LaneGraph.edge_of(row)].lane_group.lanes[LaneGraph.slot_of_id(row)].uid
		source = data.duplicate()
		trial = is_trial
		var reverse := lanes.forward[row] != 0
		var length := lanes.edge_length(lanes.edge_id_of[row])
		start = (length - float(data.end) if reverse else float(data.start)) - lanes.trim_entry[row]
		finish = (length - float(data.start) if reverse else float(data.end)) - lanes.trim_entry[row]
		var swap := reverse and not trial
		enter = start + float(data.taper_out if swap else data.taper_in)
		merge = finish - float(data.taper_in if swap else data.taper_out)
		berth = (enter + merge) * 0.5
		if not trial:
			# Rejoin on the constant-width portion, before the closing taper.
			finish = merge
			merge -= minf(12.0, (finish - enter) * 0.45)
		elif not data.bay:
			# A curb stop may have no paved approach tapers.
			enter = minf(enter, berth)
			merge = maxf(merge, berth)
			enter = maxf(enter, lerpf(start, berth, 0.75))
			merge = minf(merge, lerpf(berth, finish, 0.25))


class Trip:
	var path: Passage
	var remaining := 0.0
	var returning := false
	var rider_s := -1.0

	func _init(p: Passage) -> void:
		path = p
		if p.trial:
			remaining = p.source.dwell


var additions: Array[Passage] = []
var trips: Dictionary[int, Trip] = {}


func refresh(store: VehicleStore, lanes: LaneGraph, events: EntityBus) -> void:
	additions.clear()
	for eid in lanes.profiles:
		var edge := lanes.profiles[eid]
		for edit in edge.lane_edits:
			if edit.kind != "add":
				continue
			for slot in edge.lane_group.lanes.size():
				var lane := edge.lane_group.lanes[slot]
				if lane.uid != edit.lane_id or lane.kind == Lane.Kind.BIKE or Lane.is_median(lane.kind):
					continue
				var path := Passage.new(lanes, LaneGraph.encode(eid, slot), edit, false)
				if path.finish > path.enter + FollowSystem.VEHICLE_LENGTH and path.start >= 0.0 and path.finish <= lanes.run_of(path.lane):
					additions.append(path)
	for id: int in trips.keys():
		var path := trips[id].path
		var edge: RoadEdge = lanes.profiles.get(LaneGraph.edge_of(path.lane))
		if edge != null and lanes.is_valid(path.lane):
			var records := edge.bus_stops if path.trial else edge.lane_edits
			if records.has(path.source):
				var updated := Passage.new(lanes, path.lane, path.source, path.trial)
				if updated.owner_uid == path.owner_uid and is_equal_approx(updated.start, path.start) and is_equal_approx(updated.finish, path.finish):
					continue
		# A removed pocket has no safe destination for an immediate merge.
		trips.erase(id)
		FollowSystem.move_to_lane(store, id, -1, -1)
		store.release(id)
		events.push(EntityBus.Kind.VEHICLE_DESPAWN, {"id": id})


func start_trial(store: VehicleStore, lanes: LaneGraph, eid: int, stop_id: int, events: EntityBus) -> String:
	var edge: RoadEdge = lanes.profiles.get(eid)
	if edge == null:
		return "找不到站点所在道路"
	var stop: Dictionary = {}
	for item in edge.bus_stops:
		if item.id == stop_id:
			stop = item
			break
	if stop.is_empty():
		return "找不到站点"
	for trip_id in trips:
		var trip := trips[trip_id]
		if trip.path.trial and LaneGraph.edge_of(trip.path.lane) == eid and trip.path.source.id == stop_id and store.s[trip_id] <= trip.path.merge:
			return "该站已有试运行公交"
	var row := -1
	var bike := -1
	for i in edge.lane_group.lanes.size():
		var slot := i if stop.side < 0 else edge.lane_group.lanes.size() - 1 - i
		var lane := edge.lane_group.lanes[slot]
		if lane.forward != stop.forward or Lane.is_median(lane.kind):
			continue
		if lane.kind == Lane.Kind.BIKE:
			bike = LaneGraph.encode(eid, slot)
			continue
		row = LaneGraph.encode(eid, slot)
		break
	if not lanes.is_valid(row):
		return "该方向没有机动车道"
	var path := Passage.new(lanes, row, stop, true)
	if path.start < -0.01 or path.finish > lanes.run_of(row) + 0.01:
		return "站区与路口重叠"
	if not stop.bay:
		path.bike_lane = bike
		path.separate = bike >= 0 or edge.stop_bike_width(stop, (stop.start + stop.end) * 0.5) > 0.0
	store.lane_index.sync(store.lane, store.s, lanes.total_lanes)
	var begin := maxf(0.0, path.start - 25.0)
	while begin <= path.start and not _clear(store, row, begin, 8.0):
		begin += 1.0
	if begin > path.start:
		return "进站车道拥堵，请稍后试运行"
	var id := store.alloc()
	if id < 0:
		return "无法创建试运行公交"
	store.s[id] = begin
	store.speed[id] = 6.0
	store.desired_speed[id] = minf(10.0, lanes.speed_limit[row])
	store.controlled[id] = true
	trips[id] = Trip.new(path)
	if bike < 0 and edge.stop_bike_width(stop, (stop.start + stop.end) * 0.5) > 0.0:
		trips[id].rider_s = maxf(0.0, begin - 6.0)
	FollowSystem.move_to_lane(store, id, row, FollowSystem.neighbors(store, row, begin).x)
	events.push(EntityBus.Kind.VEHICLE_SPAWN, {"id": id, "lane": row})
	return "公交已发车"


func _clear(store: VehicleStore, lane: int, s: float, gap: float) -> bool:
	var pair := FollowSystem.neighbors(store, lane, s)
	if pair.x >= 0 and store.s[pair.x] - s < gap:
		return false
	return pair.y < 0 or s - store.s[pair.y] >= gap + store.speed[pair.y] * 0.8


func tick(store: VehicleStore, lanes: LaneGraph, dt: float, events: EntityBus) -> void:
	for path in additions:
		for id in FollowSystem.lane_slice(store, path.lane):
			var s := store.s[id]
			if s < path.start or s > path.start + minf(maxf(3.0, store.speed[id] * dt), path.enter - path.start):
				continue
			if store.controlled.has(id) or store.manoeuvre[id] > 0.0:
				continue
			if _available(store, path, s):
				store.controlled[id] = true
				trips[id] = Trip.new(path)
	for id: int in trips.keys():
		var trip := trips[id]
		var path := trip.path
		if store.lane[id] != path.lane or not store.controlled.has(id):
			trips.erase(id)
			continue
		if trip.rider_s >= 0.0:
			trip.rider_s += 5.0 * dt
			if not path.source.bay and store.s[id] <= path.merge:
				trip.rider_s = minf(trip.rider_s, maxf(0.0, store.s[id] - 6.0))
		if path.trial and store.s[id] >= minf(path.finish + 18.0, lanes.run_of(path.lane) - 0.05):
			trips.erase(id)
			FollowSystem.move_to_lane(store, id, -1, -1)
			store.release(id)
			events.push(EntityBus.Kind.VEHICLE_DESPAWN, {"id": id})
			continue
		if not path.trial and store.s[id] >= path.finish:
			trips.erase(id)
			store.controlled.erase(id)
			continue
		if trip.returning:
			if path.bike_lane >= 0 and store.s[id] <= path.merge:
				_hold_bikes(store, id, path)
			continue
		var detached := store.lane_index.detached.has(id)
		if detached:
			_advance_pocket(store, id, path, dt)
		elif path.separate and store.s[id] >= path.enter:
			store.lane_index.detached[id] = true
			store.lane_index.move(id, -1, -1, store.lane.size())
			detached = true
		if path.bike_lane >= 0 and store.s[id] >= path.start:
			_hold_bikes(store, id, path)
		var target := path.berth if path.trial else path.merge
		if store.s[id] < target:
			if path.trial:
				store.speed[id] = minf(store.speed[id], sqrt(5.0 * (target - store.s[id])))
			continue
		store.s[id] = target
		if trip.remaining > 0.00001:
			trip.remaining = maxf(0.0, trip.remaining - dt)
			store.speed[id] = 0.0
			continue
		if detached:
			if not _clear(store, path.lane, target, 8.0 if path.trial else 6.0):
				store.speed[id] = 0.0
				continue
			store.lane_index.detached.erase(id)
			FollowSystem.move_to_lane(store, id, path.lane, FollowSystem.neighbors(store, path.lane, target).x)
		trip.returning = true


func _available(store: VehicleStore, path: Passage, s: float) -> bool:
	for id in trips:
		var other := trips[id].path
		if not other.trial and path.lane == other.lane and path.source.id == other.source.id and store.s[id] - s < 18.0:
			return false
	return true


func _advance_pocket(store: VehicleStore, id: int, path: Passage, dt: float) -> void:
	var leader := -1
	if not path.trial:
		for other in trips:
			var p := trips[other].path
			if p.trial or p.lane != path.lane or p.source.id != path.source.id or store.s[other] <= store.s[id]:
				continue
			if leader < 0 or store.s[other] < store.s[leader]:
				leader = other
	var accel := FollowSystem.accel_for(store, id, leader)
	store.speed[id] = maxf(0.0, store.speed[id] + accel * dt)
	store.s[id] += store.speed[id] * dt
	if leader >= 0:
		var limit := store.s[leader] - FollowSystem.VEHICLE_LENGTH - CollisionSystem.MIN_BUMPER_GAP
		if store.s[id] > limit:
			store.s[id] = limit
			store.speed[id] = minf(store.speed[id], store.speed[leader])


func _hold_bikes(store: VehicleStore, bus: int, path: Passage) -> void:
	var follower := FollowSystem.neighbors(store, path.bike_lane, store.s[bus]).y
	if follower >= 0 and store.s[follower] > store.s[bus] - 7.0:
		store.s[follower] = maxf(0.0, store.s[bus] - 7.0)
		store.speed[follower] = minf(store.speed[follower], store.speed[bus])


func lateral(lanes: LaneGraph, id: int, lane: int, station: float) -> float:
	var base := lanes.center_at(lane, station)
	var trip: Trip = trips.get(id)
	if trip == null or trip.path.lane != lane:
		return base
	var path := trip.path
	var eid := LaneGraph.edge_of(lane)
	var s := (lanes.edge_length(eid) - station if lanes.forward[lane] != 0 else station) - lanes.trim_entry[lane]
	if s <= path.start or s >= path.finish:
		return base
	var weight := smoothstep(path.start, path.enter, s) if s < path.enter else 1.0
	if s > path.merge:
		weight = 1.0 - smoothstep(path.merge, path.finish, s)
	var target := base
	if path.trial:
		if path.separate:
			return lanes.profiles[eid].stop_offset(path.source, station)
	else:
		target = lanes.center_at(lane, station, -int(path.source.id))
	return lerpf(base, target, weight)
