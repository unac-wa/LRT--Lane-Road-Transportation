extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.community_layout|deps=building_layout.gd,community_spec.gd,block_settings.gd|callers=building_plan.gd|risk=4
#@ai:tags=building,community,layout,rows,walk,network,candidate,budget
# @AI:INVARIANT budget.settings.profile is a community preset
# @AI:INVARIANT retained rows stay in place, new rows keep spacing and budget limits

const Layout = preload("res://scripts/building/building_layout.gd")
const Community = preload("res://scripts/building/community_spec.gd")

# @AI:VAR row planning constants: tolerance, sample step (m), sample cap, door approach (m)
const EPSILON := Layout.TOLERANCE
const SAMPLE_STEP := 2.5
const MAX_SAMPLES := 200
const DOOR_APPROACH := 1.5


# @AI:VAR walk lane: sample points, graph neighbors, door anchors, traversal flag
class Walk extends RefCounted:
	var junctions: PackedVector2Array
	var neighbors: Array[Walk] = []
	var doors: PackedVector2Array = PackedVector2Array()
	var visited := false

	func _init(first: Vector2, last: Vector2) -> void:
		junctions = PackedVector2Array([first, last])


# @AI:VAR building proposal: footprint, door, walk anchor, floors, units, row walk
class Candidate extends RefCounted:
	var footprint: PackedVector2Array = PackedVector2Array()
	var entrance: Vector2 = Vector2.ZERO
	var anchor: Vector2 = Vector2.ZERO
	var floors: int = 0
	var units: int = 0
	var walk: Walk

	func is_empty() -> bool:
		return footprint.is_empty()


# @AI:VAR preserved row: world footprint and height (m) re-accounted in budget
class Retained:
	var footprint: PackedVector2Array
	var height: float

	func _init(polygon: PackedVector2Array, span: float) -> void:
		footprint = polygon
		height = span


# @AI:VAR planning budget: settings, used base/floor area (m2), retained rows
class Budget:
	var settings: BlockSettings
	var used_base: float = 0.0
	var used_floor: float = 0.0
	var retained: Array[Retained] = []

	func _init(source: BlockSettings) -> void:
		settings = source


# @AI:VAR retained row in local frame: shape + height (m)
class LocalRetained:
	var shape: Layout.Shape
	var height: float

	func _init(local_shape: Layout.Shape, span: float) -> void:
		shape = local_shape
		height = span


# @AI:VAR planner state: local frame, site shape, obstacles, retained rows, preset dimensions
var _origin: Vector2 = Vector2.ZERO
var _site: Layout.Shape
var _blockers: Array[Layout.Shape] = []
var _retained: Array[LocalRetained] = []
var _profile: String = ""
var _spec: Community.CommunityPreset
var _unit_width: float = 0.0
var _depth: float = 0.0
var _setback: float = 0.0
var _radius: float = 0.0
var _gap: float = 0.0
var _floor_height: float = 0.0
var _max_floors: int = 0
var _roof_extra: float = 0.0
var _sun_coeff: float = 0.0
# @AI:VAR limits and walk registry: area budgets, keep-in rects, axis, stagger, lanes
var _base_budget: float = 0.0
var _floor_budget: float = 0.0
var _walk_limits: Rect2
var _build_limits: Rect2
var _axis_x: float = 0.0
var _axis_width: float = 0.0
var _stagger_side: float = 0.0
var _height_variant: int = 0
var _vertical_walks: Array[Walk] = []
var _horizontal_walks: Array[Walk] = []


# @AI:BLOCK tags=community.configure,community.rows,community.doors,community.candidates,community.networks
# @AI:FN <=building_plan.generate ; <=building_layout.validate_boundary
# @AI:WHY validate -> configure local frame -> plan rows in one fresh instance
static func generate(boundary: PackedVector2Array, budget: Budget, obstacles: Array[PackedVector2Array]) -> Layout.Result:
	var result := Layout.Result.new()
	result.error = Layout.validate_boundary(boundary)
	if not result.error.is_empty():
		return result
	var planner: RefCounted = new()
	result.error = planner._configure(boundary, budget, obstacles)
	if result.error.is_empty():
		planner._plan(result.buildings, result.networks)
	return result


