"""Modela a mão com malha contínua e pesos por osso, para o app dobrar a cada quadro.

Uso: blender --background --python build_hand.py -- [pasta para a prévia]

Saída: Assets/Hands/hand.bin, da mão direita. Little endian:
  "MAO1", nº de vértices (u32), nº de triângulos (u32),
  21 articulações em repouso (3 f32), depois por vértice: posição (3 f32), 3 ossos (u8) e sobra (u8), 3 pesos (f32),
  e os triângulos (3 u16). Osso k liga a articulação k à anterior, como em HandBones.parents.
"""
import math
import struct
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import neon_lib as n

PARENTS = [0, 0, 1, 2, 3, 0, 5, 6, 7, 0, 9, 10, 11, 0, 13, 14, 15, 0, 17, 18, 19]
# Mão direita vista pelas costas: dedos em +Y, polegar em -X, costas em +Z. Metros.
REST = np.array([
    (0, 0, 0), (-.026, .022, -.008), (-.047, .047, -.014), (-.064, .074, -.016), (-.077, .098, -.017),
    (-.027, .092, .001), (-.031, .134, .000), (-.033, .159, -.002), (-.034, .181, -.005),
    (-.006, .096, .003), (-.006, .142, .002), (-.006, .170, -.001), (-.006, .193, -.004),
    (.014, .090, .001), (.018, .131, .000), (.020, .158, -.003), (.021, .180, -.006),
    (.031, .080, -.003), (.039, .111, -.004), (.043, .131, -.006), (.046, .150, -.009)])
# Raio em cada articulação: juntas um pouco mais largas que o meio do osso.
RADIUS = [.0215, .0168, .0138, .0122, .0098, .0128, .0108, .0098, .0086, .0130, .0111, .0100, .0088, .0124, .0105, .0095, .0083, .0110, .0093, .0085, .0075]


def capsule(a, b, ra, rb, flat=1.0, sides=20):
    """Osso com carne: afina no meio e fecha em meia esfera nas pontas."""
    a, b = Vector(a), Vector(b)
    axis = (b - a).normalized()
    turn = Vector((0, 0, 1)).rotation_difference(axis).to_matrix()
    length = (b - a).length
    rings = [(-ra * math.cos(t), ra * math.sin(t)) for t in np.linspace(.15, math.pi / 2, 6)]
    rings += [(length * u, (ra + (rb - ra) * u) * (1 - .07 * math.sin(math.pi * u))) for u in (.2, .4, .6, .8)]
    rings += [(length + rb * math.sin(t), rb * math.cos(t)) for t in np.linspace(0, math.pi / 2 - .15, 6)]
    bm = bmesh.new()
    loops = []
    for z, r in rings:
        loop = []
        for k in range(sides):
            t = 2 * math.pi * k / sides
            p = turn @ Vector((r * math.cos(t), r * math.sin(t), z)) + a
            loop.append(bm.verts.new(p))
        loops.append(loop)
    for low, high in zip(loops, loops[1:]):
        for k in range(sides):
            bm.faces.new((low[k], low[(k + 1) % sides], high[(k + 1) % sides], high[k]))
    bm.faces.new(loops[0])
    bm.faces.new(loops[-1])
    return bm


def flesh():
    parts = [capsule(REST[PARENTS[k]], REST[k], RADIUS[PARENTS[k]], RADIUS[k]) for k in range(1, 21) if PARENTS[k] not in (0,)]
    # Palma: leque de metacarpos, com o volume do polegar e da borda do mínimo.
    for k in (5, 9, 13, 17):
        parts.append(capsule(REST[0] + (REST[k] - REST[0]) * .12 + [(k - 11) * .0016, 0, 0], REST[k] * [1, .97, 1], .0160, RADIUS[k] * 1.06))
    for a, b in ((5, 9), (9, 13), (13, 17)):
        for u in (.55, .8, .97):
            parts.append(capsule(REST[a] * [1, u, 1], REST[b] * [1, u, 1], .0122, .0122 if b < 17 else .0098))
    parts.append(capsule((-.014, .020, -.006), (-.041, .048, -.013), .0185, .0150))
    parts.append(capsule((-.020, .036, -.006), (-.029, .082, -.003), .0150, .0110))
    parts.append(capsule((.018, .018, -.005), (.031, .068, -.006), .0150, .0120))
    # Pulso, que some dentro de um punho de luva.
    for x in (-.010, 0, .010):
        parts.append(capsule((x * 1.25, -.026, 0), (x, .012, 0), .0165, .0165))
    return n.merge(parts)


def build():
    bm = flesh()
    mesh = bpy.data.meshes.new("Hand")
    bm.to_mesh(mesh)
    bm.free()
    hand = bpy.data.objects.new("Hand", mesh)
    bpy.context.scene.collection.objects.link(hand)
    bpy.context.view_layer.objects.active = hand
    hand.select_set(True)
    for name, kind, options in (("Unir", "REMESH", dict(mode="VOXEL", voxel_size=.0011)), ("Alisar", "SMOOTH", dict(factor=.6, iterations=20)),
                                ("Reduzir", "DECIMATE", dict(ratio=.045)), ("Ajustar", "SMOOTH", dict(factor=.35, iterations=2))):
        modifier = hand.modifiers.new(name, kind)
        for key, value in options.items():
            setattr(modifier, key, value)
        bpy.ops.object.modifier_apply(modifier=name)
    # Alisar encolhe um pouco: devolve o volume pela normal. E achata a palma, que não é um cilindro.
    normals = np.array([v.normal[:] for v in hand.data.vertices])
    points = np.array([v.co[:] for v in hand.data.vertices]) + normals * .0015
    palm = np.clip(1 - np.abs(points[:, 1] - .048) / .062, 0, 1)
    points[:, 2] *= 1 - .10 * palm
    hand.data.vertices.foreach_set("co", points.ravel())
    add_nails(hand)
    add_cuff(hand)
    hand.data.update()
    hand.data.shade_smooth()
    return hand


