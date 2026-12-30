"""Run blender -b -P build.py on Windows with PowerShell 7 and Noto Sans SC.

Shanghai street-name sign, type B. Dimensions in metres. Both variants face
+X, with their lettering read from -Y to +Y. Each origin is on the ground.
"""
import math
from pathlib import Path
import subprocess
import sys

import bmesh
import bpy
from mathutils import Vector

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(HERE.parent))
from finish import finish

WIDTH, HEIGHT, DEPTH = 1.500, .450, .043
BOTTOM = 2.500
STANDOFF = .180


def material(name, rgb, rough=.4, metal=.32):
    m = bpy.data.materials.new(name)
    m.diffuse_color = (*rgb, 1)
    m.roughness, m.metallic = rough, metal
    return m


def loft(name, rings, sides, ends=None, smooth=False, bevel=0):
    """Join counterclockwise profiles, with independent finishes on each band."""
    count = len(rings[0])
    faces, paints = [], []
    for i, paint in enumerate(sides):
        for j in range(count):
            a, b = i*count+j, i*count+(j+1) % count
            faces.append((a, b, b+count, a+count))
            paints.append(paint)
    faces.extend([list(reversed(range(count))), list(range(len(sides)*count, len(rings)*count))])
    paints.extend(ends or (sides[0], sides[-1]))
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata([p for ring in rings for p in ring], [], faces)
    for paint in dict.fromkeys(paints):
        mesh.materials.append(paint)
    for face, paint in zip(mesh.polygons, paints):
        face.material_index = mesh.materials.find(paint.name)
        face.use_smooth = smooth and abs(face.normal.z) < .95
    mesh.update()
    assert not mesh.validate() and all(p.area > 1e-10 for p in mesh.polygons), name
    bm = bmesh.new()
    bm.from_mesh(mesh)
    assert bm.calc_volume(signed=True) > 0 and all(e.is_contiguous for e in bm.edges), name
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    collection.objects.link(obj)
    if high and bevel:
        modifier = obj.modifiers.new('Edge radius', 'BEVEL')
        modifier.width, modifier.segments = bevel, 4
        modifier.harden_normals = True
    return mesh


def turned(name, profile, paints, x=0, y=0, n=0):
    count = n or (48 if high else 12)
    angles = [i*math.tau/count for i in range(count)]
    rings = [[(x+r*math.cos(a), y+r*math.sin(a), z) for a in angles] for z, r in profile]
    loft(name, rings, paints, smooth=not n, bevel=.0008 if n else .0015)


def bar(name, x_radius, y_min, y_max, z_min, z_max, paint):
    points = [(-x_radius, y_min), (x_radius, y_min), (x_radius, y_max), (-x_radius, y_max)]
    loft(name, [[(x, y, z) for x, y in points] for z in (z_min, z_max)], [paint], bevel=.0018)


def support():
    if block:
        turned('Post', [(0, .045), (2.5, .045)], [silver])
        return
    profile = [(0, .133), (.018, .133), (.018, .091), (.074, .068),
               (.753, .068), (.781, .068), (.799, .068), (.823, .0445),
               (2.362, .0445), (2.362, .061), (2.464, .061), (2.476, .052)]
    turned('Galvanized post and collar', profile, [graphite]*4 +
           [teal, graphite, graphite, silver, graphite, graphite, silver])
    bar('Saddle', .048, -.132, .132, 2.475, 2.500, silver)
    for x in (-.077, .077):
        for y in (-.077, .077):
            turned('Anchor nut', [(.018, .014), (.033, .014)], [zinc], x, y, 6)
            if high:
                turned('Anchor stud', [(.033, .007), (.040, .007)], [silver], x, y)
    if high:
        for side in (-1, 1):
            for z in (2.389, 2.444):
                bpy.ops.mesh.primitive_cylinder_add(vertices=6, radius=.01, depth=.009,
                    location=(.064*side, 0, z), rotation=(0, math.pi/2, 0))
                bolt = bpy.context.object
                bolt.name = 'Lock bolt'
                bolt.data.materials.append(zinc)
                bpy.context.scene.collection.objects.unlink(bolt)
                collection.objects.link(bolt)


def arms():
    for z in (2.590, 2.860):
        bar('Cantilever', .016, .05, STANDOFF-.009, z-.018, z+.018, graphite)
        bar('End cleat', .020, STANDOFF-.009, STANDOFF, z-.049, z+.049, silver)
        if high:
            bar('Pole shoe', .023, .05, .091, z-.045, z+.045, graphite)


