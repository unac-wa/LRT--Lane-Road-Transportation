extends RefCounted
# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building_mesh|deps=building_record.gd,community_spec.gd|callers=building_view.gd:Components,community_frontage.gd:Wall|risk=4
#@ai:tags=building,mesh,roof,facade,wall,procedural,residential,legacy.facade,window,balcony
# @AI:INVARIANT single SurfaceTool, vertex color = albedo, output ArrayMesh in world XY ground plane
# @AI:INVARIANT footprint winding sign decides outward normal ; reversed footprint yields same facade

const Community = preload("res://scripts/building/community_spec.gd")
# @AI:VAR colors: GLASS window sheet ; RAIL_GLASS balcony balustrade
const GLASS := Color("#4a6170")
const RAIL_GLASS := Color("#758e9c")

# @AI:VAR cache: shared vertex-color material for all building meshes
static var _material: StandardMaterial3D


# @AI:WHY report overrides whose edge/floor index is out of range -> UI can drop them
# Overrides use "edge:floor" keys, both zero-based; invalid entries stay reported.
static func invalid_overrides(record: BuildingRecord) -> PackedStringArray:
	return record.overrides.invalid_keys(record.footprint.size(), maxi(1, record.floors))


# @AI:BLOCK tags=mesh.build,residential,legacy.facade,roof.deck,roof.hip,roof.parapet
# @AI:FN <=community_spec.gd:has_preset ; <=building_record.gd:Roof
# @AI:WHY residential path needs axis-aligned rect + known profile ; else legacy facade
# @AI:HAZARD degenerate or self-intersecting footprint -> empty mesh instead of crash
static func build(record: BuildingRecord) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var points := record.footprint
	if points.size() < 3:
		return mesh
	var triangles := Geometry2D.triangulate_polygon(points)
	if triangles.is_empty():
		return mesh
	var floors := maxi(1, record.floors)
	var floor_height := maxf(1.0, record.floor_height)
	var height := floors * floor_height
	var area := 0.0
	for i in points.size():
		area += points[i].cross(points[(i + 1) % points.size()])
	# @AI:VAR entrance: nearest boundary edge -> portal edge index and along-edge door center
	var entrance := record.entrance
	var entrance_edge := -1
	var best_distance := INF
	for i in points.size():
		var closest := Geometry2D.get_closest_point_to_segment(entrance, points[i], points[(i + 1) % points.size()])
		var distance := closest.distance_squared_to(entrance)
		if distance < best_distance:
			best_distance = distance
			entrance_edge = i
	var bounds := _rectangular_bounds(points)
	var profile := record.profile
	var roof := _roof_style(record, bounds)
	var warm := record.facade != BuildingRecord.Facade.COOL
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if Community.has_preset(profile) and bounds.has_area():
		# @AI:VAR palette: profile colors ; units: module count along width (>=5 m each)
		var palette := ResidentialPalette.new(profile, warm)
		var units := clampi(record.units, 1, maxi(1, int(bounds.size.x / 5.0)))
		for edge in points.size():
			var face := WallFace.new(st, points[edge], points[(edge + 1) % points.size()], area > 0.0)
			# @AI:INVARIANT door_center < 0 means this edge has no entrance
			var door_center := -1.0
			if edge == entrance_edge:
				door_center = (entrance - points[edge]).dot(face.direction)
			_residential_wall(face, edge, door_center, record, floors, floor_height, units, palette)
		if roof == BuildingRecord.Roof.HIP:
			_hip_roof(st, bounds, height, palette.roof, palette.trim)
		else:
			_roof_deck(st, points, triangles, height, palette.roof)
			if roof == BuildingRecord.Roof.PARAPET:
				_parapet(st, bounds, height, palette)
		st.index()
	else:
		_legacy_walls(st, record, points, area, entrance, entrance_edge, floors, floor_height, roof, warm)
		var roof_color := Color("#666566") if warm else Color("#536470")
		if roof == BuildingRecord.Roof.HIP:
			_hip_roof(st, bounds, height, roof_color, roof_color.lightened(0.15))
		else:
			_roof_deck(st, points, triangles, height, roof_color)
	# @AI:WHY shared material with vertex color albedo -> one material for all buildings
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.vertex_color_use_as_albedo = true
		_material.vertex_color_is_srgb = true
		_material.roughness = 0.85
	st.set_material(_material)
	st.commit(mesh)
	return mesh


