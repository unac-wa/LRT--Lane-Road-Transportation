extends Node

var failures := 0


func _ready() -> void:
	var editor = load("res://tests/editor_fixture.tscn").instantiate()
	editor.spawn_demo_network = false
	editor.log_enabled = false
	add_child(editor)
	await get_tree().process_frame
	await get_tree().process_frame
	var graph: RoadGraph = editor.graph
	var template := RoadEdge.new()
	RoadPreset.sidewalk().write_to(template)
	var a := graph.add_node(Vector3.ZERO)
	var b := graph.add_node(Vector3(40, 0, 0))
	var walk := graph.add_edge_from_template(a, b, template)
	var road := graph.add_edge(graph.add_node(Vector3(0, 0, 40)), graph.add_node(Vector3(40, 0, 40)))
	editor._selected_edge = walk
	editor._update_info()
	var hud: RoadHUD = editor.hud
	var panel = hud._surface_page
	_check(panel._header_title.text == "人行道" and panel._width_title.text == "步行宽度", "sidewalk labels")
	_check(is_equal_approx(panel._width_field.get_value(), 3.0) and panel._width_field.min_value < 3.0, "sidewalk width displayed and editable")
	panel._on_width_lock_changed(true)
	_check(panel._width_field.editable, "lane width lock does not prevent editing sidewalks")
	_check(not panel._road_controls.visible and not panel._advanced_controls.visible and not panel._width_lock.visible, "road controls hidden")
	hud.set_lanes(LaneGroup.new(), -1)
	_check(not panel._road_controls.visible, "lane refresh keeps controls hidden")
	_check(not hud._tab_bar._buttons[RoadHUD.Tab.MARKINGS].visible, "sidewalk markings hidden")
	editor._selected_edge = road
	editor._update_info()
	_check(panel._road_controls.visible and panel._advanced_controls.visible and panel._width_lock.visible, "road controls restored")
	_check(panel._width_field.min_value == HudStyle.WIDTH_MIN, "road width minimum restored")
	_check(not panel._width_field.editable, "road lane width lock restored")
	_check(hud._tab_bar._buttons[RoadHUD.Tab.MARKINGS].visible, "road markings restored")
	var facilities := hud._props_page
	facilities._on_kind_pressed(FacilitySettings.Kind.LAMP)
	facilities._on_pole_height_changed(6.0)
	facilities._on_facility_spacing_changed(16.0)
	facilities._on_facility_side_pressed(FacilitySettings.Side.RIGHT)
	facilities._on_facility_apply_requested()
	var override := graph.edges[road].get_prop_override()
	_check(override != null and override.lamps != null and override.lamps.spacing_m == 16.0, "lamp settings applied to road")
	editor._selected_edge = -1
	editor._selected_node = a
	editor._update_info()
	_check(not hud._tab_bar._buttons[RoadHUD.Tab.SIGNAL].visible, "sidewalk node signals hidden")
	# Finish the pending mesh work before tearing down the editor.
	var props: SidewalkPropBuilder = editor.get_node("%SidewalkPropBuilder")
	for frame in 600:
		await get_tree().process_frame
		if editor.builder.geometry_settled() and not props._dirty and not props._placing and props._pending_cells.is_empty():
			break
	_check(props._street_parts.has(road) and not props._street_parts.has(walk), "fixtures only on attached sidewalks")
	var lamps := 0
	if props._street_parts.has(road):
		for bucket: PropBucket in props._street_parts[road].buckets:
			if bucket.species == SidewalkPropBuilder.StreetProps.Model.LOCAL:
				lamps += bucket.instance_count()
				for i in bucket.instance_count():
					_check(bucket.transform_at(i).origin.z < 40.0, "right side only")
	_check(lamps == 3, "three lamps on the selected side, got %d" % lamps)
	print("sidewalk HUD: %d failures" % failures)
	get_tree().quit(1 if failures else 0)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)
