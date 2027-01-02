"""Mostra a mão segurando o controle com a mesma conta de HandSkin.swift e GripPose.

Uso: blender --background --python preview_grip.py -- <pasta de saída>
"""
import re
import struct
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Quaternion, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import neon_lib as n

PARENTS = [0, 0, 1, 2, 3, 0, 5, 6, 7, 0, 9, 10, 11, 0, 13, 14, 15, 0, 17, 18, 19]


def load():
    data = (n.ASSETS / "Hands" / "hand.bin").read_bytes()
    count, faces = struct.unpack("<II", data[4:12])
    rest = np.frombuffer(data, "<f4", 63, 12).reshape(21, 3)
    kind = np.dtype([("p", "<f4", 3), ("b", "u1", 4), ("s", "<f4", 3)])
    vertices = np.frombuffer(data, kind, count, 264)
    return rest, vertices, np.frombuffer(data, "<u2", faces * 3, 264 + count * 28).reshape(-1, 3)


def grip():
    """Lê as articulações do próprio Swift, para nunca haver duas versões."""
    text = (n.ASSETS.parent / "Controllers" / "HandSkin.swift").read_text(encoding="utf-8")
    block = text[text.index("private static let joints"):text.index("/// Onde o polegar")]
    points = re.findall(r"SIMD3\((-?[\d.]+), (-?[\d.]+), (-?[\d.]+)\)", block)
    assert len(points) == 21, len(points)
    return np.array(points, float)


def frame(j):
    # Basta ser a mesma base nas duas poses.
    up = Vector(j[9] - j[0]).normalized()
    across = Vector(j[5] - j[17])
    across = (across - up * across.dot(up)).normalized()
    return np.array(Matrix((across, up, across.cross(up))).transposed())


def bend(rest, vertices, joints):
    size = np.linalg.norm(joints[0] - joints[9]) / np.linalg.norm(rest[0] - rest[9])
    turns = [frame(joints) @ frame(rest).T] * 21
    shapes, shifts = np.zeros((21, 3, 3)), np.zeros((21, 3))
    for k in range(1, 21):
        p = PARENTS[k]
        before, now = rest[k] - rest[p], joints[k] - joints[p]
        length, reach = np.linalg.norm(before), np.linalg.norm(now)
        axis = before / length
        q = Vector(turns[p] @ axis).rotation_difference(Vector(now / reach))
        turns[k] = np.array(q.to_matrix()) @ turns[p]
        stretch = min(max(reach / length, size * .6), size * 1.5) - size
        shapes[k] = turns[k] @ (np.eye(3) * size + np.outer(axis, axis) * stretch)
        shifts[k] = joints[p] - shapes[k] @ rest[p]
    out = np.zeros((len(vertices), 3))
    for slot in range(3):
        b = vertices["b"][:, slot]
        out += (np.einsum("nij,nj->ni", shapes[b], vertices["p"]) + shifts[b]) * vertices["s"][:, slot:slot + 1]
    return out


if __name__ == "__main__":
    out = Path(sys.argv[sys.argv.index("--") + 1])
    n.reset()
    rest, vertices, faces = load()
    points = bend(rest, vertices, grip())
    bpy.ops.wm.usd_import(filepath=str(n.ASSETS / "Controllers" / "RightController.usdz"))
    mesh = bpy.data.meshes.new("Hand")
    mesh.from_pydata(points.tolist(), [], faces.tolist())
    hand = bpy.data.objects.new("Hand", mesh)
    bpy.context.scene.collection.objects.link(hand)
    mesh.shade_smooth()
    mat = bpy.data.materials.new("Glove")
    mat.use_nodes = True
    shader = next(x for x in mat.node_tree.nodes if x.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value, shader.inputs["Roughness"].default_value = (.03, .032, .04, 1), .55
    mesh.materials.append(mat)
    n.studio(.12, (0, -.02, -.03), (0, 0, 1), 4, 70, (.75, .78, .85))
    bpy.context.scene.render.engine = "CYCLES"
    bpy.context.scene.cycles.samples = 12
    target = Vector((.005, -.03, -.03))
    for tag, way in (("olho", (-.25, -.75, .8)), ("dentro", (-1, .1, .15)), ("fora", (1, .2, .2)), ("frente", (-.1, 1, .1))):
        for obj in [o for o in bpy.context.scene.objects if o.type == "CAMERA"]:
            bpy.data.objects.remove(obj)
        n.camera(target + Vector(way).normalized() * .58, target, 70)
        n.render(out / f"pega_{tag}.png", 440, 440)
