class_name HudSignalMapEditor
extends ColorRect

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=hud_signal_map_editor|extends=ColorRect|deps=signal_map_editor.tscn,junction_canvas.gd,signal_phase_tab.tscn,hud_style.gd,signal_bus.gd,junction_bus.gd,signal_plan.gd,signal_page.gd,junction_design.gd,road_edge.gd,lane.gd|callers=hud.gd|risk=4
#@ai:tags=signal.map,map.editor,junction,canvas,phase,lane.mode,wait.area,sidebar
# @AI:INVARIANT static layout lives in signal_map_editor.tscn; only phase tabs instantiate at runtime
# @AI:INVARIANT the signal page owns the draft; this view only edits the same plan

# The signal page owns the draft. This view adds direct lane selection and
# immediate geometry edits, so both entry points always edit the same plan.
const PHASE_TAB_SCENE := preload("res://scenes/hud/rows/signal_phase_tab.tscn")
const LIGHT_COLORS := [Color("#61dd9b"), Color("#ffd068"), Color("#ff7974")]
const MODE_NAMES := ["停车", "放行", "进入待行区"]
const Timeline := preload("res://scripts/hud/widget/signal_timeline.gd")
enum Preview { OFF, PLAYING, PAUSED, LIVE }

signal controls_changed(node: int, edge: int, slot: int, controls: PackedVector2Array)  # @AI:SIG emit=_apply_controls ; connect=hud.gd:set_junction_map
signal setback_changed(node: int, edge: int, slot: int, value: float)  # @AI:SIG emit=_set_marking ; connect=hud.gd:set_junction_map
signal guide_toggled(node: int, pair: Vector4i)

# @AI:VAR static scene bindings: every control is declared in signal_map_editor.tscn
@onready var canvas: HudJunctionCanvas = %MapCanvas
@onready var _title: Label = %Title
@onready var _cycle: Label = %Cycle
@onready var _live: Label = %Live
@onready var _hint: Label = %Hint
@onready var _legend: HBoxContainer = %Legend
@onready var _guide_toggle: Button = %GuideSwitch
@onready var _quick_toggle: Button = %QuickToggle
@onready var _guide_sidebar: VBoxContainer = %GuideSidebar
@onready var _guide_status: Label = %GuideStatus
@onready var _guide_instructions: Label = %GuideInstructions
@onready var _guide_reset_source: Button = %GuideResetSource
@onready var _sidebar: ScrollContainer = %SidebarScroll
@onready var _phases: HBoxContainer = %Phases
@onready var _feedback: Label = %Feedback
@onready var _phase_list: HBoxContainer = %PhaseList
@onready var _phase_scroll: ScrollContainer = %PhaseScroll
@onready var _add: Button = %AddPhase
@onready var _remove: Button = %RemovePhase
@onready var _save: Button = %SaveButton
@onready var _back: Button = %BackButton
@onready var _close_confirm: HBoxContainer = %CloseConfirm
@onready var _enable: CheckButton = %EnableSwitch
@onready var _crosswalks: CheckButton = %CrosswalksSwitch
@onready var _route: Label = %Route
@onready var _lane_live: Label = %LaneLive
@onready var _road_field: DragNumber = %RoadField
@onready var _road_caption: Label = %RoadCaption
@onready var _channel: VBoxContainer = %Channel
@onready var _channel_enabled: CheckButton = %ChannelEnabled
@onready var _lane: OptionButton = %LaneSelect
@onready var _timing: VBoxContainer = %Timing
@onready var _commands: VBoxContainer = %Commands
@onready var _waiting: VBoxContainer = %Waiting
@onready var _length_row: HBoxContainer = %LengthRow
@onready var _length: DragNumber = %LengthField
@onready var _reset: Button = %ResetButton
@onready var _details: Label = %Details
@onready var _timeline: Timeline = %Timeline
@onready var _preview_status: Label = %PreviewStatus
@onready var _preview_play: Button = %PreviewPlay
@onready var _follow_live: Button = %FollowLive
@onready var _wait_guide: Label = %WaitGuide
@onready var _wait_pair: Button = %WaitPair

