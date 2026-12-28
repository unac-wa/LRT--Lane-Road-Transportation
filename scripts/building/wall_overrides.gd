class_name WallOverrides
extends RefCounted

# @AI:SPEC res://.trae/rules/AI_COMMENT_SPEC.md
#@ai:role=building.wall_overrides|deps=none|callers=building_record.gd,building_mesh.gd|risk=2
#@ai:tags=building,overrides,window,solid,wall,save
# @AI:INVARIANT keys Vector2i(edge, floor) ; invalid raw entries survive round-trip in order

enum Mode { WINDOW, SOLID }


class RawEntry extends RefCounted:
	var key: String
	var value: String

	func _init(raw_key: String, raw_value: String) -> void:
		key = raw_key
		value = raw_value


# @AI:VAR modes: Vector2i(edge, floor) -> Mode
var _modes: Dictionary[Vector2i, int] = {}
# @AI:VAR raw invalid entries: kept verbatim so corrupt keys are reported and re-saved
var _raw_invalid: Array[RawEntry] = []


# @AI:WHY WINDOW default -> overrides store deviations only
func mode(edge: int, floor_index: int) -> Mode:
	return _modes.get(Vector2i(edge, floor_index), Mode.WINDOW) as Mode


func is_solid(edge: int, floor_index: int) -> bool:
	return mode(edge, floor_index) == Mode.SOLID


func toggle(edge: int, floor_index: int) -> void:
	var key := Vector2i(edge, floor_index)
	_modes[key] = Mode.WINDOW if _modes.get(key, Mode.WINDOW) == Mode.SOLID else Mode.SOLID


func has_entry(edge: int, floor_index: int) -> bool:
	return _modes.has(Vector2i(edge, floor_index))


func is_empty() -> bool:
	return _modes.is_empty() and _raw_invalid.is_empty()


func invalid_keys(points_count: int, floors: int) -> PackedStringArray:
	var result := PackedStringArray()
	for key: Vector2i in _modes:
		if key.x < 0 or key.x >= points_count or key.y < 0 or key.y >= floors:
			result.append("%d:%d" % [key.x, key.y])
	for entry: RawEntry in _raw_invalid:
		result.append(entry.key)
	return result


func clone() -> WallOverrides:
	var copy := WallOverrides.new()
	for key: Vector2i in _modes:
		copy._modes[key] = _modes[key]
	for entry: RawEntry in _raw_invalid:
		copy._raw_invalid.append(RawEntry.new(entry.key, entry.value))
	return copy


func equals(other: WallOverrides) -> bool:
	if other == null or _modes.size() != other._modes.size() or _raw_invalid.size() != other._raw_invalid.size():
		return false
	for key: Vector2i in _modes:
		if not other._modes.has(key) or other._modes[key] != _modes[key]:
			return false
	for index in _raw_invalid.size():
		var left := _raw_invalid[index]
		var right := other._raw_invalid[index]
		if left.key != right.key or left.value != right.value:
			return false
	return true


# @AI:SCHEMA "edge:floor" -> "window"|"solid" ; invalid raw keys copied verbatim
func to_save() -> Dictionary[String, Variant]:
	var row := {}
	for key: Vector2i in _modes:
		row["%d:%d" % [key.x, key.y]] = "solid" if _modes[key] == Mode.SOLID else "window"
	for entry: RawEntry in _raw_invalid:
		row[entry.key] = entry.value
	return row


# @AI:HAZARD bad key/value -> preserved in _raw_invalid ; never dropped
static func from_save(value: Variant) -> WallOverrides:
	var record := WallOverrides.new()
	if not value is Dictionary:
		return record
	var raw: Dictionary = value
	for key: Variant in raw:
		var text_key := str(key)
		var text_value := str(raw[key])
		var parts := text_key.split(":")
		if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int() and (text_value == "solid" or text_value == "window"):
			var index := Vector2i(int(parts[0]), int(parts[1]))
			record._modes[index] = Mode.SOLID if text_value == "solid" else Mode.WINDOW
		else:
			record._raw_invalid.append(RawEntry.new(text_key, text_value))
	return record