# @AI:WHY roof extra height must match _roof_style fallback -> collision box stays in sync
static func roof_extension(record: BuildingRecord) -> float:
	match _roof_style(record, _rectangular_bounds(record.footprint)):
		BuildingRecord.Roof.HIP:
			return BuildingRecord.HIP_EXTRA
		BuildingRecord.Roof.PARAPET:
			return BuildingRecord.PARAPET_EXTRA
	return 0.0


# @AI:WHY hip roof needs axis-aligned rect -> non-rect footprint falls back to FLAT
static func _roof_style(record: BuildingRecord, bounds: Rect2) -> BuildingRecord.Roof:
	if record.roof == BuildingRecord.Roof.HIP and not bounds.has_area():
		return BuildingRecord.Roof.FLAT
	return record.roof


# @AI:WHY empty Rect2 = not an axis-aligned rect >= 1 m -> gates residential/roof features
static func _rectangular_bounds(points: PackedVector2Array) -> Rect2:
	if points.size() != 4:
		return Rect2()
	var bounds := Rect2(points[0], Vector2.ZERO)
	for i in points.size():
		var side := points[(i + 1) % points.size()] - points[i]
		if is_zero_approx(side.x) == is_zero_approx(side.y):
			return Rect2()
		bounds = bounds.expand(points[i])
	return bounds if minf(bounds.size.x, bounds.size.y) >= 1.0 else Rect2()


# @AI:BLOCK tags=legacy.facade,window.panel,stair.band,door
# @AI:WHY arbitrary footprint or unknown profile -> simple banded facade with punched windows
# @AI:HAZARD area sign decides outward normal ; reversed footprint flips facing
static func _legacy_walls(st: SurfaceTool, record: BuildingRecord, points: PackedVector2Array, area: float,
		entrance: Vector2, entrance_edge: int, floors: int, floor_height: float, roof: BuildingRecord.Roof,
		warm: bool) -> void:
	var height := floors * floor_height
	# @AI:VAR colors: wall body ; trim bands ; glass ; door panel
	var wall := Color("#c6ab90") if warm else Color("#94a8b6")
	var trim := wall.darkened(0.26)
	var glass := Color("#344e60")
	var door := Color("#624b39")
	for edge in points.size():
		var a := points[edge]
		var b := points[(edge + 1) % points.size()]
		var length := a.distance_to(b)
		if length < 0.001:
			continue
		var direction := (b - a) / length
		var outward := Vector2(direction.y, -direction.x) if area > 0.0 else Vector2(-direction.y, direction.x)
		var normal := Vector3(outward.x, 0, outward.y)
		var count := maxi(1, int(floor(length / 2.5)))
		var entrance_pos := clampf((entrance - a).dot(direction), 0.0, length)
		var half_width := minf(0.55, length / count * 0.3)
		for floor_index in floors:
			var low := floor_index * floor_height
			WallFace.quad(st, _point(a, low), _point(b, low), _point(b, low + floor_height), _point(a, low + floor_height), normal, wall)
			# Thin horizontal bands visually separate stories.
			_panel(st, a, direction, outward, 0.0, length, low + floor_height - 0.12, low + floor_height, trim)
			if floor_index == 0:
				_panel(st, a, direction, outward, 0.0, length, 0.0, 0.22, trim)
			if not record.overrides.is_solid(edge, floor_index) and length >= 2.0:
				var sill := low + floor_height * 0.32
				var lintel := low + floor_height * 0.78
				for n in count:
					var center := length * (n + 0.5) / count
					if floor_index == 0 and edge == entrance_edge and absf(center - entrance_pos) < 1.1:
						continue
					_panel(st, a, direction, outward, center - half_width, center + half_width, sill, lintel, glass)
					_panel(st, a, direction, outward, center - half_width - 0.08, center + half_width + 0.08, sill - 0.09, sill, trim)
					_panel(st, a, direction, outward, center - 0.03, center + 0.03, sill, lintel, trim, 0.032)
			if floor_index == 0 and edge == entrance_edge and length >= 1.0:
				var center := clampf((entrance - a).dot(direction), 0.45, length - 0.45)
				_panel(st, a, direction, outward, center - 0.4, center + 0.4, 0.0, minf(2.2, floor_height * 0.85), door, 0.04)
		if roof == BuildingRecord.Roof.PARAPET:
			WallFace.quad(st, _point(a, height), _point(b, height), _point(b, height + BuildingRecord.PARAPET_EXTRA),
				_point(a, height + BuildingRecord.PARAPET_EXTRA), normal, trim)
			WallFace.quad(st, _point(a, height), _point(b, height), _point(b, height + BuildingRecord.PARAPET_EXTRA),
				_point(a, height + BuildingRecord.PARAPET_EXTRA), -normal, trim)


