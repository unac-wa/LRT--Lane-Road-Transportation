class_name HudSignalPage
extends HudBlock

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=hud_signal_page|extends=HudBlock|deps=hud_style.gd,signal_bus.gd,signal_plan.gd,signal_phase_row.gd,signal_monitor_row.gd,signal_lane_row.gd,signal_lane_group.gd|callers=hud.gd|risk=3
#@ai:tags=hud,signal,phase,timing,monitor,lane,clipboard,wait.area,row.scene
# @AI:INVARIANT the network only receives detached plans through signal_plan_saved

signal draft_changed

const SIGNAL_MONITOR_ROW_SCENE := preload("res://scenes/hud/rows/signal_monitor_row.tscn")
const SIGNAL_LANE_ROW_SCENE := preload("res://scenes/hud/rows/signal_lane_row.tscn")
const SIGNAL_LANE_GROUP_SCENE := preload("res://scenes/hud/rows/signal_lane_group.tscn")
const SIGNAL_STATE_LABELS: PackedStringArray = ["绿灯", "黄灯", "红灯", "可进区"]
const SIGNAL_STATE_COLORS: Array[Color] = [
	Color(0.30, 0.85, 0.40),
	Color(1.0, 0.80, 0.16),
	Color(1.0, 0.39, 0.34),
	Color(0.40, 0.78, 1.0),
]
@onready var _hint: Label = %Hint
@onready var _editor: VBoxContainer = %Editor
@onready var _map_edit: Button = %MapEdit
@onready var _details_toggle: Button = %DetailsToggle
@onready var _cycle_label: Label = %CycleLabel
@onready var _live_phase: Label = %LivePhase
@onready var _conflict: Label = %Conflict
@onready var _phase_select: OptionButton = %PhaseSelect
@onready var _add_phase: Button = %AddPhase
@onready var _remove_phase: Button = %RemovePhase
@onready var _phase_row: SignalPhaseRow = %PhaseRow
@onready var _error_label: Label = %ErrorLabel
@onready var _status_label: Label = %StatusLabel
@onready var _lane_list: VBoxContainer = %LaneList
@onready var _lane_empty: Label = %LaneEmptyLabel

@onready var _monitor_box: VBoxContainer = %MonitorBox
@onready var _monitor_toggle: Button = %MonitorToggle
@onready var _monitor_list: VBoxContainer = %MonitorList
@onready var _monitor_placeholder: Label = %MonitorPlaceholder

var _node := -1
var _plan: SignalPlan
var _draft: SignalPlan
var _phase_index := 0
var _dirty_phases: Dictionary[int, bool] = {}
var _phase_structure_dirty := false
var _time_rejected := false

# @AI:VAR lane descriptors omit volatile lamp state to keep rows stable across polls
var _lanes: Array[Dictionary] = []
var _lane_rows: Dictionary[String, SignalLaneRow] = {}
var _lane_lamps: Dictionary[String, Label] = {}
var _monitor_rows: Dictionary[int, SignalMonitorRow] = {}

# @AI:VAR clipboard x = red, y = yellow, z = green. Negative x means empty.
var _clipboard := Vector3(-1.0, 0.0, 0.0)


