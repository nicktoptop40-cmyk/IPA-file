"""Modela e exporta os dois controles.

Uso: blender --background --python build_controllers.py -- [pasta para as prévias]

Unidades em metros. Frente = +Y, polegar = +Z. A geometria é escrita para a mão direita;
a esquerda é uma malha própria, espelhada, com botões e letras próprios.
Peças móveis têm a origem na dobradiça e giram em torno do X local.
"""
import math
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import neon_lib as n

FACE_Z = 0.0135
FACE = Vector((0, .012, 0))
TOP, BOTTOM = Vector((0, 0.004, -0.002)), Vector((0, -0.062, -0.088))
TILT = -math.radians(37)
# Cabo: (posição de 0 a 1, meia largura, meia profundidade).
HANDLE = [(0.0, .0165, .0190), (.12, .0168, .0186), (.28, .0166, .0182), (.45, .0172, .0196),
          (.62, .0176, .0206), (.78, .0170, .0200), (.90, .0156, .0182), (.96, .0128, .0150), (1.0, .0070, .0085)]
POWER = 2.25


def smooth_profile(t):
    """Interpola o perfil do cabo por Catmull-Rom, para uma superfície contínua."""
    i = next((k for k in range(len(HANDLE) - 1) if t <= HANDLE[k + 1][0]), len(HANDLE) - 2)
    p0, p1, p2, p3 = (HANDLE[max(0, min(len(HANDLE) - 1, i + d))] for d in (-1, 0, 1, 2))
    u = (t - p1[0]) / (p2[0] - p1[0])
    return tuple(max(.5 * (2 * p1[c] + (p2[c] - p0[c]) * u + (2 * p0[c] - 5 * p1[c] + 4 * p2[c] - p3[c]) * u * u
                           + (3 * p1[c] - p0[c] - 3 * p2[c] + p3[c]) * u ** 3), .004) for c in (1, 2))


def spine(t):
    p = TOP.lerp(BOTTOM, t)
    p.y -= 0.007 * math.sin(math.pi * t)
    return p


def handle_frame(t, angle, lift=0.0):
    """Ponto e normal na superfície do cabo. Ângulo 0 = lado externo, 90 = frente."""
    a, b = smooth_profile(t)
    c, s = math.cos(angle), math.sin(angle)
    e = 2 / POWER
    local = Vector((a * math.copysign(abs(c) ** e, c), b * math.copysign(abs(s) ** e, s), 0))
    normal = Vector((math.copysign(abs(c) ** (2 - e), c) / a, math.copysign(abs(s) ** (2 - e), s) / b, 0)).normalized()
    turn = Matrix.Rotation(TILT, 3, "X")
    return spine(t) + turn @ (local + normal * lift), (turn @ normal).normalized()


def bumps(points, radius, height, side, segments=6):
    """Muitas cúpulas pequenas em uma única malha."""
    bm = bmesh.new()
    for p, normal in points:
        axis = Vector((0, 0, 1)) if abs(normal.z) < .9 else Vector((1, 0, 0))
        u = normal.cross(axis).normalized()
        v = normal.cross(u)
        rings = []
        for r, h in ((1, -.3), (.72, .62)):
            ring = []
            for k in range(segments):
                t = 2 * math.pi * k / segments
                q = p + (u * math.cos(t) + v * math.sin(t)) * radius * r + normal * height * h
                ring.append(bm.verts.new((q.x * side, q.y, q.z)))
            rings.append(ring)
        cap = p + normal * height
        tip = bm.verts.new((cap.x * side, cap.y, cap.z))
        for k in range(segments):
            m = (k + 1) % segments
            bm.faces.new((rings[0][k], rings[0][m], rings[1][m], rings[1][k]))
            bm.faces.new((rings[1][k], rings[1][m], tip))
    return bm