# @AI:WHY triangulated cap at roof height UP -> flat roof deck matches footprint
static func _roof_deck(st: SurfaceTool, points: PackedVector2Array, triangles: PackedInt32Array, height: float, color: Color) -> void:
	for i in range(0, triangles.size(), 3):
		WallFace.triangle(st, _point(points[triangles[i]], height), _point(points[triangles[i + 1]], height), _point(points[triangles[i + 2]], height), Vector3.UP, color)


# @AI:BLOCK tags=residential.wall,portal,unit.bay,overrides
# @AI:WHY long_side = east/west facing eave wall carries living units ; gable wall gets one window
# @AI:HAZARD overrides.is_solid skips opening pass but wall panel already painted -> solid blank floor
static func _residential_wall(face: WallFace, edge: int, door_center: float, record: BuildingRecord,
		floors: int, story: float, units: int, palette: ResidentialPalette) -> void:
	# World +Z is south. Reversing the saved footprint does not change facade orientation.
	var long_side := absf(face.outward.y) > 0.5
	var south := face.outward.y > 0.5
	var module_width := face.length / units
	# @AI:VAR bands: base_floors count ; portal_width clamped to wall ; height total
	var base_floors := mini(2 if palette.tower else 1, floors - 1)
	var height := floors * story
	var portal_width := minf(3.35, face.length * 0.8)
	# @AI:WHY clamp door center inside portal width -> portal never overhangs wall corner
	if door_center >= 0.0:
		door_center = clampf(door_center, portal_width * 0.5, face.length - portal_width * 0.5)
	for floor_index in floors:
		var low := floor_index * story
		var wall_color := palette.wall
		if floor_index < base_floors or floors == 1:
			wall_color = palette.base
		elif floor_index == floors - 1:
			wall_color = palette.crown
		face.panel(Rect2(0, low, face.length, story), 0.0, wall_color)
		var ground_entry := door_center if floor_index == 0 else -1.0
		if record.overrides.is_solid(edge, floor_index):
			continue
		if long_side:
			for unit in units:
				_residential_unit(face, unit * module_width, module_width, low, story, south, ground_entry, portal_width, palette)
		else:
			# Gable walls carry fewer openings than the living-room elevations.
			var middle := face.length * 0.5
			if not _at_portal(middle, 1.05, ground_entry, portal_width) and face.length >= 3.0:
				_window(face, _opening(middle, 1.60, low + story * 0.34, low + story * 0.79), 0.014, palette.frame)
	face.project(Rect2(0.02, 0, face.length - 0.04, minf(0.24, story * 0.12)), 0.0, 0.06, palette.base.darkened(0.18))
	if base_floors > 0:
		face.project(Rect2(0.02, base_floors * story - 0.22, face.length - 0.04, 0.22), 0.0, 0.18, palette.trim)
	if floors >= 3:
		face.panel(Rect2(0.02, height - story - 0.13, face.length - 0.04, 0.13), 0.022, palette.trim)
	face.project(Rect2(0.02, height - 0.20, face.length - 0.04, 0.20), 0.0, 0.28, palette.trim)
	if door_center >= 0.0:
		_portal(face, door_center, portal_width, story, palette)


