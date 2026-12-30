"""Renderiza as capas dos jogos a partir dos USDZ exportados, o que também valida os arquivos.

Uso: blender --background --factory-startup --python render_covers.py -- <capa|todas> [pasta de prévias]
"""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import neon_lib as n


def load(relative, location=(0, 0, 0), scale=1.0, rotation=(0, 0, 0)):
    before = set(bpy.data.objects)
    bpy.ops.wm.usd_import(filepath=str(n.ASSETS / relative))
    new = [o for o in bpy.data.objects if o not in before]
    holder = n.empty("Holder", None, location)
    holder.scale = (scale,) * 3
    holder.rotation_euler = rotation
    for obj in new:
        if obj.parent is None:
            obj.parent = holder
    return {o.name.split(".")[0]: o for o in new}


def world(color, strength=1.0):
    data = bpy.data.worlds.new("World")
    if data.node_tree is None:
        data.use_nodes = True
    node = next(x for x in data.node_tree.nodes if x.type == "BACKGROUND")
    node.inputs[0].default_value = (*color, 1)
    node.inputs[1].default_value = strength
    bpy.context.scene.world = data


def light(location, color, energy, size, target=(0, 0, 0)):
    data = bpy.data.lights.new("Light", "AREA")
    data.color, data.energy, data.size = color, energy, size
    obj = bpy.data.objects.new("Light", data)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = location
    obj.rotation_euler = (Vector(target) - Vector(location)).to_track_quat("-Z", "Y").to_euler()


def planet(name, location, radius):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=64, ring_count=32, radius=radius, location=location)
    obj = bpy.context.object
    bpy.ops.object.shade_smooth()
    mat = bpy.data.materials.new(name)
    if mat.node_tree is None:
        mat.use_nodes = True
    shader = next(x for x in mat.node_tree.nodes if x.type == "BSDF_PRINCIPLED")
    image = mat.node_tree.nodes.new("ShaderNodeTexImage")
    image.image = bpy.data.images.load(str(n.ASSETS / "Textures" / f"{name}.png"))
    mat.node_tree.links.new(image.outputs["Color"], shader.inputs["Base Color"])
    shader.inputs["Roughness"].default_value = .8
    obj.data.materials.append(mat)
    obj.rotation_euler = (.3, 0, .6)


def runner():
    for i in range(6):
        load(f"Games/RunnerSegment{'AB'[i % 2]}.usdz", (0, i * 24, 0))
    props = load("Games/RunnerProps.usdz")
    props["Barrier"].location = (0, 0, 0)
    load("Games/RunnerProps.usdz", (-1.0, 26, 0))
    load("Games/RunnerProps.usdz", (-5, 9, 1))
    light((0, -6, 14), (.7, .8, 1), 2500, 10, (0, 20, 0))
    for y in (20, 55, 95):
        light((-3, y, 9), (0, .6, 1), 3500, 6, (0, y + 6, 0))
        light((3, y, 9), (.4, .1, 1), 4500, 6, (0, y + 6, 0))
    world((.05, .06, .2), 1)
    n.camera((0, -5.5, 2.3), (0, 20, 2.6), 26)


def space():
    parts = load("Environments/SpaceEnvironment.usdz", (-9, 34, 3), 1, (.5, .25, 0))
    planet("PlanetAurora", (30, 95, 8), 26)
    planet("PlanetViolet", (-50, 140, 32), 16)
    planet("PlanetEmber", (-14, 90, -20), 5)
    light((-60, -20, 60), (1, 1, 1), 90000, 30, (10, 70, 0))
    light((50, 20, -20), (.35, .1, 1), 40000, 20, (0, 60, 0))
    import random
    rng = random.Random(2)
    for _ in range(220):
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=rng.uniform(.12, .4), location=(
            rng.uniform(-190, 190), 230, rng.uniform(-110, 120)))
        bpy.context.object.data.materials.append(n.material("NeonWhite"))
    world((.012, .014, .05), 1)
    n.camera((0, 0, 0), (0, 40, 2), 32)


def arena():
    load("Environments/HomeEnvironment.usdz")
    load("Controllers/LeftController.usdz", (-.42, -1.2, 1.35), 5, (.9, 0, -.3))
    load("Controllers/RightController.usdz", (.42, -1.2, 1.35), 5, (.9, 0, .3))
    for x, z in ((-2.1, 2.4), (0, 3.0), (2.1, 2.4)):
        load("Games/ArenaProps.usdz", (x, 2.6, z), 1.5)
    light((0, -5, 5), (1, 1, 1), 260, 4, (0, 0, 1.4))
    light((-4, 1, 3), (0, .6, 1), 350, 3)
    light((4, 1, 3), (.35, .1, 1), 450, 3)
    world((.45, .6, .95), .8)
    n.camera((0, -5.2, 1.9), (0, 0, 1.75), 32)


def cinema():
    load("Environments/HomeEnvironment.usdz")
    load("UI/HoloPanel.usdz", (0, 1.2, 2.2), 2.6)
    load("UI/SystemBar3D.usdz", (0, -.4, .75), 1.2, (-.4, 0, 0))
    light((0, -5, 5), (1, 1, 1), 160, 4, (0, 1, 2))
    light((-4, 0, 3), (0, .6, 1), 400, 3)
    light((4, 0, 3), (.35, .1, 1), 500, 3)
    world((.12, .15, .4), .8)
    n.camera((0, -5, 1.9), (0, 0, 1.95), 32)


def icons():
    load("UI/Icons.usdz", (0, 0, .5), 1)
    load("Environments/GamePlatform.usdz", (0, 3, -.8))
    n.studio(.6, (0, 0, .4), (.2, -1, .25), 3.4, 45)


COVERS = {"runner": runner, "space": space, "arena": arena, "cinema": cinema}
args = sys.argv[sys.argv.index("--") + 1:]
wanted = list(COVERS) if args[0] == "todas" else [args[0]]
for name in wanted:
    n.reset()
    if name == "icones":
        icons()
        n.render(Path(args[1]) / "icones.png", 900, 560)
    else:
        COVERS[name]()
        n.render(n.ASSETS / "UI" / f"cover_{name}.jpg", 960, 600)