# @AI:VAR runtime state: node rows, selected row index and channel echo guard
var _page: HudSignalPage
var _node := -1
var _rows: Array[Dictionary] = []
var _sync_channel := false
var _shown_phase := -1
var _preview := Preview.OFF
var _live_window := Vector3(-1, SignalPlan.State.RED, 0)
var _restore_road_body := false

# @AI:VAR indexed button groups: index matches mode/kind/column id
var _modes: Array[Button] = []
var _kinds: Array[Button] = []
var _times: Array[DragNumber] = []
var _channel_fields: Array[DragNumber] = []


# @AI:BLOCK tags=bind,wiring,scene
# @AI:FN <=hud.gd:set_junction_map ; attach the page and wire the static scene controls
func bind(page: HudSignalPage) -> void:
	_page = page
	hide()
	_modes = [%ModeStop, %ModeGo, %ModeEnterWait]
	_kinds = [%KindOff, %KindStraight, %KindLeft]
	_times = [%GreenField, %YellowField, %AllRedField]
	_channel_fields = [%ChannelWidth, %ChannelTaper, %ChannelIsland]
	_style_controls()
	set_process(false)
	_preview_play.pressed.connect(_play_preview)
	_follow_live.toggled.connect(_follow_running)
	_timeline.seeked.connect(_seek_preview)
	%PreviewEnd.pressed.connect(_end_preview)
	_wait_pair.pressed.connect(_pair_wait)
	HudStyle.adopt_collapsible(%RoadHeader, %RoadBody, %RoadArrow, false)
	_length.set_value(8.0)
	_times[0].set_value(0.0)
	_times[1].set_value(0.0)
	_times[2].set_value(0.0)
	_road_field.set_value(0.0)
	_channel_fields[0].set_value(3.5)
	_channel_fields[1].set_value(10.0)
	_channel_fields[2].set_value(0.5)
	_save.pressed.connect(_save_plan)
	_back.pressed.connect(close)
	%Discard.pressed.connect(_discard_and_close)
	%Continue.pressed.connect(dismiss_close_confirmation)
	_enable.toggled.connect(_toggle_lights)
	_crosswalks.toggled.connect(_toggle_crosswalks)
	_guide_toggle.toggled.connect(_set_guide_mode)
	_quick_toggle.toggled.connect(_set_quick_mode)
	_guide_reset_source.pressed.connect(cancel_guide_selection)
	%TracesSwitch.toggled.connect(canvas.set_traces)
	%ZoomOutButton.pressed.connect(canvas.zoom.bind(false))
	%ZoomInButton.pressed.connect(canvas.zoom.bind(true))
	%FitButton.pressed.connect(canvas.fit)
	_add.pressed.connect(_change_phases.bind(true))
	_remove.pressed.connect(_change_phases.bind(false))
	%DuplicatePhase.pressed.connect(_change_phases.bind(true, true))
	%CopyTiming.pressed.connect(_copy_timing)
	%PasteTiming.pressed.connect(_paste_timing)
	%GroupStop.pressed.connect(_set_group_mode.bind(SignalPlan.Mode.STOP))
	%GroupGo.pressed.connect(_set_group_mode.bind(SignalPlan.Mode.GO))
	_lane.item_selected.connect(_pick)
	_modes[0].pressed.connect(_set_mode.bind(SignalPlan.Mode.STOP))
	_modes[1].pressed.connect(_set_mode.bind(SignalPlan.Mode.GO))
	_modes[2].pressed.connect(_set_mode.bind(SignalPlan.Mode.ENTER_WAIT))
	for i in 3:
		_kinds[i].pressed.connect(_change_kind.bind(i))
		_times[i].value_changed.connect(_set_time)
		_channel_fields[i].value_changed.connect(_set_channel_parameters)
	_length.value_changed.connect(_set_length)
	_reset.pressed.connect(_apply_controls.bind(PackedVector2Array()))
	_road_field.value_changed.connect(_set_marking)
	_channel_enabled.toggled.connect(_set_channel_enabled)
	canvas.picked.connect(_pick_on_map)
	canvas.edit_curve.connect(_apply_controls)
	canvas.edit_length.connect(_set_length)
	canvas.hint_changed.connect(_hint_text)
	canvas.guide_source_changed.connect(_refresh_guide_status)
	canvas.guide_toggled.connect(_toggle_guide)
	_page.draft_changed.connect(_refresh)
	HudSignalBus.signal_monitor_changed.connect(_monitor)


