"""Gera o ícone do VR BOX OS e o arquivo .blend de origem.

Uso: blender --background --factory-startup --python render_app_icon.py
"""
import math
from pathlib import Path

import bpy

ROOT = Path(__file__).resolve().parents[2]
ICON = ROOT / "Assets" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"
BLEND = ROOT / "Blender" / "app_icon.blend"

CYAN = (0.0, 0.62, 1.0)
VIOLET = (0.26, 0.05, 1.0)


def material(name, color, roughness=0.3, metallic=0.0, emission=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    shader = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = roughness
    shader.inputs["Metallic"].default_value = metallic
    if emission:
        shader.inputs["Emission Color"].default_value = (*color, 1)
        shader.inputs["Emission Strength"].default_value = emission
    return mat


def rounded_box(name, size, location, radius, mat):
    bpy.ops.mesh.primitive_cube_add(size=1, location=location)
    obj = bpy.context.object
    obj.name = name
    obj.scale = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    bevel = obj.modifiers.new("Bevel", "BEVEL")
    bevel.width = radius
    bevel.segments = 10
    obj.data.materials.append(mat)
    bpy.ops.object.shade_smooth()
    return obj


def ring(name, x, mat):
    bpy.ops.mesh.primitive_torus_add(
        location=(x, -0.62, 0), rotation=(math.pi / 2, 0, 0),
        major_radius=0.5, minor_radius=0.055, major_segments=96, minor_segments=16)
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(mat)
    bpy.ops.object.shade_smooth()


def lens(name, x, mat):
    bpy.ops.mesh.primitive_cylinder_add(
        vertices=96, radius=0.47, depth=0.06, location=(x, -0.6, 0), rotation=(math.pi / 2, 0, 0))
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(mat)


def area_light(name, location, color, energy, size):
    data = bpy.data.lights.new(name, "AREA")
    data.color, data.energy, data.size = color, energy, size
    obj = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(obj)
    obj.location = location
    obj.rotation_euler = (-obj.location).to_track_quat("-Z", "Y").to_euler()


def main():
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete()
    scene = bpy.context.scene

    white = material("White_Shell", (0.9, 0.93, 1.0), roughness=0.22)
    black = material("Black_Lens", (0.008, 0.01, 0.03), roughness=0.08)
    backdrop = material("Backdrop", (0.86, 0.91, 1.0), roughness=0.6)
    cyan = material("Neon_Cyan", CYAN, emission=1.1)
    violet = material("Neon_Violet", VIOLET, emission=0.9)

    rounded_box("Headset_Shell", (3.0, 1.1, 1.7), (0, 0, 0), 0.42, white)
    lens("Lens_L", -0.68, black)
    lens("Lens_R", 0.68, black)
    ring("Ring_L", -0.68, cyan)
    ring("Ring_R", 0.68, violet)

    bpy.ops.mesh.primitive_plane_add(size=30, location=(0, 2.2, 0), rotation=(math.pi / 2, 0, 0))
    bpy.context.object.name = "Backdrop"
    bpy.context.object.data.materials.append(backdrop)

    area_light("Key", (0, -5, 5), (1, 1, 1), 420, 4)
    area_light("Cyan_Rim", (-5, -1, 0), CYAN, 260, 2)
    area_light("Violet_Rim", (5, -1, -1), VIOLET, 320, 2)

    camera_data = bpy.data.cameras.new("IconCamera")
    camera_data.type = "ORTHO"
    camera_data.ortho_scale = 4.1
    camera = bpy.data.objects.new("IconCamera", camera_data)
    scene.collection.objects.link(camera)
    camera.location = (0, -8, 0)
    camera.rotation_euler = (math.pi / 2, 0, 0)
    scene.camera = camera

    scene.render.resolution_x = scene.render.resolution_y = 1024
    scene.render.resolution_percentage = 100
    scene.view_settings.view_transform = "Standard"
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGB"  # ícones iOS não aceitam transparência
    ICON.parent.mkdir(parents=True, exist_ok=True)
    scene.render.filepath = str(ICON)
    bpy.ops.render.render(write_still=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND))
    print("ICON_OK", ICON)


main()
