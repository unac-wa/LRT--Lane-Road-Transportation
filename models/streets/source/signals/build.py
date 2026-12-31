"""Original Pujiang street signal family. Run with Blender -b --factory-startup -P."""
from math import cos, sin, pi, hypot
from pathlib import Path
import json
import sys
import bpy

DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(DIR.parent))
from finish import finish


def surface(name, color, rough, metal=0):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*color, 1)
    mat.roughness, mat.metallic = rough, metal
    return mat


def group(name):
    global collection
    collection = bpy.data.collections.new("signal_" + name)
    bpy.context.scene.collection.children.link(collection)
    groups[collection.name] = []


def part(name, verts, faces, mat):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.materials.append(mat)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    collection.objects.link(obj)
    groups[collection.name].append(obj)
    if high:
        bevel = obj.modifiers.new("Edge roll", 'BEVEL')
        bevel.width = .0014
        bevel.segments = 3
        bevel.limit_method = 'ANGLE'
    return obj


def profile(name, rings, mat, capped=True, closed=False):
    # Rings advance from rear to face, or from foot to crown.
    n = len(rings[0])
    end = (len(rings)-1)*n
    faces = []
    if capped:
        faces += [tuple(reversed(range(n))), tuple(range(end, end+n))]
    for k in range(0, end+n if closed else end, n):
        for i in range(n):
            a, b = k+i, k+(i+1) % n
            faces.append((a, b, (b+n) % (end+n), (a+n) % (end+n)))
    return part(name, sum(rings, []), faces, mat)


def circle(r, n):
    return [(r*cos(i*2*pi/n), r*sin(i*2*pi/n)) for i in range(n)]


def tube(name, levels, mat, x=0, y=0, n=12):
    return profile(name, [[(x+u, y+v, z) for u, v in circle(r, 48 if high else n)]
                          for z, r in levels], mat)


def disk(name, x, z, levels, mat, n=20, cap=True):
    return profile(name, [[(x+u, -d, z+v) for u, v in circle(r, 64 if high else n)]
                          for d, r in levels], mat, cap)


def outline(width, height, radius):
    a, b = width/2, height/2
    points = [(a,b), (-a,b), (-a,-b), (a,-b)]
    if radius and not block:
        steps = 8 if high else 2
        points = []
        for j, (sx, sy) in enumerate(((1,1),(-1,1),(-1,-1),(1,-1))):
            for i in range(steps+1):
                angle = (j+i/steps)*pi/2
                points.append((sx*(a-radius)+radius*cos(angle),
                               sy*(b-radius)+radius*sin(angle)))
    return points


def panel(name, x, z, width, height, rear, face, mat, radius=0):
    points = outline(width, height, radius)
    return profile(name, [[(x+u, -d, z+v) for u, v in points] for d in (rear,face)], mat)


def surround(name, width, height, radius, levels, mat):
    # Continuous rolled edge with a recessed inner return.
    rings = [[(x, -d, z) for x, z in outline(width-2*i, height-2*i, radius-i)]
             for d, i in levels]
    profile(name, rings, mat, capped=False, closed=True)


def hood(x, z, r):
    # Semi-open visor, shorter at the sides to keep low sightlines clear.
    steps = 56 if high else 14
    verts, faces = [], []
    for i in range(steps+1):
        t = -.32 + (pi+.64)*i/steps
        depth = .132 + r*(.92 + .65*sin(t))
        for radius, d in ((r,.117), (r,depth), (r-.005,depth), (r-.005,.117)):
            verts.append((x+radius*cos(t), -d, z+radius*sin(t)))
        if i:
            for j in range(4):
                a, b = (i-1)*4+j, (i-1)*4+(j+1)%4
                faces.append((a, a+4, b+4, b))
    faces += [(0,1,2,3), (-1+len(verts), -2+len(verts), -3+len(verts), -4+len(verts))]
    obj = part("Cutaway hood", verts, faces, black)
    for face in obj.data.polygons[:4*steps]:
        face.use_smooth = face.index % 2 == 0
    for e in obj.data.edges:
        if e.vertices[0] % 4 == e.vertices[1] % 4:
            e.use_edge_sharp = True


def hanger(bike):
    # The runtime beam sits 250 mm behind the head. The tall hanger
    # reaches both the lower, curved root and the level tip of the beam.
    h = .19 if bike else .57
    panel("Hanger", 0, h-.121, .108, .315, -.178, -.087, paint, .015)
    panel("Saddle", 0, h-.067, .103, .267, -.256, -.177, steel, .012)
    panel("Clamp return", 0, h-.067, .073, .267, -.34, -.255, paint, .009)
    for z in (h+.045, h-.179):
        disk("Clamp bolt", 0, z, [(-.353,.014),(-.340,.014)], steel, 6)


