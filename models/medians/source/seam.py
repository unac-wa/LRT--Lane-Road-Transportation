"""Run in rails.blend. Duplicate the outermost picket only for internal seams."""
from pathlib import Path
import sys
import bpy
import bmesh

sys.path.insert(0, str(Path(__file__).parent))
from export_mesh import export_mesh

source = bpy.data.objects["Sleeved picket"]
mesh = bmesh.new()
mesh.from_mesh(source.data)
mesh.transform(source.matrix_world)
right = max(v.co.x for v in mesh.verts)
bmesh.ops.delete(mesh, geom=[v for v in mesh.verts if v.co.x < right - .03], context='VERTS')
assert len(mesh.verts) == 12
center = sum(v.co.x for v in mesh.verts) / 12
for v in mesh.verts:
    v.co.x += (center + 3.125) / 2 - center
    v.co.y += .65
obj = bpy.data.objects.new("Internal seam", source.data.copy())
mesh.to_mesh(obj.data)
mesh.free()
bpy.context.collection.objects.link(obj)
bpy.context.view_layer.update()
export_mesh("urban_seam", [obj])