# @AI:FN <=hud.gd:_attach_blocks
func build() -> void:
	HudChromeStyle.style_primary(_map_edit)
	HudChromeStyle.set_button_icon(_map_edit, "map", 18, HudChromeStyle.COLOR_ON_ACCENT)
	HudChromeStyle.style_option(_phase_select)
	HudChromeStyle.style_soft_tile(_add_phase, HudChromeStyle.RADIUS_SMALL, 8, 6)
	HudChromeStyle.style_soft_tile(_remove_phase, HudChromeStyle.RADIUS_SMALL, 8, 6)
	HudChromeStyle.set_button_icon(_add_phase, "plus", 16, Color.WHITE)
	HudChromeStyle.set_button_icon(_remove_phase, "trash", 16, HudChromeStyle.COLOR_DANGER)
	_bind_fold(_details_toggle, _editor)
	_bind_fold(_monitor_toggle, _monitor_box)
	_map_edit.pressed.connect(_on_map_edit_requested)
	HudJunctionBus.junction_arms_changed.connect(_on_junction_arms_changed)
	HudJunctionBus.junction_arms_cleared.connect(set_map_available.bind(false))
	_phase_select.item_selected.connect(select_phase)
	_add_phase.pressed.connect(add_phase)
	_remove_phase.pressed.connect(remove_phase)
	_phase_row.copy.pressed.connect(copy_timing)
	_phase_row.paste.pressed.connect(paste_timing)
	_phase_row.paste.disabled = true
	_phase_row.save.pressed.connect(_on_save_pressed.bind(false))
	for field in [_phase_row.red, _phase_row.yellow, _phase_row.green]:
		field.bind_hit_area(field.get_parent())
		HudChromeStyle.style_line_edit(field, HudChromeStyle.RADIUS_SMALL, 8, 5)
		field.validator = _valid_signal_time
		field.value_changed.connect(_on_time_changed)
	_phase_row.red.input_rejected.connect(_on_time_rejected.bind("全红"))
	_phase_row.yellow.input_rejected.connect(_on_time_rejected.bind("黄灯"))
	_phase_row.green.input_rejected.connect(_on_time_rejected.bind("绿灯"))
	draft_changed.connect(_refresh_feedback)
	_refresh_feedback()
	HudSignalBus.signal_editor_changed.connect(_on_editor_changed)
	HudSignalBus.signal_monitor_changed.connect(_on_monitor_changed)


# @AI:FN <=detail and monitor buttons
func _bind_fold(button: Button, body: VBoxContainer) -> void:
	HudChromeStyle.style_soft_tile(button)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	button.toggled.connect(_set_fold.bind(button, body))
	_set_fold(button.button_pressed, button, body)


func _set_fold(expanded: bool, button: Button, body: VBoxContainer) -> void:
	HudChromeStyle.set_button_icon(button, "down" if expanded else "right", 16, Color.WHITE)
	body.visible = expanded


# @AI:FN <=HudJunctionBus.junction_arms_changed
func _on_junction_arms_changed(arms: Array) -> void:
	set_map_available(arms.size() >= 3)


# @AI:FN <=hud.gd ; junction editing remains available with the signal disabled
func set_map_available(available: bool) -> void:
	_map_edit.disabled = not available
	_refresh_availability_hint()


# @AI:FN <=signal plan and junction availability updates
func _refresh_availability_hint() -> void:
	_hint.visible = _draft == null
	_hint.text = "请在路口图中开启信号灯" if not _map_edit.disabled else "请选择三岔及以上路口"


# @AI:FN <=map edit button ; complete pending inspector text before entering the map
func _on_map_edit_requested() -> void:
	_phase_row.finish_input()
	HudSignalBus.map_edit_requested.emit()


# @AI:FN =>map editor ; the page owns the returned plan and all plan mutations
func get_draft() -> SignalPlan:
	return _draft


func running_plan() -> SignalPlan:
	return _plan


# @AI:FN =>map editor
func current_phase() -> int:
	return -1 if _draft == null or _draft.phases.is_empty() else _phase_index


# @AI:FN =>map editor
func is_dirty() -> bool:
	return _draft != null and (_phase_structure_dirty or not _dirty_phases.is_empty())


# @AI:FN =>map editor ; priority mirrors the inspection panel
func _refresh_feedback() -> void:
	_error_label.visible = not _error_label.text.is_empty()
	_conflict.visible = not _error_label.visible and not _conflict.text.is_empty()
	_status_label.visible = not _error_label.visible and not _conflict.visible and not _status_label.text.is_empty()


func feedback() -> String:
	if _draft == null:
		return ""
	if not _error_label.text.is_empty():
		return _error_label.text
	if not _conflict.text.is_empty():
		return _conflict.text
	return _status_label.text


func discard_draft() -> void:
	if _plan == null:
		return
	_draft = _plan.duplicate_plan()
	_phase_index = mini(_phase_index, maxi(_draft.phases.size() - 1, 0))
	_phase_structure_dirty = false
	_dirty_phases.clear()
	_error_label.text = ""
	_status_label.text = "已放弃未保存修改"
	_refresh_phase_select()
	_fill_phase()
	draft_changed.emit()


