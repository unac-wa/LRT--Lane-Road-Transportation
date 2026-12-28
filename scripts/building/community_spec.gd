extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.community_spec|deps=block_settings.gd,building_record.gd,block_record.gd,geometry2d_util.gd|callers=building_plan.gd,community_layout.gd,community_frontage.gd,community_garden.gd,building_view.gd,building_mesh.gd,building_panel.gd,building_tool.gd|risk=3
#@ai:tags=building,community,preset,profile,metrics,settings,site

# Presets for gameplay, with +Z as south. Density is expressed in percent.
# @AI:CONSTRAINT preset values frozen: tests check generated scales and saved settings
# @AI:INVARIANT preset settings path_width == DEFAULT_PATH_WIDTH (2.5)
const Geometry = preload("res://scripts/core/util/geometry2d_util.gd")

const PROFILE_AUTO := "auto"
const PROFILE_COMPACT := "compact"
const PROFILE_GARDEN := "garden"
const PROFILE_TOWER := "tower"
const PROFILE_CHINESE := "chinese"
const PROFILE_KEYS: PackedStringArray = ["auto", "garden", "tower", "chinese", "compact"]
const FAR_RANGE := Vector2(0.5, 4.0)
const SUN_RANGE := Vector2(0.8, 1.8)
const DEFAULT_PATH_WIDTH := 2.5
const AUTO_MIN_SITE := Vector2(75.0, 55.0)
const AUTO_MIN_AREA := 4500.0


# @AI:VAR frozen gameplay preset: limits + row layout sizes
class CommunityPreset extends RefCounted:
	var key: String
	var label: String
	var target_far: float
	var max_density: float
	var max_height: float
	var sun_coeff: float
	var spacing: float
	var setback: float
	var floor_height: float
	var roof_extra: float
	var unit_width: float
	var depth: float
	var min_floors: int
	var max_floors: int
	var gap: float
	var axis_width: float

	func _init(preset_key: String, preset_label: String, far: float, density: float, height_limit: float,
			sun: float, row_spacing: float, border: float, story: float, roof: float,
			width: float, row_depth: float, lowest: int, highest: int, row_gap: float, spine: float) -> void:
		key = preset_key
		label = preset_label
		target_far = far
		max_density = density
		max_height = height_limit
		sun_coeff = sun
		spacing = row_spacing
		setback = border
		floor_height = story
		roof_extra = roof
		unit_width = width
		depth = row_depth
		min_floors = lowest
		max_floors = highest
		gap = row_gap
		axis_width = spine


# @AI:VAR measured site: area, building base, floor area, count, FAR, density %, peak height
class SiteMetrics extends RefCounted:
	var site: float = 0.0
	var base: float = 0.0
	var floor_area: float = 0.0
	var count: int = 0
	var far: float = 0.0
	var density: float = 0.0
	var peak: float = 0.0


# @AI:VAR HUD overrides: NAN -> use preset default
class ProfileOptions extends RefCounted:
	var profile: String = "auto"
	var target_far: float = NAN
	var sun_coeff: float = NAN

	func _init(key: String = "auto", far: float = NAN, sun: float = NAN) -> void:
		profile = key
		target_far = far
		sun_coeff = sun


# @AI:VAR lazy catalog: keyed by preset key in dropdown order
static var _presets: Dictionary[String, CommunityPreset] = {}


# @AI:WHY lazy catalog -> preset literals built once on first access
static func presets() -> Dictionary[String, CommunityPreset]:
	if _presets.is_empty():
		_presets[PROFILE_GARDEN] = CommunityPreset.new("garden", "洋房与小高层", 1.9, 28.0, 48.0,
			1.15, 9.0, 5.0, 3.1, 0.45, 14.0, 12.0, 6, 15, 6.0, 16.0)
		_presets[PROFILE_TOWER] = CommunityPreset.new("tower", "高层板楼", 2.9, 22.0, 80.0,
			1.0, 13.0, 6.0, 3.0, 0.45, 18.0, 15.0, 18, 26, 13.0, 20.0)
		_presets[PROFILE_CHINESE] = CommunityPreset.new("chinese", "新中式庭院", 1.6, 30.0, 32.0,
			1.2, 6.0, 5.0, 3.15, 2.4, 13.5, 11.2, 4, 9, 6.0, 18.0)
	return _presets


