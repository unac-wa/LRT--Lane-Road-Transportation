extends Node3D

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.view|deps=building_mesh.gd,building_plan.gd,community_garden.gd,community_frontage.gd,building_access.gd,building_plan_state.gd,building_record.gd,block_record.gd,road_snapshot.gd,access_link.gd,block_settings.gd,community_spec.gd,wall_overrides.gd,geometry2d_util.gd|callers=building_tool.gd|risk=3
#@ai:tags=building,view,mesh,garden,guides,pick,frontage,instance,signature,cache
# @AI:INVARIANT only access links and preview walks render in _paths ; committed walks are main sidewalk edges
# @AI:INVARIANT guide and draft meshes are unshaded vertex-color geometry with shadows off

const Components = preload("res://scripts/building/building_mesh.gd")
const Plan = preload("res://scripts/building/building_plan.gd")
const Garden = preload("res://scripts/building/community_garden.gd")
const Frontage = preload("res://scripts/building/community_frontage.gd")
const Access = preload("res://scripts/building/building_access.gd")
const PlanState = preload("res://scripts/building/building_plan_state.gd")
const AccessLink = preload("res://scripts/building/access_link.gd")
const Community = preload("res://scripts/building/community_spec.gd")
const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")

# @AI:VAR guide colors: ACCENT active ; SELECTED focus ; OFFLINE no access ; PATH_Y walk plane height
const ACCENT := Color("#6adfd7")
const SELECTED := Color("#ffe196")
const OFFLINE := Color("#ff8754")
const PATH_Y := MeshContext.ROAD_Y


# @AI:SCHEMA Preview: lines:Array[PackedVector2Array] ; width:float
class Preview extends RefCounted:
	var lines: Array[PackedVector2Array] = []
	var width: float = 0.0


# @AI:SCHEMA Signature: footprint:PackedVector2Array ; entrance:Vector2 ; floors:int ; floor_height:float ; roof:BuildingRecord.Roof ; facade:BuildingRecord.Facade ; profile:String ; units:int ; overrides:WallOverrides
# @AI:WHY clone overrides on capture -> later record edits never mutate stored signature
class Signature extends RefCounted:
	var footprint: PackedVector2Array
	var entrance: Vector2
	var floors: int
	var floor_height: float
	var roof: BuildingRecord.Roof
	var facade: BuildingRecord.Facade
	var profile: String
	var units: int
	var overrides: WallOverrides

	func _init(row: BuildingRecord) -> void:
		footprint = row.footprint
		entrance = row.entrance
		floors = row.floors
		floor_height = row.floor_height
		roof = row.roof
		facade = row.facade
		profile = row.profile
		units = row.units
		overrides = row.overrides.clone()


	# @AI:WHY signature match skips mesh rebuild when nothing visual changed
	func matches(other: BuildingRecord) -> bool:
		if other == null:
			return false
		return footprint == other.footprint and entrance == other.entrance \
			and floors == other.floors and floor_height == other.floor_height \
			and roof == other.roof and facade == other.facade and profile == other.profile \
			and units == other.units and overrides.equals(other.overrides)


# @AI:SCHEMA InstanceEntry: node:MeshInstance3D ; signature:Signature ; triangles:TriangleMesh
# @AI:WHY triangles cached lazily -> picking BVH only built when a ray actually tests the mesh
class InstanceEntry extends RefCounted:
	var node: MeshInstance3D
	var signature: Signature
	var triangles: TriangleMesh = null


