"""Original Pujiang street signal family. Run with Blender -b --factory-startup -P."""
from math import cos, sin, pi, hypot
from pathlib import Path
import json
import sys
import bpy

DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(DIR.parent.parent))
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


def profile(name, rings, mat, capped=True):
    # Rings advance from rear to face, or from foot to crown.
    n = len(rings[0])
    end = (len(rings)-1)*n
    faces = []
    if capped:
        faces += [tuple(reversed(range(n))), tuple(range(end, end+n))]
    for k in range(0, end, n):
        for i in range(n):
            a, b = k+i, k+(i+1) % n
            faces.append((a, b, b+n, a+n))
    return part(name, sum(rings, []), faces, mat)


def circle(r, n):
    return [(r*cos(i*2*pi/n), r*sin(i*2*pi/n)) for i in range(n)]


def tube(name, levels, mat, x=0, y=0, n=12):
    return profile(name, [[(x+u, y+v, z) for u, v in circle(r, 48 if high else n)]
                          for z, r in levels], mat)


def disk(name, x, z, levels, mat, n=20, cap=True):
    return profile(name, [[(x+u, -d, z+v) for u, v in circle(r, 64 if high else n)]
                          for d, r in levels], mat, cap)


def panel(name, x, z, width, height, rear, face, mat, radius=0):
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
    return profile(name, [[(x+u, -d, z+v) for u, v in points] for d in (rear,face)], mat)


def hood(x, z, r):
    # Semi-open visor, shorter at the sides to keep low sightlines clear.
    steps = 44 if high else 10
    verts, faces = [], []
    for i in range(steps+1):
        t = -.20 + (pi+.40)*i/steps
        depth = .132+r*(.78+.63*sin(t))
        for radius, d in ((r,.117), (r,depth), (r-.005,depth), (r-.005,.117)):
            verts.append((x+radius*cos(t), -d, z+radius*sin(t)))
        if i:
            for j in range(4):
                a, b = (i-1)*4+j, (i-1)*4+(j+1)%4
                faces.append((a, a+4, b+4, b))
    faces += [(0,1,2,3), (-1+len(verts), -2+len(verts), -3+len(verts), -4+len(verts))]
    part("Cutaway hood", verts, faces, black)


def head(style, width, height, positions, r):
    group(style)
    panel("Rear enclosure", 0, 0, width-.054, height-.028, -.105, .086, paint, .038)
    panel("Mask", 0, 0, width, height, .078, .106, black, .036)
    if not block:
        panel("Edge reflector", 0, 0, width-.022, height-.022, .106, .109, alloy, .028)
        panel("Anti-glare plate", 0, 0, width-.034, height-.034, .109, .115, carbon, .022)
        panel("Rear hatch", 0, 0, width-.101, height-.092, -.118, -.105, black, .020)
        if style == "walk":
            for z in (-.23,.23):
                panel("Pole cleat", 0, z, .076, .044, -.177, -.117, steel)
                tube("Split clamp", [(z-.023,.068),(z+.023,.068)], steel, y=.18)
        else:
            mount = .19 if style == "bike" else .57
            panel("Saddle", 0, mount-.044, .146, .089, -.092, .092, steel, .014)
        if high:
            for x in (-width/2+.04, width/2-.04):
                for z in (-height/2+.041,height/2-.041):
                    disk("Stainless fastener", x,z,[(.115,.007),(.12,.006)],alloy)
            for z in (-.052,0,.052):
                panel("Cooling fin", 0,z,width-.167,.009,-.13,-.118,paint)
    for x,z in positions:
        disk("Smoked lens", x, z, [(.114,r+.004),(.129,r)], glass, 16)
        if not block:
            disk("Retaining bezel", x,z,[(.114,r+.014),(.133,r+.009),(.133,r),(.128,r)],
                 black, 16, False)
            hood(x,z,r+.016)
    if style != "walk":
        panel("Waiting area lens", 0,-.118 if style == "bike" else -.455,
              .29,.042,.115,.131,glass,.008)


def mast(short):
    group("post" if short else "mast")
    h, r = (2.45,.056) if short else (5.72,.096)
    tube("Tapered shaft", [(.02,1.18*r),(h-.018,.84*r)], paint)
    if block:
        return
    boot = .335 if short else .60
    tube("Foundation flange", [(0,1.96*r),(.039,1.96*r),(.047,1.84*r)], steel)
    tube("Flared base", [(.047,1.59*r),(.082,1.59*r),(.13,1.42*r),
                         (boot,1.42*r),(boot+.032,1.22*r)], paint)
    tube("Enamel band", [(boot-.063,1.45*r),(boot-.031,1.45*r)], accent)
    tube("Brushed trim", [(boot-.026,1.45*r),(boot-.017,1.45*r)], alloy)
    tube("Crown", [(h-.041,.91*r),(h-.012,.91*r),(h,.70*r)], steel)
    if not short:
        tube("Arm collar", [(5.425,.091),(5.435,.116),(5.666,.116),(5.679,.091)], steel)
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
    global high, block, groups, paint, black, steel, alloy, carbon, accent, glass, diode
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.filepaths.save_version = 0
    groups = {}
    high, block = stage == "03_high", stage == "02_block"
    paint = surface("Graphite enamel",(.055,.075,.095),.42,.46)
    black = surface("Black powdercoat",(.021,.026,.032),.55,.22)
    steel = surface("Bead blasted steel",(.134,.172,.20),.43,.54)
    alloy = surface("Silver trim",(.53,.60,.62),.34,.53)
    carbon = surface("Black polymer",(.012,.016,.023),.69)
    accent = surface("Jade enamel",(.021,.318,.333),.42,.25)
    glass = surface("Lens",(.008,.014,.015),.22)
    diode = surface("Glow LED",(.43,.91,.62),.31)
    head("car", .42,1.02, [(0,.27),(0,0),(0,-.27)], .115)
    head("walk", .38,.68, [(0,.16),(0,-.16)], .115)
    head("bike", .73,.32, [(-.22,0),(0,0),(.22,0)], .085)
    mast(False)
    mast(True)
    group("arm")
    arm = tube("Crossbar", [(-.5,.062),(.5,.062)], paint)
    arm.rotation_euler.y = pi/2
    for style in ("stop","stride","cycle"):
        glyph(style)
    for i, objects in enumerate(groups.values()):
        for obj in objects:
            obj.location.x = i*1.1
    bpy.ops.wm.save_as_mainfile(filepath=str(DIR / (stage+".blend")))
    for objects in groups.values():
        for obj in objects:
            obj.location.x = 0


for stage in ["02_block","03_high","04_low"]:
    build(stage)
finish(__file__, groups)

# The low meshes have no modifiers. Reuse their vertex buffers for the silhouette LOD.
keep = {"Mask", "Rear enclosure", "Tapered shaft", "Flared base", "Pole cleat"}
for style in ("car", "bike", "walk", "mast", "post"):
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
