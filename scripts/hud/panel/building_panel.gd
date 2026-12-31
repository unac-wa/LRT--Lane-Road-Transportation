extends PanelContainer

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=hud.building_panel|deps=community_spec.gd,block_settings.gd,building_record.gd,hud_chrome_style.gd,hud_session_bus.gd,road_hud.gd,building_tool.gd|callers=building_tool.gd|risk=3
#@ai:tags=hud,building.panel,profile,options,state,button,roof,facade

signal action(command: String)  # @AI:SIG emit=_emit_action ; connect=building_tool.gd:setup

const Community = preload("res://scripts/building/community_spec.gd")
const BlockSettings = preload("res://scripts/building/block_settings.gd")
const BuildingRecord = preload("res://scripts/building/building_record.gd")
const ProfileOptions = Community.ProfileOptions

var seed_value: int:
	get:
		return int(_seed.value) if is_instance_valid(_seed) else _pending_seed
	set(value):
		_pending_seed = value
		if is_instance_valid(_seed):
			_seed.value = value

var _pending_seed := 1
var _seed: SpinBox
var _message: Label
var _selection: Label
var _buttons: Dictionary[String, Button] = {}
var _seed_row: HBoxContainer
var _body: VBoxContainer
var _profile_row: HBoxContainer
var _profile: OptionButton
var _limits: HBoxContainer
var _far: SpinBox
var _sun: SpinBox
var _summary: Label
var _block_toggle: Button
var _block_controls: VBoxContainer
var _rows: Array[HBoxContainer] = []
var _block_id := -1
const ACTION_ICONS := {
	"draw": "draw", "template": "building", "select": "pointer", "preview": "eye",
	"rotate": "rotate", "confirm": "check", "back": "undo", "cancel": "close",
	"floors_down": "minus", "floors_up": "plus", "roof": "roof", "facade": "facade",
	"wall": "wall", "previous_wall": "back", "next_wall": "right", "entrance": "entrance",
	"sidewalk": "walk", "regenerate": "reset", "redraw": "draw", "remove": "trash",
}


func _ready() -> void:
	position = Vector2(126, 88)
	custom_minimum_size = Vector2(404, 0)
	var panel := HudChromeStyle.panel_box(15)
	panel.set_content_margin_all(16.0)
	add_theme_stylebox_override(&"panel", panel)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override(&"separation", 12)
	add_child(_body)
	# Wrapped labels settle after the container assigns their final width.
	minimum_size_changed.connect(reset_size, CONNECT_DEFERRED)
	_add_row([["draw", "画区块"], ["template", "放模板"], ["select", "编辑"]])
	_selection = Label.new()
	_selection.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_selection.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_ACCENT_HOVER)
	_body.add_child(_selection)
	_message = Label.new()
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_TEXT_SOFT)
	_message.add_theme_font_size_override(&"font_size", 14)
	_body.add_child(_message)
	_summary = Label.new()
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_TEXT_SOFT)
	_body.add_child(_summary)
	_block_toggle = Button.new()
	_block_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_block_toggle.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	HudChromeStyle.style_toggle_tile(_block_toggle)
	_block_toggle.toggled.connect(_on_block_toggled)
	_body.add_child(_block_toggle)
	_block_controls = VBoxContainer.new()
	_block_controls.add_theme_constant_override(&"separation", 8)
	_body.add_child(_block_controls)
	_profile_row = HBoxContainer.new()
	_block_controls.add_child(_profile_row)
	_caption(_profile_row, "住宅方案")
	_profile = OptionButton.new()
	_profile.custom_minimum_size.x = 206.0
	HudChromeStyle.style_option(_profile)
	_profile_row.add_child(_profile)
	for key: String in Community.PROFILE_KEYS:
		_profile.add_item(Community.label(key))
		_profile.set_item_metadata(_profile.item_count - 1, key)
	_profile.item_selected.connect(_choose_profile)
	var profile_label := _profile_row.get_child(0) as Label
	profile_label.mouse_filter = Control.MOUSE_FILTER_STOP
	profile_label.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	profile_label.gui_input.connect(_on_profile_label_input)
	_limits = HBoxContainer.new()
	_block_controls.add_child(_limits)
	_far = _parameter("容积率", Community.FAR_RANGE, "新建楼栋的容积率上限，实际值受间距和退线影响。")
	_sun = _parameter("间距系数", Community.SUN_RANGE, "按南侧楼高的倍数预留南北间距。")
	set_profile("auto")
	_seed_row = HBoxContainer.new()
	var seed_label := Label.new()
	seed_label.text = "布局种子"
	seed_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_row.add_child(seed_label)
	_seed = SpinBox.new()
	_seed.min_value = -2147483648
	_seed.max_value = 2147483647
	_seed.step = 1
	_seed.value = _pending_seed
	_seed.custom_minimum_size.x = 160
	_seed_row.add_child(_seed)
	_block_controls.add_child(_seed_row)
	_add_row([["preview", "生成预览"], ["rotate", "旋转模板"], ["confirm", "确认生成"], ["back", "返回"], ["cancel", "取消"]])
	_add_row([["floors_down", "减层"], ["floors_up", "加层"], ["roof", "换屋顶"], ["facade", "换立面"]])
	_add_row([["previous_wall", "上一面"], ["next_wall", "下一面"], ["wall", "窗或墙"], ["entrance", "设为入口"]])
	_add_row([["sidewalk", "修建人行道"]])
	_add_row([["regenerate", "重新生成"], ["redraw", "重绘区块"]], _block_controls)
	_add_row([["remove", "删除"]])
	HudSessionBus.tool_state_changed.connect(_on_tool_state_changed)
	visible = false
	show_state("draw", "", null, -1, 0)


func _caption(parent: HBoxContainer, title: String) -> void:
	var label := Label.new()
	label.text = title
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(label)