func _style_controls() -> void:
	HudChromeStyle.style_primary(_save)
	HudChromeStyle.set_button_icon(_save, "save", 17, HudChromeStyle.COLOR_ON_ACCENT)
	for button: Button in [_back, _add, %DuplicatePhase, _remove, %Discard, %Continue, _reset, _guide_reset_source, _preview_play, %PreviewEnd, _wait_pair]:
		HudChromeStyle.style_soft_tile(button, HudChromeStyle.RADIUS_SMALL, 10, 6)
	HudChromeStyle.style_toggle_tile(_follow_live, HudChromeStyle.RADIUS_SMALL, 10, 6)
	HudChromeStyle.set_button_icon(_back, "back", 16, Color.WHITE)
	HudChromeStyle.set_button_icon(_add, "plus", 16, Color.WHITE)
	HudChromeStyle.set_button_icon(%DuplicatePhase, "copy", 16, Color.WHITE)
	HudChromeStyle.set_button_icon(_remove, "trash", 16, HudChromeStyle.COLOR_DANGER)
	HudChromeStyle.set_button_icon(_reset, "reset", 16, Color.WHITE)
	%Discard.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_DANGER)
	HudChromeStyle.style_toggle_tile(_quick_toggle, HudChromeStyle.RADIUS_SMALL, 8, 6)
	HudChromeStyle.style_toggle_tile(_guide_toggle, HudChromeStyle.RADIUS_SMALL, 8, 6)
	HudChromeStyle.set_button_icon(_quick_toggle, "signal", 16, Color.WHITE)
	HudChromeStyle.set_button_icon(_guide_toggle, "link", 16, Color.WHITE)
	for button: Button in [%ZoomOutButton, %ZoomInButton, %FitButton]:
		HudChromeStyle.style_soft_tile(button, HudChromeStyle.RADIUS_SMALL, 7, 5)
	HudChromeStyle.set_button_icon(%ZoomOutButton, "minus", 18, Color.WHITE)
	HudChromeStyle.set_button_icon(%ZoomInButton, "plus", 18, Color.WHITE)
	HudChromeStyle.set_button_icon(%FitButton, "fit", 18, Color.WHITE)
	for switch: CheckButton in [_enable, _crosswalks, %TracesSwitch, _channel_enabled]:
		HudChromeStyle.style_soft_tile(switch, HudChromeStyle.RADIUS_SMALL, 8, 6)
	HudChromeStyle.style_option(_lane)
	for field: DragNumber in _times + _channel_fields + [_road_field, _length]:
		HudChromeStyle.style_line_edit(field, HudChromeStyle.RADIUS_SMALL, 6, 5)
		field.bind_hit_area(field.get_parent())
	for button in _kinds:
		HudChromeStyle.style_toggle_tile(button, HudChromeStyle.RADIUS_SMALL, 8, 5)


func set_rows(node: int, rows: Array[Dictionary], arms: Dictionary[int, Dictionary]) -> void:
	var changed := _node != node
	if changed or rows.is_empty():
		close(true)
	var keep := "" if changed or _rows.is_empty() else str(_rows[canvas.selected].key)
	_node = node
	_rows = rows
	var index := 0
	_lane.clear()
	for i in rows.size():
		var row := rows[i]
		_lane.add_item("%s   ·   %s" % [row.edge_label, row.label])
		if row.key == keep:
			index = i
	canvas.set_rows(rows, index, changed, arms)
	_refresh()


func set_guide_links(links: Array[Vector4i]) -> void:
	canvas.set_guide_links(links)
	_refresh_guide_status()


func open(edge := -1, slot := -1) -> void:
	if _rows.is_empty():
		return
	if edge >= 0:
		for i in _rows.size():
			if _rows[i].edge == edge and _rows[i].slot == slot:
				canvas.selected = i
				break
	_title.text = "路口 #%d" % _node
	_live.text = ""
	_live_window.x = -1
	_shown_phase = -1
	_guide_toggle.set_pressed_no_signal(false)
	canvas.set_guide_mode(false)
	show()
	canvas.fit()
	_refresh()


