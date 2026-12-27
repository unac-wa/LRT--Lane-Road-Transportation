"""Blender export for the median strip baker. Keep Blender axes in the template."""
from pathlib import Path
import json
import bpy


def export_mesh(name, objects):
    vertices, triangles, colors = [], [], []
    depsgraph = bpy.context.evaluated_depsgraph_get()
    for obj in objects:
        evaluated = obj.evaluated_get(depsgraph)
        mesh = evaluated.to_mesh()
        matrix = evaluated.matrix_world
        base = len(vertices)
        vertices.extend(list(matrix @ v.co) for v in mesh.vertices)
        mesh.calc_loop_triangles()
        for tri in mesh.loop_triangles:
            if tri.area < 1e-10:
                continue
            indices = [base + i for i in tri.vertices]
            if matrix.to_3x3().determinant() < 0:
                indices.reverse()
            triangles.extend(indices)
            colors.append(list(mesh.materials[tri.material_index].diffuse_color[:3]))
        evaluated.to_mesh_clear()
    target = Path(__file__).with_name(name + ".json")
    target.write_text(json.dumps([vertices, triangles, colors]), encoding="utf-8")
    print(name, len(vertices), "vertices", len(colors), "triangles")
