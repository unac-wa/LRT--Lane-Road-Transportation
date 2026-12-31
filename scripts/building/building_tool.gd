extends Node3D

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.tool|deps=building_plan.gd,building_access.gd,building_roads.gd,building_sidewalks.gd,building_view.gd,building_panel.gd,building_plan_state.gd,block_settings.gd,building_record.gd,block_record.gd,road_snapshot.gd,access_link.gd,geometry2d_util.gd|callers=main.gd,main_base.gd,main_input.gd,main_ui.gd,input_build.gd,selection_presenter.gd|risk=4
#@ai:tags=building,tool,preview,access,walk,command,select,edit,staging,worker
# @AI:INVARIANT preview state set and cleared as a triple: _preview, _preview_roads, _preview_matches
# @AI:INVARIANT _published false means builder roads changed and snapshot is stale ; _virtual_roads skips geometry_settled

signal committed(before: PlanState, after: PlanState, road_before: RoadState, road_after: RoadState)  # @AI:SIG emit=_commit ; connect=main.gd:_ready
signal sidewalk_requested  # @AI:SIG emit=command ; connect=main.gd:_ready
signal walks_published(paths: Dictionary)  # @AI:SIG emit=_publish_walks ; connect=main.gd:_ready

const Plan = preload("res://scripts/building/building_plan.gd")
const Access = preload("res://scripts/building/building_access.gd")
const Roads = preload("res://scripts/building/building_roads.gd")
const Sidewalks = preload("res://scripts/building/building_sidewalks.gd")
const View = preload("res://scripts/building/building_view.gd")
const PanelUI = preload("res://scripts/hud/panel/building_panel.gd")
const PlanState = preload("res://scripts/building/building_plan_state.gd")
const AccessLink = preload("res://scripts/building/access_link.gd")
const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")


# @AI:VAR plan and access state: current document, solved links and reachable walks
var data: PlanState = Plan.empty()
var access: Access.Result = Access.solve(data, Roads.capture(null))
var _reachable: Dictionary[int, PackedVector3Array] = {}

# @AI:VAR tool state: mode, selection and placement draft
var mode := "draw"
var active := false
var background_access_enabled := true
var _boundary := PackedVector2Array()
var _return_mode := "draw"
var _selected := -1
var _block := -1
var _wall := 0
var _angle := 0.0
var _cursor := Vector2.INF

# @AI:VAR preview and async state: staged plan, preview roads, preview links and worker task
var _preview: Plan.PlanResult = null
var _preview_roads: RoadSnapshot = null
var _preview_matches: Access.Result = null
var _roads: RoadSnapshot = Roads.capture(null)
var _published := true
var _virtual_roads := false
var _task := -1
var _job: AccessJob

# @AI:VAR nodes and caches: view, panel, road builder, graph, footprint bounds
var _view := View.new()
var _panel: PanelUI
var _builder: RoadMeshBuilder
var _graph: RoadGraph
var _footprint_bounds: Dictionary[int, Rect2] = {}


# @AI:SCHEMA AccessJob: roads:RoadSnapshot ; result:Access.Result ; paths:Dictionary[int,PackedVector3Array]
# @AI:WHY job object runs on worker thread -> owns snapshot and inputs, no node access
class AccessJob:
	var roads: RoadSnapshot
	var result: Access.Result
	var paths: Dictionary[int, PackedVector3Array] = {}

	func solve(snapshot: PlanState) -> void:
		result = Access.solve(snapshot, roads)
		paths = Access.walking_paths(snapshot, roads, result)


# @AI:WHY wire panel action and builder rebuild signals once before first use
func setup(panel: PanelUI, builder: RoadMeshBuilder, graph: RoadGraph) -> void:
	add_child(_view)
	_panel = panel
	_builder = builder
	_graph = graph
	_panel.action.connect(command)
	_builder.mesh_rebuilt.connect(_on_published)


# @AI:WHY new mesh published -> roads snapshot can be recaptured
func _on_published() -> void:
	_published = true