def panel(center):
    if block:
        bar('Blank', DEPTH/2, center-WIDTH/2, center+WIDTH/2, BOTTOM, BOTTOM+HEIGHT, film)
        return
    # The extrusion, return lips, gaskets and both printed faces are one
    # closed shell, so there are no transparent seams or floating text layers.
    def ring(x, inset):
        points = []
        radius = .014
        segments = 10 if high else 1
        for k, (sy, sz) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))):
            y = center + sy*(WIDTH/2-radius)
            z = BOTTOM + HEIGHT/2 + sz*(HEIGHT/2-radius)
            for i in range(segments+1):
                angle = (k+i/segments)*math.pi/2
                points.append((x, y+(radius-inset)*math.cos(angle),
                               z+(radius-inset)*math.sin(angle)))
        return points

    lip = [(DEPTH/2-.0015, 0), (DEPTH/2, .002), (DEPTH/2, .006), (.020, .007)]
    paints = [silver, silver, seal]
    if high:
        lip = [(.001, .002), (.002, 0), (.018, 0)] + lip + [(.020, .009)]
        paints = [seal, silver, silver] + paints + [seal]
    rings = [ring(-x, inset) for x, inset in reversed(lip)] + [ring(*p) for p in lip]
    mesh = loft('Double-sided aluminium frame', rings,
                paints[::-1]+[seal if high else silver]+paints, (film, film))
    uv = mesh.uv_layers.new(name='Coating')
    inset = lip[-1][1]
    for face in mesh.polygons[-2:]:
        direction = 1 if face.normal.x > 0 else -1
        for index in face.loop_indices:
            p = mesh.vertices[mesh.loops[index].vertex_index].co
            u = .5+direction*(p.y-center)/(WIDTH-2*inset)
            v = .5+(p.z-BOTTOM-HEIGHT/2)/(HEIGHT-2*inset)
            uv.data[index].uv = min(1, max(0, u)), (min(1, max(0, v))+(direction > 0))*.5


def frame_view(center):
    for area in bpy.context.screen.areas:
        if area.type == 'VIEW_3D':
            space = area.spaces.active
            space.shading.color_type = 'MATERIAL'
            space.region_3d.view_location = (0, center, 1.47)
            space.region_3d.view_distance = 4.5
            space.region_3d.view_rotation = Vector((-1, -.22, -.09)).to_track_quat('-Z', 'Y')
            space.region_3d.view_perspective = 'ORTHO'


for stage in ('02_block', '03_high', '04_low'):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.filepaths.save_version = 0
    high, block = stage == '03_high', stage == '02_block'
    silver = material('Brushed aluminium', (.425, .503, .564), .41, .56)
    graphite = material('Graphite powder', (.035, .053, .072))
    teal = material('Teal stripe', (.022, .266, .245))
    zinc = material('Zinc fastener', (.42, .46, .49), .32, .74)
    seal = material('Edge gasket', (.012, .019, .03), .7, 0)
    film = material('SignFace', (.003, .082, .36), .35, 0)
    groups = {}
    for key in ('street_sign', 'street_plate'):
        collection = bpy.data.collections.new(key)
        bpy.context.scene.collection.children.link(collection)
        if key == 'street_sign':
            support()
            panel(0)
        else:
            arms()
            panel(STANDOFF+WIDTH/2)
        groups[key] = list(collection.objects)
        collection.hide_viewport = collection.hide_render = key == 'street_plate'
    frame_view(0)
    bpy.ops.wm.save_as_mainfile(filepath=str(HERE / (stage+'.blend')))


subprocess.run(['pwsh', '-NoProfile', '-File', str(HERE / 'sign.ps1')], check=True)
film.use_nodes = True
nodes = film.node_tree.nodes
texture = nodes.new('ShaderNodeTexImage')
texture.location.x = -500
texture.image = bpy.data.images.load(str(HERE / 'sign.png'))
texture.image.pack()
texture.extension = 'EXTEND'
shader = nodes.get('Principled BSDF')
shader.inputs['Roughness'].default_value = film.roughness
film.node_tree.links.new(texture.outputs['Color'], shader.inputs['Base Color'])
collection.hide_viewport = collection.hide_render = False
frame_view(1.9)
finish(__file__, groups)