# @AI:WHY preset spec -> derived row sizes, clearances, area budgets and local-frame obstacles
func _configure(boundary: PackedVector2Array, budget: Budget, obstacles: Array[PackedVector2Array]) -> String:
	var settings := budget.settings
	_profile = settings.profile
	_spec = Community.preset(_profile)
	if _spec == null:
		return "小区布局类型无效。"
	_unit_width = _spec.unit_width
	_depth = _spec.depth
	_setback = settings.setback
	_radius = settings.path_width * 0.5
	var spacing := settings.spacing
	_floor_height = settings.floor_height
	_roof_extra = settings.roof_extra
	_sun_coeff = settings.sun_coeff
	var max_height := settings.max_height
	var density := settings.max_density
	var far := settings.target_far
	var used_base := budget.used_base
	var used_floor := budget.used_floor
	for value: float in [_setback, _radius, spacing, _floor_height, _roof_extra, _sun_coeff, max_height, density, far, used_base, used_floor]:
		if not is_finite(value) or value < 0.0:
			return "小区规划参数须为有限的非负值。"
	if _radius <= EPSILON or _floor_height < 1.0:
		return "步道须有有效宽度，层高须至少为 1 米。"
	_gap = maxf(spacing, _spec.gap)
	_max_floors = floori(clampf((max_height - _roof_extra) / _floor_height, 0.0, float(_spec.max_floors)))
	_origin = boundary[0]
	_site = Layout.Shape.new(Layout._transform_polygon(boundary, _origin, Vector2.RIGHT, true))
	for row: Retained in budget.retained:
		var local := Layout.Shape.new(Layout._transform_polygon(row.footprint, _origin, Vector2.RIGHT, true))
		_retained.append(LocalRetained.new(local, row.height))
	var area := absf(Layout.Geometry.polygon_signed_area(_site.polygon))
	_base_budget = area * minf(density, 100.0) / 100.0 - used_base
	_floor_budget = area * far - used_floor
	for polygon: PackedVector2Array in obstacles:
		if polygon.size() < 3:
			continue
		var blocker := Layout.Shape.new(Layout._transform_polygon(polygon, _origin, Vector2.RIGHT, true))
		if _site.bounds.grow(_setback).intersects(blocker.bounds, true):
			_blockers.append(blocker)
	var rng := RandomNumberGenerator.new()
	rng.seed = settings.seed
	_stagger_side = -1.0 if rng.randi_range(0, 1) == 0 else 1.0
	_height_variant = posmod(rng.seed, 3)
	return ""


func _plan(buildings: Array[Layout.Building], networks: Array[Layout.Network]) -> void:
	if _max_floors < _spec.min_floors or _base_budget < _unit_width * _depth or _floor_budget < _unit_width * _depth * _spec.min_floors:
		return
	var margin := _setback + _radius + 0.05
	_walk_limits = _site.bounds.grow(-margin)
	if _walk_limits.size.x <= 0.0 or _walk_limits.size.y <= 0.0:
		return
	_build_limits = _walk_limits.grow(-(_radius + 0.5))
	if _build_limits.size.x < _unit_width:
		return
	_axis_x = _walk_limits.get_center().x
	var axis_width := maxf(_spec.axis_width, _radius * 2.0 + 2.0)
	if _build_limits.size.x >= 2.0 * _unit_width + axis_width:
		_axis_width = axis_width

	for x: float in [_walk_limits.position.x, _walk_limits.end.x]:
		_add_walk_runs(Vector2(x, _walk_limits.position.y), Vector2(x, _walk_limits.end.y), _vertical_walks)
	if _axis_width > 0.0:
		_add_walk_runs(Vector2(_axis_x, _walk_limits.position.y), Vector2(_axis_x, _walk_limits.end.y), _vertical_walks)
	_add_crosswalk(_walk_limits.position.y)

	var rows: Array[Array] = []
	var front := _walk_limits.end.y - _radius - DOOR_APPROACH
	var attempts := 0
	var retry_step := maxf(SAMPLE_STEP, _walk_limits.size.y / MAX_SAMPLES)
	var previous_floors := _spec.min_floors
	while front - _depth >= _build_limits.position.y and attempts < MAX_SAMPLES:
		attempts += 1
		var floors := _fit_row_height(rows.size(), front, previous_floors)
		var walks: Array[Walk] = []
		var walk_y := front + _radius + DOOR_APPROACH
		_add_walk_runs(Vector2(_walk_limits.position.x, walk_y), Vector2(_walk_limits.end.x, walk_y), walks)
		var groups := _row_candidates(walks, front, floors, rows.size())
		if groups.is_empty():
			front -= retry_step
			continue
		rows.append(groups)
		previous_floors = floors
		_horizontal_walks.append_array(walks)
		front -= _depth + _row_gap(floors)

	if rows.is_empty():
		return
	_add_crosswalk(_walk_limits.end.y)
	var candidates := _select(rows)
	_join_walks()
	_build_networks(candidates, buildings, networks)
	for walk: Walk in _horizontal_walks:
		walk.neighbors.clear()
	for walk: Walk in _vertical_walks:
		walk.neighbors.clear()


