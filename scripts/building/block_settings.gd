class_name BlockSettings
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.block_settings|deps=none|callers=building_plan.gd,building_layout.gd,community_layout.gd,community_spec.gd,block_record.gd,building_panel.gd,building_tool.gd,building_view.gd,community_frontage.gd,community_garden.gd|risk=2
#@ai:tags=building,block,settings,preset,save,profile

# @AI:CONSTRAINT compact saves omit preset fields ; preset saves include all of them
const DEFAULT_PROFILE := "compact"
const DEFAULT_SEED := 1
const DEFAULT_SPACING := 2.0
const DEFAULT_SETBACK := 1.5
const DEFAULT_PATH_WIDTH := 2.0

# @AI:VAR block controls: generation inputs shared by compact and community layouts
var profile: String = DEFAULT_PROFILE
var seed: int = DEFAULT_SEED
var spacing: float = DEFAULT_SPACING
var setback: float = DEFAULT_SETBACK
var path_width: float = DEFAULT_PATH_WIDTH
# @AI:VAR preset fields: valid only when profile is a community preset
var target_far: float = 0.0
var max_density: float = 0.0
var max_height: float = 0.0
var sun_coeff: float = 0.0
var floor_height: float = 0.0
var roof_extra: float = 0.0


func clone() -> BlockSettings:
	var copy := BlockSettings.new()
	copy.profile = profile
	copy.seed = seed
	copy.spacing = spacing
	copy.setback = setback
	copy.path_width = path_width
	copy.target_far = target_far
	copy.max_density = max_density
	copy.max_height = max_height
	copy.sun_coeff = sun_coeff
	copy.floor_height = floor_height
	copy.roof_extra = roof_extra
	return copy


func equals(other: BlockSettings) -> bool:
	if other == null:
		return false
	return profile == other.profile and seed == other.seed and spacing == other.spacing \
		and setback == other.setback and path_width == other.path_width \
		and target_far == other.target_far and max_density == other.max_density \
		and max_height == other.max_height and sun_coeff == other.sun_coeff \
		and floor_height == other.floor_height and roof_extra == other.roof_extra


# @AI:SCHEMA seed:int ; spacing:float ; setback:float ; path_width:float ; profile:String ; target_far:float ; max_density:float ; max_height:float ; sun_coeff:float ; floor_height:float ; roof_extra:float
func to_save() -> Dictionary[String, Variant]:
	var row := {
		"seed": seed, "spacing": spacing, "setback": setback, "path_width": path_width,
	}
	if profile != DEFAULT_PROFILE:
		row["profile"] = profile
		row["target_far"] = target_far
		row["max_density"] = max_density
		row["max_height"] = max_height
		row["sun_coeff"] = sun_coeff
		row["floor_height"] = floor_height
		row["roof_extra"] = roof_extra
	return row
