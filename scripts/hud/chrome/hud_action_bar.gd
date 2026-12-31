class_name HudActionBar
extends PanelContainer

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=hud_action_bar|deps=hud_chrome_style.gd,session_bus.gd,build_bus.gd,hud.gd|callers=hud_chrome.gd|risk=2
#@ai:tags=hud,chrome,action,bar,toolbar,copy,replace,elevation,delete
# @AI:INVARIANT tool presses go through the region buses, never touch graph or camera
# @AI:INVARIANT replace button mirrors HudBuildBus.replace_mode_state_changed only
# @AI:INVARIANT elevation stays highlighted once selected, cleared by other actions, tool/selection/tab changes or inspector close
# @AI:WHY bus emit: main.gd owns tool state and camera, the bar only declares intent

signal elevation_requested  # @AI:SIG emit=_on_elevation_pressed ; connect=hud_chrome.gd:_on_elevation_requested

# @AI:VAR button metrics: 44px tiles, 14px side padding, 14px text, 18px icons
const BUTTON_HEIGHT := 44.0
const BUTTON_PAD_H := 14.0
const FONT_SIZE := 14
const ICON_SIZE := 18
const ICON_GAP := 8

# @AI:VAR scene buttons: copy, replace, elevation and delete
@onready var _copy_button: Button = %CopyButton
@onready var _replace_button: Button = %ReplaceButton
@onready var _elevation_button: Button = %ElevationButton
@onready var _junction_map_button: Button = %JunctionMapButton
@onready var _delete_button: Button = %DeleteRoadButton

# @AI:VAR elevation state: true only while the elevation section is the active bottom-bar function
var _elevation_active := false
var _tool := RoadHUD.Tool.SELECT
var _junction_map_available := false
var _selected_road_count := -1
var _compact := false


# @AI:FN <=scene ready ; skin the bar, wire the buttons and mirror replace state
func _ready() -> void:
	var panel := HudChromeStyle.panel_box(HudChromeStyle.RADIUS_PANEL)
	panel.content_margin_left = 12.0
	panel.content_margin_right = 12.0
	panel.content_margin_top = 9.0
	panel.content_margin_bottom = 9.0
	add_theme_stylebox_override(&"panel", panel)
	_apply_skin(_replace_button, "swap", HudChromeStyle.COLOR_TEXT, false)
	_apply_skin(_elevation_button, "curve", HudChromeStyle.COLOR_TEXT, false)
	_apply_skin(_junction_map_button, "map", HudChromeStyle.COLOR_ACCENT_HOVER, true)
	_apply_skin(_delete_button, "trash", HudChromeStyle.COLOR_DANGER, false)
	_copy_button.pressed.connect(_on_copy_pressed)
	_replace_button.pressed.connect(_on_replace_pressed)
	_elevation_button.pressed.connect(_on_elevation_pressed)
	_junction_map_button.pressed.connect(HudSignalBus.map_edit_requested.emit)
	_delete_button.pressed.connect(_on_delete_pressed)
	_on_selected_road_count_changed(0)
	_replace_button.tooltip_text = "单击替换一条路，或拖框批量替换"
	_delete_button.tooltip_text = "切换到拆除工具"
	_junction_map_button.tooltip_text = "编辑路口  (J)"
	_on_selection_mode_changed(RoadHUD.SelectionMode.NONE)
	HudBuildBus.replace_mode_state_changed.connect(_on_replace_mode_state_changed)
	HudSessionBus.tool_state_changed.connect(_on_tool_state_changed)
	HudSessionBus.selection_mode_changed.connect(_on_selection_mode_changed)
	HudSessionBus.inspector_tab_selected.connect(_on_inspector_tab_selected)
	HudSurfaceBus.selected_road_count_changed.connect(_on_selected_road_count_changed)


# @AI:BLOCK tags=skin,button
# @AI:FN <=_ready, _on_replace_mode_state_changed ; ghost tile, or orange-tinted when active
func _apply_skin(button: Button, icon_name: String, color: Color, is_active: bool) -> void:
	var radius := HudChromeStyle.RADIUS_TILE
	HudChromeStyle.style_ghost(button, radius, BUTTON_PAD_H, 0.0)
	if is_active:
		button.add_theme_stylebox_override(&"normal", HudChromeStyle.flat_box(HudChromeStyle.COLOR_ACCENT_DEEP, HudChromeStyle.COLOR_ACCENT, radius, 1, BUTTON_PAD_H, 0.0))
		button.add_theme_stylebox_override(&"hover", HudChromeStyle.flat_box(HudChromeStyle.COLOR_TILE_PRESSED, HudChromeStyle.COLOR_ACCENT_HOVER, radius, 1, BUTTON_PAD_H, 0.0))
		button.add_theme_stylebox_override(&"pressed", HudChromeStyle.flat_box(HudChromeStyle.COLOR_ACCENT_DEEP, HudChromeStyle.COLOR_ACCENT_PRESSED, radius, 1, BUTTON_PAD_H, 0.0))
		button.add_theme_stylebox_override(&"hover_pressed", HudChromeStyle.flat_box(HudChromeStyle.COLOR_TILE_PRESSED, HudChromeStyle.COLOR_ACCENT_HOVER, radius, 1, BUTTON_PAD_H, 0.0))
	button.custom_minimum_size = Vector2(0.0, BUTTON_HEIGHT)
	HudChromeStyle.set_button_icon(button, icon_name, ICON_SIZE, color)
	button.add_theme_font_size_override(&"font_size", FONT_SIZE)
	button.add_theme_constant_override(&"h_separation", ICON_GAP)
	button.add_theme_color_override(&"font_color", color)
	button.add_theme_color_override(&"font_hover_color", color.lightened(0.25))
	button.add_theme_color_override(&"font_pressed_color", color)
	button.add_theme_color_override(&"font_hover_pressed_color", color.lightened(0.25))
	button.add_theme_color_override(&"font_focus_color", color)