# @AI:FN <=HudSignalBus.signal_editor_changed
# @AI:WHY incoming updates of the same plan preserve unsaved phase drafts
func _on_editor_changed(node_id: int, plan: SignalPlan, lanes: Array[Dictionary]) -> void:
	var has_plan := node_id >= 0 and plan != null
	var changed_node := node_id != _node
	var reset := changed_node or (plan == null) != (_plan == null)
	var wait_modes_changed := false
	if not reset and has_plan:
		var incoming := plan.to_dict()
		if _plan.to_dict() != incoming:
			var previous := _plan.duplicate_plan()
			_clear_unavailable_wait_modes(previous, lanes)
			# @AI:WHY wait availability can update the committed plan without replacing local edits
			wait_modes_changed = previous.to_dict() == incoming
			reset = not wait_modes_changed
			if wait_modes_changed:
				_plan = plan
	_node = node_id
	if reset:
		_live_phase.text = ""
		_plan = plan
		_draft = plan.duplicate_plan() if has_plan else null
		_phase_index = 0 if changed_node or not has_plan else mini(_phase_index, maxi(_draft.phases.size() - 1, 0))
		_phase_structure_dirty = false
		_dirty_phases.clear()
		_error_label.text = ""
		_status_label.text = ""
	_details_toggle.visible = has_plan
	_editor.visible = has_plan and _details_toggle.button_pressed
	_live_phase.visible = has_plan
	_refresh_availability_hint()
	var descriptors: Array[Dictionary] = []
	for lane in lanes:
		var descriptor := lane.duplicate()
		descriptor.erase("state")
		descriptors.append(descriptor)
	var rebuild_lanes := descriptors != _lanes
	if rebuild_lanes:
		_lanes = descriptors
		_rebuild_lane_rows()
	if reset and has_plan:
		_refresh_phase_select()
		_fill_phase()
	elif has_plan and (rebuild_lanes or wait_modes_changed):
		_clear_unavailable_wait_modes(_draft, _lanes)
		if not _phase_structure_dirty:
			for i in _draft.phases.size():
				_sync_dirty_phase(i)
		_fill_lane_modes()
		_refresh_draft_actions()
	for lane in lanes:
		_set_lane_lamp(str(lane.get("key", "")), int(lane.get("state", -1)))
	if reset or rebuild_lanes or wait_modes_changed:
		draft_changed.emit()


# @AI:FN <=_on_editor_changed ; reconcile saved and pending lane commands independently
func _clear_unavailable_wait_modes(plan: SignalPlan, lanes: Array[Dictionary]) -> void:
	for lane in lanes:
		if bool(lane.get("wait_valid", true)):
			continue
		for i in plan.phases.size():
			if plan.lane_mode(i, lane.key, lane.arm) == SignalPlan.Mode.ENTER_WAIT:
				plan.set_lane_mode(i, lane.key, SignalPlan.Mode.STOP)


# @AI:FN <=_on_editor_changed ; build roads once per lane layout
func _rebuild_lane_rows() -> void:
	for child in _lane_list.get_children():
		if child != _lane_empty:
			_lane_list.remove_child(child)
			child.queue_free()
	_lane_rows.clear()
	_lane_lamps.clear()
	_lane_empty.visible = _lanes.is_empty()
	var groups: Dictionary[int, SignalLaneGroup] = {}
	for lane in _lanes:
		var edge_id := int(lane["edge"])
		var group: SignalLaneGroup = groups.get(edge_id)
		if group == null:
			group = SIGNAL_LANE_GROUP_SCENE.instantiate() as SignalLaneGroup
			_lane_list.add_child(group)
			group.heading.text = str(lane.get("edge_label", "道路 #%d" % edge_id))
			groups[edge_id] = group
		_add_lane_row(group, lane)