def head(style, width, height, positions, r):
    group(style)
    bike = style == "bike"
    panel("Rear enclosure", 0, 0, width-.052, height-.048, -.101, .086, black, .036)
    panel("Mask", 0, 0, width-.016, height-.016, .073, .097, carbon, .028)
    if not block:
        surround("Silver border", width, height, .036,
                 [(.070,0),(.111,0),(.116,.004),(.116,.017),(.111,.020),(.070,.020)], alloy)
        panel("Rear gasket", 0, 0, width-.076, height-.074, -.108, -.100, carbon, .024)
        panel("Service hatch", 0, 0, width-.090, height-.088, -.116, -.107, black, .019)
        for z in (-.29*height, .29*height):
            panel("Hinge", -.5*width+.048, z, .032, .070, -.124, -.09, steel, .005)
            disk("Quarter turn latch", .5*width-.066, z, [(-.121,.009),(-.115,.010)], steel, 6)
        if style == "walk":
            for z in (-.23,.23):
                panel("Pole cleat", 0, z, .076, .044, -.177, -.116, steel)
                tube("Split clamp", [(z-.023,.068),(z+.023,.068)], steel, y=.18)
        else:
            hanger(bike)
        if style == "car":
            for z in (-.27,.27):
                panel("Module door", 0, z, .36,.264,.096,.112,black,.012)
                for x in (-.165,.165):
                    disk("Door rivet", x,z,[(.111,.006),(.115,.006)],steel,6)
            panel("Display gasket", 0,0,.280,.263,.096,.124,black,.014)
            panel("Smoked display", 0,0,.258,.243,.123,.129,glass,.006)
        if high:
            for x in (-width/2+.032, width/2-.032):
                for z in (-height/2+.033,height/2-.033):
                    disk("Stainless fastener", x,z,[(.096,.007),(.102,.006)],alloy)
            for z in (-.052,0,.052):
                panel("Cooling fin", 0,z,width-.167,.009,-.13,-.116,black)
    for x,z in positions:
        disk("Smoked lens", x, z, [(.096,r+.004),(.126,r),(.129,r*.8)], glass, 20)
        if not block:
            disk("Retaining bezel", x,z,[(.096,r+.014),(.130,r+.012),(.133,r),(.124,r)],
                 carbon, 20, False)
            hood(x,z,r+.016)
    if style != "walk":
        panel("Waiting area lens", 0,-.118 if bike else -.455,
              .29,.042,.096,.129,glass,.008)


def beam(name, levels, mat, n=10):
    # x is normalized span, y (rear) and z (height) are metres.
    rings = [[(x-.5, y, h+z) for y,z in circle(r, 48 if high else n)]
             for x,h,r in levels]
    profile(name, rings, mat)


def arm():
    group("arm")
    sections = [(0,-.13,.087),(.3,0,.068),(1,0,.044)]
    if not block:
        steps = 20 if high else 4
        sections = [(.3*i/steps, -.13*(1-i/steps)**2, .087-.019*i/steps)
                    for i in range(steps+1)] + [(.998,0,.044)]
        sections[0] = (.001,-.13,.087)
    beam("Swept boom", sections, paint)
    beam("Diagonal stay", [(0,.39,.033),(.39,.012,.024)], paint, 8)
    if not block:
        beam("Brace shoe", [(.362,0,.065),(.368,0,.077),(.408,0,.077),(.414,0,.065)], steel)
        beam("End plug", [(.988,0,.047),(1,0,.047)], steel)
        beam("Root sleeve", [(0,-.13,.098),(.022,-.112,.098)], alloy)


def mast(short):
    group("post" if short else "mast")
    h, r = (2.92,.056) if short else (7.15,.115)
    tube("Tapered shaft", [(.02,1.18*r),(h-.018,.84*r)], paint)
    if block:
        return
    boot = .335 if short else .60
    tube("Foundation flange", [(0,1.96*r),(.039,1.96*r),(.047,1.84*r)], steel)
    tube("Flared base", [(.047,1.59*r),(.082,1.59*r),(.13,1.42*r),
                         (boot,1.42*r),(boot+.032,1.22*r)], paint)
    tube("Base band", [(boot-.063,1.45*r),(boot-.031,1.45*r)], steel)
    tube("Brushed trim", [(boot-.026,1.45*r),(boot-.017,1.45*r)], alloy)
    tube("Crown", [(h-.041,.91*r),(h-.012,.91*r),(h,.70*r)], steel)
    if not short:
        for z, height in ((6.52,.216),(7.04,.096)):
            tube("Arm collar", [(z-height*.5,.112),(z+height*.5,.112)], alloy)
            panel("Arm socket", 0, z, .181, height, -.276, -.067, paint, .014)
            panel("Arm end cap", 0, z, .206, height+.016, -.296, -.271, steel, .012)
            for x in (-.076,.076):
                disk("Arm bolt", x, z, [(-.311,.014),(-.295,.014)], alloy, 6)
        panel("Access hatch",0,.313,.105,.309,1.21*r,1.475*r,steel,.024)
        panel("Access cover",0,.313,.086,.283,1.475*r,1.49*r,paint,.016)
    for x,y in circle(1.735*r,6 if high else 4):
        tube("Anchor nut", [(.046,.111*r),(.064,.111*r)], alloy, x,y,6)


