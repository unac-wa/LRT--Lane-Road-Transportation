class_name HudTopBar
extends PanelContainer

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=hud_top_bar|deps=hud_chrome_style.gd,session_bus.gd,hud_style.gd,save_slot.gd,save_confirm_button.gd,hide_button.gd,perf_readout.gd|callers=hud_chrome.gd|risk=2
#@ai:tags=hud,chrome,topbar,header,brand,files,history,playback,speed,save,settings,resolution,ui.scale,layout,help
# @AI:INVARIANT the header only emits intent: own signals or HudSessionBus, never touches hud or graph
# @AI:INVARIANT programmatic widget writes keep _is_syncing set, so mirrors never echo as intent
# @AI:INVARIANT left and right groups both expand, so the playback pill stays centred
# @AI:WHY standalone PanelContainer, not HudBlock: the header replaces the main card top strip

signal ui_scale_requested(percent: float)  # @AI:SIG emit=_on_ui_scale_selected ; connect=hud_chrome.gd:_on_ui_scale_requested
signal persist_layout_requested  # @AI:SIG emit=_on_status_check_toggled ; connect=hud_chrome.gd:_on_persist_layout_requested

# @AI:VAR display presets: canvas_items stretch rescales every preset uniformly
const WINDOW_PRESETS: Array[Vector2i] = [Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160)]
const WINDOW_FULLSCREEN_INDEX := 3
const WINDOW_MATCH_TOLERANCE := 8

# @AI:VAR playback: rates mirror the three speed buttons, 1x running at boot
const RATES: Array[float] = [1.0, 2.0, 4.0]
const COLOR_PILL_BG := Color("#242931")
const COLOR_PILL_BORDER := HudChromeStyle.COLOR_BORDER
const COLOR_SPEED_ACTIVE_BG := HudChromeStyle.COLOR_ACCENT_DEEP

# @AI:VAR playback state: _speed is the last running rate, _paused mirrors the pill icon
var _speed := 1.0
var _paused := false

# @AI:VAR slot cache: list index -> SaveSlot, rebuilt by set_save_slots
var _slots: Array[SaveSlot] = []

# @AI:VAR sync guard: programmatic writes never echo as bus intent
var _is_syncing := false

# @AI:VAR integration handles: hide toggle and perf readout for hud_chrome.gd
@onready var hide_slot: HBoxContainer = %HideSlot as HBoxContainer
@onready var hide_button: HudHideButton = %HideButton as HudHideButton
@onready var perf_readout: HudPerfReadout = %PerfReadout as HudPerfReadout

# @AI:VAR header widgets: brand, files dropdown, history, playback pill
@onready var _left_group: HBoxContainer = $Row/LeftGroup as HBoxContainer
@onready var _brand_logo: TextureRect = $Row/LeftGroup/BrandLogo as TextureRect
@onready var _brand_road: Label = $Row/LeftGroup/BrandRoad as Label
@onready var _brand_builder: Label = $Row/LeftGroup/BrandBuilder as Label
@onready var _files_button: Button = %FilesButton
@onready var _undo_button: Button = %UndoButton
@onready var _redo_button: Button = %RedoButton
@onready var _pill: PanelContainer = $Row/PlaybackPill as PanelContainer
@onready var _play_button: Button = %PlayButton
@onready var _rates: Array[Button] = [%Speed1, %Speed2, %Speed4]

@onready var _right_group: HBoxContainer = $Row/RightGroup as HBoxContainer
@onready var _settings_button: Button = %SettingsButton

# @AI:VAR popups: files save/load panel and settings panel
@onready var _files: PopupPanel = %Files
@onready var _settings: PopupPanel = %Settings

# @AI:VAR save slots: name + save, then slot pick + load/delete
@onready var _save_name: LineEdit = %SaveName
@onready var _save_action: SaveConfirmButton = %SaveAction
@onready var _save_option: ItemList = %SaveOption
@onready var _save_load_button: Button = %SaveLoad
@onready var _save_delete: SaveConfirmButton = %SaveDelete