# @AI:WHY unit layout: core axis center, living/room bays left+right symmetric ; openings masked by portal
static func _residential_unit(face: WallFace, left: float, width: float, low: float, story: float,
		south: bool, door_center: float, portal_width: float, palette: ResidentialPalette) -> void:
	var center := left + width * 0.5
	if not _at_portal(center, 0.36, door_center, portal_width):
		# The stair/core axis separates the two dwellings in each entrance bay.
		var core_width := minf(0.96 if palette.tower else 0.58, width * 0.09)
		face.panel(_opening(center, core_width, low, low + story), 0.012, palette.accent)
		if not south:
			_window(face, _opening(center, core_width * 0.65, low + story * 0.27, low + story * 0.79), 0.021, palette.frame)
	for side: float in [-1.0, 1.0]:
		var living := center + side * width * 0.145
		var room := center + side * width * 0.373
		var living_width := minf(3.8, width * 0.245)
		var room_width := minf(2.05, width * 0.175)
		if not _at_portal(living, living_width * 0.5, door_center, portal_width):
			if south and low > 0.0 and width >= 8.0:
				_balcony(face, living, living_width, low, story, palette)
			else:
				_window(face, _opening(living, minf(living_width, 2.55), low + story * 0.30, low + story * 0.82), 0.016, palette.frame)
		if not _at_portal(room, room_width * 0.5, door_center, portal_width):
			var glazing := _opening(room, room_width, low + story * 0.30, low + story * 0.82)
			if south and low > 0.0 and not palette.tower and width >= 8.0:
				# The projecting plaster head and sill wrap the bay glazing.
				var surround := glazing.grow(0.12)
				face.project(surround, 0.0, 0.48, palette.trim)
				_window(face, glazing, 0.488, palette.frame)
			else:
				_window(face, glazing, 0.016, palette.frame)


# @AI:WHY frame panel + inset glass + center mullion when wide -> readable window at distance
static func _window(face: WallFace, opening: Rect2, depth: float, frame: Color) -> void:
	var inset := minf(0.065, opening.size.x * 0.12)
	face.panel(opening, depth, frame)
	face.panel(opening.grow(-inset), depth + 0.006, GLASS)
	if opening.size.x > 1.1:
		face.panel(_opening(opening.get_center().x, 0.06, opening.position.y, opening.end.y), depth + 0.012, frame)


# @AI:BLOCK tags=balcony,rail,portal,mask
# @AI:WHY projecting deck + double-sided glass rail -> south-facing balconies read as volume
# @AI:HAZARD z offsets differ by 0.001 per layer -> prevents z-fight
static func _balcony(face: WallFace, center: float, width: float, low: float, story: float, palette: ResidentialPalette) -> void:
	# @AI:VAR DEPTH: projection from wall ; deck_top/rail_top: deck and railing heights
	const DEPTH := 1.45
	var deck_top := low + story * 0.06
	var rail_top := deck_top + minf(1.20, story * 0.46)
	_window(face, _opening(center, width * 0.85, deck_top, low + story * 0.81), 0.016, palette.frame)
	face.project(_opening(center, width, low, deck_top), 0.0, DEPTH, palette.trim)
	var rail := _opening(center, width - 0.08, deck_top, rail_top)
	face.panel(rail, DEPTH - 0.06, RAIL_GLASS)
	face.panel(rail, DEPTH - 0.061, RAIL_GLASS, -face.normal)
	face.panel(_opening(center, rail.size.x, rail_top - 0.055, rail_top), DEPTH - 0.054, palette.frame)
	face.panel(_opening(center, 0.055, deck_top, rail_top), DEPTH - 0.053, palette.frame)
	var outer := face.direction_3d
	for edge in [rail.position.x, rail.end.x]:
		var sign := -1.0 if edge == rail.position.x else 1.0
		var a := face.point(edge, deck_top, 0.02)
		var b := face.point(edge, deck_top, DEPTH - 0.06)
		var c := face.point(edge, rail_top, DEPTH - 0.06)
		var d := face.point(edge, rail_top, 0.02)
		WallFace.quad(face.surface, a, b, c, d, outer * sign, RAIL_GLASS)
		WallFace.quad(face.surface, a, b, c, d, -outer * sign, RAIL_GLASS)


