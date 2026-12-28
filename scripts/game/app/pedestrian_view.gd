extends Node3D

# A fixed set of shared batches: every pedestrian contributes one instance to each.
# Motion is a function of travelled distance, so pausing never advances the pose.
const PARTS := 6
const STEP_LENGTH := 1.45
const SKIN := [Color(0.80, 0.59, 0.45), Color(0.64, 0.43, 0.31), Color(0.46, 0.29, 0.20), Color(0.88, 0.69, 0.56)]
const TOPS := [Color(0.22, 0.29, 0.37), Color(0.47, 0.29, 0.25), Color(0.62, 0.62, 0.56), Color(0.27, 0.36, 0.31), Color(0.37, 0.32, 0.43)]
const TROUSERS := [Color(0.15, 0.17, 0.20), Color(0.22, 0.25, 0.30), Color(0.38, 0.36, 0.32)]

var _batches: Array[MultiMesh] = []
var _capacity := 0

func _ensure_batches() -> void:
	if not _batches.is_empty():
		return
	for part in PARTS:
		var mesh: PrimitiveMesh
		if part == 0:
			var head := SphereMesh.new()
			head.radius = 0.5
			head.height = 1.0
			head.radial_segments = 8
			head.rings = 4
			mesh = head
		else:
			var box := BoxMesh.new()
			box.size = Vector3.ONE
			mesh = box
		var material := StandardMaterial3D.new()
		material.vertex_color_use_as_albedo = true
		material.roughness = 0.9
		mesh.material = material
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.use_colors = true
		batch.mesh = mesh
		var node := MultiMeshInstance3D.new()
		node.name = ["Heads", "Torsos", "LeftArms", "RightArms", "LeftLegs", "RightLegs"][part]
		node.multimesh = batch
		add_child(node)
		_batches.append(batch)

func sync(store: PedestrianStore) -> void:
	if store == null or store.count() == 0:
		_hide_all()
		return
	_ensure_batches()
	var positions := store.position
	var directions := store.direction
	var strides := store.stride
	var rows := mini(store._alive.size(), mini(positions.size(), mini(directions.size(), strides.size())))
	var live := store.count()
	if live > _capacity:
		_capacity = maxi(live, maxi(16, _capacity * 2))
		for batch in _batches:
			batch.instance_count = _capacity
	var used := 0
	for id in rows:
		if store._alive[id] == 0:
			continue
		var forward := Vector3(directions[id].x, 0.0, directions[id].z).normalized()
		if forward.length_squared() < 0.5:
			forward = Vector3.FORWARD
		var right := Vector3.UP.cross(forward).normalized()
		var facing := Basis(right, Vector3.UP, forward)
		var height := 0.94 + float((id * 17) % 13) * 0.01
		var root := Transform3D(facing.scaled_local(Vector3.ONE * height), positions[id])
		var swing := sin(strides[id] * TAU / STEP_LENGTH) * 0.46
		var skin: Color = SKIN[id % SKIN.size()]
		var top: Color = TOPS[(id * 7 + 1) % TOPS.size()]
		var trousers: Color = TROUSERS[(id * 11) % TROUSERS.size()]
		_set_part(0, used, root, Vector3(0, 1.63, 0), Vector3(0.22, 0.25, 0.21), 0.0, skin)
		_set_part(1, used, root, Vector3(0, 1.22, 0), Vector3(0.38, 0.52, 0.22), 0.0, top)
		_set_limb(2, used, root, Vector3(-0.24, 1.45, 0), Vector3(0.12, 0.55, 0.13), swing, top)
		_set_limb(3, used, root, Vector3(0.24, 1.45, 0), Vector3(0.12, 0.55, 0.13), -swing, top)
		_set_limb(4, used, root, Vector3(-0.10, 0.96, 0), Vector3(0.16, 0.94, 0.18), -swing, trousers)
		_set_limb(5, used, root, Vector3(0.10, 0.96, 0), Vector3(0.16, 0.94, 0.18), swing, trousers)
		used += 1
	for batch in _batches:
		batch.visible_instance_count = used

func _set_part(part: int, index: int, root: Transform3D, offset: Vector3, size: Vector3, angle: float, color: Color) -> void:
	var rotation := Basis(Vector3.RIGHT, angle)
	var local := Transform3D(rotation.scaled_local(size), offset)
	_batches[part].set_instance_transform(index, root * local)
	_batches[part].set_instance_color(index, color)

func _set_limb(part: int, index: int, root: Transform3D, pivot: Vector3, size: Vector3, angle: float, color: Color) -> void:
	var rotation := Basis(Vector3.RIGHT, angle)
	var center := pivot + rotation * Vector3(0, -size.y * 0.5, 0)
	_set_part(part, index, root, center, size, angle, color)

func _hide_all() -> void:
	for batch in _batches:
		batch.visible_instance_count = 0