# @AI:FN <=_rebuild_lane_rows ; row = signal_lane_row.tscn, lane text and wait details come from the lane descriptor
func _add_lane_row(group: SignalLaneGroup, lane: Dictionary) -> void:
	var key := str(lane["key"])
	var row := SIGNAL_LANE_ROW_SCENE.instantiate() as SignalLaneRow
	group.add_child(row)

	var lane_label := str(lane["label"])
	var kind := "机动车道"
	match str(lane["kind"]):
		"bike":
			kind = "非机动车道"
		"walk":
			kind = "人行道"
	if not lane_label.contains(kind) and not lane_label.contains("公交专用道") and not lane_label.contains("行人过街"):
		lane_label += " · " + kind
	row.title.text = lane_label

	var wait: Vector2 = lane.get("wait", Vector2.ZERO)
	var wait_valid := bool(lane.get("wait_valid", true))
	if wait.x > JunctionDesign.WaitKind.NONE:
		var wait_label := "直行待行区" if int(wait.x) == JunctionDesign.WaitKind.STRAIGHT else "左转待行区"
		if not wait_valid:
			wait_label += "（无有效路径）"
		row.details.text = wait_label
		row.details.visible = true
	_lane_lamps[key] = row.lamp

	var walk: bool = lane.kind == "walk"
	row.configure(walk, not walk and wait.x > JunctionDesign.WaitKind.NONE and wait_valid)
	row.mode_selected.connect(_on_lane_mode_selected.bind(key))
	_lane_rows[key] = row


# @AI:FN <=_on_editor_changed ; phase selector rows are indexed directly by plan phases
func _refresh_phase_select() -> void:
	_phase_select.clear()
	for i in _draft.phases.size():
		_phase_select.add_item("相位 %d" % (i + 1))
	_phase_select.select(_phase_index)
	_refresh_draft_actions()


# @AI:FN <=phase selector,map editor ; finish former phase before reusing fields
func select_phase(index: int) -> void:
	if _draft == null or index < 0 or index >= _draft.phases.size():
		return
	_phase_row.finish_input()
	_phase_select.select(index)
	if index == _phase_index:
		return
	_phase_index = index
	_error_label.text = ""
	_status_label.text = ""
	_fill_phase()
	draft_changed.emit()


# @AI:FN <=_on_editor_changed
func _fill_phase() -> void:
	if _draft.phases.is_empty():
		return
	var phase := _draft.phases[_phase_index]
	_phase_row.red.set_value(float(phase.get("all_red", SignalPlan.DEFAULT_ALL_RED)))
	_phase_row.yellow.set_value(float(phase.get("yellow", SignalPlan.DEFAULT_YELLOW)))
	_phase_row.green.set_value(float(phase.get("green", SignalPlan.DEFAULT_GREEN)))
	_fill_lane_modes()
	_refresh_draft_actions()


# @AI:FN <=_fill_phase ; a stale wait command is displayed as red
func _fill_lane_modes() -> void:
	for lane in _lanes:
		var key := str(lane["key"])
		_lane_rows[key].show_mode(_draft.lane_mode(_phase_index, key, int(lane["arm"])))


# @AI:FN <=lane command buttons
func _on_lane_mode_selected(mode_id: int, key: String) -> void:
	set_lane_mode(key, mode_id)


# @AI:FN <=lane command buttons,map editor ; share the same commands as the inspector
func set_lane_mode(key: String, mode: int) -> void:
	if current_phase() < 0 or not _lane_rows.has(key):
		return
	var row := _lane_rows[key]
	if not row.accepts(mode):
		_error_label.text = "此车道无法使用该指令"
		draft_changed.emit()
		return
	_draft.set_lane_mode(_phase_index, key, mode)
	row.show_mode(mode)
	_mark_phase_changed()


func set_group_mode(edge: int, kind: String, mode: int) -> void:
	if current_phase() < 0 or kind not in ["motor", "bike"] or mode not in [SignalPlan.Mode.STOP, SignalPlan.Mode.GO]:
		return
	var count := 0
	for lane in _lanes:
		if lane.edge == edge and lane.kind == kind:
			_draft.set_lane_mode(_phase_index, lane.key, mode)
			_lane_rows[lane.key].show_mode(mode)
			count += 1
	if count > 0:
		_mark_phase_changed("道路 #%d 的 %d 条%s已设为%s" % [
			edge, count, "机动车道" if kind == "motor" else "非机动车道",
			"放行" if mode == SignalPlan.Mode.GO else "停车"])