def glyph(style):
    group(style)
    def stroke(a, b, w):
        dx, dz = b[0]-a[0], b[1]-a[1]
        factor = w/(2*hypot(dx,dz))
        u, v = -dz*factor, dx*factor
        verts = [(x+i*u, 0, z+i*v) for (x,z),i in ((a,-1),(b,-1),(b,1),(a,1))]
        part("LED strip",verts,[(0,1,2,3)],diode)
    def line(width, *points):
        for a,b in zip(points, points[1:]):
            stroke(a,b,width)
    if style == "cycle":
        for x in (-.042,.042):
            # Front-facing annulus.
            disk("Wheel",x,-.014,[(0,.026),(0,.018)],diode,16,False)
        line(.007,(-.042,-.014),(-.021,.021),(.026,.021),(.042,-.014))
        line(.007,(-.042,-.014),(0,-.014),(.026,.021),(.021,.035),(.039,.035))
        line(.008,(-.028,.026),(-.01,.026))
        line(.007,(-.021,.024),(0,-.014))
    elif style == "stride":
        disk("Head",.014,.070,[(-.002,.018),(0,.018)],diode,12)
        line(.029,(.007,.049),(-.009,-.013))
        line(.016,(-.053,-.010),(-.033,.029),(.007,.041),(.028,.005),(.055,0))
        line(.021,(-.007,-.008),(-.03,-.059),(-.06,-.076))
        line(.021,(-.011,-.01),(.028,-.034),(.04,-.084))
    else:
        disk("Head",0,.071,[(-.002,.018),(0,.018)],diode,12)
        line(.038,(0,.046),(0,-.023))
        line(.014,(-.032,-.023),(-.032,.031),(0,.039),(.032,.031),(.032,-.023))
        for x in [-.012,.012]:
            line(.018,(x,-.018),(x,-.085))


def build(stage):
    global high, block, groups, paint, black, steel, alloy, carbon, glass, diode
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.filepaths.save_version = 0
    groups = {}
    high, block = stage == "03_high", stage == "02_block"
    paint = surface("Porcelain white enamel",(.72,.735,.72),.35,.13)
    black = surface("Black powdercoat",(.013,.015,.019),.48,.12)
    steel = surface("Bead blasted steel",(.285,.326,.35),.45,.48)
    alloy = surface("Silver trim",(.77,.79,.80),.32,.29)
    carbon = surface("Black polymer",(.006,.008,.010),.64)
    glass = surface("Lens",(.018,.022,.028),.25)
    diode = surface("Glow LED",(.43,.91,.62),.31)
    head("car", .42,1.02, [(0,.27),(0,-.27)], .115)
    head("walk", .38,.68, [(0,.16),(0,-.16)], .115)
    head("bike", .73,.32, [(-.22,0),(0,0),(.22,0)], .085)
    mast(False)
    mast(True)
    arm()
    for style in ("stop","stride","cycle"):
        glyph(style)
    for i, objects in enumerate(groups.values()):
        for obj in objects:
            obj.location.x = i*1.1
    bpy.ops.wm.save_as_mainfile(filepath=str(DIR / (stage+".blend")))
    for objects in groups.values():
        for obj in objects:
            obj.location.x = 0


if __name__ == "__main__":
    for stage in ["02_block","03_high","04_low"]:
        build(stage)
    finish(__file__, groups)

    # The low meshes have no modifiers. Reuse their vertex buffers for the silhouette LOD.
    keep = {"Mask", "Rear enclosure", "Tapered shaft", "Flared base", "Pole cleat",
            "Swept boom", "Diagonal stay", "Hanger", "Saddle", "Arm socket"}
    for style in ("car", "bike", "walk", "mast", "post", "arm"):
        key = "signal_" + style
        path = DIR / (key + ".mesh.json")
        vertices, indices = json.loads(path.read_text(encoding="utf8"))
        lod, offset = [], 0
        for obj in groups[key]:
            obj.data.calc_loop_triangles()
            size = 3*len(obj.data.loop_triangles)
            if obj.name.split(".")[0] in keep:
                lod.extend(indices[offset:offset+size])
            offset += size
        assert offset == len(indices) and 0 < len(lod) < offset
        path.write_text(json.dumps([vertices,indices,lod]), encoding="utf8")
        print("LOD", key, len(lod)//3, "tris")
