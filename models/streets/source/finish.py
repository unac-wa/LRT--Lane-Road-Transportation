"""Blender stage 05/06: tileable powder-coat grain, UVs and PBR surface export."""
import json
from pathlib import Path
import bpy
from mathutils import Vector
import numpy as np


def coating(folder):
    # Fixed repeatable micro-grain and fine rolled striations at 0.42 m per tile.
    rng = np.random.default_rng(2207)
    n = 256
    noise = rng.normal(0, .022, (n, n)) + rng.normal(0, .013, (n, 1))
    y, x = np.mgrid[:n, :n] * (2 * np.pi / n)
    lum = np.clip(.91 + noise + .015 * np.cos(3*x + np.sin(5*y)), .76, 1)
    pixels = np.ones((n, n, 4), dtype=np.float32)
    pixels[:, :, :3] = lum[:, :, None]
    image = bpy.data.images.new('Powder coat', width=n, height=n, alpha=False)
    image.pixels.foreach_set(pixels.ravel())
    image.file_format = 'PNG'
    image.filepath_raw = str(folder / '05_coating.png')
    image.save()
    image.pack()
    return image


def finish(script, groups):
    folder = Path(script).resolve().parent
    bpy.context.preferences.filepaths.save_version = 0
    bpy.context.view_layer.update()
    texture = coating(folder)
    materials = set()
    for objects in groups.values():
        for obj in objects:
            if obj.type != 'MESH':
                raise ValueError(obj.name + ' must be a mesh')
            mesh = obj.data
            materials.update(m for m in mesh.materials if m)
            uv = mesh.uv_layers.get('Coating') or mesh.uv_layers.new(name='Coating')
            mesh.uv_layers.active = uv
            uv.active_render = True
            for poly in mesh.polygons:
                if mesh.materials[poly.material_index].name.startswith("SignFace"):
                    continue
                axis = max(range(3), key=lambda i: abs(poly.normal[i]))
                u, v = [i for i in range(3) if i != axis]
                for loop in poly.loop_indices:
                    p = mesh.vertices[mesh.loops[loop].vertex_index].co
                    uv.data[loop].uv = p[u] / .42, p[v] / .42
    # Space the grounded variants apart for inspection, undo this in memory before export.
    original = {}
    cursor = 0.
    for objects in groups.values():
        objects = list(objects)
        corners = [obj.matrix_world @ Vector(p) for obj in objects for p in obj.bound_box]
        left = min(p.y for p in corners)
        right = max(p.y for p in corners)
        for obj in objects:
            original[obj] = obj.matrix_world.copy()
            obj.matrix_world.translation.y += cursor - left
        cursor += right - left + .8
    bpy.context.view_layer.update()
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / '05_textured.blend'))
    for mat in materials:
        if mat.name.startswith("SignFace"):
            continue
        mat.use_nodes = True
        tree = mat.node_tree
        tree.nodes.clear()
        out = tree.nodes.new('ShaderNodeOutputMaterial')
        bsdf = tree.nodes.new('ShaderNodeBsdfPrincipled')
        out.location.x = 320
        bsdf.inputs['Roughness'].default_value = mat.roughness
        bsdf.inputs['Metallic'].default_value = mat.metallic
        if mat.name.startswith('Glow'):
            bsdf.inputs['Emission Color'].default_value = mat.diffuse_color
            bsdf.inputs['Emission Strength'].default_value = 1.2
        tex = tree.nodes.new('ShaderNodeTexImage')
        tex.location.x = -620
        tex.image = texture
        mul = tree.nodes.new('ShaderNodeMixRGB')
        mul.location.x = -270
        mul.blend_type = 'MULTIPLY'
        mul.inputs[0].default_value = 1
        mul.inputs[1].default_value = mat.diffuse_color
        tree.links.new(tex.outputs[0], mul.inputs[2])
        tree.links.new(mul.outputs[0], bsdf.inputs['Base Color'])
        tree.links.new(bsdf.outputs[0], out.inputs['Surface'])
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / '06_shaded.blend'))
    for obj, matrix in original.items():
        obj.matrix_world = matrix
    bpy.context.view_layer.update()
    graph = bpy.context.evaluated_depsgraph_get()
    for key, objects in groups.items():
        vertices, indices, seen = [], [], {}
        for obj in objects:
            ob = obj.evaluated_get(graph)
            mesh = ob.to_mesh()
            mesh.calc_loop_triangles()
            transform = ob.matrix_world
            normal_matrix = transform.to_3x3().inverted_safe().transposed()
            for face in mesh.loop_triangles:
                mat = mesh.materials[face.material_index]
                props = (*mat.diffuse_color[:3], int(mat.name.startswith('Glow')), mat.roughness, -1.0 if mat.name.startswith("SignFace") else mat.metallic)
                loops = list(face.loops)
                if transform.to_3x3().determinant() > 0:
                    loops.reverse()
                for index in loops:
                    loop = mesh.loops[index]
                    p = transform @ mesh.vertices[loop.vertex_index].co
                    normal = (normal_matrix @ mesh.corner_normals[index].vector).normalized()
                    uv = mesh.uv_layers.active.data[index].uv
                    row = (p.x, p.z, -p.y, normal.x, normal.z, -normal.y, uv.x, 1-uv.y, *props)
                    if row not in seen:
                        seen[row] = len(vertices)
                        vertices.append(row)
                    indices.append(seen[row])
            ob.to_mesh_clear()
        assert len(indices) and len(indices) % 3 == 0
        (folder / (key + '.mesh.json')).write_text(json.dumps([vertices, indices]), encoding='utf8')
        print('EXPORTED', key, len(vertices), 'verts', len(indices)//3, 'tris')