func close(force := false) -> void:
	if visible:
		_end_preview()
		_finish_input()
	if force and is_close_confirmation_open():
		dismiss_close_confirmation()
	if _page != null and _page.is_dirty():
		if not force:
			_close_confirm.show()
			_back.hide()
			_live.hide()
			_save.show()
			_save.text = "保存并返回"
			return
	if visible:
		canvas.cancel_drag()
		cancel_guide_selection()
		_quick_toggle.set_pressed_no_signal(false)
		hide()


func is_close_confirmation_open() -> bool:
	return _close_confirm != null and _close_confirm.visible


func dismiss_close_confirmation() -> void:
	if is_close_confirmation_open():
		_close_confirm.hide()
		_back.show()
		_refresh()


func cancel_guide_selection() -> bool:
	return canvas.cancel_guide_selection()


func _set_guide_mode(enabled: bool) -> void:
	_end_preview()
	_finish_input()
	_quick_toggle.set_pressed_no_signal(false)
	canvas.set_guide_mode(enabled)
	_refresh()


func _set_quick_mode(_enabled: bool) -> void:
	_finish_input()
	_hint_text("")


func _toggle_guide(pair: Vector4i) -> void:
	guide_toggled.emit(_node, pair)


func _refresh_guide_status() -> void:
	if not canvas.guide_mode:
		return
	var index := canvas.guide_source_index()
	_guide_reset_source.disabled = index < 0
	if index < 0:
		_guide_status.text = "选择进口车道"
		_guide_instructions.text = "点击图中的「入」选择车道"
		return
	var row := _rows[index]
	var count := canvas.guide_link_count()
	var state := "自动匹配出口" if count == 0 else "%d 个手动出口" % count
	_guide_status.text = "%s · %s\n%s" % [row.edge_label, row.label, state]
	_guide_instructions.text = "用 ＋ 添加出口，用 − 移除。全部移除后自动匹配。"


func _discard_and_close() -> void:
	_page.discard_draft()
	close(true)


func _finish_input() -> void:
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit and is_ancestor_of(focus):
		focus.release_focus()


func _pick(index: int) -> void:
	_finish_input()
	canvas.cancel_drag()
	canvas.selected = index
	_refresh()


func _pick_on_map(index: int) -> void:
	if not _quick_toggle.button_pressed or canvas.draft == null or canvas.guide_mode:
		_pick(index)
		return
	_finish_input()
	canvas.selected = index
	var row := _rows[index]
	var mode := canvas.draft.lane_mode(canvas.phase, row.key, row.arm)
	_page.set_lane_mode(row.key, SignalPlan.Mode.STOP if mode == SignalPlan.Mode.GO else SignalPlan.Mode.GO)


func _change_kind(kind: int) -> void:
	_finish_input()
	var row := _rows[canvas.selected]
	if kind == int(row.wait.x):
		_kinds[kind].set_pressed_no_signal(true)
		return
	HudJunctionBus.junction_wait_changed.emit(row.edge, row.slot, kind, row.wait.y if row.wait.y > 0 else 8.0)


func _set_length(value: float) -> void:
	var row := _rows[canvas.selected]
	HudJunctionBus.junction_wait_changed.emit(row.edge, row.slot, int(row.wait.x), value)


func _apply_controls(controls: PackedVector2Array) -> void:
	var row := _rows[canvas.selected]
	controls_changed.emit(_node, row.edge, row.slot, controls)


func _set_mode(mode: int) -> void:
	_finish_input()
	_page.set_lane_mode(_rows[canvas.selected].key, mode)


func _pair_wait() -> void:
	_finish_input()
	_page.pair_wait_with_new_phase(_rows[canvas.selected].key)


