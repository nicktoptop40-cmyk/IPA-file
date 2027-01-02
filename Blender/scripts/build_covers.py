"""Renderiza a capa dos Apps e a imagem do Início com as mãos segurando os controles exportados.

Uso: blender --background --python build_covers.py   (depois de build_controllers.py e build_hand.py)
"""
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import neon_lib as n
import preview_grip as grip


def glove():
    mat = bpy.data.materials.new("Glove")
    mat.use_nodes = True
    shader = next(x for x in mat.node_tree.nodes if x.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value, shader.inputs["Roughness"].default_value = (.045, .05, .07, 1), .5
    return mat


def held(side, place, turn):
    """Controle e mão juntos em um suporte. `side` é 1 na direita e -1 na esquerda."""
    holder = bpy.data.objects.new("Holder", None)
    bpy.context.scene.collection.objects.link(holder)
    before = set(bpy.data.objects)
    bpy.ops.wm.usd_import(filepath=str(n.ASSETS / "Controllers" / ("RightController.usdz" if side > 0 else "LeftController.usdz")))
    for obj in set(bpy.data.objects) - before:
        if obj.parent is None:
            obj.parent = holder
    rest, vertices, faces = grip.load()
    points = grip.bend(rest, vertices, grip.grip()) * [side, 1, 1]
    mesh = bpy.data.meshes.new("Hand")
    mesh.from_pydata(points.tolist(), [], (faces if side > 0 else faces[:, ::-1]).tolist())
    mesh.shade_smooth()
    mesh.materials.append(glove())
    hand = bpy.data.objects.new("Hand", mesh)
    bpy.context.scene.collection.objects.link(hand)
    hand.parent = holder
    holder.location, holder.rotation_euler = place, turn


for file, size, way, far in (("cover_apps.jpg", (960, 600), (.12, -1, .85), .80), ("hero.png", (1080, 760), (.2, -1, .9), .78)):
    n.reset()
    held(-1, (-.095, 0, 0), (.25, .05, -.16))
    held(1, (.095, 0, 0), (.25, -.05, .16))
    n.studio(.12, (0, -.02, -.02), way, 4, 70, (.42, .50, .95))
    for obj in [o for o in bpy.context.scene.objects if o.type == "CAMERA"]:
        bpy.data.objects.remove(obj)
    target = Vector((0, -.035, -.03))
    n.camera(target + Vector(way).normalized() * far, target, 62)
    bpy.context.scene.render.engine = "CYCLES"
    bpy.context.scene.cycles.samples = 24
    clear = file.endswith("png")
    bpy.context.scene.render.film_transparent = clear
    n.render(n.ASSETS / "UI" / file, *size, transparent=clear)