# @AI:WHY stair-step heights: edge rows lower, center rows taller, clamped by preset and budget
func _row_floors(row: int) -> int:
	match _profile:
		Community.PROFILE_TOWER:
			match row:
				0:
					return 18
				1:
					return mini(_max_floors, 20)
				_:
					return mini(_max_floors, 24 + _height_variant + row - 2)
		Community.PROFILE_CHINESE:
			var adjustment := _height_variant % 2 - 1 if row >= 3 else 0
			return mini(_max_floors, 5 + row + adjustment)
		_:
			return mini(_max_floors, 6 + 3 * row)


# @AI:WHY sun spacing -> lower row when previous row height needs more gap than available front
func _fit_row_height(row: int, front: float, previous_floors: int) -> int:
	var floors := _row_floors(row)
	var remaining := front - 2.0 * _depth - _build_limits.position.y
	# A modest height reduction can make room for another complete row.
	for alternative in range(floors - 1, maxi(previous_floors, floors - 2) - 1, -1):
		if _row_gap(floors) > remaining and _row_gap(alternative) <= remaining:
			return alternative
	return floors


# @AI:WHY sun_coeff * height ratio -> minimum gap between row footprints (m)
func _row_gap(floors: int) -> float:
	var shadow := (floors * _floor_height + _roof_extra) * _sun_coeff
	return maxf(maxf(_gap, shadow), 2.0 * _radius + DOOR_APPROACH + 0.5)


# @AI:WHY build one candidate per unit slot along the row walk ; values Array[Candidate]
func _row_candidates(walks: Array[Walk], front: float, floors: int, row: int) -> Array[Array]:
	var groups: Array[Array] = []
	var unit_budget := minf(_base_budget, _floor_budget / floors) / (_unit_width * _depth)
	var max_units := floori(minf(unit_budget, 2.0 if _profile == Community.PROFILE_TOWER else 3.0))
	var attempts := 0
	var retry_step := maxf(SAMPLE_STEP, _build_limits.size.x / MAX_SAMPLES)
	if _axis_width == 0.0:
		var cursor := _build_limits.position.x
		while cursor + _unit_width <= _build_limits.end.x and max_units > 0 and attempts < MAX_SAMPLES:
			attempts += 1
			var chosen := false
			for units in range(max_units, 0, -1):
				var candidate := _candidate(walks, cursor, cursor + _unit_width * units, front, floors, units)
				if not candidate.is_empty():
					groups.append([candidate])
					cursor += _unit_width * units + _gap
					chosen = true
					break
			if not chosen:
				cursor += retry_step
		return groups

	var wing_width := _build_limits.size.x * 0.5
	var offset := _axis_width * 0.5
	var stagger := minf(_unit_width * 0.45, maxf(0.0, wing_width - offset - _unit_width))
	while offset + _unit_width <= wing_width and max_units > 0 and attempts < MAX_SAMPLES:
		attempts += 1
		var preferred: Array[Candidate] = []
		var selected: Array[Candidate] = []
		for units in range(max_units, 0, -1):
			var span := _unit_width * units
			if offset + span > wing_width:
				continue
			var pair: Array[Candidate] = []
			for side: float in [-1.0, 1.0]:
				var shift := 0.0
				if _profile == Community.PROFILE_GARDEN and row % 2 != 0 and side == _stagger_side:
					shift = stagger
				var near := _axis_x + side * (offset + shift)
				var far_end := near + side * span
				var candidate := _candidate(walks, minf(near, far_end), maxf(near, far_end), front, floors, units)
				if not candidate.is_empty():
					pair.append(candidate)
			if not pair.is_empty() and preferred.is_empty():
				preferred = pair
			if pair.size() == 2 or (_profile != Community.PROFILE_CHINESE and not pair.is_empty()):
				selected = pair
				break
		if selected.is_empty():
			selected = preferred
		if selected.is_empty():
			offset += retry_step
			continue
		if _profile == Community.PROFILE_CHINESE:
			groups.append(selected)
		else:
			for candidate: Candidate in selected:
				groups.append([candidate])
		offset += selected[0].units * _unit_width + _gap
	return groups