# @AI:BLOCK tags=press,replace,state
# @AI:FN <=CopyButton.pressed ; hand the copy request to the integration layer, drop elevation highlight
func _on_copy_pressed() -> void:
	set_elevation_active(false)
	HudBuildBus.copy_params_requested.emit()


func _on_selected_road_count_changed(count: int) -> void:
	if count == _selected_road_count:
		return
	_selected_road_count = count
	_elevation_button.disabled = count != 1
	_sync_junction_map_action()
	var single_road := count == 1
	_copy_button.text = "" if _compact else ("照此建造" if single_road else "吸取参数")
	_copy_button.disabled = count > 1
	_copy_button.tooltip_text = "复用所选路段的断面与路侧设施，开始建造" if single_road else "点击道路或人行道以复用建造参数"
	if _copy_button.disabled:
		_copy_button.tooltip_text = "请选择一条道路或人行道"
	var color := HudChromeStyle.COLOR_ACCENT_HOVER if single_road else HudChromeStyle.COLOR_TEXT
	_apply_skin(_copy_button, "copy", color, single_road)


# @AI:FN <=ReplaceButton.pressed ; arm line tool in replace sub-mode
func _on_replace_pressed() -> void:
	set_elevation_active(false)
	HudSessionBus.tool_changed.emit(RoadHUD.Tool.LINE)
	HudBuildBus.replace_mode_toggled.emit(true)


# @AI:FN <=ElevationButton.pressed ; integration opens the inspector elevation tab and reports the result
func _on_elevation_pressed() -> void:
	elevation_requested.emit()


# @AI:FN <=DeleteRoadButton.pressed ; switch to the delete tool
func _on_delete_pressed() -> void:
	set_elevation_active(false)
	HudSessionBus.tool_changed.emit(RoadHUD.Tool.DELETE)


# @AI:FN <=hud_chrome.gd:_on_elevation_requested ; orange-tint the elevation button while it is the selected action
func set_elevation_active(on: bool) -> void:
	if _elevation_active == on:
		return
	_elevation_active = on
	var color := HudChromeStyle.COLOR_ACCENT_HOVER if on else HudChromeStyle.COLOR_TEXT
	_apply_skin(_elevation_button, "curve", color, on)


# @AI:FN <=HudBuildBus.replace_mode_state_changed ; orange-tint the replace button while armed
func _on_replace_mode_state_changed(on: bool) -> void:
	var color := HudChromeStyle.COLOR_ACCENT_HOVER if on else HudChromeStyle.COLOR_TEXT
	_apply_skin(_replace_button, "swap", color, on)


# @AI:FN <=HudSessionBus.tool_state_changed ; another tool was picked, elevation is no longer the active action
func _on_tool_state_changed(tool: int) -> void:
	_tool = tool
	visible = tool == RoadHUD.Tool.SELECT
	_sync_junction_map_action()
	set_elevation_active(false)


func set_junction_map_available(available: bool) -> void:
	_junction_map_available = available
	_sync_junction_map_action()


func _sync_junction_map_action() -> void:
	_junction_map_button.visible = _junction_map_available and _tool == RoadHUD.Tool.SELECT
	_elevation_button.visible = not _junction_map_button.visible and not _elevation_button.disabled


# @AI:FN <=HudSessionBus.selection_mode_changed ; a new selection resets the action highlight
func _on_selection_mode_changed(mode: int) -> void:
	_elevation_button.disabled = mode != RoadHUD.SelectionMode.ROAD or _selected_road_count != 1
	_sync_junction_map_action()
	_elevation_button.tooltip_text = "调整走向和端点高度"
	set_elevation_active(false)


# @AI:FN <=HudSessionBus.inspector_tab_selected ; switching inspector tabs leaves the elevation action
func _on_inspector_tab_selected(_tab: int) -> void:
	set_elevation_active(false)


func fit_width(width: float, inspector_open: bool) -> void:
	_compact = inspector_open and width < 1580.0
	var center := (width - 510.0 + 90.0) * 0.5 if _compact else width * 0.5
	var half := 134.0 if _compact else 232.0
	var captions := ["照此建造" if _selected_road_count == 1 else "吸取参数", "替换道路", "曲线与高程", "编辑路口", "拆除工具"]
	var buttons := [_copy_button, _replace_button, _elevation_button, _junction_map_button, _delete_button]
	for i in buttons.size():
		var button: Button = buttons[i]
		button.text = "" if _compact else captions[i]
		button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if _compact else HORIZONTAL_ALIGNMENT_LEFT
	offset_left = center - width * 0.5 - half
	offset_right = center - width * 0.5 + half