# @AI:VAR settings: resolution, ui zoom, status bar, reset/clear, auto pause, help
@onready var _resolution_option: HBoxContainer = %ResolutionOption
@onready var _ui_scale_option: GridContainer = %UiScaleOption
@onready var _status_check: CheckBox = %StatusCheck
@onready var _reset_button: Button = %ResetButton
@onready var _clear_button: SaveConfirmButton = %ClearButton
@onready var _auto_pause: CheckBox = %AutoPause
@onready var _help_toggle: Button = %HelpToggle
@onready var _help_box: VBoxContainer = %HelpBox


# @AI:FN =>hud_chrome.gd ; boot hook, @onready nodes are already resolved
func _ready() -> void:
	_apply_style()
	_wire_top()
	_wire_display()
	_wire_actions()
	_wire_save()
	_sync_playback(false)


func set_unsaved(unsaved: bool) -> void:
	_files_button.text = "路网存档  •" if unsaved else "路网存档"
	_files_button.tooltip_text = "有未保存的更改" if unsaved else "保存或读取路网"
	_files_button.add_theme_color_override(&"icon_normal_color", HudChromeStyle.COLOR_ACCENT if unsaved else HudChromeStyle.COLOR_TEXT_SOFT)


# @AI:BLOCK tags=style,palette,chrome
# @AI:FN <=_ready ; palette, icons, button skins, dividers and popup theme overrides
func _apply_style() -> void:
	_brand_logo.texture = HudChromeStyle.brand_logo(30)
	_brand_logo.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	# @AI:WHY FontVariation from the live theme font: bold brand without a shipped font file
	var bold := FontVariation.new()
	bold.base_font = _brand_road.get_theme_font(&"font")
	bold.variation_embolden = 0.55
	_brand_road.add_theme_font_override(&"font", bold)
	_brand_builder.add_theme_font_override(&"font", bold)
	_style_header_button(_files_button, "folder", 10.0)
	_files_button.custom_minimum_size.x = 140.0
	_style_header_button(_undo_button, "undo")
	_style_header_button(_redo_button, "redo")
	_style_header_button(_settings_button, "gear")
	_style_pill()
	_style_hide_button()
	_style_perf_readout()
	_insert_divider(_left_group, _files_button)
	_insert_divider(_left_group, _undo_button)
	_insert_divider(_right_group, hide_slot)
	_style_popup(_files)
	_style_popup(_settings)
	HudChromeStyle.style_line_edit(_save_name)
	_save_option.add_theme_stylebox_override(&"panel", HudChromeStyle.tile_box())
	_save_option.add_theme_stylebox_override(&"selected", HudChromeStyle.flat_box(HudChromeStyle.COLOR_ACCENT_DEEP, Color.TRANSPARENT, 5, 0))
	_save_option.add_theme_stylebox_override(&"selected_focus", _save_option.get_theme_stylebox(&"selected"))
	_save_option.add_theme_color_override(&"font_selected_color", HudChromeStyle.COLOR_ACCENT_HOVER)
	_save_option.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	_save_option.add_theme_constant_override(&"icon_margin", 9)
	_style_check(_status_check)
	_style_check(_auto_pause)
	_style_popup_button(_save_load_button)
	_save_load_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_style_popup_button(_reset_button)
	_reset_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_style_popup_button(_help_toggle)
	_help_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_help_toggle.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	HudChromeStyle.set_button_icon(_help_toggle, "right", 16, HudChromeStyle.COLOR_MUTED)
	HudChromeStyle.set_button_icon(_reset_button, "reset", 16, HudChromeStyle.COLOR_MUTED)
	HudChromeStyle.set_button_icon(_save_load_button, "folder", 16, HudChromeStyle.COLOR_MUTED)