# @AI:WHY walk segment [left, right] -> footprint pushed outward from front, door at walk midpoint
func _candidate(walks: Array[Walk], left: float, right: float, front: float, floors: int, units: int) -> Candidate:
	var result := Candidate.new()
	if left < _build_limits.position.x or right > _build_limits.end.x:
		return result
	var entrance := Vector2((left + right) * 0.5, front)
	var anchor := entrance + Vector2(0.0, _radius + DOOR_APPROACH)
	for walk: Walk in walks:
		if anchor.x < walk.junctions[0].x or anchor.x > walk.junctions[1].x:
			continue
		# Snap the attachment to the actual centerline before sharing it with the branch.
		anchor.y = walk.junctions[0].y
		var footprint := PackedVector2Array([
			Vector2(right, front), Vector2(left, front),
			Vector2(left, front - _depth), Vector2(right, front - _depth),
		])
		var shape := Layout.Shape.new(footprint)
		if not _clear(shape) or not _spaced_from_retained(shape, floors):
			return result
		var branch := Rect2(Vector2(entrance.x - _radius, front), Vector2(2.0 * _radius, anchor.y - front))
		if not _clear(Layout.Shape.new(Layout._rectangle(branch))):
			return result
		result.footprint = footprint
		result.entrance = entrance
		result.anchor = anchor
		result.floors = floors
		result.units = units
		result.walk = walk
		return result
	return result


# @AI:WHY preserved rows are fixed obstacles -> reject candidate within sun gap / spacing
func _spaced_from_retained(shape: Layout.Shape, floors: int) -> bool:
	for existing: LocalRetained in _retained:
		var other := existing.shape
		if not Layout._avoids(shape, [other], _gap):
			return false
		var a := shape.bounds
		var b := other.bounds
		if a.end.x <= b.position.x or a.position.x >= b.end.x:
			continue
		if a.position.y >= b.end.y:
			if a.position.y - b.end.y + EPSILON < _row_gap(floors):
				return false
		elif b.position.y - a.end.y + EPSILON < existing.height * _sun_coeff:
			return false
	return true


# @AI:WHY greedy row walk -> pick non-overlapping candidates up to budget, row by row
func _select(rows: Array[Array]) -> Array[Candidate]:
	var selected: Array[Candidate] = []
	var longest := 0
	for row: Array in rows:
		longest = maxi(longest, row.size())
	# Give each row its first group before filling the rows out toward their edges.
	for slot in longest:
		for row: Array in rows:
			if slot >= row.size():
				continue
			var group: Array = row[slot]
			var base := 0.0
			for candidate: Candidate in group:
				base += _unit_width * _depth * candidate.units
			var first: Candidate = group[0]
			var floor_area := base * first.floors
			if base > _base_budget or floor_area > _floor_budget:
				continue
			_base_budget -= base
			_floor_budget -= floor_area
			for candidate: Candidate in group:
				selected.append(candidate)
	if selected.is_empty():
		for row: Array in rows:
			for group: Array in row:
				var candidate: Candidate = group[0]
				var base := _unit_width * _depth * candidate.units
				if base <= _base_budget and base * candidate.floors <= _floor_budget:
					var single: Array[Candidate] = [candidate]
					return single
	return selected


