"""Generate both static lamp families with Blender -b -P lamps.py.

All meshes share the flange centre as origin. +X is the road, +Z is up.
Toggle the named collections to inspect variants at their common origin.
"""
import math
from pathlib import Path
import sys

import bpy
import bmesh
from mathutils import Vector, Quaternion

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(HERE.parent))
from finish import finish


def material(name, color, roughness=.39, metallic=.32):
    m = bpy.data.materials.new(name)
    m.diffuse_color = (*color, 1)
    m.roughness = roughness
    m.metallic = metallic
    return m


def circle(radius, count, phase=0):
    return [(radius * math.cos(phase + i*math.tau/count),
             radius * math.sin(phase + i*math.tau/count)) for i in range(count)]


def rect(a, b, cut=0):
    if not cut:
        return [(-a, -b), (a, -b), (a, b), (-a, b)]
    return [(-a+cut, -b), (a-cut, -b), (a, -b+cut), (a, b-cut),
            (a-cut, b), (-a+cut, b), (-a, b-cut), (-a, -b+cut)]


def section(point, profile, direction=(0, 0, 1)):
    # All sweep paths lie in the XZ plane.
    u = Vector((direction[2], 0, -direction[0])).normalized()
    return [Vector(point) + u*a + Vector((0, b, 0)) for a, b in profile]


def sweep(label, rings, coats, round_sides=False, bevel=0):
    n = len(rings[0])
    faces, paints = [], []
    for i, coat in enumerate(coats):
        for j in range(n):
            a, b = i*n+j, i*n+(j+1) % n
            faces.append((a, b, b+n, a+n))
            paints.append(coat)
    faces += [tuple(reversed(range(n))), tuple(range(n*len(coats), n*len(rings)))]
    paints += [coats[0], coats[-1]]
    mesh = bpy.data.meshes.new(label)
    mesh.from_pydata([p for ring in rings for p in ring], [], faces)
    for mat in dict.fromkeys(paints):
        mesh.materials.append(mat)
    for face, mat in zip(mesh.polygons, paints):
        face.material_index = mesh.materials.find(mat.name)
        face.use_smooth = round_sides and face.index < len(faces)-2
    mesh.update()
    assert not mesh.validate() and min(p.area for p in mesh.polygons) > 1e-9, label
    bm = bmesh.new()
    bm.from_mesh(mesh)
    assert bm.calc_volume(signed=True) > 0 and all(e.is_manifold for e in bm.edges)
    bm.free()
    obj = bpy.data.objects.new(label, mesh)
    target.objects.link(obj)
    if high and bevel:
        mod = obj.modifiers.new('Rolled edges', 'BEVEL')
        mod.width, mod.segments, mod.limit_method = bevel, 4, 'ANGLE'
        mod.harden_normals = True
    return obj


def mast(name, profile, count):
    rings = [section((0, 0, z), circle(r, count)) for z, r, _ in profile]
    sweep(name, rings, [m for _, _, m in profile[1:]], True, .001)


def solid(label, start, end, profile, mat, bevel=.001, smooth=False):
    axis = Vector(end) - Vector(start)
    sweep(label, [section(p, profile, axis) for p in (start, end)], [mat], smooth, bevel)


def pedestal(k):
    plate = [section((0, 0, z), rect(r*k, r*k, .032*k))
             for z, r in [(0, .197), (.028, .197), (.036, .185)]]
    sweep('Chamfered flange', plate, [graphite, enamel], bevel=.002)
    for x in (-.135*k, .135*k):
        for y in (-.135*k, .135*k):
            if high:
                solid('Washer', (x, y, .036), (x, y, .041), circle(.027, 32), steel)
                solid('Stud', (x, y, .062), (x, y, .072), circle(.011, 24), steel)
            solid('Anchor nut', (x, y, .041 if high else .036), (x, y, .064),
                  circle(.022, 6), steel)
    door = [section((-x*k, 0, .69*k), rect(h*k, w*k, .018*k), (-1, 0, 0))
            for x, h, w in [(.08, .237, .061), (.114, .237, .061), (.119, .229, .053)]]
    sweep('Service hatch', door, [rubber, enamel], bevel=.001)
    for z in (.50*k, .88*k):
        solid('Quarter-turn latch', (-.119*k, 0, z), (-.124*k, 0, z),
              circle(.009, 24 if high else 6), steel)
        if high:
            solid('Key slot', (-.124*k, 0, z), (-.1245*k, 0, z),
                  rect(.005, .001), rubber, .0001)


def pole(local, compact):
    k = .86 if local else 1
    top = 6 if local else 7.44
    if compact:
        mast('Pole', [(0, .132*k, None), (1.33*k, .103*k, graphite),
                      (1.42*k, .093*k, teal), (top, .06*k, silver)], 6)
        return
    pedestal(k)
    mast('Column', [(.036, .145*k, None), (.07, .145*k, graphite),
                    (.145*k, .111*k, enamel), (1.30*k, .111*k, graphite),
                    (1.318*k, .111*k, silver), (1.332*k, .111*k, graphite),
                    (1.377*k, .111*k, teal), (1.40*k, .111*k, graphite),
                    (1.455*k, .089*k, enamel), (top-.09, .058*k, silver),
                    (top, .058*k, graphite)], 48 if high else 12)
    h = 5.55 if local else 7.32
    mast('Arm clamp', [(h, .071*k, None), (h+.026, .074*k, graphite),
                       (h+.060, .074*k, teal), (top+.02, .074*k, graphite),
                       (top+.036, .064*k, enamel)], 48 if high else 10)