# @AI:FN <=_apply_style ; ghost header button with a tinted icon, text colours follow state
func _style_header_button(button: Button, icon_name: String, pad_h: float = 8.0) -> void:
	HudChromeStyle.style_ghost(button, HudChromeStyle.RADIUS_TILE, pad_h, 6.0)
	# @AI:WHY white texture: Button icon_*_color modulates it per state, tinting twice would darken
	HudChromeStyle.set_button_icon(button, icon_name, 18, Color.WHITE)
	button.add_theme_color_override(&"icon_normal_color", HudChromeStyle.COLOR_TEXT_SOFT)
	button.add_theme_color_override(&"icon_hover_color", HudChromeStyle.COLOR_TEXT)
	button.add_theme_color_override(&"icon_pressed_color", HudChromeStyle.COLOR_ACCENT)
	button.add_theme_color_override(&"icon_hover_pressed_color", HudChromeStyle.COLOR_ACCENT_HOVER)
	button.add_theme_color_override(&"icon_focus_color", HudChromeStyle.COLOR_TEXT_SOFT)
	button.add_theme_color_override(&"icon_disabled_color", HudChromeStyle.COLOR_DIM.darkened(0.35))
	button.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_TEXT_SOFT)
	button.add_theme_color_override(&"font_hover_color", HudChromeStyle.COLOR_TEXT)
	button.add_theme_color_override(&"font_pressed_color", HudChromeStyle.COLOR_ACCENT)
	button.add_theme_color_override(&"font_hover_pressed_color", HudChromeStyle.COLOR_ACCENT_HOVER)
	button.add_theme_color_override(&"font_focus_color", HudChromeStyle.COLOR_TEXT)
	button.add_theme_color_override(&"font_disabled_color", HudChromeStyle.COLOR_DIM.darkened(0.35))
	button.add_theme_font_size_override(&"font_size", 15)


# @AI:FN <=_apply_style ; pill skin plus the orange play tile and the speed buttons
func _style_pill() -> void:
	_pill.add_theme_stylebox_override(&"panel", HudChromeStyle.flat_box(COLOR_PILL_BG, COLOR_PILL_BORDER, 11, 1, 4.0, 4.0))
	HudChromeStyle.style_primary(_play_button, 8, 0.0, 0.0)
	_play_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for button in _rates:
		_style_speed_button(button)


# @AI:FN <=_style_pill ; toggle button: pressed state is the active speed tint
func _style_speed_button(button: Button) -> void:
	var blank := Color(0.0, 0.0, 0.0, 0.0)
	button.add_theme_stylebox_override(&"normal", HudChromeStyle.flat_box(blank, blank, HudChromeStyle.RADIUS_SMALL, 0, 8.0, 4.0))
	button.add_theme_stylebox_override(&"hover", HudChromeStyle.flat_box(Color(1.0, 1.0, 1.0, 0.06), blank, HudChromeStyle.RADIUS_SMALL, 0, 8.0, 4.0))
	button.add_theme_stylebox_override(&"pressed", HudChromeStyle.flat_box(COLOR_SPEED_ACTIVE_BG, blank, HudChromeStyle.RADIUS_SMALL, 0, 8.0, 4.0))
	button.add_theme_stylebox_override(&"hover_pressed", HudChromeStyle.flat_box(COLOR_SPEED_ACTIVE_BG, blank, HudChromeStyle.RADIUS_SMALL, 0, 8.0, 4.0))
	button.add_theme_stylebox_override(&"disabled", HudChromeStyle.flat_box(blank, blank, HudChromeStyle.RADIUS_SMALL, 0, 8.0, 4.0))
	button.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	button.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_MUTED)
	button.add_theme_color_override(&"font_hover_color", HudChromeStyle.COLOR_TEXT)
	button.add_theme_color_override(&"font_pressed_color", HudChromeStyle.COLOR_ACCENT)
	button.add_theme_color_override(&"font_hover_pressed_color", HudChromeStyle.COLOR_ACCENT_HOVER)
	button.add_theme_color_override(&"font_focus_color", HudChromeStyle.COLOR_MUTED)
	button.add_theme_font_size_override(&"font_size", 14)
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


# @AI:FN <=_apply_style ; hide toggle uses the same ghost skin as the header buttons
func _style_hide_button() -> void:
	HudChromeStyle.style_ghost(hide_button, HudChromeStyle.RADIUS_SMALL, 10.0, 4.0)
	hide_button.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_TEXT_SOFT)
	hide_button.add_theme_color_override(&"font_hover_color", HudChromeStyle.COLOR_TEXT)
	hide_button.add_theme_color_override(&"font_pressed_color", HudChromeStyle.COLOR_ACCENT)
	hide_button.add_theme_color_override(&"font_hover_pressed_color", HudChromeStyle.COLOR_ACCENT_HOVER)
	hide_button.add_theme_font_size_override(&"font_size", 14)


