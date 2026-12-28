extends Node3D

signal committed(before: Dictionary, after: Dictionary, road_before: Variant, road_after: Variant)
signal sidewalk_requested
signal walks_published(paths: Dictionary)

const Plan = preload("res://scripts/building/building_plan.gd")
const Access = preload("res://scripts/building/building_access.gd")
const Roads = preload("res://scripts/building/building_roads.gd")
const Sidewalks = preload("res://scripts/building/building_sidewalks.gd")
const View = preload("res://scripts/building/building_view.gd")
const PanelUI = preload("res://scripts/hud/panel/building_panel.gd")

var data := Plan.empty()
var access := Access.solve(data, Roads.capture(null))
var _reachable := {}
var mode := "draw"
var active := false
var _view := View.new()
var _panel: PanelUI
var _builder: RoadMeshBuilder
var _graph: RoadGraph
var _roads := Roads.capture(null)
var _published := true
var _task := -1
var _job: AccessJob
var _virtual_roads := false
var _boundary := PackedVector2Array()
var _preview := {}
var _preview_roads := {}
var _preview_matches := {}
var _return_mode := "draw"
var _selected := -1
var _block := -1
var _wall := 0
var _angle := 0.0
var _cursor := Vector2.INF
var _footprint_bounds := {}


class AccessJob:
	var roads: Dictionary
	var result: Dictionary
	var paths: Dictionary

	func solve(snapshot: Dictionary) -> void:
		result = Access.solve(snapshot, roads)
		paths = Access.walking_paths(snapshot, roads, result)


func setup(panel: PanelUI, builder: RoadMeshBuilder, graph: RoadGraph) -> void:
	add_child(_view)
	_panel = panel
	_builder = builder
	_graph = graph
	_panel.action.connect(command)
	_builder.mesh_rebuilt.connect(_on_published)


func _on_published() -> void:
	_published = true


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
	if background and not active and _preview.is_empty() and (data.buildings.size() >= 64 or not data.blocks.is_empty()):
		_job = AccessJob.new()
		_job.roads = roads
		_task = WorkerThreadPool.add_task(_job.solve.bind(data.duplicate(true)))
		return
	_roads = roads
	if not _preview.is_empty():
		_back()
	_sync()
	if active:
		_status()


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
	_view.sync(data, access, true, _roads, {}, not active)


func _exit_tree() -> void:
	_finish_access(true)


func is_empty() -> bool:
	return data.buildings.is_empty() and data.blocks.is_empty()


func has_draft() -> bool:
	return not _preview.is_empty() or not _boundary.is_empty()


func activate(enabled: bool) -> void:
	active = enabled
	_reset("draw" if is_empty() else "select")
	if active:
		refresh_roads()
		_status()
	else:
		_view.hide_guides()


func restore(snapshot: Dictionary, loading := false) -> void:
	if _task >= 0:
		_finish_access(true)
		_published = true
	_preview.clear()
	_preview_roads.clear()
	_preview_matches.clear()
	data = Plan.from_save(snapshot)
	_virtual_roads = false
	if loading:
		_roads = Roads.capture(null)
		_published = true
	_reset("draw" if is_empty() else "select")
	_sync()
	if active:
		_status()


func _refresh_bounds() -> void:
	_footprint_bounds.clear()
	for row: Dictionary in data.buildings.values():
		_footprint_bounds[row.id] = Roads._bounds(row.footprint)


func _publish_walks(paths: Dictionary) -> void:
	_reachable = paths
	walks_published.emit(paths)


func _sync() -> void:
	_refresh_bounds()
	access = Access.solve(data, _roads)
	_publish_walks(Access.walking_paths(data, _roads, access))
	_view.sync(data, access, true, _roads)


