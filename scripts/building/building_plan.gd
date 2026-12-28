extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.plan|deps=building_layout.gd,community_spec.gd,community_layout.gd,building_roads.gd,building_plan_state.gd,block_record.gd,block_settings.gd,building_record.gd,road_snapshot.gd,access_link.gd,geometry2d_util.gd|callers=building_tool.gd,building_view.gd,building_access.gd,main_ui.gd,building_panel.gd|risk=4
#@ai:tags=building,plan,state,generate,place,entrance,remove,save,roundtrip

# Only this data is saved. Road matches and meshes are derived from each committed plan.
const Layout = preload("res://scripts/building/building_layout.gd")
const Community = preload("res://scripts/building/community_spec.gd")
const CommunityLayout = preload("res://scripts/building/community_layout.gd")
const Roads = preload("res://scripts/building/building_roads.gd")
const PlanState = preload("res://scripts/building/building_plan_state.gd")
const AccessLink = preload("res://scripts/building/access_link.gd")
const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")
const ProfileOptions = Community.ProfileOptions
const DEFAULT_PATH_WIDTH := BlockSettings.DEFAULT_PATH_WIDTH
const TEMPLATE_SIZE := Vector2(12, 9)


# @AI:VAR command outcome: error or new state + preview geometry (sidewalks, old edges)
class PlanResult extends RefCounted:
	var error: String = ""
	var state: PlanState
	var selected: int = -1
	var block_id: int = -1
	var count: int = 0
	var outside: int = 0
	var sidewalks: Array[PackedVector2Array] = []
	var old_edges: PackedInt32Array = PackedInt32Array()

	func is_ok() -> bool:
		return error.is_empty()


static func empty() -> PlanState:
	return PlanState.new()


# @AI:BLOCK tags=plan.parse,save,restore
# @AI:FN =>building_tool.restore ; =>main_ui._restore_session
# @AI:SCHEMA input {next_id:int ; blocks:{id:int -> BlockRecord.to_save()} ; buildings:{id:int -> BuildingRecord.to_save()}}
# @AI:WHY parse order matches old save format: blocks first, then owned buildings
static func from_save(data: Dictionary) -> PlanState:
	if not data.get("blocks") is Dictionary or not data.get("buildings") is Dictionary:
		return empty()
	var result := PlanState.new()
	var raw_next: Variant = data.get("next_id")
	if raw_next is int:
		result.next_id = maxi(1, raw_next)
	var raw_blocks: Dictionary = data.blocks
	for key: Variant in raw_blocks:
		var raw_block: Variant = raw_blocks[key]
		if not key is int or key <= 0 or not raw_block is Dictionary:
			continue
		var block: Dictionary = raw_block
		if not block.get("boundary") is PackedVector2Array:
			continue
		var boundary: PackedVector2Array = block.boundary
		if not Layout.validate_boundary(boundary).is_empty():
			continue
		var settings := BlockSettings.new()
		var raw_settings: Variant = block.get("settings")
		if raw_settings is Dictionary:
			var stored: Dictionary = raw_settings
			var raw_profile: Variant = stored.get("profile")
			if raw_profile is String and Community.has_preset(raw_profile):
				var raw_far: Variant = stored.get("target_far")
				var raw_sun: Variant = stored.get("sun_coeff")
				var far := float(raw_far) if (raw_far is int or raw_far is float) and is_finite(float(raw_far)) else NAN
				var sun := float(raw_sun) if (raw_sun is int or raw_sun is float) and is_finite(float(raw_sun)) else NAN
				settings = Community.settings(raw_profile, far, sun)
				settings.seed = 1
			for field: String in ["seed", "spacing", "setback", "path_width"]:
				var value: Variant = stored.get(field)
				if not (value is int or value is float) or not is_finite(float(value)):
					continue
				if field == "seed":
					settings.seed = int(value)
				elif float(value) >= 0.0 and (field != "path_width" or float(value) > 0.0):
					match field:
						"spacing":
							settings.spacing = float(value)
						"setback":
							settings.setback = float(value)
						"path_width":
							settings.path_width = float(value)
		var edges := PackedInt32Array()
		var raw_edges: Variant = block.get("sidewalk_edges")
		if raw_edges is Array:
			for value: Variant in raw_edges:
				if value is int and value > 0:
					edges.append(value)
		var record := BlockRecord.new()
		record.id = key
		record.boundary = boundary.duplicate()
		record.settings = settings
		record.sidewalk_edges = edges
		result.blocks[key] = record
		result.next_id = maxi(result.next_id, key + 1)
	# @AI:WHY owner >= 0 must reference a loaded block -> orphans dropped
	var raw_buildings: Dictionary = data.buildings
	for key: Variant in raw_buildings:
		var raw_row: Variant = raw_buildings[key]
		if not key is int or key <= 0 or not raw_row is Dictionary:
			continue
		var row: Dictionary = raw_row
		if not row.get("footprint") is PackedVector2Array:
			continue
		var raw_entrance: Variant = row.get("entrance")
		if not raw_entrance is Vector2:
			continue
		var entrance: Vector2 = raw_entrance
		var footprint: PackedVector2Array = row.footprint
		if not entrance.is_finite() or not Layout.validate_boundary(footprint).is_empty():
			continue
		var raw_owner: Variant = row.get("block_id", -1)
		if not raw_owner is int:
			continue
		var owner: int = raw_owner
		if owner >= 0 and not result.blocks.has(owner):
			continue
		var record := BuildingRecord.from_save(key, owner, row)
		if record.profile != "" and not Community.has_preset(record.profile):
			record.profile = ""
			record.units = 1
		result.buildings[key] = record
		result.next_id = maxi(result.next_id, key + 1)
	return result


