extends Node

const StationPanel := preload("res://scripts/hud/inspector/station_panel.gd")

var _edge := RoadEdge.new()
var _actions: Array[StringName] = []
var _failures := 0


func _ready() -> void:
	var panel := StationPanel.new()
	add_child(panel)
	_edge.lane_group = LaneGroup.make_default()
	HudSurfaceBus.station_action.connect(_on_action)
	_publish()
	panel._tabs[StationPanel.Mode.LOCAL].pressed.emit()
	panel._lane_action.item_selected.emit(1)
	HudSurfaceBus.station_range_picked.emit(2, 10.0, 30.0)
	_check(panel._draft.start == 10.0 and panel._draft.end == 30.0, "local selection receives world stations")
	_check(panel._draft.taper_in > 0.0 and panel._draft.taper_out > 0.0, "new lane has two default tapers")
	panel._section.width_committed.emit(3.7)
	_check(_edge.lane_edits.is_empty(), "width preview leaves the model untouched until save")
	panel._save_button.pressed.emit()
	_check(_actions.has(&"lane_edit_upsert") and _edge.lane_edits.size() == 1, "local edit saves through HUD bus")
	_check(not panel._delete_button.disabled, "saved local edit remains selected")
	panel._delete_button.pressed.emit()
	_check(_edge.lane_edits.is_empty(), "selected local edit can be deleted")

	panel._tabs[StationPanel.Mode.STOP].pressed.emit()
	HudSurfaceBus.station_range_picked.emit(2, 45.0, 59.0)
	_check(float(panel._draft.taper_in) + float(panel._draft.taper_out) < 14.0, "short stop fits default tapers")
	_check(panel._direction.selected == 1, "forward lane direction is B to A")
	panel._bay.toggled.emit(false)
	_check(not panel._platform.visible, "roadside mode hides independent platform")
	panel._save_button.pressed.emit()
	_check(_edge.bus_stops.size() == 1 and not bool(_edge.bus_stops.front().bay), "roadside stop saves through HUD bus")
	panel._trial_button.pressed.emit()
	_check(_actions.has(&"bus_stop_trial"), "saved bus stop requests a trial")
	HudSurfaceBus.station_state.emit(-1, null, -1, 0.0, 0.0, 0.0)
	_check(not panel.visible and panel._mode == StationPanel.Mode.WHOLE, "deselection restores whole-road mode")
	print("Station HUD: ALL PASS" if _failures == 0 else "Station HUD: %d FAILURES" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)


func _publish() -> void:
	HudSurfaceBus.station_state.emit(2, _edge, 0, 100.0, 5.0, 5.0)


func _on_action(action: StringName, data: Dictionary) -> void:
	_actions.append(action)
	if action == &"bus_stop_trial":
		return
	var stop := action == &"bus_stop_upsert"
	var remove := action == &"lane_edit_remove"
	var error := RoadEdge.Stations.edit(_edge, data, stop, remove, 5.0, 95.0)
	_check(error.is_empty(), error)
	if error.is_empty():
		_publish()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)