# @AI:WHY portal: recessed accent panel, two trim piers, glazed transom, projecting hood
static func _portal(face: WallFace, center: float, width: float, story: float, palette: ResidentialPalette) -> void:
	var top := minf(story * 0.97, 3.08)
	var pier := width * 0.16
	var half := width * 0.5
	face.project(_opening(center, width, 0.0, top), 0.0, 0.10, palette.accent)
	for side: float in [-1.0, 1.0]:
		var pier_center := center + side * (half - pier * 0.5)
		face.project(_opening(pier_center, pier, 0.0, top - 0.15), 0.10, 0.33, palette.trim)
	_window(face, _opening(center, width - 2.65 * pier, 0.015, top - minf(0.31, top * 0.23)), 0.118, palette.frame)
	face.project(_opening(center, width, top - 0.15, top), 0.10, 1.00, palette.trim)


# @AI:INVARIANT true when opening overlaps portal plus 0.10 m margin
static func _at_portal(center: float, half_width: float, entrance: float, portal_width: float) -> bool:
	return entrance >= 0.0 and absf(center - entrance) < half_width + portal_width * 0.5 + 0.10


# @AI:WHY build rect from center/bottom/top in wall-local coords
static func _opening(center: float, width: float, bottom: float, top: float) -> Rect2:
	return Rect2(center - width * 0.5, bottom, width, top - bottom)


# @AI:WHY corners from Rect2 for ring walls (parapet, hip roof)
static func _rectangle(bounds: Rect2) -> PackedVector2Array:
	return PackedVector2Array([bounds.position, Vector2(bounds.end.x, bounds.position.y),
		bounds.end, Vector2(bounds.position.x, bounds.end.y)])


# @AI:WHY double-wall ring with cap -> parapet reads as thick rim from any side
static func _parapet(st: SurfaceTool, bounds: Rect2, height: float, palette: ResidentialPalette) -> void:
	var outer := _rectangle(bounds)
	var inner := _rectangle(bounds.grow(-0.16))
	# @AI:VAR top: parapet rim height includes PARAPET_EXTRA
	var top := height + BuildingRecord.PARAPET_EXTRA
	for i in 4:
		var next := (i + 1) % 4
		var direction := outer[i].direction_to(outer[next])
		var normal := Vector3(direction.y, 0, -direction.x)
		WallFace.quad(st, _point(outer[i], height), _point(outer[next], height), _point(outer[next], top), _point(outer[i], top), normal, palette.base)
		WallFace.quad(st, _point(inner[i], height), _point(inner[next], height), _point(inner[next], top), _point(inner[i], top), -normal, palette.base)
		WallFace.quad(st, _point(outer[i], top), _point(outer[next], top), _point(inner[next], top), _point(inner[i], top), Vector3.UP, palette.trim)


