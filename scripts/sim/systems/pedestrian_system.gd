extends RefCounted

# One shared pair of walking lines per reachable front door. Simulation state
# belongs to the slot store, so a route publication can retire just stale trips.
const LIMIT := 128
const SIDE_OFFSET := 0.29
const SPAWN_CLEARANCE := 1.1
const PERSONAL_SPACE := 0.72
const GRID_STEP := 1.0
const EXIT_INTERVAL := 2.0
const TAPER := 0.8

class Route:
	var source: PackedVector3Array
	var outbound: PackedVector3Array
	var inbound: PackedVector3Array
	var exit_cell: Vector2i
	var returning := false

	func _init(points: PackedVector3Array) -> void:
		source = points
		# Shift onto separate walking lines near each endpoint, even when
		# a long straight connection has no intermediate mesh samples.
		var line_points := points.duplicate()
		var first := points[0].distance_to(points[1])
		var last := points[-1].distance_to(points[-2])
		if first > TAPER * 2.0:
			line_points.insert(1, points[0].lerp(points[1], TAPER / first))
		if last > TAPER * 2.0:
			line_points.insert(line_points.size() - 1, points[-1].lerp(points[-2], TAPER / last))
		points = line_points
		var previous := Vector3.ZERO
		for i in points.size():
			var forward := Vector3.ZERO
			if i + 1 < points.size():
				forward = points[i + 1] - points[i]
				forward.y = 0.0
				forward = forward.normalized()
			var tangent := (previous + forward).normalized()
			var shift := tangent.cross(Vector3.UP) * SIDE_OFFSET
			if i == 0 or i == points.size() - 1:
				shift = Vector3.ZERO
			outbound.append(points[i] + shift)
			inbound.append(points[i] - shift)
			previous = forward
		inbound.reverse()

	func line(reverse: bool) -> PackedVector3Array:
		return inbound if reverse else outbound


var routes: Dictionary[int, Route] = {}
var arrivals := 0
var revision := 0
var _doors := PackedInt32Array()
var _cursor := 0
var _sequence := 0
var _until_spawn := 0.0
var _time := 0.0
var _exit_ready: Dictionary[Vector2i, float] = {}
var _neighbors := {}
var _leaders := PackedInt32Array()
var _visited := PackedInt32Array()


func publish(store: PedestrianStore, paths: Dictionary) -> void:
	var next: Dictionary[int, Route] = {}
	for door: int in paths:
		var points: PackedVector3Array = paths[door]
		if points.size() < 2:
			continue
		var old := routes.get(door) as Route
		if old != null and old.source == points:
			next[door] = old
		else:
			var fresh := Route.new(points)
			fresh.exit_cell = _cell(points[-1])
			fresh.returning = next.size() % 2 == 1
			next[door] = fresh
	for id in store.path.size():
		var door := store.path[id]
		if door >= 0 and (not next.has(door) or next[door] != routes.get(door)):
			store.release(id)
	routes = next
	_doors = PackedInt32Array(routes.keys())
	_doors.sort()
	var ready: Dictionary[Vector2i, float] = {}
	for door in _doors:
		var cell := routes[door].exit_cell
		ready[cell] = _exit_ready.get(cell, 0.0)
	_exit_ready = ready
	if _doors.is_empty():
		_cursor = 0
		_sequence = 0
		_until_spawn = 0.0
		_time = 0.0
		_neighbors.clear()
	revision += 1


func tick(store: PedestrianStore, dt: float) -> void:
	if _doors.is_empty() or dt <= 0.0:
		return
	_neighbors.clear()
	for id in store.path.size():
		if store.path[id] < 0:
			continue
		var cell := _cell(store.position[id])
		if not _neighbors.has(cell):
			_neighbors[cell] = []
		_neighbors[cell].append(id)
	# All walkers decide against the same positions before anyone moves.
	_leaders.resize(store.path.size())
	for id in store.path.size():
		_leaders[id] = _leader(store, id) if store.path[id] >= 0 else -1
	_break_wait_cycles()
	for id in store.path.size():
		if store.path[id] >= 0 and _leaders[id] < 0:
			_advance(store, id, dt)
	_time += dt
	_until_spawn -= dt
	if _until_spawn <= 0.0 and store.count() < LIMIT:
		if _spawn(store):
			_until_spawn = clampf(11.0 / _doors.size(), 0.55, 6.0)
			if _exit_ready.size() == 1:
				_until_spawn = maxf(_until_spawn, EXIT_INTERVAL)
		else:
			_until_spawn = 0.15
	if store.count() > 0:
		revision += 1