# @AI:SCHEMA GardenInputs: boundary ; settings:BlockSettings ; obstacles/walks:Array[PackedVector2Array] ; gates:Array[PackedVector3Array] ; corridors:Array[PackedVector2Array]
# @AI:WHY deep copy inputs -> Frontage mutates obstacle list yet cache must compare against original
# Frontage only reads the gate path and corridor, never the list of residents.
class GardenInputs extends RefCounted:
	var boundary: PackedVector2Array
	var settings: BlockSettings
	var obstacles: Array[PackedVector2Array]
	var walks: Array[PackedVector2Array]
	var gates: Array[PackedVector3Array] = []
	var corridors: Array[PackedVector2Array] = []

	func _init(block: BlockRecord, nearby: Array[PackedVector2Array],
			entries: Array[AccessLink], paths: Array[PackedVector2Array]) -> void:
		boundary = block.boundary.duplicate()
		settings = block.settings.clone()
		# Frontage appends gate envelopes to the working obstacle list.
		obstacles = nearby.duplicate(true)
		walks = paths.duplicate(true)
		for link: AccessLink in entries:
			gates.append(link.path.duplicate())
			corridors.append(link.corridor.duplicate())

	# @AI:INVARIANT true when block, gates, walks and obstacles equal cached snapshot
	func matches(block: BlockRecord, nearby: Array[PackedVector2Array],
			entries: Array[AccessLink], paths: Array[PackedVector2Array]) -> bool:
		if boundary != block.boundary or gates.size() != entries.size() or not settings.equals(block.settings):
			return false
		if obstacles != nearby or walks != paths:
			return false
		for i in entries.size():
			if gates[i] != entries[i].path or corridors[i] != entries[i].corridor:
				return false
		return true


# @AI:SCHEMA GardenCacheEntry: inputs:GardenInputs ; node:Node3D
class GardenCacheEntry extends RefCounted:
	var inputs: GardenInputs
	var node: Node3D


# @AI:SCHEMA GardenRequest: block:BlockRecord ; inputs/nearby/entries/paths ; frontage:Node3D=null
# @AI:WHY request record -> staggered build keeps needed data after sync loop ends
class GardenRequest extends RefCounted:
	var block: BlockRecord
	var inputs: GardenInputs
	var nearby: Array[PackedVector2Array]
	var entries: Array[AccessLink]
	var paths: Array[PackedVector2Array]
	var frontage: Node3D = null


# @AI:VAR view: _instances building meshes per id ; _gardens container ; _garden_cache per block id
var _instances: Dictionary[int, InstanceEntry] = {}
var _gardens := Node3D.new()
var _garden_cache: Dictionary[int, GardenCacheEntry] = {}
var _pending_gardens: Array[GardenRequest] = []
# @AI:VAR layers: _paths links/preview surface ; _guides highlights ; _draft footprint ghost ; _guide_material shared
var _paths := MeshInstance3D.new()
var _guides := MeshInstance3D.new()
var _draft := MeshInstance3D.new()
var _guide_material := StandardMaterial3D.new()


# @AI:WHY unshaded vertex-color material and shadows off -> guide lines read as UI overlay
# @AI:HAZARD set_process(false): stagger queue drives _process only when pending requests exist
func _ready() -> void:
	set_process(false)
	add_child(_gardens)
	_guide_material.vertex_color_use_as_albedo = true
	_guide_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	for layer: MeshInstance3D in [_paths, _guides, _draft]:
		layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(layer)
	_guides.material_override = _guide_material
	_draft.material_override = _guide_material