def text(name, body, size, mat, parent, location, extrude=.00012, rotation=(0, 0, 0), resolution=4):
    curve = bpy.data.curves.new(name, "FONT")
    curve.body, curve.size, curve.extrude = body, size, extrude
    curve.align_x, curve.align_y = "CENTER", "CENTER"
    curve.resolution_u = resolution
    temp = bpy.data.objects.new("tmp", curve)
    bpy.context.scene.collection.objects.link(temp)
    bpy.context.view_layer.update()
    mesh = bpy.data.meshes.new_from_object(temp.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    bpy.data.objects.remove(temp)
    mesh.name = name + "_Mesh"
    mesh.materials.clear()
    mesh.materials.append(n.material(mat))
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.parent, obj.location, obj.rotation_euler = parent, location, rotation
    return obj


def lathe(center, profile, count, side, wave=0.0, teeth=0, wave_rows=()):
    """Sólido de revolução. `wave` recorta dentes (recartilhado) nas linhas indicadas."""
    bm = bmesh.new()
    rings = []
    for row, (r, z) in enumerate(profile):
        ring = []
        for k in range(count):
            t = 2 * math.pi * k / count
            rr = r + (wave * (1 if (k * teeth * 2 // count) % 2 else -1) if row in wave_rows else 0)
            ring.append(bm.verts.new(((center[0] + rr * math.cos(t)) * side, center[1] + rr * math.sin(t), center[2] + z)))
        rings.append(ring)
    for a, b in zip(rings, rings[1:]):
        for k in range(count):
            m = (k + 1) % count
            bm.faces.new((a[k], a[m], b[m], b[k]))
    bm.faces.new(rings[0])
    bm.faces.new(rings[-1])
    return bm


def button(name, label, bx, by, radius, height, mat, side, root):
    """Encaixe metálico, aro escuro e tecla côncava com chanfro duplo."""
    z = FACE_Z
    n.add_mesh(name + "Bezel", n.merge([
        n.band((bx, by, z + .0001), radius + .0011, radius + .0011, .0006, .00055, 0, 64, 10, side)]), "Metal", root)
    n.add_mesh(name + "Gap", lathe((bx, by, z - .0004), [(radius + .0008, 0), (radius + .0008, .00055)], 48, side),
               "SoftBlack", root)
    profile = [(radius, -.0016), (radius, height * .62), (radius * .985, height * .80), (radius * .95, height * .92),
               (radius * .89, height * .985), (radius * .80, height), (radius * .55, height * .955), (radius * .2, height * .93)]
    return n.add_mesh(name, lathe((bx, by, z), profile, 64, side), mat, root, pivot=(bx * side, by, z))


def screw(p, normal, radius, side):
    """Parafuso com encaixe em estrela de seis pontas."""
    turn = Vector((0, 0, 1)).rotation_difference(normal).to_matrix().to_4x4()
    bm = lathe((0, 0, 0), [(radius, -.0004), (radius, .00025), (radius * .9, .0004), (radius * .55, .0004)], 36, 1)
    star = bmesh.new()
    pts = []
    for k in range(24):
        r = radius * (.5 if k % 4 < 2 else .36)
        t = 2 * math.pi * k / 24
        pts.append(star.verts.new((r * math.cos(t), r * math.sin(t), .00046)))
    star.faces.new(pts)
    out = []
    for piece in (bm, star):
        piece.transform(Matrix.Translation(p) @ turn)
        piece.transform(Matrix.Diagonal((side, 1, 1, 1)))
        out.append(piece)
    return out


def build(name, side, upper, lower, accent, origin=(0, 0, 0)):
    root = n.empty(name, location=origin)
    x = lambda value: value * side

    # Cabo contínuo, com a emenda da tampa da bateria escavada na superfície.
    sections = []
    steps = 76
    for i in range(steps + 1):
        t = i / steps
        a, b = smooth_profile(t)
        groove = .00055 if i in (47, 66) else 0
        sections.append((spine(t), a - groove, b - groove, TILT, POWER))
    n.add_mesh("Handle", n.loft(sections, 96, side), "ShellWhite", root)

    # Empunhadura emborrachada: faixa preta fina com textura de microcúpulas.
    wrap = []
    for i in range(31):
        t = .16 + .44 * i / 30
        a, b = smooth_profile(t)
        edge = min(i, 30 - i)
        lift = (.0000, .00045, .00065)[min(edge, 2)]
        wrap.append((spine(t), a + lift, b + lift, TILT, POWER))
    n.add_mesh("GripWrap", n.loft(wrap, 96, side), "SoftBlack", root)
    dots = []
    for row in range(26):
        t = .175 + .41 * row / 25
        for k in range(54):
            angle = 2 * math.pi * (k + (row % 2) * .5) / 54
            # O lado interno frontal fica livre para o botão Grip.
            if 1.9 < angle % (2 * math.pi) < 4.1 and t < .60:
                continue
            dots.append(handle_frame(t, angle, .00062))
    n.add_mesh("GripTexture", bumps(dots, .00062, .00034, side), "ShellBlack", root)

    # Trava da bateria, porta de carga e olhal da alça.
    p, normal = handle_frame(.735, -math.pi / 2, .0002)
    latch = [n.box((0, 0, 0), (.0100, .0050, .0008), .0004, 3)]
    latch += [n.box((0, dy, .0005), (.0070, .0005, .0005), .0002, 2) for dy in (-.0013, 0, .0013)]
    turn = Vector((0, 0, 1)).rotation_difference(normal).to_matrix().to_4x4()
    body = n.merge(latch)
    body.transform(Matrix.Translation(p) @ turn)
    body.transform(Matrix.Diagonal((side, 1, 1, 1)))
    n.add_mesh("BatteryLatch", body, "ShellBlack", root)
    end = spine(1.0)
    down = (BOTTOM - TOP).normalized()
    n.add_mesh("EndCap", n.loft([(end + down * d, .0070 * s, .0085 * s, TILT, 2.1) for d, s in
                                 ((-.0012, 1.03), (.0002, 1.03), (.0008, .97), (.0011, .85))], 64, side), "Metal", root)
    port = n.loft([(end + down * d, .0045 * s, .0016 * s, TILT, 4) for d, s in ((.0008, 1), (.0014, 1), (.00142, .8))], 40, side)
    n.add_mesh("ChargePort", port, "ShellBlack", root)
    loop_center, loop_normal = handle_frame(.95, -math.pi / 2, .0012)
    loop = n.band((0, 0, 0), .0030, .0038, .0007, .0007, 0, 40, 12, 1)
    loop.transform(Matrix.Translation(loop_center) @ Matrix.Rotation(math.radians(90), 4, "Y"))
    loop.transform(Matrix.Diagonal((side, 1, 1, 1)))
    n.add_mesh("StrapLoop", loop, "Metal", root)

    # Cabeça em duas metades, com emenda, e tampa frontal com chanfro duplo.
    head = [(-.0168, .42), (-.0164, .60), (-.0152, .77), (-.0130, .88), (-.0100, .955), (-.0065, .985), (-.0036, .997),
            (-.0031, .985), (-.0027, .985), (-.0022, .999), (.002, 1.002), (.0055, .998), (.0085, .982), (.0106, .955),
            (.0120, .92), (.0125, .89)]
    n.add_mesh("Head", n.loft([(FACE + Vector((0, 0, z)), .0265 * s, .0305 * s, 0, 2.2) for z, s in head], 112, side),
               "ShellWhite", root)
    plate = ((.0110, 1), (.0124, 1), (.0130, .992), (.0134, .975), (FACE_Z, .950))
    n.add_mesh("FacePlate", n.loft([(FACE + Vector((0, 0, z)), .0236 * s, .0272 * s, 0, 2.2) for z, s in plate], 112, side),
               "ShellBlack", root)
    n.add_mesh("FaceTrim", n.band(FACE + Vector((0, 0, .0125)), .0240, .0276, .0005, .0005, 0, 112, 10, side), "Metal", root)
    n.add_mesh("SeamLight", n.band(FACE + Vector((0, 0, -.0029)), .0263, .0303, .00035, .00035, 0, 112, 8, side), accent, root)

    # Anel de rastreamento: corpo, nervuras internas, filete luminoso e marcadores.
    ring_tilt = math.radians(24)
    center = Vector((0, .027, .006))
    n.add_mesh("TrackingRing", n.band(center, .0485, .0515, .0085, .0032, ring_tilt, 160, 20, side), "ShellBlack", root)
    turn3 = Matrix.Rotation(ring_tilt, 3, "X")
    up = turn3 @ Vector((0, 0, 1))
    n.add_mesh("RingLight", n.band(center + up * .0083, .0487, .0517, .0009, .0012, ring_tilt, 160, 12, side), accent, root)
    n.add_mesh("RingTrim", n.band(center - up * .0072, .0498, .0528, .0004, .0006, ring_tilt, 160, 10, side), "Metal", root)
    marks, ribs = [], []
    for k in range(22):
        t = 2 * math.pi * (k + .5) / 22
        out = Vector((math.cos(t), math.sin(t), 0))
        height = .0028 if k % 2 else -.0028
        surface = Vector((out.x * .0485, out.y * .0515, height)) + out * (.0032 * math.sqrt(1 - (height / .0085) ** 2))
        marks.append((center + turn3 @ surface, (turn3 @ out).normalized()))
        for step in (-.055, .055):
            q = Vector((math.cos(t + step) * (.0485 - .0031), math.sin(t + step) * (.0515 - .0031), 0))
            rib = n.box((0, 0, 0), (.0008, .0010, .0110), .0003, 2)
            rib.transform(Matrix.Translation(center + turn3 @ q) @ (turn3 @ Matrix.Rotation(t + step, 3, "Z")).to_4x4())
            rib.transform(Matrix.Diagonal((side, 1, 1, 1)))
            ribs.append(rib)
    n.add_mesh("RingMarkers", bumps(marks, .0016, .0005, side, 20), "Metal", root)
    n.add_mesh("RingRibs", n.merge(ribs), "ShellBlack", root)
    # Suportes que ligam o anel à cabeça.
    struts = []
    for sx in (-1, 1):
        start, stop = Vector((sx * .0245, .006, .000)), Vector((sx * .0452, .016, .0030))
        struts.append(n.loft([(start.lerp(stop, u), .0040 - .0012 * math.sin(math.pi * u), .0062 - .0022 * math.sin(math.pi * u), 0, 2.4)
                              for u in (0, .2, .4, .6, .8, 1)], 32, side))
    n.add_mesh("RingStruts", n.merge(struts), "ShellWhite", root)

    # Analógico: poço, haste, tampa côncava recartilhada e quatro marcas de direção.
    sx, sy = -.0085, .0225
    n.add_mesh("StickWell", n.band((sx, sy, FACE_Z), .0092, .0092, .0011, .0011, 0, 96, 14, side), "Metal", root)
    n.add_mesh("StickBowl", lathe((sx, sy, FACE_Z), [(.0086, -.0006), (.0086, .0003), (.0070, .0002), (.0046, .0012), (.0030, .0022)],
                                  72, side), "SoftBlack", root)
    base = FACE_Z - .001
    cap = [(.0040, 0), (.0034, .0030), (.0034, .0052), (.0062, .0058), (.0071, .0062), (.0075, .0068), (.0076, .0076),
           (.0074, .0084), (.0070, .0089), (.0063, .0091), (.0056, .0089), (.0044, .0084), (.0026, .0080), (.0008, .0079)]
    stick = n.add_mesh("Thumbstick", lathe((sx, sy, base), cap, 144, side, .00016, 36, (5, 6, 7)), "SoftBlack", root,
                       pivot=(x(sx), sy, base))
    tips = [(Vector((.0060 * math.cos(t), .0060 * math.sin(t), .0090)), Vector((0, 0, 1))) for t in (0, math.pi / 2, math.pi, 3 * math.pi / 2)]
    n.add_mesh("StickMarks", bumps(tips, .00055, .00028, side, 14), "Metal", stick)
    n.add_mesh("StickRing", n.band((0, 0, .0090), .0064, .0064, .00018, .00022, 0, 96, 8, side), accent, stick)

    # Botões com letra em relevo e coroa iluminada.
    for label, bx, by in ((upper, .0115, .0170), (lower, .0085, .0020)):
        key = button("Button" + label, label, bx, by, .0054, .0030, "SoftBlack", side, root)
        text("Letter" + label, label, .0060, "NeonWhite", key, (0, 0, .00286))
        n.add_mesh("Halo" + label, n.band((bx, by, FACE_Z + .0001), .0076, .0076, .00022, .00022, 0, 80, 6, side), accent, root)
    menu = "ButtonMenu" if side < 0 else "ButtonSystem"
    key = button(menu, "", -.0095, .0015, .0032, .0017, "Metal", side, root)
    if side < 0:
        for dy in (-.0009, 0, .0009):
            n.add_mesh("MenuLine", n.box((0, dy, .00168), (.0026, .00035, .0002)), "ShellBlack", key)
    else:
        n.add_mesh("SystemMark", n.band((0, 0, .00170), .0012, .0009, .00015, .00022, 0, 36, 6), "ShellBlack", key)

    # Apoio do polegar texturizado, LED de estado, alto-falante e marca.
    rest = []
    for row in range(6):
        for col in range(9):
            q = Vector((.0165 - .0009 * abs(row - 2.5) + 0, .0275, 0))
            u, v = (col - 4) * .00125 + (row % 2) * .0006, (row - 2.5) * .0011
            if (u / .0062) ** 2 + (v / .0036) ** 2 < 1:
                rest.append((Vector((.0070 + u, .0300 + v, FACE_Z)), Vector((0, 0, 1))))
    n.add_mesh("ThumbRest", bumps(rest, .00042, .0003, side, 8), "SoftBlack", root)
    n.add_mesh("StatusLight", lathe((0, .0085, FACE_Z), [(.0007, -.0002), (.0007, .0002), (.0005, .00032)], 24, side), "NeonWhite", root)
    vents = [n.box((k * .0016, -.0118, FACE_Z), (.0007, .0032, .00035), .0002, 2) for k in range(-3, 4)]
    n.add_mesh("SpeakerVents", n.merge(vents), "SoftBlack", root)
    text("Brand", "VR BOX OS", .0021, "NeonWhite", root, (0, -.0076, FACE_Z), .00006)

    # Gatilho em gancho, com nervuras para o dedo e moldura.
    hinge = (0, .034, .001)
    keys = [((0, .031, .001), .0085, .0060, 0.3), ((0, .037, -.004), .0100, .0068, 0.55),
            ((0, .0415, -.011), .0102, .0062, 0.25), ((0, .0425, -.019), .0098, .0052, -.05),
            ((0, .0440, -.026), .0088, .0044, -.35), ((0, .0465, -.0305), .0060, .0030, -.6),
            ((0, .0474, -.0318), .0030, .0016, -.7)]
    dense = []
    for i in range(len(keys) - 1):
        ks = [keys[max(0, min(len(keys) - 1, i + d))] for d in (-1, 0, 1, 2)]
        for j in range(9):
            u = j / 9
            mix = lambda p0, p1, p2, p3: .5 * (2 * p1 + (p2 - p0) * u + (2 * p0 - 5 * p1 + 4 * p2 - p3) * u * u + (3 * p1 - p0 - 3 * p2 + p3) * u ** 3)
            c = Vector([mix(*(k[0][q] for k in ks)) for q in range(3)])
            dense.append((c, mix(*(k[1] for k in ks)), mix(*(k[2] for k in ks)), mix(*(k[3] for k in ks)), 2.5))
    dense.append((Vector(keys[-1][0]), *keys[-1][1:], 2.5))
    trigger = n.add_mesh("Trigger", n.loft(dense, 72, side), "ShellBlack", root, pivot=hinge)
    ridges = []
    for i in range(20, 38, 3):
        c, a, b, tilt, _ = dense[i]
        frame = Matrix.Rotation(tilt, 3, "X")
        ridge = n.box((0, 0, 0), (a * 1.25, .0006, .0007), .00025, 3)
        ridge.transform(Matrix.Translation(c + frame @ Vector((0, b - .0002, 0)) - Vector(hinge)) @ frame.to_4x4())
        ridges.append(ridge)
    n.add_mesh("TriggerRidges", n.merge(ridges), "SoftBlack", trigger)
    n.add_mesh("TriggerFrame", n.band((0, .0335, -.0035), .0112, .0078, .0008, .0007, .45, 72, 10, side), "Metal", root)

    # Grip: tecla para o dedo médio, com estrias, embutida no lado interno do cabo.
    plate = []
    for t, scale in ((.17, .25), (.18, .50), (.20, .74), (.23, .89), (.27, .96), (.31, .99), (.36, 1), (.41, .99),
                     (.45, .95), (.49, .85), (.52, .70), (.54, .47), (.55, .25)):
        p = TOP.lerp(BOTTOM, t)
        p.y += 0.0045 - 0.007 * math.sin(math.pi * t)
        p.x = -.0143
        plate.append((p, .0058 * scale, .0118 * scale, TILT, 2.3))
    pivot = (x(-.0143), plate[0][0].y, plate[0][0].z)
    grip = n.add_mesh("Grip", n.loft(plate, 64, side), "ShellBlack", root, pivot=pivot)
    lines = []
    for k in range(5, 9):
        c, a, b, _, _ = plate[k]
        line = n.box((0, 0, 0), (.0007, b * 1.2, .0007), .00025, 3)
        line.transform(Matrix.Translation((c.x * side - a * .86 * side - pivot[0], c.y - pivot[1], c.z - pivot[2])) @ Matrix.Rotation(TILT, 4, "X"))
        lines.append(line)
    n.add_mesh("GripRidges", n.merge(lines), accent, grip)

    # Aro luminoso na base e parafusos.
    a, b = smooth_profile(.84)
    n.add_mesh("HandleLight", n.band(spine(.84), a + .0006, b + .0006, .0008, .0006, TILT, 112, 10, side), accent, root)
    heads = []
    for t, angle in ((.68, 0), (.68, math.pi), (.90, -math.pi / 2)):
        heads += screw(*handle_frame(t, angle, .0001), .0016, side)
    n.add_mesh("Screws", n.merge(heads), "Metal", root)
    join_static(root, {"Thumbstick", "Trigger", "Grip", "Button" + upper, "Button" + lower, menu})
    return root


def join_static(root, moving):
    """Une as peças fixas de mesmo material: menos chamadas de desenho no iPhone."""
    groups = {}
    for obj in list(root.children):
        if obj.name.split(".")[0] not in moving:
            groups.setdefault(obj.data.materials[0].name, []).append(obj)
    for name, objects in groups.items():
        bpy.ops.object.select_all(action="DESELECT")
        for obj in objects:
            obj.select_set(True)
        bpy.context.view_layer.objects.active = objects[0]
        bpy.ops.object.join()
        objects[0].name = "Body" + name


def left(origin=(0, 0, 0)):
    return build("LeftController", -1, "Y", "X", "NeonCyan", origin)


def right(origin=(0, 0, 0)):
    return build("RightController", 1, "B", "A", "NeonViolet", origin)


if __name__ == "__main__":
    for maker, name in ((left, "LeftController"), (right, "RightController")):
        n.reset()
        maker()
        n.export_usdz(f"Controllers/{name}.usdz")
    for file, size, direction, distance in (("cover_apps.jpg", (960, 600), (.25, -1, .95), 5.6), ("hero.png", (1080, 760), (.4, -1, 1.0), 5.4)):
        n.reset()
        for holder, turn in ((left((-.072, 0, .0)), .30), (right((.072, 0, .0)), -.30)):
            holder.rotation_euler = (.25, 0, turn)
        n.studio(.12, (0, -.018, -.022), direction, distance, 62, (.42, .50, .95))
        bpy.context.scene.render.film_transparent = file.endswith("png")
        n.render(n.ASSETS / "UI" / file, *size, transparent=file.endswith("png"))
    if "--" in sys.argv:
        out = Path(sys.argv[sys.argv.index("--") + 1])
        for tag, direction in (("tres_quartos", (.5, -1, 1.1)), ("lado", (-1, .25, .1)), ("frente", (.5, 1, .25))):
            n.reset()
            left((-.065, 0, 0))
            right((.065, 0, 0))
            n.studio(.12, (0, -.012, -.02), direction, 6.4, 85)
            n.render(out / f"controles_{tag}.png", 1200, 800)