# @AI:FN <=new phase button,map editor
func add_phase(duplicate_current := false) -> void:
	if _draft == null:
		return
	_phase_row.finish_input()
	if duplicate_current and current_phase() >= 0:
		_draft.phases.append(_draft.phases[_phase_index].duplicate(true))
		_status_label.text = "已复制相位 %d 的配时和指令" % (_phase_index + 1)
	else:
		_draft.add_phase()
		for lane in _lanes:
			_draft.set_lane_mode(_draft.phases.size() - 1, lane.key, SignalPlan.Mode.STOP)
		_status_label.text = "已新增相位"
	_phase_index = _draft.phases.size() - 1
	_phase_structure_dirty = true
	_dirty_phases[_phase_index] = true
	_error_label.text = ""
	_refresh_phase_select()
	_fill_phase()
	draft_changed.emit()


# This shortcut only adds a protected release. Reusing another traffic stream's
# green interval needs an explicit lane command by the player.
func pair_wait_with_new_phase(key: String) -> void:
	_phase_row.finish_input()
	if current_phase() < 0 or not _lane_rows.has(key) or not _lane_rows[key].accepts(SignalPlan.Mode.ENTER_WAIT):
		return
	if _draft.phases[_phase_index].green <= 0.0:
		_error_label.text = "请先为进区相位设置绿灯时长"
		draft_changed.emit()
		return
	var release := _phase_index + 1
	_draft.set_lane_mode(_phase_index, key, SignalPlan.Mode.ENTER_WAIT)
	_draft.add_phase(release)
	for lane in _lanes:
		_draft.set_lane_mode(release, lane.key, SignalPlan.Mode.GO if lane.key == key else SignalPlan.Mode.STOP)
	var shifted: Dictionary[int, bool] = {}
	for index in _dirty_phases:
		shifted[index + 1 if index >= release else index] = true
	_dirty_phases = shifted
	_dirty_phases[_phase_index] = true
	_dirty_phases[release] = true
	_phase_structure_dirty = true
	_error_label.text = ""
	_status_label.text = "已在草稿中新增相位 %d，仅放行所选车道" % (release + 1)
	_refresh_phase_select()
	_fill_phase()
	draft_changed.emit()


# @AI:FN <=delete phase button,map editor ; require at least one phase
func remove_phase() -> void:
	if _draft == null:
		return
	if _draft.phases.size() <= 1:
		_error_label.text = "请至少保留一个相位"
		draft_changed.emit()
		return
	_phase_row.finish_input()
	_draft.phases.remove_at(_phase_index)
	var remaining: Dictionary[int, bool] = {}
	for index in _dirty_phases:
		if index != _phase_index:
			remaining[index if index < _phase_index else index - 1] = true
	_dirty_phases = remaining
	_phase_index = mini(_phase_index, _draft.phases.size() - 1)
	_phase_structure_dirty = true
	_error_label.text = ""
	_status_label.text = "已删除相位"
	_refresh_phase_select()
	_fill_phase()
	draft_changed.emit()


# @AI:FN <=copy timings button
func copy_timing() -> void:
	if current_phase() < 0:
		return
	_phase_row.finish_input()
	_clipboard = Vector3(_phase_row.red.get_value(), _phase_row.yellow.get_value(), _phase_row.green.get_value())
	_phase_row.paste.disabled = false
	_error_label.text = ""
	_status_label.text = "已复制相位 %d 时长" % (_phase_index + 1)
	draft_changed.emit()


func can_paste_timing() -> bool:
	return _clipboard.x >= 0.0


# @AI:FN <=paste timings button
func paste_timing() -> void:
	if not can_paste_timing():
		_error_label.text = "请先复制一个相位的时长"
		draft_changed.emit()
		return
	_phase_row.finish_input()
	set_timing(_clipboard.z, _clipboard.y, _clipboard.x)


# @AI:FN <=DragNumber.value_changed
func _on_time_changed(_value: float) -> void:
	set_timing(_phase_row.green.get_value(), _phase_row.yellow.get_value(), _phase_row.red.get_value())