# @AI:WHY fixed TEMPLATE_SIZE rectangle -> rotated corners in CCW order
static func template_outline(center: Vector2, angle: float) -> PackedVector2Array:
	var half := TEMPLATE_SIZE * 0.5
	var points := PackedVector2Array()
	for sign_xy: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2.ONE, Vector2(-1, 1)]:
		points.append(center + (half * sign_xy).rotated(angle))
	return points


# @AI:BLOCK tags=plan.place,plan.generate,plan.edit
# @AI:FN <=building_tool.command,_stage ; <=building_plan_state.clone ; <=building_layout.fits
# @AI:WHY template buildings use block_id -1 and preserved true
static func place(data: PlanState, center: Vector2, angle: float, roads: RoadSnapshot, links: Array[AccessLink]) -> PlanResult:
	var footprint := template_outline(center, angle)
	if not Layout.fits(footprint, _obstacles(data, roads, links), BlockSettings.DEFAULT_SETBACK):
		return _failed("模板与道路、建筑或步道过近，请换个位置")
	var next := data.clone()
	var id: int = next.next_id
	var record := BuildingRecord.create(id, -1, footprint, footprint[0].lerp(footprint[1], 0.5))
	record.template = "house"
	record.template_size = TEMPLATE_SIZE
	record.template_angle = angle
	next.buildings[id] = record
	next.next_id += 1
	var result := PlanResult.new()
	result.state = next
	result.selected = id
	result.block_id = -1
	result.count = 1
	result.outside = 0
	return result