func _refresh_wait_guide(row: Dictionary) -> void:
	_wait_guide.visible = row.wait_valid
	_wait_pair.hide()
	if not row.wait_valid:
		return
	var entering := PackedStringArray()
	var released := PackedStringArray()
	for i in canvas.draft.phases.size():
		if canvas.draft.phases[i].green <= 0.0:
			continue
		match canvas.draft.lane_mode(i, row.key, row.arm):
			SignalPlan.Mode.ENTER_WAIT: entering.append(str(i + 1))
			SignalPlan.Mode.GO: released.append(str(i + 1))
	_wait_guide.text = "进区  %s    →    放行  %s" % [
		"未设置" if entering.is_empty() else "相位 " + "、".join(entering),
		"未设置" if released.is_empty() else "相位 " + "、".join(released)]
	_wait_guide.add_theme_color_override(&"font_color", HudStyle.COLOR_ROW_LABEL)
	var mode := canvas.draft.lane_mode(canvas.phase, row.key, row.arm)
	if canvas.draft.phases[canvas.phase].green <= 0.0:
		_wait_guide.text += "\n当前绿灯为 0 秒，无法进区或放行。"
	elif entering.is_empty() or (released.is_empty() and mode == SignalPlan.Mode.ENTER_WAIT):
		_wait_pair.show()
		_wait_pair.text = "相位 %d 进区，新增相位 %d 专用放行" % [canvas.phase + 1, canvas.phase + 2]
	elif released.is_empty():
		_wait_guide.text += "\n请在其他相位放行，或回到进区相位新增专用放行。"
	if released.is_empty() or entering.is_empty():
		_wait_guide.add_theme_color_override(&"font_color", HudJunctionCanvas.ORANGE)


func _set_group_mode(mode: int) -> void:
	_finish_input()
	var row := _rows[canvas.selected]
	_page.set_group_mode(row.edge, row.kind, mode)


func _refresh_group(row: Dictionary) -> void:
	var count := 0
	for other in _rows:
		if other.edge == row.edge and other.kind == row.kind:
			count += 1
	%GroupRow.visible = count > 1 and row.kind != "walk"
	if %GroupRow.visible:
		var scope := "%s · %d 条%s" % [row.edge_label, count, "机动车道" if row.kind == "motor" else "非机动车道"]
		%GroupScope.text = scope
		%GroupStop.tooltip_text = "仅将本相位的%s设为停车" % scope
		%GroupGo.tooltip_text = "仅将本相位的%s设为放行" % scope


func _copy_timing() -> void:
	_finish_input()
	_page.copy_timing()


func _paste_timing() -> void:
	_finish_input()
	_page.paste_timing()


func _set_time(_value: float) -> void:
	_page.set_timing(_times[0].get_value(), _times[1].get_value(), _times[2].get_value())


func _save_plan() -> void:
	_finish_input()
	var leaving := is_close_confirmation_open()
	dismiss_close_confirmation()
	if _page.is_dirty():
		_page.save_plan()
	if leaving and not _page.is_dirty():
		close(true)


func _change_phases(add: bool, duplicate_current := false) -> void:
	_finish_input()
	if add:
		_page.add_phase(duplicate_current)
	else:
		_page.remove_phase()


func _toggle_lights(on: bool) -> void:
	_finish_input()
	if not on and _page.is_dirty():
		_enable.set_pressed_no_signal(true)
		_feedback.text = "请先保存信号方案"
		_feedback.show()
		return
	HudJunctionBus.lights_toggled.emit(on)
	HudJunctionBus.lights_state_changed.emit(on)


func _toggle_crosswalks(on: bool) -> void:
	_finish_input()
	HudJunctionBus.crosswalks_toggled.emit(on)
	HudJunctionBus.crosswalks_state_changed.emit(on)


func _set_marking(value: float) -> void:
	var row := _rows[canvas.selected]
	if row.kind == "walk":
		HudJunctionBus.crosswalk_length_changed.emit(canvas.arms[row.edge].crossing_key, value)
	else:
		setback_changed.emit(_node, row.edge, row.slot, value)


func _set_channel_enabled(enabled: bool) -> void:
	if _sync_channel:
		return
	_emit_channel(enabled)


func _set_channel_parameters(_value: float) -> void:
	if not _sync_channel:
		_emit_channel(_channel_enabled.button_pressed)


func _emit_channel(enabled: bool) -> void:
	var edge := int(_rows[canvas.selected]["edge"])
	HudJunctionBus.junction_channel_changed.emit(
		edge, enabled, _channel_fields[0].get_value(),
		_channel_fields[1].get_value(), _channel_fields[2].get_value())