# @AI:BLOCK tags=view.sync,instance,garden.cache,preview
# @AI:WHY free orphan meshes, rebuild only on signature change, refresh walks/gardens when flagged
# @AI:FN <=building_access.gd:Result ; <=building_mesh.gd:build ; <=community_garden.gd:build
func sync(data: PlanState, access: Access.Result, paths_changed := true, roads: RoadSnapshot = null, preview: Preview = null, stagger := false) -> void:
	for id: int in _instances.keys():
		if not data.buildings.has(id):
			_instances[id].node.queue_free()
			_instances.erase(id)
	for row: BuildingRecord in data.buildings.values():
		if not _instances.has(row.id):
			var node := MeshInstance3D.new()
			node.name = "Building%d" % row.id
			add_child(node)
			var entry := InstanceEntry.new()
			entry.node = node
			_instances[row.id] = entry
		var item: InstanceEntry = _instances[row.id]
		if item.signature == null or not item.signature.matches(row):
			item.node.mesh = Components.build(row)
			item.triangles = null
			item.signature = Signature.new(row)
	if not paths_changed:
		return
	# @AI:VAR preview: uncommitted walk lines and width overriding committed walks
	var preview_lines: Array[PackedVector2Array] = []
	var preview_width: float = BlockSettings.DEFAULT_PATH_WIDTH
	if preview != null:
		preview_lines = preview.lines
		preview_width = preview.width
	_refresh_gardens(data, access, roads, preview_lines, stagger)
	# Only access links and uncommitted preview walks are drawn here; committed
	# walkways are main-program sidewalk road edges.
	var surface := SurfaceBuilder.new(SurfaceBuilder.SIDEWALK_UV_SCALE)
	for line: PackedVector2Array in preview_lines:
		for index in range(1, line.size()):
			var start := line[index - 1]
			var end := line[index]
			if start.is_equal_approx(end):
				continue
			var side := start.direction_to(end).orthogonal() * preview_width * 0.5
			surface.add_quad(_xyz(start - side, PATH_Y), _xyz(start + side, PATH_Y),
				_xyz(end + side, PATH_Y), _xyz(end - side, PATH_Y), Vector3.UP)
	for link: AccessLink in access.links:
		var p: PackedVector2Array = link.corridor
		var vertices := PackedVector3Array([_xyz(p[0], PATH_Y), _xyz(p[1], PATH_Y)])
		vertices.append_array(link.rim)
		var indices := Geometry2D.triangulate_polygon(p)
		for i in range(0, indices.size(), 3):
			var a := vertices[indices[i]]
			var b := vertices[indices[i + 1]]
			var c := vertices[indices[i + 2]]
			var normal := (c - a).cross(b - a).normalized()
			surface.add_tri(a, b, c, normal if normal.y > 0.0 else -normal)
	_paths.mesh = surface.build(ProceduralTextures.sidewalk_material()) if not surface.is_empty() else null


# @AI:BLOCK tags=garden.cache,garden.inputs,stagger
# @AI:WHY only preset-profile blocks own gardens ; inputs compared against cache to skip rebuild
# @AI:WHY nearby obstacles prefiltered by boundary AABB -> garden builder gets local set
func _refresh_gardens(data: PlanState, access: Access.Result, roads: RoadSnapshot, preview_lines: Array[PackedVector2Array], stagger: bool) -> void:
	_cancel_gardens()
	var blocks: Array[BlockRecord] = []
	for block: BlockRecord in data.blocks.values():
		if Community.has_preset(block.settings.profile):
			blocks.append(block)
	for id: int in _garden_cache.keys():
		if not data.blocks.has(id) or not Community.has_preset(data.blocks[id].settings.profile):
			_garden_cache[id].node.queue_free()
			_garden_cache.erase(id)
	if blocks.is_empty():
		return
	# @AI:VAR obstacles: building footprints + access corridors + road obstacles ; bounds parallel to obstacles
	var obstacles: Array[PackedVector2Array] = []
	for row: BuildingRecord in data.buildings.values():
		obstacles.append(row.footprint)
	# @AI:VAR entries_by_block: ENTRY links grouped by owner block id
	var entries_by_block: Dictionary[int, Array] = {}
	for link: AccessLink in access.links:
		obstacles.append(link.corridor)
		if link.kind == AccessLink.Kind.ENTRY:
			var owner := data.buildings[link.users[0]].block_id
			if not entries_by_block.has(owner):
				var group: Array[AccessLink] = []
				entries_by_block[owner] = group
			entries_by_block[owner].append(link)
	var bounds := Plan._bounds_for(obstacles)
	var road_shapes: Array[PackedVector2Array] = []
	if roads != null:
		road_shapes = roads.obstacles
	obstacles.append_array(road_shapes)
	if roads != null and roads.obstacle_bounds.size() == road_shapes.size():
		bounds.append_array(roads.obstacle_bounds)
	else:
		bounds.append_array(Plan._bounds_for(road_shapes))
	for block: BlockRecord in blocks:
		var box := Geometry.polygon_bounds(block.boundary)
		var nearby: Array[PackedVector2Array] = []
		for i in bounds.size():
			if bounds[i].intersects(box, true):
				nearby.append(obstacles[i])
		var entries: Array[AccessLink] = []
		if entries_by_block.has(block.id):
			entries = entries_by_block[block.id]
		var paths: Array[PackedVector2Array] = []
		if access.walks.has(block.id):
			paths.assign(access.walks[block.id])
		else:
			var snapshot: RoadSnapshot = roads if roads != null else RoadSnapshot.new()
			paths = Plan.Roads.block_paths(snapshot, block.sidewalk_edges, block.settings.path_width)
		if paths.is_empty() and not preview_lines.is_empty():
			paths = preview_lines
		var cached: GardenCacheEntry = _garden_cache.get(block.id, null)
		if cached != null and cached.inputs.matches(block, nearby, entries, paths):
			continue
		var request := GardenRequest.new()
		request.block = block
		request.inputs = GardenInputs.new(block, nearby, entries, paths)
		request.nearby = nearby
		request.entries = entries
		request.paths = paths
		if stagger:
			_pending_gardens.append(request)
			set_process(true)
		else:
			_build_frontage(request)
			_install_garden(request)