# @AI:FN <=number fields,map editor ; apply the same timing precision on both surfaces
func set_timing(green: float, yellow: float, red: float) -> void:
	if current_phase() < 0:
		return
	if not (_valid_signal_time(green) and _valid_signal_time(yellow) and _valid_signal_time(red)):
		_error_label.text = "绿灯、黄灯和全红时长须在 0–600 秒之间"
		draft_changed.emit()
		return
	_phase_row.green.set_value(green)
	_phase_row.yellow.set_value(yellow)
	_phase_row.red.set_value(red)
	var phase := _draft.phases[_phase_index]
	phase["all_red"] = _phase_row.red.get_value()
	phase["yellow"] = _phase_row.yellow.get_value()
	phase["green"] = _phase_row.green.get_value()
	_mark_phase_changed()


# @AI:FN <=_on_time_changed,_on_lane_mode_selected
func _mark_phase_changed(status := "") -> void:
	_sync_dirty_phase(_phase_index)
	_error_label.text = ""
	_status_label.text = status
	_refresh_draft_actions()
	draft_changed.emit()


# @AI:FN <=draft edits, lane layout updates
func _sync_dirty_phase(index: int) -> void:
	if not _phase_structure_dirty and _draft.phases[index] == _plan.phases[index]:
		_dirty_phases.erase(index)
	else:
		_dirty_phases[index] = true


# @AI:FN <=draft edits and save ; labels reflect the draft even when the running plan differs
func _refresh_draft_actions() -> void:
	_conflict.text = _crosswalk_warning()
	_cycle_label.text = "周期 %.1f 秒 · %d 个相位%s" % [
		_draft.cycle_length(), _draft.phases.size(), " · 未保存" if is_dirty() else "",
	]
	for index in _draft.phases.size():
		var title := "相位 %d%s" % [index + 1, " *" if _dirty_phases.has(index) else ""]
		if _phase_select.get_item_text(index) != title:
			_phase_select.set_item_text(index, title)
	_remove_phase.disabled = _draft.phases.size() <= 1
	_phase_row.save.disabled = _phase_structure_dirty
	_phase_row.save.tooltip_text = "相位数量已变更，请保存方案" if _phase_structure_dirty else "提交本相位的配时和车道指令"


func _crosswalk_warning() -> String:
	var walking := {}
	for lane in _lanes:
		if lane.kind == "walk" and _draft.lane_mode(_phase_index, lane.key, lane.arm) == SignalPlan.Mode.GO:
			walking[lane.edge] = true
	for lane in _lanes:
		if lane.kind != "walk" and walking.has(lane.edge) and _draft.lane_mode(_phase_index, lane.key, lane.arm) != SignalPlan.Mode.STOP:
			return "道路 #%d 的行人和车辆同时放行，请检查相位" % lane.edge
	return ""


# @AI:FN <=save plan button,map editor
func save_plan() -> void:
	_on_save_pressed(true)


# @AI:FN <=save buttons ; validate the same full plan for both save scopes
func _on_save_pressed(all_phases: bool) -> void:
	if _draft == null or (not all_phases and _phase_structure_dirty):
		return
	_time_rejected = false
	_phase_row.finish_input()
	if _time_rejected:
		return
	var submitted := _draft.duplicate_plan() if all_phases else _plan.duplicate_plan()
	if not all_phases:
		submitted.phases[_phase_index] = _draft.phases[_phase_index].duplicate(true)
	var error := submitted.validation_error()
	if not error.is_empty():
		_error_label.text = error
		if not all_phases and _dirty_phases.size() > 1:
			_error_label.text += "。涉及多个相位时，可一并保存方案"
		draft_changed.emit()
		return
	if all_phases:
		_phase_structure_dirty = false
		_dirty_phases.clear()
	else:
		_dirty_phases.erase(_phase_index)
	_plan = submitted
	_error_label.text = ""
	HudSignalBus.signal_plan_saved.emit(_node, submitted.duplicate_plan())
	_status_label.text = "已保存信号方案" if all_phases else "已保存相位 %d" % (_phase_index + 1)
	if _draft != null:
		_refresh_draft_actions()
	draft_changed.emit()