# @AI:FN <=building_tool.command,_stage ; <=community_spec.resolve ; <=community_layout.gd:generate
# @AI:WHY block_id >= 0 -> regenerate block, keep preserved rows and owned edges ; else create block
# @AI:WHY options null + compact source -> preset defaults (NAN), not stale zeroed fields
static func generate(data: PlanState, boundary: PackedVector2Array, seed_value: int, roads: RoadSnapshot,
		links: Array[AccessLink], block_id := -1, options: ProfileOptions = null) -> PlanResult:
	var error := Layout.validate_boundary(boundary)
	if not error.is_empty():
		return _failed(error)
	var next := data.clone()
	var outside := 0
	var settings := BlockSettings.new()
	var old_edges := PackedInt32Array()
	if block_id >= 0:
		if not next.blocks.has(block_id):
			return _failed("区块已不存在，请重新选择")
		var block: BlockRecord = next.blocks[block_id]
		settings = block.settings
		old_edges = block.sidewalk_edges.duplicate()
		var removed := PackedInt32Array()
		for record: BuildingRecord in next.buildings.values():
			if record.block_id != block_id:
				continue
			if record.preserved:
				if not Geometry2D.clip_polygons(record.footprint, boundary).is_empty():
					outside += 1
			else:
				removed.append(record.id)
		_remove_rows(next, removed)
		block.boundary = boundary.duplicate()
	else:
		block_id = next.next_id
		next.next_id += 1
		var record_block := BlockRecord.new()
		record_block.id = block_id
		record_block.boundary = boundary.duplicate()
		record_block.settings = BlockSettings.new()
		next.blocks[block_id] = record_block
	var previous: String = settings.profile if data.blocks.has(block_id) else Community.PROFILE_AUTO
	var requested := options.profile if options != null else previous
	var profile := Community.resolve(boundary, requested)
	if Community.has_preset(profile):
		var far := NAN
		var sun := NAN
		if options != null:
			far = options.target_far
			sun = options.sun_coeff
		elif Community.has_preset(settings.profile):
			far = settings.target_far
			sun = settings.sun_coeff
		settings = Community.settings(profile, far, sun)
	elif profile == BlockSettings.DEFAULT_PROFILE:
		if settings.profile != BlockSettings.DEFAULT_PROFILE:
			settings = BlockSettings.new()
	else:
		return _failed("请选择有效的住宅方案")
	# Retained sidewalk edges share their block's width. Do not resize them on a profile switch.
	if not old_edges.is_empty():
		settings.path_width = data.blocks[block_id].settings.path_width
	settings.seed = seed_value
	next.blocks[block_id].settings = settings
	var layout_roads := Roads.without_edges(roads, old_edges)
	var obstacles := _obstacles(next, layout_roads, links)
	var layout: Layout.Result
	if profile == BlockSettings.DEFAULT_PROFILE:
		layout = Layout.generate(boundary, settings, obstacles, Roads.street_axis(boundary, layout_roads))
	else:
		var occupied := Community.measure(boundary, next.buildings)
		var budget := CommunityLayout.Budget.new(settings)
		budget.used_base = occupied.base
		budget.used_floor = occupied.floor_area
		for row: BuildingRecord in next.buildings.values():
			budget.retained.append(CommunityLayout.Retained.new(row.footprint, row.height()))
		layout = CommunityLayout.generate(boundary, budget, obstacles)
	if not layout.error.is_empty():
		return _failed(layout.error)
	if layout.buildings.is_empty():
		if profile != BlockSettings.DEFAULT_PROFILE:
			return _failed("当前退距、间距或容积率下放不下新楼栋。可扩大用地或改选紧凑低层。")
		return _failed("退距后没有足够空间容纳建筑及入口步道，试试扩大区块")
	for candidate: Layout.Building in layout.buildings:
		var id: int = next.next_id
		next.next_id += 1
		var record := BuildingRecord.create(id, block_id, candidate.footprint, candidate.entrance)
		record.floors = candidate.floors
		record.facade = BuildingRecord.Facade.COOL if hash(candidate.entrance) % 3 == 0 else BuildingRecord.Facade.WARM
		if profile != BlockSettings.DEFAULT_PROFILE:
			record.profile = profile
			record.units = candidate.units
			record.floor_height = settings.floor_height
			record.roof = BuildingRecord.Roof.HIP if profile == Community.PROFILE_CHINESE else BuildingRecord.Roof.PARAPET
			record.facade = BuildingRecord.Facade.COOL if profile == Community.PROFILE_TOWER else BuildingRecord.Facade.WARM
		next.buildings[id] = record
	var entrances: Dictionary[Vector2, bool] = {}
	for candidate: Layout.Building in layout.buildings:
		entrances[candidate.entrance] = true
	var sidewalks: Array[PackedVector2Array] = []
	for network: Layout.Network in layout.networks:
		for line: PackedVector2Array in network.lines:
			if line.size() < 2 or entrances.has(line[0]):
				continue
			sidewalks.append(line)
	var result := PlanResult.new()
	result.state = next
	result.selected = -1
	result.block_id = block_id
	result.count = layout.buildings.size()
	result.outside = outside
	result.sidewalks = sidewalks
	result.old_edges = old_edges
	return result


