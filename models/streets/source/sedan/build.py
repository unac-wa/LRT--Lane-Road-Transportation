"""Metric Blender source. Normalize the exported mesh to SimView's per-car bounds."""
import json
import sys
from pathlib import Path
import bpy

folder = Path(__file__).resolve().parent
sys.path.insert(0, str(folder.parent))
from signals import build as sh


def shell(name, levels, mat):
    rings = []
    for z,a,b,w,c in levels:
        rings.append([(a+c,-w,z),(b-c,-w,z),(b,-w+c,z),(b,w-c,z),
                      (b-c,w,z),(a+c,w,z),(a,w-c,z),(a,-w+c,z)])
    sh.profile(name, rings, mat)


for stage in ("02_block","03_high","04_low"):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.filepaths.save_version = 0
    sh.high, sh.block = stage == "03_high", stage == "02_block"
    sh.groups = {}
    sh.group("sedan")

    pearl = sh.surface("Pearl",(.62,.68,.73),.28,.22)
    glass = sh.surface("Tint",(.032,.059,.081),.21,.23)
    rubber = sh.surface("Tyre",(.014,.016,.02),.76)
    silver = sh.surface("Machined",(.38,.41,.46),.33,.52)
    red = sh.surface("Tail",(.58,.013,.006),.28)
    shell("Body",[(.17,-2.22,2.22,.81,.16),(.42,-2.3,2.3,.87,.14),
                  (.76,-2.29,2.28,.87,.14),(.88,-2.18,2.10,.814,.16)],pearl)
    shell("Glass",[(.875,-1.79,1.36,.808,.15),(1.44,-.99,.57,.661,.11)],glass)
    shell("Roof",[(1.434,-1,.58,.664,.11),(1.50,-.89,.48,.60,.10)],pearl)
    for side in (-1,1):
        for x in (-1.40,1.40):
            sh.disk("Wheel",x,.32,sorted([(side*.68,.32),(side*.92,.32)]),rubber,12)
    lod_count = len(sh.groups["signal_sedan"])
    if not sh.block:
        shell("Pillar",[(.88,-.31,-.19,.815,.016),(1.44,-.34,-.22,.672,.016)],rubber)
        for side in (-1,1):
            for x in (-1.40,1.40):
                sh.disk("Rim",x,.32,sorted([(side*.92,.202),(side*.925,.202)]),silver,12)
                sh.disk("Hub",x,.32,sorted([(side*.925,.088),(side*.93,.088)]),glass,8)
            for x,mat in ((2.28,silver),(-2.29,red)):
                lamp = sh.panel("Lamp",side*.53,.667,.48,.124,-.014,.020,mat)
                lamp.rotation_euler.z = 1.57079633
                lamp.location.x = x
        sh.panel("Grille",0,.453,1.09,.204,-.014,.012,rubber)
        grille = sh.groups["signal_sedan"][-1]
        grille.rotation_euler.z = 1.57079633
        grille.location.x = 2.30
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / (stage+".blend")))

sh.finish(__file__, {"sedan": sh.groups["signal_sedan"]})
path = folder / "sedan.mesh.json"
vertices, indices = json.loads(path.read_text())
for v in vertices:
    v[:3] = [(v[0]-.002)/4.616, v[1]/1.5-.5, v[2]/1.86]
    v[3:6] = [v[3]*4.616,v[4]*1.5,v[5]*1.86]
    length = sum(x*x for x in v[3:6])**.5
    v[3:6] = [x/length for x in v[3:6]]
count = 0
for obj in sh.groups["signal_sedan"][:lod_count]:
    obj.data.calc_loop_triangles()
    count += len(obj.data.loop_triangles)*3
path.write_text(json.dumps([vertices,indices,indices[:count]]))
print("LOD",count//3)