# @AI:WHY background worker only for large idle sets ; interactive calls join task first
# @AI:HAZARD snapshot capture reuses mutable spans -> one capture at a time
# Called after input/drag handling. A final drag frame may already have been
# published before mouse release, so retain the notification until it settles.
func refresh_roads(background := false) -> void:
	if _task >= 0:
		if background and not WorkerThreadPool.is_task_completed(_task):
			return
		_finish_access()
	if not _published or (not active and is_empty()) or not _builder.geometry_settled():
		return
	_published = false
	_virtual_roads = false
	# Capture reuses mutable sidewalk spans. Only one snapshot may be solving
	# at a time, and interactive planning always joins it before using roads.
	var roads := Roads.capture(_builder)
	if background and background_access_enabled and not active and _preview == null \
			and (data.buildings.size() >= 64 or not data.blocks.is_empty()):
		_job = AccessJob.new()
		_job.roads = roads
		_task = WorkerThreadPool.add_task(_job.solve.bind(data.clone()))
		if _task >= 0:
			return
		_job = null
	_roads = roads
	if _preview != null:
		_back()
	_sync()
	if active:
		_status()


# @AI:WHY always join worker task ; discard skips adoption, _published means newer capture already queued
# @AI:HAZARD WorkerThreadPool.wait_for_task_completion blocks main thread until job returns
func _finish_access(discard := false) -> void:
	if _task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	var completed := _job
	_job = null
	if discard or _published:
		return
	_roads = completed.roads
	access = completed.result
	_publish_walks(completed.paths)
	_view.sync(data, access, true, _roads, null, not active)


# @AI:WHY release worker task before node leaves tree -> no dangling thread callback
func _exit_tree() -> void:
	_finish_access(true)


# @AI:INVARIANT true when plan holds neither buildings nor blocks
func is_empty() -> bool:
	return data.buildings.is_empty() and data.blocks.is_empty()


# @AI:WHY draft exists when staged preview or unfinished boundary polyline present
func has_draft() -> bool:
	return _preview != null or not _boundary.is_empty()


# @AI:WHY activation resets mode, refreshes roads (geometry may have updated) and updates HUD status
func activate(enabled: bool) -> void:
	active = enabled
	_reset("draw" if is_empty() else "select")
	if active:
		refresh_roads()
		_status()
	else:
		_view.hide_guides()


# @AI:WHY loading restore drops stale roads snapshot and marks published -> next capture picks fresh geometry
# @AI:HAZARD pending worker result discarded before replacing document
func restore(state: PlanState, loading := false) -> void:
	if _task >= 0:
		_finish_access(true)
		_published = true
	_preview = null
	_preview_roads = null
	_preview_matches = null
	data = state.clone()
	_virtual_roads = false
	if loading:
		_roads = Roads.capture(null)
		_published = true
	_reset("draw" if is_empty() else "select")
	_sync()
	if active:
		_status()


# @AI:WHY cache footprint AABB per building -> near_path queries skip full rebuild
func _refresh_bounds() -> void:
	_footprint_bounds.clear()
	for row: BuildingRecord in data.buildings.values():
		_footprint_bounds[row.id] = Geometry.polygon_bounds(row.footprint)


# @AI:WHY store reachable walks and notify listeners
func _publish_walks(paths: Dictionary[int, PackedVector3Array]) -> void:
	_reachable = paths
	walks_published.emit(paths)


# @AI:WHY full refresh: bounds, access solve, walks, view
func _sync() -> void:
	_refresh_bounds()
	access = Access.solve(data, _roads)
	_publish_walks(Access.walking_paths(data, _roads, access))
	_view.sync(data, access, true, _roads)


# @AI:WHY AABB overlap filter over cached footprints -> candidates near a path
# Include only committed footprints. Appearance and floor edits keep these bounds.
func near_path(path: PackedVector3Array, margin: float) -> Array[BuildingRecord]:
	var rows: Array[BuildingRecord] = []
	if path.is_empty() or _footprint_bounds.is_empty():
		return rows
	var points := PackedVector2Array()
	for point: Vector3 in path:
		points.append(PointUtil.point_to_xz(point))
	var box := Geometry.polygon_bounds(points).grow(margin)
	for id: int in _footprint_bounds:
		if box.intersects(_footprint_bounds[id]):
			rows.append(data.buildings[id])
	return rows


# @AI:WHY cancel preview, restore auto profile on draw, clear selection/boundary state
func _reset(next_mode: String) -> void:
	if _preview != null:
		_preview = null
		_preview_roads = null
		_preview_matches = null
		_view.sync(data, access, true, _roads)
	if next_mode == "draw":
		_panel.set_profile("auto")
	_mode_and_cursor(next_mode)
	_boundary.clear()
	_selected = -1
	_block = -1
	_wall = 0
	_angle = 0.0