func _spawn(store: PedestrianStore) -> bool:
	for attempt in mini(6, _doors.size()):
		var slot := _cursor % _doors.size()
		var door := _doors[slot]
		var route := routes[door]
		_cursor += 1
		if _exit_ready[route.exit_cell] > _time + 0.0001:
			continue
		var reverse := route.returning
		var line := route.line(reverse)
		if not _clear(store, line[0]):
			continue
		route.returning = not reverse
		_exit_ready[route.exit_cell] = _time + EXIT_INTERVAL
		var id := store.alloc()
		store.path[id] = door
		store.state[id] = int(reverse)
		store.position[id] = line[0]
		store.speed[id] = 1.12 + float((_sequence * 37 + door * 17) % 49) * 0.01
		_sequence += 1
		_advance(store, id, 0.0)
		return true
	return false


func _advance(store: PedestrianStore, id: int, dt: float) -> void:
	var line := routes[store.path[id]].line(store.state[id] == 1)
	var i := store.segment[id]
	var step := store.speed[id] * dt
	var s := store.s[id] + step
	while i + 1 < line.size():
		var delta := line[i + 1] - line[i]
		var length := delta.length()
		if length > 0.001 and s < length:
			store.segment[id] = i
			store.s[id] = s
			store.stride[id] += step
			store.position[id] = line[i].lerp(line[i + 1], s / length)
			delta.y = 0.0
			store.direction[id] = delta.normalized()
			return
		s = maxf(s - length, 0.0)
		i += 1
	store.release(id)
	arrivals += 1
	revision += 1


static func _cell(point: Vector3) -> Vector2i:
	return Vector2i(floori(point.x / GRID_STEP), floori(point.z / GRID_STEP))


# Opposing trips walk on their own right. At merges, use the existing leader
# or a stable slot tie break instead of stopping both streams indefinitely.
func _leader(store: PedestrianStore, id: int) -> int:
	var p := store.position[id]
	var cell := _cell(p)
	var forward := store.direction[id]
	for x in range(cell.x - 1, cell.x + 2):
		for z in range(cell.y - 1, cell.y + 2):
			var key := Vector2i(x, z)
			if not _neighbors.has(key):
				continue
			for other: int in _neighbors[key]:
				if id == other or store.path[other] < 0:
					continue
				var gap := store.position[other] - p
				if gap.length_squared() >= PERSONAL_SPACE * PERSONAL_SPACE:
					continue
				var heading := store.direction[other]
				if heading.dot(forward) < -0.3:
					continue
				var ahead := gap.dot(forward)
				if ahead > 0.0 and (gap.dot(heading) >= 0.0 or other < id):
					return other
	return -1


# A turn can close a loop of walkers each waiting on a different neighbor.
# Give one member priority per cycle. Each chain is traversed only once.
func _break_wait_cycles() -> void:
	_visited.resize(_leaders.size())
	_visited.fill(-1)
	for start in _leaders.size():
		if _visited[start] >= 0:
			continue
		var id := start
		while id >= 0 and _visited[id] < 0:
			_visited[id] = start
			id = _leaders[id]
		if id < 0 or _visited[id] != start:
			continue
		var winner := id
		var other := _leaders[id]
		while other != id:
			winner = mini(winner, other)
			other = _leaders[other]
		_leaders[winner] = -1


static func _clear(store: PedestrianStore, point: Vector3) -> bool:
	for slot in store.path.size():
		if store.path[slot] >= 0 and point.distance_squared_to(store.position[slot]) < SPAWN_CLEARANCE * SPAWN_CLEARANCE:
			return false
	return true
