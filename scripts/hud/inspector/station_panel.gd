extends VBoxContainer

signal whole_mode_changed(whole: bool)

const LaneDiagram := preload("res://scripts/hud/inspector/lane_diagram.gd")
const StationRange := preload("res://scripts/hud/inspector/station_range.gd")

enum Mode { WHOLE, LOCAL, STOP }

var _mode := Mode.WHOLE
var _edge_id := -1
var _edge: RoadEdge
var _length := 0.0
var _usable := Vector2.ZERO
var _enabled := true
var _lane_index := -1
var _draft: Dictionary = {}
var _pending_save := false
var _saved_entry: Dictionary = {}
var _start := 0.0
var _end := 0.0
var _syncing := false
var _auto_tapers := true
var _section_total := 0.0
var _section_offset := 0.0
var _section_lane_width := 0.0

var _tabs: Array[Button] = []
var _body: VBoxContainer
var _timeline: StationRange
var _list: OptionButton
var _section: LaneDiagram
var _cross_width: Label
var _status: Label
var _lane_action: OptionButton
var _lane_picker: OptionButton
var _side: OptionButton
var _direction: OptionButton
var _bay: CheckButton
var _platform: CheckButton
var _bike_options: VBoxContainer
var _numbers: Dictionary = {}
var _rows: Dictionary = {}
var _save_button: Button
var _delete_button: Button
var _trial_button: Button


func _ready() -> void:
	var modes := HBoxContainer.new()
	add_child(modes)
	var group := ButtonGroup.new()
	for label in ["整段车道", "局部车道", "公交停靠站"]:
		var tab := _button(modes, label, _set_mode.bind(_tabs.size()))
		tab.toggle_mode = true
		tab.button_group = group
		_tabs.append(tab)
	_tabs[0].set_pressed_no_signal(true)
	_body = VBoxContainer.new()
	add_child(_body)
	_lane_picker = OptionButton.new()
	_lane_picker.item_selected.connect(_pick_lane)
	HudChromeStyle.style_option(_lane_picker)
	_row(&"lane", "参考车道").add_child(_lane_picker)
	var list_row := HBoxContainer.new()
	_body.add_child(list_row)
	_list = OptionButton.new()
	_list.size_flags_horizontal = SIZE_EXPAND_FILL
	_list.clip_text = true
	_list.item_selected.connect(_select_entry)
	list_row.add_child(_list)
	_button(list_row, "在道路上选区", _pick_on_road)
	_timeline = StationRange.new()
	_timeline.range_changed.connect(_set_range)
	_timeline.core_changed.connect(_set_tapers)
	_body.add_child(_timeline)
	_add_number(&"start", "起点里程（米）", 0.0, 1000.0)
	_add_number(&"end", "终点里程（米）", 0.0, 1000.0)
	_lane_action = _option(&"kind", "局部操作", ["调整宽度", "新增车道"])
	_side = _option(&"side", "侧别", ["左侧", "右侧"])
	_direction = _option(&"forward", "服务方向", ["A → B", "B → A"])
	_add_number(&"taper_in", "进段渐变（米）", 0.0, 1000.0)
	_add_number(&"taper_out", "出段渐变（米）", 0.0, 1000.0)
	_add_number(&"width", "目标宽度（米）", HudStyle.LANE_WIDTH_MIN, HudStyle.LANE_WIDTH_MAX)
	_add_number(&"depth", "港湾深度（米）", 1.0, 8.0)
	_add_number(&"dwell", "停靠时间（秒）", 0.0, 300.0)
	_bay = CheckButton.new()
	_bay.text = "港湾"
	_bay.toggled.connect(_set_bay)
	_body.add_child(_bay)
	_platform = CheckButton.new()
	_platform.text = "独立站台"
	_platform.toggled.connect(_put.bind(&"platform"))
	_body.add_child(_platform)
	_bike_options = VBoxContainer.new()
	_body.add_child(_bike_options)
	_cross_width = Label.new()
	_cross_width.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_body.add_child(_cross_width)
	_section = LaneDiagram.new()
	_section.width_only = true
	_section.custom_minimum_size.y = 108.0
	_section.width_previewed.connect(_preview_width)
	_section.width_committed.connect(_commit_width)
	_section.width_ended.connect(_refresh_section)
	_body.add_child(_section)
	var actions := HBoxContainer.new()
	_body.add_child(actions)
	_save_button = _button(actions, "保存区间", _save)
	_delete_button = _button(actions, "删除", _remove)
	_trial_button = _button(actions, "试运行", _trial)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_MUTED)
	_body.add_child(_status)
	HudSurfaceBus.station_state.connect(_set_state)
	HudSurfaceBus.station_range_picked.connect(_on_road_range)
	HudSurfaceBus.station_feedback.connect(_on_feedback)
	_refresh()