# @AI:FN <=_apply_style ; flatten the legacy perf pill into plain header text
func _style_perf_readout() -> void:
	perf_readout.add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
	var label := perf_readout.get_node_or_null("%Label") as Label
	if label != null:
		label.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_DIM)
		label.add_theme_font_size_override(&"font_size", 13)


# @AI:FN <=_apply_style ; one pixel rule inserted right before the anchor button
func _insert_divider(group: HBoxContainer, before: Control) -> void:
	var line := HudChromeStyle.divider(true, HudChromeStyle.COLOR_BORDER)
	group.add_child(line)
	group.move_child(line, before.get_index())


# @AI:FN <=_apply_style ; dark floating panel shared by the files and settings popups
func _style_popup(popup: PopupPanel) -> void:
	popup.add_theme_stylebox_override(&"panel", HudChromeStyle.flat_box(HudChromeStyle.COLOR_PANEL, HudChromeStyle.COLOR_BORDER, 12, 1, 12.0, 12.0))


# @AI:FN <=_apply_style ; check box text on the dark popup
func _style_check(check: CheckBox) -> void:
	check.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_TEXT_SOFT)
	check.add_theme_color_override(&"font_hover_color", HudChromeStyle.COLOR_TEXT)
	check.add_theme_color_override(&"font_pressed_color", HudChromeStyle.COLOR_TEXT)
	check.add_theme_color_override(&"font_hover_pressed_color", HudChromeStyle.COLOR_TEXT)
	check.add_theme_color_override(&"font_focus_color", HudChromeStyle.COLOR_TEXT)
	check.add_theme_font_size_override(&"font_size", 14)
	check.focus_mode = Control.FOCUS_NONE
	check.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


# @AI:FN <=_apply_style ; plain popup action button in the header tile skin
func _style_popup_button(button: Button) -> void:
	HudChromeStyle.style_tile(button, HudChromeStyle.RADIUS_SMALL, 12.0, 5.0)
	button.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_TEXT_SOFT)
	button.add_theme_color_override(&"font_hover_color", HudChromeStyle.COLOR_TEXT)
	button.add_theme_color_override(&"font_pressed_color", HudChromeStyle.COLOR_ACCENT)
	button.add_theme_color_override(&"font_hover_pressed_color", HudChromeStyle.COLOR_ACCENT_HOVER)
	button.add_theme_color_override(&"font_disabled_color", HudChromeStyle.COLOR_DIM)
	button.add_theme_font_size_override(&"font_size", 14)


# @AI:BLOCK tags=playback,pill,speed
# @AI:FN <=_ready, _on_play_pressed, _on_speed_pressed ; icon and active speed tint, no emit
func _sync_playback(paused: bool) -> void:
	_paused = paused
	HudChromeStyle.set_button_icon(_play_button, "play" if paused else "pause", 18, HudChromeStyle.COLOR_ON_ACCENT)
	_play_button.tooltip_text = "继续交通模拟" if paused else "暂停交通模拟"
	for i in _rates.size():
		_rates[i].set_pressed_no_signal(is_equal_approx(RATES[i], _speed))


# @AI:FN <=play button ; running -> pause at 0.0, paused -> resume at the last rate
func _on_play_pressed() -> void:
	var resume := _paused
	_sync_playback(not resume)
	HudSessionBus.speed_requested.emit(_speed if resume else 0.0)


# @AI:FN <=speed buttons ; pick a rate and resume when paused
func _on_speed_pressed(rate: float) -> void:
	_speed = rate
	_sync_playback(false)
	HudSessionBus.speed_requested.emit(rate)


