extends SceneTree

const ROOT := "res://models/streets/"
const MATERIAL := ROOT + "coating.res"


func _init() -> void:
	var groups := OS.get_cmdline_user_args()
	if groups.is_empty():
		groups = PackedStringArray(["lamps", "furniture", "signals", "signs", "wait_board", "sedan"])
	# Partial mesh rebuilds reuse the shared coating without rewriting other assets.
	if groups.size() > 1 or not ResourceLoader.exists(MATERIAL):
		var coating := ShaderMaterial.new()
		coating.shader = load(ROOT + "paint.gdshader")
		var tile := Image.load_from_file(ROOT + "source/" + groups[0] + "/05_coating.png")
		if tile == null:
			quit(1)
			return
		tile.generate_mipmaps()
		coating.set_shader_parameter("coating", ImageTexture.create_from_image(tile))
		if ResourceSaver.save(coating, MATERIAL, ResourceSaver.FLAG_COMPRESS) != OK:
			quit(1)
			return
	var material := load(MATERIAL) as ShaderMaterial
	if material == null:
		quit(1)
		return
	for group in groups:
		var dir := ROOT + "source/" + group + "/"
		var count := 0
		for file in DirAccess.get_files_at(dir):
			if file.ends_with(".mesh.json"):
				if not _bake(dir + file, file.trim_suffix(".mesh.json"), material):
					quit(1)
					return
				count += 1
		if count == 0:
			quit(1)
			return
	quit()


func _bake(path: String, id: String, material: ShaderMaterial) -> bool:
	var data: Array = JSON.parse_string(FileAccess.get_file_as_string(path))
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uv := PackedVector2Array()
	var params := PackedVector2Array()
	for row: Array in data[0]:
		points.append(Vector3(row[0], row[1], row[2]))
		normals.append(Vector3(row[3], row[4], row[5]))
		uv.append(Vector2(row[6], row[7]))
		colors.append(Color(row[8], row[9], row[10], row[11]))
		params.append(Vector2(row[12], row[13]))
	var indices := PackedInt32Array(data[1])
	if indices.is_empty() or indices.size() % 3 != 0:
		return false
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = params
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	var lods := {}
	if data.size() > 2:
		var reduced := PackedInt32Array(data[2])
		if reduced.is_empty() or reduced.size() % 3 != 0 or reduced.size() >= indices.size():
			return false
		lods[0.002 if id == "sedan" else 0.02] = reduced
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods)
	if id == "signal_wait":
		var messages := Image.load_from_file(ROOT + "source/wait_board/05_text.png")
		if messages == null:
			return false
		messages.convert(Image.FORMAT_R8)
		messages.generate_mipmaps()
		var board := ShaderMaterial.new()
		board.shader = load(ROOT + "signal_wait.gdshader")
		board.set_shader_parameter("coating", material.get_shader_parameter("coating"))
		board.set_shader_parameter("messages", ImageTexture.create_from_image(messages))
		material = board
	if id in ["street_sign", "street_plate"]:
		# Preserve the full-resolution originals, ship mipmapped faces for road-scale use.
		for variant in (4 if id == "street_plate" else 1):
			var suffix := str(variant) if variant > 0 else ""
			var face := Image.load_from_file(ROOT + "source/signs/sign" + suffix + ".png")
			if face == null:
				return false
			face.resize(1024, 512, Image.INTERPOLATE_LANCZOS)
			face.generate_mipmaps()
			var sign := material.duplicate() as ShaderMaterial
			sign.set_shader_parameter("lettering", ImageTexture.create_from_image(face))
			mesh.surface_set_material(0, sign)
			if ResourceSaver.save(mesh, ROOT + id + suffix + ".res", ResourceSaver.FLAG_COMPRESS) != OK:
				return false
		return true
	mesh.surface_set_material(0, material)
	print(id, " triangles=", indices.size() / 3, " bounds=", mesh.get_aabb())
	return ResourceSaver.save(mesh, ROOT + id + ".res", ResourceSaver.FLAG_COMPRESS) == OK