# Include only committed footprints. Appearance and floor edits keep these bounds.
func near_path(path: PackedVector3Array, margin: float) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if path.is_empty() or _footprint_bounds.is_empty():
		return rows
	var box := Rect2(PointUtil.point_to_xz(path[0]), Vector2.ZERO)
	for point in path:
		box = box.expand(PointUtil.point_to_xz(point))
	box = box.grow(margin)
	for id: int in _footprint_bounds:
		if box.intersects(_footprint_bounds[id]):
			rows.append(data.buildings[id])
	return rows


func _reset(next_mode: String) -> void:
	if not _preview.is_empty():
		_preview.clear()
		_preview_roads.clear()
		_preview_matches.clear()
		_view.sync(data, access, true, _roads)
	if next_mode == "draw":
		_panel.set_options({"profile": "auto"})
	_mode_and_cursor(next_mode)
	_boundary.clear()
	_selected = -1
	_block = -1
	_wall = 0
	_angle = 0.0


func _mode_and_cursor(next_mode: String) -> void:
	mode = next_mode
	_cursor = Vector2.INF
	_view.draft(PackedVector2Array(), _cursor, false)


func hover(point: Vector2) -> void:
	if _cursor == point or mode not in ["draw", "template"]:
		return
	_cursor = point
	_draft()


func _draft() -> void:
	if mode == "template" and _cursor.is_finite():
		_view.draft(Plan.template_outline(_cursor, _template_angle(_cursor)), _cursor, true)
	else:
		_view.draft(_boundary, _cursor, false)


func _template_angle(point: Vector2) -> float:
	return Roads.template_angle(point, _roads, Plan.DEFAULT_SETTINGS.path_width) + _angle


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
				for block: Dictionary in data.blocks.values():
					if Geometry2D.is_point_in_polygon(point, block.boundary):
						_block = block.id
			if _block >= 0:
				_panel.seed_value = data.blocks[_block].settings.seed
				_panel.set_options(data.blocks[_block].settings)
			_status()


func _ready_to_plan() -> bool:
	if not _builder.geometry_settled() and not _virtual_roads:
		_status("道路正在更新，请稍后再预览")
		return false
	refresh_roads()
	return true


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
			if result.has("error"):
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


func _confirm() -> void:
	if not _ready_to_plan() or _preview.is_empty():
		return
	var next: Dictionary = _preview.state
	var block_id: int = _preview.block_id
	var lines: Array = _preview.get("sidewalks", [])
	var old_edges: Array = _preview.get("old_edges", [])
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
	var matches: Dictionary = _preview_matches.duplicate(true)
	_preview.clear()
	_preview_roads.clear()
	_preview_matches.clear()
	_boundary.clear()
	_mode_and_cursor("select")
	_commit(next, true, road_before, road_after, matches)


func _remove() -> void:
	if _selected < 0 and _block < 0:
		return
	var removed_edges: Array = []
	var road_before: RoadState = null
	var road_after: RoadState = null
	if _selected < 0 and _block >= 0 and data.blocks.has(_block):
		removed_edges = data.blocks[_block].get("sidewalk_edges", [])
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


func _back() -> void:
	if not _preview.is_empty():
		_preview.clear()
		_preview_roads.clear()
		_preview_matches.clear()
		_view.sync(data, access, true, _roads)
		_mode_and_cursor(_return_mode)
	elif not _boundary.is_empty():
		_boundary.resize(_boundary.size() - 1)
	else:
		_reset("select")
	_draft()


