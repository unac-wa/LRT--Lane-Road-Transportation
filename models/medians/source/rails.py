"""Build the editable 3 m fence and W-beam modules in Blender background mode."""
import math
import os
import sys

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True
from export_mesh import export_mesh

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.preferences.filepaths.save_version = 0


def paint(name, rgb, metallic=0.22):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*rgb, 1)
    mat.metallic = metallic
    mat.roughness = 0.38
    return mat


white = paint("Porcelain white", (0.83, 0.86, 0.89))
blue = paint("Cobalt sleeve", (0.013, 0.055, 0.32))
rubber = paint("Cast rubber", (0.022, 0.027, 0.035), 0)
amber = paint("Amber reflector", (1.0, 0.20, 0.006), 0)
steel = paint("Zinc fastener", (0.38, 0.42, 0.46), 0.68)
green = paint("Highway green", (0.012, 0.265, 0.117))
dark_green = paint("Green edge", (0.006, 0.138, 0.058))


def rectangle(a, b, bevel=0):
    if not bevel:
        return [(-a, -b), (a, -b), (a, b), (-a, b)]
    d = bevel
    return [(-a+d, -b), (a-d, -b), (a, -b+d), (a, b-d),
            (a-d, b), (-a+d, b), (-a, b-d), (-a, -b+d)]


def circle(r, count):
    return [(r*math.cos(i*math.tau/count), r*math.sin(i*math.tau/count))
            for i in range(count)]


def extrude(name, axis, center, sections, paints, caps=True):
    # Counterclockwise profiles in YZ, ZX or XY, with optional tapered sections.
    vertices, faces, colors = [], [], []
    n = len(sections[0][1])
    for i, (distance, profile) in enumerate(sections):
        for u, v in profile:
            p = [distance, u+center[0], v+center[1]]
            vertices.append(p[-axis:] + p[:-axis])
        if i:
            for j in range(n):
                a, b = (i-1)*n+j, (i-1)*n+(j+1) % n
                faces.append((a, b, b+n, a+n))
                colors.append(paints[i-1])
    if caps:
        faces.extend([tuple(reversed(range(n))), tuple(range(len(vertices)-n, len(vertices)))])
        colors.extend([paints[0], paints[-1]])
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    for mat in dict.fromkeys(colors):
        mesh.materials.append(mat)
    for polygon, mat in zip(mesh.polygons, colors):
        polygon.material_index = mesh.materials.find(mat.name)
    mesh.update()
    assert not mesh.validate() and (not caps or mesh.polygons[0].area > 0)
    obj = bpy.data.objects.new(name, mesh)
    collection.objects.link(obj)
    objects.append(obj)


def urban_post(x):
    extrude("Ballast foot", 2, (x, 0),
            [(0, rectangle(.12, .124, .017)), (.036, rectangle(.12, .124, .017)),
             (.088, rectangle(.066, .068, .01)), (.114, rectangle(.06, .062, .01))],
            [rubber]*3)
    shaft = rectangle(.04, .04, .005)
    extrude("Enamel post", 2, (x, 0), [(.11, shaft), (1.036, shaft)], [white])
    extrude("Pyramid cap", 2, (x, 0),
            [(1.034, rectangle(.047, .047)), (1.051, rectangle(.047, .047)),
             (1.079, rectangle(.012, .012))], [white, white])
    for side in (-1, 1):
        for name, mat, size, depth in [
            ("Reflector housing", steel, rectangle(.075, .027, .006), .045),
            ("Prismatic amber", amber, rectangle(.067, .022, .004), .048),
        ]:
            a, b = sorted((side*.039, side*depth))
            extrude(name, 1, (.942, x), [(a, size), (b, size)], [mat])


def urban_panel():
    for z in (.166, .972):
        extrude("White rail", 0, (0, z),
                [(x, rectangle(.022, .023, .004)) for x in (0, 1, 2, 3)], [white]*3)
    bar = rectangle(.012, .012)
    for i in range(19):
        extrude("Sleeved picket", 2, (.27+i*.14, 0),
                [(.187, bar), (.415, bar), (.951, bar)], [blue, white], caps=False)


def highway_post(x):
    extrude("Tubular steel post", 2, (x, 0),
            [(0, circle(.058, 12)), (.795, circle(.058, 12)),
             (.795, circle(.062, 12)), (.81, circle(.062, 12)), (.818, circle(.052, 12))],
            [green, dark_green, green, green])
    for side in (-1, 1):
        a, b = sorted((side*.051, side*.078))
        extrude("Anchor bolt", 1, (.623, x),
                [(a, circle(.019, 6)), (b, circle(.019, 6))], [steel])


def highway_panel():
    # Folded returns, two raised ribs and a recessed bolt line on each face.
    outer = [(.065, .462), (.065, .484), (.118, .517), (.124, .528),
             (.124, .554), (.118, .565), (.061, .602), (.061, .644),
             (.118, .681), (.124, .692), (.124, .718), (.118, .729),
             (.065, .762), (.065, .784)]
    profile = outer + [(y-.005, z) for y, z in reversed(outer)]
    for side in (-1, 1):
        section = [(side*y, z) for y, z in profile[::side]]
        extrude("Twin rib beam", 0, (0, 0),
                [(x, section) for x in (0, 1, 2, 3)], [green]*3)


for style, post, panel, offset in [
    ("urban", urban_post, urban_panel, -.65),
    ("highway", highway_post, highway_panel, .65),
]:
    for end in (False, True):
        key = style + ("_end" if end else "")
        collection = bpy.data.collections.new(key)
        bpy.context.scene.collection.children.link(collection)
        objects = []
        post(2.875 if end else .125)
        if not end:
            panel()
        bpy.context.view_layer.update()
        points = [v.co for obj in objects for v in obj.data.vertices]
        assert all(0 <= p.x <= 3 and abs(p.y) <= .125 and p.z >= 0 for p in points)
        export_mesh(key, objects)
        # Separate the two assembled styles only for the artist's view.
        for obj in objects:
            obj.location.y = offset

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "rails.blend"), compress=True)