# @AI:FN <=DragNumber.input_rejected
func _on_time_rejected(_value: float, label_name: String) -> void:
	_time_rejected = true
	_error_label.text = "%s时长须在 0–600 秒之间" % label_name
	draft_changed.emit()


# @AI:FN <=DragNumber.validator
func _valid_signal_time(value: float) -> bool:
	return value >= SignalPlan.MIN_TIMING and value <= SignalPlan.MAX_TIMING


# @AI:FN <=HudSignalBus.signal_monitor_changed
func _on_monitor_changed(rows: Array) -> void:
	if _live_phase.is_visible_in_tree():
		var states: Dictionary = {}
		for entry: Dictionary in rows:
			if int(entry.get("node", -1)) == _node:
				if bool(entry.get("online", false)):
					states = entry.get("states", {})
					var window := int(entry.get("state", SignalPlan.State.RED))
					var name_text := "全红" if window == SignalPlan.State.RED else SIGNAL_STATE_LABELS[window]
					_live_phase.text = "运行相位 %d · %s %.1f 秒" % [int(entry.get("index", 0)) + 1, name_text, float(entry.get("remaining", 0.0))]
					_live_phase.add_theme_color_override(&"font_color", SIGNAL_STATE_COLORS[window])
				else:
					_live_phase.text = "信号机已停止"
				break
		if _editor.is_visible_in_tree():
			for key in _lane_lamps:
				_set_lane_lamp(key, int(states.get(key, -1)))
	if not _monitor_box.is_visible_in_tree():
		return
	var seen: Dictionary[int, bool] = {}
	for entry: Dictionary in rows:
		var node := int(entry.get("node", -1))
		if node < 0 or seen.has(node):
			continue
		seen[node] = true
		var row: SignalMonitorRow = _monitor_rows.get(node)
		if row == null:
			row = SIGNAL_MONITOR_ROW_SCENE.instantiate() as SignalMonitorRow
			_monitor_list.add_child(row)
			_monitor_rows[node] = row
		_fill_monitor_row(row, entry)
	for node in _monitor_rows.keys():
		if not seen.has(node):
			var row: SignalMonitorRow = _monitor_rows[node]
			_monitor_list.remove_child(row)
			row.queue_free()
			_monitor_rows.erase(node)
	_monitor_placeholder.visible = _monitor_rows.is_empty()


# @AI:FN <=_on_monitor_changed ; update only lamp text and color during each poll
func _set_lane_lamp(key: String, state: int) -> void:
	var lamp: Label = _lane_lamps.get(key)
	if lamp == null:
		return
	var available := state >= 0 and state < SIGNAL_STATE_LABELS.size()
	var label := SIGNAL_STATE_LABELS[state] if available else "—"
	if lamp.text != label:
		lamp.text = label
		lamp.add_theme_color_override(&"font_color", SIGNAL_STATE_COLORS[state] if available else HudStyle.COLOR_MUTED)


# @AI:FN <=_on_monitor_changed ; cached colors avoid shaping unchanged status labels
func _fill_monitor_row(row: SignalMonitorRow, entry: Dictionary) -> void:
	var node := int(entry.get("node", -1))
	var online := bool(entry.get("online", false))
	var phase_count := int(entry.get("phase_count", 0))
	var title_text := "路口 #%d · %s" % [node, "在线" if online else "离线"]
	var status_text := "未配置信号机 / 已停止"
	var status_color := HudStyle.COLOR_MUTED
	if online and phase_count > 0:
		var state := clampi(int(entry.get("state", SignalPlan.State.RED)), 0, SIGNAL_STATE_LABELS.size() - 1)
		var index := clampi(int(entry.get("index", 0)), 0, phase_count - 1)
		var remaining := float(entry.get("remaining", 0.0))
		status_text = "相位 %d/%d · %s · 剩余 %.1f 秒" % [index + 1, phase_count, SIGNAL_STATE_LABELS[state], remaining]
		status_color = SIGNAL_STATE_COLORS[state]
	if row.title.text != title_text:
		row.title.text = title_text
	if row.status.text != status_text:
		row.status.text = status_text
	if row.status_color != status_color:
		row.status_color = status_color
		row.status.add_theme_color_override(&"font_color", status_color)
