extends RefCounted
# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=community_frontage|deps=building_layout.gd,building_mesh.gd,building_record.gd,access_link.gd|callers=building_view.gd:Frontage|risk=4
#@ai:tags=community,frontage,wall,gate,panel,mesh,multimesh
# @AI:INVARIANT walls hug parcel boundary inside; gates break walls at links

const AccessLink = preload("res://scripts/building/access_link.gd")
const Layout = preload("res://scripts/building/building_layout.gd")
const Wall = preload("res://scripts/building/building_mesh.gd").WallFace

# @AI:VAR palette: CAP/bronze trim ; limit: panel mesh cache cap
const CAP := Color("#474747")
const BRONZE := Color("#856949")
const PANEL_MESH_LIMIT := 512

# @AI:VAR caches: shared material ; panel meshes keyed (length_mm, flags)
static var _material: StandardMaterial3D
static var _panel_meshes: Dictionary[Vector2i, ArrayMesh] = {}


# @AI:BLOCK tags=frontage.gate,frontage.panel,frontage.wing,multimesh
# @AI:WHY gates and panels share two SurfaceTool/MultiMesh passes -> few draw calls
# @AI:FN <=access_link.gd:AccessLink ; <=building_layout.gd:Shape
# Walls follow the inside of the parcel. Leave breaks at roads, walks and gates.
static func build(block: BlockRecord, obstacles: Array[PackedVector2Array], entries: Array[AccessLink]) -> Node3D:
	var site := Layout.Shape.new(block.boundary)
	var blockers: Array[Layout.Shape] = []
	for polygon: PackedVector2Array in obstacles:
		blockers.append(Layout.Shape.new(polygon))
	var court: bool = block.settings.profile == "chinese"
	var stone := _stone(court)
	var gate_surface := SurfaceTool.new()
	gate_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var node := Node3D.new()
	node.name = "Frontage"
	var count := 0
	var posts: Array[Post] = []
	# @AI:VAR fixed_obstacles: snapshot before gate envelopes append -> wings ignore gates
	var fixed_obstacles := blockers.duplicate()
	for link: AccessLink in entries:
		var path := link.path
		var from := Vector2(path[0].x, path[0].z)
		var to := Vector2(path[1].x, path[1].z)
		# @AI:WHY link shorter than 5 m -> not a real access point, skip gate
		if from.distance_to(to) < 5.0:
			continue
		var direction := from.direction_to(to)
		var along := -direction.orthogonal()
		var center := from + direction * 3.0
		var envelope := _strip(center, along, 6.3, 1.65)
		if not Layout._within(envelope, site, 0.1):
			continue
		var other: Array[Layout.Shape] = []
		# @AI:WHY drop link's own corridor blocker -> gate not rejected by its own path
		for blocker: Layout.Shape in blockers:
			if blocker.polygon != link.corridor:
				other.append(blocker)
		if not Layout._avoids(envelope, other, 0.05):
			continue
		_gate(Wall.new(gate_surface, center - along * 6.0, center + along * 6.0, true), stone, court)
		for side: float in [-1.0, 1.0]:
			posts.append(Post.new(center + along * side * 3.5, along * side))
		obstacles.append(envelope.polygon)
		blockers.append(envelope)
		count += 1
	node.set_meta("gates", count)
	var points := block.boundary
	var winding := Layout.Geometry.polygon_signed_area(points) > 0.0
	# @AI:VAR ends: open panel endpoints (toggle on duplicate) -> gate wing targets ; batches: panels grouped by segment length
	var ends: Dictionary[Vector2, Vector2] = {}
	var batches: Dictionary[float, PanelBatch] = {}
	for edge in points.size():
		var start := points[edge]
		var end := points[(edge + 1) % points.size()]
		var along := start.direction_to(end)
		var inward := along.orthogonal() * (-1.0 if winding else 1.0)
		var run := start.distance_to(end) - 2.0
		if run < 2.0:
			continue
		var spans := clampi(roundi(run / 4.5), 1, 160)
		var length := run / spans
		var basis := Basis(Vector3.UP, -along.angle())
		for i in spans:
			var a := start + along * (1.0 + i * length) + inward
			var b := a + along * length
			var envelope := _strip(a.lerp(b, 0.5), along, length * 0.5, 0.33)
			if not Layout._within(envelope, site, 0.1) or not Layout._avoids(envelope, blockers, 0.15):
				continue
			for point: Vector2 in [a, b]:
				var key := point.snapped(Vector2.ONE * 0.01)
				if ends.has(key):
					ends.erase(key)
				else:
					ends[key] = point
			if not batches.has(length):
				batches[length] = PanelBatch.new(length)
			batches[length].transforms.append(Transform3D(basis, Vector3(a.x, 0.0, a.y)))
	var gate_drawn := count > 0
	# @AI:WHY gate wings extend outward to nearest free wall endpoint -> no dangling wall ends
	for post: Post in posts:
		var start := post.point
		var finish := Vector2.INF
		var distance := 8.0
		for point: Vector2 in ends.values():
			var span := start.distance_to(point)
			if span < distance and span > 0.1 and start.direction_to(point).dot(post.out) > 0.35:
				finish = point
				distance = span
		if not finish.is_finite():
			continue
		var wing := _strip(start.lerp(finish, 0.5), start.direction_to(finish), distance * 0.5, 0.32)
		if Layout._within(wing, site, 0.05) and Layout._avoids(wing, fixed_obstacles, 0.05):
			var face := Wall.new(gate_surface, start, finish, true)
			_box(face, Rect2(0, 0, distance, 2.25), 0.22, stone)
			_box(face, Rect2(0, 2.25, distance, 0.14), 0.29, CAP)
			obstacles.append(wing.polygon)
			gate_drawn = true
	if gate_drawn:
		gate_surface.set_material(_get_material())
		var gates_node := MeshInstance3D.new()
		gates_node.name = "Gates"
		gates_node.mesh = gate_surface.commit()
		node.add_child(gates_node)
	# @AI:WHY one MultiMesh per segment length -> panel mesh cached and instanced
	for batch: PanelBatch in batches.values():
		var transforms := batch.transforms
		var mesh := _panel_mesh(batch.length, stone, winding, court)
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = mesh
		multimesh.instance_count = transforms.size()
		for index in transforms.size():
			multimesh.set_instance_transform(index, transforms[index])
		var instance := MultiMeshInstance3D.new()
		instance.name = "Panels"
		instance.multimesh = multimesh
		instance.material_override = _get_material()
		node.add_child(instance)
	return node