# @AI:BLOCK tags=refresh,timing,wait.area,channel,phase
func _refresh() -> void:
	if not visible or _rows.is_empty():
		return
	var row := _rows[canvas.selected]
	canvas.draft = _page.get_draft()
	canvas.phase = _page.current_phase()
	canvas.queue_redraw()
	var guiding := canvas.guide_mode
	_guide_sidebar.visible = guiding
	_sidebar.visible = not guiding
	_live.visible = not guiding and not is_close_confirmation_open()
	_refresh_guide_status()
	_hint_text("")
	_lane.select(canvas.selected)
	_route.text = row.route
	_route.visible = not _route.text.is_empty()
	_crosswalks.set_pressed_no_signal(canvas.arms[row.edge].crosswalks)
	var walk: bool = row.kind == "walk"
	_road_caption.text = "斑马线宽度（米）" if walk else "停止线退缩（米）"
	_road_field.min_value = RoadEdge.CROSSWALK_LENGTH_MIN if walk else 0.0
	_road_field.max_value = RoadEdge.CROSSWALK_LENGTH_MAX if walk else Lane.SETBACK_MAX
	_road_field.step = 0.25 if walk else 0.5
	_road_field.set_value(row.crossing_width if walk else row.setback)
	_channel.visible = row.kind == "motor"
	if _channel.visible:
		var channel: Vector4 = canvas.arms[row.edge].get("channel", Vector4.ZERO)
		_sync_channel = true
		_channel_enabled.set_pressed_no_signal(channel.x > 0.5)
		_channel_fields[0].set_value(channel.y if channel.y > 0 else JunctionDesign.CHANNEL_LANE_MIN)
		_channel_fields[1].set_value(channel.z if channel.z > 0 else 10.0)
		_channel_fields[2].set_value(channel.w if channel.w > 0 else JunctionDesign.ISLAND_WIDTH_MIN)
		for field in _channel_fields:
			field.editable = channel.x > 0.5
		_sync_channel = false
	_waiting.visible = row.slot >= 0
	if _waiting.visible:
		var kind := int(row.wait.x)
		for i in _kinds.size():
			_kinds[i].set_pressed_no_signal(i == kind)
		_length_row.visible = kind != JunctionDesign.WaitKind.NONE
		_length.set_value(row.wait.y if kind > 0 else 8.0)
		_reset.disabled = row.controls.is_empty()
		if kind == JunctionDesign.WaitKind.NONE:
			_details.text = ""
		elif not row.wait_valid:
			_details.text = "没有可用轨迹，请检查出口或重置曲线"
		elif row.actual_length + 0.05 < row.wait.y:
			_details.text = "实际长度 %.1f 米" % row.actual_length
		else:
			_details.text = ""
		_details.visible = not _details.text.is_empty()
	var on := canvas.draft != null
	if not on and _preview != Preview.OFF:
		_reset_preview()
	var editing := _preview == Preview.OFF
	%PreviewInfo.visible = not editing
	%PreviewBar.visible = on and not guiding
	_guide_toggle.visible = editing
	_enable.visible = editing and not guiding
	_crosswalks.visible = editing and not guiding
	%TracesSwitch.visible = editing and not guiding
	%RoadHeader.visible = editing
	_waiting.visible = _waiting.visible and editing
	_quick_toggle.visible = on and not guiding and editing
	if not on:
		_quick_toggle.set_pressed_no_signal(false)
	for control: Control in [_commands, _timing]:
		control.visible = on and editing
	_save.visible = on and editing and (not guiding or is_close_confirmation_open())
	_phases.visible = on and not guiding and editing
	_legend.visible = on and not guiding
	_enable.set_pressed_no_signal(on)
	_lane_live.visible = on
	_show_lane_state(row.state)
	_cycle.text = ""
	_feedback.text = _page.feedback()
	_feedback.visible = editing and not _feedback.text.is_empty()
	if not on:
		_live.text = ""
		return
	var plan := canvas.draft
	var current := canvas.phase
	var live := _preview == Preview.LIVE
	var shown := _page.running_plan() if live else plan
	_timeline.configure(shown, current if editing else -1)
	_timeline.mouse_filter = Control.MOUSE_FILTER_IGNORE if live else Control.MOUSE_FILTER_STOP
	_preview_play.disabled = plan.cycle_length() <= 0.0
	_preview_play.text = "暂停" if _preview == Preview.PLAYING else ("继续播放" if _preview == Preview.PAUSED else "播放草稿")
	_follow_live.set_pressed_no_signal(live)
	_follow_live.disabled = _live_window.x < 0
	%PreviewEnd.visible = not editing
	if not guiding:
		_cycle.text = "%s周期 %.1f 秒" % ["实况" if live else "草稿", shown.cycle_length()]
	if not editing:
		_render_preview(true)
		return
	_preview_status.text = "点击或拖动时间轴预览"
	_preview_status.add_theme_color_override(&"font_color", HudStyle.COLOR_MUTED)
	_timeline.cursor = -1.0
	%PasteTiming.disabled = not _page.can_paste_timing()
	%CommandsTitle.text = "相位 %d · %s" % [current + 1, "行人指令" if walk else "车道指令"]
	_refresh_group(row)
	_refresh_wait_guide(row)
	_save.text = "保存并返回" if is_close_confirmation_open() else ("保存方案 *" if _page.is_dirty() else "保存方案")
	_remove.disabled = plan.phases.size() <= 1
	var tabs_changed := _phase_list.get_child_count() != plan.phases.size()
	if tabs_changed:
		for child in _phase_list.get_children():
			_phase_list.remove_child(child)
			child.queue_free()
		for i in plan.phases.size():
			var tab := PHASE_TAB_SCENE.instantiate() as Button
			HudChromeStyle.style_toggle_tile(tab, HudChromeStyle.RADIUS_SMALL, 10, 6)
			tab.pressed.connect(_choose_phase.bind(i))
			_phase_list.add_child(tab)
	for i in plan.phases.size():
		var btn := _phase_list.get_child(i) as Button
		var phase := plan.phases[i]
		btn.text = "相位 %d · %.1f 秒" % [i + 1, phase.green + phase.yellow + phase.all_red]
		btn.set_pressed_no_signal(current == i)
	if tabs_changed or _shown_phase != current:
		_shown_phase = current
		_show_phase.call_deferred()
	var times := plan.phases[current]
	_times[0].set_value(times.green)
	_times[1].set_value(times.yellow)
	_times[2].set_value(times.all_red)
	var mode := plan.lane_mode(current, row.key, row.arm)
	_modes[SignalPlan.Mode.ENTER_WAIT].visible = not walk and row.wait_valid and row.wait.x > JunctionDesign.WaitKind.NONE
	for i in _modes.size():
		_modes[i].set_pressed_no_signal(i == mode)
	if row.kind == "walk":
		_modes[0].text = "等待"
		_modes[0].tooltip_text = "在斑马线前等候"
		_modes[1].text = "过街"
		_modes[1].tooltip_text = "允许行人过街"
	else:
		_modes[0].text = MODE_NAMES[0]
		_modes[0].tooltip_text = "在入口停车线前等候"
		_modes[1].text = MODE_NAMES[1]
		_modes[1].tooltip_text = "通过路口"