func _button(parent: Container, label: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.size_flags_horizontal = SIZE_EXPAND_FILL
	HudChromeStyle.style_toggle_tile(button, HudChromeStyle.RADIUS_SMALL, 6.0)
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func _row(key: StringName, caption: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = caption
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	label.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_MUTED)
	row.add_child(label)
	_body.add_child(row)
	_rows[key] = row
	return row


func _add_number(key: StringName, caption: String, minimum: float, maximum: float) -> void:
	var field := DragNumber.new()
	HudStyle.bind_number_field(field, minimum, maximum, 0.1, minimum, 1)
	field.custom_minimum_size.x = 80.0
	field.value_changed.connect(_number_changed.bind(key))
	_row(key, caption).add_child(field)
	_numbers[key] = field


func _option(key: StringName, caption: String, labels: Array[String]) -> OptionButton:
	var option := OptionButton.new()
	for label in labels:
		option.add_item(label)
	option.item_selected.connect(_option_changed.bind(key))
	_row(key, caption).add_child(option)
	return option


func set_enabled(enabled: bool) -> void:
	_enabled = enabled
	_refresh()


func set_lane_index(index: int) -> void:
	if index == _lane_index:
		return
	_lane_index = index
	if _mode == Mode.LOCAL and _edge != null:
		_reset_draft()
		_refresh()


func _set_mode(mode: int) -> void:
	if mode == _mode:
		return
	_mode = mode
	_reset_draft()
	_refresh()
	whole_mode_changed.emit(_mode == Mode.WHOLE)


func _set_state(edge_id: int, edge: RoadEdge, lane_index: int, length: float, trim_a: float, trim_b: float) -> void:
	var previous_id := _edge_id
	var previous_lane := _lane_index
	_edge = edge
	_edge_id = edge_id
	_lane_index = lane_index
	_length = maxf(0.0, length)
	_usable = Vector2(clampf(trim_a, 0.0, _length), clampf(_length - trim_b, 0.0, _length))
	if previous_id != _edge_id or (_mode == Mode.LOCAL and previous_lane != _lane_index) or _draft.is_empty():
		_reset_draft()
	elif _pending_save:
		_pending_save = false
		for entry in _entries():
			var matches_new := (int(_draft.id) == 0
				and is_equal_approx(float(entry.start), float(_draft.start))
				and is_equal_approx(float(entry.end), float(_draft.end))
				and int(entry.get("side", 0)) == int(_draft.get("side", 0)))
			if int(entry.id) == int(_draft.id) or matches_new:
				_draft = entry.duplicate(true)
				_saved_entry = entry.duplicate(true)
				_auto_tapers = false
				break
	elif int(_draft.id) > 0:
		var saved := false
		for entry in _entries():
			if int(entry.id) == int(_draft.id):
				# An unrelated mesh upload must not discard unsaved edits.
				if entry != _saved_entry:
					_draft = entry.duplicate(true)
					_saved_entry = entry.duplicate(true)
				saved = true
				break
		if not saved:
			_reset_draft()
	if edge == null and _mode != Mode.WHOLE:
		_tabs[0].set_pressed_no_signal(true)
		_set_mode(Mode.WHOLE)
	_refresh()


func _base_lane() -> Lane:
	if _edge == null or _lane_index < 0 or _lane_index >= _edge.lane_group.lanes.size():
		return null
	return _edge.lane_group.lanes[_lane_index]


func _entries() -> Array[Dictionary]:
	if _edge == null:
		return []
	if _mode == Mode.STOP:
		return _edge.bus_stops
	var lane := _base_lane()
	var entries: Array[Dictionary] = []
	if lane != null:
		for entry in _edge.lane_edits:
			if int(entry.lane_id) == lane.uid:
				entries.append(entry)
	return entries


func _reset_draft() -> void:
	_pending_save = false
	_saved_entry = {}
	_auto_tapers = true
	_start = _usable.x
	_end = _start
	var lane := _base_lane()
	if _mode == Mode.STOP:
		var forward := lane == null or lane.forward
		_draft = {id = 0, side = -1 if forward else 1, forward = forward,
			start = _start, end = _end, taper_in = 25.0, taper_out = 25.0,
			depth = 3.0, bay = true, platform = false, dwell = 10.0}
		_draft.platform = _side_has_bike(int(_draft.side))
	else:
		_draft = {id = 0, lane_id = lane.uid if lane != null else 0, kind = "width",
			start = _start, end = _end, width = lane.width if lane != null else Lane.DEFAULT_WIDTH,
			side = 1, taper_in = 0.0, taper_out = 0.0, bike_lane_ids = []}
	_status.text = ""


func _side_has_bike(side: int) -> bool:
	if _edge == null or _edge.lane_group.lanes.is_empty():
		return false
	return _edge.stop_bike_width({side = side}, (_start + _end) * 0.5) > 0.0


func _select_entry(index: int) -> void:
	var entries := _entries()
	if index > 0 and index <= entries.size():
		_draft = entries[index - 1].duplicate(true)
		_saved_entry = _draft.duplicate(true)
		_auto_tapers = false
		_start = float(_draft.start)
		_end = float(_draft.end)
	else:
		_reset_draft()
	_status.text = ""
	_refresh()


func _refresh() -> void:
	if _body == null:
		return
	visible = _enabled and _edge != null and _edge.kind == RoadEdge.Kind.ROAD
	_body.visible = visible and _mode != Mode.WHOLE
	if not _body.visible:
		return
	var lane := _base_lane()
	var stop := _mode == Mode.STOP
	var add: bool = not stop and _draft.kind == "add"
	var bay := stop and bool(_draft.bay)
	var valid_lane := lane != null and not Lane.is_rail(lane.kind)
	for key in _rows:
		var row: HBoxContainer = _rows[key]
		match key:
			&"kind", &"width", &"lane": row.visible = not stop
			&"side": row.visible = stop or add
			&"forward", &"dwell": row.visible = stop
			&"depth": row.visible = bay
			&"taper_in", &"taper_out": row.visible = add or bay
	_lane_action.set_item_disabled(1, not valid_lane or lane.kind not in [Lane.Kind.MOTOR, Lane.Kind.BUS])
	_lane_picker.clear()
	for i in _edge.lane_group.lanes.size():
		var item := _edge.lane_group.lanes[i]
		_lane_picker.add_item("%02d · %s · %s" % [i + 1, Lane.kind_label(item.kind), "B → A" if item.forward else "A → B"])
	_lane_picker.select(_lane_index)
	_lane_action.select(1 if add else 0)
	_side.select(0 if int(_draft.side) > 0 else 1)
	_side.tooltip_text = "相对参考车道" if add else "按 A 到 B 的沿路方向区分左右侧"
	_cross_width.visible = not stop
	_bay.visible = stop
	_bay.set_pressed_no_signal(bay)
	_platform.visible = bay
	_platform.set_pressed_no_signal(bay and bool(_draft.get("platform", false)))
	_direction.select(1 if bool(_draft.get("forward", true)) else 0)
	_syncing = true
	for key in _numbers:
		var field: DragNumber = _numbers[key]
		if key in [&"start", &"end"]:
			field.min_value = _usable.x
			field.max_value = maxf(_usable.x, _usable.y)
		if key == &"width" and lane != null:
			var width_range := Lane.width_range(lane.kind)
			field.min_value = width_range.x
			field.max_value = width_range.y
		field.set_value(float(_draft.get(key, 0.0)))
	_syncing = false
	_rebuild_list()
	_rebuild_bike_options(add)
	_refresh_range()
	_refresh_section()


func _rebuild_list() -> void:
	_list.clear()
	_list.add_item("新增停靠站" if _mode == Mode.STOP else "新增编辑区间")
	var entries := _entries()
	var selected := 0
	for i in entries.size():
		var entry := entries[i]
		var title := ""
		if _mode == Mode.STOP:
			title = "左侧" if int(entry.side) > 0 else "右侧"
			title += " · 港湾" if bool(entry.bay) else " · 路边"
		else:
			title = "新增车道" if entry.kind == "add" else "调整宽度"
		_list.add_item("%s · %.1f–%.1f m" % [title, float(entry.start), float(entry.end)])
		if int(entry.id) == int(_draft.id):
			selected = i + 1
	_list.select(selected)


func _pick_lane(index: int) -> void:
	set_lane_index(index)
	HudLaneBus.lane_selected.emit(index)


func _rebuild_bike_options(show_options: bool) -> void:
	for child in _bike_options.get_children():
		_bike_options.remove_child(child)
		child.queue_free()
	_bike_options.visible = show_options
	if not show_options:
		return
	for i in _edge.lane_group.lanes.size():
		var lane := _edge.lane_group.lanes[i]
		if lane.kind == Lane.Kind.BIKE:
			var option := CheckBox.new()
			option.text = "非机动车道 %02d 参与腾宽" % (i + 1)
			option.button_pressed = lane.uid in _draft.get("bike_lane_ids", [])
			option.toggled.connect(_allow_bike.bind(lane.uid))
			_bike_options.add_child(option)


func _allow_bike(on: bool, lane_id: int) -> void:
	var allowed: Array = _draft.get("bike_lane_ids", []).duplicate()
	if on and lane_id not in allowed:
		allowed.append(lane_id)
	elif not on:
		allowed.erase(lane_id)
	_draft.bike_lane_ids = allowed
	_refresh_section()


func _option_changed(index: int, key: StringName) -> void:
	match key:
		&"kind":
			_draft.kind = "add" if index == 1 else "width"
			_auto_tapers = true
			_set_auto_tapers()
		&"side":
			_draft.side = 1 if index == 0 else -1
			if _mode == Mode.STOP and int(_draft.id) == 0:
				_draft.platform = _side_has_bike(int(_draft.side))
		&"forward":
			_draft.forward = index == 1
	_refresh()


func _set_bay(on: bool) -> void:
	_draft.bay = on
	if not on:
		_auto_tapers = true
		_set_auto_tapers()
	_refresh()


func _put(value: Variant, key: StringName) -> void:
	if not _syncing:
		_draft[key] = value
		_refresh_range()
		_refresh_section()


func _number_changed(value: float, key: StringName) -> void:
	if _syncing:
		return
	match key:
		&"start":
			_set_range(value, maxf(value, _end))
		&"end":
			_set_range(minf(value, _start), value)
		_:
			if key in [&"taper_in", &"taper_out"]:
				_auto_tapers = false
			_put(value, key)


func _set_range(start: float, end: float) -> void:
	_start = clampf(start, _usable.x, maxf(_usable.x, _usable.y))
	_end = clampf(end, _start, maxf(_start, _usable.y))
	_draft.start = _start
	_draft.end = _end
	if _auto_tapers:
		_set_auto_tapers()
	_syncing = true
	for key in [&"start", &"end", &"taper_in", &"taper_out"]:
		_numbers[key].set_value(float(_draft[key]))
	_syncing = false
	_refresh_range()
	_refresh_section()


func _set_auto_tapers() -> void:
	var maximum := 0.0
	if _mode == Mode.STOP:
		maximum = 25.0 if bool(_draft.bay) else 5.0
	elif _draft.kind == "add":
		maximum = 12.0
	var taper := minf(maximum, (_end - _start) * 0.25)
	_draft.taper_in = taper
	_draft.taper_out = taper


func _set_tapers(core: Vector2) -> void:
	_auto_tapers = false
	var tapers := Vector2(core.x - _start, _end - core.y)
	if _mode == Mode.STOP and bool(_draft.forward):
		tapers = Vector2(tapers.y, tapers.x)
	_draft.taper_in = tapers.x
	_draft.taper_out = tapers.y
	_syncing = true
	_numbers[&"taper_in"].set_value(tapers.x)
	_numbers[&"taper_out"].set_value(tapers.y)
	_syncing = false
	_refresh_range()
	_refresh_section()


func _refresh_range() -> void:
	_start = float(_draft.start)
	_end = float(_draft.end)
	var tapers := Vector2.ZERO
	if (_mode == Mode.STOP and bool(_draft.bay)) or (_mode == Mode.LOCAL and _draft.kind == "add"):
		tapers = Vector2(float(_draft.taper_in), float(_draft.taper_out))
		if _mode == Mode.STOP and bool(_draft.forward):
			tapers = Vector2(tapers.y, tapers.x)
	_timeline.length = _length
	_timeline.limits = _usable
	_timeline.occupied = _entries()
	_timeline.selection = Vector2(_start, _end)
	_timeline.core = Vector2(minf(_end, _start + tapers.x), maxf(_start, _end - tapers.y))
	_timeline.queue_redraw()
	_save_button.disabled = _end <= _start or (_mode == Mode.LOCAL and _base_lane() == null)
	_delete_button.disabled = int(_draft.id) <= 0
	_trial_button.visible = _mode == Mode.STOP
	_trial_button.disabled = _delete_button.disabled


func _refresh_section() -> void:
	if _mode != Mode.LOCAL or _edge == null or not _body.visible:
		_section.hide()
		return
	var lane := _base_lane()
	var sample := (_start + _end) * 0.5
	var group := _edge.lanes_at(sample)
	var selected_uid := lane.uid if lane != null and _end > _start else 0
	if lane != null and _end > _start:
		var candidate := _edge.copy()
		var edit := _draft.duplicate(true)
		var error := RoadEdge.Stations.edit(candidate, edit, false, false, _usable.x, _usable.y)
		if error.is_empty():
			var applied := candidate.lane_edits.back() as Dictionary
			if applied.kind == "add":
				selected_uid = -int(applied.id)
				sample = (_start + float(applied.taper_in) + _end - float(applied.taper_out)) * 0.5
			group = candidate.lanes_at(sample)
	var selected := -1
	for i in group.lanes.size():
		if group.lanes[i].uid == selected_uid:
			selected = i
			break
	_section.present(group.lanes, selected, _edge.width, group.offset,
		Vector2(_edge.sidewalk_left, _edge.sidewalk_right))
	_section_total = group.total_width()
	_section_offset = group.offset
	_section_lane_width = group.lanes[selected].width if selected >= 0 else 0.0
	_set_width_readout(_section_total, _section_offset)


func _set_width_readout(total: float, offset: float) -> void:
	var warning := total + 2.0 * absf(offset) > _edge.width + HudStyle.TOTAL_WARN_MARGIN
	_cross_width.text = "%.2f / %.2f m" % [total, _edge.width]
	_cross_width.tooltip_text = "车道组宽度 / 路段宽度"
	_cross_width.add_theme_color_override(&"font_color",
		HudChromeStyle.COLOR_DANGER if warning else HudChromeStyle.COLOR_MUTED)


func _preview_width(value: float) -> void:
	_section.preview_width(value)
	_set_width_readout(_section_total + value - _section_lane_width, _section_offset)


func _commit_width(value: float) -> void:
	if _end > _start:
		_draft.width = value
	_refresh()


func _save() -> void:
	var has_tapers: bool = _mode == Mode.STOP or (_mode == Mode.LOCAL and _draft.kind == "add")
	var taper_length := float(_draft.taper_in) + float(_draft.taper_out)
	if has_tapers:
		if minf(float(_draft.taper_in), float(_draft.taper_out)) <= 0.0:
			_status.text = "两端渐变都需要大于零。"
			return
		if _mode == Mode.STOP and taper_length >= _end - _start:
			_status.text = "请缩短渐变，或加长区间以留出停靠段。"
			return
		if taper_length > _end - _start + 0.001:
			_status.text = "两端渐变的总长不能超过区间。"
			return
	var lane := _base_lane()
	if _mode == Mode.LOCAL and (lane == null or Lane.is_rail(lane.kind)):
		_status.text = "请选择可调整宽度的车道。"
		return
	var data := _draft.duplicate(true)
	if _mode == Mode.STOP and not bool(data.bay):
		data.platform = false
	_pending_save = true
	_status.text = ""
	_send(&"bus_stop_upsert" if _mode == Mode.STOP else &"lane_edit_upsert", data)


func _remove() -> void:
	_send(&"bus_stop_remove" if _mode == Mode.STOP else &"lane_edit_remove", {id = int(_draft.id)})


func _trial() -> void:
	_send(&"bus_stop_trial", {id = int(_draft.id)})


func _pick_on_road() -> void:
	_status.text = "沿选中的道路拖动以选取区间。"
	_send(&"pick_range", {})


func _send(action: StringName, data: Dictionary) -> void:
	data.edge_id = _edge_id
	HudSurfaceBus.station_action.emit(action, data)


func _on_road_range(edge_id: int, start: float, end: float) -> void:
	if edge_id == _edge_id and _mode != Mode.WHOLE:
		_status.text = ""
		_set_range(start, end)


func _on_feedback(edge_id: int, message: String) -> void:
	if edge_id == _edge_id:
		_pending_save = false
		_status.text = message