static func preset(key: String) -> CommunityPreset:
	return presets().get(key)


static func has_preset(key: String) -> bool:
	return presets().has(key)


static func label(key: String) -> String:
	var found := preset(key)
	if found != null:
		return found.label
	match key:
		PROFILE_AUTO:
			return "自动 · 按用地规模"
		PROFILE_COMPACT:
			return "紧凑低层"
	return key


# @AI:WHY auto rule -> garden when site box >= AUTO_MIN_SITE and area >= AUTO_MIN_AREA else compact
static func resolve(boundary: PackedVector2Array, requested: String) -> String:
	if requested != PROFILE_AUTO:
		return requested
	var box := Geometry.polygon_bounds(boundary)
	if box.size.x >= AUTO_MIN_SITE.x and box.size.y >= AUTO_MIN_SITE.y and area(boundary) >= AUTO_MIN_AREA:
		return PROFILE_GARDEN
	return PROFILE_COMPACT


# @AI:WHY NAN override -> preset default ; finite override clamped to documented range
static func settings(profile: String, target_far: float = NAN, sun_coeff: float = NAN) -> BlockSettings:
	var result := BlockSettings.new()
	var found := preset(profile)
	if found == null:
		return result
	result.profile = profile
	result.spacing = found.spacing
	result.setback = found.setback
	result.path_width = DEFAULT_PATH_WIDTH
	result.floor_height = found.floor_height
	result.roof_extra = found.roof_extra
	result.max_density = found.max_density
	result.max_height = found.max_height
	result.target_far = clampf(target_far, FAR_RANGE.x, FAR_RANGE.y) if is_finite(target_far) else found.target_far
	result.sun_coeff = clampf(sun_coeff, SUN_RANGE.x, SUN_RANGE.y) if is_finite(sun_coeff) else found.sun_coeff
	return result


# @AI:WHY fan from points[0] -> works for convex and simple non-convex polygons
static func area(points: PackedVector2Array) -> float:
	var twice := 0.0
	for i in range(2, points.size()):
		twice += (points[i - 1] - points[0]).cross(points[i] - points[0])
	return absf(twice) * 0.5


# Include the part of retained buildings, other blocks and templates inside the
# parcel. The same accounting is used for generation budgets and the readout.
static func measure(boundary: PackedVector2Array, buildings: Dictionary[int, BuildingRecord]) -> SiteMetrics:
	var result := SiteMetrics.new()
	result.site = area(boundary)
	for row: BuildingRecord in buildings.values():
		var inside := 0.0
		for piece: PackedVector2Array in Geometry2D.intersect_polygons(boundary, row.footprint):
			inside += area(piece)
		if inside < 0.001:
			continue
		result.base += inside
		result.floor_area += inside * row.floors
		result.peak = maxf(result.peak, height(row))
		result.count += 1
	result.far = result.floor_area / result.site
	result.density = result.base * 100.0 / result.site
	return result


static func height(record: BuildingRecord) -> float:
	return record.height()


# @AI:WHY single accounting path -> HUD readout matches generation budget limits
# @AI:FN <=community_layout.gd:Budget
static func describe(block: BlockRecord, buildings: Dictionary[int, BuildingRecord]) -> String:
	var metrics := measure(block.boundary, buildings)
	var config := block.settings
	var profile := config.profile
	var summary := "%s · %.2f 公顷 · %d 栋\n容积率 %.2f · 密度 %.1f%% · 最高 %.1f m" % [
		label(profile), metrics.site / 10000.0, metrics.count, metrics.far, metrics.density, metrics.peak]
	if has_preset(profile):
		var excess := PackedStringArray()
		if metrics.far > config.target_far + 0.001:
			excess.append("容积率")
		if metrics.density > config.max_density + 0.001:
			excess.append("密度")
		if metrics.peak > config.max_height + 0.001:
			excess.append("高度")
		if not excess.is_empty():
			summary += "\n超过方案上限 · " + "、".join(excess)
	return summary
