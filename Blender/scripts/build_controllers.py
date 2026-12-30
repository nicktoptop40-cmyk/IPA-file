"""Modela e exporta os dois controles.

Uso: blender --background --python build_controllers.py -- [pasta para as prévias]

Unidades em metros. Frente = +Y, polegar = +Z. A geometria é escrita para a mão direita;
a esquerda é uma malha própria, espelhada, com botões e letras próprios.
Peças móveis têm a origem na dobradiça e giram em torno do X local.
"""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import neon_lib as n

FACE_Z = 0.0135


def letter(text, x, y, z, parent):
    curve = bpy.data.curves.new("Letter_" + text, "FONT")
    curve.body, curve.size = text, 0.0062
    curve.align_x, curve.align_y = "CENTER", "CENTER"
    curve.resolution_u = 2
    temp = bpy.data.objects.new("tmp", curve)
    bpy.context.scene.collection.objects.link(temp)
    bpy.context.view_layer.update()
    mesh = bpy.data.meshes.new_from_object(temp.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    bpy.data.objects.remove(temp)
    mesh.name = f"Letter{text}_Mesh"
    mesh.materials.clear()
    mesh.materials.append(n.material("NeonWhite"))
    obj = bpy.data.objects.new("Letter" + text, mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.parent = parent
    obj.location = (x, y, z)


def build(name, side, upper, lower, accent, origin=(0, 0, 0)):
    root = n.empty(name, location=origin)
    x = lambda value: value * side

    # Cabo: engrossa na palma e afina na base.
    top, bottom = Vector((0, 0.004, -0.002)), Vector((0, -0.062, -0.088))
    profile = [(0.0, .0165, .0190), (.12, .0168, .0186), (.28, .0166, .0182), (.45, .0172, .0196),
               (.62, .0176, .0206), (.78, .0170, .0200), (.90, .0156, .0182), (.96, .0128, .0150), (1.0, .0070, .0085)]
    tilt = -math.radians(37)
    sections = []
    for t, a, b in profile:
        p = top.lerp(bottom, t)
        p.y -= 0.007 * math.sin(math.pi * t)
        sections.append((p, a, b, tilt, 2.25))
    n.add_mesh("Handle", n.loft(sections, 28, side), "ShellWhite", root)

    # Cabeça e tampa frontal preta.
    head = [(-.0165, .55), (-.0150, .78), (-.0105, .95), (-.003, 1.0), (.005, 1.0), (.0100, .965), (.0125, .90)]
    n.add_mesh("Head", n.loft([((0, .012, z), .0265 * s, .0305 * s, 0, 2.2) for z, s in head], 36, side),
               "ShellWhite", root)
    n.add_mesh("FacePlate", n.loft([((0, .012, z), .0236 * s, .0272 * s, 0, 2.2)
                                    for z, s in ((.0110, 1), (.0128, 1), (FACE_Z, .97))], 36, side), "ShellBlack", root)

    # Anel de rastreamento, com filete luminoso na borda superior.
    ring_tilt = math.radians(24)
    center = Vector((0, .027, .006))
    n.add_mesh("TrackingRing", n.band(center, .0485, .0515, .0085, .0032, ring_tilt, 64, 10, side), "ShellBlack", root)
    up = Vector((0, -math.sin(ring_tilt), math.cos(ring_tilt)))
    n.add_mesh("RingLight", n.band(center + up * .0083, .0487, .0517, .0009, .0012, ring_tilt, 64, 6, side), accent, root)

    # Analógico: origem na base para inclinar.
    sx, sy = -.0085, .0225
    n.add_mesh("StickWell", n.band((sx, sy, FACE_Z), .0088, .0088, .0012, .0011, 0, 32, 6, side), "Metal", root)
    stick = n.loft([((sx, sy, FACE_Z - .001 + z), r, r, 0, 2) for z, r in
                    ((0, .0042), (.0052, .0036), (.0060, .0066), (.0074, .0074), (.0088, .0070), (.0092, .0060), (.0084, .0040), (.0081, .0012))],
                   28, side)
    n.add_mesh("Thumbstick", stick, "SoftBlack", root, pivot=(x(sx), sy, FACE_Z - .001))

    for label, bx, by in ((upper, .0115, .0170), (lower, .0085, .0020)):
        pivot = (x(bx), by, FACE_Z)
        button = n.add_mesh("Button" + label, n.dome((bx, by, FACE_Z - .001), .0056, .0056, .0036, side=side),
                            "SoftBlack", root, pivot=pivot)
        letter(label, 0, 0, .00275, button)
    menu = "ButtonMenu" if side < 0 else "ButtonSystem"
    n.add_mesh(menu, n.dome((-.0095, .0015, FACE_Z - .001), .0034, .0034, .0020, count=20, side=side),
               "Metal", root, pivot=(x(-.0095), .0015, FACE_Z))

    # Gatilho: gancho para o indicador, preso no alto da frente.
    hinge = (0, .034, .001)
    trigger = [((0, .031, .001), .0085, .0060, 0.3), ((0, .037, -.004), .0100, .0068, 0.55),
               ((0, .0415, -.011), .0102, .0062, 0.25), ((0, .0425, -.019), .0098, .0052, -.05),
               ((0, .0440, -.026), .0088, .0044, -.35), ((0, .0465, -.0305), .0060, .0030, -.6)]
    n.add_mesh("Trigger", n.loft([(c, a, b, t, 2.4) for c, a, b, t in trigger], 20, side), "ShellBlack", root, pivot=hinge)

    # Grip: placa oval para o dedo médio, meio embutida no lado interno do cabo.
    plate = []
    for t, scale in ((.17, .25), (.20, .70), (.26, .94), (.36, 1), (.46, .94), (.52, .70), (.55, .25)):
        p = top.lerp(bottom, t)
        p.y += 0.0045 - 0.007 * math.sin(math.pi * t)
        p.x = -.0140
        plate.append((p, .0058 * scale, .0118 * scale, tilt, 2.3))
    n.add_mesh("Grip", n.loft(plate, 20, side), "SoftBlack", root, pivot=(x(-.0140), plate[0][0].y, plate[0][0].z))

    # Acabamento: aro luminoso na base do cabo.
    p = top.lerp(bottom, .84)
    p.y -= 0.007 * math.sin(math.pi * .84)
    n.add_mesh("HandleLight", n.band(p, .0164, .0192, .0010, .0009, tilt, 40, 6, side), accent, root)
    return root


def left(origin=(0, 0, 0)):
    return build("LeftController", -1, "Y", "X", "NeonCyan", origin)


def right(origin=(0, 0, 0)):
    return build("RightController", 1, "B", "A", "NeonViolet", origin)


if __name__ == "__main__":
    for maker, name in ((left, "LeftController"), (right, "RightController")):
        n.reset()
        maker()
        n.export_usdz(f"Controllers/{name}.usdz")
    if "--" in sys.argv:
        out = Path(sys.argv[sys.argv.index("--") + 1])
        for tag, direction in (("tres_quartos", (.5, -1, 1.1)), ("lado", (-1, .25, .1)), ("frente", (.5, 1, .25))):
            n.reset()
            left((-.065, 0, 0))
            right((.065, 0, 0))
            n.studio(.12, (0, -.012, -.02), direction, 5.2, 70)
            n.render(out / f"controles_{tag}.png", 900, 600)