# @AI:WHY switch mode, clear cursor and erase draft ghost
func _mode_and_cursor(next_mode: String) -> void:
	mode = next_mode
	_cursor = Vector2.INF
	_view.draft(PackedVector2Array(), _cursor, false)


# @AI:WHY pointer move redraws draft only in draw/template modes
func hover(point: Vector2) -> void:
	if _cursor == point or mode not in ["draw", "template"]:
		return
	_cursor = point
	_draft()


# @AI:WHY template mode previews full rotated outline at cursor ; draw mode shows open polyline
func _draft() -> void:
	if mode == "template" and _cursor.is_finite():
		_view.draft(Plan.template_outline(_cursor, _template_angle(_cursor)), _cursor, true)
	else:
		_view.draft(_boundary, _cursor, false)


# @AI:WHY street axis plus manual quarter-turn _angle -> template door faces closest usable curb
func _template_angle(point: Vector2) -> float:
	return Roads.template_angle(point, _roads, BlockSettings.DEFAULT_PATH_WIDTH) + _angle


# @AI:WHY click dispatch per mode: close polygon / place template / pick building or block
# @AI:HAZARD click within 1.5 m of first vertex closes boundary -> must have >= 3 points
func click(point: Vector2, camera: Camera3D, screen: Vector2) -> void:
	match mode:
		"draw":
			if _boundary.size() >= 3 and point.distance_to(_boundary[0]) <= 1.5:
				command("preview")
				return
			if _boundary.is_empty() or _boundary[-1].distance_to(point) > 0.05:
				_boundary.append(point)
				_draft()
				_status()
		"template":
			if _ready_to_plan():
				_stage(Plan.place(data, point, _template_angle(point), _roads, access.links))
		"select":
			_selected = _view.pick(camera.project_ray_origin(screen), camera.project_ray_normal(screen))
			_wall = 0
			_block = -1
			if _selected >= 0:
				_block = data.buildings[_selected].block_id
			else:
				for block: BlockRecord in data.blocks.values():
					if Geometry2D.is_point_in_polygon(point, block.boundary):
						_block = block.id
			if _block >= 0:
				_panel.seed_value = data.blocks[_block].settings.seed
				_panel.set_options(data.blocks[_block].settings)
			_status()


# @AI:WHY gate staging on settled road geometry ; refresh roads before planning
# @AI:HAZARD not settled and not virtual -> user gets Chinese status message
func _ready_to_plan() -> bool:
	if not _builder.geometry_settled() and not _virtual_roads:
		_status("道路正在更新，请稍后再预览")
		return false
	refresh_roads()
	return true


# @AI:BLOCK tags=command,preview,confirm,remove,entrance,wall
# @AI:WHY string action dispatch from HUD panel -> command table
func command(action: String) -> void:
	if not active:
		return
	match action:
		"sidewalk":
			sidewalk_requested.emit()
			return
		"entrance":
			if _selected < 0 or not _ready_to_plan():
				return
			var result := Plan.move_entrance(data, _selected, _wall, _roads)
			if not result.is_ok():
				_status(result.error)
				return
			_commit(result.state)
		"draw", "template", "select":
			_reset(action)
		"rotate":
			_angle = fposmod(_angle + PI * 0.5, TAU)
			_draft()
		"cancel":
			_reset("draw" if is_empty() else "select")
		"back":
			_back()
		"redraw":
			if _block < 0:
				return
			_selected = -1
			_mode_and_cursor("draw")
			_boundary.clear()
		"preview", "regenerate":
			if not _ready_to_plan():
				return
			var boundary: PackedVector2Array = data.blocks[_block].boundary if action == "regenerate" else _boundary
			_stage(Plan.generate(data, boundary, _panel.seed_value, _roads, access.links, _block, _panel.options()))
			return
		"confirm":
			_confirm()
			return
		"remove":
			_remove()
		"previous_wall", "next_wall":
			if _selected < 0:
				return
			_wall = posmod(_wall + (1 if action == "next_wall" else -1), data.buildings[_selected].footprint.size())
		"floors_up", "floors_down", "roof", "facade", "wall":
			if _selected >= 0:
				_edit(action)
	_status()


