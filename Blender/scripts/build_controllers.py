"""Modela, pinta e exporta os dois controles: disco escuro no alto, cabo branco, gatilho e grip.

Uso: blender --background --python build_controllers.py -- [pasta para as prévias]

Unidades em metros. Frente = +Y, polegar = +Z. A geometria é escrita para a mão direita; a esquerda é espelhada,
com letras próprias. As peças móveis têm a origem na dobradiça. Cor, sombra de contato e relevo são assados em textura.
"""
import math
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import neon_lib as n

TAU = 2 * math.pi
SIZE = 2048
# Casca: (centro, meia largura, meia profundidade, inclinação em graus). Do disco até a ponta do cabo.
SHELL = [((0, 0, .0006), .0332, .0332, 0), ((0, 0, -.004), .0337, .0337, 0), ((0, -.0006, -.010), .0330, .0331, -3),
         ((0, -.0026, -.016), .0302, .0308, -10), ((0, -.0068, -.0235), .0246, .0262, -21), ((0, -.0135, -.033), .0198, .0222, -31),
         ((0, -.0235, -.045), .0178, .0206, -37), ((0, -.0350, -.0595), .0174, .0204, -38), ((0, -.0470, -.0745), .0172, .0202, -38),
         ((0, -.0565, -.0865), .0162, .0190, -38), ((0, -.0620, -.0935), .0144, .0168, -38), ((0, -.0655, -.0980), .0108, .0126, -38),
         ((0, -.0670, -.0999), .0055, .0064, -38)]
FACE_Z = .0062


def spline(keys, steps):
    """Catmull-Rom sobre listas de números."""
    out = []
    for i in range(len(keys) - 1):
        p = [np.array(keys[max(0, min(len(keys) - 1, i + d))], float) for d in (-1, 0, 1, 2)]
        for j in range(steps):
            u = j / steps
            out.append(.5 * (2 * p[1] + (p[2] - p[0]) * u + (2 * p[0] - 5 * p[1] + 4 * p[2] - p[3]) * u * u
                             + (3 * p[1] - p[0] - 3 * p[2] + p[3]) * u ** 3))
    out.append(np.array(keys[-1], float))
    return out


def sections(keys, steps, power=2.15):
    flat = [(*c, a, b, math.radians(t)) for c, a, b, t in keys]
    return [(Vector(s[:3]), s[3], s[4], s[5], power) for s in spline(flat, steps)]


def lathe(center, profile, count, side, wave=0.0, teeth=0, rows=()):
    bm = bmesh.new()
    rings = []
    for row, (r, z) in enumerate(profile):
        ring = []
        for k in range(count):
            t = TAU * k / count
            rr = r + (wave * math.cos(t * teeth) if row in rows else 0)
            ring.append(bm.verts.new(((center[0] + rr * math.cos(t)) * side, center[1] + rr * math.sin(t), center[2] + z)))
        rings.append(ring)
    for a, b in zip(rings, rings[1:]):
        for k in range(count):
            m = (k + 1) % count
            bm.faces.new((a[k], a[m], b[m], b[k]))
    bm.faces.new(rings[0])
    bm.faces.new(rings[-1])
    return bm