# @AI:FN <=building_tool.command ; <=building_roads.reachable
# The walk network is now a set of road edges; moving a door only changes data.
# @AI:WHY wall < path_width or unreachable -> reject and keep old entrance
static func move_entrance(data: PlanState, id: int, wall: int, roads: RoadSnapshot) -> PlanResult:
	var next := data.clone()
	var row: BuildingRecord = next.buildings[id]
	var points: PackedVector2Array = row.footprint
	var a := points[wall]
	var b := points[(wall + 1) % points.size()]
	var door := a.lerp(b, 0.5)
	if door.is_equal_approx(row.entrance):
		return _failed("入口已在这面墙上")
	var width: float = DEFAULT_PATH_WIDTH
	if row.block_id >= 0:
		width = next.blocks[row.block_id].settings.path_width
	if a.distance_to(b) < width:
		return _failed("这面墙太短，无法留出入口通道")
	if row.block_id >= 0:
		var footprints: Array[PackedVector2Array] = []
		for other: BuildingRecord in next.buildings.values():
			footprints.append(other.footprint)
		if not Roads.reachable(door, roads, footprints, width):
			return _failed("此处无法接入区块步道或临街人行道，原入口已保留")
	row.entrance = door
	row.preserved = true
	var result := PlanResult.new()
	result.state = next
	return result


# @AI:FN <=building_tool._remove ; <=building_plan_state.clone
# @AI:WHY building_id >= 0 removes one row ; block_id >= 0 removes the whole block
static func remove(data: PlanState, building_id: int, block_id: int) -> PlanState:
	var next := data.clone()
	if building_id >= 0:
		if block_id < 0:
			next.buildings.erase(building_id)
		else:
			var removed := PackedInt32Array()
			removed.append(building_id)
			_remove_rows(next, removed)
	elif block_id >= 0:
		for record: BuildingRecord in next.buildings.values():
			if record.block_id == block_id:
				next.buildings.erase(record.id)
		next.blocks.erase(block_id)
	return next


# @AI:FN =>building_tool.near_path ; =>building_view._refresh_gardens
# @AI:WHY bounds array parallels polygons -> obstacle broad phase indexes by index
static func _bounds_for(polygons: Array[PackedVector2Array]) -> Array[Rect2]:
	var result: Array[Rect2] = []
	for polygon: PackedVector2Array in polygons:
		result.append(Geometry.polygon_bounds(polygon))
	return result


# @AI:FN <=building_layout.generate ; <=community_layout.gd:generate
# @AI:WHY obstacles = road shapes + building footprints + live access corridors
static func _obstacles(data: PlanState, roads: RoadSnapshot, links: Array[AccessLink]) -> Array[PackedVector2Array]:
	var polygons: Array[PackedVector2Array] = []
	polygons.append_array(roads.obstacles)
	for row: BuildingRecord in data.buildings.values():
		polygons.append(row.footprint)
	for link: AccessLink in links:
		# Ignore access corridors whose entire group is being regenerated.
		var active := false
		for id: int in link.users:
			if data.buildings.has(id):
				active = true
				break
		if not active:
			continue
		polygons.append(link.corridor)
	return polygons


# @AI:WHY miter join + butt cap -> matches rendered corridor footprint
static func corridor(line: PackedVector2Array, width: float) -> Array[PackedVector2Array]:
	return Geometry2D.offset_polyline(line, width * 0.5, Geometry2D.JOIN_MITER, Geometry2D.END_BUTT)


static func _remove_rows(data: PlanState, removed: PackedInt32Array) -> void:
	for id: int in removed:
		data.buildings.erase(id)


static func _failed(message: String) -> PlanResult:
	var result := PlanResult.new()
	result.error = message
	return result
