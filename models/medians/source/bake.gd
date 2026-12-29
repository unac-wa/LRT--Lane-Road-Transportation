extends SceneTree

const ROOT := "res://models/medians/"
const Template := preload("res://models/medians/median_template.gd")


func _init() -> void:
	var ids := OS.get_cmdline_user_args()
	if ids.is_empty():
		ids = PackedStringArray(["urban", "urban_end", "urban_seam", "highway", "highway_end", "hedge", "shrub"])
	for id in ids:
		var data: Array = JSON.parse_string(FileAccess.get_file_as_string(ROOT + "source/" + id + ".json"))
		var mesh := Template.new()
		for p: Array in data[0]:
			mesh.points.append(Vector3(p[0], p[1], p[2]))
		mesh.indices = PackedInt32Array(data[1])
		for c: Array in data[2]:
			mesh.colors.append(Color(c[0], c[1], c[2]))
		if mesh.colors.is_empty() or mesh.colors.size() * 3 != mesh.indices.size():
			quit(1)
			return
		var err := ResourceSaver.save(mesh, ROOT + id + ".res", ResourceSaver.FLAG_COMPRESS)
		if err != OK:
			quit(err)
			return
		print(id, " triangles ", mesh.colors.size())
	quit()