# @AI:WHY confirm staged preview: write walks to road graph, swap road snapshot, commit state
# @AI:HAZARD partial failure: graph erase/write already applied before commit -> road state captured both sides
func _confirm() -> void:
	if not _ready_to_plan() or _preview == null:
		return
	var next: PlanState = _preview.state
	var block_id: int = _preview.block_id
	var lines: Array[PackedVector2Array] = _preview.sidewalks
	var old_edges: PackedInt32Array = _preview.old_edges
	var road_before: RoadState = null
	var road_after: RoadState = null
	if _graph != null and (not lines.is_empty() or not old_edges.is_empty()):
		road_before = RoadState.capture(_graph)
		Sidewalks.erase(_graph, old_edges)
		var width: float = next.blocks[block_id].settings.path_width
		var written := Sidewalks.write(_graph, lines, width)
		next.blocks[block_id].sidewalk_edges = written.edges
		road_after = RoadState.capture(_graph)
		var base := Roads.without_edges(_roads, old_edges)
		_roads = Roads.with_networks(base, lines, width, written.line_edges) if not lines.is_empty() else base
		_virtual_roads = true
		_published = false
	_selected = _preview.selected
	_block = block_id
	if _block >= 0:
		_panel.set_options(next.blocks[_block].settings)
	_wall = 0
	# @AI:WHY no deep copy: Access.Result is immutable after solve and the slot is nulled below
	var matches: Access.Result = _preview_matches
	_preview = null
	_preview_roads = null
	_preview_matches = null
	_boundary.clear()
	_mode_and_cursor("select")
	_commit(next, true, road_before, road_after, matches)


# @AI:WHY block removal also erases its sidewalk edges from graph and snapshot
# @AI:HAZARD building removal keeps block walks ; block removal drops them
func _remove() -> void:
	if _selected < 0 and _block < 0:
		return
	var removed_edges := PackedInt32Array()
	var road_before: RoadState = null
	var road_after: RoadState = null
	if _selected < 0 and _block >= 0 and data.blocks.has(_block):
		removed_edges = data.blocks[_block].sidewalk_edges
		if _graph != null and not removed_edges.is_empty():
			road_before = RoadState.capture(_graph)
			Sidewalks.erase(_graph, removed_edges)
			road_after = RoadState.capture(_graph)
	var next := Plan.remove(data, _selected, _block)
	_reset("select")
	if removed_edges.is_empty():
		_commit(next)
	else:
		var filtered := Roads.without_edges(_roads, removed_edges)
		_roads = filtered
		_virtual_roads = true
		_published = false
		_commit(next, true, road_before, road_after, Access.solve(next, filtered))


# @AI:WHY back: cancel preview to return mode, else undo last boundary vertex, else reset selection
func _back() -> void:
	if _preview != null:
		_preview = null
		_preview_roads = null
		_preview_matches = null
		_view.sync(data, access, true, _roads)
		_mode_and_cursor(_return_mode)
	elif not _boundary.is_empty():
		_boundary.resize(_boundary.size() - 1)
	else:
		_reset("select")
	_draft()


# @AI:WHY stage preview: build preview roads from virtual edges, solve access, sync view and HUD summary
# @AI:HAZARD preview state is cloned -> real plan still holds old sidewalk_edges until confirm
func _stage(result: Plan.PlanResult) -> void:
	if not result.is_ok():
		_status(result.error)
		return
	_return_mode = mode
	_mode_and_cursor("preview")
	_preview = result
	var lines: Array[PackedVector2Array] = result.sidewalks
	var old_edges: PackedInt32Array = result.old_edges
	var base := Roads.without_edges(_roads, old_edges)
	var preview_roads := base
	var block_id: int = result.block_id
	var width: float = BlockSettings.DEFAULT_PATH_WIDTH
	if block_id >= 0 and result.state.blocks.has(block_id):
		width = result.state.blocks[block_id].settings.path_width
	var preview_edges := Roads.preview_edges(lines)
	if block_id >= 0 and not lines.is_empty():
		preview_roads = Roads.with_networks(base, lines, width, preview_edges)
	_preview_roads = preview_roads
	var preview_state: PlanState = result.state.clone()
	if block_id >= 0 and preview_state.blocks.has(block_id):
		preview_state.blocks[block_id].sidewalk_edges = preview_edges
	var matches := Access.solve(preview_state, preview_roads)
	_preview_matches = matches
	var preview := View.Preview.new()
	preview.lines = lines
	preview.width = width
	_view.sync(result.state, matches, true, _roads, preview)
	_view.guides(result.state, matches, -1, result.block_id, 0, data.next_id)
	var offline: int = result.state.buildings.size() - matches.connected.size()
	var message := "新增 %d 栋 · 全场未接入街道 %d 栋" % [result.count, offline]
	if result.outside > 0:
		message += "\n有 %d 栋已编辑建筑落在新边界外，将原位保留。" % result.outside
	var summary := ""
	if result.block_id >= 0:
		summary = Plan.Community.describe(result.state.blocks[result.block_id], result.state.buildings)
	_panel.show_state(mode, message, null, result.block_id, 0, summary)