def bracket(local, compact):
    n = 32 if high else (5 if compact else 8)
    if local:
        solid('Short outreach', (0, 0, 5.65), (.79, 0, 5.89),
              circle(.042, n), enamel, smooth=True)
        return
    # The tangents meet the tapered post vertically and the head at 6 degrees.
    a, b, c, d = [Vector((x, 0, z)) for x, z in
                  [(0, 7.44), (0, 8.38), (.90, 8.75), (2.38, 8.91)]]
    count = 44 if high else (5 if compact else 12)
    rings = []
    for i in range(count+1):
        t, s = i/count, 1-i/count
        p = a*s**3 + 3*b*s*s*t + 3*c*s*t*t + d*t**3
        tangent = (b-a)*s*s + 2*(c-b)*s*t + (d-c)*t*t
        rings.append(section(p, circle(.059-.021*t, n), tangent))
    sweep('Arched outreach', rings, [silver]*count, True)


def light(local, compact):
    length, width = (.66, .278) if local else (.91, .37)
    start = Vector((.71, 0, 5.885) if local else (2.28, 0, 8.90))
    axis = Vector((1, 0, .065 if local else .05)).normalized()
    up = Vector((-axis.z, 0, axis.x))

    def position(f, y=0, z=0):
        return start + length*f*axis + Vector((0, y, 0)) + z*up

    def panel(name, f, y, z, a, b, depth, mat, cut=0):
        solid(name, position(f, y, z), position(f, y, z+depth),
              rect(a, b, cut), mat, .001)

    # Vary the planform and crown thickness along the luminaire.
    stations = [(0, .43, .052), (.23, .97, .068), (.87, 1, .051), (1, .71, .033)]
    if local:
        stations = [(0, .75, .054), (.15, 1, .061), (.92, 1, .055), (1, .84, .047)]
    rings = [section(position(f, z=h-.059), rect(h, width*w/2, 0 if compact else .018), axis)
             for f, w, h in stations]
    sweep('Die-cast canopy', rings, [enamel, silver, enamel], bevel=.006)
    if compact:
        panel('Lens', .6, 0, -.079, .28*length, width*.36, .02, led)
        return
    panel('Sealed bezel', .59, 0, -.072, .307*length, width*.414, .013, graphite, .018)
    for f in (.445, .735):
        panel('Optic bank', f, 0, -.080, length*.135, width*.352, .008, lens, .006)
        rows, cols = (6, 6) if high else (3, 3)
        for i in range(rows):
            for j in range(cols):
                u = f + ((i+.5)/rows-.5)*.254
                y = ((j+.5)/cols-.5)*width*.67
                radius = min(.105*length/rows, .29*width/cols)
                if high:
                    rings = [section(position(u, y, z), circle(radius*r, 20), up)
                             for z, r in [(-.09, .45), (-.086, .87), (-.08, 1)]]
                    sweep('Prismatic lens', rings, [led, lens], True)
                else:
                    panel('LED cell', u, y, -.085, radius, radius, .005, led)
    for i in range(16 if high else 8):
        f = .28 + .53*i/(15 if high else 7)
        crown = 2*(.068-.017*(f-.23)/.64)-.059
        if local:
            crown = 2*(.061-.006*(f-.15)/.77)-.059
        panel('Cooling rib', f, 0, crown-.003, .006, width*.347, .018, enamel)
    solid('Spigot', position(-.085), position(0), circle(.052, 32 if high else 8), graphite,
          smooth=True)


for stage in ('02_block', '03_high', '04_low'):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.filepaths.save_version = 0
    high = stage == '03_high'
    graphite = material('Graphite powder', (.035, .053, .072))
    enamel = material('Slate enamel', (.084, .110, .136))
    silver = material('Silver pole', (.425, .503, .564), .42, .56)
    steel = material('Zinc fastener', (.42, .46, .49), .32, .74)
    teal = material('Teal stripe', (.022, .266, .245))
    rubber = material('Rubber seal', (.009, .014, .019), .76, 0)
    lens = material('Optical cover', (.78, .81, .76), .19, .02)
    led = material('Glow warm white', (1, .846, .57), .24, 0)
    groups = {}
    for key in ('lamp', 'lamp_local', 'lamp_mid', 'lamp_local_mid'):
        if stage != '04_low' and key.endswith('_mid'):
            continue
        target = bpy.data.collections.new(key)
        bpy.context.scene.collection.children.link(target)
        local = 'local' in key
        compact = key.endswith('_mid') or stage == '02_block'
        pole(local, compact)
        bracket(local, compact)
        light(local, compact)
        groups[key] = list(target.objects)
        target.hide_viewport = target.hide_render = key != 'lamp'
    for area in bpy.context.screen.areas:
        if area.type == 'VIEW_3D':
            view = area.spaces.active
            view.shading.color_type = 'MATERIAL'
            view.region_3d.view_location = (1, 0, 4.5)
            view.region_3d.view_distance = 9.6
            view.region_3d.view_rotation = Quaternion((1, 0, 0), math.pi/2)
            view.region_3d.view_perspective = 'ORTHO'
    bpy.ops.wm.save_as_mainfile(filepath=str(HERE / (stage+'.blend')))

finish(__file__, groups)
