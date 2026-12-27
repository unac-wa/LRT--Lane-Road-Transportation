"""Blender -b --factory-startup --python-exit-code 1 -P garden.py"""

import os
import sys
from math import cos, sin, tau
from random import Random

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from export_mesh import export_mesh


def material(name, rgb):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*rgb, 1.0)
    mat.roughness = .91
    return mat


class Plant:
    def __init__(self, seed):
        self.rng = Random(seed)
        self.points = []
        self.faces = []
        self.colors = []

    def point(self, xyz):
        self.points.append(Vector(xyz))
        return len(self.points) - 1

    def face(self, vertices, tint):
        self.faces.append(vertices)
        self.colors.append(tint)

    def foliage(self, a, b, c, tint):
        # Break up the silhouette with raised, folded clusters on selected facets.
        tint = self.rng.choice((tint, tint, tint, tint - 1, tint + 1))
        if self.rng.random() < .62:
            self.face((a, b, c), tint)
            return
        va, vb, vc = (self.points[n] for n in (a, b, c))
        normal = (vb - va).cross(vc - va).normalized()
        tip = self.point(va * .28 + vb * .42 + vc * .30 + normal * self.rng.uniform(.018, .046))
        self.face((a, b, tip), tint)
        self.face((b, c, tip), min(5, tint + 1))
        self.face((c, a, tip), max(0, tint - 1))

    def finish(self, name, palette):
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(self.points, [], self.faces)
        assert not mesh.validate()
        for mat in palette:
            mesh.materials.append(mat)
        for face, tint in zip(mesh.polygons, self.colors):
            face.material_index = tint
        mesh.update()
        obj = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(obj)
        print(name, len(mesh.loop_triangles), "triangles", tuple(obj.dimensions))
        return obj


def hedge():
    bush = Plant(719)
    # The two end profiles match exactly. Only interior sections receive jitter.
    profile = [(-.135, 0), (.135, 0), (.174, .309), (.125, .386),
               (-.125, .386), (-.174, .309)]
    for i in range(16):
        ring = []
        for y, z in profile:
            x = i * 4 / 15
            if i not in (0, 15):
                x += bush.rng.uniform(-.053, .053)
                y += bush.rng.uniform(-.013, .013)
                if z:
                    z += bush.rng.uniform(-.026, .018)
            ring.append(bush.point((x, y, z)))
        if not i:
            bush.face(ring[::-1], 1)
        else:
            for j, tint in enumerate((0, 1, 3, 4, 3, 1)):
                k = (j + 1) % 6
                if j == 0:
                    bush.face((prev[j], prev[k], ring[k], ring[j]), 0)
                else:
                    bush.foliage(prev[j], prev[k], ring[k], tint)
                    bush.foliage(prev[j], ring[k], ring[j], tint)
        prev = ring
    bush.face(ring, 1)
    for point in bush.points:
        point.y = max(-.2, min(point.y, .2))
    return bush.finish("hedge", [material(f"Boxwood {i}", rgb) for i, rgb in enumerate([
        (.020, .043, .009), (.033, .079, .016), (.056, .111, .019),
        (.073, .149, .022), (.100, .183, .026), (.146, .234, .037)])])


def shrub():
    bush = Plant(392)
    # Tapered stem, a basal flare and three forks below the clipped crown.
    def stem(sections, sides):
        for k, (x, y, z, radius) in enumerate(sections):
            ring = [bush.point((2 + x + radius * cos(i * tau / sides),
                               y + radius * sin(i * tau / sides), z)) for i in range(sides)]
            if k == 0:
                bush.face(ring[::-1], 6)
            else:
                for i in range(sides):
                    bush.face((prev[i-1], prev[i], ring[i], ring[i-1]), 6 + i % 2)
            prev = ring
        bush.face(ring, 6)

    stem([(0, 0, 0, .067), (.017, .01, .11, .045), (-.014, 0, .54, .026)], 6)
    for i in range(3):
        a = i * tau / 3
        stem([(0, 0, .245 + .035 * i, .023), (.23 * cos(a), .23 * sin(a), .63, .014)], 4)
    foot = bush.point((2, 0, .459))
    peak = bush.point((2, 0, 1.42))
    for k, (height, radius, shade) in enumerate([
        (.516, .25, 1), (.66, .441, 1), (.86, .525, 2),
        (1.077, .487, 3), (1.258, .384, 3), (1.367, .23, 4)
    ]):
        ring = []
        for i in range(12):
            a = (i + k * .5) * tau / 12
            r = radius + bush.rng.uniform(-.028, .025)
            ring.append(bush.point((2 + r * cos(a), r * sin(a), height + bush.rng.uniform(-.031, .031))))
        for i in range(12):
            if k == 0:
                bush.foliage(foot, ring[i], ring[i-1], shade)
            else:
                bush.foliage(prev[i-1], prev[i], ring[i-1], shade)
                bush.foliage(prev[i], ring[i], ring[i-1], shade)
        prev = ring
    for i in range(12):
        bush.foliage(ring[i-1], ring[i], peak, 4)
    return bush.finish("shrub", [material(f"Red fringe {i}", rgb) for i, rgb in enumerate([
        (.061, .009, .018), (.098, .013, .024), (.158, .021, .038),
        (.227, .032, .048), (.298, .046, .059), (.394, .071, .081),
        (.069, .036, .019), (.116, .067, .032)])])


bpy.ops.wm.read_factory_settings(use_empty=True)
row = hedge()
tree = shrub()
bpy.context.view_layer.update()
export_mesh("hedge", [row])
export_mesh("shrub", [tree])
# Display the planting scheme in the source file, using linked hedge meshes.
other = row.copy()
bpy.context.collection.objects.link(other)
row.location.y = -.53
other.location.y = .53
for area in bpy.context.screen.areas:
    if area.type == "VIEW_3D":
        area.spaces.active.shading.color_type = "MATERIAL"
        area.spaces.active.region_3d.view_location = (2, 0, .56)
        area.spaces.active.region_3d.view_distance = 4.5
bpy.context.preferences.filepaths.save_version = 0
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "garden.blend"), compress=True)