# @AI:WHY chinese court uses warm pale stone -> distinct profile look
static func _stone(court: bool) -> Color:
	return Color("#e1dacc") if court else Color("#afaba3")


# @AI:BLOCK tags=frontage.panel,panel.cache,wall.face
# @AI:WHY cache keyed (length_mm, winding/court flags) -> identical panels shared across blocks
static func _panel_mesh(length: float, stone: Color, winding: bool, court: bool) -> ArrayMesh:
	var flags := (1 if winding else 0) | (2 if court else 0)
	var key := Vector2i(roundi(length * 1000.0), flags)
	if _panel_meshes.has(key):
		return _panel_meshes[key]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var wall := Wall.new(surface, Vector2.ZERO, Vector2(length, 0.0), winding)
	_box(wall, Rect2(0, 0, length, 0.48), 0.18, stone)
	_box(wall, Rect2(0, 0.48, 0.36, 1.5), 0.24, stone)
	_box(wall, Rect2(-0.04, 1.98, 0.44, 0.12), 0.29, CAP)
	_box(wall, Rect2(0.36, 1.68, length - 0.36, 0.09), 0.06, CAP)
	for j in 10:
		var x := 0.36 + (length - 0.36) * (j + 0.5) / 10.0
		_box(wall, Rect2(x - 0.035, 0.48, 0.07, 1.2), 0.035, CAP)
	surface.set_material(_get_material())
	var mesh := surface.commit()
	_panel_meshes[key] = mesh
	if _panel_meshes.size() > PANEL_MESH_LIMIT:
		_panel_meshes.erase(_panel_meshes.keys()[0])
	return mesh


# @AI:WHY shared vertex-color material -> one material for all frontage meshes
static func _get_material() -> StandardMaterial3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.vertex_color_use_as_albedo = true
		_material.vertex_color_is_srgb = true
	return _material


# @AI:INVARIANT rectangle centered on center, half extents along/depth
static func _strip(center: Vector2, along: Vector2, half_length: float, half_depth: float) -> Layout.Shape:
	var side := along * half_length
	var depth := along.orthogonal() * half_depth
	return Layout.Shape.new(PackedVector2Array([center - side - depth, center + side - depth,
		center + side + depth, center - side + depth]))


# @AI:WHY 4 m clear opening aligned with real pedestrian link -> readable building entry
static func _gate(wall: Wall, stone: Color, court: bool) -> void:
	# A four metre clear opening, aligned with the actual pedestrian link.
	for x: float in [2.5, 8.0]:
		_box(wall, Rect2(x, 0, 1.5, 4.25), 0.75, stone)
		_box(wall, Rect2(x - 0.12, 0, 1.74, 0.55), 0.86, CAP)
		for i in 5:
			_box(wall, Rect2(x + 0.3 + i * 0.2, 0.55, 0.085, 3.7), 0.8, BRONZE)
	_box(wall, Rect2(1.25, 4.25, 9.5, 0.6), 1.1, BRONZE)
	_box(wall, Rect2(0, 4.85, 12.0, 0.26), 1.55, CAP)
	if court:
		_box(wall, Rect2(0.7, 5.11, 10.6, 0.38), 1.16, CAP)
		_box(wall, Rect2(1.3, 5.49, 9.4, 0.33), 0.65, CAP)


# @AI:WHY front/back faces with projected sides -> solid block without culling holes
static func _box(face: Wall, rect: Rect2, depth: float, color: Color) -> void:
	face.project(rect, -depth, depth, color)
	face.panel(rect, -depth, color, -face.normal)


# @AI:SCHEMA Post: point:Vector2 ; out:Vector2
class Post extends RefCounted:
	var point: Vector2
	var out: Vector2

	func _init(post_point: Vector2, post_out: Vector2) -> void:
		point = post_point
		out = post_out


# @AI:SCHEMA PanelBatch: length:float ; transforms:Array[Transform3D]
class PanelBatch extends RefCounted:
	var length: float
	var transforms: Array[Transform3D] = []

	func _init(batch_length: float) -> void:
		length = batch_length