# @AI:BLOCK tags=roof.hip,roof.face,eave
# @AI:WHY four slopes from eave rect to inset ridge, 2-step course for pronounced eave
static func _hip_roof(st: SurfaceTool, bounds: Rect2, height: float, roof_color: Color, fascia: Color) -> void:
	var extra := BuildingRecord.HIP_EXTRA
	var cornice := _rectangle(bounds)
	var eaves := _rectangle(bounds.grow(0.42))
	var ridge_inset := minf(bounds.size.y * 0.40, bounds.size.x * 0.27)
	var west := Vector2(bounds.position.x + ridge_inset, bounds.get_center().y)
	var east := Vector2(bounds.end.x - ridge_inset, bounds.get_center().y)
	var ridge := PackedVector2Array([west, east, east, west])
	for i in 4:
		var next := (i + 1) % 4
		var a := _point(eaves[i], height)
		var b := _point(eaves[next], height)
		var c := _point(ridge[next], height + extra)
		var d := _point(ridge[i], height + extra)
		var shoulder_a := a.lerp(d, 0.24)
		var shoulder_b := b.lerp(c, 0.24)
		# A shallower lower course gives the roof a pronounced eave without increasing the ridge height.
		shoulder_a.y = height + extra * 0.16
		shoulder_b.y = shoulder_a.y
		_roof_face(st, a, b, shoulder_b, shoulder_a, roof_color.darkened(0.14))
		_roof_face(st, shoulder_a, shoulder_b, c, d, roof_color if i % 2 == 0 else roof_color.darkened(0.08))
		var outward := eaves[i].direction_to(eaves[next])
		var underside := height - 0.12
		WallFace.quad(st, _point(eaves[i], underside), _point(eaves[next], underside), b, a, Vector3(outward.y, 0, -outward.x), fascia)
		WallFace.quad(st, _point(eaves[i], underside), _point(eaves[next], underside), _point(cornice[next], underside),
			_point(cornice[i], underside), Vector3.DOWN, fascia)