# @AI:BLOCK tags=wiring,bus,history,popup
# @AI:FN <=_ready ; wire header buttons, popups and the session bus mirrors
func _wire_top() -> void:
	_files_button.pressed.connect(_open_popup.bind(_files, _files_button))
	_settings_button.pressed.connect(_open_popup.bind(_settings, _settings_button))
	_files.popup_hide.connect(_abort_confirms)
	_files.popup_hide.connect(_release_popup_focus)
	_settings.popup_hide.connect(_release_popup_focus)
	_undo_button.pressed.connect(func() -> void: HudSessionBus.undo_requested.emit())
	_redo_button.pressed.connect(func() -> void: HudSessionBus.redo_requested.emit())
	_play_button.pressed.connect(_on_play_pressed)
	for i in _rates.size():
		_rates[i].pressed.connect(_on_speed_pressed.bind(RATES[i]))
	_auto_pause.toggled.connect(_on_auto_pause_toggled)
	HudSessionBus.history_state_changed.connect(_on_history_state_changed)
	HudSessionBus.status_visible_changed.connect(_on_status_visible_changed)


# @AI:FN <=FilesButton, SettingsButton ; drop the panel under the anchor button
func _open_popup(popup: PopupPanel, anchor: Button) -> void:
	if popup.visible:
		popup.hide()
		return
	if popup == _files:
		_save_option.ensure_current_is_visible.call_deferred()
	popup.reset_size()
	var origin := Vector2(anchor.global_position.x, get_global_rect().end.y + 8.0)
	var available := get_viewport_rect().size - Vector2(popup.size)
	popup.popup(Rect2i(Vector2i(origin.clamp(Vector2.ZERO, (available - Vector2(12, 12)).max(Vector2.ZERO))), popup.size))


# @AI:FN <=Files/Settings popup_hide ; hidden fields must not keep text focus or key filters alive
func _release_popup_focus() -> void:
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		focus.release_focus()


# @AI:FN <=HudSessionBus.history_state_changed ; the history stacks own the button state
func _on_history_state_changed(can_undo: bool, can_redo: bool) -> void:
	_undo_button.disabled = not can_undo
	_redo_button.disabled = not can_redo


# @AI:FN <=auto pause check ; the data layer owns the flag
func _on_auto_pause_toggled(on: bool) -> void:
	HudSessionBus.auto_pause_changed.emit(on)


# @AI:BLOCK tags=settings,display,window,scale,status,help
# @AI:FN <=_ready ; resolution presets, ui zoom row and the status check mirror
func _add_choice(row: Container, caption: String, handler: Callable) -> void:
	var button := Button.new()
	button.text = caption
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(88, 34)
	HudChromeStyle.style_toggle_tile(button, 7, 5, 5)
	button.pressed.connect(handler.bind(row.get_child_count()))
	row.add_child(button)


func _sync_choice(row: Container, selected: int) -> void:
	for i in row.get_child_count():
		(row.get_child(i) as Button).set_pressed_no_signal(i == selected)


func _wire_display() -> void:
	for preset in WINDOW_PRESETS:
		_add_choice(_resolution_option, "%d×%d" % [preset.x, preset.y], _on_resolution_selected)
	_add_choice(_resolution_option, "全屏", _on_resolution_selected)
	sync_resolution()
	for percent in HudStyle.UI_SCALE_OPTIONS:
		_add_choice(_ui_scale_option, "%d%%" % int(percent), _on_ui_scale_selected)
	set_ui_scale_percent(HudStyle.UI_SCALE_PERCENT_DEFAULT)
	_status_check.toggled.connect(_on_status_check_toggled)
	_help_toggle.pressed.connect(_on_help_toggled)


# @AI:FN <=_ready ; reset layout and the destructive clear flow
func _wire_actions() -> void:
	_reset_button.pressed.connect(func() -> void: HudSessionBus.layout_reset_requested.emit())
	# @AI:VAR clear: destructive, reuses the countdown + yes/no flow of the save delete button
	_clear_button.confirmed.connect(func() -> void: HudSessionBus.clear_requested.emit())


# @AI:FN <=ui scale dropdown ; the shell rescales the canvas, it owns the zoom percent
func _on_ui_scale_selected(index: int) -> void:
	if index < 0 or index >= HudStyle.UI_SCALE_OPTIONS.size():
		return
	_settings.hide()
	ui_scale_requested.emit(HudStyle.UI_SCALE_OPTIONS[index])


