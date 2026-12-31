extends RefCounted
## Screen-space construction preview shared by the editor and HUD.


class Segment extends RefCounted:
	var a: Vector2
	var b: Vector2
	var center: Vector2
	var clearance: float
	var length: float
	var index: int
	var color: Color


class Metrics extends RefCounted:
	var length: String
	var bearing: String
	var width: String
	var start: String
	var end: String
	var grade: String
	var curve: String
	var footer: String


var editing_dimensions: bool
var points := PackedVector2Array()
var segments: Array[Segment] = []
var centerline := PackedVector2Array()
var metrics: Metrics
var start := Vector2.INF