# @AI:WHY force normal upward -> slope faces never flip with winding ; skip degenerate quad
static func _roof_face(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	var normal := (c - a).cross(b - a).normalized()
	if normal.y < 0.0:
		normal = -normal
	WallFace.triangle(st, a, b, c, normal, color)
	if not c.is_equal_approx(d):
		WallFace.triangle(st, a, c, d, normal, color)


# @AI:SCHEMA ResidentialPalette: wall/base/crown/accent/trim/frame/roof:Color ; tower:bool
# @AI:WHY warm vs cool facade colors per profile ; crown lightened from wall
class ResidentialPalette extends RefCounted:
	var wall: Color
	var base: Color
	var crown: Color
	var accent: Color
	var trim: Color
	var frame: Color
	var roof: Color
	var tower: bool

	func _init(profile: String, warm: bool) -> void:
		tower = profile == "tower"
		match profile:
			"chinese":
				wall = Color("#e7dfd1") if warm else Color("#dce1e3")
				base = Color("#77716b") if warm else Color("#6d777d")
				trim = Color("#b9a88f") if warm else Color("#a7aeb0")
				accent = Color("#8c6d54") if warm else Color("#697a83")
				frame = Color("#4b3830") if warm else Color("#333e45")
			"tower":
				wall = Color("#c7b5a2") if warm else Color("#bdc8ce")
				base = Color("#71665e") if warm else Color("#636d77")
				trim = Color("#a39587") if warm else Color("#8e9da6")
				accent = Color("#827269") if warm else Color("#748894")
				frame = Color("#423c38") if warm else Color("#303c46")
			_:
				wall = Color("#dbcab7") if warm else Color("#c4d0d5")
				base = Color("#93816f") if warm else Color("#75858d")
				trim = Color("#c4af96") if warm else Color("#9aadb4")
				accent = Color("#a58b72") if warm else Color("#7d919b")
				frame = Color("#504441") if warm else Color("#354650")
		crown = wall.lightened(0.23)
		roof = Color("#424349") if warm else Color("#47555e")


# @AI:SCHEMA WallFace: surface:SurfaceTool ; start:Vector2 ; direction/direction_3d/outward/normal ; length:float
# @AI:WHY wall-local frame (along, y, depth) -> all facade rects authored in 2D wall space
class WallFace extends RefCounted:
	var surface: SurfaceTool
	var start: Vector2
	var direction: Vector2
	var direction_3d: Vector3
	var outward: Vector2
	var normal: Vector3
	var length: float

	func _init(st: SurfaceTool, a: Vector2, b: Vector2, positive_winding: bool) -> void:
		surface = st
		start = a
		length = a.distance_to(b)
		direction = (b - a) / length
		direction_3d = Vector3(direction.x, 0, direction.y)
		outward = Vector2(direction.y, -direction.x) if positive_winding else Vector2(-direction.y, direction.x)
		normal = Vector3(outward.x, 0, outward.y)

	# @AI:WHY local (along, y, depth) -> world Vector3 on wall frame
	func point(along: float, y: float, depth: float) -> Vector3:
		var base := start + direction * along + outward * depth
		return Vector3(base.x, y, base.y)

	# @AI:WHY single quad at depth ; facing ZERO -> wall normal
	func panel(rect: Rect2, depth: float, color: Color, facing: Vector3 = Vector3.ZERO) -> void:
		WallFace.quad(surface, point(rect.position.x, rect.position.y, depth), point(rect.end.x, rect.position.y, depth),
			point(rect.end.x, rect.end.y, depth), point(rect.position.x, rect.end.y, depth),
			normal if facing == Vector3.ZERO else facing, color)

	# @AI:WHY five quads (front + 4 sides) -> box-like projection without back face (hidden by wall)
	func project(rect: Rect2, near: float, far: float, color: Color) -> void:
		var a := point(rect.position.x, rect.position.y, near)
		var b := point(rect.end.x, rect.position.y, near)
		var c := point(rect.end.x, rect.end.y, near)
		var d := point(rect.position.x, rect.end.y, near)
		var delta := normal * (far - near)
		WallFace.quad(surface, a + delta, b + delta, c + delta, d + delta, normal, color)
		WallFace.quad(surface, a, b, b + delta, a + delta, Vector3.DOWN, color)
		WallFace.quad(surface, b, c, c + delta, b + delta, direction_3d, color)
		WallFace.quad(surface, c, d, d + delta, c + delta, Vector3.UP, color)
		WallFace.quad(surface, d, a, a + delta, d + delta, -direction_3d, color)


	# @AI:HAZARD front face winds clockwise seen from outside -> test cross dot normal to order verts
	static func quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3, color: Color) -> void:
		st.set_normal(normal)
		st.set_color(color)
		# Godot's front faces wind clockwise when viewed from outside.
		if (b - a).cross(c - a).dot(normal) > 0.0:
			st.add_vertex(a)
			st.add_vertex(c)
			st.add_vertex(b)
		else:
			st.add_vertex(a)
			st.add_vertex(b)
			st.add_vertex(c)
		if (c - a).cross(d - a).dot(normal) > 0.0:
			st.add_vertex(a)
			st.add_vertex(d)
			st.add_vertex(c)
		else:
			st.add_vertex(a)
			st.add_vertex(c)
			st.add_vertex(d)


	# @AI:WHY same winding guard as quad -> triangle always faces normal
	static func triangle(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, normal: Vector3, color: Color) -> void:
		st.set_normal(normal)
		st.set_color(color)
		if (b - a).cross(c - a).dot(normal) > 0.0:
			st.add_vertex(a)
			st.add_vertex(c)
			st.add_vertex(b)
		else:
			st.add_vertex(a)
			st.add_vertex(b)
			st.add_vertex(c)


# @AI:WHY lift 2D ground point to height y
static func _point(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)


# @AI:WHY raw quad at wall-local span [left,right] x [bottom,top] ; offset avoids z-fight vs wall
static func _panel(st: SurfaceTool, start: Vector2, direction: Vector2, outward: Vector2, left: float, right: float, bottom: float, top: float, color: Color, offset: float = 0.012) -> void:
	var a := start + direction * left + outward * offset
	var b := start + direction * right + outward * offset
	WallFace.quad(st, _point(a, bottom), _point(b, bottom), _point(b, top), _point(a, top), Vector3(outward.x, 0, outward.y), color)
