"""Funções comuns dos scripts de modelagem do VR BOX OS."""
import json
import math
from pathlib import Path

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "Assets"
PALETTE = json.loads((ASSETS / "Materials" / "materials.json").read_text(encoding="utf-8"))


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def material(name):
    if name in bpy.data.materials:
        return bpy.data.materials[name]
    spec = PALETTE[name]
    mat = bpy.data.materials.new(name)
    if mat.node_tree is None:
        mat.use_nodes = True
    shader = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (*spec["color"], 1)
    shader.inputs["Roughness"].default_value = spec["roughness"]
    shader.inputs["Metallic"].default_value = spec["metallic"]
    if spec["emission"]:
        shader.inputs["Emission Color"].default_value = (*spec["color"], 1)
        shader.inputs["Emission Strength"].default_value = spec["emission"]
    return mat


def empty(name, parent=None, location=(0, 0, 0)):
    obj = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = location
    obj.parent = parent
    return obj


def add_mesh(name, bm, mat, parent=None, pivot=(0, 0, 0), smooth=True, rotation=(0, 0, 0)):
    """Cria o objeto com a origem em `pivot`; os vértices de `bm` estão no espaço do pai."""
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.transform(Matrix.Translation(-Vector(pivot)))
    mesh = bpy.data.meshes.new(name + "_Mesh")
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(material(mat))
    if smooth:
        mesh.shade_smooth()
        mesh.set_sharp_from_angle(angle=math.radians(38))
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = pivot
    obj.rotation_euler = rotation
    obj.parent = parent
    return obj


def superellipse(a, b, power, count):
    points = []
    for i in range(count):
        t = 2 * math.pi * i / count
        c, s = math.cos(t), math.sin(t)
        points.append(Vector((
            a * math.copysign(abs(c) ** (2 / power), c),
            b * math.copysign(abs(s) ** (2 / power), s), 0)))
    return points


def loft(sections, count=24, side=1):
    """sections: (centro, a, b, inclinação em X, expoente). Fecha as pontas."""
    bm = bmesh.new()
    rings = []
    for center, a, b, tilt, power in sections:
        frame = Matrix.Translation(Vector(center)) @ Matrix.Rotation(tilt, 4, "X")
        ring = []
        for p in superellipse(a, b, power, count):
            v = frame @ p
            v.x *= side
            ring.append(bm.verts.new(v))
        rings.append(ring)
    for low, high in zip(rings, rings[1:]):
        for i in range(count):
            j = (i + 1) % count
            bm.faces.new((low[i], low[j], high[j], high[i]))
    bm.faces.new(rings[0])
    bm.faces.new(rings[-1])
    return bm


def dome(center, a, b, height, power=2.0, count=24, side=1, tilt=0.0, edge=0.25):
    """Pastilha de topo arredondado, apoiada em `center`."""
    frame = Matrix.Rotation(tilt, 3, "X")
    sections = []
    for scale, z in ((1, 0), (1, 1 - edge), (0.96, 1 - edge * 0.4), (0.86, 1 - edge * 0.08), (0.5, 1)):
        sections.append((Vector(center) + frame @ Vector((0, 0, z * height)), a * scale, b * scale, tilt, power))
    return loft(sections, count, side)


def band(center, ra, rb, width, thick, tilt=0.0, major=56, minor=8, side=1):
    """Anel elíptico de seção oval."""
    bm = bmesh.new()
    frame = Matrix.Translation(Vector(center)) @ Matrix.Rotation(tilt, 4, "X")
    rings = []
    for i in range(major):
        t = 2 * math.pi * i / major
        out = Vector((math.cos(t), math.sin(t), 0))
        ring = []
        for k in range(minor):
            u = 2 * math.pi * k / minor
            r = thick * math.cos(u)
            v = frame @ Vector((out.x * (ra + r), out.y * (rb + r), width * math.sin(u)))
            v.x *= side
            ring.append(bm.verts.new(v))
        rings.append(ring)
    for i in range(major):
        a, b = rings[i], rings[(i + 1) % major]
        for k in range(minor):
            m = (k + 1) % minor
            bm.faces.new((a[k], b[k], b[m], a[m]))
    return bm


def box(center, size, bevel=0.0, segments=2, rotation=(0, 0, 0)):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1)
    bm.transform(Matrix.Diagonal((*size, 1)))
    if bevel:
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=bevel, segments=segments, profile=0.5, affect="EDGES")
    bm.transform(Matrix.Translation(Vector(center)) @ Euler(rotation).to_matrix().to_4x4())
    return bm


def merge(meshes):
    out = bmesh.new()
    for bm in meshes:
        temp = bpy.data.meshes.new("_temp")
        bm.to_mesh(temp)
        bm.free()
        out.from_mesh(temp)
        bpy.data.meshes.remove(temp)
    return out


def triangles(objects=None):
    total = 0
    for obj in objects or bpy.context.scene.objects:
        if obj.type == "MESH":
            total += sum(len(p.vertices) - 2 for p in obj.data.polygons)
    return total


def export_usdz(relative):
    path = ASSETS / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.usd_export(
        filepath=str(path), selected_objects_only=False, export_animation=False,
        export_materials=True, generate_preview_surface=True, convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z", export_global_up_selection="Y",
        export_lights=False, export_cameras=False, convert_world_material=False)
    print(f"USDZ_OK {relative} tris={triangles()} bytes={path.stat().st_size}")


def studio(size, target=(0, 0, 0), direction=(0.6, -1, 0.7), distance=3.0, lens=60, background=(0.55, 0.68, 0.95)):
    """Luzes, mundo e câmera, proporcionais ao tamanho do assunto."""
    scene = bpy.context.scene
    world = bpy.data.worlds.new("Studio")
    if world.node_tree is None:
        world.use_nodes = True
    node = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    node.inputs[0].default_value = (*background, 1)
    node.inputs[1].default_value = 0.7
    scene.world = world
    target = Vector(target)
    for name, pos, color, energy in (
            ("Key", (1.5, -2, 3), (1, 1, 1), 60), ("Cyan", (-3, -0.5, 0.5), (0, 0.62, 1), 45),
            ("Violet", (3, 1, 0), (0.3, 0.1, 1), 60)):
        light = bpy.data.lights.new(name, "AREA")
        light.color, light.energy, light.size = color, energy * size * size, size * 1.5
        obj = bpy.data.objects.new(name, light)
        scene.collection.objects.link(obj)
        obj.location = target + Vector(pos) * size
        obj.rotation_euler = (target - obj.location).to_track_quat("-Z", "Y").to_euler()
    camera(target + Vector(direction).normalized() * distance * size, target, lens)


def camera(location, target, lens=50):
    scene = bpy.context.scene
    data = bpy.data.cameras.new("Camera")
    data.lens = lens
    data.clip_start = 0.005
    data.clip_end = 5000
    obj = bpy.data.objects.new("Camera", data)
    scene.collection.objects.link(obj)
    obj.location = location
    obj.rotation_euler = (Vector(target) - Vector(location)).to_track_quat("-Z", "Y").to_euler()
    scene.camera = obj
    return obj


def render(path, width, height, transparent=False):
    scene = bpy.context.scene
    scene.render.resolution_x, scene.render.resolution_y = width, height
    scene.render.resolution_percentage = 100
    scene.view_settings.view_transform = "Standard"
    is_jpeg = str(path).lower().endswith(".jpg")
    scene.render.image_settings.file_format = "JPEG" if is_jpeg else "PNG"
    scene.render.image_settings.color_mode = "RGBA" if transparent else "RGB"
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)
    print("RENDER_OK", path)