def text(name, body, size, parent, location):
    curve = bpy.data.curves.new(name, "FONT")
    curve.body, curve.size, curve.extrude = body, size, .00006
    curve.align_x, curve.align_y, curve.resolution_u = "CENTER", "CENTER", 5
    temp = bpy.data.objects.new("tmp", curve)
    bpy.context.scene.collection.objects.link(temp)
    bpy.context.view_layer.update()
    mesh = bpy.data.meshes.new_from_object(temp.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    bpy.data.objects.remove(temp)
    mesh.materials.clear()
    mesh.materials.append(n.material("NeonWhite"))
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.parent, obj.location = parent, location
    return obj


# MARK: Materiais, pintados em nós e depois assados

def paint(name, color, rough, grain=0.0, scale=900, wear=0.0, seam=False):
    """Plástico com grão fino, leve variação de cor e, na casca, a emenda da tampa da bateria."""
    if name in bpy.data.materials:
        return bpy.data.materials[name]
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    tree = mat.node_tree
    new, link = tree.nodes.new, tree.links.new
    shader = next(x for x in tree.nodes if x.type == "BSDF_PRINCIPLED")
    shader.inputs["Roughness"].default_value = rough
    place = new("ShaderNodeTexCoord").outputs["Object"]
    cloud = new("ShaderNodeTexNoise")
    cloud.inputs["Scale"].default_value = 60
    cloud.inputs["Detail"].default_value = 6
    link(place, cloud.inputs["Vector"])
    ramp = new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position, ramp.color_ramp.elements[1].position = .3, .7
    ramp.color_ramp.elements[0].color = (*[c * (1 - wear) for c in color], 1)
    ramp.color_ramp.elements[1].color = (*color, 1)
    link(cloud.outputs[0], ramp.inputs[0])
    output = ramp.outputs[0]
    if seam:
        axes = new("ShaderNodeSeparateXYZ")
        link(place, axes.inputs[0])

        def line(source, at, half):
            shift = new("ShaderNodeMath")
            shift.operation, shift.inputs[1].default_value = "SUBTRACT", at
            link(source, shift.inputs[0])
            size = new("ShaderNodeMath")
            size.operation = "ABSOLUTE"
            link(shift.outputs[0], size.inputs[0])
            test = new("ShaderNodeMath")
            test.operation, test.inputs[1].default_value = "LESS_THAN", half
            link(size.outputs[0], test.inputs[0])
            return test.outputs[0]

        low = new("ShaderNodeMath")
        low.operation, low.inputs[1].default_value = "LESS_THAN", -.028
        link(axes.outputs[2], low.inputs[0])
        both = new("ShaderNodeMath")
        both.operation = "MULTIPLY"
        link(line(axes.outputs[0], 0, .00017), both.inputs[0])
        link(low.outputs[0], both.inputs[1])
        either = new("ShaderNodeMath")
        either.operation = "MAXIMUM"
        link(both.outputs[0], either.inputs[0])
        link(line(axes.outputs[2], -.0282, .00022), either.inputs[1])
        mix = new("ShaderNodeMix")
        mix.data_type = "RGBA"
        link(either.outputs[0], mix.inputs[0])
        link(output, mix.inputs[6])
        mix.inputs[7].default_value = (.10, .10, .11, 1)
        output = mix.outputs[2]
    link(output, shader.inputs["Base Color"])
    if grain:
        fine = new("ShaderNodeTexNoise")
        fine.inputs["Scale"].default_value = scale
        link(place, fine.inputs["Vector"])
        bump = new("ShaderNodeBump")
        bump.inputs["Strength"].default_value = grain
        bump.inputs["Distance"].default_value = .0004
        link(fine.outputs[0], bump.inputs["Height"])
        link(bump.outputs[0], shader.inputs["Normal"])
    return mat


def paints():
    return {
        "Shell": paint("Shell", (.80, .80, .79), .42, .10, 1400, .03, True), "GripShell": paint("GripShell", (.78, .78, .77), .46, .12, 1400, .03), "Face": paint("Face", (.040, .042, .047), .50, .22, 1700, .12),
        "Key": paint("Key", (.012, .012, .014), .30), "Rubber": paint("Rubber", (.014, .014, .016), .72, .35, 2200, .1),
        "Gap": paint("Gap", (.004, .004, .005), .9), "Ring": paint("Ring", (.09, .095, .105), .32)}


def add(name, bm, mat, root, pivot=(0, 0, 0)):
    obj = n.add_mesh(name, bm, "ShellWhite", root, pivot)
    obj.data.materials[0] = bpy.data.materials[mat]
    return obj


def key(name, label, x, y, radius, height, side, root):
    """Poço, aro polido e tecla côncava de borda arredondada."""
    z = FACE_Z
    add(name + "Well", lathe((x, y, z), [(radius + .0006, -.0016), (radius + .0006, .00006), (radius + .0011, .00014),
                                         (radius + .0014, .00002)], 72, side), "Gap", root)
    shape = [(radius, -.0014), (radius, height * .55), (radius * .985, height * .78), (radius * .95, height * .92), (radius * .88, height),
             (radius * .6, height * .95), (radius * .25, height * .90)]
    obj = add(name, lathe((x, y, z), shape, 72, side), "Key", root, (x * side, y, z))
    if label:
        text("Letter" + label, label, radius * 1.18, obj, (0, 0, height * .93))
    return obj


def build(name, side, upper, lower, origin=(0, 0, 0)):
    paints()
    root = n.empty(name, location=origin)
    shell = sections(SHELL, 9)
    add("Shell", n.loft(shell, 112, side), "Shell", root)

    # Tampa escura: borda arredondada, leve concavidade e folga em volta.
    add("Gap", n.loft([((0, 0, z), .0326, .0326, 0, 2) for z in (-.001, .0022)], 112, side), "Gap", root)
    cap = [(.0320, .0008), (.0333, .0013), (.0336, .0024), (.0334, .0038), (.0326, .0050), (.0311, .0058), (.0290, .0062), (.0200, .00622),
           (.0080, .0062)]
    add("Face", lathe((0, 0, 0), cap, 144, side), "Face", root)

    # Analógico: poço, cúpula, haste e tampa de borracha recartilhada.
    sx, sy = .0143, .0120
    add("StickWell", lathe((sx, sy, FACE_Z), [(.0108, -.0002), (.0106, .00045), (.0100, .0006), (.0094, .0002), (.0088, -.0018)], 96, side), "Ring", root)
    add("StickFloor", lathe((sx, sy, FACE_Z), [(.0090, -.0012), (.0089, -.0010)], 72, side), "Gap", root)
    dome = [(.0076, -.0012), (.0072, .0006), (.0062, .0020), (.0048, .0030), (.0036, .0036), (.0033, .0058), (.0060, .0064), (.0074, .0069), (.0079, .0077),
            (.0080, .0087), (.0078, .0096), (.0073, .0102), (.0066, .0104), (.0058, .0101), (.0044, .0093), (.0026, .0088), (.0008, .0087)]
    add("Thumbstick", lathe((sx, sy, FACE_Z), dome, 160, side, .00013, 40, (7, 8, 9, 10)), "Rubber", root, (sx * side, sy, FACE_Z))

    # Botões de ação e de sistema.
    key("Button" + upper, upper, -.0083, .0120, .0050, .0021, side, root)
    key("Button" + lower, lower, -.0007, -.0020, .0050, .0021, side, root)
    menu = key("ButtonMenu" if side < 0 else "ButtonSystem", "", .0155, -.0072, .0044, .0007, side, root)
    marks = [n.box((0, d, .00068), (.0040 if side < 0 else .0034, .0005, .00012)) for d in (-.0012, 0, .0012)] if side < 0 else \
        [n.band((0, 0, .00068), .0016, .0016, .0001, .0003, 0, 40, 6)]
    mark = n.add_mesh("Mark", n.merge(marks), "NeonWhite", menu)
    mark.name = "MenuMark"
    status = lathe((0, .0205, FACE_Z), [(.0006, -.0002), (.0006, .0001), (.0003, .00018)], 20, side)
    n.add_mesh("StatusLight", status, "NeonWhite", root)

    # Gatilho: lâmina curva que desce sob o disco, com face côncava para o dedo.
    hinge = (0, .0225, -.0105)
    blade = [((0, .0180, -.0085), .0092, .0060, 12), ((0, .0262, -.0125), .0100, .0066, 24), ((0, .0315, -.0185), .0102, .0060, 8),
             ((0, .0330, -.0255), .0098, .0050, -8), ((0, .0338, -.0320), .0088, .0041, -18), ((0, .0352, -.0372), .0066, .0031, -32),
             ((0, .0362, -.0393), .0030, .0016, -40)]
    add("Trigger", n.loft(sections(blade, 8, 2.6), 72, side), "Key", root, hinge)
    add("TriggerWell", n.loft([((0, .0185, -.0100), .0116, .0078, .35, 2.6), ((0, .0262, -.0120), .0112, .0074, .42, 2.6)], 56, side), "Gap", root)

    # Grip: tecla branca no lado interno do cabo, na altura do dedo médio.
    grip, base = [], sections(SHELL, 24)
    low, high = 122, 190
    for i in range(low, high + 1, 4):
        center, a, b, tilt, _ = base[i]
        u = (i - low) / (high - low)
        size = max(math.sin(math.pi * min(max(u, .03), .97)) ** .42, .2)
        frame = Matrix.Rotation(tilt, 3, "X")
        grip.append((center + frame @ Vector((-a * .82, b * .22, 0)), .0068 * size, .0100 * size, tilt, 2.5))
    pivot = (grip[0][0].x * side, grip[0][0].y, grip[0][0].z)
    add("Grip", n.loft(grip, 64, side), "GripShell", root, pivot)
    well = [(c, a - .0011, b + .0008, t, p) for c, a, b, t, p in grip]
    add("GripWell", n.loft(well, 64, side), "Gap", root)

    # Ponta do cabo: aro escuro e passador da alça.
    c, a, b, tilt, _ = base[-30]
    add("StrapRing", n.band(c, a + .00012, b + .00012, .0007, .00035, tilt, 96, 8, side), "Ring", root)
    return root


# MARK: Assar

def bake(root, folder):
    """Um atlas por controle: cor com sombra de contato e relevo. Depois troca os materiais pelos de exportação."""
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 14
    scene.cycles.use_denoising = False
    meshes = [o for o in root.children_recursive if o.type == "MESH" and not o.data.materials[0].name.startswith("Neon")]
    bpy.ops.object.select_all(action="DESELECT")
    for obj in meshes:
        obj.select_set(True)
        if not obj.data.uv_layers:
            obj.data.uv_layers.new(name="st")
    bpy.context.view_layer.objects.active = next(o for o in meshes if o.name == "Shell")
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(62), island_margin=.003, area_weight=.2)
    bpy.ops.uv.pack_islands(margin=.003)
    bpy.ops.object.mode_set(mode="OBJECT")
    # Uma cópia unida é assada de uma vez: peça por peça levaria horas.
    bpy.ops.object.duplicate()
    bpy.ops.object.join()
    whole = bpy.context.view_layer.objects.active
    hidden = [o for o in meshes if not o.hide_render]
    for obj in hidden:
        obj.hide_render = True
    images = {}
    for kind in ("color", "shade", "normal"):
        image = bpy.data.images.new(f"{root.name}_{kind}", SIZE, SIZE, alpha=False, float_buffer=False)
        image.colorspace_settings.name = "sRGB" if kind == "color" else "Non-Color"
        images[kind] = image
        for mat in {o.data.materials[0] for o in meshes}:
            nodes = mat.node_tree.nodes
            node = nodes.get("Assar") or nodes.new("ShaderNodeTexImage")
            node.name, node.image = "Assar", image
            nodes.active = node
        options = {"color": dict(type="DIFFUSE", pass_filter={"COLOR"}), "shade": dict(type="AO"), "normal": dict(type="NORMAL")}[kind]
        bpy.ops.object.bake(**options, margin=6, use_clear=False)
    bpy.data.objects.remove(whole)
    for obj in hidden:
        obj.hide_render = False
    color = np.array(images["color"].pixels[:], np.float32).reshape(-1, 4)
    shade = np.array(images["shade"].pixels[:], np.float32).reshape(-1, 4)[:, :1]
    color[:, :3] *= .30 + .70 * np.clip(shade, 0, 1) ** .9
    images["color"].pixels = color.ravel()
    images["color"].update()
    for kind in ("color", "normal"):
        path = Path(folder) / f"{root.name}_{kind}.jpg"
        images[kind].filepath_raw, images[kind].file_format = str(path), "JPEG"
        scene.render.image_settings.quality = 92
        images[kind].save()
        images[kind] = bpy.data.images.load(str(path))
    images["normal"].colorspace_settings.name = "Non-Color"
    swaps = {}
    for obj in meshes:
        old = obj.data.materials[0]
        if old.name not in swaps:
            mat = bpy.data.materials.new("Ctl" + old.name)
            mat.use_nodes = True
            tree = mat.node_tree
            shader = next(x for x in tree.nodes if x.type == "BSDF_PRINCIPLED")
            source = next(x for x in old.node_tree.nodes if x.type == "BSDF_PRINCIPLED")
            shader.inputs["Roughness"].default_value = source.inputs["Roughness"].default_value
            tint, relief, bump = (tree.nodes.new(k) for k in ("ShaderNodeTexImage", "ShaderNodeTexImage", "ShaderNodeNormalMap"))
            tint.image, relief.image = images["color"], images["normal"]
            tree.links.new(tint.outputs[0], shader.inputs["Base Color"])
            tree.links.new(relief.outputs[0], bump.inputs["Color"])
            tree.links.new(bump.outputs[0], shader.inputs["Normal"])
            swaps[old.name] = mat
        obj.data.materials[0] = swaps[old.name]


