class_name BuildingRecord
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.record|deps=wall_overrides.gd|callers=building_plan.gd,community_spec.gd,building_mesh.gd,building_view.gd,building_tool.gd,building_access.gd,sidewalk_join.gd,building_panel.gd|risk=3
#@ai:tags=building,record,save,roof,facade,floor,overrides,unit
# @AI:INVARIANT floors in [MIN_FLOORS, MAX_FLOORS] ; units in [1, MAX_UNITS]
# @AI:INVARIANT profile == "" or profile is a community preset key


enum Roof { FLAT, PARAPET, HIP }
enum Facade { WARM, COOL }
enum Source { TEMPLATE, GENERATED }

const PARAPET_EXTRA := 0.45
const HIP_EXTRA := 2.4
const DEFAULT_FLOORS := 2
const MIN_FLOORS := 1
const MAX_FLOORS := 30
const DEFAULT_FLOOR_HEIGHT := 3.2
const MAX_UNITS := 6
const ROOF_NAMES := {Roof.FLAT: "flat", Roof.PARAPET: "parapet", Roof.HIP: "hip"}
const FACADE_NAMES := {Facade.WARM: "warm", Facade.COOL: "cool"}
const SOURCE_NAMES := {Source.TEMPLATE: "template", Source.GENERATED: "generated"}

# @AI:VAR identity and footprint: id, home block (-1 template), source, outline, door, orientation
var id: int = 0
var block_id: int = -1
var source: Source = Source.GENERATED
var footprint: PackedVector2Array = PackedVector2Array()
var entrance: Vector2 = Vector2.ZERO
var angle: float = 0.0
# @AI:VAR appearance: floor count, storey height (m), roof style, facade palette, wall overrides
var floors: int = DEFAULT_FLOORS
var floor_height: float = DEFAULT_FLOOR_HEIGHT
var roof: Roof = Roof.FLAT
var facade: Facade = Facade.WARM
var overrides: WallOverrides = WallOverrides.new()
# @AI:VAR preserved: hand-edited or template row survives regeneration
var preserved: bool = false
# @AI:VAR template: hand-placed template identity, size and angle; empty = none
var template: String = ""
var template_size: Vector2 = Vector2.ZERO
var template_angle: float = 0.0
# @AI:VAR residential: community preset key and unit count; empty or compact = residential off
var profile: String = ""
var units: int = 1


# @AI:WHY block_id < 0 -> template row, preserved and source TEMPLATE ; angle follows first edge
static func create(_id: int, _block_id: int, _footprint: PackedVector2Array, _entrance: Vector2) -> BuildingRecord:
	var record := BuildingRecord.new()
	record.id = _id
	record.block_id = _block_id
	record.source = Source.TEMPLATE if _block_id < 0 else Source.GENERATED
	record.footprint = _footprint.duplicate()
	record.entrance = _entrance
	record.angle = (_footprint[1] - _footprint[0]).angle()
	record.preserved = _block_id < 0
	return record


# @AI:WHY roof geometry clearance stays data-driven -> mesh reads same table
func roof_extra() -> float:
	match roof:
		Roof.HIP:
			return HIP_EXTRA
		Roof.PARAPET:
			return PARAPET_EXTRA
	return 0.0


func height() -> float:
	return floors * floor_height + roof_extra()


func clone() -> BuildingRecord:
	var copy := BuildingRecord.new()
	copy.id = id
	copy.block_id = block_id
	copy.source = source
	copy.footprint = footprint.duplicate()
	copy.entrance = entrance
	copy.angle = angle
	copy.floors = floors
	copy.floor_height = floor_height
	copy.roof = roof
	copy.facade = facade
	copy.overrides = overrides.clone()
	copy.preserved = preserved
	copy.template = template
	copy.template_size = template_size
	copy.template_angle = template_angle
	copy.profile = profile
	copy.units = units
	return copy