func _show_phase() -> void:
	var index := _page.current_phase()
	if visible and index >= 0 and index < _phase_list.get_child_count():
		_phase_scroll.ensure_control_visible(_phase_list.get_child(index))


func _choose_phase(index: int) -> void:
	_finish_input()
	if index == _page.current_phase():
		(_phase_list.get_child(index) as Button).set_pressed_no_signal(true)
	else:
		_page.select_phase(index)


func _play_preview() -> void:
	_finish_input()
	if _preview == Preview.OFF or _preview == Preview.LIVE:
		_timeline.configure(canvas.draft, -1)
		_timeline.cursor = _timeline.time_before(canvas.phase)
	_start_preview(Preview.PAUSED if _preview == Preview.PLAYING else Preview.PLAYING)


func _follow_running(enabled: bool) -> void:
	if enabled:
		_finish_input()
		_start_preview(Preview.LIVE)
	else:
		_end_preview()


func _seek_preview(seconds: float) -> void:
	_finish_input()
	_timeline.cursor = seconds
	if _preview == Preview.PAUSED:
		_render_preview()
	else:
		_start_preview(Preview.PAUSED)


func _start_preview(mode: Preview) -> void:
	if _preview == Preview.OFF:
		canvas.cancel_drag()
		_quick_toggle.set_pressed_no_signal(false)
		_restore_road_body = %RoadBody.visible
		%RoadBody.hide()
	_preview = mode
	set_process(mode == Preview.PLAYING)
	_refresh()