func _stage(result: Dictionary) -> void:
	if result.has("error"):
		_status(result.error)
		return
	_return_mode = mode
	_mode_and_cursor("preview")
	_preview = result
	var lines: Array = result.get("sidewalks", [])
	var old_edges: Array = result.get("old_edges", [])
	var base := Roads.without_edges(_roads, old_edges)
	var preview_roads := base
	var block_id: int = result.block_id
	var width: float = Plan.DEFAULT_SETTINGS.path_width
	if block_id >= 0 and result.state.blocks.has(block_id):
		width = result.state.blocks[block_id].settings.path_width
	var preview_edges := Roads.preview_edges(lines)
	if block_id >= 0 and not lines.is_empty():
		preview_roads = Roads.with_networks(base, lines, width, preview_edges)
	_preview_roads = preview_roads
	var preview_state: Dictionary = result.state.duplicate(true)
	if block_id >= 0 and preview_state.blocks.has(block_id):
		preview_state.blocks[block_id].sidewalk_edges = preview_edges
	var matches := Access.solve(preview_state, preview_roads)
	_preview_matches = matches
	var preview := {"lines": lines, "width": width}
	_view.sync(result.state, matches, true, _roads, preview)
	_view.guides(result.state, matches, -1, result.block_id, 0, data.next_id)
	var offline: int = result.state.buildings.size() - matches.connected.size()
	var message := "新增 %d 栋 · 全场未接入 %d 栋\n橙色标记表示未接入。Enter 确认，右键返回。" % [result.count, offline]
	if result.outside > 0:
		message += "\n有 %d 栋已编辑建筑落在新边界外，将原位保留。" % result.outside
	var summary := ""
	if result.block_id >= 0:
		summary = Plan.Community.describe(result.state.blocks[result.block_id], result.state.buildings)
	_panel.show_state(mode, message, {}, result.block_id, 0, summary)


func _edit(action: String) -> void:
	var next := data.duplicate(true)
	var row: Dictionary = next.buildings[_selected]
	match action:
		"floors_up", "floors_down":
			row.floors = clampi(row.floors + (1 if action == "floors_up" else -1), 1, 30)
		"roof":
			if row.has("profile"):
				row.roof = {"flat": "parapet", "parapet": "hip", "hip": "flat"}.get(row.roof, "flat")
			else:
				row.roof = "parapet" if row.roof == "flat" else "flat"
		"facade":
			row.facade = "cool" if row.facade == "warm" else "warm"
		"wall":
			var key := "%d:0" % _wall
			row.overrides[key] = "window" if row.overrides.get(key) == "solid" else "solid"
	row.preserved = true
	_commit(next, false)


func _commit(next: Dictionary, spatial := true, road_before: Variant = null, road_after: Variant = null, matches: Variant = null) -> void:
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


func _status(message := "") -> void:
	if not active or mode == "preview":
		return
	var row: Dictionary = data.buildings.get(_selected, {})
	if message.is_empty():
		match mode:
			"draw":
				message = "左键逐点绘制 · 已放置 %d 点\n点回起点或按 Enter 预览，右键退一步。" % _boundary.size()
			"template":
				message = "单击预览 12 × 9 m 住宅。入口朝向附近人行道，按 R 旋转 90°。"
			"select":
				if not row.is_empty():
					if _reachable.has(_selected):
						message = "可步行至街道"
					elif access.connected.has(_selected):
						message = "门前有步道，未连通街道"
					else:
						message = "未接入人行道"
					message += " · 重生成时保留" if row.preserved else " · 编辑后将保留"
					message += "\n橙色边是当前墙，可设入口或调整首层窗户。"
					var invalid := View.Components.invalid_overrides(row)
					if not invalid.is_empty():
						message += "\n已保留失效墙段设置 " + ", ".join(invalid)
				elif _block >= 0:
					message = "重生成保留模板和已编辑建筑。删除区块将移除区块内的自动建筑和步道。"
				else:
					message = "点击建筑或区块内空白处编辑，点击空地选择区块。"
	var summary := ""
	if mode == "select" and _block >= 0 and row.is_empty():
		summary = Plan.Community.describe(data.blocks[_block], data.buildings)
		var homes := 0
		var linked := 0
		for home: Dictionary in data.buildings.values():
			if home.block_id == _block:
				homes += 1
				if _reachable.has(home.id):
					linked += 1
		summary += "\n本区块步行通街 %d / %d 栋" % [linked, homes]
	_panel.show_state(mode, message, row, _block, _wall, summary)
	_view.guides(data, access, _selected, _block, _wall, -1)