func _parameter(title: String, limits: Vector2, hint: String) -> SpinBox:
	_caption(_limits, title)
	var value := SpinBox.new()
	value.min_value = limits.x
	value.max_value = limits.y
	value.step = 0.05
	value.tooltip_text = hint
	value.custom_minimum_size.x = 92.0
	_limits.add_child(value)
	return value


func _on_profile_label_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_profile.show_popup()


func _choose_profile(index: int) -> void:
	set_profile(str(_profile.get_item_metadata(index)))


func set_options(settings: BlockSettings) -> void:
	var key := settings.profile
	_profile.select(Community.PROFILE_KEYS.find(key))
	var preset := Community.preset(key)
	if preset != null:
		_far.value = settings.target_far
		_sun.value = settings.sun_coeff
	_limits.visible = _profile_row.visible and Community.has_preset(key)


func set_profile(key: String) -> void:
	_profile.select(Community.PROFILE_KEYS.find(key))
	var preset := Community.preset(key)
	if preset != null:
		_far.value = preset.target_far
		_sun.value = preset.sun_coeff
	_limits.visible = _profile_row.visible and Community.has_preset(key)


func options() -> ProfileOptions:
	var key := str(_profile.get_selected_metadata())
	if Community.has_preset(key):
		return ProfileOptions.new(key, _far.value, _sun.value)
	return ProfileOptions.new(key)


func _on_block_toggled(open: bool) -> void:
	_block_controls.visible = open
	HudChromeStyle.set_button_icon(_block_toggle, "down" if open else "right", 16, Color.WHITE)


func _add_row(definitions: Array, parent: VBoxContainer = null) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 6)
	_rows.append(row)
	var host := _body if parent == null else parent
	host.add_child(row)
	for item_variant: Variant in definitions:
		var item: Array = item_variant
		var command := str(item[0])
		var button := Button.new()
		button.text = str(item[1])
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var primary := command in ["confirm", "preview"]
		if command in ["draw", "template", "select"]:
			HudChromeStyle.style_toggle_tile(button, 7, 6, 8)
		elif primary:
			HudChromeStyle.style_primary(button, 7, 6, 8)
		else:
			HudChromeStyle.style_soft_tile(button, 7, 6, 8)
		if ACTION_ICONS.has(command):
			HudChromeStyle.set_button_icon(button, ACTION_ICONS[command], 16, HudChromeStyle.COLOR_ON_ACCENT if primary else Color.WHITE)
		if command == "remove":
			button.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_DANGER)
			button.add_theme_color_override(&"icon_normal_color", HudChromeStyle.COLOR_DANGER)
		button.pressed.connect(_emit_action.bind(command))
		row.add_child(button)
		_buttons[command] = button


func _emit_action(command: String) -> void:
	action.emit(command)


func _on_tool_state_changed(tool: int) -> void:
	var on := tool == RoadHUD.Tool.BUILDING
	if visible and not on:
		var focus := get_viewport().gui_get_focus_owner()
		if focus != null and is_ancestor_of(focus):
			focus.release_focus()
	visible = on


func show_state(mode: String, message: String, record: BuildingRecord, block_id: int, wall_index: int,
		summary := "") -> void:
	if not is_node_ready():
		return
	_message.text = message
	_message.visible = not message.is_empty()
	_summary.text = summary
	_summary.visible = not summary.is_empty()
	var has_building := record != null
	var has_block := block_id >= 0
	_selection.text = ""
	if has_building:
		var roof := "平屋顶"
		match record.roof:
			BuildingRecord.Roof.PARAPET:
				roof = "女儿墙"
			BuildingRecord.Roof.HIP:
				roof = "四坡顶"
		var facade := "暖色" if record.facade == BuildingRecord.Facade.WARM else "冷色"
		_selection.text = "建筑 %d · %d 层 · %s · %s · 第 %d 面墙" % [record.id, record.floors, roof, facade, wall_index + 1]
	elif has_block:
		_selection.text = "区块 %d" % block_id
	_selection.visible = not _selection.text.is_empty()
	_buttons["remove"].text = "删除单栋" if has_building else "删除区块"
	_buttons["back"].text = "撤回上个点" if mode == "draw" else "返回"
	_block_toggle.visible = mode == "select" and has_building and has_block
	_block_toggle.text = "整个区块 %d" % block_id
	if not _block_toggle.visible or _block_id != block_id:
		_block_toggle.set_pressed_no_signal(false)
	_block_id = block_id
	_on_block_toggled(_block_toggle.button_pressed)
	_seed_row.visible = mode == "draw" or (mode == "select" and has_block)
	_block_controls.visible = _seed_row.visible and (not _block_toggle.visible or _block_toggle.button_pressed)
	_profile_row.visible = _seed_row.visible and not has_building
	_limits.visible = _profile_row.visible and Community.has_preset(str(_profile.get_selected_metadata()))
	for command: String in _buttons:
		var show := false
		match mode:
			"preview":
				show = command in ["confirm", "back", "cancel"]
			"draw":
				show = command in ["draw", "template", "select", "preview", "back", "cancel"]
			"template":
				show = command in ["draw", "template", "select", "rotate", "cancel"]
			"select":
				show = command in ["draw", "template", "select", "sidewalk"]
				if has_block and command in ["regenerate", "redraw", "remove"]:
					show = true
				if has_building and command in ["remove", "floors_down", "floors_up", "roof", "facade", "previous_wall", "next_wall", "wall", "entrance"]:
					show = true
		_buttons[command].visible = show
		if _buttons[command].toggle_mode:
			_buttons[command].set_pressed_no_signal(command == mode)
	for row in _rows:
		row.visible = row.get_children().any(func(button: Button) -> bool: return button.visible)
