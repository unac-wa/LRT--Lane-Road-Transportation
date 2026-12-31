class_name HudContextBar
extends PanelContainer

# The tool rail identifies the mode. Keep only the full-row edit handle switch.
@onready var _handles_switch: HudSwitch = %HandlesSwitch


func _ready() -> void:
	var panel := HudChromeStyle.panel_box()
	panel.content_margin_left = 16.0
	panel.content_margin_right = 16.0
	add_theme_stylebox_override(&"panel", panel)
	$Body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = _handles_switch.tooltip_text
	_handles_switch.set_on(true)
	_handles_switch.toggled.connect(HudSessionBus.handles_changed.emit)
	HudSessionBus.tool_state_changed.connect(_on_tool_state_changed)


func _on_tool_state_changed(tool: int) -> void:
	visible = tool == RoadHUD.Tool.SELECT


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_handles_switch.button_pressed = not _handles_switch.button_pressed
		accept_event()