func equals(other: BuildingRecord) -> bool:
	if other == null:
		return false
	return id == other.id and block_id == other.block_id and source == other.source \
		and footprint == other.footprint and entrance == other.entrance and angle == other.angle \
		and floors == other.floors and floor_height == other.floor_height \
		and roof == other.roof and facade == other.facade and overrides.equals(other.overrides) \
		and preserved == other.preserved and template == other.template \
		and template_size == other.template_size and template_angle == other.template_angle \
		and profile == other.profile and units == other.units


# @AI:SCHEMA id:int ; block_id:int ; source:String ; footprint:PackedVector2Array ; entrance:Vector2 ; angle:float ; floors:int ; floor_height:float ; roof:String ; facade:String ; overrides:Dictionary ; preserved:bool ; template?:String ; parameters?:{size:Vector2,angle:float} ; profile?:String ; units?:int
func to_save() -> Dictionary[String, Variant]:
	var row := {
		"id": id, "block_id": block_id, "source": SOURCE_NAMES[source],
		"footprint": footprint, "entrance": entrance, "angle": angle,
		"floors": floors, "floor_height": floor_height, "roof": ROOF_NAMES[roof],
		"facade": FACADE_NAMES[facade], "overrides": overrides.to_save(),
		"preserved": preserved,
	}
	if template != "":
		row["template"] = template
		row["parameters"] = {"size": template_size, "angle": template_angle}
	if profile != "":
		row["profile"] = profile
		row["units"] = units
	return row


# @AI:HAZARD bad or missing fields fall back to defaults ; unknown enum names keep default
static func from_save(_id: int, _block_id: int, row: Dictionary) -> BuildingRecord:
	var _footprint: PackedVector2Array = row.footprint
	var _entrance: Vector2 = row.entrance
	var record := create(_id, _block_id, _footprint, _entrance)
	var raw_angle: Variant = row.get("angle")
	if (raw_angle is float or raw_angle is int) and is_finite(float(raw_angle)):
		record.angle = float(raw_angle)
	var raw_floors: Variant = row.get("floors")
	if raw_floors is int:
		record.floors = clampi(raw_floors, MIN_FLOORS, MAX_FLOORS)
	var raw_height: Variant = row.get("floor_height")
	if (raw_height is float or raw_height is int) and is_finite(float(raw_height)) and float(raw_height) >= 1.0:
		record.floor_height = float(raw_height)
	var raw_roof: Variant = row.get("roof")
	if raw_roof is String:
		var roof_key: Variant = ROOF_NAMES.find_key(raw_roof)
		if roof_key != null:
			record.roof = roof_key as Roof
	var raw_facade: Variant = row.get("facade")
	if raw_facade is String:
		var facade_key: Variant = FACADE_NAMES.find_key(raw_facade)
		if facade_key != null:
			record.facade = facade_key as Facade
	var raw_source: Variant = row.get("source")
	if raw_source is String:
		var source_key: Variant = SOURCE_NAMES.find_key(raw_source)
		if source_key != null:
			record.source = source_key as Source
	record.overrides = WallOverrides.from_save(row.get("overrides"))
	var raw_preserved: Variant = row.get("preserved")
	if raw_preserved is bool:
		record.preserved = raw_preserved
	var raw_template: Variant = row.get("template")
	if raw_template is String:
		record.template = raw_template
		var raw_parameters: Variant = row.get("parameters")
		if raw_parameters is Dictionary:
			var parameters: Dictionary = raw_parameters
			var raw_size: Variant = parameters.get("size")
			if raw_size is Vector2 and (raw_size as Vector2).is_finite():
				record.template_size = raw_size
			var raw_template_angle: Variant = parameters.get("angle")
			if (raw_template_angle is float or raw_template_angle is int) and is_finite(float(raw_template_angle)):
				record.template_angle = float(raw_template_angle)
	var raw_profile: Variant = row.get("profile")
	if raw_profile is String:
		record.profile = raw_profile
	var raw_units: Variant = row.get("units")
	if raw_units is int:
		record.units = clampi(raw_units, 1, MAX_UNITS)
	return record