# @AI:FN <=hud.gd:_apply_ui_scale_percent ; mirror the zoom row without triggering a change
func set_ui_scale_percent(percent: float) -> void:
	if _ui_scale_option == null:
		return
	var clamped := clampf(percent, HudStyle.UI_SCALE_OPTIONS[0], HudStyle.UI_SCALE_OPTIONS[HudStyle.UI_SCALE_OPTIONS.size() - 1])
	var best := 0
	for i in HudStyle.UI_SCALE_OPTIONS.size():
		if absf(HudStyle.UI_SCALE_OPTIONS[i] - clamped) < absf(HudStyle.UI_SCALE_OPTIONS[best] - clamped):
			best = i
	_sync_choice(_ui_scale_option, best)


# @AI:FN <=resolution dropdown ; resize + centre, the last entry is full screen
func _on_resolution_selected(index: int) -> void:
	_settings.hide()
	var window := get_window()
	if index >= WINDOW_PRESETS.size():
		window.mode = Window.MODE_FULLSCREEN
		sync_resolution()
		return
	if window.mode != Window.MODE_WINDOWED:
		window.mode = Window.MODE_WINDOWED
	var target := WINDOW_PRESETS[index]
	DisplayServer.window_set_size(target)
	var screen := DisplayServer.screen_get_size()
	DisplayServer.window_set_position((screen - target) / 2)
	sync_resolution()


# @AI:FN <=_wire_display, window size_changed ; mirror the live window size
func sync_resolution() -> void:
	if _resolution_option == null:
		return
	if get_window().mode == Window.MODE_FULLSCREEN:
		_sync_choice(_resolution_option, WINDOW_FULLSCREEN_INDEX)
		return
	var window_size := DisplayServer.window_get_size()
	for i in WINDOW_PRESETS.size():
		var preset := WINDOW_PRESETS[i]
		if absi(window_size.x - preset.x) <= WINDOW_MATCH_TOLERANCE and absi(window_size.y - preset.y) <= WINDOW_MATCH_TOLERANCE:
			_sync_choice(_resolution_option, i)
			return
	_sync_choice(_resolution_option, -1)


# @AI:FN <=status check ; emit the intent, then ask the shell to persist the layout
func _on_status_check_toggled(on: bool) -> void:
	if _is_syncing:
		return
	HudSessionBus.status_visible_changed.emit(on)
	persist_layout_requested.emit()


# @AI:FN <=HudSessionBus.status_visible_changed ; mirror the check, persistence stays in the shell
func _on_status_visible_changed(on: bool) -> void:
	_is_syncing = true
	_status_check.set_pressed_no_signal(on)
	_is_syncing = false


# @AI:FN <=help toggle ; fold the shortcut cheatsheet in and out
func _on_help_toggled() -> void:
	_help_box.visible = _help_toggle.button_pressed
	HudChromeStyle.set_button_icon(_help_toggle, "down" if _help_box.visible else "right", 16, HudChromeStyle.COLOR_MUTED)
	_settings.reset_size.call_deferred()


# @AI:BLOCK tags=save.slot,storage
# @AI:FN <=_ready ; adopt the scene slot block, then wire its confirm flows
func _wire_save() -> void:
	# @AI:VAR save/overwrite: plain save commits at once, overwrite asks for the confirm flow
	_save_action.confirmed.connect(_on_save_pressed)
	_save_option.item_selected.connect(_on_save_option_selected)
	_save_load_button.pressed.connect(_on_load_pressed)
	# @AI:VAR delete: countdown then yes/no, the first click never deletes
	_save_delete.confirmed.connect(_on_slot_delete_pressed)
	for action: SaveConfirmButton in [_save_action, _save_delete, _clear_button]:
		action.confirming.connect(_cancel_other_actions.bind(action))


func _cancel_other_actions(current: SaveConfirmButton) -> void:
	for action: SaveConfirmButton in [_save_action, _save_delete, _clear_button]:
		if action != current:
			action.abort()


