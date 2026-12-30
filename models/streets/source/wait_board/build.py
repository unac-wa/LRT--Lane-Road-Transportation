"""Straight-ahead waiting bay sign. Run with Blender --background -P."""
import json
from pathlib import Path
import sys
import bpy

folder = Path(__file__).resolve().parent
sys.path.insert(0, str(folder.parent))
from signals import build as sh

for stage in ("02_block", "03_high", "04_low"):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.filepaths.save_version = 0
    sh.high, sh.block = stage == "03_high", stage == "02_block"
    sh.groups = {}
    sh.group("wait")
    steel = sh.surface("Alloy", (.52,.56,.61), .35, .53)
    grey = sh.surface("Enclosure", (.104,.122,.143), .42, .34)
    seal = sh.surface("Gasket", (.012,.015,.018), .52)
    glass = sh.surface("SignFaceLED", (.01,.015,.018), .33)
    sh.panel("Box", 0,0, 1.10,1.10, -.107,.048, grey,.026 if sh.high else 0)
    sh.panel("Frame", 0,0, 1.12,1.12, .045,.074, steel,.024)
    sh.panel("Weather seal", 0,0, 1.068,1.068, .074,.081, seal,.012 if sh.high else 0)
    face = sh.part("Matrix", [(-.522,-.082,-.522),(.522,-.082,-.522),
                              (.522,-.082,.522),(-.522,-.082,.522)], [(0,1,2,3)], glass)
    for x in (-.276,.276):
        sh.panel("Bracket", x,.421,.056,.363,-.263,-.102, steel,.009 if sh.high else 0)
        if not sh.block:
            sh.panel("Clamp", x,.544,.081,.169,-.322,-.175, grey,.013 if sh.high else 0)
        if sh.high:
            for z in (-.543,.543):
                sh.disk("Rivet", x,z,[(.074,.007),(.078,.007)],grey,6)
    if sh.high:
        for i in range(12):
            sh.panel("Cooling fin", (i-5.5)*.038,0,.01,.62,-.14,-.105, grey,.004)
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / (stage+".blend")))

uv = face.data.uv_layers.new(name="Coating")
for loop, point in zip(uv.data, [(0,0),(1,0),(1,1),(0,1)]):
    loop.uv = point
glass.use_nodes = True
tree = glass.node_tree
tex = tree.nodes.new("ShaderNodeTexImage")
tex.image = bpy.data.images.load(str(folder / "05_text.png"))
tex.image.pack()
tex.location.x = -720
mapping = tree.nodes.new("ShaderNodeMapping")
mapping.inputs["Scale"].default_value[1] = .5
mapping.inputs["Location"].default_value[1] = .5
tree.links.new(tree.nodes.new("ShaderNodeTexCoord").outputs["UV"], mapping.inputs[0])
tree.links.new(mapping.outputs[0], tex.inputs[0])
bsdf = tree.nodes.get("Principled BSDF")
bsdf.inputs["Emission Color"].default_value = (.02,1,.19,1)
tree.links.new(tex.outputs[0], bsdf.inputs["Emission Strength"])
sh.finish(__file__, sh.groups)
path = folder / "signal_wait.mesh.json"
vertices, indices = json.loads(path.read_text())
lod = []
offset = 0
for obj in sh.groups["signal_wait"]:
    obj.data.calc_loop_triangles()
    size = len(obj.data.loop_triangles)*3
    if obj.name.split(".")[0] in ("Box","Matrix","Bracket"):
        lod.extend(indices[offset:offset+size])
    offset += size
path.write_text(json.dumps([vertices, indices, lod]))
print("LOD", len(lod)//3)

