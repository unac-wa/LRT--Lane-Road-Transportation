"""Rebuild the three pavement fixtures in Blender background mode. Dimensions in mm."""
from math import cos, sin, tau
from os import environ
from pathlib import Path
import sys
import bpy

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
sys.dont_write_bytecode = True
from finish import finish


def paint(name, code, roughness=.44, metallic=.24):
    material = bpy.data.materials.new(name)
    rgb = [int(code[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    material.diffuse_color = (*[v / 12.92 if v <= .04045 else ((v+.055)/1.055)**2.4 for v in rgb], 1)
    material.roughness, material.metallic = roughness, metallic
    return material


def rectangle(width, height, corner=0):
    a, b, d = width / 2, height / 2, corner
    if not d:
        return [(-a, -b), (a, -b), (a, b), (-a, b)]
    return [(-a+d, -b), (a-d, -b), (a, -b+d), (a, b-d),
            (a-d, b), (-a+d, b), (-a, b-d), (-a, -b+d)]


def circle(radius, count=12):
    count *= 6 if high else 1
    return [(radius*cos(tau*i/count), radius*sin(tau*i/count)) for i in range(count)]


def mesh_object(label, verts, faces, colors, bevel=0):
    data = bpy.data.meshes.new(label)
    data.from_pydata([tuple(v*.001 for v in p) for p in verts], [], faces)
    for color in dict.fromkeys(colors):
        data.materials.append(color)
    for face, color in zip(data.polygons, colors, strict=True):
        face.material_index = data.materials.find(color.name)
    data.update()
    assert not data.validate() and all(p.area > 0 for p in data.polygons), label
    obj = bpy.data.objects.new(label, data)
    collection.objects.link(obj)
    if high and bevel:
        edge = obj.modifiers.new('Rolled edges', 'BEVEL')
        edge.width, edge.segments, edge.harden_normals = bevel*.001, 4, True
        obj.modifiers.new('Panel normals', 'WEIGHTED_NORMAL')
    return obj


def sweep(label, axis, center, sections, colors, bevel=0):
    """Extrude counter-clockwise sections along X, Y or Z."""
    n = len(sections[0][1])
    vertices, faces, paints = [], [], []
    for i, (distance, shape) in enumerate(sections):
        assert len(shape) == n
        for u, v in shape:
            xyz = [distance, u + center[0], v + center[1]]
            vertices.append(xyz[-axis:] + xyz[:-axis])
        if i:
            for j in range(n):
                a, b = (i-1)*n+j, (i-1)*n+(j+1)%n
                faces.append((a, b, b+n, a+n))
                paints.append(colors[i-1])
    faces.extend((tuple(reversed(range(n))), tuple(range(len(vertices)-n, len(vertices)))))
    paints.extend((colors[0], colors[-1]))
    return mesh_object(label, vertices, faces, paints, bevel)


def panel(label, center, size, color, bevel=1.5, corner=0):
    x, y, z = center
    depth, width, height = size
    shape = rectangle(width, height, corner)
    return sweep(label, 0, (y, z), [(x-depth/2, shape), (x+depth/2, shape)], [color], bevel)


def decal(label, x, y, z, shape, color):
    area = sum(u*b-v*a for (u, v), (a, b) in zip(shape, shape[1:] + shape[:1]))
    indices = tuple(range(len(shape)))
    mesh_object(label, [(x, y+u, z+v) for u, v in shape],
                [indices if area > 0 else indices[::-1]], [color])


def print_label(label, x, y, z, text, height, color, top=False):
    # Convert lettering to planar geometry so it also exports with the fixture's vertex colors.
    curve = bpy.data.curves.new(label, 'FONT')
    curve.body, curve.font = text, label_font
    curve.resolution_u = 2
    glyphs = bpy.data.objects.new(label, curve)
    collection.objects.link(glyphs)
    bpy.context.view_layer.update()
    graph = bpy.context.evaluated_depsgraph_get()
    font_mesh = bpy.data.meshes.new_from_object(glyphs.evaluated_get(graph))
    points = [v.co.copy() for v in font_mesh.vertices]
    left, right = min(p.x for p in points), max(p.x for p in points)
    bottom, upper = min(p.y for p in points), max(p.y for p in points)
    scale = height / (upper - bottom)
    u0, v0 = (left + right) / 2, (bottom + upper) / 2
    vertices = []
    for p in points:
        u, v = (p.x - u0) * scale, (p.y - v0) * scale
        vertices.append((x - v, y + u, z) if top else (x, y + u, z + v))
    faces = [tuple(p.vertices) for p in font_mesh.polygons]
    mesh_object(label, vertices, faces, [color] * len(faces))
    bpy.data.meshes.remove(font_mesh)
    bpy.data.objects.remove(glyphs, do_unlink=True)
    bpy.data.curves.remove(curve)


def bin_front(y, color, recyclable, mid):
    panel('Service hatch', (173, y, 407), (12, 421, 686), paint_gray, 3, 8)
    panel('Identification strip', (179.6, y, 724), (1.2, 414, 39), color, .4)
    panel('Inner flap', (11, y, 854), (8, 399, 176), dark, 1.5)
    sill = [(751,18), (769,18), (775,163), (761,176), (754,176)]
    sweep('Folded stainless sill', 1, (0,0), [(y-204,sill), (y+204,sill)], [silver], 1.7)
    decal('Sorting label', 179.3, y, 494, rectangle(223, 252, 8), color)
    if mid:
        return
    lock = circle(13, 8)
    sweep('Barrel lock', 0, (y, 681), [(179, lock), (182, lock), (185, circle(10, 8))], [silver, rim])
    decal('Keyway', 185.15, y, 681, rectangle(2.6, 10), dark)
    arrow = [(-13,-11),(-5,-21),(1,-22),(10,-10),(14,-13),(13,-2),
             (2,-4),(6,-7),(0,-15),(-7,-7)]
    for i in range(3):
        c, s = cos(i*tau/3), sin(i*tau/3)
        decal('Classification arrow', 179.5, y, 566, [(2*(c*u-s*v), -2*(s*u+c*v)) for u,v in arrow], white)
    if not recyclable:
        down_arrow = [(-3,8),(3,8),(3,-1),(7,-1),(0,-10),(-7,-1),(-3,-1)]
        for offset in (-11, 11):
            decal('Residual waste arrow', 179.5, y + offset, 523, down_arrow, white)
    print_label('Chinese classification', 179.5, y, 495, '可回收物' if recyclable else '干垃圾', 31, white)
    print_label('English classification', 179.5, y, 464,
                'RECYCLABLE WASTE' if recyclable else 'RESIDUAL WASTE', 9, white)
    decal('Label keyline', 179.5, y, 449, rectangle(150, 1.1), white)
    if recyclable:
        decal('Bottle', 179.5, y-49, 415, [(-11,-19),(11,-19),(11,10),(5,16),(5,24),
              (-5,24),(-5,16),(-11,10)], white)
        decal('Can', 179.5, y, 415, rectangle(24, 34, 3), white)
        decal('Can rim', 179.7, y, 425, rectangle(24, 2), blue)
        decal('Carton', 179.5, y+49, 415, [(-12,-17),(12,-17),(12,12),(4,20),(-8,20),(-12,10)], white)
    else:
        decal('Tissue', 179.5, y-49, 415, [(-16,-13),(10,-14),(16,-4),(13,11),(2,15),
              (-7,12),(-14,16),(-13,4)], white)
        decal('Mask', 179.5, y, 415, rectangle(27, 18, 3), white)
        for inset in (-5, 0, 5):
            decal('Mask pleat', 179.7, y, 415+inset, rectangle(21, 1), bin_black)
        decal('Takeaway cup', 179.5, y+49, 415, [(-8,-15),(8,-15),(12,12),(-12,12)], white)
        decal('Cup lid', 179.5, y+49, 431, rectangle(28, 4, 1), white)
    if high:
        for side in (-1, 1):
            for z in (136, 634):
                head = circle(5, 6)
                sweep('Hex screw', 0, (y + side*191, z), [(179, head), (181, head)], [silver], .6)
        for z in range(124, 181, 12):
            decal('Drain', 179.2, y, z, rectangle(271, 3, 1), dark)


def make_bin(mid=False):
    # Standard simple-opening variant, 950 × 380 × 1000 mm.
    panel('Plinth', (0,0,28), (324,897,56), graphite, 3, 9)
    panel('Lower body', (-5,0,401), (344,920,700), graphite, 6, 9)
    sweep('Canopy', 2, (0,0), [(939,rectangle(380,950,12)), (953,rectangle(380,950,12)),
          (989,rectangle(380,950,12)), (1000,rectangle(360,930,10))], [graphite,silver,silver], 3)
    if block:
        for y in (-443, 0, 443):
            panel('Jamb', (0,y,846), (350,30,190), graphite)
        return
    panel('Back shield', (-171,0,846), (11,920,190), paint_gray, 2)
    for y, width in [(-443, 34), (0, 46), (443, 34)]:
        panel('Jamb', (0,y,846), (350,width,190), paint_gray, 3)
    for y, color, recyclable in [(-227, blue, True), (227, bin_black, False)]:
        bin_front(y, color, recyclable, mid)
    if not mid:
        print_label('Sorting reminder', 0, 0, 1000.22, '分类投放  共护环境', 20, graphite, top=True)


def louvres(y, z, number, side=0):
    width = 252 if side else 320
    if side:
        panel('Intake', (0,side*544,z), (width,2,number*27), dark)
    else:
        panel('Intake', (208,y,z), (2,width,number*27), dark)
    for i in range(number):
        h = z + (i-(number-1)/2)*27
        fold = [(0,-8), (16,-8), (0,10)]
        if side:
            shape = [(u, v) for u,v in fold] if side > 0 else [(-u,v) for u,v in reversed(fold)]
            sweep('Side louvre', 0, (side*545,h), [(-width/2,shape), (width/2,shape)], [rim], 1)
        else:
            shape = [(b,a) for a,b in reversed(fold)]
            sweep('Door louvre', 1, (h,209), [(y-width/2,shape), (y+width/2,shape)], [rim], 1)


def make_cabinet():
    panel('Concrete footing', (0,0,52.5), (406,1025,105), concrete, 6)
    panel('Enclosure', (-10,0,737.5), (400,1086,1265), graphite, 5)
    if block:
        panel('Rain hood', (0,0,1410), (480,1150,80), silver)
        return
    sweep('Rain hood', 2, (0,0), [(1370,rectangle(480,1150,10)), (1407,rectangle(480,1150,10)),
          (1450,rectangle(410,1074,10))], [graphite,silver], 5)
    panel('Trim', (192,0,1352), (4,1050,9), green)
    for side in (-1,1):
        y = side*267
        panel('Service door', (198.5,y,741), (17,520,1166), paint_gray, 5, 8)
        louvres(y,1174,5)
        louvres(y,342,9)
        louvres(0,364,7,side)
        for z in (260,1222):
            shape = circle(10, 6)
            sweep('Pivot', 2, (201, side*528), [(z-40,shape), (z+40,shape)], [silver], 1)
        if high:
            louvres(0,1142,7,side)
            for z in (260,1222):
                for dz in (-29,29):
                    panel('Hinge leaf', (209,side*505,z+dz), (4,36,16), rim)
    panel('Escutcheon', (211,59,750), (8,44,160), dark, 3, 6)
    panel('Lever', (224,59,765), (18,26,104), silver, 5, 4)
    decal('Cylinder', 216,59,691, circle(10,8), silver)
    decal('Keyway', 217,59,691, rectangle(3,11), dark)
    for x,k,color in [(208,1,dark), (209,.85,yellow)]:
        decal('Voltage sign', x,-267,851, [(-104*k,-59*k), (104*k,-59*k), (0,120*k)], color)
    decal('Lightning', 210,-267,851, [(0,64),(-31,-2),(0,-2),(-18,-45),(36,13),(4,13),(21,64)], dark)
    decal('Inventory plate', 208,302,956, rectangle(166,70,4), silver)
    for z,w in [(975,144),(960,98),(944,72),(935,130)]:
        decal('ID', 209,230+w/2,z, rectangle(w,5), graphite)


def make_bollard(mid=False):
    profile = [(0,57,window_gray),(646,57,fluorescent),(676,57,window_gray),
               (714,57,fluorescent),(744,57,window_gray),(779,57,window_gray),
               (792,54,window_gray),(800,44,window_gray)]
    if block:
        profile = [(0,57,window_gray), (800,57,window_gray)]
    if high:
        profile[5:6] = [(772,57,window_gray),(774,56,window_gray),(776,57,window_gray),
                        (782,57,window_gray)]
    if mid:
        profile[5:] = [(800,54,window_gray)]
    sides = 8 if mid else 12 if block else 24
    sections = []
    for z, radius, _ in profile:
        shape = circle(radius, sides)
        # Four shallow slots in the formed top collar.
        if 774 <= z <= 792:
            for i in range(0, len(shape), len(shape)//4):
                x, y = shape[i]
                shape[i] = (x * .974, y * .974)
        sections.append((z, shape))
    tube = sweep('Reflective post', 2, (0,0), sections, [mat for _,_,mat in profile[:-1]])
    for face in list(tube.data.polygons)[:-2]:
        face.use_smooth = True
    for edge in tube.data.edges:
        a,b = (tube.data.vertices[i].co for i in edge.vertices)
        edge.use_edge_sharp = a.z == b.z and a.z in (0, tube.data.vertices[-1].co.z)


for stage in ('02_block', '03_high', '04_low'):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.filepaths.save_version = 0
    block, high = stage == '02_block', stage == '03_high'
    graphite = paint('Graphite', '303c44')
    paint_gray = paint('Enamel', '49545c')
    dark = paint('Carbon', '131c21', .58, .05)
    rim = paint('Fold', '64747e')
    silver = paint('Brushed steel', 'aebbc1', .34, .7)
    concrete = paint('Footing', '999e9f', .85, 0)
    blue = paint('Recycling blue', '173b6b', .49, 0)
    bin_black = paint('Residual waste black', '2c2b28', .49, 0)
    green = paint('Cabinet green trim', '158573', .34, .05)
    yellow = paint('Reflective amber', 'ffbe24', .26, .12)
    fluorescent = paint('Fluorescent yellow film', 'e8f233', .35, 0)
    window_gray = paint('Window grey RAL 7040', '9da3a6', .46, .22)
    white = paint('Silkscreen', 'f3f7f6', .57, 0)
    if not block:
        label_path = Path(environ.get('ROADBUILDER_LABEL_FONT', 'C:/Windows/Fonts/simhei.ttf'))
        label_font = bpy.data.fonts.load(str(label_path))
    variants = [('bin', make_bin, -1.4), ('cabinet', make_cabinet, 0), ('bollard', make_bollard, 1.05)]
    if stage == '04_low':
        variants.extend([('bin_mid', lambda: make_bin(mid=True), 2.1),
                         ('bollard_mid', lambda: make_bollard(mid=True), 3.1)])
    groups = {}
    for key, build, offset in variants:
        collection = bpy.data.collections.new(key)
        bpy.context.scene.collection.children.link(collection)
        build()
        groups[key] = list(collection.objects)
        for obj in groups[key]:
            obj.location.y = offset
    bpy.context.view_layer.update()
    bpy.ops.wm.save_as_mainfile(filepath=str(HERE / (stage + '.blend')), compress=True)

for objects in groups.values():
    for obj in objects:
        obj.location.y = 0
finish(__file__, groups)