func _reset_preview() -> void:
	set_process(false)
	_preview = Preview.OFF
	canvas.preview_state = -1
	canvas.preview_phase = -1
	canvas.preview_plan = null
	%RoadBody.visible = _restore_road_body


func _end_preview() -> void:
	if _preview != Preview.OFF:
		_reset_preview()
		_refresh()


func _process(delta: float) -> void:
	if _preview == Preview.PLAYING:
		_timeline.cursor += delta
		_render_preview()


func _render_preview(force := false) -> void:
	var plan := _timeline.plan
	var cycle := plan.cycle_length()
	if cycle <= 0.0:
		_end_preview()
		return
	var live := _preview == Preview.LIVE
	var window := _live_window if live else plan.window_at(_timeline.cursor, cycle)
	var index := int(window.x)
	var state := int(window.y)
	if index < 0 or index >= plan.phases.size():
		_end_preview()
		return
	_timeline.cursor = _timeline.time_before(index, state + 1) - window.z if live else fposmod(_timeline.cursor, cycle)
	_timeline.queue_redraw()
	_preview_status.text = "%s %d · %s %.1f 秒" % ["实况" if live else "草稿", index + 1, Timeline.LABELS[state], window.z]
	if not force and index == canvas.preview_phase and state == canvas.preview_state:
		return
	canvas.preview_plan = plan
	canvas.preview_phase = index
	canvas.preview_state = state
	canvas.queue_redraw()
	_preview_status.add_theme_color_override(&"font_color", LIGHT_COLORS[state])
	var lines := PackedStringArray()
	var waiting := PackedStringArray()
	for row in _rows:
		var lamp := canvas.preview_lamp(row)
		var label := "%s · %s" % [row.edge_label, row.label]
		if lamp == SignalPlan.State.ENTER_WAIT:
			waiting.append(label)
		elif lamp == SignalPlan.State.GREEN or lamp == SignalPlan.State.YELLOW:
			lines.append(label)
	var title := "黄灯" if state == SignalPlan.State.YELLOW else "放行"
	%PreviewInfo.text = "%s · %d\n%s" % [title, lines.size(), "\n".join(lines)]
	if not waiting.is_empty():
		%PreviewInfo.text += "\n\n只进待行区 · %d\n%s" % [waiting.size(), "\n".join(waiting)]
	_show_lane_state(canvas.preview_lamp(_rows[canvas.selected]))


func _monitor(statuses: Array) -> void:
	if not visible or canvas.draft == null or _rows.is_empty():
		return
	for status: Dictionary in statuses:
		if status.node == _node:
			if not status.get("online", true) or status.index < 0:
				break
			var states: Dictionary = status.get("states", {})
			for row in _rows:
				row.state = states.get(row.key, -1)
			_live_window = Vector3(status.index, status.state, status.remaining)
			_follow_live.disabled = false
			if _preview == Preview.LIVE:
				_render_preview()
			elif _preview == Preview.OFF:
				_show_lane_state(_rows[canvas.selected].state)
			_live.text = "运行相位 %d · %s %.1f 秒" % [status.index + 1, ["绿灯", "黄灯", "全红"][status.state], status.remaining]
			_live.add_theme_color_override(&"font_color", LIGHT_COLORS[status.state])
			return
	_live_window.x = -1
	_follow_live.disabled = true
	_live.text = "信号机已停止"
	if _preview == Preview.LIVE:
		_end_preview()


func _show_lane_state(state: int) -> void:
	if state < 0 or state >= HudSignalPage.SIGNAL_STATE_LABELS.size():
		_lane_live.text = ""
		return
	_lane_live.text = ("预览 " if _preview in [Preview.PAUSED, Preview.PLAYING] else "实时 ") + HudSignalPage.SIGNAL_STATE_LABELS[state]
	_lane_live.add_theme_color_override(&"font_color", HudSignalPage.SIGNAL_STATE_COLORS[state])


func _hint_text(value: String) -> void:
	_hint.text = value
	if value.is_empty() and _quick_toggle.button_pressed and canvas.draft != null:
		_hint.text = "点选车道或斑马线切换停车和放行"