# @AI:WHY stagger one garden per frame: frontage first, install next frame -> hitch spread
# Keep the previous garden visible until both parts of its replacement exist.
func _process(_delta: float) -> void:
	if _pending_gardens.is_empty():
		set_process(false)
		return
	var request: GardenRequest = _pending_gardens.back()
	if request.frontage == null:
		_build_frontage(request)
	else:
		_install_garden(_pending_gardens.pop_back())
		set_process(not _pending_gardens.is_empty())


# @AI:WHY split frontage build from garden build to allow staggering both passes
func _build_frontage(request: GardenRequest) -> void:
	request.frontage = Frontage.build(request.block, request.nearby, request.entries)


# @AI:WHY replace cached garden node and attach its frontage ; old node freed via queue_free
func _install_garden(request: GardenRequest) -> void:
	var garden := Garden.build(request.block, request.nearby, request.paths)
	garden.add_child(request.frontage)
	var id: int = request.block.id
	if _garden_cache.has(id):
		_garden_cache[id].node.queue_free()
	_gardens.add_child(garden)
	var entry := GardenCacheEntry.new()
	entry.inputs = request.inputs
	entry.node = garden
	_garden_cache[id] = entry


# @AI:HAZARD free() not queue_free() on frontage: node was never added to tree
func _cancel_gardens() -> void:
	for request: GardenRequest in _pending_gardens:
		if request.frontage != null:
			request.frontage.free()
	_pending_gardens.clear()
	set_process(false)


# @AI:WHY release pending frontage nodes on scene teardown
func _exit_tree() -> void:
	_cancel_gardens()


# @AI:BLOCK tags=guides,outline,marker,selection
# @AI:WHY highlight block boundary, selected building outline/wall, offline doors ; preview_from marks new rows
# @AI:HAZARD roof offset adds roof_extension + 0.06 so outline floats above hip/parapet
func guides(data: PlanState, access: Access.Result, selected: int, block_id: int, wall: int,
		preview_from := -1) -> void:
	var st := _surface()
	var drawn := false
	for block: BlockRecord in data.blocks.values():
		var active: bool = block.id == block_id
		_outline(st, block.boundary, 0.11, 0.33 if active else 0.16, SELECTED if active else ACCENT)
		drawn = true
	for row: BuildingRecord in data.buildings.values():
		var roof: float = row.floors * row.floor_height + Components.roof_extension(row) + 0.06
		var points: PackedVector2Array = row.footprint
		if row.id == selected or (preview_from >= 0 and row.id >= preview_from):
			_outline(st, points, roof, 0.2, SELECTED if row.id == selected else ACCENT)
			drawn = true
		if row.id == selected:
			_strip(st, points[wall], points[(wall + 1) % points.size()], roof + 0.04, 0.55, OFFLINE)
		if row.id == selected or not access.connected.has(row.id):
			var p: Vector2 = row.entrance
			var marker := ACCENT if access.connected.has(row.id) else OFFLINE
			_strip(st, p - Vector2(0.85, 0), p + Vector2(0.85, 0), roof + 0.08, 1.0, marker)
			drawn = true
	_guides.mesh = st.commit() if drawn else null


