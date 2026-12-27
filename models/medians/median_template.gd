extends Resource

# Blender metres: X along strip, Y across, Z up. One linear colour per triangle.
@export var points: PackedVector3Array
@export var indices: PackedInt32Array
@export var colors: PackedColorArray