MOVING = ("Thumbstick", "Trigger", "Grip", "Button")


def join_static(root):
    """Une as peças fixas de mesmo material: menos chamadas de desenho no iPhone."""
    groups = {}
    for obj in list(root.children):
        if not (obj.name.split(".")[0] in MOVING or obj.name.startswith("Button") and "Well" not in obj.name):
            groups.setdefault(obj.data.materials[0].name, []).append(obj)
    for name, objects in groups.items():
        bpy.ops.object.select_all(action="DESELECT")
        for obj in objects:
            obj.select_set(True)
        bpy.context.view_layer.objects.active = objects[0]
        if len(objects) > 1:
            bpy.ops.object.join()
        objects[0].name = "Body" + name


def left(origin=(0, 0, 0)):
    return build("LeftController", -1, "Y", "X", origin)


def right(origin=(0, 0, 0)):
    return build("RightController", 1, "B", "A", origin)


def light(size=.12):
    """Estúdio claro, para as prévias e a capa."""
    n.studio(size, (0, -.018, -.03), (0, -1, 1), 5, 70, (.8, .82, .86))
    for obj in bpy.context.scene.objects:
        if obj.type == "LIGHT":
            obj.data.color = (1, 1, 1) if obj.name.startswith("Key") else obj.data.color
            obj.data.energy *= 1.4 if obj.name.startswith("Key") else .25


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = Path(args[0]) if args else Path(bpy.app.tempdir)
    out.mkdir(parents=True, exist_ok=True)
    for maker, name in ((left, "LeftController"), (right, "RightController")):
        n.reset()
        root = maker()
        if "--rapido" not in args:
            bake(root, out)
            join_static(root)
            n.export_usdz(f"Controllers/{name}.usdz")
    for tag, direction in (("polegar", (0, -.35, 1)), ("lado", (-1, .2, .15)), ("frente", (.7, 1, .1)), ("tras", (.3, -1, .5))):
        n.reset()
        left((-.055, 0, 0))
        right((.055, 0, 0))
        light()
        scene = bpy.context.scene
        for obj in [o for o in scene.objects if o.type == "CAMERA"]:
            bpy.data.objects.remove(obj)
        target = Vector((0, -.022, -.035))
        n.camera(target + Vector(direction).normalized() * .62, target, 75)
        scene.render.engine = "CYCLES"
        scene.cycles.samples, scene.cycles.use_denoising = 32, True
        n.render(out / f"controles_{tag}.png", 900, 600)