def attach(hand, bm):
    mesh = bpy.data.meshes.new("part")
    bm.to_mesh(mesh)
    bm.free()
    part = bpy.data.objects.new("part", mesh)
    bpy.context.scene.collection.objects.link(part)
    bpy.ops.object.select_all(action="DESELECT")
    part.select_set(True)
    hand.select_set(True)
    bpy.context.view_layer.objects.active = hand
    bpy.ops.object.join()


def add_nails(hand):
    """Placas nas pontas dos dedos: a luz pega nelas e a mão ganha direção."""
    for tip in (4, 8, 12, 16, 20):
        a, b, r = Vector(REST[tip - 1]), Vector(REST[tip]), RADIUS[tip]
        y = (b - a).normalized()
        up = Vector((0, 0, 1)) if tip != 4 else Vector((-.45, .1, .9))
        x = y.cross(up).normalized()
        z = x.cross(y)
        bm = bmesh.new()
        bmesh.ops.create_uvsphere(bm, u_segments=12, v_segments=7, radius=1)
        bm.transform(Matrix.Diagonal((r * .70, r * .98, r * .26, 1)))
        frame = Matrix((x, y, z)).transposed().to_4x4()
        bm.transform(Matrix.Translation(b + z * r * .93 - y * r * .12) @ frame)
        attach(hand, bm)


def add_cuff(hand):
    """Punho da luva, com dois frisos."""
    shape = [(-.046, 1.00), (-.045, 1.10), (-.040, 1.14), (-.036, 1.10), (-.033, 1.14), (-.020, 1.15), (-.016, 1.11), (-.012, 1.13), (-.008, 1.08), (-.006, .96)]
    bm = n.loft([((0, y, 0), .0290 * s, .0195 * s, math.pi / 2, 2.2) for y, s in shape], 36)
    attach(hand, bm)


def weights(points):
    """Três ossos mais próximos, com passagem suave nas juntas."""
    result = np.zeros((len(points), 21))
    for k in range(1, 21):
        a, b = REST[PARENTS[k]], REST[k]
        line = b - a
        u = np.clip((points - a) @ line / (line @ line), 0, 1)
        gap = np.linalg.norm(points - a - u[:, None] * line, axis=1)
        size = RADIUS[PARENTS[k]] + (RADIUS[k] - RADIUS[PARENTS[k]]) * u
        result[:, k] = np.exp(-(np.maximum(gap - size * .35, 0) / .0042) ** 1.5)
    # Carne abaixo das juntas dos dedos pertence à palma; um dedo não puxa o vizinho.
    for first in (5, 9, 13, 17):
        beyond = np.clip((points[:, 1] - REST[first][1] + .006) / .014, 0, 1)
        result[:, first + 1:first + 4] *= beyond[:, None]
        result[:, first] *= 1 - beyond * .98
    result[points[:, 1] < -.002] = 0
    low = points[:, 1] < -.002
    result[low, 9] = 1
    result += 1e-9
    order = np.argsort(-result, axis=1)[:, :3]
    top = np.take_along_axis(result, order, 1)
    return order.astype(np.uint8), (top / top.sum(1, keepdims=True)).astype(np.float32)


def save(hand):
    mesh = hand.data
    mesh.calc_loop_triangles()
    points = np.empty(len(mesh.vertices) * 3, np.float32)
    mesh.vertices.foreach_get("co", points)
    points = points.reshape(-1, 3)
    triangles = np.empty(len(mesh.loop_triangles) * 3, np.int32)
    mesh.loop_triangles.foreach_get("vertices", triangles)
    bones, shares = weights(points)
    path = n.ASSETS / "Hands" / "hand.bin"
    path.parent.mkdir(exist_ok=True)
    with open(path, "wb") as out:
        out.write(b"MAO1" + struct.pack("<II", len(points), len(triangles) // 3))
        out.write(REST.astype("<f4").tobytes())
        for p, k, s in zip(points, bones, shares):
            out.write(p.astype("<f4").tobytes() + bytes([*k.tolist(), 0]) + s.astype("<f4").tobytes())
        out.write(triangles.astype("<u2").tobytes())
    print("HAND_OK", len(points), len(triangles) // 3, path.stat().st_size)


if __name__ == "__main__":
    n.reset()
    hand = build()
    save(hand)
    if "--" in sys.argv:
        mat = bpy.data.materials.new("Glove")
        mat.use_nodes = True
        shader = next(x for x in mat.node_tree.nodes if x.type == "BSDF_PRINCIPLED")
        shader.inputs["Base Color"].default_value, shader.inputs["Roughness"].default_value = (.10, .11, .13, 1), .5
        hand.data.materials.clear()
        hand.data.materials.append(mat)
        out = Path(sys.argv[sys.argv.index("--") + 1])
        n.studio(.12, (0, .07, 0), (0, 0, 1), 5, 70, (.75, .78, .85))
        for tag, way in (("costas", (0, -.25, 1)), ("lado", (-1, -.3, .35)), ("palma", (.2, -.2, -1))):
            for obj in [o for o in bpy.context.scene.objects if o.type == "CAMERA"]:
                bpy.data.objects.remove(obj)
            target = Vector((-.01, .075, 0))
            n.camera(target + Vector(way).normalized() * .62, target, 70)
            bpy.context.scene.render.engine = "CYCLES"
            bpy.context.scene.cycles.samples = 16
            n.render(out / f"mao_{tag}.png", 480, 520)