# @AI:BLOCK tags=edit,status,summary
# @AI:WHY appearance/floor edits mark preserved and commit with spatial=false (no re-solve)
func _edit(action: String) -> void:
	var next := data.clone()
	var row: BuildingRecord = next.buildings[_selected]
	match action:
		"floors_up", "floors_down":
			row.floors = clampi(row.floors + (1 if action == "floors_up" else -1), BuildingRecord.MIN_FLOORS, BuildingRecord.MAX_FLOORS)
		"roof":
			# @AI:WHY cycle 0..2: preset buildings walk roof style order, decor builds keep flat/parapet
			if row.profile != "":
				row.roof = ((row.roof + 1) % 3) as BuildingRecord.Roof
			else:
				row.roof = BuildingRecord.Roof.PARAPET if row.roof == BuildingRecord.Roof.FLAT else BuildingRecord.Roof.FLAT
		"facade":
			row.facade = BuildingRecord.Facade.COOL if row.facade == BuildingRecord.Facade.WARM else BuildingRecord.Facade.WARM
		"wall":
			row.overrides.toggle(_wall, 0)
	row.preserved = true
	_commit(next, false)


# @AI:WHY adoption path: reuse pre-solved matches when road snapshot swapped, else resolve spatially
func _commit(next: PlanState, spatial := true, road_before: RoadState = null, road_after: RoadState = null, matches: Access.Result = null) -> void:
	var before := data
	data = next
	if matches != null:
		_refresh_bounds()
		access = matches
		_publish_walks(Access.walking_paths(data, _roads, access))
		_view.sync(data, access, true, _roads)
	elif spatial:
		_sync()
	else:
		_view.sync(data, access, false)
	committed.emit(before, data, road_before, road_after)


# @AI:WHY HUD hint text per mode/selection and guide overlay refresh ; explicit message overrides defaults
# @AI:HAZARD skipped while inactive or in preview mode -> preview message owned by _stage
func _status(message := "") -> void:
	if not active or mode == "preview":
		return
	var row: BuildingRecord = data.buildings.get(_selected, null)
	if message.is_empty():
		match mode:
			"draw":
				message = "已放 %d 个点，点击起点闭合区块" % _boundary.size()
			"template":
				message = "点击预览住宅，按 R 旋转 90°"
			"select":
				if row != null:
					if _reachable.has(_selected):
						message = "可步行至街道"
					elif access.connected.has(_selected):
						message = "门前有步道，未连通街道"
					else:
						message = "未接入人行道"
					message += " · 重生成时保留" if row.preserved else " · 编辑后将保留"
					message += "\n橙色边是选中的墙面。"
					var invalid := View.Components.invalid_overrides(row)
					if not invalid.is_empty():
						message += "\n已保留失效墙段设置 " + ", ".join(invalid)
				elif _block >= 0:
					message = "重生成保留模板和已编辑建筑。删除区块将移除区块内的自动建筑和步道。"
				else:
					message = "点击楼栋或区块内的空地"
	var summary := ""
	if mode == "select" and _block >= 0 and row == null:
		summary = Plan.Community.describe(data.blocks[_block], data.buildings)
		var homes := 0
		var linked := 0
		for home: BuildingRecord in data.buildings.values():
			if home.block_id == _block:
				homes += 1
				if _reachable.has(home.id):
					linked += 1
		summary += "\n本区块步行通街 %d / %d 栋" % [linked, homes]
	_panel.show_state(mode, message, row, _block, _wall, summary)
	_view.guides(data, access, _selected, _block, _wall, -1)