# @AI:BLOCK tags=draft,footprint,ghost
# @AI:WHY vertices + edges + closing edge in template mode ; cursor rubber band otherwise
func draft(points: PackedVector2Array, cursor: Vector2, template: bool) -> void:
	if points.is_empty():
		_draft.mesh = null
		return
	var st := _surface()
	for i in points.size():
		var p := points[i]
		if i > 0:
			_strip(st, points[i - 1], p, 0.16, 0.23, ACCENT)
		_strip(st, p - Vector2(0.45, 0), p + Vector2(0.45, 0), 0.18, 0.9, SELECTED if i == 0 else ACCENT)
	if template:
		_strip(st, points[-1], points[0], 0.16, 0.23, ACCENT)
		var door := points[0].lerp(points[1], 0.5)
		_strip(st, door, door + points[3].direction_to(points[0]) * 2.0, 0.2, 1.4, SELECTED)
	elif cursor.is_finite():
		_strip(st, points[-1], cursor, 0.16, 0.18, SELECTED)
		if points.size() >= 2:
			_strip(st, cursor, points[0], 0.16, 0.1, ACCENT)
	_draft.mesh = st.commit()


# @AI:WHY clear both guide and draft meshes when selection or tool mode ends
func hide_guides() -> void:
	_guides.mesh = null
	_draft.mesh = null


# @AI:BLOCK tags=pick,raycast,triangle
# @AI:WHY AABB reject then nearest hit -> only tested meshes build their TriangleMesh once
# @AI:INVARIANT returns building id or -1 when nothing hit
# Generate the picking mesh lazily so untouched towers need no extra BVH.
func pick(origin: Vector3, direction: Vector3) -> int:
	var best := INF
	var id := -1
	for key: int in _instances:
		var item: InstanceEntry = _instances[key]
		if item.node.mesh.get_aabb().intersects_ray(origin, direction) == null:
			continue
		if item.triangles == null:
			item.triangles = item.node.mesh.generate_triangle_mesh()
		var hit: Dictionary = item.triangles.intersect_ray(origin, direction)
		if not hit.is_empty():
			var distance := origin.distance_squared_to(hit.position)
			if distance < best:
				best = distance
				id = key
	return id


# @AI:WHY new triangle SurfaceTool per guide mesh rebuild
static func _surface() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


# @AI:WHY 2D ground point + height -> Vector3
static func _xyz(point: Vector2, height: float) -> Vector3:
	return Vector3(point.x, height, point.y)


# @AI:WHY closed polyline outline as strips at height y
static func _outline(st: SurfaceTool, points: PackedVector2Array, y: float, width: float, color: Color) -> void:
	for i in points.size():
		_strip(st, points[i], points[(i + 1) % points.size()], y, width, color)


# @AI:WHY quad strip between a and b centered on line ; skip degenerate zero-length
static func _strip(st: SurfaceTool, a: Vector2, b: Vector2, y: float, width: float, color: Color) -> void:
	if a.is_equal_approx(b):
		return
	var side := a.direction_to(b).orthogonal() * width * 0.5
	_quad(st, _xyz(a - side, y), _xyz(a + side, y), _xyz(b + side, y), _xyz(b - side, y), color)


# @AI:HAZARD upward normal forced ; winding swapped when normal.y < 0 -> single-sided top view visible
static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	st.set_color(color)
	var normal := (c - a).cross(b - a).normalized()
	st.set_normal(normal if normal.y > 0.0 else -normal)
	if normal.y < 0.0:
		var swap := b
		b = d
		d = swap
	for vertex: Vector3 in [a, b, c, a, c, d]:
		st.add_vertex(vertex)
