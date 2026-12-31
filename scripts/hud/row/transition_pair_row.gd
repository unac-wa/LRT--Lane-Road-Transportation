class_name TransitionPairRow
extends HBoxContainer

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=hud_transition_pair_row|extends=HBoxContainer|deps=scenes/hud/rows/transition_pair_row.tscn|callers=junction_page.gd|risk=1
#@ai:tags=hud,transition.median,pairing,row,scene

# @AI:VAR row widgets, resolved from the row scene
@onready var title: Label = %Title
@onready var option: OptionButton = %Option


func _ready() -> void:
	HudChromeStyle.style_option(option)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	gui_input.connect(_on_row_input)


func _on_row_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		accept_event()
		option.show_popup()
