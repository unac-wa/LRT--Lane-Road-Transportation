class_name SignalLaneRow
extends HBoxContainer

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=hud_signal_lane_row|extends=HBoxContainer|deps=scenes/hud/rows/signal_lane_row.tscn|callers=signal_page.gd|risk=1
#@ai:tags=hud,signal,lane,row,scene,mode,lamp,wait.area
signal mode_selected(mode: int)

# @AI:VAR row widgets, resolved from the row scene
@onready var title: Label = %Title
@onready var details: Label = %Details
@onready var lamp: Label = %Lamp
@onready var buttons: Array[Button] = [%Stop, %Go, %Wait]


func configure(walk: bool, can_wait: bool) -> void:
	%Wait.visible = can_wait
	if walk:
		%Stop.text = "等待"
		%Go.text = "过街"
	for mode in buttons.size():
		buttons[mode].pressed.connect(mode_selected.emit.bind(mode))


func accepts(mode: int) -> bool:
	return mode >= 0 and mode < buttons.size() and buttons[mode].visible


func show_mode(mode: int) -> void:
	if not accepts(mode):
		mode = SignalPlan.Mode.STOP
	for i in buttons.size():
		buttons[i].set_pressed_no_signal(i == mode)
