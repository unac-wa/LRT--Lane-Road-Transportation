class_name HudFooterBar
extends HudBlock

const ReadoutData = preload("res://scripts/game/app/model/build_readout_data.gd")

# Show actual network metrics in place of a static, camera-independent scale.
@onready var _label: Label = %InfoLabel
@onready var _stats: Label = %Stats
@onready var _tab_hint: Label = $Bar/HideHint/HideLabel


func build() -> void:
	HudSessionBus.info_changed.connect(_on_info)
	HudSessionBus.stats_changed.connect(_on_stats)
	_stats.add_theme_color_override(&"font_color", HudChromeStyle.COLOR_MUTED)
	_stats.mouse_filter = Control.MOUSE_FILTER_PASS
	_label.mouse_filter = Control.MOUSE_FILTER_PASS
	HudSessionBus.status_visible_changed.connect(_on_visible)
	HudBuildBus.readout_changed.connect(_on_build_readout)
	HudBuildBus.readout_hidden.connect(_reset_tab_hint)


func _on_build_readout(_level: int, _caption: String, _marker: Vector2, guides: ReadoutData) -> void:
	_tab_hint.text = "切换尺寸" if guides.editing_dimensions else "隐藏界面"


func _reset_tab_hint() -> void:
	_tab_hint.text = "隐藏界面"


func _on_info(text: String) -> void:
	_label.text = text.replace("\n", "  ·  ")
	_label.tooltip_text = text


func _on_stats(text: String) -> void:
	_stats.text = text.get_slice("  |  ", 0).get_slice("  ·  ", 0)
	_stats.tooltip_text = text


func _on_visible(on: bool) -> void:
	visible = on