# @AI:WHY clearance check: inside build limits and free of blockers and retained rows
func _clear(shape: Layout.Shape) -> bool:
	return Layout._within(shape, _site, _setback) and Layout._avoids(shape, _blockers, _setback)


# @AI:WHY crosswalk links vertical walks at local row y
func _add_crosswalk(y: float) -> void:
	for walk: Walk in _horizontal_walks:
		if absf(walk.junctions[0].y - y) < 2.0 * _radius:
			return
	_add_walk_runs(Vector2(_walk_limits.position.x, y), Vector2(_walk_limits.end.x, y), _horizontal_walks)


# @AI:WHY register axis-aligned segment on matching horizontal/vertical walk lanes
func _add_walk_runs(start: Vector2, end: Vector2, walks: Array[Walk]) -> void:
	var count := clampi(ceili(start.distance_to(end) / SAMPLE_STEP), 1, MAX_SAMPLES)
	var run_start := start
	var previous := start
	for i in range(1, count + 1):
		var point := end if i == count else start.lerp(end, float(i) / count)
		var bounds := Layout._segment_bounds(previous, point).grow(_radius)
		if not _clear(Layout.Shape.new(Layout._rectangle(bounds))):
			if run_start != previous:
				walks.append(Walk.new(run_start, previous))
			run_start = point
		previous = point
	if run_start != end:
		walks.append(Walk.new(run_start, end))


# @AI:WHY connect lane graph -> nearest-lane walk links for door routing
func _join_walks() -> void:
	for horizontal: Walk in _horizontal_walks:
		var h0 := horizontal.junctions[0]
		var h1 := horizontal.junctions[1]
		for vertical: Walk in _vertical_walks:
			var v0 := vertical.junctions[0]
			var v1 := vertical.junctions[1]
			if v0.x < h0.x or v0.x > h1.x or h0.y < v0.y or h0.y > v1.y:
				continue
			var crossing := Vector2(v0.x, h0.y)
			horizontal.junctions.append(crossing)
			vertical.junctions.append(crossing)
			horizontal.neighbors.append(vertical)
			vertical.neighbors.append(horizontal)


# @AI:WHY candidates -> Layout.Building rows (local -> world) and merged walk networks
func _build_networks(candidates: Array[Candidate], buildings: Array[Layout.Building], networks: Array[Layout.Network]) -> void:
	var occupants: Dictionary[Vector2, Candidate] = {}
	for candidate: Candidate in candidates:
		var walk := candidate.walk
		walk.junctions.append(candidate.anchor)
		walk.doors.append(candidate.entrance)
		occupants[candidate.entrance] = candidate
	for candidate: Candidate in candidates:
		var start := candidate.walk
		if start.visited:
			continue
		var network := Layout.Network.new()
		var pending: Array[Walk] = [start]
		start.visited = true
		var cursor := 0
		while cursor < pending.size():
			var walk := pending[cursor]
			cursor += 1
			var tangent := walk.junctions[0].direction_to(walk.junctions[1])
			var line := Layout._ordered_vertices(walk.junctions, tangent)
			network.lines.append(Layout._transform_polygon(line, _origin, Vector2.RIGHT))
			for door: Vector2 in walk.doors:
				var source: Candidate = occupants[door]
				network.lines.append(Layout._transform_polygon(PackedVector2Array([door, source.anchor]), _origin, Vector2.RIGHT))
				var building := Layout.Building.new()
				building.footprint = Layout._transform_polygon(source.footprint, _origin, Vector2.RIGHT)
				building.entrance = door + _origin
				building.floors = source.floors
				building.units = source.units
				building.network = networks.size()
				buildings.append(building)
			for neighbor: Walk in walk.neighbors:
				if not neighbor.visited:
					neighbor.visited = true
					pending.append(neighbor)
		networks.append(network)