# @AI:FN <=hud.gd:set_save_slots ; rebuild the dropdown and mirror the selected slot
func set_save_slots(slots: Array[SaveSlot], select_index: int = -1) -> void:
	_abort_confirms()
	_is_syncing = true
	_slots = slots
	_save_option.clear()
	_save_option.add_item("新建存档", HudChromeStyle.icon("plus", 18, HudChromeStyle.COLOR_TEXT_SOFT))
	for slot in _slots:
		_save_option.add_item(slot.name, HudChromeStyle.icon("road", 18, HudChromeStyle.COLOR_TEXT_SOFT))
		_save_option.set_item_tooltip(_save_option.item_count - 1, "档位 %d · %d 节点 %d 路段" % [slot.index, slot.node_count, slot.edge_count])
	_save_option.select(_slot_position(select_index))
	_is_syncing = false
	_on_save_option_selected(_slot_position(select_index))


# @AI:FN <=set_save_slots ; dropdown position of a slot id, 0 for the create entry
func _slot_position(slot_index: int) -> int:
	for i in _slots.size():
		if _slots[i].index == slot_index:
			return i + 1
	return 0


# @AI:FN <=_on_save_pressed, _on_load_pressed, _on_slot_delete_pressed, _refresh_save_buttons ; 0 = create entry
func _selected_slot_index() -> int:
	var selected := _save_option.get_selected_items()
	var position := selected[0] if not selected.is_empty() else 0
	if position <= 0 or position > _slots.size():
		return 0
	return _slots[position - 1].index


# @AI:FN <=_on_save_option_selected ; the picked slot row, null on the create entry
func _selected_slot() -> SaveSlot:
	var slot_index := _selected_slot_index()
	if slot_index <= 0:
		return null
	for slot in _slots:
		if slot.index == slot_index:
			return slot
	return null


# @AI:FN <=set_save_slots, _on_save_option_selected ; an existing slot swaps save to overwrite
func _refresh_save_buttons() -> void:
	if _save_action == null:
		return
	var has_slot := _selected_slot_index() > 0
	_save_action.set_action("覆盖存档" if has_slot else "保存", has_slot)
	_save_action.set_action_tooltip("覆盖选中的存档" if has_slot else "创建新存档")
	_save_load_button.disabled = not has_slot
	_save_delete.set_enabled(has_slot)
	if not has_slot:
		_abort_confirms()


# @AI:FN <=_save_action confirmed ; new slot commits at once, overwrite only after yes
func _on_save_pressed() -> void:
	if _is_syncing:
		return
	HudSessionBus.save_requested.emit(_selected_slot_index(), _save_name.text.strip_edges())


# @AI:FN <=load button ; main rebuilds graph + defaults + camera + gates
func _on_load_pressed() -> void:
	if _is_syncing:
		return
	var slot_index := _selected_slot_index()
	if slot_index > 0:
		_files.hide()
		HudSessionBus.load_requested.emit(slot_index)


# @AI:FN <=_save_delete confirmed ; main erases the section once the user pressed yes
func _on_slot_delete_pressed() -> void:
	if _is_syncing:
		return
	var slot_index := _selected_slot_index()
	if slot_index > 0:
		HudSessionBus.slot_delete_requested.emit(slot_index)


# @AI:FN <=set_save_slots, _on_save_option_selected, _refresh_save_buttons, files popup_hide ; drop pending confirms
func _abort_confirms() -> void:
	if _save_action != null:
		_save_action.abort()
	if _save_delete != null:
		_save_delete.abort()
	if _clear_button != null:
		_clear_button.abort()


# @AI:FN <=slot list ; switching slots aborts pending confirms and mirrors the base name
func _on_save_option_selected(_position: int) -> void:
	if _is_syncing:
		return
	_abort_confirms()
	var slot := _selected_slot()
	# @AI:WHY base name only: the date suffix is storage metadata, editing it back in would stack dates
	_save_name.text = slot.name.get_slice(SaveSlot.NAME_SEPARATOR, 0).strip_edges() if slot != null else ""
	_refresh_save_buttons()


func fit_width(width: float) -> void:
	_brand_road.visible = width >= 1250.0
	_brand_builder.visible = _brand_road.visible
	perf_readout.visible = width >= 1080.0
